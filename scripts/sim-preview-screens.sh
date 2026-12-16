#!/usr/bin/env bash
# Screenshots of every state of the preview pane, from real builds and guests (`sim-preview-e2e.sh --screens`): light,
# dark, and light at the largest accessibility text size. Run it once on an iPhone and once on an iPad.
#
# usage: sim-preview-screens.sh <udid> <iphone|ipad>   (APP overrides where the Debug app is)
# Writes work/dist/screens/live-previews/<device>-<look>-<state>.png.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
export UDID=${1:?udid}
DEVICE=${2:?iphone or ipad}
TAKEN="$ROOT/work/dist/sim-guests/previews"
SHOTS="$ROOT/work/dist/screens/live-previews"
LARGEST=accessibility-extra-extra-extra-large
mkdir -p "$SHOTS"
xcrun simctl bootstatus "$UDID" -b >/dev/null

restore() { xcrun simctl ui "$UDID" appearance light; xcrun simctl ui "$UDID" content_size large; }
trap restore EXIT

take() {  # take <look> <appearance> <content size>
  xcrun simctl ui "$UDID" appearance "$2"
  xcrun simctl ui "$UDID" content_size "$3"
  rm -f "$TAKEN"/screens-embedded-shot-*.png
  "$ROOT/scripts/sim-preview-e2e.sh" --screens --embedded
  local shot
  for shot in "$TAKEN"/screens-embedded-shot-*.png; do
    cp "$shot" "$SHOTS/$DEVICE-$1-${shot##*screens-embedded-shot-}"
  done
}

status=0
for look in ${LOOKS:-light dark ax5}; do
  case "$look" in
    light) take light light large || status=1 ;;
    dark) take dark dark large || status=1 ;;
    ax5) take ax5 light "$LARGEST" || status=1 ;;
  esac
done
exit $status
