#!/usr/bin/env bash
# Publish a built IPA to the SideStore/AltStore source on R2.
#
# usage: publish.sh <tag> "<release notes>" [--dry-run]
# Reads the IPA built by `scripts/build-device-ipa.sh <tag>` (work/dist/<Name>-<tag>.ipa).
# Env (set by the caller, e.g. via `op run --env-file=scripts/sideload/.env.op.local`; never hardcoded):
#   AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT SIDELOAD_BUCKET
#   SIDELOAD_PUBLIC_BASE   the public base URL; its path, if any, is the object key prefix. The public release is
#                          https://apps.blackpaw.studio (no prefix); the private test channel is https://pub-….r2.dev/<secret-prefix>
# Uploads, in order: the IPA, the icon, site/privacy.html and site/screenshots/*, then (after verifying them) source.json.
#   SIDELOAD_HISTORY       optional; history file (default sideload/versions.json). The public release uses sideload/versions-public.json.
#   SIDELOAD_MAX_VERSIONS  optional; how many versions the source keeps (default: make_source.py's default)
# The IPA is read from work/dist/<Name>-<tag slug>.ipa, where the slug is the tag with "+" replaced by "-".
# --dry-run uploads nothing, needs only SIDELOAD_PUBLIC_BASE, and prints the generated source.json.
# On success it rewrites the history file (commit it). Secrets and the prefix are never printed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=lib.sh
. "$ROOT/scripts/sideload/lib.sh"

TAG=${1:?tag, e.g. s11 or v1.0+45}
NOTES=${2:?release notes}
tag_versions "$TAG" >/dev/null   # fail on an unsupported tag before anything else
DRY=0; [ "${3:-}" = "--dry-run" ] && DRY=1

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
KEY_PREFIX=${PREFIX:+$PREFIX/}            # object keys: <prefix>/<name>, or just <name> at the root
LABEL=${PREFIX:+<prefix>/}                # what logs show instead of the prefix

HISTORY=${SIDELOAD_HISTORY:-sideload/versions.json}; case $HISTORY in /*) ;; *) HISTORY="$ROOT/$HISTORY" ;; esac
[ -f "$HISTORY" ] || { echo "missing history file $HISTORY" >&2; exit 1; }
MAX_ARGS=(); [ -n "${SIDELOAD_MAX_VERSIONS:-}" ] && MAX_ARGS=(--max-versions "$SIDELOAD_MAX_VERSIONS")

NAME=$(app_file_name "$ROOT")
IPA_SRC="$ROOT/work/dist/$NAME-$(tag_slug "$TAG").ipa"
[ -f "$IPA_SRC" ] || { echo "missing $IPA_SRC (run scripts/build-device-ipa.sh $TAG)" >&2; exit 1; }
ICON="$ROOT/sideload/icon.png"
[ -f "$ICON" ] || { echo "missing $ICON" >&2; exit 1; }
PRIVACY="$ROOT/site/privacy.html"
[ -f "$PRIVACY" ] || { echo "missing $PRIVACY" >&2; exit 1; }
SHOTS=()
for f in "$ROOT"/site/screenshots/*; do [ -f "$f" ] && SHOTS+=("$f"); done
[ ${#SHOTS[@]} -gt 0 ] || { echo "no screenshots in $ROOT/site/screenshots" >&2; exit 1; }
shot_type() {  # shot_type <file>: the content type for a screenshot, or fail
  case "${1##*.}" in
    png) echo image/png ;;
    jpg|jpeg) echo image/jpeg ;;
    *) echo "unsupported screenshot type: $1" >&2; return 1 ;;
  esac
}
for f in "${SHOTS[@]}"; do shot_type "$f" > /dev/null; done

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
read -r VERSION BUILD < <(tag_versions "$TAG")
IPA_NAME="$NAME-$VERSION-$BUILD.ipa"
cp "$IPA_SRC" "$WORK/$IPA_NAME"

# The base (secret prefix) reaches Python through the environment, not argv.
SIDELOAD_PUBLIC_BASE="$BASE" python3 -I "$ROOT/scripts/sideload/make_source.py" --ipa "$WORK/$IPA_NAME" \
  --notes "$NOTES" --history "$HISTORY" "${MAX_ARGS[@]}" \
  --out-source "$WORK/source.json" --out-history "$WORK/versions.json"

if [ "$DRY" = 1 ]; then
  echo "[dry-run] nothing uploaded; would put ${LABEL}ipa/$IPA_NAME, ${LABEL}icon.png, ${LABEL}privacy.html, ${#SHOTS[@]} files under ${LABEL}screenshots/, then ${LABEL}source.json" >&2
  cat "$WORK/source.json"
  exit 0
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

# Order matters: the live source.json must never point at an IPA that isn't there.
put "$WORK/$IPA_NAME" "ipa/$IPA_NAME" application/octet-stream
put "$ICON" icon.png image/png
check "$BASE/ipa/$IPA_NAME" "$(stat -f%z "$WORK/$IPA_NAME")"
[ "$fail" = 0 ] || { echo "IPA verification failed; source.json NOT uploaded" >&2; exit 1; }

# The public pages the source points at (privacy policy, screenshots) go up and are verified before source.json.
put "$PRIVACY" privacy.html text/html no-cache
for f in "${SHOTS[@]}"; do put "$f" "screenshots/$(basename "$f")" "$(shot_type "$f")"; done
check "$BASE/privacy.html"  # HTML can be served compressed with no Content-Length; check status only
check "$BASE/screenshots/$(basename "${SHOTS[0]}")" "$(stat -f%z "${SHOTS[0]}")"
[ "$fail" = 0 ] || { echo "site verification failed; source.json NOT uploaded" >&2; exit 1; }

put "$WORK/source.json" source.json application/json no-cache   # goes live here
check "$BASE/source.json"
[ "$fail" = 0 ] || exit 1

cp "$WORK/versions.json" "$HISTORY"
echo "published $NAME $VERSION ($BUILD); commit ${HISTORY#"$ROOT"/}"
