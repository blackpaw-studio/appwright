#!/usr/bin/env bash
# New with Agent from the prompt sheet (device bug, build 56): tapping Start pushes the new project while the prompt sheet
# is still going down, and the agent sheet the project opens with must still end up on screen and expand.
# Launches `-ui-demo agent-prompt` (the prompt sheet over Projects, scripted backend), taps Start with a real touch (idb),
# and checks with the accessibility tree that the Agent sheet is up, then drags it to the large detent. Screenshots go to
# work/dist/screens/, the verdict to work/dist/sim-runs/agent-from-prompt/.
#
# usage: sim-agent-from-prompt.sh   (expects the Debug app built into work/build/dd; installs it on work/sim-udid)
# Real touches come from idb; its companion loads SimulatorKit from an Xcode older than 27, like sim-preview-e2e.sh.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=$(cat "$ROOT/work/sim-udid")
BUNDLE=studio.blackpaw.appwright
APP=${APP:-$ROOT/work/build/dd/Build/Products/Debug-iphonesimulator/Appwright.app}
OUT="$ROOT/work/dist/sim-runs/agent-from-prompt"
SHOTS="$ROOT/work/dist/screens"
IDB_PORT=${IDB_PORT:-10993}
SETTLE_SECONDS=${SETTLE_SECONDS:-5}
mkdir -p "$OUT" "$SHOTS"

fail() { echo "agent from prompt: FAIL: $*" | tee "$OUT/verdict.txt"; exit 1; }

xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
# The hardware keyboard would otherwise leave the software one over the sheet.
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool true >/dev/null 2>&1 || true

dir=$(ls -d /Applications/Xcode*.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework 2>/dev/null | tail -1)
[ -n "$dir" ] || fail "no Xcode with a SimulatorKit idb can load (needs one older than 27)"
DEVELOPER_DIR=${dir%/Library/*} idb_companion --udid "$UDID" --grpc-port "$IDB_PORT" > "$OUT/idb.log" 2>&1 &
idb_pid=$!
cleanup() { kill "$idb_pid" 2>/dev/null || true; xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true; }
trap cleanup EXIT

hid() { idb --companion "localhost:$IDB_PORT" ui "$@" --udid "$UDID"; }
tree() { hid describe-all < /dev/null; }
shot() { xcrun simctl io "$UDID" screenshot "$SHOTS/agent-from-prompt-$1.png" >/dev/null 2>&1; }
# `find <label> [attribute]`: the centre or the whole frame (x y w h) of the first element whose label contains the text.
find_label() {
  tree | python3 -I -c '
import json, sys
wanted, want_frame = sys.argv[1].lower(), len(sys.argv) > 2
for e in json.load(sys.stdin):
    if wanted in (e.get("AXLabel") or "").lower():
        f = e["frame"]
        print(*([f["x"], f["y"], f["width"], f["height"]] if want_frame else [round(f["x"] + f["width"] / 2), round(f["y"] + f["height"] / 2)]))
        sys.exit(0)
sys.exit(1)' "$@"
}
wait_for() {  # wait_for <label> <seconds>
  for _ in $(seq $(( $2 * 4 ))); do find_label "$1" >/dev/null 2>&1 && return 0; sleep 0.25; done
  return 1
}

for _ in $(seq 40); do idb --companion "localhost:$IDB_PORT" list-targets >/dev/null 2>&1 && break; sleep 0.5; done
xcrun simctl launch "$UDID" "$BUNDLE" -ui-demo agent-prompt >/dev/null
# The prompt sheet is up when its "Prompt" section heading is. The nav bar's buttons aren't in the accessibility tree, so
# Start is tapped where the bar puts it: 45 pt under the grabber, 53 pt in from the right edge.
wait_for "Prompt" 30 || { shot prompt-missing; fail "the prompt sheet never came up"; }
sleep 1
shot prompt
read -r _ grabber_y _ _ < <(find_label "Sheet Grabber" frame) || fail "the prompt sheet has no grabber"
screen_width=$(tree | python3 -I -c 'import json,sys; print(round(json.load(sys.stdin)[0]["frame"]["width"]))')
hid tap $(( screen_width - 53 )) $(( ${grabber_y%.*} + 45 )) < /dev/null

# The project opens under the closing prompt sheet; its agent sheet is then the only sheet, so a grabber is on screen
# and the "Prompt" heading is gone.
sleep $SETTLE_SECONDS
shot after-start
tree > "$OUT/after-start-tree.json" || true
if find_label "Prompt" >/dev/null 2>&1; then fail "the prompt sheet is still up $SETTLE_SECONDS s after Start"; fi
find_label "Sheet Grabber" >/dev/null 2>&1 || fail "no agent sheet on screen $SETTLE_SECONDS s after Start (tree in $OUT/after-start-tree.json)"
read -r grabber_x before _ _ < <(find_label "Sheet Grabber" frame)

# Drag the grabber up: the sheet must reach the large detent.
hid swipe $(( ${grabber_x%.*} + 48 )) $(( ${before%.*} + 10 )) $(( ${grabber_x%.*} + 48 )) 120 --duration 0.4 < /dev/null || true
sleep 1.5
shot expanded
read -r _ after _ _ < <(find_label "Sheet Grabber" frame) || fail "the agent sheet went away when dragged"
python3 -I - "$before" "$after" <<'PY' | tee "$OUT/verdict.txt"
import sys
before, after = float(sys.argv[1]), float(sys.argv[2])
if after < before - 50:
    print(f"agent from prompt: PASS (sheet grabber y {before:.0f} -> {after:.0f})")
else:
    print(f"agent from prompt: FAIL: the sheet did not expand (grabber y {before:.0f} -> {after:.0f})")
    sys.exit(1)
PY
