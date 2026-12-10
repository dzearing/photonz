"""Measures a re-performance against its riff's MIDI.

Per file:
  pitch   every tonal note's pitch error in cents, from the strongest partial
          found within 60 cents of the note's first four harmonics, read 40 to
          240 ms after the note starts. A note with nothing there within 35 dB
          of the loudest partial in that window is 'missing'.
  onset   every MIDI onset against the nearest detected onset (librosa), in ms;
          nothing within 60 ms is 'missed'. Median shows a constant lag.
  >8k     energy share above 8 kHz in dB of all energy above 40 Hz.
  cut-40  highest frequency (above 2 kHz) whose long term level is within
          40 dB of the 200 Hz to 2 kHz mean. Same two definitions as
          queue/audits/2026-12-10-music-fidelity-intake.md.
  vary    variation between repeats of one note: the harmonic profile (dB of
          harmonics 1 to 10 relative to the strongest) of each repeat, mean
          absolute difference across pairs, in dB. Drums: the 40 band mel
          spectrum of each hit's first 120 ms. 0 means every repeat is the
          same sound.

Run: venv/bin/python Scripts/music-lab/measure.py <riff name> <file.wav> [...]
"""
from __future__ import annotations

import itertools
import json
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))
from riffs import RIFFS, Riff, bend_at  # noqa: E402


def load(path: str | Path, sr: int = 44100) -> np.ndarray:
    import librosa
    y, s = sf.read(str(path), always_2d=True)
    y = y.mean(1)
    if s != sr:
        y = librosa.resample(y, orig_sr=s, target_sr=sr)
    return y.astype(np.float64)


def spectrum_stats(y: np.ndarray, sr: int = 44100) -> dict:
    n = 8192
    m = len(y) // n * n
    if m == 0:
        return {"hf8k_db": None, "cut40_khz": None}
    P = (np.abs(np.fft.rfft(y[:m].reshape(-1, n) * np.hanning(n), axis=1)) ** 2).mean(0)
    f = np.fft.rfftfreq(n, 1 / sr)
    hf = 10 * np.log10(P[f > 8000].sum() / max(P[f > 40].sum(), 1e-30))
    ref = 10 * np.log10(P[(f > 200) & (f < 2000)].mean() + 1e-30)
    d = 10 * np.log10(P + 1e-30)
    ab = np.where((d > ref - 40) & (f > 2000))[0]
    cut = f[ab[-1]] / 1000 if len(ab) else 0.0
    return {"hf8k_db": round(float(hf), 1), "cut40_khz": round(float(cut), 1)}


def _window_spec(y: np.ndarray, a: int, b: int, sr: int):
    seg = y[a:b]
    if len(seg) < 256:
        return None, None
    nfft = 1 << 16
    S = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), nfft))
    f = np.fft.rfftfreq(nfft, 1 / sr)
    return f, S


def _peak_near(f, S, target, cents=60):
    lo, hi = target * 2 ** (-cents / 1200), target * 2 ** (cents / 1200)
    idx = np.where((f >= lo) & (f <= hi))[0]
    if len(idx) == 0:
        return None, 0.0
    i = idx[np.argmax(S[idx])]
    if 0 < i < len(S) - 1:
        a, b, c = np.log(S[i - 1] + 1e-12), np.log(S[i] + 1e-12), np.log(S[i + 1] + 1e-12)
        p = 0.5 * (a - c) / (a - 2 * b + c) if (a - 2 * b + c) != 0 else 0
        return f[i] + p * (f[1] - f[0]), float(S[i])
    return f[i], float(S[i])


def note_pitches(y: np.ndarray, r: Riff, sr: int = 44100, lag: float = 0.0) -> list[dict]:
    out = []
    for n in r.notes:
        t0 = r.beat_s(n.start) + lag
        t1 = r.beat_s(n.start + n.length) + lag
        a = int((t0 + 0.04) * sr)
        b = int(min(t0 + 0.24, t1 - 0.01) * sr)
        f, S = _window_spec(y, a, b, sr)
        b0, b1 = bend_at(r, n.start), bend_at(r, n.start + r.bpm / 60 * 0.25)
        if abs(b0 - b1) > 0.05 or abs(bend_at(r, n.start + n.length * 0.5)) > 0.05:
            out.append({"pitch": n.pitch, "t": round(t0, 3), "cents": None, "missing": False, "slide": True})
            continue
        expect = n.pitch
        f0 = 440 * 2 ** ((expect - 69) / 12)
        if f is None:
            out.append({"pitch": n.pitch, "t": round(t0, 3), "cents": None, "missing": True})
            continue
        top = S[(f > 30) & (f < 8000)].max()
        best = None
        for k in (1, 2, 3, 4):
            if f0 < 60 and k == 1:
                continue  # a low E's fundamental is below what a 200 ms window resolves well
            pk, mag = _peak_near(f, S, f0 * k)
            if pk is None:
                continue
            if best is None or mag > best[2]:
                best = (k, pk, mag)
        if best is None or 20 * np.log10(best[2] / top + 1e-12) < -35:
            out.append({"pitch": n.pitch, "t": round(t0, 3), "cents": None, "missing": True})
            continue
        k, pk, _ = best
        cents = 1200 * np.log2(pk / k / f0)
        out.append({"pitch": n.pitch, "t": round(t0, 3), "cents": round(float(cents), 1), "missing": False})
    return out


def _flux(y: np.ndarray, sr: int) -> tuple[np.ndarray, float]:
    """Positive spectral flux, 1024 point frames 32 samples apart, centred:
    a frame's time is its centre, which is where a step in the signal gives the
    steepest change. Sample exact renders read within a couple of ms."""
    import librosa
    hop = 32
    S = np.abs(librosa.stft(y.astype(np.float32), n_fft=1024, hop_length=hop, center=True))
    L = np.log1p(100 * S / (S.max() + 1e-12))
    d = np.maximum(L[:, 1:] - L[:, :-1], 0).sum(0)
    d = np.concatenate([[0], d])
    return d, hop / sr


def _attack_time(flux: np.ndarray, step: float, t: float, reach: float = 0.05) -> float | None:
    a, b = max(0, int((t - reach) / step)), min(len(flux), int((t + reach) / step) + 1)
    if b <= a:
        return None
    seg = flux[a:b]
    i = int(np.argmax(seg))
    if seg[i] < np.percentile(flux, 75) * 1.5:
        return None
    return (a + i) * step


def best_lag(y: np.ndarray, r: Riff, sr: int = 44100) -> float:
    """The one delay (-100 to +250 ms) that best lines the take's attacks up
    with the MIDI: a constant latency is fixed by shifting the take, so it is
    measured once here and everything else is read after the shift."""
    flux, step = _flux(y, sr)
    want = sorted({r.beat_s(n.start) for n in r.notes})
    w = max(1, int(0.008 / step))
    best, best_score = 0.0, -1.0
    for lag in np.arange(-0.1, 0.2501, 0.002):
        score = 0.0
        for t in want:
            i = int(round((t + lag) / step))
            if 0 <= i < len(flux):
                score += flux[max(0, i - w):i + w + 1].max()
        if score > best_score:
            best, best_score = float(lag), score
    return best


def onsets(y: np.ndarray, r: Riff, sr: int = 44100) -> dict:
    want = sorted({round(r.beat_s(n.start), 4) for n in r.notes})
    flux, step = _flux(y, sr)
    errs, missed = [], 0
    for t in want:
        got = _attack_time(flux, step, t)
        if got is None:
            missed += 1
        else:
            errs.append((got - t) * 1000)
    e = np.array(errs) if errs else np.array([np.nan])
    return {
        "onsets": len(want),
        "onsets_missed": missed,
        "onset_median_ms": round(float(np.nanmedian(e)), 1),
        "onset_worst_ms": round(float(np.nanmax(np.abs(e))), 1),
        "onset_within_10ms": int(np.sum(np.abs(e) <= 10)),
        # The same once a constant delay (the median) is taken off: a model
        # that is late by a fixed amount is fixed by shifting it, one that
        # wanders is not.
        "onset_within_10ms_aligned": int(np.sum(np.abs(e - np.nanmedian(e)) <= 10)),
    }


def _harm_profile(y, t0, f0, sr):
    a, b = int((t0 + 0.03) * sr), int((t0 + 0.2) * sr)
    f, S = _window_spec(y, a, b, sr)
    if f is None:
        return None
    mags = []
    for k in range(1, 11):
        if f0 * k > sr / 2 - 500:
            break
        _, m = _peak_near(f, S, f0 * k, 40)
        mags.append(m)
    m = np.array(mags)
    return 20 * np.log10(m / (m.max() + 1e-12) + 1e-6)


def _mel_profile(y, t0, sr):
    import librosa
    a, b = int(t0 * sr), int((t0 + 0.12) * sr)
    seg = y[a:b]
    if len(seg) < 1024:
        return None
    M = librosa.feature.melspectrogram(y=seg.astype(np.float32), sr=sr, n_fft=2048, hop_length=512, n_mels=40)
    p = 10 * np.log10(M.mean(1) + 1e-10)
    return p - p.max()


def variation(y: np.ndarray, r: Riff, sr: int = 44100) -> dict:
    """Repeats are onsets with the same set of notes starting together (the
    same hat and kick, the same melody note with no chord under it), so the
    context is as alike as the riff allows; the plain render's figure is the
    floor that context alone leaves."""
    at: dict[float, list[int]] = {}
    for n in r.notes:
        at.setdefault(round(n.start, 4), []).append(n.pitch)
    groups: dict[tuple, list[float]] = {}
    for b, ps in at.items():
        groups.setdefault(tuple(sorted(ps)), []).append(r.beat_s(b))
    dists = []
    for key, ts in groups.items():
        if len(ts) < 2:
            continue
        top = max(key)
        f0 = 440 * 2 ** ((top - 69) / 12)
        profs = [(_mel_profile(y, t, sr) if r.drums else _harm_profile(y, t, f0, sr)) for t in ts]
        profs = [q for q in profs if q is not None]
        for a, b in itertools.combinations(profs, 2):
            k = min(len(a), len(b))
            dists.append(float(np.mean(np.abs(np.maximum(a[:k], -60) - np.maximum(b[:k], -60)))))
    return {"vary_db": round(float(np.mean(dists)), 2) if dists else None, "vary_pairs": len(dists)}


def measure(riff: Riff, path: str | Path, lag: float | None = None) -> dict:
    """Spectrum on the whole take; onsets raw (as the take comes out) and
    after its constant delay is taken off; pitch and variation after the shift."""
    y = load(path)
    res = {"file": Path(path).name, **spectrum_stats(y)}
    raw = onsets(y, riff)
    res["onset_within_10ms_raw"] = raw["onset_within_10ms"]
    res["onset_median_ms_raw"] = raw["onset_median_ms"]
    lag = best_lag(y, riff) if lag is None else lag
    res["lag_ms"] = round(lag * 1000, 1)
    n = int(round(lag * 44100))
    if n > 0:
        y = y[n:]
    elif n < 0:
        y = np.concatenate([np.zeros(-n), y])
    res.update(onsets(y, riff))
    if not riff.drums:
        ps = note_pitches(y, riff)
        c = [p["cents"] for p in ps if p["cents"] is not None]
        worst = max(ps, key=lambda p: -1 if p["cents"] is None else abs(p["cents"]))
        res.update({
            "notes": len(ps),
            "notes_missing": sum(p["missing"] for p in ps),
            "notes_slides": sum(1 for p in ps if p.get("slide")),
            "notes_within_10c": sum(1 for x in c if abs(x) <= 10),
            "cents_median_abs": round(float(np.median(np.abs(c))), 1) if c else None,
            "cents_worst": worst["cents"],
            "cents_worst_note": f"{worst['pitch']}@{worst['t']}s",
        })
    res.update(variation(y, riff))
    return res


def by_name(name: str) -> Riff:
    return next(r for r in RIFFS if r.name == name)


if __name__ == "__main__":
    r = by_name(sys.argv[1])
    for p in sys.argv[2:]:
        print(json.dumps(measure(r, p)))
