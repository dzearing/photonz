"""Gets a listening round ready (queue/bin/listen.mjs round): measures that
two sides of a pair can be told apart before the pair goes up, and cuts a
real commercial cue to stand among the takes as the round's anchor.

    Scripts/music-score/score.sh prep apart <a.wav> <b.wav> [...]   # pairs, two files at a time
    Scripts/music-score/score.sh prep anchor <cue.wav> <seconds> <out.wav> [--from 0.3]

`apart` prints, for each pair, the largest gap between the two sides' 3 s
short-term loudness curves (both at the same integrated level, so a louder
side gives nothing away) and the largest gap in any one band of the tonal
balance. The user, 2026-11-29: "the alternatives are so subtly different
that it is difficult to say what's better", so a pair whose curves never
part by 3 dB and whose bands never part by 3 dB is called `subtle` and is
not put up unless the two sides were made two different ways.

`anchor` cuts `seconds` of a cue from `--from` of the way in, with a short
fade in and a 2 s fade out (so it ends like a take does, not on a cut), at
-14 LUFS integrated with its peaks under -1 dBFS: the level every take is
mastered to, so loudness never tells the anchor apart.

Libraries (measuring only): numpy (BSD), pyloudnorm (MIT), soundfile (BSD).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import score  # noqa: E402

APART_DB = 3.0


def curve(y: np.ndarray, meter) -> np.ndarray:
    _, st = score.short_term(meter, y, window=3.0, hop=0.5)
    return st


def apart(a: str, b: str) -> dict:
    import pyloudnorm as pyln
    meter = pyln.Meter(score.SR)
    ya, yb = score.load(a), score.load(b)
    la, lb = meter.integrated_loudness(ya.T), meter.integrated_loudness(yb.T)
    ca, cb = curve(ya, meter) - la, curve(yb, meter) - lb
    n = min(len(ca), len(cb))
    live = (ca[:n] > -40) | (cb[:n] > -40)
    gap = float(np.max(np.abs(ca[:n] - cb[:n])[live])) if live.any() else 0.0
    ba = score.band_levels(ya.mean(axis=0))
    bb = score.band_levels(yb.mean(axis=0))
    band_gap = max(abs(ba[k] - bb[k]) for k in ba)
    return {"a": os.path.basename(a), "b": os.path.basename(b), "curveGap": round(gap, 1),
            "bandGap": round(band_gap, 1), "subtle": gap < APART_DB and band_gap < APART_DB}


def anchor(src: str, seconds: float, out: str, start_frac: float) -> dict:
    import pyloudnorm as pyln
    import soundfile as sf
    info = sf.info(src)
    start = int(start_frac * max(0.0, info.duration - seconds) * info.samplerate)
    y, sr = sf.read(src, start=start, frames=int(seconds * info.samplerate), always_2d=True)
    n = len(y)
    fade_in, fade_out = int(0.05 * sr), int(2.0 * sr)
    y[:fade_in] *= np.linspace(0, 1, fade_in)[:, None]
    y[n - fade_out:] *= np.linspace(1, 0, fade_out)[:, None] ** 2
    meter = pyln.Meter(sr)
    gain = 10 ** ((-14.0 - meter.integrated_loudness(y)) / 20)
    y = y * gain
    peak = float(np.abs(y).max())
    if peak > 10 ** (-1 / 20):
        y = y * (10 ** (-1 / 20) / peak)
    sf.write(out, y, sr, subtype="PCM_16")
    return {"out": out, "from": round(start / sr, 1), "seconds": seconds,
            "lufs": round(meter.integrated_loudness(y), 1), "peak": round(20 * math.log10(float(np.abs(y).max())), 1)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["apart", "anchor"])
    ap.add_argument("args", nargs="+")
    ap.add_argument("--from", dest="start", type=float, default=0.3)
    a = ap.parse_args()
    if a.command == "apart":
        if len(a.args) % 2:
            sys.exit("apart takes files two at a time")
        for i in range(0, len(a.args), 2):
            print(json.dumps(apart(a.args[i], a.args[i + 1])), flush=True)
    else:
        src, seconds, out = a.args
        print(json.dumps(anchor(src, float(seconds), out, a.start)))


if __name__ == "__main__":
    main()
