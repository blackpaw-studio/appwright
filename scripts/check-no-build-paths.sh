#!/usr/bin/env bash
# Fail if a file, or any file under a directory, contains a path from the machine that built it:
# /Users/, /private/tmp/, $HOME, this checkout, or the directories behind work/src and work/build/host.
# Exit status: 0 clean, 1 leaks (listed), 2 nothing could be checked.
#
# usage: check-no-build-paths.sh <file|dir>...
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ $# -gt 0 ] || { echo "usage: $0 <file|dir>..." >&2; exit 2; }

patterns=(-e /Users/ -e /private/tmp/ -e "$ROOT" -e "$(cd "$ROOT" && pwd -P)")
[ "${#HOME}" -le 1 ] || patterns+=(-e "$HOME")
for dir in work/src work/build/host; do
  if target=$(cd "$ROOT/$dir" 2>/dev/null && pwd -P); then patterns+=(-e "$target"); fi
done

scanned=0; leaked=0
for arg in "$@"; do
  [ -e "$arg" ] || { echo "no such file: $arg" >&2; exit 2; }
  files=$(find -H "$arg" -type f) || exit 2
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    # `strings -` reads every byte, not only the sections of object files.
    found=$(strings - "$file" | { LC_ALL=C grep -F "${patterns[@]}" || [ $? = 1 ]; } | LC_ALL=C sort -u) ||
      { echo "cannot scan $file" >&2; exit 2; }
    scanned=$((scanned + 1))
    [ -n "$found" ] || continue
    leaked=1
    while IFS= read -r line; do echo "$file: $line"; done <<<"$found"
  done <<<"$files"
done

[ "$scanned" -gt 0 ] || { echo "nothing to scan in: $*" >&2; exit 2; }
[ "$leaked" = 0 ] || { echo "build paths leaked (see above)" >&2; exit 1; }
echo "no build paths in $scanned files"
