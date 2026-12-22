#!/usr/bin/env bash
# Live previews spike e2e on the real in-app pipeline. The host app (`-preview-e2e <mode>`, DEBUG) does the work and
# writes Documents/preview-e2e/<mode>.json, then DONE; a missing DONE means it crashed or hung.
#
#   default   builds every #Preview of samples/previews, then installs each guest with simctl, checks the marker it prints
#             and screenshots it.
#   --inline     hosts a preview in a pane and a sheet, resizes them, and checks a normal Run still gets the cover. With
#                --embedded it also taps and types into the guest with idb.
#   --pane       the real ProjectView's preview pane: the guest fills it, survives pane -> sheet -> pane (the host's width class
#                is forced), follows dark mode afterwards, and never shows black during a relaunch (a recording of the pane). With idb
#                it taps a listed error (the editor jumps to its line), types with the keyboard up (cursor and preview stay in
#                view) and opens other sheets (the preview's makes way and returns as it was). Needs --embedded; run it on an
#                iPhone and an iPad simulator.
#   --arbitration  Run, then a tests build, pressed while the pane's preview build compiles: each waits for it instead of
#                failing, the pane closes at the tap, no preview launches over the app. Run it with --embedded.
#   --session    typing, file switches, the pause toggle and two scripted agent turns on the real editor; then the host kills
#                itself in the middle of a preview build and is launched again, which must keep the text and start paused. Run it with --embedded.
#   --screens    one screenshot of every state of the pane (sim-preview-screens.sh runs it per appearance and text size).
#   --relaunch   20 edit -> build -> relaunch cycles
#   --stress     100 (STRESS_BUILDS) builds of half-typed sources in one host process
#   --timing     a warm-up, then 5 timed edits
#   --embedded   (with --inline, --arbitration, --session, --relaunch or --timing) runs guests in LiveProcess, not the simulator's stub runtime
#
# Output: work/dist/sim-guests/previews/. Needs the sim app from docs/building.md 7b (APP overrides where it is).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=${UDID:-$(cat "$ROOT/work/sim-udid")}
HOST_BUNDLE=studio.blackpaw.appwright
APP=${APP:-$ROOT/work/build/dd/Build/Products/Debug-iphonesimulator/Appwright.app}
OUT="$ROOT/work/dist/sim-guests/previews"
MAX_POLLS=${MAX_POLLS:-600}
GUEST_SECONDS=${GUEST_SECONDS:-6}

mode=builds; host_args=(); suffix=""
for arg in "$@"; do
  case "$arg" in
    --inline|--pane|--arbitration|--session|--screens|--relaunch|--stress|--timing) mode=${arg#--} ;;
    --embedded) host_args+=(-embedded-runtime); suffix=-embedded ;;
    *) echo "unknown arg $arg" >&2; exit 2 ;;
  esac
done

mkdir -p "$OUT"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
data=$(xcrun simctl get_app_container "$UDID" "$HOST_BUNDLE" data)
results="$data/Documents/preview-e2e"

# Real touches come from idb. Its companion loads SimulatorKit from where Xcode kept it before 27, so it gets its own
# companion pointed at an older Xcode.
IDB_PORT=${IDB_PORT:-10992}
start_idb() {
  local dir
  dir=$(ls -d /Applications/Xcode*.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework 2>/dev/null | tail -1)
  [ -n "$dir" ] || { echo "no Xcode with a SimulatorKit idb can load (needs one older than 27)" >&2; exit 1; }
  DEVELOPER_DIR=${dir%/Library/*} idb_companion --udid "$UDID" --grpc-port "$IDB_PORT" > "$OUT/idb.log" 2>&1 &
  idb_pid=$!
  trap 'kill "$idb_pid" 2>/dev/null || true' EXIT
}
hid() { idb --companion "localhost:$IDB_PORT" ui "$@" --udid "$UDID"; }
# One idb command per line, or `tap-label <text>`: a tap on the element whose accessibility label has that text.
hid_commands() {
  local verb rest center
  while read -r verb rest; do
    if [ "$verb" = tap-label ]; then
      if center=$(hid describe-all < /dev/null | python3 -I "$ROOT/scripts/spike/idb-label-center.py" "$rest"); then hid tap $center < /dev/null; fi
    else
      hid "$verb" $rest < /dev/null
    fi || echo "idb failed on '$verb $rest', see $OUT/idb.log" >&2
  done
}
# The simulator counts as having a hardware keyboard, which keeps the software one away; this brings it up all the same.
software_keyboard() {
  xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool "$1"
  # A new simulator's first keyboard is a tip about sliding over the letters.
  xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
}

# Answers the host's marker files while it runs: screenshots for shot-*, taps and typing for `touch`.
react() {
  local marker
  for marker in "$results"/shot-* "$results"/touch "$results"/appearance "$results"/burst "$results"/burst-stop "$results"/burst-shrink "$results"/burst-shrink-stop "$results"/hid; do
    [ -e "$marker" ] || continue
    case "$(basename "$marker")" in
      # Taken first: the host can ask for the next one as soon as it sees this one.
      appearance)
        local style; style=$(cat "$marker"); rm -f "$marker"
        xcrun simctl ui "$UDID" appearance "$style"
        # The marker is gone already; a newer one written while simctl ran must survive the rm below.
        continue ;;
      # --pane records the screen across a relaunch; the marker holds the pane's frame in points (x y w h window-width).
      burst)
        cp "$marker" "$OUT/pane-burst.region"
        xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/pane-burst.mp4" >/dev/null 2>&1 & burst_pid=$!
        sleep 2 ;;
      # The same, for a refresh with the pane shrunk (the keyboard): evidence to look at, not an assertion.
      burst-shrink)
        xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/pane-burst-shrunk.mp4" >/dev/null 2>&1 & shrink_pid=$!
        sleep 2 ;;
      burst-shrink-stop) kill -INT "${shrink_pid:-0}" 2>/dev/null || true; wait "${shrink_pid:-0}" 2>/dev/null || true ;;
      burst-stop) kill -INT "${burst_pid:-0}" 2>/dev/null || true; wait "${burst_pid:-0}" 2>/dev/null || true ;;
      touch)
        read -r bx by fx fy < "$marker"
        hid tap "$bx" "$by" && sleep 1 && hid tap "$fx" "$fy" && sleep 2 && hid text hello || echo "idb failed, see $OUT/idb.log" >&2 ;;
      hid) hid_commands < "$marker" ;;
      *) sleep 0.5; xcrun simctl io "$UDID" screenshot "$OUT/$mode$suffix-$(basename "$marker").png" >/dev/null 2>&1 ;;
    esac
    rm -f "$marker"
  done
}

# run_host <mode> [extra args] -> waits for DONE, copies the mode's json to $OUT
run_host() {
  local mode=$1; shift
  rm -rf "$results"
  # A host that died mid-build leaves the crash marker, which pauses previews at the next launch: start each run clean.
  local crashed="$data/Library/Application Support/Previews/build-in-progress"
  rm -f "$crashed"
  # The first state it takes is the one after a crash.
  if [ "$mode" = screens ]; then mkdir -p "$(dirname "$crashed")"; : > "$crashed"; fi
  xcrun simctl terminate "$UDID" "$HOST_BUNDLE" >/dev/null 2>&1 || true
  local pid
  pid=$(xcrun simctl launch "$UDID" "$HOST_BUNDLE" -preview-e2e "$mode" "$@" ${EXTRA_LAUNCH_ARGS:-} | awk '{print $NF}')
  for _ in $(seq "$MAX_POLLS"); do
    if [ -f "$results/DONE" ]; then cp "$results/$mode.json" "$OUT/${mode%-resume}$suffix.json"; return 0; fi
    if [ "$mode" = session ] && [ -f "$results/KILLED" ] && ! kill -0 "$pid" 2>/dev/null; then
      # The host left its crash marker, its results so far and what it had typed: carry on in the next launch.
      [ -f "$data/Library/Application Support/Previews/build-in-progress" ] || { echo "FAIL: the host died without its crash marker" >&2; return 1; }
      mode=session-resume
      pid=$(xcrun simctl launch "$UDID" "$HOST_BUNDLE" -preview-e2e "$mode" "$@" ${EXTRA_LAUNCH_ARGS:-} | awk '{print $NF}')
    fi
    if ! kill -0 "$pid" 2>/dev/null && [ ! -f "$results/DONE" ]; then echo "the host process died" >&2; break; fi
    react
    sleep 1
  done
  [ ! -f "$results/stress-current" ] || echo "it was compiling: $(cat "$results/stress-current")" >&2
  echo "FAIL: the host never wrote DONE for '$mode' (crashed, hung, or the mode isn't wired)" >&2; return 1
}

failures=()
fail() { failures+=("$1"); }
field() { python3 -I -c 'import json,sys
v=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."): v=v[int(k)] if isinstance(v,list) else v.get(k)
print("" if v is None else v)' "$1" "$2"; }

finish() {
  if [ ${#failures[@]} -gt 0 ]; then printf 'FAIL: %s\n' "${failures[@]}"; exit 1; fi
  echo "OK sim-preview-e2e ${1:-}"
}

if [ "$mode" != builds ]; then
  case "$mode$suffix" in
    inline-embedded) start_idb ;;
    pane-embedded|screens-embedded) start_idb; software_keyboard false; trap 'kill "$idb_pid" 2>/dev/null || true; software_keyboard true || true' EXIT ;;
  esac
  if [ "$mode$suffix" = relaunch-embedded ]; then
    # The blank gap as pixels show it; scripts/spike/preview-gap.py measures it.
    xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/relaunch.mp4" >/dev/null 2>&1 & recorder=$!
    trap 'kill -INT "$recorder" 2>/dev/null || true' EXIT
  fi
  [ "$mode" != stress ] || host_args+=(-stress-builds "${STRESS_BUILDS:-100}")
  run_host "$mode" ${host_args[@]+"${host_args[@]}"}
  if [ -n "${recorder:-}" ]; then kill -INT "$recorder"; wait "$recorder" || true; trap - EXIT; fi
  python3 -I "$ROOT/scripts/spike/check-preview-e2e.py" "$mode" "$OUT/$mode$suffix.json" | tee "$OUT/$mode$suffix.txt"
  if [ "$mode$suffix" = pane-embedded ]; then
    # The pane's pixels across a relaunch: never blank.
    python3 -I "$ROOT/scripts/spike/pane-blank.py" "$OUT/pane-burst.mp4" $(cat "$OUT/pane-burst.region") | tee -a "$OUT/$mode$suffix.txt" \
      || fail "the pane went blank during a relaunch"
  fi
  finish "$mode$suffix"; exit 0
fi

# The marker each preview of samples/previews/Gallery.swift prints, in source order.
MARKERS=("card private" "card unnamed" "counter count 7 of 3" "badge uikit view" "badge uikit controller" "field" "layout")

run_host builds
r="$OUT/builds.json"
[ "$(field "$r" lastBuildBefore)" = "$(field "$r" lastBuildAfter)" ] || fail "a preview build changed LastBuild"
[ "$(field "$r" sourcesUnchanged)" = True ] || fail "a preview build changed the user's files"
for i in "${!MARKERS[@]}"; do
  if [ "$(field "$r" "builds.$i.status")" != succeeded ]; then fail "preview $i didn't build: $(field "$r" "builds.$i.detail")"; continue; fi
  app=$(field "$r" "builds.$i.appPath"); bid=$(field "$r" "builds.$i.bundleId")
  case "$bid" in *.appwright-preview) ;; *) fail "preview $i installs as $bid" ;; esac
  xcrun simctl uninstall "$UDID" "$bid" >/dev/null 2>&1 || true
  xcrun simctl install "$UDID" "$app"
  console="$OUT/preview-$i.console.txt"
  # simctl's pty output ends when the guest does, so the screenshot and the terminate come from a second process.
  timeout 60 xcrun simctl launch --console-pty --terminate-running-process "$UDID" "$bid" > "$console" 2>&1 &
  launch=$!
  sleep "$GUEST_SECONDS"
  xcrun simctl io "$UDID" screenshot "$OUT/preview-$i.png" >/dev/null 2>&1
  xcrun simctl terminate "$UDID" "$bid" >/dev/null 2>&1 || fail "preview $i wasn't running"
  wait "$launch" || true
  grep -qF "PREVIEW-E2E ${MARKERS[$i]}" "$console" || fail "preview $i never printed '${MARKERS[$i]}' ($console)"
  ! grep -qF "app entry ran" "$console" || fail "preview $i ran the app's own entry point"
  xcrun simctl uninstall "$UDID" "$bid" >/dev/null 2>&1 || true
done
finish builds
