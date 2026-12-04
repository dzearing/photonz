"""One take re-cut to an edit of another length (`MusicTakeFit.swift`),
measured in the edit as written out: where the take's hit downbeat is heard
against the reveal it was asked to land on, how each join reads for a click
(`stems.seam_db`, 0 dB or under is a join the ear cannot find), and the
biggest jump in level anywhere but the hit.

    uv run --no-project --with numpy python -I Scripts/music-model/recut_measure.py \\
        <export.mp4> <take.wav> --seconds 20 --reveal 15 --hit 20 --joins 9.0,13.0

An AAC export starts with the encoder's 2112 samples of priming, which this
reader keeps: they are taken off (`--priming`). `--hit` is the hit's downbeat in the take (its plan's cue), `--joins` where
the place_music answer says joins land. Where the take plays across each
join is found by matching the export against the take, so nothing is assumed
about which bars were chosen. Needs ffmpeg.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stems  # noqa: E402

SR = stems.SR


def decode(path: str, seconds: float | None = None) -> np.ndarray:
    cmd = ["ffmpeg", "-v", "error", "-i", path, "-vn", "-ac", "2", "-ar", str(SR), "-f", "f32le"]
    if seconds:
        cmd += ["-t", str(seconds)]
    raw = subprocess.run(cmd + ["-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype="<f4").reshape(-1, 2).astype(np.float64)


def find(hay: np.ndarray, needle: np.ndarray, lo: int, hi: int) -> int:
    """Where in `hay` (a start between lo and hi) `needle` matches best, by
    normalised correlation (FFT)."""
    lo, hi = max(0, lo), min(len(hay) - len(needle), hi)
    seg = hay[lo:hi + len(needle)]
    n = 1 << int(np.ceil(np.log2(len(seg) + len(needle))))
    c = np.fft.irfft(np.fft.rfft(seg, n) * np.conj(np.fft.rfft(needle, n)), n)[: hi - lo + 1]
    e = np.sqrt(np.convolve(seg * seg, np.ones(len(needle)), "valid")[: hi - lo + 1]) + 1e-12
    return lo + int(np.argmax(c / e))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("export")
    ap.add_argument("take")
    ap.add_argument("--seconds", type=float, required=True)
    ap.add_argument("--reveal", type=float, required=True)
    ap.add_argument("--hit", type=float, required=True)
    ap.add_argument("--joins", default="")
    ap.add_argument("--priming", type=int, default=2112,
                    help="samples the AAC encoder puts before the sound, which ffmpeg does not trim here "
                         "(a take placed as made reads exactly this late)")
    a = ap.parse_args()
    take = decode(a.take)
    out = decode(a.export, a.seconds + a.priming / SR)[a.priming:]
    tm, om = take.mean(axis=1), out.mean(axis=1)

    # The hit: where 0.6 s of the take from its downbeat (less 0.1 s) is heard.
    lead = int(0.1 * SR)
    needle = tm[int(a.hit * SR) - lead:int(a.hit * SR) + int(0.5 * SR)]
    at = find(om, needle, int((a.reveal - 0.6) * SR), int((a.reveal + 0.6) * SR)) + lead
    hit_ms = round((at / SR - a.reveal) * 1000, 1)

    # The joins: where the take plays either side of each, then the seam.
    joins = [float(v) for v in a.joins.split(",") if v.strip()]
    w, g = int(0.3 * SR), int(0.05 * SR)
    marks, sources = [], []
    for j in joins:
        J = int(j * SR)
        before = find(tm, om[J - g - w:J - g], 0, len(tm)) + w + g
        after = find(tm, om[J + g:J + g + w], 0, len(tm)) - g
        marks.append(J)
        sources.append((before, after))
    seams = stems.seam_db(out, marks, take, sources) if marks else []

    # Level every 0.25 s; the largest rise from one to the next that is not
    # the planned hit (a jump), and the same on the take as made.
    step = int(0.25 * SR)

    def levels(m: np.ndarray) -> np.ndarray:
        k = len(m) // step
        return 10 * np.log10((m[: k * step] ** 2).reshape(k, step).mean(axis=1) + 1e-12)

    lv = levels(om)
    rises = [(round(float(lv[i + 1] - lv[i]), 1), round((i + 1) * 0.25, 2)) for i in range(len(lv) - 1)
             if abs((i + 1) * 0.25 - a.reveal) > 0.3 and lv[i] > -50]
    worst = max(rises) if rises else (0.0, 0.0)
    tl = levels(tm)
    take_rises = [float(tl[i + 1] - tl[i]) for i in range(len(tl) - 1)
                  if abs((i + 1) * 0.25 - a.hit) > 0.3 and tl[i] > -50]
    print(json.dumps({
        "seconds": a.seconds, "reveal": a.reveal,
        "hitHeardMsAfterReveal": hit_ms,
        "joins": joins, "takeAcrossJoins": [[round(e / SR, 3), round(s / SR, 3)] for e, s in sources],
        "seamDb": seams,
        "biggestRiseDb": worst[0], "biggestRiseAt": worst[1],
        "takesOwnBiggestRiseDb": round(max(take_rises), 1) if take_rises else 0.0,
    }))


if __name__ == "__main__":
    main()
