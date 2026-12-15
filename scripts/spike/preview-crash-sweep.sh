#!/usr/bin/env bash
# Every host crash among N half-typed preview builds, not just the first: restarts the host after each one and goes on.
# usage: preview-crash-sweep.sh [builds] [samples]   samples: files of samples/ to cut up instead of the previews sample,
# comma separated (needs the sim app installed and booted, see sim-preview-e2e.sh)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
UDID=$(cat "$ROOT/work/sim-udid"); BUNDLE=studio.blackpaw.appwright
COUNT=${1:-600}; SAMPLES=${2:-}; FROM=0; CRASHES=0
OUT="$ROOT/work/dist/sim-guests/previews/crash-sweep"
APP=${APP:-$ROOT/work/build/dd/Build/Products/Debug-iphonesimulator/Appwright.app}
REPORTS="$HOME/Library/Logs/DiagnosticReports"
rm -rf "$OUT"; mkdir -p "$OUT"
xcrun simctl install "$UDID" "$APP"
results="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/preview-e2e"
while [ "$FROM" -lt "$COUNT" ]; do
  rm -rf "$results"
  touch "$OUT/started"
  pid=$(xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" -preview-e2e stress -stress-builds "$COUNT" -stress-from "$FROM" ${SAMPLES:+-stress-samples "$SAMPLES"} | awk '{print $NF}')
  while kill -0 "$pid" 2>/dev/null && [ ! -f "$results/DONE" ]; do sleep 1; done
  [ ! -f "$results/DONE" ] || { cp "$results/stress.json" "$OUT/"; break; }
  current=$(cat "$results/stress-current")
  CRASHES=$((CRASHES + 1)); FROM=$((${current%% *} + 1))
  report=""
  for _ in $(seq 30); do
    report=$(find "$REPORTS" -name 'Appwright-*.ips' -newer "$OUT/started" | head -1)
    [ -z "$report" ] || break
    sleep 1
  done
  signature="(no crash report)"
  [ -z "$report" ] || signature=$(python3 -I - "$report" <<'PY'
import json, sys
r = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
frames = next(t for t in r["threads"] if t.get("triggered"))["frames"]
names = [f.get("symbol", "?").split("(")[0] for f in frames]
skip = ("_assertionFailure", "__pthread_kill", "pthread_kill", "abort", "raise")
print(r["exception"].get("signal"), " < ".join(n[:90] for n in [n for n in names if n not in skip][:2]))
PY
)
  echo "$current | $signature" | tee -a "$OUT/crashes.txt"
done
echo "$CRASHES host crashes in $COUNT builds"
