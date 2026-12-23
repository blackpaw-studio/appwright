#!/usr/bin/env bash
# Build a sideload-ready device IPA (installs through SideStore or AltStore Classic): xcodegen, unsigned Release archive, ad-hoc package.
# Output: work/dist/<AppName>-<version>-<build>.ipa (AppName = APP_DISPLAY_NAME in host/project.yml, spaces removed;
# sha256 printed by package-ipa.sh) plus a .sha file naming the build commit.
# Needs work/dist/ToolchainKit.xcframework with an `ios` slice (scripts/package-toolchain.sh).
#
# The version is SemVer MAJOR.MINOR.PATCH (CFBundleShortVersionString); the build is a monotonic integer
# (CFBundleVersion) that SideStore/AltStore compare to detect updates. The build defaults to one more than the highest
# build already used (local and origin tags v*+N / v*-dev.N, plus sideload/versions*.json); --build N overrides it.
# It must never repeat or decrease. The release tag is vX.Y.Z (--public) or vX.Y.Z-dev.N (--dev); this script prints it.
#
# usage: build-device-ipa.sh <X.Y.Z> (--dev | --public) [--build N [--force-build]]   (run in the background: it archives)
#        build-device-ipa.sh sN                                       (legacy private tag: version 0.N, build N)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=sideload/lib.sh
. "$ROOT/scripts/sideload/lib.sh"
usage() { echo "usage: build-device-ipa.sh <X.Y.Z> (--dev | --public) [--build N [--force-build]]" >&2; exit 2; }
VERSION_ARG=${1:-}; [ -n "$VERSION_ARG" ] || usage; shift
CHANNEL=""; BUILD=""; FORCE_BUILD=0
if [[ $VERSION_ARG =~ ^s[0-9] ]]; then
  read -r MARKETING CHANNEL BUILD < <(release_info "$VERSION_ARG")
else
  MARKETING=${VERSION_ARG#v}
  while [ $# -gt 0 ]; do
    case $1 in
      --dev) CHANNEL=dev; shift ;;
      --public) CHANNEL=public; shift ;;
      --build) BUILD=${2:?--build needs a number}; shift 2 ;;
      --force-build) FORCE_BUILD=1; shift ;;
      *) usage ;;
    esac
  done
  [ -n "$CHANNEL" ] || usage
  [[ -z $BUILD || $BUILD =~ ^[0-9]+$ ]] || { echo "error: --build must be an integer" >&2; exit 2; }
  NEXT=$(next_build "$ROOT")
  [ -n "$BUILD" ] || BUILD=$NEXT
  BUILD=$((10#$BUILD))
  if [ "$BUILD" -lt "$NEXT" ] && [ "$FORCE_BUILD" != 1 ]; then
    echo "error: build $BUILD is already used or lower than the next free build ($NEXT); store updates need a strictly increasing build. Pass --force-build to override." >&2; exit 2
  fi
  release_tag "$MARKETING" "$CHANNEL" "$BUILD" >/dev/null   # validates the version
fi
TAG=$(release_tag "$MARKETING" "$CHANNEL" "$BUILD" 2>/dev/null || echo "$VERSION_ARG")
APP_NAME_SAFE=$(app_file_name "$ROOT")
SLUG="$MARKETING-$BUILD"
echo "building $APP_NAME_SAFE $MARKETING ($BUILD), $CHANNEL channel, release tag $TAG"
ARCHIVE="$ROOT/work/dist/$APP_NAME_SAFE-$SLUG.xcarchive"
IPA="$ROOT/work/dist/$(ipa_name "$APP_NAME_SAFE" "$MARKETING" "$BUILD")"
HEAVY=(); command -v heavy >/dev/null && HEAVY=(heavy)

"$ROOT/scripts/fetch-lc-deps.sh"   # OpenSSL.xcframework for the vendored LiveContainer ZSign
(cd "$ROOT/host" && xcodegen generate)
rm -rf "$ARCHIVE"
(cd "$ROOT/host" && ${HEAVY[@]+"${HEAVY[@]}"} xcodebuild -project OnDeviceSwift.xcodeproj -scheme OnDeviceSwift \
  -configuration Release -sdk iphoneos -destination generic/platform=iOS \
  -derivedDataPath "$ROOT/work/build/host-app-device" -archivePath "$ARCHIVE" \
  archive CODE_SIGNING_ALLOWED=NO \
  MARKETING_VERSION="$MARKETING" CURRENT_PROJECT_VERSION="$BUILD") > "$ROOT/work/app-device-archive-$SLUG.log" 2>&1 \
  || { tail -30 "$ROOT/work/app-device-archive-$SLUG.log"; exit 1; }
"$ROOT/scripts/package-ipa.sh" "$ARCHIVE" "$IPA"
"$ROOT/scripts/check-ipa-signable.sh" "$IPA" || { rm -f "$IPA"; exit 1; }
# Record the build commit next to the IPA (publish.sh tags the GitHub release with it); "dirty" if the tree had changes.
printf '%s %s\n' "$(git -C "$ROOT" rev-parse HEAD)" "$([ -n "$(git -C "$ROOT" status --porcelain)" ] && echo dirty || echo clean)" > "${IPA%.ipa}.sha"
# The iOS SDK is Apple's to distribute; users download it. BUNDLE_IPHONEOS_SDK=1 is for dev builds only.
if [ "${BUNDLE_IPHONEOS_SDK:-0}" != 1 ] && unzip -Z1 "$IPA" | grep '^Payload/[^/]*\.app/SDK/iphoneos/' >/dev/null; then
  echo "error: $IPA bundles SDK/iphoneos; the release IPA must not ship Apple's SDK" >&2
  rm -f "$IPA"; exit 1
fi
