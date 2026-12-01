"""The music quality score: what a mastering engineer and a music editor would
listen for, as numbers, for any audio file.

    Scripts/music-score/score.sh measure <file.wav> [...] [--peak 20] [--json out.json]
    Scripts/music-score/score.sh calibrate <folder or files...>   # writes reference.json
    Scripts/music-score/score.sh report <file.wav> [...] [--peak 20]

`measure` prints every line; `report` also says, line by line, whether the track
sits inside the range of the reference music (`reference.json`, numbers only:
the reference music itself never enters the repo).

The lines (per track, and loudness, key and chord timing per section):

* loudness: integrated LUFS (BS.1770), the loudness range (EBU LRA, from 3 s
  short-term loudness), true peak in dBTP (4x oversampled), and how far the
  level wanders inside a section against how much the sections differ.
* punch: crest factor (peak to RMS), and the drop: how far the 2 s after the
  biggest rise (or the asked peak) climb over the 4 s before it, and whether
  that moment is the loudest of the track.
* tonal balance: energy in six bands (sub, bass, low mid, mid, presence, air)
  against the whole, and the distance in dB from the reference music's curve.
* width: side against mid, left right correlation, what a mono sum loses, and
  side below 150 Hz (low end should be mono).
* harmony: the key (Krumhansl profiles on chroma), how strongly and how
  steadily it holds, how many chord changes land on a bar line, and how much
  of the track repeats the bars 4 or 8 bars back (a progression to follow).
* structure: sections from a self-similarity novelty curve, whether their
  boundaries sit on bar lines, whether a later section repeats an earlier one.
* tempo: the beat's steadiness (spread of the beat intervals).
* artefacts: clipped samples, the noise floor, how sharp the transients are,
  and pitch wobble on held notes (warble), in cents.

Calibration measures each reference whole and as 15, 30 and 60 s cuts from
30 per cent in (the lengths of generated tracks); a line's reference range is
the 10th to 90th percentile of those, one-sided where more (or less) is only
better. True peak and clipping are held to the delivery standard instead.

Libraries (measuring only, never shipped in the app): numpy and scipy (BSD),
librosa (ISC), pyloudnorm (MIT), soundfile (BSD).
"""
from __future__ import annotations

import argparse
import glob
import json
import math
import os
import sys

import numpy as np

SR = 44_100
HERE = os.path.dirname(os.path.abspath(__file__))
REFERENCE = os.path.join(HERE, "reference.json")

BANDS = [("sub", 20, 60), ("bass", 60, 250), ("lowMid", 250, 1000), ("mid", 1000, 4000),
         ("presence", 4000, 8000), ("air", 8000, 16000)]

MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
NOTES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]


def load(path: str) -> np.ndarray:
    import librosa
    y, _ = librosa.load(path, sr=SR, mono=False)
    if y.ndim == 1:
        y = np.stack([y, y])
    return y.astype(np.float64)


def db(x: float, floor: float = 1e-12) -> float:
    return 10 * math.log10(max(x, floor))


# ---------------------------------------------------------------- loudness

def short_term(meter, y: np.ndarray, window: float = 3.0, hop: float = 0.5) -> tuple[np.ndarray, np.ndarray]:
    """Short-term loudness (LUFS) every `hop` seconds over `window` seconds,
    centred on each time."""
    n = y.shape[1]
    w, h = int(window * SR), int(hop * SR)
    times, values = [], []
    for start in range(0, max(1, n - w + 1), h):
        seg = y[:, start:start + w]
        with np.errstate(divide="ignore"):
            v = meter.integrated_loudness(seg.T) if seg.shape[1] >= int(0.4 * SR) else -np.inf
        times.append((start + w / 2) / SR)
        values.append(v if np.isfinite(v) else -70.0)
    return np.array(times), np.array(values)


def loudness_range(st: np.ndarray) -> float:
    """EBU Tech 3342: 10th to 95th percentile of the gated short-term values."""
    s = st[st > -70]
    if len(s) < 2:
        return 0.0
    rel = 10 * np.log10(np.mean(10 ** (s / 10))) - 20
    s = s[s > rel]
    if len(s) < 2:
        return 0.0
    return float(np.percentile(s, 95) - np.percentile(s, 10))


def true_peak(y: np.ndarray) -> float:
    from scipy.signal import resample_poly
    up = resample_poly(y, 4, 1, axis=1)
    return 20 * math.log10(max(float(np.abs(up).max()), 1e-9))


def window_loudness(times: np.ndarray, st: np.ndarray, a: float, b: float) -> float:
    m = (times >= a) & (times < b)
    if not m.any():
        return -70.0
    return float(10 * np.log10(np.mean(10 ** (st[m] / 10))))


def drop(y: np.ndarray, meter, peak: float | None) -> dict:
    """The biggest rise of the track (or the asked moment): the 2 s after it
    against the 4 s before, both in 1 s short-term loudness, and whether it is
    the loudest moment (the loudest 2 s against the 2 s after the drop)."""
    times, st = short_term(meter, y, window=1.0, hop=0.25)
    dur = y.shape[1] / SR

    def rise_at(t):
        return window_loudness(times, st, t, t + 2.0) - window_loudness(times, st, t - 4.0, t)

    if peak is None:
        cands = np.arange(4.0, max(4.0, dur - 2.0), 0.25)
        if len(cands) == 0:
            return {"at": None, "rise": 0.0, "loudestGap": 0.0}
        rises = np.array([rise_at(t) for t in cands])
        at = float(cands[int(rises.argmax())])
    else:
        at = float(peak)
    # The drop's own level: the loudest 2 s starting within a second of it.
    after = max(window_loudness(times, st, t, t + 2.0) for t in np.arange(at, at + 1.01, 0.25))
    loudest = max(window_loudness(times, st, t, t + 2.0) for t in np.arange(0, max(0.25, dur - 2.0), 0.25))
    return {"at": round(at, 2), "rise": round(rise_at(at), 1), "loudestGap": round(max(0.0, loudest - after), 1)}


# ---------------------------------------------------------------- spectrum

def band_levels(mono: np.ndarray) -> dict:
    from scipy.signal import welch
    f, p = welch(mono, SR, nperseg=8192)
    total = p[(f >= 20) & (f <= 16000)].sum()
    return {name: round(db(p[(f >= lo) & (f < hi)].sum() / total), 1) for name, lo, hi in BANDS}


def width(y: np.ndarray, meter) -> dict:
    from scipy.signal import butter, sosfiltfilt
    left, right = y
    mid, side = (left + right) / 2, (left - right) / 2
    sos = butter(4, 150, "low", fs=SR, output="sos")
    lo_mid, lo_side = sosfiltfilt(sos, mid), sosfiltfilt(sos, side)
    corr = float(np.corrcoef(left, right)[0, 1]) if left.std() > 0 and right.std() > 0 else 1.0
    with np.errstate(divide="ignore"):
        full = meter.integrated_loudness(y.T)
        mono = meter.integrated_loudness(np.stack([mid, mid]).T)
    return {
        "sideToMid": round(db((side ** 2).mean() / max((mid ** 2).mean(), 1e-12)), 1),
        "correlation": round(corr, 2),
        "monoLoss": round(float(mono - full), 1) if np.isfinite(mono) and np.isfinite(full) else 0.0,
        "lowSideToMid": round(db((lo_side ** 2).mean() / max((lo_mid ** 2).mean(), 1e-12)), 1),
    }


# ---------------------------------------------------------------- harmony

def key_of(chroma_sum: np.ndarray) -> tuple[int, str, float]:
    best = (-2.0, 0, "major")
    c = chroma_sum - chroma_sum.mean()
    for mode, prof in (("major", MAJOR), ("minor", MINOR)):
        p = prof - prof.mean()
        for k in range(12):
            r = float(np.corrcoef(c, np.roll(p, k))[0, 1]) if c.std() > 0 else 0.0
            if r > best[0]:
                best = (r, k, mode)
    return best[1], best[2], best[0]


def same_signature(a: tuple[int, str], b: tuple[int, str]) -> bool:
    """The same key, or its relative major or minor (same notes)."""
    def tonic_major(k):
        return k[0] if k[1] == "major" else (k[0] + 3) % 12
    return tonic_major(a) == tonic_major(b)


def chord_templates() -> tuple[np.ndarray, list[str]]:
    t, names = [], []
    for root in range(12):
        for name, ivs in (("", (0, 4, 7)), ("m", (0, 3, 7))):
            v = np.zeros(12)
            for i in ivs:
                v[(root + i) % 12] = 1
            t.append(v / np.linalg.norm(v))
            names.append(NOTES[root] + name)
    return np.array(t), names


def chords(beat_chroma: np.ndarray, stick: float = 0.12) -> list[int]:
    """One chord per beat (24 triads), with a cost for changing, by dynamic
    programming, so a passing note does not read as a new chord."""
    t, _ = chord_templates()
    c = beat_chroma / np.maximum(np.linalg.norm(beat_chroma, axis=0, keepdims=True), 1e-9)
    fit = t @ c  # 24 x beats
    n = fit.shape[1]
    if n == 0:
        return []
    score = fit[:, 0].copy()
    back = np.zeros((24, n), dtype=int)
    for i in range(1, n):
        stay = score
        best = score.max() - stick
        choose = np.where(stay >= best, np.arange(24), int(score.argmax()))
        score = np.maximum(stay, best) + fit[:, i]
        back[:, i] = choose
    path = [int(score.argmax())]
    for i in range(n - 1, 0, -1):
        path.append(int(back[path[-1], i]))
    return path[::-1]


def harmony(mono22: np.ndarray, sr: int, beats: np.ndarray) -> dict:
    import librosa
    chroma = librosa.feature.chroma_cqt(y=mono22, sr=sr, hop_length=512)
    k, mode, strength = key_of(chroma.sum(axis=1))
    out = {"key": f"{NOTES[k]} {mode}", "keyStrength": round(strength, 2)}
    if len(beats) < 16:
        out.update({"keySteady": None, "changesOnBar": None, "repeats": None, "chordsPerBar": None})
        return out
    bc = librosa.util.sync(chroma, beats, aggregate=np.median)
    # Key steadiness: the key of every 4 bars (16 beats), against the whole.
    windows = [key_of(bc[:, i:i + 16].sum(axis=1)) for i in range(0, bc.shape[1] - 15, 8)]
    steady = np.mean([same_signature((w[0], w[1]), (k, mode)) for w in windows]) if windows else 1.0
    path = chords(bc)
    changes = [i for i in range(1, len(path)) if path[i] != path[i - 1]]
    # The bar line is the beat phase most changes fall on (the benefit of the
    # doubt): a track that changes chord at random lands about a quarter there.
    if changes:
        counts = [sum(1 for i in changes if i % 4 == p) for p in range(4)]
        phase = int(np.argmax(counts))
        on_bar = counts[phase] / len(changes)
    else:
        phase, on_bar = 0, 1.0
    # Repetition: bar chroma against the bar 4 and 8 bars back.
    bars = [bc[:, i:i + 4].mean(axis=1) for i in range(phase, bc.shape[1] - 3, 4)]
    bars = np.array(bars)
    rep = 0.0
    if len(bars) >= 6:
        b = bars / np.maximum(np.linalg.norm(bars, axis=1, keepdims=True), 1e-9)
        sims = []
        for lag in (4, 8):
            if len(b) > lag:
                sims.append(float(np.mean(np.sum(b[lag:] * b[:-lag], axis=1))))
        # Against a shuffled baseline, so a track that sits on one chord
        # throughout does not read as a progression that repeats.
        rng = np.random.default_rng(0)
        base = float(np.mean([np.mean(np.sum(b * b[rng.permutation(len(b))], axis=1)) for _ in range(8)]))
        rep = max(sims) - base if sims else 0.0
    out.update({
        "keySteady": round(float(steady), 2),
        "changesOnBar": round(float(on_bar), 2),
        "chordsPerBar": round(len(changes) / max(1, len(path) / 4), 2),
        "repeats": round(rep, 3),
        "barPhase": phase,
        "_path": path,
    })
    return out


# ---------------------------------------------------------------- structure

def structure(mono22: np.ndarray, sr: int, beats: np.ndarray, phase: int, times: np.ndarray, st: np.ndarray) -> dict:
    import librosa
    pulse = len(beats) >= 24
    if not pulse:
        # No beat to hang sections on (ambient, rubato): a half second grid,
        # so sections and their wander are still found; bar lines are n/a.
        beats = np.arange(0, librosa.time_to_frames(len(mono22) / sr, sr=sr, hop_length=512), int(0.5 * sr / 512))
        if len(beats) < 24:
            return {"sections": [], "onBar": None, "repeat": None, "contrast": None, "wander": None, "pulse": False}
    chroma = librosa.feature.chroma_cqt(y=mono22, sr=sr, hop_length=512)
    mfcc = librosa.feature.mfcc(y=mono22, sr=sr, n_mfcc=13, hop_length=512)
    rms = librosa.feature.rms(y=mono22, hop_length=512)
    feats = np.vstack([librosa.util.normalize(chroma, axis=0), mfcc / 50.0, rms * 10])
    bf = librosa.util.sync(feats, beats, aggregate=np.mean)
    z = (bf - bf.mean(axis=1, keepdims=True)) / np.maximum(bf.std(axis=1, keepdims=True), 1e-9)
    zn = z / np.maximum(np.linalg.norm(z, axis=0, keepdims=True), 1e-9)
    ssm = zn.T @ zn
    n = ssm.shape[0]
    half = 8
    g = np.outer(np.r_[-np.ones(half), np.ones(half)], np.r_[-np.ones(half), np.ones(half)])
    g *= np.outer(np.hanning(2 * half), np.hanning(2 * half))
    nov = np.zeros(n)
    for i in range(half, n - half):
        nov[i] = -np.sum(ssm[i - half:i + half, i - half:i + half] * g)
    nov = np.maximum(nov, 0)
    # Boundaries: peaks of the novelty at least 4 bars apart, above the mean.
    peaks = []
    thr = nov.mean() + 0.5 * nov.std()
    for i in np.argsort(-nov):
        if nov[i] < thr:
            break
        if all(abs(i - p) >= 16 for p in peaks) and 8 <= i <= n - 8:
            peaks.append(int(i))
    bounds = [0] + sorted(peaks) + [n]
    beat_t = librosa.frames_to_time(beats, sr=sr, hop_length=512)
    secs = []
    for a, b in zip(bounds[:-1], bounds[1:]):
        t0 = 0.0 if a == 0 else float(beat_t[a])
        t1 = float(beat_t[b]) if b < len(beat_t) else float(len(mono22) / sr)
        secs.append({"start": round(t0, 2), "end": round(t1, 2), "feat": z[:, a:b].mean(axis=1),
                     "loudness": round(window_loudness(times, st, t0, t1), 1),
                     "wander": round(float(np.std(st[(times >= t0) & (times < t1)])) if ((times >= t0) & (times < t1)).sum() > 1 else 0.0, 1)})
    # Labels: a section like an earlier one (cosine over 0.6) takes its letter.
    labels, repeat = [], 0
    for i, s in enumerate(secs):
        lab = None
        for j in range(i - 1, -1, -1):
            a, b = s["feat"], secs[j]["feat"]
            cos = float(a @ b / max(np.linalg.norm(a) * np.linalg.norm(b), 1e-9))
            if cos > 0.6 and j < i - 1:
                lab = labels[j]
                repeat += 1
                break
        labels.append(lab or chr(ord("A") + len(set(labels))))
    on_bar = np.mean([min((p - phase) % 4, 4 - (p - phase) % 4) <= 0 for p in peaks]) if peaks and pulse else None
    louds = [s["loudness"] for s in secs]
    for s, lab in zip(secs, labels):
        s["label"] = lab
        del s["feat"]
    return {
        "sections": secs,
        "onBar": round(float(on_bar), 2) if on_bar is not None else None,
        "repeat": repeat,
        "contrast": round(max(louds) - min(louds), 1) if louds else 0.0,
        "wander": round(float(np.mean([s["wander"] for s in secs])), 1),
        "pulse": pulse,
    }


# ---------------------------------------------------------------- artefacts

def artefacts(y: np.ndarray, mono22: np.ndarray, sr: int, loudness: float) -> dict:
    import librosa
    a = np.abs(y)
    clip = a >= 0.9999
    clipped_runs = int(np.sum(clip[:, 1:] & clip[:, :-1]))
    # Noise floor: the quietest 5 per cent of 50 ms blocks while the track
    # plays (between its first and last audible moments), against its loudness.
    mono = y.mean(axis=0)
    hop = int(0.05 * SR)
    nb = len(mono) // hop
    blk = 20 * np.log10(np.maximum(np.sqrt((mono[: nb * hop].reshape(nb, hop) ** 2).mean(axis=1)), 1e-9))
    loud = np.where(blk > np.percentile(blk, 90) - 30)[0]
    active = blk[loud[0]:loud[-1] + 1] if len(loud) else blk
    floor = float(np.percentile(active, 5) - loudness)
    # Transient sharpness: onset strength at its peaks against the 100 ms
    # either side (a smeared attack rises slowly and reads low).
    env = librosa.onset.onset_strength(y=mono22, sr=sr, hop_length=256)
    onsets = librosa.onset.onset_detect(onset_envelope=env, sr=sr, hop_length=256)
    w = int(0.1 * sr / 256)
    sharp = []
    for o in onsets:
        lo, hi = max(0, o - w), min(len(env), o + w + 1)
        around = np.r_[env[lo:max(lo, o - 2)], env[min(hi, o + 3):hi]]
        if len(around) and env[o] > 0:
            sharp.append(20 * math.log10(env[o] / max(around.mean(), 1e-6)))
    # Warble: on held notes (the strongest pitch staying within half a
    # semitone for 200 ms or more), how far its pitch wobbles, in cents.
    C = np.abs(librosa.cqt(mono22, sr=sr, hop_length=512, fmin=librosa.note_to_hz("C3"), n_bins=60 * 4, bins_per_octave=60))
    idx = C.argmax(axis=0)
    mag = C.max(axis=0)
    cents = []
    for f in range(C.shape[1]):
        i = idx[f]
        if 0 < i < C.shape[0] - 1:
            a_, b_, c_ = np.log(C[i - 1:i + 2, f] + 1e-9)
            d = 0.5 * (a_ - c_) / (a_ - 2 * b_ + c_) if (a_ - 2 * b_ + c_) != 0 else 0.0
            cents.append((i + d) * 20.0)
        else:
            cents.append(float(i) * 20.0)
    cents = np.array(cents)
    strong = mag > np.percentile(mag, 50)
    wob, run = [], []
    min_run = int(0.2 * sr / 512)
    for f in range(len(cents)):
        if strong[f] and run and abs(cents[f] - cents[run[-1]]) < 50:
            run.append(f)
        else:
            if len(run) >= min_run:
                seg = cents[run]
                if len(seg) > 8:
                    resid = seg - np.convolve(seg, np.ones(5) / 5, mode="same")
                    wob.append(float(resid[2:-2].std()))
            run = [f] if strong[f] else []
    return {
        "clipped": clipped_runs,
        "noiseFloor": round(floor, 1),
        "attack": round(float(np.median(sharp)), 1) if sharp else None,
        "warble": round(float(np.median(wob)), 1) if wob else None,
    }


# ---------------------------------------------------------------- the score

def measure(path: str, peak: float | None = None) -> dict:
    import librosa
    import pyloudnorm as pyln
    y = load(path)
    meter = pyln.Meter(SR)
    with np.errstate(divide="ignore"):
        integrated = float(meter.integrated_loudness(y.T))
    times, st = short_term(meter, y)
    tp = true_peak(y)
    mono = y.mean(axis=0)
    rms = math.sqrt(float((mono ** 2).mean()))
    crest = 20 * math.log10(max(float(np.abs(y).max()), 1e-9) / max(rms, 1e-9))
    mono22 = librosa.resample(mono.astype(np.float32), orig_sr=SR, target_sr=22050)
    tempo, beats = librosa.beat.beat_track(y=mono22, sr=22050, hop_length=512)
    tempo = float(np.atleast_1d(tempo)[0])
    beat_t = librosa.frames_to_time(beats, sr=22050, hop_length=512)
    ibi = np.diff(beat_t)[1:-1]
    steady = float(np.std(ibi) / np.mean(ibi)) if len(ibi) > 4 else None
    harm = harmony(mono22, 22050, beats)
    phase = harm.get("barPhase", 0) or 0
    struct = structure(mono22, 22050, beats, phase, times, st)
    path_ = harm.pop("_path", None)
    # Per section: key and chord timing inside it too.
    for s in struct["sections"]:
        if path_ is None:
            break
        inside = [i for i, t in enumerate(beat_t[: len(path_)]) if s["start"] <= t < s["end"]]
        ch = [i for i in inside[1:] if path_[i] != path_[i - 1]]
        s["chordChanges"] = len(ch)
        s["changesOnBar"] = round(sum(1 for i in ch if i % 4 == phase) / len(ch), 2) if ch else None
    bands = band_levels(mono)
    return {
        "file": os.path.basename(path),
        "seconds": round(y.shape[1] / SR, 2),
        "loudness": {"integrated": round(integrated, 1), "range": round(loudness_range(st), 1),
                     "truePeak": round(tp, 1), "plr": round(tp - integrated, 1)},
        "punch": {"crest": round(crest, 1), **drop(y, meter, peak)},
        "bands": bands,
        "width": width(y, meter),
        "harmony": harm,
        "structure": struct,
        "tempo": {"bpm": round(tempo, 1), "beatSpread": round(steady, 3) if steady is not None else None},
        "artefacts": artefacts(y, mono22, 22050, integrated),
    }


# Every line the score judges: (group, key, label, unit, side). Each is judged
# against the reference music's range; bands by their distance from its curve.
# side: "both" (too much and too little are both wrong), "low" (only too much
# is wrong: under the reference range is better), "high" (only too little).
LINES = [
    ("loudness", "integrated", "Integrated loudness", "LUFS", "both"),
    ("loudness", "range", "Loudness range", "LU", "both"),
    ("loudness", "truePeak", "True peak", "dBTP", "low"),
    ("punch", "crest", "Crest factor", "dB", "both"),
    ("punch", "rise", "Biggest rise", "dB", "high"),
    ("punch", "loudestGap", "Loudest moment over the rise", "dB", "low"),
    ("tonal", "distance", "Tonal balance off the reference curve", "dB", "low"),
    ("width", "sideToMid", "Side against mid", "dB", "both"),
    ("width", "monoLoss", "Mono sum loses", "dB", "high"),
    ("width", "lowSideToMid", "Side under 150 Hz", "dB", "low"),
    ("harmony", "keyStrength", "Key strength", "", "high"),
    ("harmony", "keySteady", "Key holds (share of 4 bar spans)", "", "high"),
    ("harmony", "changesOnBar", "Chord changes on the bar line", "", "high"),
    ("harmony", "repeats", "Progression repeats (over chance)", "", "high"),
    ("structure", "onBar", "Section changes on the bar line", "", "high"),
    ("structure", "wander", "Level wander inside a section", "LU", "low"),
    ("tempo", "beatSpread", "Beat spread", "", "low"),
    ("artefacts", "clipped", "Clipped samples", "", "low"),
    ("artefacts", "noiseFloor", "Noise floor under the loudness", "dB", "low"),
    ("artefacts", "attack", "Transient sharpness", "dB", "high"),
    ("artefacts", "warble", "Warble on held notes", "cents", "low"),
]

# Lines held to a delivery standard rather than the reference music's spread:
# the references are YouTube encodes of loud masters, whose peaks and clipped
# samples are the codec's and the loudness war's, not a target. The standard
# for online video and ads: true peak at or under -1 dBTP, no clipping.
STANDARDS = {
    ("loudness", "truePeak"): (-99.0, -1.0),
    ("artefacts", "clipped"): (0, 0),
}
# The reference range of a line is its 10th to 90th percentile over every
# reference measurement, so one odd cue does not make a line meaningless.
SPREAD = (10, 90)


def value(m: dict, group: str, key: str, curve: dict | None):
    if group == "tonal":
        if not curve:
            return None
        diffs = [m["bands"][b] - curve[b] for b in curve]
        return round(math.sqrt(float(np.mean(np.square(diffs)))), 1)
    return m.get(group, {}).get(key)


def excerpt(path: str, start_frac: float, seconds: float, tmp: str) -> str | None:
    """A cut of `seconds` from `start_frac` of the way in, the length of a
    generated track, so length-sensitive lines compare like with like."""
    import soundfile as sf
    info = sf.info(path)
    if info.duration < seconds + 5:
        return None
    start = int(start_frac * (info.duration - seconds) * info.samplerate)
    y, sr = sf.read(path, start=start, frames=int(seconds * info.samplerate))
    out = os.path.join(tmp, f"{os.path.basename(path)[:-4]}-{int(seconds)}s.wav")
    sf.write(out, y, sr)
    return out


def calibrate(files: list[str], out: str) -> dict:
    import tempfile
    tmp = tempfile.mkdtemp(prefix="music-score-")
    cuts = []
    for f in files:
        cuts.append(f)
        for secs in (15.0, 30.0, 60.0):
            c = excerpt(f, 0.3, secs, tmp)
            if c:
                cuts.append(c)
    ms = [measure(f) for f in cuts]
    curve = {b: round(float(np.median([m["bands"][b] for m in ms])), 1) for b, _, _ in BANDS}
    ranges = {}
    for g, k, label, unit, side in LINES:
        vals = [value(m, g, k, curve) for m in ms]
        vals = [v for v in vals if v is not None]
        if not vals:
            continue
        lo, hi = float(np.percentile(vals, SPREAD[0])), float(np.percentile(vals, SPREAD[1]))
        if (g, k) in STANDARDS:
            lo, hi = STANDARDS[(g, k)]
        ranges[f"{g}.{k}"] = {"label": label, "unit": unit, "side": side, "min": round(lo, 3), "max": round(hi, 3),
                              "median": round(float(np.median(vals)), 3)}
    ref = {"made": "Scripts/music-score/score.sh calibrate", "tracks": [m["file"] for m in ms],
           "curve": curve, "ranges": ranges, "measured": ms}
    with open(out, "w") as f:
        json.dump(ref, f, indent=1)
    return ref


# A take arranged to an energy plan (made.json "plan": a quiet open, a build,
# the lift on the cue) has its level shaped on purpose, the way the reel's
# picture asks: these lines read real cues' level, not a plan's, so a planned
# take is not judged on them (decided by music-for-a-product-reel-builds-a-
# quiet-open-a-r, 2026-11-30: quietest 3 s 10 dB under the loudest, the
# breakdown 6 dB under the hit). The plan's own checks (shape.report) judge it.
PLANNED_LINES = {"loudness.range", "structure.wander"}


def judge(m: dict, ref: dict) -> list[dict]:
    lines = []
    for g, k, label, unit, side in LINES:
        r = ref["ranges"].get(f"{g}.{k}")
        v = value(m, g, k, ref["curve"])
        if r is None:
            continue
        if m.get("planned") and f"{g}.{k}" in PLANNED_LINES:
            lines.append({"line": f"{g}.{k}", "label": label, "unit": unit, "side": side, "value": v,
                          "min": r["min"], "max": r["max"], "inside": None, "planned": True})
            continue
        if v is None and k in ("onBar", "changesOnBar", "repeats", "keySteady", "beatSpread") and not m["structure"].get("pulse", True):
            lines.append({"line": f"{g}.{k}", "label": label, "unit": unit, "side": side, "value": None,
                          "min": r["min"], "max": r["max"], "inside": None})
            continue
        if v is None:
            ok = False
        elif side == "low":
            ok = v <= r["max"]
        elif side == "high":
            ok = v >= r["min"]
        else:
            ok = r["min"] <= v <= r["max"]
        lines.append({"line": f"{g}.{k}", "label": label, "unit": unit, "side": side, "value": v, "min": r["min"], "max": r["max"], "inside": bool(ok)})
    return lines


def print_report(m: dict, ref: dict | None) -> None:
    print(f"\n{m['file']}  {m['seconds']} s  key {m['harmony']['key']}  {m['tempo']['bpm']} BPM")
    if ref:
        lines = judge(m, ref)
        inside = sum(1 for l in lines if l["inside"])
        na = sum(1 for l in lines if l["inside"] is None)
        planned = sum(1 for l in lines if l.get("planned"))
        why = ", ".join(x for x in ((f"{na - planned} no beat" if na - planned else ""),
                                     (f"{planned} planned shape" if planned else "")) if x)
        print(f"  inside the reference range on {inside} of {len(lines) - na} lines" + (f" (n/a: {why})" if na else ""))
        for l in lines:
            mark = "  " if l["inside"] else ("pl" if l.get("planned") else "na" if l["inside"] is None else "!!")
            rng = {"low": f"at most {l['max']}", "high": f"at least {l['min']}"}.get(l.get("side"), f"{l['min']} to {l['max']}")
            print(f"  {mark} {l['label']:<42} {str(l['value']):>8} {l['unit']:<5}  ref {rng}")
    print("  bands (dB against the whole): " + "  ".join(f"{b} {m['bands'][b]}" for b, _, _ in BANDS))
    print("  sections: " + "  ".join(f"{s['label']} {s['start']}-{s['end']}s {s['loudness']} LUFS" for s in m["structure"]["sections"]))


def files_from(args: list[str]) -> list[str]:
    out = []
    for a in args:
        if os.path.isdir(a):
            out += sorted(glob.glob(os.path.join(a, "*.wav")))
        else:
            out.append(a)
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["measure", "calibrate", "report", "rejudge"])
    ap.add_argument("files", nargs="+")
    ap.add_argument("--peak", type=float)
    ap.add_argument("--json")
    ap.add_argument("--reference", default=REFERENCE)
    ap.add_argument("--prompts", help="a prompts.json: each file named for a prompt id is judged at that prompt's peak")
    ap.add_argument("--made", help="a made.json (make-set.py): a take whose entry carries a plan is judged as planned "
                                   "(PLANNED_LINES n/a); by default the made.json beside the files, if there is one")
    a = ap.parse_args()
    if a.command == "rejudge":
        # Judge measurements already taken (a --json file) against the
        # current reference, without measuring again.
        ref = json.load(open(a.reference))
        for f in a.files:
            results = json.load(open(f))
            for m in results:
                m["judged"] = judge(m, ref)
                m["inside"] = sum(1 for l in m["judged"] if l["inside"])
                m["lines"] = sum(1 for l in m["judged"] if l["inside"] is not None)
                print_report(m, ref)
            json.dump(results, open(f, "w"), indent=1)
        return
    files = files_from(a.files)
    if a.command == "calibrate":
        ref = calibrate(files, a.reference)
        for m in ref["measured"]:
            print_report(m, ref)
        print("\ncurve:", ref["curve"])
        return
    ref = json.load(open(a.reference)) if a.command == "report" and os.path.exists(a.reference) else None
    results = []
    asked = {}
    if a.prompts:
        asked = {p["id"]: p.get("peak") for p in json.load(open(a.prompts))}
    made = a.made
    if made is None and files and os.path.exists(os.path.join(os.path.dirname(files[0]), "made.json")):
        made = os.path.join(os.path.dirname(files[0]), "made.json")
    planned = {t["id"] for t in json.load(open(made)) if t.get("plan")} if made else set()
    for f in files:
        m = measure(f, asked.get(os.path.basename(f)[:-4], a.peak))
        m["planned"] = os.path.basename(f)[:-4] in planned
        if ref:
            m["judged"] = judge(m, ref)
            m["inside"] = sum(1 for l in m["judged"] if l["inside"])
            m["lines"] = sum(1 for l in m["judged"] if l["inside"] is not None)
        results.append(m)
        print_report(m, ref)
    if a.json:
        with open(a.json, "w") as out:
            json.dump(results, out, indent=1)


if __name__ == "__main__":
    main()
