#!/usr/bin/env python3
"""Reads a filmWindow film of stepping into the modelling view and says, frame
by frame, how much of the picture's tools and how much of the modelling tools
show in the tool bar (task someone-who-has-never-used-photonz-finds-3d-mode).

The two end states are the frame before anything changed (the picture's bar)
and the film's last frame (the modelling bar settled), read in the bar's own
rows only. A set's pixels are the ones light (luma over 150) in
its own end state and not in the other. A set's presence in a frame is how far
those pixels' brightness has come from the other end state toward its own, 0 to
1, so a tool at 30 per cent opacity reads about 0.3. The bar shows BOTH sets
when each is at 0.25 or more, and NEITHER when both are under 0.1.

usage: queue/audits/2026-12-15-modeler-door-swap-measure.py <walk out dir> [film name]
"""
import json
import sys
from PIL import Image

out = sys.argv[1]
name = sys.argv[2] if len(sys.argv) > 2 else "door-2-swap"
film = json.load(open(f"{out}/{name}.json"))
frames = film["frames"]
changed = [f for f in frames if f["changed"]]
if not changed:
    sys.exit("nothing changed in the film")
# The bar's own rows: 38 points tall, 16 up from the foot, at half a point
# to the pixel, so nothing of the canvas above it is read as a tool.
top, foot = 29, 6


def luma(index):
    im = Image.open(f"{out}/{name}-{index}-sc.png").convert("L")
    w, h = im.size
    # The bar's band, left of the panel.
    return list(im.crop((0, h - top, int(w * 0.79), h - foot)).getdata())


# The picture's bar as it stood: the frame before anything changed.
start = luma(changed[0]["frame"] - 1)
end = luma(frames[-1]["frame"])
picture = [i for i in range(len(start)) if start[i] > 150 and end[i] <= 150 and start[i] - end[i] > 40]
modelling = [i for i in range(len(start)) if end[i] > 150 and start[i] <= 150 and end[i] - start[i] > 40]


def presence(seen, pixels, own, other):
    num = sum(seen[i] - other[i] for i in pixels)
    den = sum(own[i] - other[i] for i in pixels)
    return max(0.0, min(1.0, num / den)) if den else 0.0


rows = []
both = neither = 0
for f in frames:
    if f["frame"] < changed[0]["frame"] - 1:
        continue
    seen = luma(f["frame"])
    p = presence(seen, picture, start, end)
    m = presence(seen, modelling, end, start)
    is_both = p >= 0.25 and m >= 0.25
    is_neither = p < 0.10 and m < 0.10
    both += is_both
    neither += is_neither
    rows.append({"frame": f["frame"], "ms": f["ms"], "picture": round(p, 2), "modelling": round(m, 2),
                 "both": is_both, "neither": is_neither})
# Time zero is the first frame the picture's tools are fading (under 0.95).
fading = next((r for r in rows if r["picture"] < 0.95), rows[0])
for r in rows:
    r["fromFade"] = r["ms"] - fading["ms"]
json.dump({"rows": rows, "framesBoth": both, "framesNeither": neither, "fadeStartsMS": fading["ms"],
           "picturePixels": len(picture), "modellingPixels": len(modelling)},
          open(f"{out}/{name}-sets.json", "w"), indent=1)
for r in rows:
    if r["fromFade"] > 400:
        break
    flag = " BOTH" if r["both"] else (" NEITHER" if r["neither"] else "")
    print(f'{r["ms"]:5d}ms ({r["fromFade"]:+4d}) picture {r["picture"]:.2f} modelling {r["modelling"]:.2f}{flag}')
print(f"frames showing both tool sets: {both}; frames showing neither: {neither}")
sys.exit(1 if both or neither else 0)
