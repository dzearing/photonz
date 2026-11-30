"""Whether a take holds together as one song, cheap enough to judge every
take Make Music generates (numpy only, so it ships in the app's music
tools beside master.py).

The user, 2026-11-29, on a trance take: "fundamentally changes everything at
45 s in ... totally different song", and on the epic take they liked: "its
coherent and doesn't have weird key changes". The measuring score
(Scripts/music-score/coherence.py, librosa) found that the key of each 5 s
window, a relative major and minor counted as one, ranks takes the way the
user hears them. This is the same check from a plain FFT chroma:

* key: the main key's share of the 5 s windows that fit a key at all
  (Krumhansl profiles), at least KEY_SHARE, and the last two windows not
  both out of it (a half step up under an end card).
* opening: no more than a second under -40 dB (RMS, 0.5 s) at the start, and
  no second under it between there and the last 2 s (a dropout).
* holes: no lone tenth of a second 12 dB under the music round it, the mark
  of a join where one passage fades and another starts.

`oneSong` is all of those. Against the measuring check on 30 real takes
(13 sizzle generations, the two takes the user judged, 15 reel lab ads) this
plain chroma's key share agrees on pass or fail for 22 and correlates 0.75,
and it reads the take the user liked at 0.67 against 0.33 for the one they
disliked: good enough to rank takes, not to stand alone as a gate at 0.8.
So compose ranks by it (`rank_bonus`), and the measuring check is the gate
for eval sets, the Listen page and the reel lab.
"""
from __future__ import annotations

import math

import numpy as np

SR = 44_100
WINDOW = 5.0
KEY_SHARE = 0.8
UNCLEAR_FIT = 0.35
SILENT_DB = -40.0
OPENING_SILENCE = 1.0
# A hole: a tenth of a second more than HOLE_DB under the two seconds round
# it, with no other dip within HOLE_ALONE s (staccato music dips all the
# time; a join dips once). The user, 2026-11-29, on a take that "fades out at
# 29.3 s and a new song pops in at 30.0 s": 0.1 s at -31.5 dB in music at
# -14, where the drop was joined on.
HOLE_DB = 12.0
HOLE_ALONE = 3.0

MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
NOTES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

FFT = 8192
HOP = 4096
PEAK_OVER = 3.0
# From A2: below it a semitone is narrower than an FFT bin. Bass notes still
# count through their harmonics.
LOW_HZ, HIGH_HZ = 110.0, 2100.0


def _mono(y: np.ndarray) -> np.ndarray:
    y = np.asarray(y, dtype=np.float64)
    if y.ndim == 2:
        # (frames, channels) as compose holds it, or (channels, frames).
        y = y.mean(axis=1) if y.shape[1] <= 2 else y.mean(axis=0)
    return y


_PITCH_MAP: tuple[np.ndarray, np.ndarray] | None = None


def _pitch_map() -> tuple[np.ndarray, np.ndarray]:
    """A semitones x bins matrix that sums the bins of each semitone, and
    the pitch class of each semitone."""
    global _PITCH_MAP
    if _PITCH_MAP is None:
        f = np.fft.rfftfreq(FFT, 1 / SR)
        midi = np.full(len(f), -1)
        ok = (f >= LOW_HZ * 2 ** (-1 / 24)) & (f <= HIGH_HZ)
        midi[ok] = np.round(69 + 12 * np.log2(f[ok] / 440.0)).astype(int)
        notes = np.unique(midi[ok])
        m = np.zeros((len(notes), len(f)))
        for i, n in enumerate(notes):
            bins = midi == n
            m[i, bins] = 1.0
        _PITCH_MAP = (m, notes % 12)
    return _PITCH_MAP


def chroma(mono: np.ndarray) -> np.ndarray:
    """A 12 x frames chroma, one frame every HOP samples, from spectral
    peaks only: a bin counts when it stands over its neighbours and over
    three times the mean of the 33 bins around it, so drums and noise,
    which are broad, give the key nothing. Each frame counts by its harmony,
    not its loudness."""
    n = (len(mono) - FFT) // HOP + 1
    if n < 1:
        return np.zeros((12, 0))
    win = np.hanning(FFT)
    idx = np.arange(FFT)[None, :] + HOP * np.arange(n)[:, None]
    spec = np.abs(np.fft.rfft(mono[idx] * win, axis=1))
    c = np.cumsum(np.pad(spec, ((0, 0), (17, 16)), mode="edge"), axis=1)
    local = (c[:, 33:] - c[:, :-33]) / 33
    peak = (spec > np.roll(spec, 1, axis=1)) & (spec >= np.roll(spec, -1, axis=1)) & (spec > PEAK_OVER * local)
    spec = np.where(peak, spec, 0.0)
    m, pcs = _pitch_map()
    semis = m @ spec.T
    out = np.zeros((12, n))
    for pc in range(12):
        out[pc] = semis[pcs == pc].sum(axis=0)
    return out / (out.sum(axis=0, keepdims=True) + 1e-12)


def key_of(c: np.ndarray) -> tuple[int, str, float]:
    best = (-2.0, 0, "major")
    cc = c - c.mean()
    if cc.std() == 0:
        return 0, "major", 0.0
    for mode, prof in (("major", MAJOR), ("minor", MINOR)):
        p = prof - prof.mean()
        for k in range(12):
            r = float(np.corrcoef(cc, np.roll(p, k))[0, 1])
            if r > best[0]:
                best = (r, k, mode)
    return best[1], best[2], best[0]


def _family(k: int, mode: str) -> int:
    return k if mode == "major" else (k + 3) % 12


def measure(y: np.ndarray) -> dict:
    mono = _mono(y)
    dur = len(mono) / SR
    ch = chroma(mono)
    fps = SR / HOP
    fams: list[int | None] = []
    sums = []
    for s in np.arange(0, dur - WINDOW / 2, WINDOW):
        a, b = int(s * fps), int(min(s + WINDOW, dur) * fps)
        if b - a < fps * WINDOW / 2:
            continue
        c = ch[:, a:b].sum(axis=1)
        k, mode, r = key_of(c)
        fams.append(_family(k, mode) if r >= UNCLEAR_FIT else None)
        sums.append(c)
    clear = [f for f in fams if f is not None]
    main = max(set(clear), key=clear.count) if clear else 0
    share = clear.count(main) / len(clear) if clear else 1.0
    tail = [f for f in fams[-2:] if f is not None]
    end_in_key = len(tail) < 2 or main in tail
    # Major or the relative minor, from every window in the main key.
    inside = [sums[i] for i, f in enumerate(fams) if f == main]
    mode = "major"
    if inside:
        c = np.sum(inside, axis=0)
        cc = c - c.mean()
        r_major = float(np.corrcoef(cc, np.roll(MAJOR - MAJOR.mean(), main))[0, 1])
        r_minor = float(np.corrcoef(cc, np.roll(MINOR - MINOR.mean(), (main + 9) % 12))[0, 1])
        mode = "major" if r_major >= r_minor else "minor"
    name = f"{NOTES[main]} major" if mode == "major" else f"{NOTES[(main + 9) % 12]} minor"
    # Silence: half second RMS every quarter second.
    step, win = SR // 4, SR // 2
    levels = []
    for i in range(0, max(1, len(mono) - win + 1), step):
        seg = mono[i:i + win]
        levels.append(20 * math.log10(max(math.sqrt(float((seg ** 2).mean())), 1e-9)))
    lv = np.array(levels)
    quiet = lv < SILENT_DB
    lead = 0
    while lead < len(quiet) and quiet[lead]:
        lead += 1
    opening = lead * 0.25 + (0.25 if lead else 0.0)
    times = np.arange(len(lv)) * 0.25 + 0.25
    body = (times > opening + 0.5) & (times < dur - 2.0)
    dropout = float((quiet & body).sum() * 0.25)
    gaps = holes(mono)
    one = share >= KEY_SHARE and end_in_key and opening <= OPENING_SILENCE and dropout <= 0.5 and not gaps
    return {"mainKey": name, "mode": mode, "keyShare": round(share, 2), "windows": len(clear),
            "endInKey": bool(end_in_key), "openingSilence": round(opening, 2), "dropout": round(dropout, 2),
            "holes": gaps, "oneSong": bool(one)}


def holes(mono: np.ndarray) -> list[float]:
    """Times of lone holes (see HOLE_DB), skipping the first second and the
    last two."""
    step = SR // 10
    n = len(mono) // step
    if n < 40:
        return []
    seg = mono[: n * step].reshape(n, step)
    lv = 10 * np.log10(np.maximum((seg ** 2).mean(axis=1), 1e-18))
    dips = []
    for i in range(10, n - 20):
        ctx = float(np.median(np.r_[lv[max(0, i - 10):i - 1], lv[i + 2:i + 11]]))
        if ctx > SILENT_DB and lv[i] < ctx - HOLE_DB:
            dips.append(i / 10)
    # One dip that runs over several tenths is one hole.
    merged: list[float] = []
    for t in dips:
        if not merged or t - merged[-1] > 0.35:
            merged.append(t)
    return [round(t, 1) for t in merged
            if not any(0.35 < abs(t - u) <= HOLE_ALONE for u in merged)]


def rank_bonus(c: dict) -> float:
    """What a take's coherence adds to compose's ranking: up to 12 for a
    key held throughout (6 between a take holding its key in every window
    and one holding it in half), less 20 for a silent opening or a dropout,
    which a person hears at once, and the same for a hole where a passage
    was joined on: a take with one never ranks over a take without."""
    b = 12.0 * c["keyShare"]
    if c["openingSilence"] > OPENING_SILENCE or c["dropout"] > 0.5 or c.get("holes"):
        b -= 20.0
    if not c["endInKey"]:
        b -= 3.0
    return b
