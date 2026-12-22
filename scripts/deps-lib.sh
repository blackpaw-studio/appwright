# Shared helpers for the prebuilt dependency set (#17). Source it.
# shellcheck shell=bash

# The pins: both are part of the content key.
DEPS_XCODE_BUILD=27B52
DEPS_MIN_IOS=17.0

sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

xcode_build() { xcodebuild -version | awk '/^Build version/{print $3}'; }

# deps_table <root>: "repo commit" per source repository, from the commit table in docs/building.md.
deps_table() {
  local rows
  # shellcheck disable=SC2016  # literal backticks of the Markdown table
  rows=$(sed -nE 's/^\| `([A-Za-z0-9_.-]+)` \| `([0-9a-f]{7,40})`.*/\1 \2/p' "$1/docs/building.md") || return 1
  if [ "$(grep -c . <<<"$rows")" -ne 6 ]; then
    echo "expected 6 repository/commit rows in docs/building.md, got: ${rows:-none}" >&2; return 1
  fi
  echo "$rows"
}

# deps_key_inputs <root>: one sorted line per input of the toolchain build.
# The Xcode build is the pinned one, never the detected one, so every machine computes the same key.
deps_key_inputs() {
  local root=$1 table lines f
  table=$(deps_table "$root") || return 1
  # shellcheck disable=SC2001  # a per-line prefix
  lines=$(sed 's/^/commit /' <<<"$table")
  for f in "$root"/patches/* "$root"/host/Toolchain/* \
           "$root"/scripts/{build-host.sh,build-ios.sh,package-toolchain.sh}; do
    [ -f "$f" ] || { echo "missing key input: $f" >&2; return 1; }
    lines+=$'\n'"file ${f#"$root"/} $(sha256_of "$f")"
  done
  lines+=$'\n'"xcode $DEPS_XCODE_BUILD"$'\n'"min-ios $DEPS_MIN_IOS"
  LC_ALL=C sort <<<"$lines"
}

# deps_key <root>: 64 hex characters identifying the toolchain inputs.
deps_key() {
  local inputs
  inputs=$(deps_key_inputs "$1") || return 1
  printf '%s\n' "$inputs" | shasum -a 256 | cut -d' ' -f1
}

# prefix_map_flags <root>: compiler flags that record this checkout's paths as /appwright in the output,
# including the directories behind work/src and work/build/host when those are symlinked from elsewhere.
prefix_map_flags() {
  local root=$1 real dir target flags
  real=$(cd "$root" && pwd -P) || return 1
  flags="-ffile-prefix-map=$real=/appwright"
  [ "$root" = "$real" ] || flags+=" -ffile-prefix-map=$root=/appwright"
  for dir in work/src work/build/host; do
    target=$(cd "$root/$dir" 2>/dev/null && pwd -P) || continue
    case $target/ in "$real"/*) ;; *) flags+=" -ffile-prefix-map=$target=/appwright/$dir" ;; esac
  done
  echo "$flags"
}

# check_toolchain_repo <dir> <commit> <patch dir>: HEAD is <commit> and the tracked files are exactly
# HEAD plus that repository's patches.
check_toolchain_repo() {
  local dir=$1 commit=$2 patches=$3 name=${1##*/} prefix head tmp path patch bad=0 touched="" extra
  head=$(git -C "$dir" rev-parse HEAD 2>/dev/null) || { echo "$name: no git checkout at $dir" >&2; return 1; }
  [[ $head == "$commit"* ]] || { echo "$name: HEAD is $head, expected $commit" >&2; return 1; }
  case $name in llvm-project) prefix=llvm ;; *) prefix=$name ;; esac

  # Apply the patches to HEAD's copies of the files they touch, in a throwaway repository.
  tmp=$(mktemp -d) || return 1
  git init -q "$tmp"
  for patch in "$patches/$prefix"-[0-9]*.patch; do
    [ -f "$patch" ] || continue
    while IFS= read -r path; do
      mkdir -p "$tmp/$(dirname "$path")"
      [ -f "$tmp/$path" ] || git -C "$dir" show "HEAD:$path" > "$tmp/$path" 2>/dev/null || rm -f "$tmp/$path"
      touched+="$path"$'\n'
    done < <(git -C "$tmp" apply --numstat "$patch" | cut -f3)  # -C: a caller's subdirectory filters paths
    git -C "$tmp" apply "$patch" || { echo "$name: ${patch##*/} does not apply to $commit" >&2; bad=1; }
  done

  while IFS= read -r path; do
    [ -n "$path" ] || continue
    cmp -s "$tmp/$path" "$dir/$path" || { echo "$name: $path is not HEAD plus patches/ (is the patch applied?)" >&2; bad=1; }
  done <<<"$touched"
  rm -rf "$tmp"

  extra=$(git -C "$dir" diff --name-only HEAD | grep -vxF -f <(printf '%s' "$touched") || true)
  [ -z "$extra" ] || { echo "$name: modified beyond patches/: $extra" >&2; bad=1; }
  return $bad
}

# check_toolchain_sources <src> <root>: every repository in docs/building.md's table passes check_toolchain_repo.
check_toolchain_sources() {
  local src=$1 root=$2 table repo commit bad=0
  table=$(deps_table "$root") || return 1
  while read -r repo commit; do
    check_toolchain_repo "$src/$repo" "$commit" "$root/patches" || bad=1
  done <<<"$table"
  return $bad
}
