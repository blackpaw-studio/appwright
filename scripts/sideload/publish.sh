#!/usr/bin/env bash
# Publish a built IPA to the SideStore/AltStore source on R2.
#
# usage: publish.sh <tag> "<release notes>" [--build N] [--target <sha>] [--dry-run]
#        publish.sh --site-only [--dry-run]
#        publish.sh --github-release-only <v-tag> "<release notes>" [--target <sha>] [--dry-run]
# <tag> is vX.Y.Z (public release) or vX.Y.Z-dev.N (dev build N); legacy sN / v1.0+N tags still work. Reads the IPA built
# by `scripts/build-device-ipa.sh X.Y.Z --public|--dev` (work/dist/<Name>-<version>-<build>.ipa). A dev tag carries the
# build; for a public tag the build is the only work/dist IPA of that version (several: --build N is required), or
# --build N. --github-release-only takes it from the version's entry in sideload/versions-public.json instead.
# It prints version, build and IPA path before uploading anything.
# Env (set by the caller, e.g. via `op run --env-file=scripts/sideload/.env.op.local`; never hardcoded):
#   AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT SIDELOAD_BUCKET
#   SIDELOAD_PUBLIC_BASE   the public base URL; its path, if any, is the object key prefix. The public release is
#                          https://apps.blackpaw.studio (no prefix); the private test channel is https://pub-….r2.dev/<secret-prefix>
# Uploads, in order: the IPA, the icon, the site pages (site/index.html, site/app-icon.png, site/privacy.html,
# site/screenshots/*, site/add/*.html, site/badges/**/*.svg), then (after verifying them) source.json.
# --site-only uploads and verifies just the site pages. It needs no tag or IPA and leaves the IPA, source.json and
# the history file alone.
#   SIDELOAD_HISTORY       optional; history file (default sideload/versions.json). The public release uses sideload/versions-public.json.
#   SIDELOAD_MAX_VERSIONS  optional; how many versions the source keeps (default: make_source.py's default)
# --dry-run uploads nothing, needs only SIDELOAD_PUBLIC_BASE, and prints the generated source.json.
# Public tags (vX.Y.Z, legacy v1.0+N) also create a GitHub Release with the IPA attached, as the last step, after R2 is fully published.
# That needs SIDELOAD_PUBLIC_BASE to be exactly https://apps.blackpaw.studio; a v* tag on any other base is refused
# (set SIDELOAD_SKIP_GITHUB_RELEASE=1 to publish it without a release). The release tags the build commit recorded in
# work/dist/<Name>-<slug>.sha by build-device-ipa.sh (refused if missing or dirty; --target <sha> overrides). That
# commit must be on origin/main, and a tag already on origin must point at it.
# Dev tags (-dev.N, sN) and --site-only never do. A dev tag needs a private base (path prefix), a public tag the public base. A failure there leaves R2 published and prints the command to retry by hand.
# Before any upload (also in --dry-run) it checks that gh exists, HEAD is on origin/main and no release for the tag exists.
#   GITHUB_RELEASE_REPO           optional; repo for the release (default blackpaw-studio/appwright)
#   SIDELOAD_SKIP_GITHUB_RELEASE  optional; set to 1 to skip the GitHub release on a public publish
# --github-release-only creates just the GitHub release from the work/dist IPA (to backfill an already-published
# version); --target <sha> tags that commit instead of HEAD. It needs no R2 or SIDELOAD_PUBLIC_BASE settings.
# On success it rewrites the history file (commit it). Secrets and the prefix are never printed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=lib.sh
. "$ROOT/scripts/sideload/lib.sh"

GH_REPO=${GITHUB_RELEASE_REPO:-blackpaw-studio/appwright}

resolve_ipa() {  # resolve_ipa <tag> <build-override> [history]: sets VERSION CHANNEL_WANT BUILD IPA_SRC; fails if no IPA
  local dist="$ROOT/work/dist" cands
  read -r VERSION CHANNEL_WANT BUILD < <(release_info "$1") || return 1
  [ -z "$2" ] || BUILD=$((10#$2))
  if [ "$BUILD" = - ]; then   # public tag: the build is not in the tag
    if [ -n "${3:-}" ]; then  # backfill of a published release: the history file names its build
      BUILD=$(history_build_for "$3" "$VERSION")
      [ -n "$BUILD" ] || { echo "no $VERSION entry in ${3##*/}; pass --build N" >&2; return 1; }
    else
      cands=$(dist_builds "$dist" "$VERSION")
      case $(printf '%s' "$cands" | grep -c .) in
        0) echo "no work/dist/$NAME-$VERSION-<build>.ipa (run scripts/build-device-ipa.sh $VERSION --public)" >&2; return 1 ;;
        1) BUILD=$cands ;;
        *) echo "several $VERSION builds in work/dist ($(echo $cands | tr ' ' ',')); pass --build N to choose the tested one" >&2; return 1 ;;
      esac
    fi
  fi
  IPA_SRC="$dist/$(ipa_name "$NAME" "$VERSION" "$BUILD")"
  if [ ! -f "$IPA_SRC" ] && [[ $1 =~ \+ ]]; then IPA_SRC="$dist/$NAME-v$VERSION-$BUILD.ipa"; fi   # legacy v1.0+N builds
  [ -f "$IPA_SRC" ] || { echo "missing $IPA_SRC (publish an IPA that exists in work/dist, or build the next build number with scripts/build-device-ipa.sh $VERSION --$CHANNEL_WANT; never rebuild a number that may already be shipped)" >&2; return 1; }
  echo "publishing $NAME $VERSION ($BUILD) from $IPA_SRC" >&2
}

gh_preflight() {  # gh_preflight <tag> <sha>: fail early unless a release for <tag> at <sha> can be created
  local tag=$1 sha=$2 out
  command -v gh >/dev/null || { echo "gh not found; install the GitHub CLI or set SIDELOAD_SKIP_GITHUB_RELEASE=1" >&2; return 1; }
  git -C "$ROOT" fetch --quiet --no-tags origin main || { echo "git fetch origin main failed" >&2; return 1; }
  git -C "$ROOT" merge-base --is-ancestor "$sha" origin/main \
    || { echo "commit $sha is not on origin/main; push it before a public release" >&2; return 1; }
  if out=$(gh release view "$tag" --repo "$GH_REPO" 2>&1); then
    echo "a GitHub release for $tag already exists in $GH_REPO" >&2; return 1
  fi
  local remote
  remote=$(git -C "$ROOT" ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}") || { echo "git ls-remote origin failed" >&2; return 1; }
  if [ -n "$remote" ] && ! printf '%s\n' "$remote" | cut -f1 | grep -qx "$sha"; then
    echo "tag $tag already exists on origin at a different commit than $sha (gh ignores --target for an existing tag)" >&2; return 1
  fi
  case $out in
    *"not found"*|*"Not Found"*) ;;
    *) echo "could not check for an existing release of $tag in $GH_REPO: $out" >&2; return 1 ;;
  esac
}

release_sha() {  # release_sha <ipa> <target-or-empty>: the commit to tag; an explicit target wins over the build's .sha file
  local ipa=$1 target=$2 f line
  if [ -n "$target" ]; then git -C "$ROOT" rev-parse --verify --quiet "$target^{commit}" || { echo "unknown commit $target" >&2; return 1; }; return; fi
  f="${ipa%.ipa}.sha"
  [ -f "$f" ] || { echo "missing $f (the build commit is unknown); pass --target <sha> to name the commit" >&2; return 1; }
  line=$(cat "$f")
  [ "${line#* }" = clean ] || { echo "$f says the build tree was dirty; build from a clean commit or pass --target <sha>" >&2; return 1; }
  git -C "$ROOT" rev-parse --verify --quiet "${line%% *}^{commit}" || { echo "unknown commit in $f" >&2; return 1; }
}

gh_release() {  # gh_release <tag> <sha> <ipa> <name> <version> <build> <notes>; honours $DRY
  local tag=$1 sha=$2 ipa=$3 name=$4 version=$5 build=$6 notes=$7
  local cmd=(gh release create "$tag" "$ipa#$name-$version-$build.ipa" --repo "$GH_REPO" --target "$sha" \
    --title "$name $version ($build)" --notes "$notes")
  if [ "$DRY" = 1 ]; then
    printf '[dry-run] would run:'; printf ' %q' "${cmd[@]}"; printf '\n'
    return 0
  fi
  if ! "${cmd[@]}"; then
    echo "GitHub release FAILED (R2 is already published). Retry by hand:" >&2
    printf '  scripts/sideload/publish.sh --github-release-only %q %q --target %q\n' "$tag" "$notes" "$sha" >&2
    return 1
  fi
  echo "created GitHub release $tag in $GH_REPO"
}

SITE_ONLY=0; DRY=0; GH_RELEASE=0; GH_SHA=""
if [ "${1:-}" = "--github-release-only" ]; then
  TAG=${2:?tag, e.g. v1.1.0}
  NOTES=${3:?release notes}
  shift 3
  TARGET=""; BUILD_OVERRIDE=""
  while [ $# -gt 0 ]; do
    case $1 in
      --dry-run) DRY=1; shift ;;
      --target) TARGET=${2:?--target needs a sha}; shift 2 ;;
      --build) BUILD_OVERRIDE=${2:?--build needs a number}; shift 2 ;;
      *) echo "usage: publish.sh --github-release-only <tag> \"<notes>\" [--target <sha>] [--dry-run]" >&2; exit 2 ;;
    esac
  done
  NAME=$(app_file_name "$ROOT")
  resolve_ipa "$TAG" "$BUILD_OVERRIDE" "$ROOT/sideload/versions-public.json" || exit 1
  [ "$CHANNEL_WANT" = public ] || { echo "GitHub releases are for public tags (vX.Y.Z) only, not $TAG" >&2; exit 2; }
  GH_SHA=$(release_sha "$IPA_SRC" "$TARGET") || exit 1
  gh_preflight "$TAG" "$GH_SHA"
  gh_release "$TAG" "$GH_SHA" "$IPA_SRC" "$NAME" "$VERSION" "$BUILD" "$NOTES"
  exit 0
elif [ "${1:-}" = "--site-only" ]; then
  SITE_ONLY=1
  case ${2:-} in "") ;; --dry-run) DRY=1 ;; *) echo "usage: publish.sh --site-only [--dry-run]" >&2; exit 2 ;; esac
else
  TAG=${1:?tag, e.g. v1.1.0 or v1.1.0-dev.61}
  NOTES=${2:?release notes}
  release_info "$TAG" >/dev/null   # fail on an unsupported tag before anything else
  shift 2
  TARGET=""; BUILD_OVERRIDE=""
  while [ $# -gt 0 ]; do
    case $1 in
      --dry-run) DRY=1; shift ;;
      --target) TARGET=${2:?--target needs a sha}; shift 2 ;;
      --build) BUILD_OVERRIDE=${2:?--build needs a number}; shift 2 ;;
      *) echo "usage: publish.sh <tag> \"<notes>\" [--build N] [--target <sha>] [--dry-run]" >&2; exit 2 ;;
    esac
  done
fi

BASE=${SIDELOAD_PUBLIC_BASE:?SIDELOAD_PUBLIC_BASE}
BASE=${BASE%/}
REST=${BASE#*://}
case $REST in */*) PREFIX=${REST#*/} ;; *) PREFIX="" ;; esac   # path after the host; empty at the bucket root
if [ "$DRY" = 0 ]; then
  : "${AWS_ACCESS_KEY_ID:?}" "${AWS_SECRET_ACCESS_KEY:?}" "${R2_ENDPOINT:?}" "${SIDELOAD_BUCKET:?}"
fi

mask() {
  if [ -n "$PREFIX" ]; then sed "s|$PREFIX|<prefix>|g; s|${SIDELOAD_PUBLIC_BASE%%://*}://[^/]*/|<base>/|g"; else cat; fi
}
CHANNEL=dev; [ -n "$PREFIX" ] || CHANNEL=public   # public = bucket root: Appwright only, never merges the live dev source
KEY_PREFIX=${PREFIX:+$PREFIX/}            # object keys: <prefix>/<name>, or just <name> at the root
LABEL=${PREFIX:+<prefix>/}                # what logs show instead of the prefix

# The site pages, as paths relative to site/ (each is also its object key).
SITE="$ROOT/site"
for f in index.html app-icon.png privacy.html; do [ -f "$SITE/$f" ] || { echo "missing $SITE/$f" >&2; exit 1; }; done
SHOTS=()
for f in "$SITE"/screenshots/*; do [ -f "$f" ] && SHOTS+=("screenshots/${f##*/}"); done
[ ${#SHOTS[@]} -gt 0 ] || { echo "no screenshots in $SITE/screenshots" >&2; exit 1; }
ADD=()
for f in "$SITE"/add/*.html; do [ -f "$f" ] && ADD+=("add/${f##*/}"); done
[ ${#ADD[@]} -gt 0 ] || { echo "no pages in $SITE/add" >&2; exit 1; }
BADGES=()
while IFS= read -r f; do BADGES+=("${f#"$SITE"/}"); done < <(find "$SITE/badges" -type f -name '*.svg' | LC_ALL=C sort)
[ ${#BADGES[@]} -gt 0 ] || { echo "no badges in $SITE/badges" >&2; exit 1; }
SITE_FILES=(index.html app-icon.png privacy.html "${SHOTS[@]}" "${ADD[@]}" "${BADGES[@]}")
site_type() {  # site_type <file>: the content type for a site file, or fail
  case "${1##*.}" in
    html) echo text/html ;;
    svg) echo image/svg+xml ;;
    png) echo image/png ;;
    jpg|jpeg) echo image/jpeg ;;
    *) echo "unsupported site file type: $1" >&2; return 1 ;;
  esac
}
for f in "${SITE_FILES[@]}"; do site_type "$f" > /dev/null; done
SITE_SUMMARY="${LABEL}index.html, ${LABEL}app-icon.png, ${LABEL}privacy.html, ${#SHOTS[@]} files under ${LABEL}screenshots/, ${#ADD[@]} under ${LABEL}add/, ${#BADGES[@]} under ${LABEL}badges/"

if [ "$SITE_ONLY" = 0 ]; then
HISTORY=${SIDELOAD_HISTORY:-sideload/versions.json}; case $HISTORY in /*) ;; *) HISTORY="$ROOT/$HISTORY" ;; esac
[ -f "$HISTORY" ] || { echo "missing history file $HISTORY" >&2; exit 1; }
MAX_ARGS=(); [ -n "${SIDELOAD_MAX_VERSIONS:-}" ] && MAX_ARGS=(--max-versions "$SIDELOAD_MAX_VERSIONS")

NAME=$(app_file_name "$ROOT")
resolve_ipa "$TAG" "$BUILD_OVERRIDE" || exit 1
[ "$CHANNEL_WANT" = "$CHANNEL" ] \
  || { echo "refusing: $TAG is a $CHANNEL_WANT tag but SIDELOAD_PUBLIC_BASE is the $CHANNEL channel (public = https://apps.blackpaw.studio, dev = a base with a path prefix)" >&2; exit 1; }
ICON="$ROOT/sideload/icon.png"
[ -f "$ICON" ] || { echo "missing $ICON" >&2; exit 1; }
case $CHANNEL_WANT in public) [ "${SIDELOAD_SKIP_GITHUB_RELEASE:-}" = 1 ] || GH_RELEASE=1 ;; esac
if [ "$GH_RELEASE" = 1 ]; then   # fail before any R2 work, also in dry-run
  PUBLIC_BASE_NORM=$BASE; while [ "${PUBLIC_BASE_NORM%/}" != "$PUBLIC_BASE_NORM" ]; do PUBLIC_BASE_NORM=${PUBLIC_BASE_NORM%/}; done
  [ "$PUBLIC_BASE_NORM" = https://apps.blackpaw.studio ] \
    || { echo "refusing: $TAG is a public tag but SIDELOAD_PUBLIC_BASE is not the public source (https://apps.blackpaw.studio); use a vX.Y.Z-dev.N tag for the private channel, or set SIDELOAD_SKIP_GITHUB_RELEASE=1" >&2; exit 1; }
  GH_SHA=$(release_sha "$IPA_SRC" "$TARGET") || exit 1
  gh_preflight "$TAG" "$GH_SHA"
fi
fi

if [ "$SITE_ONLY" = 1 ] && [ "$DRY" = 1 ]; then
  echo "[dry-run] nothing uploaded; would put $SITE_SUMMARY; source.json, the IPA and the history are untouched" >&2
  printf '%s\n' "${SITE_FILES[@]}"
  exit 0
fi

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
if [ "$SITE_ONLY" = 0 ]; then
IPA_NAME=$(ipa_name "$NAME" "$VERSION" "$BUILD")
cp "$IPA_SRC" "$WORK/$IPA_NAME"

# The base (secret prefix) reaches Python through the environment, not argv.
SIDELOAD_PUBLIC_BASE="$BASE" python3 -I "$ROOT/scripts/sideload/make_source.py" --ipa "$WORK/$IPA_NAME" \
  --notes "$NOTES" --history "$HISTORY" "${MAX_ARGS[@]}" --channel "$CHANNEL" \
  --out-source "$WORK/source.json" --out-generated "$WORK/source.generated.json" --out-history "$WORK/versions.json"

if [ "$DRY" = 1 ]; then
  echo "[dry-run] nothing uploaded; would put ${LABEL}ipa/$IPA_NAME, ${LABEL}icon.png, $SITE_SUMMARY, then ${LABEL}source.json" >&2
  cat "$WORK/source.json"
  [ "$GH_RELEASE" = 0 ] || gh_release "$TAG" "$GH_SHA" "$IPA_SRC" "$NAME" "$VERSION" "$BUILD" "$NOTES"
  exit 0
fi
fi

put() {  # put <file> <key> <content-type> [cache-control]
  local args=(s3 cp "$1" "s3://$SIDELOAD_BUCKET/$KEY_PREFIX$2" --endpoint-url "$R2_ENDPOINT" \
    --content-type "$3" --only-show-errors)
  [ -n "${4:-}" ] && args+=(--cache-control "$4")
  AWS_DEFAULT_REGION=auto aws "${args[@]}" 2> >(mask >&2) || { echo "upload FAILED: $LABEL$2" >&2; return 1; }
  echo "uploaded $LABEL$2"
}
fail=0
check() {  # check <url> [expected-size]
  local out code len
  out=$(curl -sI -o /dev/null -w '%{http_code} %header{content-length}' "$1") || out="000 "
  code=${out%% *}; len=${out#* }
  if [ "$code" != 200 ] || { [ -n "${2:-}" ] && [ "$len" != "$2" ]; }; then
    echo "verify FAILED: $(mask <<<"$1") -> http $code, length ${len:-?} (want ${2:-any})" >&2; fail=1
  else
    echo "verified $(mask <<<"$1") (200${2:+, $len bytes})"
  fi
}

publish_site() {  # upload every site file, then verify each one
  local f type
  for f in "${SITE_FILES[@]}"; do
    type=$(site_type "$f")
    if [ "$type" = text/html ]; then put "$SITE/$f" "$f" "$type" no-cache; else put "$SITE/$f" "$f" "$type"; fi
  done
  for f in "${SITE_FILES[@]}"; do
    case $(site_type "$f") in
      text/html|image/svg+xml) check "$BASE/$f" ;;   # can be served compressed with no Content-Length; status only
      *) check "$BASE/$f" "$(stat -f%z "$SITE/$f")" ;;
    esac
  done
}

if [ "$SITE_ONLY" = 1 ]; then
  publish_site
  [ "$fail" = 0 ] || { echo "site verification failed" >&2; exit 1; }
  echo "published the site pages; source.json, the IPA and the history are untouched"
  exit 0
fi

# Order matters: the live source.json must never point at an IPA that isn't there.
put "$WORK/$IPA_NAME" "ipa/$IPA_NAME" application/octet-stream
put "$ICON" icon.png image/png
check "$BASE/ipa/$IPA_NAME" "$(stat -f%z "$WORK/$IPA_NAME")"
[ "$fail" = 0 ] || { echo "IPA verification failed; source.json NOT uploaded" >&2; exit 1; }

# The public pages (landing page, privacy policy, screenshots the source points at) go up and are verified before source.json.
publish_site
[ "$fail" = 0 ] || { echo "site verification failed; source.json NOT uploaded" >&2; exit 1; }

if [ "$CHANNEL" = dev ]; then
  # Re-read the live source over S3 and merge again (other apps may have published during the uploads above),
  # then write it only if the object is unchanged (If-Match / If-None-Match); retries a few times, else aborts.
  python3 -I "$ROOT/scripts/sideload/publish_source.py" --generated "$WORK/source.generated.json" \
    --key "${KEY_PREFIX}source.json" 2> >(mask >&2) || { echo "source.json NOT uploaded" >&2; exit 1; }
else
  put "$WORK/source.json" source.json application/json no-cache   # goes live here
fi
check "$BASE/source.json"
[ "$fail" = 0 ] || exit 1

cp "$WORK/versions.json" "$HISTORY"
echo "published $NAME $VERSION ($BUILD); commit ${HISTORY#"$ROOT"/}"

[ "$GH_RELEASE" = 0 ] || gh_release "$TAG" "$GH_SHA" "$IPA_SRC" "$NAME" "$VERSION" "$BUILD" "$NOTES"
