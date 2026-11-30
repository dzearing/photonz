#!/usr/bin/env python3
"""Measures the Gradient Word colour flow bar
(task gradient-word-s-colours-keep-flowing-for-as-long).

Reads <folder>/gradient-flow.json and <folder>/gradient-flow.mp4, written by
Scripts/gradient-flow-reel.mjs. For each title it takes frames 0.1 s apart
over the words (the middle band of the frame), and reports the mean absolute
difference between each frame and the one before, 0 to 255 per channel:

  hold      from the end of the entrance (1.0 s in) to the start of the exit
            (0.45 s before the end): every 0.5 s window's mean, the lowest of
            them, the median step and the largest step
  ratio     largest step over median: a seam jump shows as one step far
            bigger than the rest (bar: 3 or less)
  floor     the lowest 0.5 s window must be above FLOOR and no step 0.00

Pure Python, frames read as raw RGB from ffmpeg, a band of the frame at a
time, shrunk four times so the whole run is a few MB.
Usage: python3 -I Scripts/gradient-flow-bar.py <folder> [--floor 0.5]
"""

import json
import statistics
import subprocess
import sys
from pathlib import Path

FLOOR = 0.5
# The band the words sit in on a 1920 by 1080 frame (top 450, 172 point type).
CROP = (160, 430, 1600, 240)
SHRINK = 4


def frames(video, start, length, fps=10):
    x, y, w, h = CROP
    sw, sh = w // SHRINK, h // SHRINK
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-ss", f"{start:.3f}", "-t", f"{length:.3f}", "-i", str(video),
         "-vf", f"fps={fps},crop={w}:{h}:{x}:{y},scale={sw}:{sh}:flags=area",
         "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        capture_output=True, check=True, timeout=120).stdout
    size = sw * sh * 3
    return [raw[i:i + size] for i in range(0, len(raw) - size + 1, size)]


def diff(a, b):
    return sum(abs(p - q) for p, q in zip(a, b)) / len(a)


def measure(video, title):
    start, length = title["start"], title["length"]
    shots = frames(video, start, length)
    steps = [diff(shots[i - 1], shots[i]) for i in range(1, len(shots))]
    # Step i is between frame i and i+1, at (i+1)/10 s into the title.
    hold = [(round((i + 1) / 10, 2), s) for i, s in enumerate(steps) if 1.0 <= (i + 1) / 10 <= length - 0.45]
    values = [s for _, s in hold]
    windows = []
    t = 1.0
    while t + 0.5 <= length - 0.45 + 1e-6:
        inside = [s for at, s in hold if t < at <= t + 0.5 + 1e-6]
        if inside:
            windows.append(round(sum(inside) / len(inside), 3))
        t += 0.5
    median = statistics.median(values) if values else 0
    largest = max(values) if values else 0
    lowest = min(windows) if windows else 0
    ratio = largest / median if median else float("inf")
    return {
        "words": title["words"],
        "steps": [round(s, 3) for s in steps],
        "windows": windows,
        "lowestWindow": lowest,
        "smallestStep": round(min(values), 3) if values else 0,
        "medianStep": round(median, 3),
        "largestStep": round(largest, 3),
        "seamRatio": round(ratio, 2),
        "passes": lowest > FLOOR and (min(values) if values else 0) > 0.0 and ratio <= 3,
    }


def main():
    global FLOOR
    args = sys.argv[1:]
    if "--floor" in args:
        FLOOR = float(args[args.index("--floor") + 1])
    folder = Path(args[0] if args else "/tmp/gradient-flow")
    plan = json.loads((folder / "gradient-flow.json").read_text())
    video = folder / "gradient-flow.mp4"
    results = [measure(video, title) for title in plan["titles"]]
    for r in results:
        print(f"{r['words']:<22} lowest 0.5s window {r['lowestWindow']:6.3f}  smallest step {r['smallestStep']:6.3f}  "
              f"median {r['medianStep']:6.3f}  largest {r['largestStep']:6.3f}  seam ratio {r['seamRatio']:5.2f}  "
              f"{'PASS' if r['passes'] else 'fail'} (floor {FLOOR})")
        print("   steps:", " ".join(f"{s:.2f}" for s in r["steps"]))
    (folder / "gradient-flow-bar.json").write_text(json.dumps({"floor": FLOOR, "titles": results}, indent=2))


if __name__ == "__main__":
    main()
