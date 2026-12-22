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
