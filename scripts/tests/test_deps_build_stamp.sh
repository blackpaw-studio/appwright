#!/usr/bin/env bash
# Tests for what makes a toolchain build publishable: no build paths in the output, sources that match the
# recorded commits and patches, and stamps only for complete builds. Run: bash scripts/tests/test_deps_build_stamp.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/scripts/tests/deps_fixture.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

r="$tmp/repo"; copy_key_inputs "$r"
cp "$ROOT/scripts/check-no-build-paths.sh" "$r/scripts/"
shared="$tmp/shared/src"; mkdir -p "$r/work"; fake_sources "$r" "$shared"; ln -s "$shared" "$r/work/src"

# Leak check, on real objects.
leaks() { "$r/scripts/check-no-build-paths.sh" "$@" 2>&1; }
o="$tmp/obj"; mkdir -p "$o" "$r/work/src/swift/lib"
echo 'const char *where(void) { return __FILE__; }' > "$r/work/src/swift/lib/leak.c"
xcrun clang -c "$r/work/src/swift/lib/leak.c" -o "$o/plain.o"
xcrun clang -c "$shared/swift/lib/leak.c" -o "$o/real.o"
out=$(leaks "$o/plain.o"); check "build-root path fails" "$?" 1; check_has "match is listed" "$out" "$r/work/src/swift/lib/leak.c"
out=$(leaks "$o/real.o"); check "path behind a symlinked work/src fails" "$?" 1
maps=$(. "$r/scripts/deps-lib.sh" && prefix_map_flags "$r")
rm "$o"/*.o
# shellcheck disable=SC2086
xcrun clang $maps -c "$r/work/src/swift/lib/leak.c" -o "$o/mapped.o"
# shellcheck disable=SC2086
xcrun clang $maps -c "$shared/swift/lib/leak.c" -o "$o/mapped-real.o"
out=$(leaks "$o"); check "prefix-mapped objects pass: $out" "$?" 0
printf '\0%s\0' /Users/someone/x.cpp > "$o/users"
leaks "$o" >/dev/null; check "/Users fails, in a directory" "$?" 1
printf '\0%s\0' /private/tmp/x.cpp > "$o/users"
leaks "$o" >/dev/null; check "/private/tmp fails" "$?" 1
printf '\0%s\0' /opt/fakehome/x.cpp > "$o/users"
HOME=/opt/fakehome leaks "$o" >/dev/null; check "\$HOME fails" "$?" 1
leaks "$tmp/nope" >/dev/null; check "missing argument is not a pass" "$?" 2
mkdir "$tmp/empty"; leaks "$tmp/empty" >/dev/null; check "nothing to scan is not a pass" "$?" 2
rm "$r/work/src/swift/lib/leak.c"

# Source check.
sources() { (. "$r/scripts/deps-lib.sh" && check_toolchain_sources "$shared" "$r" 2>&1); }
out=$(sources); check "pristine sources pass: $out" "$?" 0
git init -q "$r"
out=$(cd "$r/scripts" && sources); check "pass from a subdirectory of a repository: $out" "$?" 0
bad_sources() {  # bad_sources <label> <mention> <break> <restore>
  (cd "$shared" && eval "$3") >/dev/null 2>&1
  local out; out=$(sources); check "$1 is rejected" "$?" 1; check_has "$1 is named" "$out" "$2"
  (cd "$shared" && eval "$4") >/dev/null 2>&1
  sources >/dev/null || fail "$1: fixture not restored"
}
g='git -c user.name=t -c user.email=t -c commit.gpgsign=false'
bad_sources "wrong HEAD" cmark "$g -C cmark commit -qm x --allow-empty" "git -C cmark reset -q --soft HEAD~1"
bad_sources "missing patch" swift "git -C swift checkout -q file.txt" "git -C swift apply '$r/patches/swift-0001-fixture.patch'"
bad_sources "extra dirty file" cmark "echo x >> cmark/other.txt" "git -C cmark checkout -q other.txt"
bad_sources "extra dirty file beside a patch" swift "echo x >> swift/other.txt" "git -C swift checkout -q other.txt"
bad_sources "extra edit in a patched file" llvm-project "echo x >> llvm-project/file.txt" \
  "git -C llvm-project checkout -q file.txt && git -C llvm-project apply '$r/patches/llvm-0001-fixture.patch'"
bad_sources "missing repository" swift-syntax "mv swift-syntax swift-syntax.off" "mv swift-syntax.off swift-syntax"

# build-ios.sh stamps only complete builds of the current inputs.
bin="$tmp/bin"; stub_toolchain "$bin"
K=$("$r/scripts/deps-key.sh")
build() { PATH="$bin:$PATH" "$r/scripts/build-ios.sh" "$@" > "$tmp/build.log" 2>&1; }
stamp() { cat "$r/work/build/$1/.deps-key" 2>/dev/null || echo none; }
build ios; check "complete build succeeds: $(cat "$tmp/build.log")" "$?" 0
check "complete build is stamped" "$(stamp ios)" "$K"
flags=$(grep -m1 '^cmake ' "$bin/calls.log")
check_has "C++ flags map the checkout" "$flags" "-ffile-prefix-map=$r=/appwright"
check_has "C++ flags map the real source dir" "$flags" "-ffile-prefix-map=$shared=/appwright/work/src"
build ios swift; check "a partial run drops the stamp" "$(stamp ios)" none
build ios all configure; check "configure only is not stamped" "$(stamp ios)" none
build ios; FAKE_NINJA_FAIL=1 build ios; check "a failed build drops the stamp" "$(stamp ios)" none
echo x >> "$shared/cmark/other.txt"
build ios; check "modified sources still build" "$?" 0; check "modified sources are not stamped" "$(stamp ios)" none
git -C "$shared/cmark" checkout -q other.txt
FAKE_XCODE=99Z99 build ios; check "another Xcode is not stamped" "$(stamp ios)" none

# package-toolchain.sh writes the build key only for matching stamps.
dist="$r/work/dist"
package() { PATH="$bin:$PATH" "$r/scripts/package-toolchain.sh" "$@" > "$tmp/pkg.log" 2>&1; }
buildkey() { cat "$dist/ToolchainKit.build-key" 2>/dev/null || echo none; }
build ios; build iossim; mkdir -p "$dist"; echo fetched > "$dist/deps.stamp"
package ios iossim; check "packaging succeeds: $(cat "$tmp/pkg.log")" "$?" 0
check "matching stamps give a build key" "$(buildkey)" "$K"
check "a packaged toolchain is not a fetched one" "$([ -e "$dist/deps.stamp" ] && echo fetched || echo local)" local
check_has "archive is deterministic" "$(grep libtool "$bin/calls.log" | tail -1)" " -D "
check_has "shim is path-mapped" "$(grep clang++ "$bin/calls.log" | tail -1)" "-ffile-prefix-map=$r=/appwright"
echo 0000 > "$r/work/build/iossim/.deps-key"
package ios iossim; check "a stale stamp does not stop packaging" "$?" 0
check "a stale stamp leaves no build key" "$(buildkey)" none
check_has "and says why" "$(cat "$tmp/pkg.log")" iossim
build iossim; package ios iossim; echo x >> "$shared/swift/other.txt"
package ios iossim; check "sources changed after the build leave no key" "$(buildkey)" none
git -C "$shared/swift" checkout -q other.txt

finish
