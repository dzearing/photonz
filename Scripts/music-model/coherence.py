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
            "holes": gaps, "oneSong": bool(one),
            "offPitch": round(off_pitch(mono), 3), "majorChords": round(major_chords(mono), 3)}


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


# A beat that trips. The user, 2026-11-30, on a trance take: an extra beat
# around 13 s. What was there: the hats stop, and in the drop out three low
# hits play evenly spaced (13.28, 13.51, 13.72 s at 136.8 BPM) on the e and
# the a, a fifth of a beat off the eighth grid, with nothing on the grid
# between them; the drums come back on the grid they left. With nothing
# else keeping time the ear takes the fill for the beat, so the return
# lands like an extra beat. Real syncopation plays with something on the
# grid round it, and a real fill alone plays on the grid.
#
# `stumbles` finds that: STUMBLE_RUN or more hits in one band, each at least
# STRONG_HIT of the band's typical hit, evenly spaced (0.4 to 1.1 beats
# apart, within a fifth), each OFF_GRID or more off the eighth grid (nearer
# a sixteenth off than the grid), with no hit in any band within ON_GRID of
# the grid between the first and the last at half the weakest one's
# strength, the onsets at the fill DOMINANT times those on the grid over
# its span, where the music on both sides sits clearly on one eighth grid
# (the grid it left is the grid it comes back on; see _joint_grid).
#
# Calibrated 2026-12-01 (generated-music-never-stumbles-a-beat-and-never)
# on the trance take, 26 real sizzle cues, 31 brand ad tracks and 121
# generated takes. It fires on the trance at 13.28 s (strength 0.99,
# dominant 6.2, grid 2.2, 0.21 beat off), at any tempo from 134 to 141 BPM
# (it plays at 136.8, asked 138); on 2 of the 26 real cues (7.88 s of one
# and 126.93 s of another, the same shape by every number here, so a take
# that trips ranks down rather than out); on none of the brand tracks; and
# on the fixed seed fun take at 4.23 s (a hit 2.9 times its band's typical
# one a quarter beat off the eighths, which resume on their old grid at
# 5.11 s). Every setting a step either side (STRONG_HIT 0.8 to 0.9,
# DOMINANT 2.5 to 4, CLEAR_GRID 1.5 to 2) fires on at most 3 real cues.
# A first try that counted hits off the grid alone fired on 19 of 26.
STUMBLE_RUN = 3
# What a take whose beat trips loses in compose's ranking: as much as a key
# held earns, so any take that keeps its beat ranks over it, but less than a
# hole or a silent opening, which a person hears as two songs.
STUMBLE = 12.0
OFF_GRID = 0.18
# A hit of the fill is at least this strong against its band's median onset.
STRONG_HIT = 0.8
# The fill is what plays: over its span, the onsets at its hits are at
# least DOMINANT times those on the eighth grid (the trance fill: 6.0).
DOMINANT = 3.0
ON_GRID = 0.1
STUMBLE_BANDS = ((30.0, 150.0), (150.0, 2000.0), (4000.0, 10000.0))
# The music on each side of a fill is read over SIDE_BEATS beats, and keeps
# one grid when a single eighth grid, its tempo within TEMPO_PLAY of the
# take's, stands CLEAR_GRID over the average phase on both sides.
SIDE_BEATS = 4.0
TEMPO_PLAY = 0.03
CLEAR_GRID = 1.5
_OSR = 22050
_OFRAME = 2048
_OHOP = 128
_MELS = 128


def _mel_points() -> np.ndarray:
    """The edges of librosa's default 128 mel bands (slaney scale) from 0 to
    11.025 kHz: band i runs from point i to point i + 2, centred on i + 1."""
    def mel(f):
        f = np.asarray(f, dtype=np.float64)
        return np.where(f < 1000.0, f * 3.0 / 200.0, 15.0 + np.log(np.maximum(f, 1e-9) / 1000.0) / (np.log(6.4) / 27.0))

    def hz(m):
        m = np.asarray(m, dtype=np.float64)
        return np.where(m < 15.0, m * 200.0 / 3.0, 1000.0 * np.exp((m - 15.0) * np.log(6.4) / 27.0))

    return hz(np.linspace(mel(0.0), mel(_OSR / 2), _MELS + 2))


def _mel_centres() -> np.ndarray:
    return _mel_points()[1:-1]


def _mel_bank() -> np.ndarray:
    """librosa's default mel filters (slaney scale and norm) for a 2048
    point frame at 22.05 kHz, 128 bands from 0 to 11.025 kHz."""
    fft = np.fft.rfftfreq(_OFRAME, 1.0 / _OSR)
    pts = _mel_points()
    gaps = np.diff(pts)
    ramps = pts[:, None] - fft[None, :]
    bank = np.maximum(0.0, np.minimum(-ramps[:-2] / gaps[:-1, None], ramps[2:] / gaps[1:, None]))
    return (bank * (2.0 / (pts[2:] - pts[:-2]))[:, None]).astype(np.float32)


def _peaks(env: np.ndarray) -> list[int]:
    """librosa's onset_detect peak picking at hop 128: a frame that is the
    most of the 30 ms before it, 0.07 over the mean of the 100 ms round it
    (on the envelope scaled 0 to 1), and over 30 ms after the last one."""
    e = env - env.min()
    if e.max() <= 0:
        return []
    e = e / e.max()
    pre_max = wait = int(0.03 * _OSR // _OHOP)
    pre_avg = int(0.1 * _OSR // _OHOP)
    post_avg = pre_avg + 1
    c = np.concatenate([[0.0], np.cumsum(e, dtype=np.float64)])
    out, last = [], -np.inf
    for i in range(len(e)):
        if e[i] < e[max(0, i - pre_max):i + 1].max():
            continue
        a0, b0 = max(0, i - pre_avg), min(len(e), i + post_avg)
        if e[i] < (c[b0] - c[a0]) / (b0 - a0) + 0.07 or i <= last + wait:
            continue
        out.append(i)
        last = i
    return out


def _band_onsets(mono: np.ndarray) -> tuple[np.ndarray, list[list[tuple[float, float]]]]:
    """Each band's onset strength summed over the bands (a frame every
    5.8 ms), and each band's onsets as (time, strength over the band's
    median onset). One mel spectrogram of the whole mix in decibels (80 dB
    floor under its loudest, as librosa reads it); a band's strength is
    the rise from the frame before averaged over the mel bands inside it,
    frame k answering for the window that ends at k * hop, and its onsets
    are picked the way librosa's onset_detect picks them.

    Until 2026-12-01 the measuring prototype band passed the mix and
    averaged all 128 mel bands: in the low band about 120 of them are the
    filter's stop band near the floor, so the strengths measured leakage
    (a numpy port with a filter 0.997 alike read the fill's middle hit at
    half of librosa's)."""
    x = mono[: len(mono) // 2 * 2].reshape(-1, 2).mean(axis=1).astype(np.float32)  # 22.05 kHz
    if len(x) < _OFRAME * 2:
        return np.zeros(0), [[] for _ in STUMBLE_BANDS]
    bank = _mel_bank()
    pad = np.pad(x, _OFRAME // 2, mode="reflect")
    n = 1 + (len(pad) - _OFRAME) // _OHOP
    window = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(_OFRAME) / _OFRAME)).astype(np.float32)
    mels = np.zeros((n, _MELS), dtype=np.float32)
    for a in range(0, n, 2048):
        b = min(n, a + 2048)
        idx = np.arange(a, b)[:, None] * _OHOP + np.arange(_OFRAME)[None, :]
        power = np.abs(np.fft.rfft(pad[idx] * window, axis=1)) ** 2
        mels[a:b] = power.astype(np.float32) @ bank.T
    db = 10.0 * np.log10(np.maximum(mels, 1e-10))
    db = np.maximum(db, db.max() - 80.0)
    rise = np.maximum(0.0, db[1:] - db[:-1])
    lead = np.zeros(1 + _OFRAME // (2 * _OHOP), dtype=np.float32)
    centres = _mel_centres()
    fps = _OSR / _OHOP
    total = np.zeros(n, dtype=np.float32)
    bands = []
    for lo, hi in STUMBLE_BANDS:
        inside = (centres >= lo) & (centres < hi)
        env = np.concatenate([lead, rise[:, inside].mean(axis=1)])[:n]
        total += env
        picks = _peaks(env)
        if not picks:
            bands.append([])
            continue
        st = env[picks]
        med = float(np.median(st)) or 1.0
        bands.append([(i / fps, float(v) / med) for i, v in zip(picks, st)])
    return total, bands


def _joint_grid(env: np.ndarray, a: float, z: float, beat: float) -> tuple[float, float, float] | None:
    """The one eighth grid the music on both sides of a fill from `a` to `z`
    sits on: SIDE_BEATS beats before it and after it, the eighth within
    TEMPO_PLAY of `beat` / 2 (a take plays a per cent or two off the tempo
    it was asked for: the trance at 136.8 BPM asked 138) and its phase,
    fitted to both sides at once. Answers (eighth, the time of one grid
    line, how clearly the less clear side sits on it: its onsets on the
    grid over their average at every phase), or None off the music."""
    fps = _OSR / _OHOP
    eighth0 = beat / 2
    spans = ((a - eighth0 / 2 - SIDE_BEATS * beat, a - eighth0 / 2), (z + eighth0 / 2, z + eighth0 / 2 + SIDE_BEATS * beat))
    if spans[0][0] < 0 or spans[1][1] * fps + 2 >= len(env):
        return None
    mid = (a + z) / 2
    best = None
    for scale in np.arange(1 - TEMPO_PLAY, 1 + TEMPO_PLAY + 1e-9, 0.0025):
        g = eighth0 * scale
        phases = np.arange(0.0, g, g / 50)
        sides = []
        for lo, hi in spans:
            k = np.arange(np.floor((lo - mid) / g), np.ceil((hi - mid) / g) + 1)
            t = mid + k[None, :] * g + phases[:, None]
            inside = (t >= lo) & (t < hi)
            i = np.clip(np.round(t * fps).astype(int), 1, len(env) - 2)
            v = np.maximum(np.maximum(env[i - 1], env[i]), env[i + 1])
            sides.append((v * inside).sum(axis=1) / np.maximum(inside.sum(axis=1), 1))
        total = sides[0] + sides[1]
        j = int(np.argmax(total))
        if best is None or total[j] > best[0]:
            clear = min(float(s[j] / s.mean()) if s.mean() > 0 else 0.0 for s in sides)
            best = (float(total[j]), g, mid + float(phases[j]), clear)
    return best[1:] if best else None


def _env_at(env: np.ndarray, t: float) -> float:
    """The onset strength at `t`, the most of the frames either side."""
    i = int(round(t * _OSR / _OHOP))
    return float(env[i - 1:i + 2].max()) if 1 <= i < len(env) - 1 else 0.0


def stumbles(y: np.ndarray, bpm: float | None = None) -> list[float]:
    """Where a take's beat trips (see STUMBLE_RUN): the time of each late
    or early fill's first hit. `bpm` is the take's tempo (asked or heard),
    read off the take when not given."""
    mono = _mono(y)
    if bpm is None:
        from compose import estimate_tempo  # noqa: PLC0415  (compose imports this module)
        bpm = estimate_tempo(mono)
    if not bpm or len(mono) < SR * 4:
        return []
    beat = 60.0 / bpm
    eighth = beat / 2
    env, bands = _band_onsets(mono)
    every = sorted(h for band in bands for h in band)
    found = []
    for band in bands:
        strong = [h for h in band if h[1] >= STRONG_HIT]
        for i in range(len(strong) - STUMBLE_RUN + 1):
            run = [strong[i]]
            for h in strong[i + 1:]:
                g = (h[0] - run[-1][0]) / beat
                if g > 1.2:
                    break
                if len(run) == 1:
                    if 0.4 <= g <= 1.1:
                        run.append(h)
                elif abs(g - (run[1][0] - run[0][0]) / beat) <= 0.2 * (run[1][0] - run[0][0]) / beat:
                    run.append(h)
                if len(run) >= STUMBLE_RUN:
                    break
            if len(run) < STUMBLE_RUN:
                continue
            a, z = run[0][0], run[-1][0]
            grid_of = _joint_grid(env, a, z, beat)
            if grid_of is None or grid_of[2] < CLEAR_GRID:
                continue
            eighth, line = grid_of[0], grid_of[1]

            def off(t: float) -> float:
                r = (t - line) % eighth
                return min(r, eighth - r) / (2 * eighth)

            if any(off(h[0]) < OFF_GRID for h in run):
                continue
            weakest = min(h[1] for h in run)
            if any(a + 0.05 * beat < t < z - 0.05 * beat and off(t) <= ON_GRID and s >= 0.5 * weakest for t, s in every):
                continue
            grid = np.arange(a - eighth / 2 + (line - (a - eighth / 2)) % eighth, z + eighth / 2, eighth)
            on_fill = float(np.mean([_env_at(env, h[0]) for h in run]))
            on_grid = float(np.mean([_env_at(env, t) for t in grid])) if len(grid) else 0.0
            if on_fill < DOMINANT * on_grid:
                continue
            found.append(round(a, 2))
    merged: list[float] = []
    for t in sorted(found):
        if not merged or t - merged[-1] > 2 * beat:
            merged.append(t)
    return merged


# The top line between notes. The user, 2026-12-04, on an electronic take:
# "the key is REALLY OFF when the lead dips a couple steps rather than a
# step". Its lead glides and bends through pitches no key has (C# down to B
# by way of a C 44 cents flat, A down to a G# 30 to 40 cents sharp). So: the
# strongest pitched peak from A3 to C7 every PITCH_HOP samples, read to a
# fraction of a semitone, kept where it is a line (the top peak of a frame
# beside it is within a semitone) and the music plays (within PLAYING_DB of
# its loud frames), and the share of those more than BETWEEN_NOTES of a
# semitone off the take's own tuning (the offset most of its peaks share, so
# a take a little sharp all through is in tune with itself). On 52 real
# production cues the share has its median at 0.02 and three in four at or
# under OFF_PITCH; the take the user heard reads 0.098, over 43 of the 52,
# and the real electronic cue they heard beside it 0.011. Over the 91 takes
# they graded, the eight they tagged Melody read higher than the ones graded
# 3 or more 7 times in 10 (0.71). Without the line and level gates the
# reel plan's noise riser and its ending ringing out 40 dB down read as a
# lead between notes (an arranged take 0.07 over its own music at 0.02).
PITCH_FFT = 8192
PITCH_HOP = 2048
PITCH_LOW_HZ, PITCH_HIGH_HZ = 220.0, 2100.0
BETWEEN_NOTES = 0.3
PLAYING_DB = 20.0
OFF_PITCH = 0.06
# What a take loses per unit of its top line between notes past OFF_PITCH:
# the noted take (0.098) loses 7.6 and a take at 0.12 as much as one in the
# wrong mode (WRONG_MODE), which the user hears as plainly. At 100 a take at
# 0.18 still ranked over one at 0.075 for an ending 16 points better
# (2026-12-05, a fresh electronic request).
OFF_PITCH_COST = 200.0
# Never more than the plainest faults lose (a silent opening, a dropout: 20),
# so a lead between notes never outranks the mode and darkness the words ask
# for: at no cap a C major take at 0.115 beat an A minor one at 0.254 for a
# request asking for a minor key (2026-12-05, dubstep).
OFF_PITCH_MOST = 20.0
# Past this, plainly between notes (over 42 of the 52 real cues), compose
# tries again (its MORE_FOR_MODE tries, no more). Not at OFF_PITCH: 7 of the
# 13 genres' current takes are over that, three of them by under 0.012, and
# a try costs as much as the take; on 2026-12-05 four electronic requests
# with every try counted at OFF_PITCH took 25 to 27 s against 12 to 25.
TRY_AGAIN_PITCH = 0.09


def off_pitch(y: np.ndarray) -> float:
    """The share of the top line's frames that sit between two notes (more
    than BETWEEN_NOTES of a semitone off the take's own tuning)."""
    mono = _mono(y)
    n = (len(mono) - PITCH_FFT) // PITCH_HOP + 1
    if n < 1:
        return 0.0
    win = np.hanning(PITCH_FFT)
    f = np.fft.rfftfreq(PITCH_FFT, 1 / SR)
    band = np.nonzero((f >= PITCH_LOW_HZ) & (f <= PITCH_HIGH_HZ))[0]
    lo, hi = int(band[0]), int(band[-1]) + 1
    tops: list[float] = []
    loud: list[float] = []
    offsets, weights = [], []
    for a in range(0, n, 128):
        b = min(n, a + 128)
        idx = np.arange(PITCH_FFT)[None, :] + PITCH_HOP * np.arange(a, b)[:, None]
        frames_ = mono[idx]
        loud.extend(10 * np.log10(np.mean(frames_ ** 2, axis=1) + 1e-12))
        spec = np.abs(np.fft.rfft(frames_ * win, axis=1))
        c = np.cumsum(np.pad(spec, ((0, 0), (17, 16)), mode="edge"), axis=1)
        local = (c[:, 33:] - c[:, :-33]) / 33
        s = spec[:, lo - 1:hi + 1]
        mid = s[:, 1:-1]
        peak = (mid > s[:, :-2]) & (mid >= s[:, 2:]) & (mid > PEAK_OVER * local[:, lo:hi])
        ls = np.log(s + 1e-12)
        l0, l1, l2 = ls[:, :-2], ls[:, 1:-1], ls[:, 2:]
        den = l0 - 2 * l1 + l2
        frac = np.where(np.abs(den) > 1e-12, 0.5 * (l0 - l2) / np.where(den == 0, 1, den), 0.0)
        midi = 69 + 12 * np.log2(np.maximum((np.arange(lo, hi)[None, :] + frac) * SR / PITCH_FFT, 1.0) / 440.0)
        for r in range(b - a):
            k = np.nonzero(peak[r])[0]
            if not len(k):
                tops.append(float("nan"))
                continue
            m, w = midi[r, k], mid[r, k]
            offsets.append(m - np.round(m))
            weights.append(w)
            tops.append(float(m[int(np.argmax(w))]))
    if not offsets:
        return 0.0
    off, w = np.concatenate(offsets), np.concatenate(weights)
    # The take's tuning is the offset most of its peaks share (5 cent bins,
    # round the circle), refined by the peaks within 15 cents of it, so notes
    # that slide off never pull the reference toward themselves.
    bins = np.bincount(np.round(off * 20).astype(int) % 20, weights=w, minlength=20)
    mode = int(np.argmax(bins + np.roll(bins, 1) + np.roll(bins, -1))) / 20.0
    near = np.abs((off - mode + 0.5) % 1.0 - 0.5) <= 0.15
    tuning = mode + float(np.angle(np.sum(w[near] * np.exp(2j * np.pi * (off[near] - mode)))) / (2 * np.pi))
    t = np.array(tops) - tuning
    # A held or sliding note is the top line in the frames either side of
    # it too, within a semitone; a noise riser or a hall tail throws its
    # strongest peak somewhere new every frame, and is not a line at all.
    prev = np.concatenate([[np.nan], t[:-1]])
    nxt = np.concatenate([t[1:], [np.nan]])
    with np.errstate(invalid="ignore"):
        line = (np.abs(t - prev) <= 1.0) | (np.abs(t - nxt) <= 1.0)
    # Only where the music plays: an ending ringing out 40 dB down is the
    # hall and the noise, whatever its strongest peak.
    lv = np.array(loud)
    playing = lv >= np.percentile(lv, 90) - PLAYING_DB
    t = t[line & playing & ~np.isnan(t)]
    return float(np.mean(np.abs(t - np.round(t)) > BETWEEN_NOTES)) if len(t) else 0.0


# How major the chords are. The user, 2026-12-04, on two dubstep takes in C
# major: "the chord progression is idiotic for dubstep. what is this happy
# hardcore??" and "dubstep is more gritty and epic and slightly dark or
# edgy". The words asked for "euphoric ... bright major key synth chords",
# and the take did as told. Every CHORD_WINDOW s, the triad (12 major, 12
# minor) the chroma fits best, and the share of windows whose triad is major.
CHORD_WINDOW = 2.0
_TRIADS = [((r, (r + 4) % 12, (r + 7) % 12), True) for r in range(12)] + \
          [((r, (r + 3) % 12, (r + 7) % 12), False) for r in range(12)]


# The share of major triads a take asked for a minor key may have before it
# ranks lower: the two real dubstep cues measured (Imperial Dubstep 0.23,
# Intergalactic 0.32) are both under it; the noted takes read 0.80 and 0.87.
DARK_MAJOR = 0.4
DARK_COST = 20.0


def major_chords(y: np.ndarray) -> float:
    """The share of CHORD_WINDOW windows whose best fitting triad is major."""
    ch = chroma(_mono(y))
    per = max(1, int(round(CHORD_WINDOW * SR / HOP)))
    votes = []
    for a in range(0, ch.shape[1] - per // 2, per):
        c = ch[:, a:a + per].sum(axis=1)
        if c.sum() <= 0:
            continue
        c = c / c.max()
        best = max(_TRIADS, key=lambda t: sum(c[p] for p in t[0]) - 0.5 * (c.sum() - sum(c[p] for p in t[0])))
        votes.append(best[1])
    return float(np.mean(votes)) if votes else 0.0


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
    its key less clearly than nine real cues in ten (KEY_CLEAR), and
    STUMBLE for a beat that trips (`stumbles`). With `asked` (asked_mode of the words), a take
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
    if c.get("stumbles"):
        b -= STUMBLE
    # A top line that slides between notes (off_pitch), past three real cues
    # in four.
    b -= min(OFF_PITCH_MOST, OFF_PITCH_COST * max(0.0, c.get("offPitch", 0.0) - OFF_PITCH))
    # Words that ask for a minor key want dark chords, not a minor key name
    # over a run of major triads: past the real dubstep cues' share, a take
    # loses as it reads brighter (`major_chords`).
    if asked == "minor":
        b -= DARK_COST * max(0.0, c.get("majorChords", 0.0) - DARK_MAJOR)
    return b
