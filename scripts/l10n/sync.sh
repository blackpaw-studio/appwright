#!/usr/bin/env bash
# Keeps Appwright's string catalogs in step with the source (agentkit-swift has its own).
#
#   scripts/l10n/sync.sh          build, then add new keys to the catalogs and mark unused ones stale
#   scripts/l10n/sync.sh --check  change nothing; fail if a catalog is out of date or holds a stale key, if the widget
#                                 has text outside the Activity table, or if InfoPlist.xcstrings and project.yml differ
#
# The keys come from the compiler's .stringsdata files of a simulator build (under your heavy-job queue on a shared
# host). Files that stay English (scope.py) add no keys. InfoPlist.xcstrings is written by hand: check-infoplist.py.
# Needs the build inputs of docs/building.md 7b. DERIVED_DATA (default work/build/dd) is reused between runs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "$ROOT"
DERIVED=${DERIVED_DATA:-"$ROOT/work/build/dd"}

check=0
case "${1:-}" in
  "") ;;
  --check) check=1 ;;
  *) echo "usage: scripts/l10n/sync.sh [--check]" >&2; exit 2 ;;
esac

WORK="$(mktemp -d "${TMPDIR:-/tmp}/l10n-sync.XXXXXX")"
# An xcodebuild of the app project adds the app's pins to EditRunKit's resolved file: put it back.
RESOLVED=host/EditRunKit/Package.resolved
cp "$RESOLVED" "$WORK/Package.resolved"
trap 'cp "$WORK/Package.resolved" "$RESOLVED"; rm -rf "$WORK"' EXIT

echo "l10n-sync: building" >&2
(cd host && xcodegen generate >/dev/null)
xcodebuild build -quiet -project host/OnDeviceSwift.xcodeproj -scheme OnDeviceSwift \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" ARCHS=arm64 >"$WORK/build.log" 2>&1 \
  || { cat "$WORK/build.log" >&2; exit 1; }

# The .stringsdata files of one build target, for sources under the given roots that exist and aren't English-only
# (incremental builds keep the data of deleted files).
stringsdata() {  # stringsdata <project> <target> <root>...
  python3 -I - "$ROOT" "$DERIVED/Build/Intermediates.noindex" "$@" <<'PY'
import json, pathlib, sys
root, intermediates = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
project, target, roots = sys.argv[3], sys.argv[4], [root / r for r in sys.argv[5:]]
sys.path.insert(0, str(root / "scripts/l10n"))
import scope
for folder in (f"{target}.build", f"{target}-t.build"):
    for data in sorted(intermediates.glob(f"{project}.build/*/{folder}/Objects-normal/*/*.stringsdata")):
        source = pathlib.Path(json.loads(data.read_text()).get("source", ""))
        if (source.is_file() and any(source.is_relative_to(r) for r in roots)
                and scope.in_scope(source.relative_to(root).as_posix())):
            print(data)
PY
}

APP_ROOTS=(host/Sources host/ActivityUI host/Shared)
WIDGET_ROOTS=(host/OnDeviceSwiftActivity/Sources host/ActivityUI host/Shared)
stringsdata OnDeviceSwift OnDeviceSwift "${APP_ROOTS[@]}" >"$WORK/app.list"
stringsdata OnDeviceSwift OnDeviceSwiftActivity "${WIDGET_ROOTS[@]}" >"$WORK/widget.list"
stringsdata EditRunKit EditRunKit host/EditRunKit/Sources/EditRunKit >"$WORK/package.list"
cat "$WORK/app.list" "$WORK/widget.list" >"$WORK/activity.list"

fail=0
sync_catalog() {  # sync_catalog <catalog> <list>
  local catalog=$1 list=$2 synced=$1 args=() file
  # Syncing against nothing would mark every key stale, so a missing build output is an error.
  [[ -s "$list" ]] || { echo "l10n-sync: no .stringsdata for $catalog under $DERIVED" >&2; exit 1; }
  while IFS= read -r file; do args+=(--stringsdata "$file"); done <"$list"
  if ((check)); then
    # The copy keeps the file name: sync reads the table name from it.
    mkdir -p "$WORK/$(dirname "$catalog")"
    synced="$WORK/$catalog"
    cp "$catalog" "$synced"
  fi
  xcrun xcstringstool sync "$synced" "${args[@]}"
  if ((check)) && ! diff -u --label "$catalog" --label "$catalog (synced)" "$catalog" "$synced"; then
    echo "l10n-sync: $catalog is out of date; run scripts/l10n/sync.sh" >&2
    fail=1
  fi
  if grep -q '"extractionState" *: *"stale"' "$synced"; then
    echo "l10n-sync: $catalog has stale keys (no longer in the source); remove them" >&2
    if ((check)); then fail=1; fi
  fi
}

sync_catalog host/Resources/Localizable.xcstrings "$WORK/app.list"
sync_catalog host/ActivityUI/Activity.xcstrings "$WORK/activity.list"
sync_catalog host/EditRunKit/Sources/EditRunKit/Resources/Localizable.xcstrings "$WORK/package.list"

# The widget's bundle has no Localizable table: its text needs `tableName: "Activity"` (or `table:`).
if ! python3 -I - "$WORK/widget.list" <<'PY'
import json, pathlib, sys
missing = []
for name in pathlib.Path(sys.argv[1]).read_text().splitlines():
    data = json.loads(pathlib.Path(name).read_text())
    missing += [f"{data['source']}: {entry['key']}" for entry in data.get("tables", {}).get("Localizable", [])]
for line in missing:
    print(f"l10n-sync: widget text outside the Activity table: {line}", file=sys.stderr)
sys.exit(1 if missing else 0)
PY
then if ((check)); then fail=1; fi; fi

if ((check)); then python3 -I scripts/l10n/check-infoplist.py || fail=1; fi
exit "$fail"
