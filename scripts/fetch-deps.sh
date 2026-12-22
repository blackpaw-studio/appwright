#!/usr/bin/env bash
# Get everything the app build needs without building the Swift/LLVM toolchain: download the prebuilt
# ToolchainKit and clang headers named in scripts/deps.json, verify them, then run the steps that copy
# Apple's parts from your own Xcode (which cannot be redistributed).
#
# usage: fetch-deps.sh [--sim | --device | --all] [--any-xcode] [--force]     (default --all)
#   --any-xcode  continue with an Xcode other than the pinned build
#   --force      replace a ToolchainKit.xcframework you built yourself
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/deps-lib.sh
. "$ROOT/scripts/deps-lib.sh"

DIST="$ROOT/work/dist"
XCF="$DIST/ToolchainKit.xcframework"
HEADERS="$DIST/clang-headers"
STAMP="$DIST/deps.stamp"              # which toolchain was fetched; package-toolchain.sh removes it
LOCAL_STAMP="$DIST/deps-local.stamp"  # which inputs the local steps last ran from
MANIFEST="$ROOT/scripts/deps.json"
ALL_SLICES=(ios iossim)

die() { echo "fetch-deps: $*" >&2; exit 1; }
usage() { echo "usage: fetch-deps.sh [--sim | --device | --all] [--any-xcode] [--force]" >&2; exit 2; }
has_word() { [[ " $1 " == *" $2 "* ]]; }

WANT="ios iossim"; ANY_XCODE=0; FORCE=0
for arg in "$@"; do
  case $arg in
    --sim) WANT=iossim ;;
    --device) WANT=ios ;;
    --all) WANT="ios iossim" ;;
    --any-xcode) ANY_XCODE=1 ;;
    --force) FORCE=1 ;;
    *) usage ;;
  esac
done

# --- checks, before anything is downloaded ---
check_tools() {
  local missing="" tool hint
  while IFS=: read -r tool hint; do
    command -v "$tool" > /dev/null || missing+=$'\n'"  $tool: $hint"
  done <<EOF_TOOLS
curl:brew install curl
zstd:brew install zstd
python3:brew install python
xcodegen:brew install xcodegen
xcodebuild:install Xcode, then sudo xcode-select -s /Applications/Xcode.app
EOF_TOOLS
  [ -z "$missing" ] || die "missing tools:$missing"
}

check_xcode() {
  FOUND_XCODE=$(xcode_build) && [ -n "$FOUND_XCODE" ] || die "cannot read the Xcode version (xcode-select -s /Applications/Xcode.app)"
  [ "$FOUND_XCODE" != "$DEPS_XCODE_BUILD" ] || return 0
  [ "$ANY_XCODE" = 1 ] ||
    die "your Xcode is build $FOUND_XCODE; the prebuilt set needs $DEPS_XCODE_BUILD (Xcode 27.2). Select it with xcode-select -s, or pass --any-xcode."
  echo "warning: Xcode build $FOUND_XCODE, not $DEPS_XCODE_BUILD. Later steps assume its SDK 27.2 and clang 21 and may fail." >&2
}

stale() {
  die "the prebuilt set is stale: $1. Build the toolchain from source (docs/building.md), or ask for a new set in a GitHub issue."
}

# "<key>" then one "kind name url sha256 size" line per asset; every field validated, as they become paths.
read_manifest() {
  python3 -I - "$MANIFEST" <<'PY'
import json, re, sys

def need(ok, what):
    if not ok:
        sys.exit("fetch-deps: bad scripts/deps.json: " + what)

manifest = json.load(open(sys.argv[1]))
need(re.fullmatch(r"[0-9a-f]{64}", manifest["key"]), "key")
print(manifest["key"])
for asset in manifest["assets"]:
    need(asset["kind"] in ("ios", "iossim", "clang-headers"), "kind")
    need(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", asset["name"]), "asset name")
    need(re.fullmatch(r"(https|file)://\S+", asset["url"]), "url")
    need(re.fullmatch(r"[0-9a-f]{64}", asset["sha256"]), "sha256")
    need(type(asset["size"]) is int and asset["size"] > 0, "size")
    print(asset["kind"], asset["name"], asset["url"], asset["sha256"], asset["size"])
PY
}

# --- the prebuilt toolchain ---
slice_dir() { case $1 in ios) echo ios-arm64 ;; iossim) echo ios-arm64-simulator ;; esac; }

# The slices already fetched for this key.
fetched_slices() {
  [ -f "$STAMP" ] && [ "$(sed -n 's/^key //p' "$STAMP")" = "$KEY" ] || return 0
  sed -n 's/^slices //p' "$STAMP"
}

toolchain_present() {  # toolchain_present <slices wanted> <slices fetched>
  local slice
  for slice in $1; do has_word "$2" "$slice" || return 1; done
  for slice in $2; do [ -f "$XCF/$(slice_dir "$slice")/libToolchainKit.a" ] || return 1; done
  compgen -G "$HEADERS/lib/clang/*/include" > /dev/null
}

# download <kind>: leaves the verified asset in $CACHE and prints its path.
download() {
  local kind name url sha size file got got_size
  read -r kind name url sha size < <(grep "^$1 " <<<"$MANIFEST_ROWS") || die "scripts/deps.json has no $1 asset"
  file="$CACHE/$name"
  if [ ! -f "$file" ] || [ "$(sha256_of "$file")" != "$sha" ]; then
    rm -f "$file" "$file.part"
    echo "downloading $name ($((size / 1000000)) MB)" >&2
    curl -fsSL --retry 3 -o "$file.part" "$url" || { rm -f "$file.part"; die "download failed: $url"; }
    got=$(sha256_of "$file.part"); got_size=$(wc -c < "$file.part" | tr -d ' ')
    if [ "$got" != "$sha" ] || [ "$got_size" != "$size" ]; then
      rm -f "$file.part"
      die "$name does not match scripts/deps.json: got sha256 $got ($got_size bytes), want $sha ($size bytes)"
    fi
    mv "$file.part" "$file"
  fi
  echo "$file"
}

# fetch_toolchain <slices>: download and verify everything first, assemble it aside, then swap it in.
fetch_toolchain() {
  local slices=$1 kind file args=()
  CACHE="$DIST/deps-cache/${KEY:0:12}"
  mkdir -p "$CACHE"
  STAGING=$(mktemp -d "$DIST/.deps-staging.XXXXXX")
  trap 'rm -rf "$STAGING"' EXIT
  local files=()
  for kind in $slices clang-headers; do
    file=$(download "$kind") || exit 1
    files+=("$kind=$file")
  done
  for file in "${files[@]}"; do
    kind=${file%%=*}
    mkdir "$STAGING/$kind"
    zstd -dqc "${file#*=}" | tar -xf - -C "$STAGING/$kind"
  done
  for kind in $slices; do
    args+=(-library "$STAGING/$kind/lib/libToolchainKit.a" -headers "$STAGING/$kind/headers")
  done
  xcodebuild -create-xcframework "${args[@]}" -output "$STAGING/ToolchainKit.xcframework" > /dev/null
  [ -d "$STAGING/clang-headers/lib/clang" ] || die "the clang-headers asset has no lib/clang"

  rm -f "$DIST/ToolchainKit.build-key"
  [ ! -e "$HEADERS" ] || mv "$HEADERS" "$STAGING/old-headers"
  mv "$STAGING/clang-headers" "$HEADERS"
  # Old framework out, stamp, new framework in: an interrupted run never leaves an unstamped or mislabeled one.
  [ ! -e "$XCF" ] || mv "$XCF" "$STAGING/old.xcframework"
  printf 'key %s\nslices %s\n' "$KEY" "$slices" > "$STAMP"
  mv "$STAGING/ToolchainKit.xcframework" "$XCF"
  rm -rf "$STAGING"
}

# --- the steps that use your Xcode ---
local_hash() {
  local f
  {
    echo "key $KEY"; echo "xcode $FOUND_XCODE"
    cd "$ROOT"
    for f in scripts/{make-resource-dir.sh,fetch-lc-deps.sh,retag-plugins.sh,build-slice.sh} \
             scripts/{dryrun.sh,make-sdk-slice.py,slice-sizes.py,check-autolink.py,check-overlay-pairs.py} \
             scripts/spike/stage-testing.sh host/MacroCompat/MacroOSCompat.c; do
      [ ! -f "$f" ] || echo "$f $(sha256_of "$f")"
    done
    find samples -type f ! -name '.*' | LC_ALL=C sort | while IFS= read -r f; do echo "$f $(sha256_of "$f")"; done
  } | shasum -a 256 | cut -d' ' -f1
}

common_outputs() {
  [ -d "$DIST/resource-dir/clang/include" ] && [ -f "$DIST/resource-dir/libclang_rt.ios.a" ] &&
    [ -f "$DIST/resource-dir/libclang_rt.iossim.a" ] && [ -d "$ROOT/vendor/LiveContainer/Dependencies/OpenSSL.xcframework" ]
}

slice_outputs() {
  case $1 in
    ios) [ -f "$DIST/macro-plugins/ios/libSwiftInProcPluginServer.dylib" ] ;;
    iossim) [ -f "$DIST/macro-plugins/sim/libSwiftInProcPluginServer.dylib" ] && [ -d "$DIST/testing/sim/Testing.framework" ] &&
      [ -d "$DIST/slice/iphoneos" ] && [ -d "$DIST/slice/iphonesimulator" ] ;;
  esac
}

write_local_stamp() { printf 'inputs %s\nslices %s\n' "$1" "$2" > "$LOCAL_STAMP"; }

run_local_steps() {
  local hash done_slices="" pending="" keep="" slice
  hash=$(local_hash)
  if [ -f "$LOCAL_STAMP" ] && [ "$(sed -n 's/^inputs //p' "$LOCAL_STAMP")" = "$hash" ]; then
    done_slices=$(sed -n 's/^slices //p' "$LOCAL_STAMP")
  fi
  for slice in $WANT; do
    has_word "$done_slices" "$slice" && slice_outputs "$slice" && common_outputs || pending+=" $slice"
  done
  [ -n "$pending" ] || return 0
  for slice in $done_slices; do has_word "$pending" "$slice" || keep+=" $slice"; done
  write_local_stamp "$hash" "$keep"

  OUT="$DIST/resource-dir" LLVM_BUILD="$HEADERS" "$ROOT/scripts/make-resource-dir.sh"
  "$ROOT/scripts/fetch-lc-deps.sh"
  for slice in $pending; do
    case $slice in
      ios) "$ROOT/scripts/retag-plugins.sh" ios ;;
      iossim)
        "$ROOT/scripts/retag-plugins.sh" sim
        "$ROOT/scripts/spike/stage-testing.sh" sim
        "$ROOT/scripts/build-slice.sh" ;;
    esac
  done
  write_local_stamp "$hash" "$keep$pending"
}

next_commands() {
  echo "Ready. Next:"
  if has_word "$WANT" iossim; then
    cat <<'EOF_SIM'
  # simulator build
  (cd host && xcodegen generate && xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath ../work/build/dd ARCHS=arm64 build)
EOF_SIM
  fi
  if has_word "$WANT" ios; then
    cat <<'EOF_DEVICE'
  # unsigned device IPA
  scripts/build-device-ipa.sh 1.0.0 --dev
EOF_DEVICE
  fi
}

check_tools
check_xcode
KEY=$(deps_key "$ROOT") || die "cannot compute the content key"
[ -f "$MANIFEST" ] || stale "there is no scripts/deps.json"
MANIFEST_ROWS=$(read_manifest) || exit 1
[ "$(head -1 <<<"$MANIFEST_ROWS")" = "$KEY" ] || stale "the toolchain inputs changed since scripts/deps.json was written"
[ ! -e "$XCF" ] || [ -f "$STAMP" ] || [ "$FORCE" = 1 ] ||
  die "work/dist/ToolchainKit.xcframework was built here, not fetched. Pass --force to replace it."

mkdir -p "$DIST"
have=$(fetched_slices)
if ! toolchain_present "$WANT" "$have"; then
  union=""
  for slice in "${ALL_SLICES[@]}"; do
    if has_word "$WANT" "$slice" || has_word "$have" "$slice"; then union+="${union:+ }$slice"; fi
  done
  fetch_toolchain "$union"
fi
run_local_steps
next_commands
