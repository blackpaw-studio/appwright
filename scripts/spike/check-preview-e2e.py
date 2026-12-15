"""Prints and checks a `-preview-e2e` result: check-preview-e2e.py <mode> <json>. Exits 1 when a check failed."""
import json
import statistics
import sys

TIMING_BAR_MS = 3000  # spec: warm edit -> preview on the simulator


def relaunch(r):
    cycles = r["cycles"]
    for key in ("buildMs", "gapMs", "contentGapMs"):
        if cycles[0].get(key) is None:
            continue
        values = [c[key] for c in cycles[1:]]
        print(f"{key}: median {statistics.median(values):.0f}, max {max(values):.0f} (cycle 1: {cycles[0][key]:.0f})")
    mb = [c["footprintBytes"] / 1e6 for c in cycles]
    print(f"host footprint MB: after cycle 1 {mb[0]:.0f}, 10 {mb[len(mb) // 2 - 1]:.0f}, {len(mb)} {mb[-1]:.0f}")


def stress(r):
    print(f"{len(r['builds'])} builds: {r['compiled']} reached the compiler, {r['stoppedBefore']} stopped before it, {r['failedToCompile']} with errors")
    marks = [(b["build"], b["footprintBytes"] / 1e6) for b in r["builds"] if b.get("footprintBytes")][::max(1, len(r["builds"]) // 100)]
    print("host footprint MB: " + ", ".join(f"{n}: {mb:.0f}" for n, mb in marks))


def timing(r):
    edits = r["edits"]
    names = sorted({name for e in edits for name in e["phases"]})
    for name in names:
        print(f"{name}: median {statistics.median(e['phases'].get(name, 0) for e in edits):.0f} ms")
    for key in ("buildWallMs", "launchMs", "totalMs"):
        print(f"{key}: median {statistics.median(e[key] for e in edits):.0f} ms, all {[round(e[key]) for e in edits]}")
    outside = [e["totalMs"] - sum(e["phases"].values()) for e in edits]
    print(f"outside the phases: median {statistics.median(outside):.0f} ms")
    print(f"warm-up total: {r['warmUp']['totalMs']:.0f} ms")
    total = statistics.median(e["totalMs"] for e in edits)
    label = "" if r["runtime"] == "embedded" else " (stub runtime: without launch)"
    r["checks"] = [{"name": f"edit to preview {total:.0f} ms <= {TIMING_BAR_MS}{label}", "pass": total <= TIMING_BAR_MS, "detail": ""}]


def main():
    mode, path = sys.argv[1:]
    r = json.load(open(path))
    if "error" in r:
        sys.exit(f"FAIL: {r['error']}")
    {"relaunch": relaunch, "stress": stress, "timing": timing}.get(mode, lambda _: None)(r)
    for c in r["checks"]:
        print(f"{'ok  ' if c['pass'] else 'FAIL'} {c['name']}" + (f" ({c['detail']})" if c["detail"] else ""))
    sys.exit(0 if all(c["pass"] for c in r["checks"]) else 1)


main()
