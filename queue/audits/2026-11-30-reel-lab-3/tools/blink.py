"""Blink bar (median taken over the frames that move, 2026-11-30) for an exported ad: inside every transition, no frame-to-frame change
may be over 3x that transition's median change (a layer blinking out or in shows
as one frame that jumps far more than its neighbours).

usage: python3 -I blink.py <ad.mp4> <t1>:<len1> [<t2>:<len2> ...]
       t = the cut's time in seconds, len = the transition's length (0 for a hard cut).
Prints one JSON line per transition and a summary line; exit 0 always.
Frames are read small (160x90 grey) so the whole film costs a few MB.
"""
import json
import subprocess
import sys

W, H = 160, 90


def frames(path):
    probe = subprocess.run(["/opt/homebrew/bin/ffprobe", "-v", "error", "-select_streams", "v:0",
                            "-show_entries", "stream=r_frame_rate", "-of", "csv=p=0", path],
                           capture_output=True, text=True).stdout.strip()
    num, den = probe.split("/")
    fps = float(num) / float(den)
    raw = subprocess.run(["/opt/homebrew/bin/ffmpeg", "-v", "error", "-i", path, "-vf",
                          f"scale={W}:{H}", "-f", "rawvideo", "-pix_fmt", "gray", "-"],
                         capture_output=True).stdout
    size = W * H
    out = [raw[i:i + size] for i in range(0, len(raw) - size + 1, size)]
    return fps, out


def diff(a, b):
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)


def main():
    path, specs = sys.argv[1], sys.argv[2:]
    fps, fr = frames(path)
    worst = 0.0
    for spec in specs:
        t, length = (float(v) for v in spec.split(":"))
        # A transition may sit before, across or after its cut, so look a whole length either side and
        # take the median over the frames that move (still frames would make any move read as a spike).
        reach = max(length, 0.0) + 0.1
        a, b = max(1, int((t - reach) * fps)), min(len(fr) - 1, int((t + reach) * fps) + 1)
        d = [diff(fr[i - 1], fr[i]) for i in range(a, b + 1)]
        if not d:
            continue
        moving = sorted(x for x in d if x > 0.5) or [0.01]
        med = moving[len(moving) // 2]
        peak = max(d)
        ratio = peak / med
        at = (a + d.index(peak)) / fps
        ok = length == 0 or ratio <= 3.0
        worst = max(worst, ratio if length else 0)
        print(json.dumps({"cut": t, "length": length, "median": round(med, 2), "peak": round(peak, 2),
                          "peakAt": round(at, 3), "ratio": round(ratio, 2), "pass": ok}))
    print(json.dumps({"summary": True, "worstTransitionRatio": round(worst, 2), "bar": 3.0}))


main()
