#!/usr/bin/env bash
# Contributors run these scripts with macOS's /bin/bash 3.2, where expanding an empty array under `set -u` is an
# "unbound variable" error, and with its /usr/bin/python3. Run: bash scripts/tests/test_stock_bash.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/deps_fixture.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
bin="$tmp/bin"; mkdir -p "$bin"
# stub <path> <body>
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$1"; chmod +x "$1"; }

# dryrun.sh with no extra frontend arguments, as build-slice.sh runs it for the hello sample.
stub "$bin/frontend" 'printf "[%s]\n" "$@" > "$(dirname "$0")/frontend.args"
while [ $# -gt 0 ]; do [ "$1" != -o ] || echo object > "$2"; shift; done'
stub "$bin/ld" 'while [ $# -gt 0 ]; do [ "$1" != -o ] || cp /usr/bin/true "$2"; shift; done'
out=$(env -u EXTRA_FE FRONTEND="$bin/frontend" LINKER="$bin/ld" SDKDIR=/fake-sdk RESDIR=/fake-res RTDIR=/fake-rt \
  /bin/bash "$ROOT/scripts/dryrun.sh" ios hello "$tmp/out" cold 2>&1); rc=$?
check "dryrun.sh with no extra arguments: $out" "$rc" 0
args=$(cat "$bin/frontend.args" 2>/dev/null)
check_has "frontend still gets its output" "$args" "[$tmp/out/hello.o]"
[[ $args != *"[]"* ]] || fail "frontend got an empty argument"

# build-device-ipa.sh on a machine without the `heavy` queue.
r="$tmp/repo"; mkdir -p "$r/scripts/sideload" "$r/host" "$r/sideload" "$r/work/dist"
cp "$ROOT/scripts/build-device-ipa.sh" "$r/scripts/"; cp "$ROOT/scripts/sideload/lib.sh" "$r/scripts/sideload/"
cp "$ROOT/host/project.yml" "$r/host/"
git init -q "$r"
stub "$r/scripts/fetch-lc-deps.sh" ':'
stub "$r/scripts/package-ipa.sh" 'echo ipa > "$2"'
stub "$r/scripts/check-ipa-signable.sh" ':'
stub "$bin/xcodegen" ':'
stub "$bin/xcodebuild" 'echo "xcodebuild $*"'
out=$(PATH="$bin:/usr/bin:/bin" BUNDLE_IPHONEOS_SDK=1 /bin/bash "$r/scripts/build-device-ipa.sh" 1.0.0 --dev 2>&1); rc=$?
check "build-device-ipa.sh without heavy: $out" "$rc" 0
check_has "it archives" "$(cat "$r"/work/app-device-archive-*.log 2>/dev/null)" "xcodebuild -project"

# The Python scripts fetch-deps.sh and the app build reach must load under macOS's own python3 (3.9 with Xcode 27.2).
for py in check-autolink check-overlay-pairs make-sdk-slice slice-sizes; do
  out=$(/usr/bin/python3 -I -c 'import runpy, sys; runpy.run_path(sys.argv[1], run_name="probe")' "$ROOT/scripts/$py.py" 2>&1); rc=$?
  check "$py.py loads under /usr/bin/python3: $out" "$rc" 0
done

finish
