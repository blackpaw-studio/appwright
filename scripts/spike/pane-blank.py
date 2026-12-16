"""Does the preview pane ever show black? pane-blank.py <mp4> <x> <y> <w> <h> <window-width>

The pane's frame is in points; the recording is in pixels, so the scale is video width / window width. The middle of the
pane is sampled at 30 fps. A frame is blank when nearly all of it is black. The sample's preview is light and the pane's
own placeholder is grey, so black is the guest that has started and not yet drawn. Exits 1 on any blank stretch.
"""
import itertools
import subprocess
import sys

FPS = 30
CELLS = 6
# A frame is blank when this share of its cells is black, and a cell is black when every channel is below this.
BLANK_SHARE = 0.9
BLACK_BELOW = 40
# The recording can catch one transitional frame as the pane swaps what it shows; longer than that is a gap.
MAX_BLANK_MS = 70


def video_width(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width",
                          "-of", "csv=p=0", path], check=True, capture_output=True, text=True).stdout
    return int(out.strip())


def frames(path, x, y, w, h, window_width):
    scale = video_width(path) / window_width
    # The middle half of the pane: clear of its rounded corners and the sheet's grabber.
    crop = f"crop={int(w * scale / 2)}:{int(h * scale / 2)}:{int((x + w / 4) * scale)}:{int((y + h / 4) * scale)}"
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", f"fps={FPS},{crop},scale={CELLS}:{CELLS}", "-f", "rawvideo",
                          "-pix_fmt", "rgb24", "-"], check=True, capture_output=True).stdout
    size = CELLS * CELLS * 3
    return [raw[i:i + size] for i in range(0, len(raw) - size + 1, size)]


def is_blank(frame):
    cells = [frame[i:i + 3] for i in range(0, len(frame), 3)]
    return sum(max(cell) < BLACK_BELOW for cell in cells) >= BLANK_SHARE * len(cells)


def main():
    path, x, y, w, h, window_width = sys.argv[1], *map(float, sys.argv[2:7])
    flags = [is_blank(f) for f in frames(path, x, y, w, h, window_width)]
    if not flags:
        sys.exit("no frames in the recording")
    runs = [(blank, len(list(group))) for blank, group in itertools.groupby(flags)]
    longest = max((n for blank, n in runs if blank), default=0) * 1000 // FPS
    print(f"pane-blank: {len(flags)} frames, {sum(flags)} blank, longest blank {longest} ms")
    if longest > MAX_BLANK_MS:
        print(f"FAIL: the pane was blank for {longest} ms (limit {MAX_BLANK_MS})")
        sys.exit(1)


main()
