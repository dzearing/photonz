"""Whether a take holds together as one song, cheap enough to judge every
take Make Music generates (numpy only, so it ships in the app's music
tools beside master.py).

The user, 2026-11-29, on a trance take: "fundamentally changes everything at
45 s in ... totally different song", and on the epic take they liked: "its
coherent and doesn't have weird key changes". The measuring score
(Scripts/music-score/coherence.py, librosa) found that the key of each 5 s
window, a relative major and minor counted as one, ranks takes the way the
user hears them. This is the same check from a plain FFT chroma:

* key: the main key is the key (Krumhansl profiles, a relative major and
  minor as one) the whole take fits best; at least KEY_FIT_SHARE of the 5 s
  windows fit it at KEY_FIT or better, no MOVE_RUN windows in a row fit one
  other key better by MOVE_MARGIN (a modulation, a half step lift), and the
  last two windows do not both fit it under END_FIT (a drift under an end
  card). Until 2026-11-30 it asked that 80% of windows READ as the main
  key, which counts a window on the IV chord as another key: 40 of 52 cuts
  of real production cues failed that, and ranking by it rewarded takes
  whose chords barely move. The bars are set on the same 52 cuts (see
  KEY_FIT): none of them moves key.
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
import re

import numpy as np

SR = 44_100
WINDOW = 5.0
# This plain chroma fits keys more readily than the measuring check's CQT
# chroma, so its bars are its own, set on the same 52 real cuts: a window
# fits at KEY_FIT (there the real cuts' fit share has its 10th percentile at
# 0.67 and median 0.88; the take the user liked 0.92, the one they heard
# wander 0.44), and a take needs KEY_FIT_SHARE.
KEY_FIT = 0.6
KEY_FIT_SHARE = 0.5
END_FIT = 0.3
MOVE_MARGIN = 0.3
MOVE_RUN = 3
# The fit share at which a take earns the whole ranking bonus: anything over
# it is a key held (a progression of four chords a bar each, C F G C, fits
# 0.75), so a take never ranks higher for chords that move less.
FULL_FIT = 0.75
UNCLEAR_FIT = 0.35
# Key clarity: how well the whole take's chroma fits its main key family.
# Real production cues (26 sizzle cues, whole and cut to 15, 30 and 60 s, 104
# measurements, this chroma) fit at 0.76 or better nine times in ten (median
# 0.83). A take under that ranks UNCLEAR_KEY lower: on 2026-12-01 the three
# fixed-set takes the measuring score failed on key strength (dark epic,
# dubstep, electronic) were the ranked-first takes at 0.70 to 0.75, each with
# a take beside it at 0.78 to 0.82 (Spearman 0.63 against the measuring
# score's key strength over their 15 takes). A cut, not a scale, so the
# ranking never favours chords that move less once a key is clear.
KEY_CLEAR = 0.76
UNCLEAR_KEY = 10.0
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


def family_fit(c: np.ndarray, fam: int) -> float:
    """How well a chroma fits a key family: the better of its major (tonic
    `fam`) and its relative minor."""
    cc = c - c.mean()
    if cc.std() == 0:
        return 0.0
    return max(float(np.corrcoef(cc, np.roll(MAJOR - MAJOR.mean(), fam))[0, 1]),
               float(np.corrcoef(cc, np.roll(MINOR - MINOR.mean(), (fam + 9) % 12))[0, 1]))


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
    main = max(range(12), key=lambda f: family_fit(ch.sum(axis=1), f)) if ch.shape[1] else 0
    clarity = family_fit(ch.sum(axis=1), main) if ch.shape[1] else 0.0
    share = clear.count(main) / len(clear) if clear else 1.0
    fits = [family_fit(c, main) for c in sums]
    key_fit = sum(f >= KEY_FIT for f in fits) / len(fits) if fits else 1.0
    end_in_key = len(fits) < 2 or max(fits[-2:]) >= END_FIT
    moved = _moved(sums, main, fits)
    # Major or the relative minor, from the windows that fit the main key.
    inside = [c for c, f in zip(sums, fits) if f >= KEY_FIT] or sums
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
    one = (key_fit >= KEY_FIT_SHARE and not moved and end_in_key and opening <= OPENING_SILENCE
           and dropout <= 0.5 and not gaps)
    return {"mainKey": name, "mode": mode, "keyFit": round(key_fit, 2), "keyClarity": round(clarity, 2), "moved": bool(moved),
            "keyShare": round(share, 2), "windows": len(clear),
            "endInKey": bool(end_in_key), "openingSilence": round(opening, 2), "dropout": round(dropout, 2),
            "holes": gaps, "oneSong": bool(one)}


def _moved(sums: list[np.ndarray], main: int, fits: list[float]) -> bool:
    """MOVE_RUN windows in a row that one other key fits better than the
    main key by MOVE_MARGIN: the music changed key. A lone window on another
    chord never does it."""
    run, prev = 0, None
    for c, fm in zip(sums, fits):
        best = max((f for f in range(12) if f != main), key=lambda f: family_fit(c, f))
        other = best if family_fit(c, best) - fm >= MOVE_MARGIN else None
        run = run + 1 if other is not None and other == prev else (1 if other is not None else 0)
        prev = other
        if run >= MOVE_RUN:
            return True
    return False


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


# What a take in the other mode from the one its words ask for loses: as much
# as a key held earns, so it ranks as if it held no key at all, but still over
# a take with a hole or a silent opening. The user graded every take of the
# five reel lab 2 ads that reads minor 1 of 5 ("every single onedrive take
# you have made has SAD music!"), and every one that reads major 2 to 5,
# while the full score put both kinds inside the real cues' range alike
# (2026-11-30, queue/audits/2026-11-30-music-under-the-ads.json).
WRONG_MODE = 12.0
_MAJOR_WORDS = re.compile(r"\bmajor (key|mode|scale)\b|\bin (a )?major\b")
_MINOR_WORDS = re.compile(r"\bminor (key|mode|scale)\b|\bin (a )?minor\b")


def asked_mode(words: str) -> str | None:
    """The mode the words ask for ("major key", "in a minor key"), or None
    when they ask for neither or both."""
    w = (words or "").lower()
    major, minor = bool(_MAJOR_WORDS.search(w)), bool(_MINOR_WORDS.search(w))
    if major == minor:
        return None
    return "major" if major else "minor"


def rank_bonus(c: dict, asked: str | None = None) -> float:
    """What a take's coherence adds to compose's ranking: up to 12 for a
    key held (its windows fitting the main key, full marks from FULL_FIT up,
    so chords that move cost nothing), less 6 for a change of key, less 20
    for a silent opening or a dropout, which a person hears at once, and
    the same for a hole where a passage was joined on: a take with one never
    ranks over a take without. Less UNCLEAR_KEY for a whole take that fits
    its key less clearly than nine real cues in ten (KEY_CLEAR). With `asked` (asked_mode of the words), a take
    whose main key reads in the other mode loses WRONG_MODE."""
    b = 12.0 * min(1.0, c.get("keyFit", c.get("keyShare", 0.0)) / FULL_FIT)
    if asked and c.get("mode") and c["mode"] != asked:
        b -= WRONG_MODE
    if c.get("moved"):
        # A take that changes key blurs its whole chroma by doing so: the
        # change is what it loses for, not the blur as well.
        b -= 6.0
    elif c.get("keyClarity", 1.0) < KEY_CLEAR:
        b -= UNCLEAR_KEY
    if c["openingSilence"] > OPENING_SILENCE or c["dropout"] > 0.5 or c.get("holes"):
        b -= 20.0
    if not c["endInKey"]:
        b -= 3.0
    return b
