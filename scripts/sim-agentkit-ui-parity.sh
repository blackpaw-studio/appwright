#!/usr/bin/env bash
# Parity capture for the AgentKitUI extraction: every `agent*` UIDemo scene (enumerated from the enum, not a hand-written
# list) in light, dark and light at AX5. Run it once before the extraction and once after, then pixel-diff the two dirs.
# Writes <outdir>/<scene>-{light,dark,ax5}.png.
#
# usage: sim-agentkit-ui-parity.sh <outdir>
#   SIM_UDID=<udid>   simulator to use (default: work/sim-udid); the Debug app must already be installed on it
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:?usage: sim-agentkit-ui-parity.sh <outdir>}
UDID=${SIM_UDID:-$(cat "$ROOT/work/sim-udid")}
BUNDLE=studio.blackpaw.appwright
SETTLE_SECONDS=${SETTLE_SECONDS:-6}
MIN_PNG_BYTES=20000   # a blank/black launch frame compresses far below this
SCENES_FILE="$ROOT/host/Sources/UI/UIDemo.swift"
mkdir -p "$OUT"

cleanup() {
  xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
  xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --cellularMode active --cellularBars 4 --wifiMode active --wifiBars 3 --operatorName "" >/dev/null

# shoot <scene> <appearance> <content size> <file name>: same launch/settle/screenshot as sim-agent-review-screens.sh.
shoot() {
  xcrun simctl ui "$UDID" appearance "$2" >/dev/null
  xcrun simctl ui "$UDID" content_size "$3" >/dev/null
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -ui-demo "$1" ${EXTRA_LAUNCH_ARGS:-} >/dev/null
  sleep "$SETTLE_SECONDS"
  xcrun simctl io "$UDID" screenshot "$OUT/$4.png" >/dev/null 2>&1
}

is_blank() { [ ! -s "$1" ] || [ "$(stat -f %z "$1")" -lt "$MIN_PNG_BYTES" ]; }

capture() {  # capture <scene> <appearance> <content size> <variant>; one retry on a blank frame
  local name="$1-$4" file="$OUT/$1-$4.png"
  shoot "$1" "$2" "$3" "$name"
  if is_blank "$file"; then shoot "$1" "$2" "$3" "$name"; fi
  if is_blank "$file"; then echo "BLANK $name" >&2; FAILED+=("$name"); else echo "$name.png"; fi
}

FAILED=()
SCENES=$(grep -oE '= "agent[a-z0-9-]*"' "$SCENES_FILE" | sed -E 's/= "(.*)"/\1/' | sort -u)
for scene in $SCENES; do
  capture "$scene" light large light
  capture "$scene" dark large dark
  capture "$scene" light accessibility-extra-extra-extra-large ax5
done
xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1 || true

echo "scenes: $(echo "$SCENES" | wc -l | tr -d ' '), failed: ${#FAILED[@]}"
[ ${#FAILED[@]} -eq 0 ] || { printf 'blank: %s\n' "${FAILED[@]}" >&2; exit 1; }
