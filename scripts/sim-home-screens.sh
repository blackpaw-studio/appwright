#!/usr/bin/env bash
# Apps home screen and icon screenshots, light, dark and AX5, via -ui-demo scenes. Writes
# work/dist/screens/home-<name>-<mode>.png. The names ending in -image, -crop and -small are the same scenes with an image icon
# (`UIDemo+Icon.swift`).
#
# No long-press menu shot: simctl can't long-press, and idb's HID needs SimulatorKit.framework, which Xcode 27 no
# longer ships. There is deliberately no stand-in scene (a faked menu is not the real thing).
#
# usage: sim-home-screens.sh [name...]   (expects the Debug app installed on work/sim-udid; all names by default)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=$(cat "$ROOT/work/sim-udid")
BUNDLE=studio.blackpaw.appwright
SHOTS="$ROOT/work/dist/screens"
AX5=accessibility-extra-extra-extra-large
mkdir -p "$SHOTS"

cleanup() {
  xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
  xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

scene_args() {  # the launch arguments for a name
  case $1 in
    edit-icon-crop) echo "edit-icon -icon-pick crop" ;;
    edit-icon-small) echo "edit-icon -icon-pick small" ;;
    *-image) echo "${1%-image} -image-icon" ;;
    *) echo "$1" ;;
  esac
}

settle() {  # apps-grid launches an app on the stub runtime and backgrounds it first
  case $1 in apps-grid*) echo 9 ;; *) echo 5 ;; esac
}

[ $# -gt 0 ] || set -- apps-grid apps-empty edit-icon apps-grid-image list-image edit-icon-image edit-icon-crop edit-icon-small
for mode in light dark ax5; do
  case $mode in
    light) appearance=light; size=large ;;
    dark) appearance=dark; size=large ;;
    ax5) appearance=light; size=$AX5 ;;
  esac
  xcrun simctl ui "$UDID" appearance "$appearance" >/dev/null
  xcrun simctl ui "$UDID" content_size "$size" >/dev/null
  for name in "$@"; do
    xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
    # shellcheck disable=SC2046  # several arguments on purpose
    xcrun simctl launch "$UDID" "$BUNDLE" -ui-demo $(scene_args "$name") ${EXTRA_LAUNCH_ARGS:-} >/dev/null
    sleep "$(settle "$name")"
    xcrun simctl io "$UDID" screenshot "$SHOTS/home-$name-$mode.png" >/dev/null 2>&1
    echo "home-$name-$mode.png"
  done
done
