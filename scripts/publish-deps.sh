#!/usr/bin/env bash
# Publish the prebuilt toolchain that scripts/fetch-deps.sh downloads.
#
# usage: publish-deps.sh            prepare: pack the local build into work/dist/deps-assets/ and write
#                                   scripts/deps.json. No network.
#        publish-deps.sh --publish  maintainer only: create the GitHub pre-release holding those archives.
#
# Only what may be redistributed goes in: the ToolchainKit libraries and clang's builtin headers, both built
# from open source, with their licenses. Apple's parts are copied on each contributor's machine instead.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/deps-lib.sh
. "$ROOT/scripts/deps-lib.sh"

REPO=blackpaw-studio/appwright
DIST="$ROOT/work/dist"
XCF="$DIST/ToolchainKit.xcframework"
MANIFEST="$ROOT/scripts/deps.json"
TAR=/usr/bin/tar  # bsdtar: the flags below are its own
LICENSES=(Swift-LICENSE.txt swift-syntax-LICENSE.txt LLVM-LICENSE.txt cmark-gfm-LICENSE)

die() { echo "publish-deps: $*" >&2; exit 1; }

usage() { echo "usage: publish-deps.sh [--publish]" >&2; exit 2; }
[ $# -le 1 ] || usage
case ${1:-} in ""|--publish) ;; *) usage ;; esac

KEY=$(deps_key "$ROOT") || die "cannot compute the content key"
TAG=deps-${KEY:0:12}
OUT="$DIST/deps-assets/${KEY:0:12}"
asset_name() {  # asset_name <kind>
  case $1 in clang-headers) echo "clang-headers-${KEY:0:12}.tar.zst" ;; *) echo "toolchainkit-$1-${KEY:0:12}.tar.zst" ;; esac
}
KINDS=(ios iossim clang-headers)

# --- prepare ---
check_build() {
  local found slice
  found=$(xcode_build)
  [ "$found" = "$DEPS_XCODE_BUILD" ] || die "Xcode is build $found, the pinned one is $DEPS_XCODE_BUILD"
  [ "$(cat "$DIST/ToolchainKit.build-key" 2>/dev/null)" = "$KEY" ] ||
    die "work/dist/ToolchainKit.build-key is not the current key: rebuild (build-ios.sh ios, iossim; package-toolchain.sh ios iossim)"
  for slice in ios-arm64 ios-arm64-simulator; do
    [ -f "$XCF/$slice/libToolchainKit.a" ] || die "$XCF has no $slice slice"
  done
  [ "$(cat "$ROOT/work/build/ios/.deps-key" 2>/dev/null)" = "$KEY" ] ||
    die "the clang headers in work/build/ios are not from these inputs (scripts/build-ios.sh ios)"
}

# What package-toolchain.sh merged into each library must be our own build output: an object from Xcode or the SDK
# would be Apple's code inside an archive we publish.
check_link_inputs() {
  local variant record
  for variant in ios iossim; do
    record="$DIST/pkg-$variant/inputs.lib.txt"
    [ -s "$record" ] || die "no link inputs in $record: run scripts/package-toolchain.sh ios iossim"
    python3 -I - "$ROOT/work" "$record" <<'PY_INPUTS' || die "objects from outside work/ are linked into the $variant library"
import os, sys

work, record = sys.argv[1:]
# work/src and work/build/host may be symlinks to another checkout.
allowed = tuple(os.path.realpath(os.path.join(work, d)) + os.sep for d in ("", "src", "build/host"))
with open(record) as f:
    outside = [p for p in f.read().splitlines() if not (os.path.isabs(p) and os.path.realpath(p).startswith(allowed))]
if outside:
    sys.exit("\n".join(outside))
PY_INPUTS
  done
}

# notices <dir>: what every archive carries along with its payload.
notices() {
  local file
  mkdir -p "$1/LICENSES" "$1/patches"
  for file in "${LICENSES[@]}"; do cp "$ROOT/third-party-licenses/$file" "$1/LICENSES/"; done
  cp "$ROOT/LICENSE" "$1/LICENSES/Appwright-LICENSE"  # host/Toolchain's shim is part of the library
  cp "$ROOT"/patches/* "$1/patches/"
  awk '/^The on-device compiler/{on=1} /^The license texts/{on=0} on' "$ROOT/NOTICE" > "$1/NOTICE"
  [ -s "$1/NOTICE" ] || die "NOTICE has no 'The on-device compiler' section"
  {
    echo "Appwright prebuilt toolchain"
    echo "key: $KEY"
    echo "Xcode build: $DEPS_XCODE_BUILD"
    echo "minimum iOS: $DEPS_MIN_IOS"
    echo
    echo "Built by scripts/build-ios.sh and scripts/package-toolchain.sh of https://github.com/$REPO,"
    echo "which also holds host/Toolchain/ and the patches, from these github.com/swiftlang commits:"
    deps_table "$ROOT"
  } > "$1/SOURCES.txt"
}

stage() {  # stage <dir>
  local kind slice include
  include=$(echo "$ROOT"/work/build/ios/llvm/lib/clang/*/include)
  [ -d "$include" ] || die "no single clang include directory under work/build/ios/llvm/lib/clang"
  for kind in ios iossim; do
    case $kind in ios) slice=ios-arm64 ;; *) slice=ios-arm64-simulator ;; esac
    mkdir -p "$1/$kind/lib"
    cp "$XCF/$slice/libToolchainKit.a" "$1/$kind/lib/"
    cp -R "$XCF/$slice/Headers" "$1/$kind/headers"
  done
  mkdir -p "$1/clang-headers/lib/clang/$(basename "$(dirname "$include")")"
  cp -R "$include" "$1/clang-headers/lib/clang/$(basename "$(dirname "$include")")/include"
  for kind in "${KINDS[@]}"; do notices "$1/$kind"; done
}

check_contents() {  # check_contents <dir>
  local bad
  # Apple's binaries and interfaces, and links that could point anywhere.
  bad=$(find "$1" \( -name 'libclang_rt*' -o -name '*.dylib' -o -name '*.tbd' -o -name '*.swiftinterface' \
    -o -name '*.swiftmodule' -o -name '*Testing*.framework' -o -type l \))
  [ -z "$bad" ] || die "these must not be published:"$'\n'"$bad"
  "$ROOT/scripts/check-no-build-paths.sh" "$1" || die "the build leaks paths; rebuild with scripts/build-ios.sh"
}

pack() {  # pack <dir> <archive>: the same bytes for the same contents, with nothing from this machine
  find "$1" -type d -exec chmod 755 {} +
  find "$1" -type f -exec chmod 644 {} +
  TZ=UTC find "$1" -exec touch -t 200001010000 {} +
  (cd "$1" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort) > "$1.files"
  COPYFILE_DISABLE=1 "$TAR" --format ustar --no-recursion --uid 0 --gid 0 --uname root --gname wheel \
    --no-xattrs --no-mac-metadata --no-acls --no-fflags -cf - -C "$1" -T "$1.files" | zstd -19 -T0 -q -c > "$2"
}

write_manifest() {
  local kind args=()
  for kind in "${KINDS[@]}"; do args+=("$kind" "$OUT/$(asset_name "$kind")"); done
  python3 -I - "$MANIFEST" "$KEY" "$TAG" "$DEPS_XCODE_BUILD" "https://github.com/$REPO/releases/download/$TAG" "${args[@]}" <<'PY'
import hashlib, json, os, sys

manifest, key, tag, xcode, base = sys.argv[1:6]
assets = []
for kind, path in zip(sys.argv[6::2], sys.argv[7::2]):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    name = os.path.basename(path)
    assets.append({"name": name, "kind": kind, "url": f"{base}/{name}",
                   "sha256": digest.hexdigest(), "size": os.path.getsize(path)})
with open(manifest + ".tmp", "w") as f:
    json.dump({"key": key, "tag": tag, "xcodeBuild": xcode, "assets": assets}, f, indent=2)
    f.write("\n")
os.replace(manifest + ".tmp", manifest)
PY
}

# The one command that publishes, so what is printed for approval is what runs.
release_command() {  # release_command <commit>
  local kind
  RELEASE=(gh release create "$TAG")
  for kind in "${KINDS[@]}"; do RELEASE+=("$OUT/$(asset_name "$kind")"); done
  RELEASE+=(--repo "$REPO" --target "$1" --prerelease --latest=false
    --title "Prebuilt dependencies ${KEY:0:12}"
    --notes "ToolchainKit and clang headers for building Appwright, fetched by scripts/fetch-deps.sh. Not an app release. Each archive holds its licenses and source commits.")
}

prepare() {
  local kind
  command -v zstd > /dev/null || die "zstd is missing (brew install zstd)"
  check_build
  check_link_inputs
  STAGING=$(mktemp -d "$DIST/.deps-publish.XXXXXX")
  trap 'rm -rf "$STAGING"' EXIT
  stage "$STAGING"
  check_contents "$STAGING"
  rm -rf "$OUT"; mkdir -p "$OUT"
  for kind in "${KINDS[@]}"; do
    echo "packing $(asset_name "$kind")"
    pack "$STAGING/$kind" "$OUT/$(asset_name "$kind")"
  done
  write_manifest
  (cd "$OUT" && du -h -- *.tar.zst)
  release_command '<HEAD commit>'
  echo
  echo "Wrote scripts/deps.json. Commit and push it, then run: scripts/publish-deps.sh --publish"
  echo "which runs:"
  printf '%q ' "${RELEASE[@]}"; echo
}

# --- publish ---
# name, url, sha256 and size of each asset in the manifest; fails if the manifest is for other inputs.
manifest_assets() {
  python3 -I - "$MANIFEST" "$KEY" <<'PY'
import json, sys

manifest = json.load(open(sys.argv[1]))
if manifest["key"] != sys.argv[2]:
    sys.exit("publish-deps: scripts/deps.json is for other inputs: run publish-deps.sh again")
for a in manifest["assets"]:
    print(a["name"], a["url"], a["sha256"], a["size"])
PY
}

check_publishable() {
  local name url sha rc=0
  [ -f "$MANIFEST" ] || die "no scripts/deps.json: run publish-deps.sh first"
  ASSETS=$(manifest_assets) || exit 1
  # shellcheck disable=SC2015  # both must hold, else die
  git -C "$ROOT" cat-file -e HEAD:scripts/deps.json 2> /dev/null &&
    git -C "$ROOT" diff --quiet HEAD -- scripts/deps.json || die "commit scripts/deps.json first"
  [ -z "$(git -C "$ROOT" status --porcelain)" ] || die "the tree is not clean"
  git -C "$ROOT" fetch -q --prune origin || die "cannot fetch origin"
  [ -n "$(git -C "$ROOT" branch -r --contains HEAD --list 'origin/*')" ] || die "HEAD is not on origin: push it first"
  while read -r name url sha _; do
    [ -f "$OUT/$name" ] && [ "$(sha256_of "$OUT/$name")" = "$sha" ] ||
      die "$OUT/$name does not match scripts/deps.json: run publish-deps.sh again and commit"
  done <<<"$ASSETS"
  ! gh release view "$TAG" --repo "$REPO" > /dev/null 2>&1 || die "release $TAG already exists"
  git -C "$ROOT" ls-remote --exit-code --tags origin "refs/tags/$TAG" > /dev/null || rc=$?
  case $rc in 2) ;; 0) die "tag $TAG already exists" ;; *) die "cannot list the tags on origin" ;; esac
}

# Fetch each asset as a contributor would (no credentials) and compare.
check_published() {
  local name url sha _
  DOWNLOAD=$(mktemp -d "$DIST/.deps-publish.XXXXXX")
  trap 'rm -rf "$DOWNLOAD"' EXIT
  while read -r name url sha _; do
    curl -q -fsSL --retry 3 -o "$DOWNLOAD/$name" "$url" || die "published, but cannot download $url"
    [ "$(sha256_of "$DOWNLOAD/$name")" = "$sha" ] || die "published, but $name downloads with a different sha256"
    echo "verified $url"
  done <<<"$ASSETS"
}

publish() {
  check_publishable
  release_command "$(git -C "$ROOT" rev-parse HEAD)"
  "${RELEASE[@]}"
  check_published
}

if [ "${1:-}" = --publish ]; then publish; else prepare; fi
