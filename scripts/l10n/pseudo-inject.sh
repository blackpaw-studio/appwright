#!/usr/bin/env bash
# Adds an en-XA (⟦…⟧) language, compiled from the string catalogs, to a built simulator app: the app, its extensions
# and the package resource bundles inside both. Install the app afterwards (no re-sign needed on the simulator) and
# launch it with `-AppleLanguages "(en-XA)"`. The widget takes the system language instead of launch arguments.
#
# usage: pseudo-inject.sh <App.app>
#   AGENTKIT_DIR  agentkit-swift sources matching the build (default: work/build/dd/SourcePackages/checkouts/agentkit-swift)
set -euo pipefail
APP=${1:?usage: pseudo-inject.sh <App.app>}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
AGENTKIT=${AGENTKIT_DIR:-"$ROOT/work/build/dd/SourcePackages/checkouts/agentkit-swift"}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
WIDGET="PlugIns/AppwrightActivity.appex"
n=0

fail() { echo "pseudo-inject: $*" >&2; exit 1; }
[ -d "$APP" ] || fail "no app at $APP"

inject() {  # inject <catalog> <bundle dir>...
  local catalog=$1 name dest; shift
  [ -f "$catalog" ] || fail "no catalog at $catalog"
  n=$((n + 1)); name=$(basename "$catalog")
  mkdir -p "$TMP/$n/out"
  python3 -I "$ROOT/scripts/l10n/pseudo.py" "$catalog" "$TMP/$n/$name"
  xcrun xcstringstool compile "$TMP/$n/$name" --output-directory "$TMP/$n/out" >/dev/null
  for dest in "$@"; do
    [ -d "$dest" ] || fail "no bundle at $dest"
    mkdir -p "$dest/en-XA.lproj"
    # A catalog with nothing to translate compiles to nothing.
    if [ -d "$TMP/$n/out/en-XA.lproj" ]; then cp -R "$TMP/$n/out/en-XA.lproj/." "$dest/en-XA.lproj/"; fi
  done
}

inject_package() {  # inject_package <catalog> <Package_Target.bundle name>: every copy, in the app and its extensions
  local found=() bundle
  while IFS= read -r bundle; do found+=("$bundle"); done < <(find "$APP" -type d -name "$2")
  [ ${#found[@]} -gt 0 ] || fail "no $2 in $APP"
  inject "$1" "${found[@]}"
}

# A bundle's strings only switch language when the process's main bundle has that language too, so the app and the
# widget each need an en-XA.lproj of their own.
inject "$ROOT/host/Resources/Localizable.xcstrings" "$APP"
inject "$ROOT/host/Resources/InfoPlist.xcstrings" "$APP"
inject "$ROOT/host/Resources/AppShortcuts.xcstrings" "$APP"
inject "$ROOT/host/ActivityUI/Activity.xcstrings" "$APP" "$APP/$WIDGET"
inject "$ROOT/host/LiveProcess/InfoPlist.xcstrings" "$APP/PlugIns/LiveProcess.appex"
inject_package "$ROOT/host/EditRunKit/Sources/EditRunKit/Resources/Localizable.xcstrings" EditRunKit_EditRunKit.bundle
for target in AgentKit AgentKitUI AgentActivityModel; do
  inject_package "$AGENTKIT/Sources/$target/Resources/Localizable.xcstrings" "AgentKit_$target.bundle"
done
echo "pseudo-inject: added en-XA to $APP"
