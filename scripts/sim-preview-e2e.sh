#!/usr/bin/env bash
# Live previews spike e2e on the real in-app pipeline. The host app (`-preview-e2e <mode>`, DEBUG) does the work and
# writes Documents/preview-e2e/<mode>.json, then DONE; a missing DONE means it crashed or hung.
#
#   default   builds every #Preview of samples/previews, then installs each guest with simctl, checks the marker it prints
#             and screenshots it.
#   --inline     hosts a preview in a pane and a sheet, resizes them, and checks a normal Run still gets the cover. With
#                --embedded it also taps and types into the guest with idb.
#   --relaunch   20 edit -> build -> relaunch cycles
#   --stress     100 builds of half-typed sources in one host process
#   --timing     a warm-up, then 5 timed edits
#   --embedded   (with --inline, --relaunch or --timing) runs guests in LiveProcess, not the simulator's stub runtime
#
# Output: work/dist/sim-guests/previews/. Needs the sim app from docs/building.md 7b (APP overrides where it is).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=$(cat "$ROOT/work/sim-udid")
HOST_BUNDLE=studio.blackpaw.appwright
APP=${APP:-$ROOT/work/build/dd/Build/Products/Debug-iphonesimulator/Appwright.app}
OUT="$ROOT/work/dist/sim-guests/previews"
MAX_POLLS=${MAX_POLLS:-600}
GUEST_SECONDS=${GUEST_SECONDS:-6}

mode=builds; host_args=(); suffix=""
for arg in "$@"; do
  case "$arg" in
    --inline|--relaunch|--stress|--timing) mode=${arg#--} ;;
    --embedded) host_args+=(-embedded-runtime); suffix=-embedded ;;
    *) echo "unknown arg $arg" >&2; exit 2 ;;
  esac
done

mkdir -p "$OUT"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
data=$(xcrun simctl get_app_container "$UDID" "$HOST_BUNDLE" data)
results="$data/Documents/preview-e2e"

# Answers the host's marker files while it runs: screenshots for shot-*, taps and typing for `touch`.
react() {
  local marker
  for marker in "$results"/shot-* "$results"/touch; do
    [ -e "$marker" ] || continue
    case "$(basename "$marker")" in
      touch)
        read -r bx by fx fy < "$marker"
        idb ui tap --udid "$UDID" "$bx" "$by"; sleep 1
        idb ui tap --udid "$UDID" "$fx" "$fy"; sleep 2
        idb ui text --udid "$UDID" hello ;;
      *) sleep 0.5; xcrun simctl io "$UDID" screenshot "$OUT/$mode$suffix-$(basename "$marker").png" >/dev/null 2>&1 ;;
    esac
    rm -f "$marker"
  done
}

# run_host <mode> [extra args] -> waits for DONE, copies the mode's json to $OUT
run_host() {
  local mode=$1; shift
  rm -rf "$results"
  xcrun simctl terminate "$UDID" "$HOST_BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$HOST_BUNDLE" -preview-e2e "$mode" "$@" >/dev/null
  for _ in $(seq "$MAX_POLLS"); do
    if [ -f "$results/DONE" ]; then cp "$results/$mode.json" "$OUT/$mode$suffix.json"; return 0; fi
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
  run_host "$mode" ${host_args[@]+"${host_args[@]}"}
  python3 -I "$ROOT/scripts/spike/check-preview-e2e.py" "$mode" "$OUT/$mode$suffix.json" | tee "$OUT/$mode$suffix.txt"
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
