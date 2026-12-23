#!/usr/bin/env bash
# Tests for scripts/fetch-deps.sh: file:// assets, stubbed Xcode and local steps, no network.
# Run: bash scripts/tests/test_fetch_deps.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/deps_fixture.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
bin="$tmp/bin"; stub_toolchain "$bin"; printf '#!/usr/bin/env bash\n' > "$bin/xcodegen"; chmod +x "$bin/xcodegen"

# step_stub <path> <body>: a local step that logs its name and arguments, fails when FAIL_STEP names it,
# and otherwise makes its outputs under $R.
step_stub() {
  { echo '#!/usr/bin/env bash'
    echo 'set -e; R=$(cd "$(dirname "$0")/'"$2"'" && pwd); name=$(basename "$0")'
    echo 'echo "$name $*" >> "$R/steps.log"; [ "${FAIL_STEP:-}" != "$name" ]'
    echo "$3"; } > "$1"
  chmod +x "$1"
}

# new_root <name>: a checkout with the real fetch script, stub local steps and a manifest of file:// assets.
new_root() {
  r="$tmp/$1"; copy_key_inputs "$r"
  cp "$ROOT/scripts/fetch-deps.sh" "$r/scripts/"
  mkdir -p "$r/scripts/spike" "$r/samples" "$r/host/MacroCompat" "$r/assets"
  echo 'print(1)' > "$r/samples/hello.swift"; echo '// shim' > "$r/host/MacroCompat/MacroOSCompat.c"
  step_stub "$r/scripts/make-resource-dir.sh" .. 'test -f "$LLVM_BUILD/lib/clang/21/include/stddef.h"
    mkdir -p "$OUT/clang/include"; touch "$OUT/libclang_rt.ios.a" "$OUT/libclang_rt.iossim.a"'
  step_stub "$r/scripts/fetch-lc-deps.sh" .. 'mkdir -p "$R/vendor/LiveContainer/Dependencies/OpenSSL.xcframework"'
  step_stub "$r/scripts/retag-plugins.sh" .. 'mkdir -p "$R/work/dist/macro-plugins/$1"; touch "$R/work/dist/macro-plugins/$1/libSwiftInProcPluginServer.dylib"'
  step_stub "$r/scripts/spike/stage-testing.sh" ../.. 'mkdir -p "$R/work/dist/testing/$1/Testing.framework"'
  step_stub "$r/scripts/build-slice.sh" .. 'test -d "$R/work/dist/resource-dir/clang/include"; mkdir -p "$R/work/dist/slice/iphoneos" "$R/work/dist/slice/iphonesimulator"'
  manifest "$r" "$("$r/scripts/deps-key.sh")"
}

# manifest <root> <key>: build the three assets and describe them in scripts/deps.json.
manifest() {
  local root=$1 kind s="$1/stage"
  for kind in ios iossim clang-headers; do
    rm -rf "$s"
    if [ "$kind" = clang-headers ]; then
      mkdir -p "$s/lib/clang/21/include"; echo h > "$s/lib/clang/21/include/stddef.h"
    else
      mkdir -p "$s/lib" "$s/headers"; echo "$kind library" > "$s/lib/libToolchainKit.a"; echo h > "$s/headers/ToolchainShim.h"
    fi
    tar -cf - -C "$s" . | zstd -q -o "$root/assets/$kind.tar.zst" -f
  done
  python3 -I - "$root" "$2" <<'PY'
import hashlib, json, os, sys
root, key = sys.argv[1:]
assets = []
for kind in ("ios", "iossim", "clang-headers"):
    path = f"{root}/assets/{kind}.tar.zst"
    assets.append({"name": f"{kind}.tar.zst", "kind": kind, "url": "file://" + path,
                   "sha256": hashlib.sha256(open(path, "rb").read()).hexdigest(), "size": os.path.getsize(path)})
json.dump({"key": key, "tag": "deps-" + key[:12], "xcodeBuild": "27B52", "assets": assets},
          open(f"{root}/scripts/deps.json", "w"))
PY
}

fetch() { out=$(PATH="$bin:$PATH" "$r/scripts/fetch-deps.sh" "$@" 2>&1); rc=$?; }
slices() { (cd "$r/work/dist/ToolchainKit.xcframework" 2>/dev/null && ls -d ios-* | tr '\n' ' ') || echo none; }
steps() { [ -f "$r/steps.log" ] && sed 's/ *$//' "$r/steps.log" | tr '\n' ';' || true; }
clear_steps() { rm -f "$r/steps.log"; }
have() { [ -e "$r/$1" ] || fail "${2:-missing}: $1"; }

new_root good
fetch --all; check "good fetch: $out" "$rc" 0
check "both slices" "$(slices)" "ios-arm64 ios-arm64-simulator "
have work/dist/clang-headers/lib/clang/21/include/stddef.h
have work/dist/ToolchainKit.xcframework/ios-arm64/Headers/ToolchainShim.h
have work/dist/deps.stamp
check "local steps in order" "$(steps)" "make-resource-dir.sh;fetch-lc-deps.sh;retag-plugins.sh ios;retag-plugins.sh sim;stage-testing.sh sim;build-slice.sh;"
check_has "prints the simulator build" "$out" "xcodebuild"
check_has "prints the IPA build" "$out" "build-device-ipa.sh"
[ -z "$(find "$r/work/dist" -name '*.part' -o -name '.deps-staging*')" ] || fail "leftovers in work/dist"

# Rerun: nothing to download (the assets are gone) and nothing to do.
mv "$r/assets" "$r/assets.off"; clear_steps; rm -rf "$r/work/dist/deps-cache"
fetch --all; check "rerun is a no-op: $out" "$rc" 0; check "rerun runs no local step" "$(steps)" ""
fetch --sim; check "a narrower rerun is a no-op too" "$rc $(steps)" "0 "
mv "$r/assets.off" "$r/assets"

# Deleted outputs come back.
rm -rf "$r/work/dist/ToolchainKit.xcframework"; fetch --all
check "deleted xcframework is restored: $out" "$rc $(slices)" "0 ios-arm64 ios-arm64-simulator "
rm -rf "$r/work/dist/resource-dir"; clear_steps; fetch --device
check "deleted resource dir is restored: $out" "$rc" 0; have work/dist/resource-dir/clang/include "not restored"
rm -rf "$r/work/dist/clang-headers"; fetch --device; check "deleted headers are restored" "$rc" 0
have work/dist/clang-headers/lib/clang/21/include/stddef.h "not restored"

# A changed local step reruns even though the toolchain key is the same.
echo '# changed' >> "$r/scripts/retag-plugins.sh"; clear_steps; fetch --device
check_has "changed step reruns" "$(steps)" "retag-plugins.sh ios"
clear_steps; fetch --sim; check_has "and the other mode is redone when next asked for" "$(steps)" "retag-plugins.sh sim"

new_root corrupt
mkdir -p "$r/work/dist/clang-headers"; echo keep > "$r/work/dist/clang-headers/keep"
echo tampered >> "$r/assets/iossim.tar.zst"
want=$(python3 -I -c 'import json,sys; print([a for a in json.load(open(sys.argv[1]))["assets"] if a["kind"]=="iossim"][0]["sha256"])' "$r/scripts/deps.json")
got=$(shasum -a 256 "$r/assets/iossim.tar.zst" | cut -d' ' -f1)
fetch --all; check_ne "sha mismatch fails" "$rc" 0
check_has "shows the hash it got" "$out" "$got"; check_has "shows the hash it wanted" "$out" "$want"
check "nothing unpacked" "$(slices) $(cat "$r/work/dist/clang-headers/keep" 2>/dev/null) $(steps)" "none keep "
[ -z "$(find "$r/work/dist" -name '*.part')" ] || fail "a .part file is left"
[ -z "$(find "$r/work/dist" -name iossim.tar.zst)" ] || fail "the bad download is cached"

new_root stale
echo '# edit' >> "$r/host/Toolchain/ToolchainShim.cpp"
fetch; check_ne "stale set fails" "$rc" 0; check_has "points to the source build" "$out" "docs/building.md"
[ ! -e "$r/work" ] || fail "stale set: something was downloaded"
rm "$r/scripts/deps.json"; fetch; check_ne "no manifest fails" "$rc" 0; check_has "no manifest is stale too" "$out" "docs/building.md"

new_root xcode
FAKE_XCODE=99Z99 fetch --device; check_ne "wrong Xcode fails" "$rc" 0
check_has "names the found build" "$out" 99Z99; check_has "names the wanted build" "$out" 27B52
[ ! -e "$r/work" ] || fail "wrong Xcode: something was downloaded"
FAKE_XCODE=99Z99 fetch --device --any-xcode; check "--any-xcode continues: $out" "$rc" 0; check_has "and warns" "$out" "warning"

new_root twostep
fetch --sim; check "sim fetch: $out" "$rc $(slices)" "0 ios-arm64-simulator "
check "sim runs only sim steps" "$(steps)" "make-resource-dir.sh;fetch-lc-deps.sh;retag-plugins.sh sim;stage-testing.sh sim;build-slice.sh;"
clear_steps; fetch --device; check "then device keeps both: $out" "$rc $(slices)" "0 ios-arm64 ios-arm64-simulator "
check "device runs only device steps" "$(steps)" "make-resource-dir.sh;fetch-lc-deps.sh;retag-plugins.sh ios;"

new_root local
mkdir -p "$r/work/dist/ToolchainKit.xcframework/ios-arm64"; echo mine > "$r/work/dist/ToolchainKit.xcframework/ios-arm64/mine"
fetch; check_ne "a locally built toolchain is not overwritten" "$rc" 0; check_has "says how to replace it" "$out" "--force"
have work/dist/ToolchainKit.xcframework/ios-arm64/mine "local build lost"
echo 1234 > "$r/work/dist/ToolchainKit.build-key"
fetch --sim --force; check "--force replaces it: $out" "$rc $(slices)" "0 ios-arm64-simulator "
[ ! -e "$r/work/dist/ToolchainKit.build-key" ] || fail "build key survives a fetched toolchain"

new_root retry
FAIL_STEP=retag-plugins.sh fetch --device; check_ne "a failing local step fails the run" "$rc" 0
mv "$r/assets" "$r/assets.off"; clear_steps
fetch --device; check "the next run retries without downloading: $out" "$rc" 0; check_has "retried" "$(steps)" "retag-plugins.sh ios"

new_root badname
sed -i '' 's/"name": "ios.tar.zst"/"name": "..\/..\/escape"/' "$r/scripts/deps.json"
fetch --device; check_ne "an asset name with a path is refused" "$rc" 0; [ ! -e "$r/work/dist/escape" ] || fail "escaped the cache"

new_root usage
fetch --nonsense; check "unknown flag" "$rc" 2

finish
