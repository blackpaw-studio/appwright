#!/usr/bin/env bash
# Tests for scripts/publish-deps.sh: a fake built toolchain, stubbed Xcode, gh and curl, a local origin.
# Run: bash scripts/tests/test_publish_deps.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/deps_fixture.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
bin="$tmp/bin"; stub_toolchain "$bin"; mkdir -p "$bin/uploaded"
cat > "$bin/gh" <<'STUB'
#!/usr/bin/env bash
bin=$(dirname "$0")
echo "$*" >> "$bin/gh.log"
case "$1 $2" in
  "release view") [ "${FAKE_RELEASE_EXISTS:-0}" = 1 ] ;;
  "release create") shift 3; for a in "$@"; do [ ! -f "$a" ] || cp "$a" "$bin/uploaded/"; done ;;
  *) exit 1 ;;
esac
STUB
cat > "$bin/curl" <<'STUB'
#!/usr/bin/env bash
bin=$(dirname "$0")
echo "$*" >> "$bin/curl.log"
while [ $# -gt 1 ]; do [ "$1" != -o ] || out=$2; shift; done
cp "$bin/uploaded/$(basename "$1")" "$out"
[ "${FAKE_CORRUPT:-0}" = 0 ] || echo junk >> "$out"
STUB
chmod +x "$bin/gh" "$bin/curl"
g=(git -c user.name=t -c user.email=t -c commit.gpgsign=false)

# A checkout with a finished, publishable build.
r="$tmp/repo"; copy_key_inputs "$r"
cp "$ROOT/scripts/publish-deps.sh" "$ROOT/scripts/check-no-build-paths.sh" "$r/scripts/"
cp -R "$ROOT/third-party-licenses" "$ROOT/NOTICE" "$ROOT/LICENSE" "$r/"
echo 'work/' > "$r/.gitignore"
K=$("$r/scripts/deps-key.sh"); k=${K:0:12}
dist="$r/work/dist"; xcf="$dist/ToolchainKit.xcframework"; inc="$r/work/build/ios/llvm/lib/clang/21/include"
for slice in ios-arm64 ios-arm64-simulator; do
  mkdir -p "$xcf/$slice/Headers"
  echo "$slice library" > "$xcf/$slice/libToolchainKit.a"
  cp "$r/host/Toolchain/ToolchainShim.h" "$xcf/$slice/Headers/"
  echo 'module ToolchainKit {}' > "$xcf/$slice/Headers/module.modulemap"
done
mkdir -p "$inc"; echo '#define x' > "$inc/stddef.h"
echo "$K" > "$dist/ToolchainKit.build-key"; echo "$K" > "$r/work/build/ios/.deps-key"
# What package-toolchain.sh records as merged into each library; work/src may be a symlink to another checkout.
mkdir -p "$tmp/shared-src"; ln -s "$tmp/shared-src" "$r/work/src"
link_inputs() {  # link_inputs <variant> [extra line]
  mkdir -p "$dist/pkg-$1"
  printf '%s\n' "$r/work/build/$1/llvm/lib/libLLVMSupport.a" "$r/work/src/x.o" "$tmp/shared-src/y.o" ${2:+"$2"} \
    > "$dist/pkg-$1/inputs.lib.txt"
}
link_inputs ios; link_inputs iossim

publish() { out=$(PATH="$bin:$PATH" "$r/scripts/publish-deps.sh" "$@" 2>&1); rc=$?; }
assets="$dist/deps-assets/$k"
hashes() { (cd "$assets" 2>/dev/null && shasum -a 256 -- *.tar.zst) || echo none; }
refuses() {  # refuses <label> <mention>
  publish; check_ne "$1: refused" "$rc" 0; check_has "$1: says why" "$out" "$2"
  [ ! -e "$r/scripts/deps.json" ] && [ "$(hashes 2>/dev/null)" = none ] || fail "$1: still wrote assets or a manifest"
}

echo 0000 > "$dist/ToolchainKit.build-key"; refuses "stale build key" "build-key"
echo "$K" > "$dist/ToolchainKit.build-key"
echo 0000 > "$r/work/build/ios/.deps-key"; refuses "stale clang headers" "build-ios.sh ios"
echo "$K" > "$r/work/build/ios/.deps-key"
FAKE_XCODE=99Z99 publish; check_ne "wrong Xcode: refused" "$rc" 0; check_has "wrong Xcode: named" "$out" 99Z99
mv "$xcf/ios-arm64-simulator" "$tmp/sim.off"; refuses "missing slice" "ios-arm64-simulator"; mv "$tmp/sim.off" "$xcf/ios-arm64-simulator"
printf '\0/Users/someone/Demangler.cpp\0' >> "$xcf/ios-arm64/libToolchainKit.a"; refuses "leaked path" "/Users/someone"
echo "ios-arm64 library" > "$xcf/ios-arm64/libToolchainKit.a"
for bad in libclang_rt.ios.a x.dylib x.tbd x.swiftinterface Testing.framework/Testing; do
  mkdir -p "$(dirname "$inc/$bad")"; echo x > "$inc/$bad"
  refuses "forbidden $bad" "${bad%%/*}"
  rm -rf "${inc:?}/${bad%%/*}"
done
ln -s /etc/hosts "$inc/link.h"; refuses "symlink" "link.h"; rm "$inc/link.h"
apple=/Applications/Xcode.app/Contents/Developer/usr/lib/libclang_rt.ios.a
link_inputs ios "$apple"; refuses "Apple objects in the library" "$apple"; link_inputs ios
link_inputs iossim "$r/work/build/../../outside.o"; refuses "input that climbs out of work/" "outside.o"
rm "$dist/pkg-iossim/inputs.lib.txt"; refuses "no record of the link inputs" "inputs.lib.txt"; link_inputs iossim

publish; check "prepare succeeds: $out" "$rc" 0
[ -s "$bin/gh.log" ] || [ -s "$bin/curl.log" ] && fail "prepare used the network"
first=$(hashes)
check_has "prints the publish step" "$out" "--publish"
check_has "prints the exact gh command" "$out" "gh release create deps-$k"
touch "$xcf/ios-arm64/libToolchainKit.a" "$inc/stddef.h"; chmod 600 "$inc/stddef.h"; publish
check "two prepares give identical archives" "$(hashes)" "$first"

# The manifest and the archive layout are what fetch-deps.sh reads.
got=$(python3 -I - "$r/scripts/deps.json" "$assets" <<'PY'
import hashlib, json, os, sys
m = json.load(open(sys.argv[1]))
ok = all(hashlib.sha256(open(os.path.join(sys.argv[2], a["name"]), "rb").read()).hexdigest() == a["sha256"]
         and os.path.getsize(os.path.join(sys.argv[2], a["name"])) == a["size"]
         and a["url"] == f"https://github.com/blackpaw-studio/appwright/releases/download/{m['tag']}/{a['name']}"
         for a in m["assets"])
print(m["key"], m["tag"], m["xcodeBuild"], " ".join(a["kind"] for a in m["assets"]), ok)
PY
)
check "manifest" "$got" "$K deps-$k 27B52 ios iossim clang-headers True"
list() { zstd -dqc "$assets/$1-$k.tar.zst" | TZ=UTC tar -tvf -; }
listing=$(list toolchainkit-ios)
for f in lib/libToolchainKit.a headers/ToolchainShim.h headers/module.modulemap NOTICE SOURCES.txt \
         LICENSES/LLVM-LICENSE.txt LICENSES/Swift-LICENSE.txt LICENSES/swift-syntax-LICENSE.txt \
         LICENSES/cmark-gfm-LICENSE LICENSES/Appwright-LICENSE patches/swift-0001; do
  check_has "ios archive has $f" "$listing" " $f"
done
check_has "headers archive layout" "$(list clang-headers)" " lib/clang/21/include/stddef.h"
check_has "headers archive is licensed" "$(list clang-headers)" " LICENSES/LLVM-LICENSE.txt"
check "no owner or time from this machine" "$(awk '{print $3, $4, $8}' <<<"$listing" | sort -u)" "root wheel 2000"
x="$tmp/x"; mkdir "$x"; zstd -dqc "$assets/toolchainkit-ios-$k.tar.zst" | tar -xf - -C "$x"
check_has "sources name the commits" "$(cat "$x/SOURCES.txt")" "cmark 924936d0"
check_has "sources name the key" "$(cat "$x/SOURCES.txt")" "$K"
check_has "notice covers LLVM" "$(cat "$x/NOTICE")" "LLVM"
[[ $(cat "$x/NOTICE") != *Runestone* ]] || fail "archive NOTICE lists app-only components"
[ -z "$(find "$dist" -name '.deps-publish*' -o -name '*.part')" ] || fail "leftovers in work/dist"

# --publish
: > "$bin/gh.log"
git init -q --bare "$tmp/origin.git"
git init -q "$r"; "${g[@]}" -C "$r" add -A; mv "$r/scripts/deps.json" "$tmp/deps.json"
"${g[@]}" -C "$r" rm -q --cached scripts/deps.json; "${g[@]}" -C "$r" commit -qm build
git -C "$r" remote add origin "$tmp/origin.git"; git -C "$r" push -q origin HEAD:refs/heads/main
mv "$tmp/deps.json" "$r/scripts/deps.json"
no_release() {  # no_release <label> <mention>
  publish --publish; check_ne "$1: refused" "$rc" 0; check_has "$1: says why" "$out" "$2"
  [[ $(cat "$bin/gh.log") != *"release create"* ]] || fail "$1: created a release"
}
no_release "uncommitted manifest" "commit"
"${g[@]}" -C "$r" add scripts/deps.json; "${g[@]}" -C "$r" commit -qm deps
no_release "unpushed HEAD" "push"
# A branch that held HEAD and was deleted on origin leaves a stale remote-tracking ref behind.
git -C "$r" push -q origin HEAD:refs/heads/gone
git -C "$tmp/origin.git" update-ref -d refs/heads/gone
no_release "HEAD only on a deleted branch" "push"
: > "$bin/gh.log"
git -C "$r" push -q origin HEAD:refs/heads/main
echo x > "$r/stray"; no_release "dirty tree" "clean"; rm "$r/stray"
cp "$assets/clang-headers-$k.tar.zst" "$tmp/asset.bak"; echo x >> "$assets/clang-headers-$k.tar.zst"
no_release "asset differs from the manifest" "clang-headers"; cp "$tmp/asset.bak" "$assets/clang-headers-$k.tar.zst"
FAKE_RELEASE_EXISTS=1 no_release "release exists" "exists"
git -C "$r" push -q origin "HEAD:refs/tags/deps-$k"; no_release "tag exists" "exists"
git -C "$r" push -q origin ":refs/tags/deps-$k"

publish --publish; check "publish: $out" "$rc" 0
create=$(grep '^release create' "$bin/gh.log")
for part in "release create deps-$k " "--prerelease" "--latest=false" "--repo blackpaw-studio/appwright" \
            "--target $(git -C "$r" rev-parse HEAD)" "toolchainkit-ios-$k.tar.zst" "toolchainkit-iossim-$k.tar.zst" "clang-headers-$k.tar.zst"; do
  check_has "gh gets $part" "$create" "$part"
done
check "every asset is downloaded back" "$(grep -c . "$bin/curl.log")" 3
FAKE_CORRUPT=1 publish --publish; check_ne "a bad upload is reported" "$rc" 0; check_has "bad upload named" "$out" "toolchainkit-ios-$k"

finish
