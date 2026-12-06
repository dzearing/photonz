#!/usr/bin/env python3
"""How often and how strongly the per-pixel lens and light effects appear in a
set of reference films (task light-shafts-and-lens-effects-drawn-per-pixel-go).

    <python with numpy> Scripts/lens-effects-study.py <film.mp4> [...] [--every 2] [--json out.json]

Samples a frame every `--every` seconds at 480 x 270 (ffmpeg) and reads three
things a machine can measure in a compressed film:

* bloom: round each blown highlight (luma over 0.9, on a darker
  surround), how much brighter the ring 2 to 4 px out is than the ring 10 to
  14 px out, as a share of the highlight's lift over that far ring. A sharp
  edge reads near nought; a highlight with a glow round it reads high.
* halation: in the same rings, how much redder (red less blue) the near
  ring is than the far one. Bloom keeps the light's own colour and reads
  near nought; film's halation fringes a bright edge red and reads high.
* fringing: at strong edges between neutral tones, the red against blue
  split (|R - B| on the edge, less 3 px off it), in the outer fifth of the
  frame against the middle. Chroma subsampling bleeds colour at every edge
  alike; only a lens shifts it more toward the edge.
* grain: the fine noise left in flat mid-tone patches after a 3 x 3 box
  blur, in levels of 255.

It prints one line per film and the share of frames over each threshold. The
films are the user's private cache: never copy them or their frames into git.
"""
import json
import subprocess
import sys

import numpy as np

W, H = 480, 270


def frames(path, every):
    cmd = ["ffmpeg", "-v", "error", "-i", path, "-vf", f"fps=1/{every},scale={W}:{H}",
           "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    size = W * H * 3
    count = 0
    while count < 60:
        raw = proc.stdout.read(size)
        if len(raw) < size:
            break
        count += 1
        yield np.frombuffer(raw, dtype=np.uint8).reshape(H, W, 3).astype(np.float32) / 255
    proc.kill()


def dilate(mask, r):
    out = mask.copy()
    for dy in range(-r, r + 1):
        for dx in range(-r, r + 1):
            if dx * dx + dy * dy > r * r:
                continue
            out |= np.roll(np.roll(mask, dy, 0), dx, 1)
    return out


def box(img):
    acc = np.zeros_like(img)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            acc += np.roll(np.roll(img, dy, 0), dx, 1)
    return acc / 9


def bloom(luma, rgb=None):
    hi = luma > 0.9
    if hi.mean() < 0.0005 or hi.mean() > 0.25:
        return None
    near = dilate(hi, 4) & ~dilate(hi, 1)
    far = dilate(hi, 14) & ~dilate(hi, 10)
    if near.sum() < 20 or far.sum() < 20:
        return None
    far_l = float(luma[far].mean())
    if far_l > 0.55:
        return None  # a bright surround hides any glow
    lift = 0.95 - far_l
    glow = max(0.0, (float(luma[near].mean()) - far_l) / max(lift, 1e-3))
    if rgb is None:
        return glow
    rb = rgb[..., 0] - rgb[..., 2]
    return glow, float(rb[near].mean() - rb[far].mean())


def fringing(rgb, luma):
    gy = np.abs(np.roll(luma, -1, 0) - np.roll(luma, 1, 0))
    gx = np.abs(np.roll(luma, -1, 1) - np.roll(luma, 1, 1))
    grad = np.maximum(gx, gy)
    sat = rgb.max(2) - rgb.min(2)
    neutral = box(sat) < 0.08
    edge = (grad > 0.35) & neutral
    rb = np.abs(rgb[..., 0] - rgb[..., 2])
    off = box(box(rb))
    ys, xs = np.mgrid[0:H, 0:W]
    r = np.hypot((xs - W / 2) / (W / 2), (ys - H / 2) / (H / 2)) / np.sqrt(2)
    outer = edge & (r > 0.6)
    middle = edge & (r < 0.35)
    if outer.sum() < 30 or middle.sum() < 30:
        return None
    split = lambda m: float((rb[m] - off[m]).mean())
    return split(outer) - split(middle)


def grain(luma):
    flat = (np.abs(luma - box(box(luma))) < 0.03) & (luma > 0.2) & (luma < 0.8)
    if flat.mean() < 0.05:
        return None
    resid = luma - box(luma)
    return float(resid[flat].std() * 255)


def main():
    args = sys.argv[1:]
    every = 2.0
    out = None
    if "--every" in args:
        i = args.index("--every")
        every = float(args[i + 1])
        del args[i:i + 2]
    if "--json" in args:
        i = args.index("--json")
        out = args[i + 1]
        del args[i:i + 2]
    films = []
    for path in args:
        b, f, g, h = [], [], [], []
        n = 0
        for rgb in frames(path, every):
            n += 1
            luma = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
            read = bloom(luma, rgb)
            if read is not None:
                b.append(read[0])
                h.append(read[1])
            for value, into in ((fringing(rgb, luma), f), (grain(luma), g)):
                if value is not None:
                    into.append(value)
        row = {
            "film": path.split("/")[-1],
            "frames": n,
            "bloomFrames": len(b),
            "bloomMedian": float(np.median(b)) if b else None,
            "bloomShareOver0.15": float(np.mean(np.array(b) > 0.15)) if b else 0.0,
"halationMedian": float(np.median(h)) if h else None,
            "halationShareOver0.03": float(np.mean(np.array(h) > 0.03)) if h else 0.0,
            "fringeMedian": float(np.median(f)) if f else None,
            "fringeShareOver0.02": float(np.mean(np.array(f) > 0.02)) if f else 0.0,
            "grainMedian": float(np.median(g)) if g else None,
        }
        films.append(row)
        print(json.dumps(row))
    if out:
        with open(out, "w") as fh:
            json.dump(films, fh, indent=1)


if __name__ == "__main__":
    main()
