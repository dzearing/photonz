#!/usr/bin/env python3
"""Measures the product-shot pointer bar
(task product-shots-that-look-rendered-ui-as-physical, PointerRig.swift).

Reads <folder>/<label>.json and <folder>/<label>.mp4, written by
Scripts/product-shot-reel.mjs, and <folder>/plate.mp4, the same shot with no
pointer (`--plate`), so what is measured is the pointer alone: each pixel's
distance from the plate. For every click it says three numbers that a pointer
which only slides from spot to spot fails:

  press  how much the pointer (body and shadow) changes between 120 ms before
         the click and the click: squashing, leaning in, its shadow closing.
         A slid pointer sits still: ~0.
  ring   how much is drawn in a ring round the spot 200 ms after the click,
         on the side the pointer does not cover. ~0 without one.
  colour the mean saturation (0-1) of the pixels the pointer draws once it
         has settled: a lit glass body against a white or black one.

  python3 Scripts/product-pointer-bar.py <folder> <label> [<label> ...]

Pure Python, frames read as raw RGB from ffmpeg, a crop round each spot.
"""
import json
import subprocess
import sys
from pathlib import Path

BARS = {"press": 6.0, "ring": 3.0, "colour": 0.25}
HEIGHT = 108  # the pointer's height at Next defaults on a 1080 frame


def crop(video, seconds, x, y, w, h):
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-ss", f"{seconds:.3f}", "-i", str(video), "-frames:v", "1",
         "-vf", f"crop={w}:{h}:{x}:{y}", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        capture_output=True, check=True).stdout
    return [tuple(raw[i:i + 3]) for i in range(0, len(raw), 3)], w, h


def mean_change(a, b, keep=lambda i: True):
    total, n = 0, 0
    for i, (p, q) in enumerate(zip(a, b)):
        if keep(i):
            total += sum(abs(p[c] - q[c]) for c in range(3)) / 3
            n += 1
    return total / max(n, 1)


def saturation(pixels):
    total = 0
    for r, g, b in pixels:
        hi, lo = max(r, g, b), min(r, g, b)
        total += 0 if hi == 0 else (hi - lo) / hi
    return total / max(len(pixels), 1)


def ink(frame, plate):
    """How far each pixel is from the shot without the pointer: the pointer alone."""
    return [sum(abs(p[c] - q[c]) for c in range(3)) / 3 for p, q in zip(frame, plate)]


def measure(folder, label):
    folder = Path(folder)
    plan = json.loads((folder / f"{label}.json").read_text())
    video = folder / f"{label}.mp4"
    bare = folder / "plate.mp4"
    W, H = plan["width"], plan["height"]
    out = []
    for click in plan["clicks"]:
        t, cx, cy = click["seconds"], click["x"], click["y"]
        side = HEIGHT * 2
        bx, by = int(max(0, min(W - side, cx - side / 2))), int(max(0, min(H - side, cy - side / 2)))

        def pointer_at(s):
            frame, _, _ = crop(video, s, bx, by, side, side)
            plate, _, _ = crop(bare, s, bx, by, side, side)
            return frame, ink(frame, plate)
        settled_frame, settled = pointer_at(t - 0.12)
        _, pressed = pointer_at(t)
        _, going = pointer_at(t + 0.2)
        # The press: how much the pointer itself (body and shadow) changed.
        press = sum(abs(a - b) for a, b in zip(settled, pressed)) / len(settled)

        # The ring: ink round the spot, 0.45 to 0.9 of the pointer's height
        # out, on the upper-left half the pointer does not cover.
        def in_ring(i):
            px, py = bx + i % side, by + i // side
            d = ((px - cx) ** 2 + (py - cy) ** 2) ** 0.5
            return HEIGHT * 0.45 <= d <= HEIGHT * 0.9 and (px - cx) + (py - cy) < 0
        ringed = [v for i, v in enumerate(going) if in_ring(i)]
        ring = sum(ringed) / max(len(ringed), 1)
        # The body's colour: where the pointer is drawn, settled.
        body = [settled_frame[i] for i, v in enumerate(settled) if v > 40]
        colour = saturation(body) if body else 0
        out.append({"seconds": t, "press": round(press, 2), "ring": round(ring, 2), "colour": round(colour, 3)})
    return out


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    folder = sys.argv[1]
    report = {}
    for label in sys.argv[2:]:
        clicks = measure(folder, label)
        verdict = {k: all(c[k] >= bar for c in clicks) for k, bar in BARS.items()}
        report[label] = {"clicks": clicks, "passes": verdict}
        marks = "  ".join(f"{k} {'PASS' if v else 'FAIL'}" for k, v in verdict.items())
        print(f"{label}: {marks}")
        for c in clicks:
            print(f"  click at {c['seconds']:.2f}s  press {c['press']:6.2f} (bar {BARS['press']})"
                  f"  ring {c['ring']:6.2f} (bar {BARS['ring']})  colour {c['colour']:.3f} (bar {BARS['colour']})")
    (Path(folder) / "pointer-bar.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
