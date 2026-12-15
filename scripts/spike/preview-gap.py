"""How long the pane shows no preview between relaunches, from the relaunch e2e's recording: preview-gap.py <mp4>.

Samples a point of the sample's teal card (samples/previews, "Private card") at the pane's centre line, at 30 fps.
"""
import itertools
import statistics
import subprocess
import sys

FPS = 30
SCALE = 3
# Left padding of the card, inside its background and clear of the title. The pane is 300x380 at (20, 80).
X, Y = (20 + 150) * SCALE, (80 + 190 - 45) * SCALE


def colours(path):
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-vf", f"fps={FPS},crop=4:4:{X}:{Y},scale=1:1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        check=True, capture_output=True).stdout
    return [tuple(raw[i:i + 3]) for i in range(0, len(raw) - 2, 3)]


def kind(colour):
    r, g, b = colour
    if r < 80 and g > 140 and b > 140:
        return "card"
    return "black" if max(colour) < 40 else "white" if min(colour) > 225 else "other"


def main():
    runs = [(k, len(list(g))) for k, g in itertools.groupby(map(kind, colours(sys.argv[1])))]
    cards = [i for i, (k, _) in enumerate(runs) if k == "card"]
    if len(cards) < 2:
        sys.exit(f"no relaunch seen: {runs}")
    gaps = []
    for a, b in itertools.pairwise(cards):
        gaps.append([(k, n * 1000 // FPS) for k, n in runs[a + 1:b]])
    totals = [sum(ms for _, ms in gap) for gap in gaps]
    print(f"{len(gaps)} gaps between previews: median {statistics.median(totals):.0f} ms, max {max(totals)} ms")
    print("shape of the last one:", gaps[-1])


main()
