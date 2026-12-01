"""Sound effects cut from the song itself: its own drum hits, plucks and pads.

    python3 -I Scripts/reel-sfx/derive.py <take.wav> <out dir> --hit 22.5 [--count 4]

Splits the take into drums, bass and the rest (the same percussive split the
production chain uses, produce.py), then makes, for each kind, `count`
different effects, each from a different moment of the take:

* tap: a short slice of one clean drum hit (a hat, clap or rim, chosen by
  how alone it is and how bright) or of one pluck of the rest (a chord's
  attack: in the song's key because it is the song), detuned a little or
  moved an octave so no two are the same;
* whoosh: a stretch of the rest (its pads and chords) reversed, swelled and
  swept through a moving band, so it rises in the song's own harmony;
* riser: the two seconds of the rest from the hit onward, reversed so the
  hit's own chord swells into it (a reverse swell), with a widening band;
* impact: the drums and bass of a strong downbeat an octave down, under the
  rest of that moment ringing out: the song's own hit, bigger.

Writes <out>/derive-<kind>-<i>.wav and <out>/derive.json saying where each
came from. Nothing here knows a particular song.
"""
from __future__ import annotations

import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import produce  # noqa: E402
import shape  # noqa: E402

sys.path.insert(0, HERE)
import measure as M  # noqa: E402

SR = 44_100


def split(x: np.ndarray) -> dict:
    """Drums, bass and the rest of `x` (2, n), as produce.parts splits them."""
    n = x.shape[1]
    specs = [shape._stft(c) for c in x]
    mid = np.abs((specs[0] + specs[1]) / 2)
    f = np.fft.rfftfreq(shape.N_FFT, 1.0 / SR).astype(np.float32)
    pm = produce.percussive_mask(mid, f)
    low = np.clip((np.log(180.0) - np.log(np.maximum(f, 1.0))) / (np.log(180.0) - np.log(110.0)), 0, 1)[None, :]
    drums = np.stack([shape._istft(S * pm, n) for S in specs])
    bass = np.stack([shape._istft(S * (1 - pm) * low, n) for S in specs])
    rest = np.stack([shape._istft(S * (1 - pm) * (1 - low), n) for S in specs])
    return {"drums": drums, "bass": bass, "rest": rest}


def onsets(y: np.ndarray, gap: float = 0.08) -> list[float]:
    """Times of the clear attacks in `y` (2, n): 5 ms energy jumping well
    over the 40 ms before it."""
    m = y.mean(axis=0)
    blk = int(0.005 * SR)
    e = np.add.reduceat(m ** 2, np.arange(0, len(m), blk)) / blk + 1e-12
    db = 10 * np.log10(e)
    out, last = [], -1.0
    for i in range(8, len(db) - 1):
        if db[i] - db[i - 8:i].mean() > 9 and db[i] >= db[i + 1] - 1 and db[i] > db.max() - 40:
            t = i * blk / SR
            if t - last >= gap:
                out.append(t)
                last = t
    return out


def _seg(y: np.ndarray, t: float, length: float) -> np.ndarray:
    a = max(0, int(t * SR) - int(0.003 * SR))
    return y[:, a:a + int(length * SR)].copy()


def _fade(y: np.ndarray, fin: float = 0.003, fout: float = 0.3, curve: float = 3.0) -> np.ndarray:
    n = y.shape[1]
    i = max(1, int(fin * SR))
    y[:, :i] *= np.linspace(0, 1, i)[None, :]
    o = max(1, int(fout * n))
    y[:, -o:] *= (np.linspace(1, 0, o) ** curve)[None, :]
    return y


def repitch(y: np.ndarray, ratio: float) -> np.ndarray:
    """Played `ratio` times faster (pitch up by that ratio, shorter)."""
    n = y.shape[1]
    m = max(2, int(n / ratio))
    src = np.arange(m) * ratio
    return np.stack([np.interp(src, np.arange(n), c) for c in y])


def sweep(y: np.ndarray, lo: float, hi: float, width: float = 1.2) -> np.ndarray:
    """A band (`width` octaves wide) moving from `lo` to `hi` Hz across `y`."""
    n = y.shape[1]
    specs = [shape._stft(c) for c in y]
    T = specs[0].shape[0]
    f = np.fft.rfftfreq(shape.N_FFT, 1.0 / SR)
    centre = np.exp(np.linspace(np.log(lo), np.log(hi), T))[:, None]
    oct_ = np.log2(np.maximum(f[None, :], 1.0) / centre)
    mask = np.exp(-0.5 * (oct_ / (width / 2)) ** 2)
    return np.stack([shape._istft(S * mask, n) for S in specs])


def _bright(y: np.ndarray) -> float:
    return M.top_share(y, 3000.0)


def _loud(y: np.ndarray) -> float:
    return float(10 * np.log10(np.mean(y ** 2) + 1e-12))


def norm(y: np.ndarray, peak: float = 0.5) -> np.ndarray:
    p = np.abs(y).max()
    return y * (peak / p) if p > 0 else y


def taps(parts: dict, count: int, rng: np.random.Generator) -> list[tuple[np.ndarray, str]]:
    drums, rest = parts["drums"], parts["rest"]
    # Drum hits: alone (little before them) and bright (a hat, clap or rim).
    hits = []
    for t in onsets(drums):
        s = _seg(drums, t, 0.09)
        pre = _seg(drums, max(0.0, t - 0.04), 0.035)
        if s.shape[1] < int(0.08 * SR):
            continue
        hits.append((_bright(s) + 0.5 * (_loud(s) - _loud(pre)), t))
    hits.sort(reverse=True)
    plucks = []
    for t in onsets(rest, 0.2):
        s = _seg(rest, t, 0.2)
        pre = _seg(rest, max(0.0, t - 0.05), 0.045)
        if s.shape[1] < int(0.19 * SR):
            continue
        plucks.append((_loud(s) - _loud(pre), t))
    plucks.sort(reverse=True)
    out = []
    used: list[float] = []
    hi, pi = iter(hits), iter(plucks)
    for i in range(count):
        src = pi if i % 2 == 0 else hi
        for _, t in src:
            if all(abs(t - u) > 1.0 for u in used):
                break
        else:
            continue
        used.append(t)
        if src is pi:
            ratio = [1.0, 2.0][i // 2 % 2]
            y = _fade(repitch(_seg(rest, t, 0.2 * ratio), ratio), fout=0.8, curve=2.5)
            out.append((y, f"a pluck of the take's own chords at {t:.2f} s" + (", an octave up" if ratio == 2 else "")))
        else:
            semis = float(rng.uniform(-2, 2))
            y = _fade(repitch(_seg(drums, t, 0.09), 2 ** (semis / 12)), fout=0.6)
            out.append((y, f"a drum hit of the take at {t:.2f} s, {semis:+.1f} semitones"))
    return out


def sustained(rest: np.ndarray, length: float, avoid: list[float], hit: float) -> list[float]:
    """Starts of the loudest, steadiest stretches of the rest (its pads)."""
    step = 0.25
    starts = np.arange(0.5, rest.shape[1] / SR - length - 0.5, step)
    scored = []
    for s in starts:
        if abs(s - hit) < length + 0.5:
            continue
        seg = _seg(rest, s, length)
        q = [_loud(seg[:, int(k * SR):int((k + 0.1) * SR)]) for k in np.arange(0, length - 0.1, 0.1)]
        scored.append((_loud(seg) - 0.5 * float(np.std(q)), float(s)))
    scored.sort(reverse=True)
    out = []
    for _, s in scored:
        if all(abs(s - u) > length for u in out + avoid):
            out.append(s)
    return out


def whooshes(parts: dict, count: int, hit: float, rng: np.random.Generator) -> list[tuple[np.ndarray, str]]:
    rest = parts["rest"]
    out = []
    for i, s in enumerate(sustained(rest, 0.9, [], hit)[:count]):
        length = float(rng.uniform(0.5, 0.85))
        y = _seg(rest, s, length)[:, ::-1].copy()
        up = i % 2 == 0
        # A wide band (three octaves) moving through it, over a third of the
        # unswept sound, so it keeps the song's whole tone and only moves.
        y = (sweep(y, 400.0, 5000.0, 3.0) if up else sweep(y, 4000.0, 500.0, 3.0)) + 0.35 * y
        n = y.shape[1]
        t = np.linspace(0, 1, n)
        peak = 0.8
        env = np.where(t < peak, (t / peak) ** 2, np.maximum(0.0, 1 - (t - peak) / (1 - peak)) ** 1.5)
        y *= env[None, :]
        out.append((_fade(y, fout=0.05), f"the take's own pads at {s:.2f} s, reversed, swept {'up' if up else 'down'}"))
    return out


def risers(parts: dict, count: int, hit: float) -> list[tuple[np.ndarray, str]]:
    rest, drums = parts["rest"], parts["drums"]
    out = []
    for i in range(count):
        length = [2.0, 1.6, 2.4, 1.8][i % 4]
        src = hit + 0.02 + 0.47 * (i // 2)
        y = _seg(rest + 0.3 * drums, src, length)[:, ::-1].copy()
        y = sweep(y, 300.0, 6000.0, width=2.5 + 0.5 * (i % 2))
        t = np.linspace(0, 1, y.shape[1])
        y *= (t ** 2.2)[None, :]
        y[:, -int(0.01 * SR):] *= np.linspace(1, 0, int(0.01 * SR))[None, :]
        out.append((y, f"the take's own hit chord from {src:.2f} s, reversed into a swell of {length:.1f} s"))
    return out


def impacts(parts: dict, count: int, hit: float, bpm: float) -> list[tuple[np.ndarray, str]]:
    drums, bass, rest = parts["drums"], parts["bass"], parts["rest"]
    bar = 240.0 / bpm
    # The hit first, then the strongest other downbeats.
    cands = [hit] + sorted((float(t) for t in np.arange(hit % bar, drums.shape[1] / SR - 3, bar) if abs(t - hit) > 0.5),
                           key=lambda t: -_loud(_seg(drums + bass, t, 0.2)))
    out = []
    for i, t in enumerate(cands[:count]):
        low = repitch(_seg(drums + bass, t, 0.5), 0.5)
        ring = _seg(rest, t, [2.5, 2.0, 3.0, 2.2][i % 4])
        n = ring.shape[1]
        env = np.exp(-np.linspace(0, 1, n) * [3.0, 4.0, 2.5, 3.5][i % 4])
        ring = ring * env[None, :]
        y = np.zeros((2, max(n, low.shape[1])))
        y[:, :low.shape[1]] += norm(low, 0.6)
        y[:, :n] += norm(ring, 0.45)
        out.append((_fade(y, fout=0.3, curve=2.0), f"the take's own downbeat at {t:.2f} s: its drums and bass an octave down under its chord ringing out"))
    return out


def main(argv: list[str]) -> None:
    def opt(k, d=None):
        return argv[argv.index(k) + 1] if k in argv else d
    take, out = argv[0], argv[1]
    hit = float(opt("--hit", "0"))
    bpm = float(opt("--bpm", "120"))
    count = int(opt("--count", "4"))
    os.makedirs(out, exist_ok=True)
    x = M.load(take)
    parts = split(x)
    rng = np.random.default_rng(int(opt("--seed", "5")))
    made = {"tap": taps(parts, count, rng), "whoosh": whooshes(parts, count, hit, rng),
            "riser": risers(parts, count, hit), "impact": impacts(parts, count, hit, bpm)}
    manifest = []
    for kind, items in made.items():
        for i, (y, said) in enumerate(items):
            path = os.path.join(out, f"derive-{kind}-{i + 1}.wav")
            M.save(path, norm(y, 0.7))
            manifest.append({"file": path, "kind": kind, "from": said})
            print(f"{os.path.basename(path):22s} {said}")
    json.dump(manifest, open(os.path.join(out, "derive.json"), "w"), indent=1)


if __name__ == "__main__":
    main(sys.argv[1:])
