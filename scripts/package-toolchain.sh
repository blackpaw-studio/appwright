#!/usr/bin/env bash
# Step 6: merge the static libs/objects that make up swift-frontend and lld
# (taken from their final link commands) plus the C shim into one static
# library per platform, then wrap the built variants in ToolchainKit.xcframework.
#
# usage: package-toolchain.sh <iossim|ios>...   (e.g. iossim ios)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/work/src"
DIST="$ROOT/work/dist"
HEADERS="$DIST/ToolchainKit-headers"
# shellcheck source=scripts/deps-lib.sh
. "$ROOT/scripts/deps-lib.sh"
MIN_OS=$DEPS_MIN_IOS
read -ra PREFIX_MAPS <<<"$(prefix_map_flags "$ROOT")"
mkdir -p "$DIST" "$HEADERS" "$ROOT/notes"

cp "$ROOT/host/Toolchain/ToolchainShim.h" "$HEADERS/"
cat > "$HEADERS/module.modulemap" <<'EOF'
module ToolchainKit {
  header "ToolchainShim.h"
  export *
}
EOF

# Inputs (.a/.o, resolved to absolute paths) of the final link of `target`.
link_inputs() {
  local dir=$1 target=$2
  (cd "$dir" && ninja -t commands "$target" | tail -1 | tr ' ' '\n' |
    grep -E '\.(a|o)$' | while read -r p; do
      case $p in /*) echo "$p" ;; *) echo "$dir/$p" ;; esac
    done)
}

package_variant() {
  local variant=$1 triple sdk
  case $variant in
    iossim) triple=arm64-apple-ios$MIN_OS-simulator; sdk=iphonesimulator ;;
    ios)    triple=arm64-apple-ios$MIN_OS;           sdk=iphoneos ;;
  esac
  local B="$ROOT/work/build/$variant" W="$DIST/pkg-$variant"
  rm -rf "$W"; mkdir -p "$W"

  xcrun clang++ -c -std=c++17 -O2 -fno-rtti -fno-exceptions -DNDEBUG "${PREFIX_MAPS[@]}" \
    -target "$triple" -isysroot "$(xcrun --show-sdk-path --sdk $sdk)" \
    -I "$SRC/swift/include" -I "$B/swift/include" \
    -I "$SRC/llvm-project/llvm/include" -I "$B/llvm/include" \
    -I "$SRC/llvm-project/clang/include" -I "$B/llvm/tools/clang/include" \
    -I "$SRC/llvm-project/lld/include" \
    "$ROOT/host/Toolchain/ToolchainShim.cpp" -o "$W/ToolchainShim.o"

  { link_inputs "$B/swift" swift-frontend; link_inputs "$B/llvm" lld; } |
    awk '!seen[$0]++' > "$W/inputs.txt"
  # The executables' own main() objects must not come along.
  grep -vE '/driver(\.cpp)?\.o$|/lld\.cpp\.o$|/lld-driver\.cpp\.o$' "$W/inputs.txt" > "$W/inputs.lib.txt"

  xcrun libtool -static -D -no_warning_for_no_symbols -o "$W/libToolchainKit.a" \
    "$W/ToolchainShim.o" $(cat "$W/inputs.lib.txt") 2> "$W/libtool.log" || { cat "$W/libtool.log" >&2; exit 1; }
  echo "$variant: $(wc -l < "$W/inputs.lib.txt") inputs, $(du -h "$W/libToolchainKit.a" | cut -f1)"
}

# publish-deps.sh trusts this file: it exists only when every packaged variant is a complete build of the
# current inputs.
write_build_key() {
  local key v
  key=$(deps_key "$ROOT") || return 1
  [ "$(xcode_build)" = "$DEPS_XCODE_BUILD" ] || { echo "Xcode is not $DEPS_XCODE_BUILD" >&2; return 1; }
  for v in "$@"; do
    [ "$(cat "$ROOT/work/build/$v/.deps-key" 2>/dev/null)" = "$key" ] ||
      { echo "$v: not a complete build of the current inputs (scripts/build-ios.sh $v)" >&2; return 1; }
  done
  check_toolchain_sources "$SRC" "$ROOT" || return 1
  echo "$key" > "$DIST/ToolchainKit.build-key"
}
rm -f "$DIST/ToolchainKit.build-key"

XCF_ARGS=()
for v in "$@"; do
  package_variant "$v"
  XCF_ARGS+=(-library "$DIST/pkg-$v/libToolchainKit.a" -headers "$HEADERS")
done
# Whatever is there next was built here, so fetch-deps.sh must not treat it as its own.
rm -f "$DIST/deps.stamp"
rm -rf "$DIST/ToolchainKit.xcframework"
xcodebuild -create-xcframework "${XCF_ARGS[@]}" -output "$DIST/ToolchainKit.xcframework" > /dev/null
du -sh "$DIST/ToolchainKit.xcframework"
write_build_key "$@" ||
  echo "note: no ToolchainKit.build-key; fine for local use, but publish-deps.sh will refuse this toolchain" >&2
