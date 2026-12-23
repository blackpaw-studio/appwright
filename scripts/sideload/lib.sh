# Shared helpers for the sideload scripts (sourced, not executed).

# app_file_name <root>: APP_DISPLAY_NAME from host/project.yml with whitespace removed.
app_file_name() {
  sed -n 's/^ *APP_DISPLAY_NAME: *//p' "$1/host/project.yml" | head -1 | tr -d ' "'"'"
}

# release_info <tag>: prints "<marketing> <channel> <build-or-'-'>" for a release tag; an unsupported tag is an error.
#   vX.Y.Z           -> "X.Y.Z public -"   (build is not in a public tag; see ipa_build)
#   vX.Y.Z-dev.N     -> "X.Y.Z dev N"      (the dev tag carries its build number)
#   vMAJOR.MINOR[.PATCH]+BUILD (legacy, v1.0+45) -> "1.0 public 45"
#   sN or sN-suffix (legacy private tags)        -> "0.N dev N"
release_info() {
  if [[ $1 =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    echo "${BASH_REMATCH[1]} public -"
  elif [[ $1 =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-dev\.([0-9]+)$ ]]; then
    echo "${BASH_REMATCH[1]} dev $((10#${BASH_REMATCH[2]}))"
  elif [[ $1 =~ ^v([0-9]+\.[0-9]+(\.[0-9]+)?)\+([0-9]+)$ ]]; then
    echo "${BASH_REMATCH[1]} public $((10#${BASH_REMATCH[3]}))"
  elif [[ $1 =~ ^s([0-9]+) ]]; then
    local n=$((10#${BASH_REMATCH[1]}))
    echo "0.$n dev $n"
  else
    echo "error: unsupported tag '$1' (want vX.Y.Z, vX.Y.Z-dev.N, or a legacy sN / vX.Y+N tag)" >&2
    return 1
  fi
}

# release_tag <version> <channel> <build>: the tag name. Public: vX.Y.Z. Dev: vX.Y.Z-dev.N.
release_tag() {
  [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: version '$1' must be MAJOR.MINOR.PATCH (e.g. 1.1.0)" >&2; return 1; }
  case $2 in
    public) echo "v$1" ;;
    dev) echo "v$1-dev.$3" ;;
    *) echo "error: channel must be public or dev, not '$2'" >&2; return 1 ;;
  esac
}

# tag_versions <tag>: prints "<marketing> <build>" for tags that carry a build (dev, legacy). Public vX.Y.Z has none: error.
tag_versions() {
  local v c b
  read -r v c b < <(release_info "$1") || return 1
  [ "$b" != - ] || { echo "error: tag '$1' carries no build number" >&2; return 1; }
  echo "$v $b"
}

# highest_build <history.json>...: reads tag names on stdin; prints the highest build number seen across the tags
# (v1.0+N legacy, vX.Y.Z-dev.N, sN) and every "buildVersion" in the history files (they record public builds,
# whose tags carry no number). Prints 0 when there is none.
highest_build() {
  { sed -nE 's/^v[0-9.]+\+([0-9]+)$/\1/p; s/^v[0-9.]+-dev\.([0-9]+)$/\1/p'
    [ $# -gt 0 ] && grep -ohE '"buildVersion": *"[0-9]+"' "$@" 2>/dev/null | grep -oE '[0-9]+'

    echo 0; } | sort -n | tail -1
}

# dist_builds <dist-dir> [version]: build numbers of the IPAs/.sha files in work/dist (<Name>-<version>-<build>.ipa|.sha,
# also the old <Name>-v1.0-<build> form). With a version, only that version's. One per line, sorted, unique.
dist_builds() {
  local v=${2:-}
  ls "$1" 2>/dev/null | { if [ -n "$v" ]; then sed -nE "s/^.*-v?${v//./\\.}-([0-9]+)\.(ipa|sha)$/\1/p"; else sed -nE 's/^.*-([0-9]+)\.(ipa|sha)$/\1/p'; fi; } | sort -nu
}

# history_build_for <history.json> <version>: buildVersion of the newest entry with that version (empty if none).
history_build_for() {
  python3 -I - "$1" "$2" <<'PY'
import json, sys
try:
    entries = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    entries = []
print(next((e["buildVersion"] for e in entries if e.get("version") == sys.argv[2]), ""))
PY
}

# next_build <root>: one more than the highest build in the local and origin tags, the two history files, and any
# IPA/.sha already in work/dist (a local unpublished build still owns its number).
next_build() {
  local root=$1
  { git -C "$root" tag --list 'v*' 2>/dev/null
    git -C "$root" ls-remote --tags --refs origin 'v*' 2>/dev/null | sed 's|.*refs/tags/||'
    dist_builds "$root/work/dist" | sed 's/^/v0.0.0-dev./'; } \
    | highest_build "$root/sideload/versions.json" "$root/sideload/versions-public.json" \
    | { read -r n; echo $((n + 1)); }
}

# ipa_name <app-file-name> <marketing> <build>: work/dist file name (Appwright-1.1.0-61.ipa).
ipa_name() { echo "$1-$2-$3.ipa"; }
