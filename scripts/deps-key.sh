#!/usr/bin/env bash
# Print the content key of the prebuilt toolchain: a sha256 over everything that goes into it
# (source commits in docs/building.md, patches/, host/Toolchain/, the build and package scripts,
# the pinned Xcode build and minimum iOS).
#
# usage: deps-key.sh [--inputs]   (--inputs prints the hashed lines)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/deps-lib.sh
. "$ROOT/scripts/deps-lib.sh"

case ${1:-} in
  "") deps_key "$ROOT" ;;
  --inputs) deps_key_inputs "$ROOT" ;;
  *) echo "usage: $0 [--inputs]" >&2; exit 2 ;;
esac
