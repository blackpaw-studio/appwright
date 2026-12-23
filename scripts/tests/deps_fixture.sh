# Shared fixtures for the prebuilt-dependency shell tests. Source after setting ROOT.
# shellcheck shell=bash
: "${ROOT:?source this after setting ROOT}"
fails=0
check() {  # check <label> <got> <want>
  [ "$2" = "$3" ] || { echo "FAIL $1: got '$2', want '$3'"; fails=$((fails+1)); }
}
check_ne() {  # check_ne <label> <got> <unwanted>
  [ "$2" != "$3" ] || { echo "FAIL $1: got '$2', which should differ"; fails=$((fails+1)); }
}
check_has() {  # check_has <label> <text> <substring>
  [[ $2 == *"$3"* ]] || { echo "FAIL $1: '$3' not in: $2"; fails=$((fails+1)); }
}
fail() { echo "FAIL $1"; fails=$((fails+1)); }
finish() { [ "$fails" = 0 ] && echo "ok" || exit 1; }

# copy_key_inputs <dest>: the files the content key covers, plus the key scripts.
copy_key_inputs() {
  mkdir -p "$1/scripts" "$1/docs" "$1/host"
  cp "$ROOT"/scripts/{deps-lib.sh,deps-key.sh,build-host.sh,build-ios.sh,package-toolchain.sh} "$1/scripts/"
  cp -R "$ROOT/patches" "$1/patches"
  cp -R "$ROOT/host/Toolchain" "$1/host/Toolchain"
  cp "$ROOT/docs/building.md" "$1/docs/"
}

# fake_sources <root> [dir]: six tiny git repositories in <dir> (default <root>/work/src), with a fixture patch
# applied to swift and llvm-project, and <root>'s commit table and patches/ rewritten to match them.
fake_sources() {
  local root=$1 src=${2:-$1/work/src} repo patch table='| Repository | Commit |'$'\n''| --- | --- |'
  local git=(git -c user.name=t -c user.email=t -c commit.gpgsign=false)
  mkdir -p "$src" "$root/patches" "$root/docs"
  rm -f "$root"/patches/*
  for repo in swift llvm-project swift-corelibs-libdispatch cmark swift-syntax swift-experimental-string-processing; do
    git init -q "$src/$repo"
    echo one > "$src/$repo/file.txt"; echo other > "$src/$repo/other.txt"
    "${git[@]}" -C "$src/$repo" add -A
    "${git[@]}" -C "$src/$repo" commit -qm init
    table+=$'\n'"| \`$repo\` | \`$(git -C "$src/$repo" rev-parse --short=10 HEAD)\` |"
    case $repo in swift) patch=swift-0001-fixture.patch ;; llvm-project) patch=llvm-0001-fixture.patch ;; *) continue ;; esac
    echo patched >> "$src/$repo/file.txt"
    git -C "$src/$repo" diff > "$root/patches/$patch"
  done
  echo "$table" > "$root/docs/building.md"
}

# stub_toolchain <bindir>: logging stand-ins for xcodebuild, xcrun, cmake and ninja. Calls go to <bindir>/calls.log.
# FAKE_XCODE changes the reported Xcode build; FAKE_NINJA_FAIL=1 makes ninja builds fail.
stub_toolchain() {
  mkdir -p "$1"
  cat > "$1/xcodebuild" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = -version ]; then printf 'Xcode 27.2\nBuild version %s\n' "${FAKE_XCODE:-27B52}"; exit 0; fi
echo "xcodebuild $*" >> "$(dirname "$0")/calls.log"
[ "$1" = -create-xcframework ] || exit 1
shift
libs=(); heads=()
while [ $# -gt 0 ]; do
  case $1 in
    -library) libs+=("$2") ;;
    -headers) heads+=("$2") ;;
    -output) out=$2 ;;
  esac
  shift 2
done
for i in "${!libs[@]}"; do
  case ${libs[$i]} in *iossim*) slice=ios-arm64-simulator ;; *) slice=ios-arm64 ;; esac
  mkdir -p "$out/$slice"
  cp "${libs[$i]}" "$out/$slice/"
  cp -R "${heads[$i]}" "$out/$slice/Headers"
done
echo plist > "$out/Info.plist"
STUB
  cat > "$1/xcrun" <<'STUB'
#!/usr/bin/env bash
case $1 in
  -f) echo "$(dirname "$0")/$2"; exit 0 ;;
  --show-sdk-path) echo /fake-sdk; exit 0 ;;
esac
echo "xcrun $*" >> "$(dirname "$0")/calls.log"
while [ $# -gt 0 ]; do [ "$1" != -o ] || echo built > "$2"; shift; done
STUB
  cat > "$1/cmake" <<'STUB'
#!/usr/bin/env bash
echo "cmake $*" >> "$(dirname "$0")/calls.log"
while [ $# -gt 0 ]; do [ "$1" != -B ] || mkdir -p "$2"; shift; done
STUB
  cat > "$1/ninja" <<'STUB'
#!/usr/bin/env bash
case " $* " in
  *" -t commands "*) echo "c++ main/driver.cpp.o a.o lib/libb.a"; exit 0 ;;
  *" -t targets "*) exit 0 ;;
esac
echo "ninja $*" >> "$(dirname "$0")/calls.log"
[ "${FAKE_NINJA_FAIL:-0}" = 0 ]
STUB
  chmod +x "$1"/{xcodebuild,xcrun,cmake,ninja}
}
