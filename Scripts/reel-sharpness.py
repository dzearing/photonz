#!/usr/bin/env python3
"""How crisp and how deep a reel's frames read, for the commercial-VFX reels
task (`sizzle-reels-that-compete-with-commercial-vfx-or`). It answers the
user's note on The room follows the screen, pass 4 (2026-12-09): "Feels like
every frame is blurry and fake".

Every frame of a film is read at 960x540 (one a second by default), as luma,
through ffmpeg. Plain Python and Pillow (no numpy on this Mac).

  python3 Scripts/reel-sharpness.py <name>=<reel.mp4> [...] [--fps 1] [--width 960] [--json out.json]

Read a 720p export beside 1080p films with --width 640, so it is never
enlarged (the bars were set at 960 and hold at 640: see the audit).

Per frame:
  edge    the strongest edges in the frame: the 99.5th percentile of the
          Laplacian (Pillow FIND_EDGES). A frame with nothing in focus, or a
          frame washed over by glow, has no strong edge anywhere.
  crisp   the share of 60 px tiles that hold a crisp edge (tile p99 edge >= 48),
          out of the tiles that hold anything at all (tile luma spread >= 24),
          so a frame of black negative space is not called soft.
  black   the 2nd percentile of luma: how far haze, bloom and the wall's grey
          lift the blacks (a film's blacks sit near 0 to 10).
Per film: the median of each, and the share of frames that are SOFT (edge
under 40 or crisp under 0.25). Bars, set where the four commercial films all
pass (edge 213 to 232, crisp 0.82 to 0.92, soft 3 to 6 per cent) and the noted
pass 4 fails (edge 73, crisp 0.36, soft 37 per cent): median edge at least 180,
median crisp at least 0.75, soft frames at most 10 per cent.
"""
import json, subprocess, sys
from PIL import Image, ImageFilter

W, H, TILE = 960, 540, 60
EDGE_SOFT, CRISP_SOFT, TILE_EDGE, TILE_SPREAD = 40, 0.25, 48, 24
BAR_SOFT_SHARE, BAR_CRISP, BAR_EDGE = 0.10, 0.75, 180


def frames(path, fps):
    cmd = ["ffmpeg", "-loglevel", "error", "-i", path, "-vf", f"fps={fps},scale={W}:{H}:flags=area,format=gray", "-f", "rawvideo", "-"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    size = W * H
    while True:
        buf = proc.stdout.read(size)
        if len(buf) < size:
            break
        yield Image.frombytes("L", (W, H), buf)
    proc.wait()


def pct(hist, q):
    total = sum(hist)
    if not total:
        return 0
    need, run = total * q, 0
    for value, n in enumerate(hist):
        run += n
        if run >= need:
            return value
    return 255


def frame_stats(img):
    edges = img.filter(ImageFilter.FIND_EDGES)
    edge = pct(edges.histogram(), 0.995)
    busy = crisp = 0
    for ty in range(0, H - TILE + 1, TILE):
        for tx in range(0, W - TILE + 1, TILE):
            box = (tx, ty, tx + TILE, ty + TILE)
            lh = img.crop(box).histogram()
            if pct(lh, 0.98) - pct(lh, 0.02) < TILE_SPREAD:
                continue
            busy += 1
            if pct(edges.crop(box).histogram(), 0.99) >= TILE_EDGE:
                crisp += 1
    share = crisp / busy if busy else 1.0
    black = pct(img.histogram(), 0.02)
    return {"edge": edge, "crisp": round(share, 3), "black": black,
            "soft": edge < EDGE_SOFT or share < CRISP_SOFT}


def median(xs):
    s = sorted(xs)
    return s[len(s) // 2] if s else 0


def main():
    args = sys.argv[1:]
    fps = float(args[args.index("--fps") + 1]) if "--fps" in args else 1.0
    global W, H
    if "--width" in args:
        # Read every film no larger than the smallest one being compared, so
        # a 720p export is never enlarged (and softened) beside 1080p films.
        W = int(args[args.index("--width") + 1]); H = W * 9 // 16
    out = args[args.index("--json") + 1] if "--json" in args else None
    pairs = [a for i, a in enumerate(args) if "=" in a and (i == 0 or args[i - 1] not in ("--fps", "--json", "--width"))]
    result = {"bars": {"softShareMax": BAR_SOFT_SHARE, "crispMin": BAR_CRISP, "edgeMin": BAR_EDGE}, "films": []}
    for pair in pairs:
        name, path = pair.split("=", 1)
        stats = [frame_stats(f) for f in frames(path, fps)]
        soft = [round(i / fps, 1) for i, s in enumerate(stats) if s["soft"]]
        film = {
            "name": name, "file": path, "frames": len(stats),
            "edge": median([s["edge"] for s in stats]),
            "crisp": median([s["crisp"] for s in stats]),
            "black": median([s["black"] for s in stats]),
            "softShare": round(len(soft) / max(1, len(stats)), 2),
            "softAt": soft,
        }
        film["pass"] = film["softShare"] <= BAR_SOFT_SHARE and film["crisp"] >= BAR_CRISP and film["edge"] >= BAR_EDGE
        result["films"].append(film)
        print(f"{name:28s} edge {film['edge']:4d}  crisp {film['crisp']:.2f}  black {film['black']:3d}  soft {film['softShare']*100:3.0f}% of {film['frames']}  {'PASS' if film['pass'] else 'FAIL'}", flush=True)
    if out:
        with open(out, "w") as fh:
            json.dump(result, fh, indent=1)


if __name__ == "__main__":
    main()
