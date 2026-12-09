#!/usr/bin/env python3
"""Real VFX read off a reel's own frames, for the commercial-VFX reels task
(`sizzle-reels-that-compete-with-commercial-vfx-or`). Each check names the
moments and the screen boxes it reads, so it is about this reel's shots, not a
general score. Plain Python and Pillow (no numpy on this Mac); frames are read
at 480x270 through ffmpeg.

  python3 Scripts/reel-vfx.py <reel.mp4> <checks.json> [--json out.json]

checks.json is a list of checks; a box is [x, y, w, h] as fractions of the
frame, or one box per moment when the camera moves between them.

  {"kind": "depthOfField", "name": "...", "at": 16, "sharp": box, "soft": box}
      sharpness (variance of the Laplacian over the box's own variance) of the
      piece in focus over the one out of it: passes at 2x.
  {"kind": "focusPull", "name": "...", "from": 9.4, "to": 13.2, "a": box(es), "b": box(es)}
      sharpness of a and b at both moments: a goes soft and b sharpens, each
      by at least 2x.
  {"kind": "motionBlur", "name": "...", "at": 8.4, "still": 6.8, "axis": "y"}
      detail across `axis` over detail along it at the whip, against the same
      ratio at a still moment: the smear passes when it falls by 2x.
  {"kind": "pool", "name": "...", "at": 1.0, "lit": box, "dark": box}
      mean brightness where the beam lands over the same slab outside it: 3x.
  {"kind": "shadowMove", "name": "...", "from": 27.2, "to": 29.6, "box": box(es)}
      the centre of the box's darkest tenth (the shadow) against its brightest
      twentieth (the piece casting it) at both moments, so a camera move does
      not count: passes when that offset moves 2 per cent of the frame width.
  {"kind": "gleamTravel", "name": "...", "times": [2, 3, 4], "box": box(es)}
      where the hottest pixels sit along the edge (the box's brightest fifth),
      0 one end to 1 the other: passes when it moves a tenth of the edge.
Prints one line per check and exits 1 when any fails.
"""
import json, subprocess, sys
from PIL import Image

args = sys.argv[1:]
out_json = None
if "--json" in args:
    i = args.index("--json"); out_json = args[i + 1]; del args[i:i + 2]
reel, checks_file = args
checks = json.load(open(checks_file))
W, H = 480, 270
_cache = {}


def frame(t):
    if t not in _cache:
        raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-ss", str(t), "-i", reel, "-frames:v", "1",
                              "-vf", f"scale={W}:{H}", "-f", "rawvideo", "-pix_fmt", "gray", "-"],
                             capture_output=True, check=True).stdout
        _cache[t] = Image.frombytes("L", (W, H), raw)
    return _cache[t]


def pick(box, i):
    return box[i] if isinstance(box[0], list) else box


def crop(img, box):
    x, y, w, h = box
    c = img.crop((int(x * W), int(y * H), int((x + w) * W), int((y + h) * H)))
    return list(c.getdata()), c.size[0], c.size[1]


def sharp(img, box):
    """Variance of the Laplacian over the box's own variance: how much of its
    contrast sits in fine detail, so a dark glass edge is not scored soft for
    being dark."""
    p, w, h = crop(img, box)
    lap = [p[y * w + x] * -4 + p[(y - 1) * w + x] + p[(y + 1) * w + x] + p[y * w + x - 1] + p[y * w + x + 1]
           for y in range(1, h - 1) for x in range(1, w - 1)]
    m = sum(lap) / len(lap)
    mp = sum(p) / len(p)
    spread = sum((v - mp) ** 2 for v in p) / len(p)
    return 100 * (sum((v - m) ** 2 for v in lap) / len(lap)) / max(spread, 1e-9)


def energy(img, axis):
    p = list(img.getdata())
    if axis == "y":
        d = [p[i + W] - p[i] for i in range(len(p) - W)]
    else:
        d = [p[i + 1] - p[i] for i in range(len(p) - 1) if (i + 1) % W]
    return sum(v * v for v in d) / len(d)


def pct(values, q):
    s = sorted(values)
    return s[min(len(s) - 1, int(q / 100 * len(s)))]


results = []
for c in checks:
    k = c["kind"]
    r = {"name": c["name"], "kind": k}
    if k == "depthOfField":
        f = frame(c["at"])
        a, b = sharp(f, c["sharp"]), sharp(f, c["soft"])
        r.update(sharp=round(a, 1), soft=round(b, 1), ratio=round(a / max(b, 1e-9), 1))
        r["pass"] = a >= 2 * b
        r["says"] = f"in focus {a:.0f}, out of focus {b:.0f} ({a / max(b, 1e-9):.1f}x)"
    elif k == "focusPull":
        f0, f1 = frame(c["from"]), frame(c["to"])
        a0, a1 = sharp(f0, pick(c["a"], 0)), sharp(f1, pick(c["a"], 1))
        b0, b1 = sharp(f0, pick(c["b"], 0)), sharp(f1, pick(c["b"], 1))
        r.update(a=[round(a0, 1), round(a1, 1)], b=[round(b0, 1), round(b1, 1)])
        r["pass"] = a0 >= 2 * a1 and b1 >= 2 * b0
        r["says"] = f"first piece {a0:.0f} -> {a1:.0f}, second {b0:.0f} -> {b1:.0f}"
    elif k == "motionBlur":
        axis = c.get("axis", "x")
        other = "x" if axis == "y" else "y"
        w, s = frame(c["at"]), frame(c["still"])
        rw = energy(w, axis) / max(energy(w, other), 1e-9)
        rs = energy(s, axis) / max(energy(s, other), 1e-9)
        r.update(whipRatio=round(rw, 3), stillRatio=round(rs, 3), fall=round(rs / max(rw, 1e-9), 2))
        r["pass"] = rs >= 2 * rw
        r["says"] = f"detail across {axis} over along it: {rs:.2f} still, {rw:.2f} on the whip ({rs / max(rw, 1e-9):.1f}x less)"
    elif k == "pool":
        f = frame(c["at"])
        lp, _, _ = crop(f, c["lit"]); dp, _, _ = crop(f, c["dark"])
        lit, dark = sum(lp) / len(lp), sum(dp) / len(dp)
        r.update(lit=round(lit, 1), dark=round(dark, 1), ratio=round(lit / max(dark, 0.5), 1))
        r["pass"] = lit >= 3 * max(dark, 0.5)
        r["says"] = f"slab in the beam {lit:.0f}, outside it {dark:.0f} ({lit / max(dark, 0.5):.1f}x)"
    elif k == "shadowMove":
        pts = []
        for i, t in enumerate((c["from"], c["to"])):
            p, w, h = crop(frame(t), pick(c["box"], i))
            # The shadow against the piece that casts it (the box's brightest
            # twentieth), so a camera move does not count as the shadow moving.
            dark_cut, bright_cut = pct(p, 10), pct(p, 95)
            dk = [j for j, v in enumerate(p) if v <= dark_cut]
            br = [j for j, v in enumerate(p) if v >= bright_cut]
            cx = lambda idx: (sum(j % w for j in idx) / len(idx), sum(j // w for j in idx) / len(idx))
            (dx, dy), (bx, by) = cx(dk), cx(br)
            pts.append((dx - bx, dy - by))
        moved = ((pts[1][0] - pts[0][0]) ** 2 + (pts[1][1] - pts[0][1]) ** 2) ** 0.5
        r.update(offsets=[[round(x, 1), round(y, 1)] for x, y in pts], movedPx=round(moved, 1), share=round(moved / W, 3))
        r["pass"] = moved >= 0.02 * W
        r["says"] = (f"shadow against its piece: ({pts[0][0]:.0f}, {pts[0][1]:.0f}) px then ({pts[1][0]:.0f}, {pts[1][1]:.0f}), "
                     f"moved {moved:.0f} px of {W} ({100 * moved / W:.1f}%)")
    elif k == "gleamTravel":
        along = []
        for i, t in enumerate(c["times"]):
            p, w, h = crop(frame(t), pick(c["box"], i))
            edge_cut, hot_cut = pct(p, 80), pct(p, 99.5)
            edge = [j % w for j, v in enumerate(p) if v >= edge_cut]
            hot = [j % w for j, v in enumerate(p) if v >= hot_cut]
            lo, hi = pct(edge, 2), pct(edge, 98)
            along.append((sum(hot) / len(hot) - lo) / max(hi - lo, 1))
        span = max(along) - min(along)
        r.update(alongEdge=[round(a, 3) for a in along], travel=round(span, 3))
        r["pass"] = span >= 0.1
        r["says"] = f"hottest point along the edge: {', '.join(f'{a:.2f}' for a in along)} (moves {100 * span:.0f}% of its length)"
    print(f"{'PASS' if r['pass'] else 'FAIL'}  {c['name']}: {r['says']}")
    results.append(r)

if out_json:
    json.dump(results, open(out_json, "w"), indent=2)
sys.exit(0 if all(r["pass"] for r in results) else 1)
