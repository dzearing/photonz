"""Does the music keep itself interesting? The user, 2026-11-29, on the trance
take: "you can have very intricate songs that build and have small tweaks
that can make it interesting". So a take passes this check when its
arrangement or sound changes noticeably at least every 8 bars (a layer added,
a filter opening, drums in or out, a lift), while key, tempo and sound stay
one song (that is coherence.py's job, not this one's).

    Scripts/music-score/score.sh evolution <file.wav|folder> [...] [--bpm 120] [--made made.json] [--cuts] [--json out.json]

How it is measured, per take:

* The bar grid: the take's tempo (from made.json when given, else librosa's
  estimate), folded into 85 to 170 BPM so a half or double time read of the
  same music gives the same bar, and four beats to a bar from the first beat.
  A regular grid rather than tracked beats, so a breakdown with no drums
  still has bars.
* Per 2 bar unit: the level (dB of the whole spectrum), the shape of the
  sound (each of six bands' level against the unit's whole, so turning the
  volume up does not count as a new sound) and the density (onsets per bar).
* A unit has CHANGED against an earlier one when the level moved 3 dB or
  more, or the shape moved 2 dB or more (root mean square over the six
  bands), or the density moved by half or more (a factor of 1.41 either
  way). Those are a sound engineer's just noticeable steps, chosen before
  any take was measured; the reference music decides only the bar.
* Stale stretch: from each unit, how many bars pass before a unit has
  changed against it (gradual changes count once they add up, a filter
  opening over 8 bars included). The take's longest stale stretch, in bars
  and seconds, is its number; the bar is the real cues' 90th percentile
  (`--cuts` measures them whole and as 15, 30 and 60 s cuts from 30 per cent
  in, the same as the score's calibration), and 8 bars by the item.

Also reported, so the change is seen and not only counted: how many changes
are level only (a ride on the same texture) against shape or density (a new
arrangement), since energy is more than level.

Libraries (measuring only, never shipped): numpy (BSD), librosa (ISC),
soundfile (BSD).
"""
from __future__ import annotations

import argparse
import glob
import json
import math
import os
import sys
import tempfile

import numpy as np

SR = 22_050
HOP = 512
BANDS = [("sub", 20, 60), ("bass", 60, 250), ("lowMid", 250, 1000), ("mid", 1000, 4000),
         ("presence", 4000, 8000), ("air", 8000, 11000)]
LEVEL_STEP = 3.0     # dB
SHAPE_STEP = 2.0     # dB, rms over the six bands' relative levels
DENSITY_STEP = 0.5   # log2 of the onset rate ratio (x1.41)
UNIT_BARS = 2
BAR_LIMIT = 8        # the item's bar: a change at least every 8 bars


def fold(bpm: float) -> float:
    while bpm < 85:
        bpm *= 2
    while bpm > 170:
        bpm /= 2
    return bpm


def load(path: str) -> np.ndarray:
    import librosa
    y, _ = librosa.load(path, sr=SR, mono=True)
    return y


def units(y: np.ndarray, bpm: float | None) -> dict:
    import librosa
    if bpm is None:
        t, _ = librosa.beat.beat_track(y=y, sr=SR, hop_length=HOP)
        bpm = float(np.atleast_1d(t)[0]) or 120.0
    bpm = fold(bpm)
    onset_env = librosa.onset.onset_strength(y=y, sr=SR, hop_length=HOP)
    onsets = librosa.onset.onset_detect(onset_envelope=onset_env, sr=SR, hop_length=HOP, units="time")
    # First beat: the first onset over a fifth of the strongest, so a silent
    # lead in does not shift the grid.
    strong = librosa.onset.onset_detect(onset_envelope=onset_env, sr=SR, hop_length=HOP, units="time",
                                        delta=0.2 * float(onset_env.max()))
    t0 = float(strong[0]) if len(strong) else 0.0
    unit_s = UNIT_BARS * 4 * 60.0 / bpm
    dur = len(y) / SR
    S = np.abs(librosa.stft(y, n_fft=2048, hop_length=HOP)) ** 2
    freqs = librosa.fft_frequencies(sr=SR, n_fft=2048)
    ft = librosa.frames_to_time(np.arange(S.shape[1]), sr=SR, hop_length=HOP)
    out = []
    a = t0
    while a + unit_s <= dur + 1e-6:
        m = (ft >= a) & (ft < a + unit_s)
        P = S[:, m].mean(axis=1)
        total = float(P.sum()) + 1e-12
        bands = [10 * math.log10(float(P[(freqs >= lo) & (freqs < hi)].sum()) / total + 1e-12) for _, lo, hi in BANDS]
        n_on = int(((onsets >= a) & (onsets < a + unit_s)).sum())
        out.append({"start": round(a, 2), "level": 10 * math.log10(total), "shape": bands,
                    "density": n_on / UNIT_BARS})
        a += unit_s
    return {"bpm": round(bpm, 1), "unitSeconds": round(unit_s, 2), "units": out}


def change(a: dict, b: dict) -> tuple[bool, str | None]:
    """Whether b has noticeably changed against a, and how ("level",
    "shape", "density"; shape or density wins over level when both moved)."""
    level = abs(b["level"] - a["level"])
    shape = math.sqrt(float(np.mean(np.square(np.array(b["shape"]) - np.array(a["shape"])))))
    dens = abs(math.log2((b["density"] + 1) / (a["density"] + 1)))
    if shape >= SHAPE_STEP:
        return True, "shape"
    if dens >= DENSITY_STEP:
        return True, "density"
    if level >= LEVEL_STEP:
        return True, "level"
    return False, None


def stale(us: list[dict]) -> dict:
    n = len(us)
    if n < 2:
        return {"longestBars": None, "changes": {}, "units": n}
    longest, worst_at = 0, 0
    for s in range(n):
        u = s + 1
        while u < n and not change(us[s], us[u])[0]:
            u += 1
        run = (u - s) * UNIT_BARS
        if run > longest:
            longest, worst_at = run, s
    kinds = {"level": 0, "shape": 0, "density": 0}
    for i in range(1, n):
        ok, how = change(us[i - 1], us[i])
        if ok:
            kinds[how] += 1
    return {"longestBars": longest, "from": us[worst_at]["start"], "changes": kinds, "units": n}


def measure(path: str, bpm: float | None = None) -> dict:
    y = load(path)
    u = units(y, bpm)
    s = stale(u["units"])
    out = {"file": os.path.basename(path), "seconds": round(len(y) / SR, 1), "bpm": u["bpm"],
           "bars": round(len(y) / SR / (4 * 60 / u["bpm"]), 1), **s}
    if s["longestBars"] is not None:
        out["longestSeconds"] = round(s["longestBars"] * 4 * 60 / u["bpm"], 1)
        # A take shorter than the limit never has room to go stale; it passes.
        out["evolves"] = bool(s["longestBars"] <= BAR_LIMIT)
    else:
        out["evolves"] = None
    return out


def excerpt(path: str, start_frac: float, seconds: float, tmp: str) -> str | None:
    import soundfile as sf
    info = sf.info(path)
    if info.duration < seconds + 5:
        return None
    start = int(start_frac * (info.duration - seconds) * info.samplerate)
    y, sr = sf.read(path, start=start, frames=int(seconds * info.samplerate))
    out = os.path.join(tmp, f"{os.path.basename(path)[:-4]}-{int(seconds)}s.wav")
    sf.write(out, y, sr)
    return out


def files_from(args: list[str]) -> list[str]:
    out = []
    for a in args:
        out += sorted(glob.glob(os.path.join(a, "*.wav"))) if os.path.isdir(a) else [a]
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--bpm", type=float)
    ap.add_argument("--made", help="a set's made.json: each take's own tempo")
    ap.add_argument("--cuts", action="store_true", help="also 15, 30 and 60 s cuts from 30%% in (references)")
    ap.add_argument("--json")
    a = ap.parse_args()
    tempos = {}
    if a.made:
        for t in json.load(open(a.made)):
            tempos[t["id"] + ".wav"] = t.get("bpm")
    tmp = tempfile.mkdtemp(prefix="music-evolution-")
    files = files_from(a.files)
    todo = []
    for f in files:
        todo.append(f)
        if a.cuts:
            for secs in (15.0, 30.0, 60.0):
                c = excerpt(f, 0.3, secs, tmp)
                if c:
                    todo.append(c)
    res = []
    for f in todo:
        m = measure(f, a.bpm or tempos.get(os.path.basename(f)))
        res.append(m)
        ch = m["changes"]
        print(f"{m['file']:<34} {m['seconds']:>6} s {m['bpm']:>6} BPM {m['bars']:>5} bars  "
              f"longest stale {m['longestBars']} bars ({m.get('longestSeconds')} s) from {m.get('from')} s  "
              f"changes level {ch.get('level')} shape {ch.get('shape')} density {ch.get('density')}  "
              f"{'ok' if m['evolves'] else ('n/a' if m['evolves'] is None else 'STALE')}", flush=True)
    vals = [m["longestBars"] for m in res if m["longestBars"] is not None]
    if vals:
        ok = sum(1 for m in res if m["evolves"])
        print(f"\n{len(vals)} measured: longest stale stretch median {np.median(vals):.0f} bars, "
              f"90th percentile {np.percentile(vals, 90):.0f}; {ok} of {len(vals)} change at least every {BAR_LIMIT} bars")
    if a.json:
        json.dump(res, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
