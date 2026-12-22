#!/usr/bin/env bash
# Spike: add an en-XA (⟦…⟧) language to a built simulator app. usage: pseudo-inject.sh <App.app> <catalog:bundle-subdir>...
set -euo pipefail
APP=$1; shift
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
n=0
for pair in "$@"; do
  n=$((n+1)); catalog=${pair%%:*}; dest=$APP/${pair#*:}
  mkdir -p "$TMP/$n/out"
  python3 -I "$HERE/pseudo.py" "$catalog" "$TMP/$n/$(basename "$catalog")"
  xcrun xcstringstool compile "$TMP/$n/$(basename "$catalog")" --output-directory "$TMP/$n/out"
  [ -d "$dest" ] || { echo "error: no bundle at $dest" >&2; exit 1; }
  mkdir -p "$dest/en-XA.lproj"; cp -R "$TMP/$n/out/en-XA.lproj/." "$dest/en-XA.lproj/"
done
