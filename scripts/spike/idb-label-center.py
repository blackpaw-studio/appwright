"""Reads `idb ui describe-all` JSON on stdin and prints the centre (x y) of the first element whose label contains argv[1]."""
import json
import sys

wanted = sys.argv[1].lower()
for element in json.load(sys.stdin):
    if wanted in (element.get("AXLabel") or "").lower():
        f = element["frame"]
        print(round(f["x"] + f["width"] / 2), round(f["y"] + f["height"] / 2))
        sys.exit(0)
sys.exit(f"no element labelled '{sys.argv[1]}'")
