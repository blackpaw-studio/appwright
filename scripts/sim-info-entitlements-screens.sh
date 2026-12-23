#!/usr/bin/env bash
# Info screen screenshots (a project's Info.plist and App.entitlements, #7) via `-ui-demo`, in light, dark and light at AX5
# (accessibility-extra-extra-extra-large), plus light and AX5 scrolled to the end.
# Scenes: info-entitlements (filled), -empty (a project without the files), -error (files that don't parse) and -locked
# (the agent is working).
# Each is taken as it ships and, as <scene>-on, with `-show-entitlements`, which adds the entitlements section.
# Writes work/dist/screens/<scene>[-on]-{light,dark,bottom,ax5,ax5-bottom}.png and prints each path.
#
# usage: sim-info-entitlements-screens.sh [scene ...]   (expects the Debug app installed on work/sim-udid; default: every scene;
#        STATES="off" or "on" takes one state, SIM_UDID another simulator, so the two states can run side by side)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=${SIM_UDID:-$(cat "$ROOT/work/sim-udid")}
BUNDLE=studio.blackpaw.appwright
SHOTS=${SHOTS_DIR:-"$ROOT/work/dist/screens"}
SETTLE_SECONDS=${SETTLE:-5}
STATES=${STATES:-off on}
AX5=accessibility-extra-extra-extra-large
SCENES=(info-entitlements info-entitlements-empty info-entitlements-error info-entitlements-locked)
[ $# -gt 0 ] && SCENES=("$@")
mkdir -p "$SHOTS"

cleanup() {
  xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
  xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

shoot() {  # shoot <scene> <appearance> <content size> <file name> [extra launch args]
  local scene=$1 appearance=$2 size=$3 name=$4
  shift 4
  xcrun simctl ui "$UDID" appearance "$appearance" >/dev/null
  xcrun simctl ui "$UDID" content_size "$size" >/dev/null
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE" -ui-demo "$scene" "$@" >/dev/null
  sleep "$SETTLE_SECONDS"
  xcrun simctl io "$UDID" screenshot "$SHOTS/$name.png" >/dev/null 2>&1
  echo "$SHOTS/$name.png"
}

for scene in "${SCENES[@]}"; do
  for state in $STATES; do
    name=$scene; args=()
    [ "$state" = on ] && { name=$scene-on; args=(-show-entitlements); }
    shoot "$scene" light large "$name-light" ${args[@]+"${args[@]}"}
    shoot "$scene" light large "$name-bottom" ${args[@]+"${args[@]}"} -ui-demo-scroll-bottom
    shoot "$scene" dark large "$name-dark" ${args[@]+"${args[@]}"}
    shoot "$scene" light "$AX5" "$name-ax5" ${args[@]+"${args[@]}"}
    shoot "$scene" light "$AX5" "$name-ax5-bottom" ${args[@]+"${args[@]}"} -ui-demo-scroll-bottom
  done
done
