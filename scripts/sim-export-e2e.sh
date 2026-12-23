#!/usr/bin/env bash
# Export e2e: launch the installed Debug app with -export-e2e, which builds a project through the real
# BuildService, launches it once, then exports it twice through the packaging code the sheet uses. This script unpacks
# the second .ipa into work/dist/sim-runs/export-e2e/unzipped/ and checks the archive, the Mach-O type, the plist, the
# usage strings against the installed host's own Info.plist, and the icon files. Any failing check exits non-zero.
# The scenario patches the installed copy to MH_DYLIB first, as LiveContainer does on a device; the export must still
# be MH_EXECUTE because it reads the pristine snapshot.
# The same build is then exported with an App.entitlements in the project, and codesign checks what the executable carries.
# And with an AppIcon.png, whose colours must be in all four icon files.
# A second launch (-entitlements-probe-e2e, real guest runtime) imports, runs, screenshots and exports the two projects of
# samples/entitlements-probe; its results go to work/dist/sim-runs/export-e2e/probes/.
#
# usage: sim-export-e2e.sh   (expects the Debug app installed on work/sim-udid)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=$(cat "$ROOT/work/sim-udid")
BUNDLE=studio.blackpaw.appwright
OUT="$ROOT/work/dist/sim-runs/export-e2e"
POLL_SECONDS=1
MAX_POLLS=900
FAILS=0

pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; FAILS=$((FAILS + 1)); }
check() {  # check <description> <command...>
  local description=$1; shift
  if "$@" >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/export-e2e.XXXXXX")
trap 'rm -rf "$SCRATCH"' EXIT

wait_for() {  # wait_for <file> <what>
  for _ in $(seq $MAX_POLLS); do
    [ -f "$1" ] && return
    sleep $POLL_SECONDS
  done
  echo "export e2e: $2 never appeared (crash/timeout)"
  exit 1
}

# Unpacks an .ipa and prints the path of a copy of its executable. A copy outside the .app, because codesign judges a main
# executable in place as a whole bundle, and an exported bundle has no resource seal until a signer adds one.
unpack_executable() {  # unpack_executable <ipa> <name>
  local out="$SCRATCH/$2" app
  mkdir "$out"
  ditto -x -k "$1" "$out/ipa"
  app=$(echo "$out"/ipa/Payload/*.app)
  cp "$app/$(plutil -extract CFBundleExecutable raw "$app/Info.plist")" "$out/executable"
  echo "$out/executable"
}

# check_entitlements <description> <executable> <expected JSON>: exactly these, in both the XML and the DER form.
check_entitlements() {
  codesign -d --entitlements - --xml "$2" >"$SCRATCH/xml.plist" 2>/dev/null || true
  check "$1: codesign shows exactly the expected entitlements" python3 -I - "$SCRATCH/xml.plist" "$3" <<'PY'
import json, plistlib, sys
sys.exit(0 if plistlib.load(open(sys.argv[1], "rb")) == json.loads(sys.argv[2]) else 1)
PY
  codesign -d --entitlements - --der "$2" >"$SCRATCH/entitlements.der" 2>/dev/null || true
  check "$1: the DER copy names the same keys" python3 -I - "$SCRATCH/entitlements.der" "$3" <<'PY'
import json, sys
der, expected = open(sys.argv[1], "rb").read(), json.loads(sys.argv[2])
left_out = (b"get-task-allow", b"studio.blackpaw.number")
sys.exit(0 if all(key.encode() in der for key in expected) and not any(key in der for key in left_out) else 1)
PY
  check "$1: codesign --verify --strict passes" codesign --verify --strict "$2"
}

data=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
host_app=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" app)
e2e="$data/Documents/export-e2e"
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
rm -rf "$e2e"
xcrun simctl launch "$UDID" "$BUNDLE" -export-e2e >/dev/null

wait_for "$e2e/DONE" DONE
rm -rf "$OUT"; mkdir -p "$OUT"
cp -R "$e2e/." "$OUT/"
JSON="$OUT/export-e2e.json"

jget() { python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print("" if v is None else v)' "$JSON" "$1"; }
error=$(jget error)
[ -z "$error" ] || { echo "FAIL  scenario error: $error"; exit 2; }
ipa="$OUT/$(jget ipaName)"
bundle_id=$(jget bundleID)
echo "ipa=$(basename "$ipa") bundleID=$bundle_id installedBuild=$(jget installedBuildNumber) versions=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["versions"])' "$JSON")"

# The installed copy. On a device LiveContainer patches it in place into an MH_DYLIB; the simulator never does, so the
# scenario patches the file type itself (2 = MH_EXECUTE, 6 = MH_DYLIB) before exporting. The export must still be an
# executable, because it comes from the pristine snapshot, not from this copy.
installed="$data/Documents/Applications/$bundle_id.app"
installed_exe="$installed/$(plutil -extract CFBundleExecutable raw "$installed/Info.plist")"
check "installed copy was MH_EXECUTE before the patch" test "$(jget installedFileTypeBefore)" = "2"
check "scenario patched the installed copy to MH_DYLIB" test "$(jget installedFileTypeAfterPatch)" = "6"
check "installed copy is MH_DYLIB on disk (patched, as LiveContainer leaves it)" bash -c "otool -hv '$installed_exe' | grep -q DYLIB"
check "installed Info.plist has no LC* keys" bash -c "! plutil -convert xml1 -o - '$installed/Info.plist' | grep -q '<key>LC'"
pristine="$data/Documents/Pristine/$bundle_id.app"
pristine_exe="$pristine/$(plutil -extract CFBundleExecutable raw "$pristine/Info.plist")"
check "pristine snapshot is still MH_EXECUTE" bash -c "otool -hv '$pristine_exe' | grep -q EXECUTE"

# The archive.
check "unzip -t" unzip -tq "$ipa"
rm -rf "$OUT/unzipped"; mkdir -p "$OUT/unzipped"
ditto -x -k "$ipa" "$OUT/unzipped"
apps=("$OUT"/unzipped/Payload/*.app)
if [ ${#apps[@]} -eq 1 ] && [ -d "${apps[0]}" ]; then pass "exactly one Payload/*.app"; else fail "exactly one Payload/*.app (${#apps[@]})"; fi
app="${apps[0]}"
plist="$app/Info.plist"
exe_name=$(plutil -extract CFBundleExecutable raw "$plist")
exe="$app/$exe_name"

check "exported executable is MH_EXECUTE" bash -c "otool -hv '$exe' | grep -q EXECUTE"
check "exported Info.plist has no LC* keys" bash -c "! plutil -convert xml1 -o - '$plist' | grep -q '<key>LC'"
check "executable is mode 755 in the archive" bash -c "zipinfo '$ipa' | grep -E '^-rwxr-xr-x.*/$exe_name\$'"
check "bundle ID unchanged" test "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$bundle_id"
check "CFBundleDisplayName is the project name" test "$(plutil -extract CFBundleDisplayName raw "$plist")" = "$(jget projectName)"

version=$(plutil -extract CFBundleVersion raw "$plist")
check "CFBundleVersion is N.M ($version)" bash -c "[[ '$version' =~ ^[0-9]+\\.[0-9]+\$ ]]"
check "two exports of one build rise" python3 - "$JSON" <<'PY'
import json, sys
v = json.load(open(sys.argv[1]))["versions"]
key = lambda s: tuple(int(p) for p in s.split("."))
sys.exit(0 if len(v) == 2 and key(v[1]) > key(v[0]) else 1)
PY
check "plist version matches the last export" test "$version" = "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["versions"][-1])' "$JSON")"
check "CFBundleShortVersionString is 1.0" test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "1.0"
check "iPhone CFBundleIconFiles" test "$(plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconFiles.0 raw "$plist")" = "AppIcon60x60"
check "iPad CFBundleIconFiles" test "$(plutil -extract 'CFBundleIcons~ipad.CFBundlePrimaryIcon.CFBundleIconFiles.2' raw "$plist")" = "AppIcon83.5x83.5"

# Usage strings equal the installed host's own.
check "every host NS*UsageDescription is in the export, same text" python3 - "$host_app/Info.plist" "$plist" <<'PY'
import plistlib, sys
host = plistlib.load(open(sys.argv[1], "rb"))
exported = plistlib.load(open(sys.argv[2], "rb"))
keys = [k for k, v in host.items() if k.startswith("NS") and k.endswith("UsageDescription") and isinstance(v, str) and v]
print(f"{len(keys)} usage keys", file=sys.stderr)
sys.exit(0 if len(keys) >= 14 and all(exported.get(k) == host[k] for k in keys) else 1)
PY

# Staleness guard: the sheet's three states, then a rebuild that installs without launching.
check "up to date right after the run" test "$(jget freshnessAfterRun)" = "upToDate"
check "a source edit makes the saved build stale" test "$(jget freshnessAfterEdit)" = "changed"
check "rebuild for export succeeds" test "$(jget rebuildResult)" = "installed"
check "the rebuild installed a newer build" python3 - "$JSON" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
sys.exit(0 if j.get("buildNumberAfterRun") and j.get("buildNumberAfterRebuild") and j["buildNumberAfterRebuild"] > j["buildNumberAfterRun"] else 1)
PY
check "up to date again after the rebuild" test "$(jget freshnessAfterRebuild)" = "upToDate"
check "the rebuild did not launch the app" test "$(jget launchedBuildAfterRebuild)" = "$(jget launchedBuildBeforeRebuild)" -a "$(jget appRunningAfterRebuild)" = "False"
check "a snapshot with no sidecar is unknown, never up to date" test "$(jget freshnessWithoutStamp)" = "unknown"

# Icons.
for spec in "AppIcon60x60@2x.png:120" "AppIcon60x60@3x.png:180" "AppIcon76x76@2x.png:152" "AppIcon83.5x83.5@2x.png:167"; do
  name=${spec%%:*}; px=${spec#*:}
  check "$name is ${px}x${px}" bash -c "[ \"\$(sips -g pixelWidth -g pixelHeight '$app/$name' | awk '/pixel(Width|Height)/{print \$2}' | tr '\n' ' ')\" = '$px $px ' ]"
done

# An image icon: the same build again with an AppIcon.png, green on the left and white (it was transparent) on the right.
check "a bad AppIcon.png only warns in the build log" test -n "$(jget badIconWarning)"
image_ipa="$OUT/image-icon/$(jget imageIconIPAName)"
rm -rf "$OUT/image-icon/unzipped"
ditto -x -k "$image_ipa" "$OUT/image-icon/unzipped"
check "every icon in the image export is the image, at its exact size and opaque" python3 -I - "$OUT"/image-icon/unzipped/Payload/*.app <<'PY'
import pathlib, struct, sys, zlib
SIZES = {"AppIcon60x60@2x.png": 120, "AppIcon60x60@3x.png": 180, "AppIcon76x76@2x.png": 152, "AppIcon83.5x83.5@2x.png": 167}

def rows(path):
    """An 8-bit RGB PNG's rows, unfiltered. Any other colour type (alpha) raises."""
    data, at, idat, header = path.read_bytes(), 8, b"", None
    while at < len(data):
        length, kind = struct.unpack(">I4s", data[at:at + 8])
        body = data[at + 8:at + 8 + length]
        header = struct.unpack(">IIBBBBB", body) if kind == b"IHDR" else header
        idat += body if kind == b"IDAT" else b""
        at += length + 12
    width, height, depth, color, _, _, interlace = header
    assert (depth, color, interlace) == (8, 2, 0), f"{path.name}: {header}"
    raw, stride, previous, out = zlib.decompress(idat), width * 3, bytearray(width * 3), []
    for y in range(height):
        start = y * (stride + 1)
        kind, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            a, b, c = (line[i - 3] if i >= 3 else 0), previous[i], (previous[i - 3] if i >= 3 else 0)
            nearest = min((abs(b - c), 0, a), (abs(a - c), 1, b), (abs(a + b - 2 * c), 2, c))[2]
            line[i] = (line[i] + (0, a, b, (a + b) // 2, nearest)[kind]) & 255
        out.append(line)
        previous = line
    return width, height, out

for name, side in SIZES.items():
    width, height, lines = rows(pathlib.Path(sys.argv[1]) / name)
    middle = lines[side // 2]
    pixel = lambda x: tuple(middle[x * 3:x * 3 + 3])
    assert (width, height) == (side, side), name
    left, right = pixel(side // 4), pixel(side * 3 // 4)
    assert left[0] < 12 and left[1] > 243 and left[2] < 12 and right == (255, 255, 255), f"{name}: {left} {right}"
PY
check "AppIcon.png itself is not in the archive" bash -c "! zipinfo -1 '$image_ipa' | grep -q '/AppIcon.png\$'"
check "the archives hold the same files with and without an image icon" bash -c \
  "diff <(zipinfo -1 '$ipa' | sort) <(zipinfo -1 '$image_ipa' | sort)"

# Entitlements. Every export above came from the pristine snapshot, so its executable must still be the one the first
# exports carried, byte for byte.
GROUPS_KEY='"com.apple.security.application-groups": ["group.studio.blackpaw.probe"], "com.apple.developer.game-center": true'
check "without App.entitlements the executable is exported as built" cmp "$exe" "$pristine_exe"
check "adding App.entitlements doesn't make the build stale" test "$(jget freshnessWithEntitlements)" = "upToDate"
check "a malformed App.entitlements stops the export" bash -c "[[ \"$(jget malformedEntitlementsError)\" == *App.entitlements* ]]"
entitled_ipa="$OUT/entitled/$(jget entitledIPAName)"
entitled=$(unpack_executable "$entitled_ipa" entitled)
check_entitlements "entitled export" "$entitled" "{$GROUPS_KEY}"
check "entitled export is signed for the bundle ID" bash -c "codesign -dv '$entitled' 2>&1 | grep -qx 'Identifier=$bundle_id'"
check "entitled export is MH_EXECUTE" bash -c "otool -hv '$entitled' | grep -q EXECUTE"
check "App.entitlements itself is not in the archive" bash -c "! zipinfo -1 '$entitled_ipa' | grep -q entitlements"
check "the archives hold the same files with and without entitlements" bash -c \
  "diff <(zipinfo -1 '$ipa' | sort) <(zipinfo -1 '$entitled_ipa' | sort)"
codesign -d --entitlements - "$entitled" 2>&1 | sed 's/^/      /'

# The probes, through import, a real guest and export.
probes="$data/Documents/entitlements-probe-e2e"
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
rm -rf "$probes"; mkdir -p "$probes/in" "$OUT/probes"
"$ROOT/scripts/make-entitlements-probes.sh" "$probes/in" >/dev/null
xcrun simctl launch "$UDID" "$BUNDLE" -entitlements-probe-e2e -embedded-runtime >/dev/null
for name in "Probe A" "Probe B"; do
  wait_for "$probes/$name.running" "$name"
  sleep 2  # its first frame, after the launch settles
  xcrun simctl io "$UDID" screenshot "$OUT/probes/$name.png" >/dev/null 2>&1
  touch "$probes/$name.shot"
done
wait_for "$probes/DONE" "the probes' DONE"
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
cp -R "$probes/." "$OUT/probes/"
cat "$OUT/probes/entitlements-probe-e2e.json"; echo
for name in "Probe A" "Probe B"; do
  check "$name imports cleanly, builds and launches in the real guest runtime" python3 -I - "$OUT/probes/entitlements-probe-e2e.json" "$name" <<'PY'
import json, sys
entry = next(e for e in json.load(open(sys.argv[1])) if e.get("name") == sys.argv[2])
sys.exit(0 if entry["importIsClean"] and entry["hasEntitlements"] and not entry["buildErrors"]
         and entry["launchOutcome"] == "launched" and entry["runtime"] == "embedded" and not entry.get("error") else 1)
PY
  extra=""; [ "$name" = "Probe B" ] && extra=', "com.apple.developer.healthkit": true'
  probe_exe=$(unpack_executable "$OUT/probes/$name.ipa" "$name")
  check_entitlements "$name" "$probe_exe" "{$GROUPS_KEY$extra}"
done

if [ "$FAILS" -eq 0 ]; then echo "EXPORT E2E PASS"; else echo "EXPORT E2E FAIL ($FAILS)"; exit 2; fi
