#!/usr/bin/env bash
# Packs the two entitlements probes (samples/entitlements-probe) as Share Source zips that Appwright can import.
#
# usage: make-entitlements-probes.sh [output folder]   (default: work/dist/entitlements-probe)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SAMPLES="$ROOT/samples/entitlements-probe"
OUT=${1:-"$ROOT/work/dist/entitlements-probe"}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/entitlements-probe.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

for probe in a b; do
  name=$(plutil -extract name raw "$SAMPLES/probe-$probe/project.json")
  mkdir "$STAGE/$name"
  cp "$SAMPLES"/Shared/*.swift "$SAMPLES/probe-$probe/project.json" "$SAMPLES/probe-$probe/App.entitlements" "$STAGE/$name/"
  rm -f "$OUT/$name-source.zip"
  (cd "$STAGE" && zip -qrX "$OUT/$name-source.zip" "$name")
  echo "$OUT/$name-source.zip"
done
