"""The master every generated track passes through before it reaches the
person: what a mastering engineer does to a cue against a reference track of
its genre, in four stages that each do one job (2026-12-02, the user passing
on a producer's advice: "Do EQ, compression and limiting and stereo width ...
Do not complicate the chain").

1. EQ toward the genre's reference balance (produce.CURVES, measured from
   two library cues per genre), all the way, within the EQ's limits.
2. One compressor, its settings worked out from the measured gap: the
   gentlest ratio that leaves the limiter no more than LIMITER_BUDGET to
   take at the genre's loudness, never moving the balance the EQ set by
   more than TONE_MOST nor taking more than half of RISE_KEEP off a planned
   hit. A take asked to stay even gets a slow leveller instead, set from its
   loudness range against the references' at its length.
3. Width per band: side against mid brought to the references' (produce.MATCH),
   the lows mono.
4. A true peak limiter (4x oversampled, look-ahead) to the genre's integrated
   loudness under a -1 dBTP ceiling, stopping short where going further would
   flatten a planned hit (and saying how far short).

`chain="produced"` is the longer chain before it (produce.parts per part,
two EQs, five compressors, -14 LUFS for every genre) and `chain=False` the
master before that; both are kept so the Listen page can pair them with the
four stage master until the user has heard them.

Pure numpy (BSD): it ships with the music tools the app already installs, is
deterministic, and takes about two seconds for a minute of music.
"""
from __future__ import annotations

import math

import numpy as np

import produce

SR = 44_100
TARGET_LUFS = -14.0
CEILING_DBTP = -1.0
# The limiter aims a little under the ceiling so the measured true peak
# (which interpolates between its own oversampled points) never reads over it.
LIMIT_AT = CEILING_DBTP - 0.3
DROP_RISE = 3.5

# The tonal balance of real production music: each band's share of the
# whole (dB), the median of 26 library cues in the 13 sizzle genres (energetic
# to electronic, two each, whole and cut to 15, 30 and 60 s) measured on
# 2026-11-29 (Scripts/music-score/reference.json "curve"). Sizzle music has
# about 5 dB more sub and 3 dB more presence and air than the first six-mood
# set (-10.1 / -23.6 / -27.3), which had calm and playful cues in it.
BANDS = [("sub", 20, 60), ("bass", 60, 250), ("lowMid", 250, 1000), ("mid", 1000, 4000),
         ("presence", 4000, 8000), ("air", 8000, 16000)]
CURVE = {"sub": -5.5, "bass": -4.3, "lowMid": -7.3, "mid": -12.3, "presence": -20.1, "air": -24.8}
EQ_STRENGTH = 0.6
# A band this far under its share of the curve is one the music does not play.
ABSENT_DB = 25.0
EQ_MOST = {"sub": (-8.0, 3.0), "bass": (-6.0, 4.0), "lowMid": (-6.0, 4.0), "mid": (-6.0, 5.0),
           "presence": (-6.0, 6.0), "air": (-6.0, 6.0)}


# ---------------------------------------------------------------- filters in frequency

def fast_len(n: int) -> int:
    """The smallest even length at or over `n` with no factor over 5, which
    the FFT does about as quickly as a power of two (up to 60 per cent
    shorter than the next one)."""
    best = 1 << int(math.ceil(math.log2(max(n, 2))))
    p5 = 1
    while p5 < best:
        p35 = p5
        while p35 < best:
            q = p35
            while q < n:
                q *= 2
            if q < best and q % 2 == 0:
                best = q
            p35 *= 3
        p5 *= 5
    return best


def _nfft(n: int) -> int:
    # Room either side for the filters' ringing, so nothing wraps round.
    return fast_len(n + 2 * SR)


def _freqs(nfft: int) -> np.ndarray:
    return np.fft.rfftfreq(nfft, 1.0 / SR)


def _filter(y: np.ndarray, mag: np.ndarray, nfft: int) -> np.ndarray:
    """Zero-phase filter with magnitude `mag` (one value per rfft bin)."""
    pad = SR
    x = np.pad(y, ((0, 0), (pad, nfft - y.shape[1] - pad)))
    out = np.fft.irfft(np.fft.rfft(x, axis=1) * mag[None, :], n=nfft, axis=1)
    return out[:, pad:pad + y.shape[1]]


def _biquad_mag(b, a, f: np.ndarray) -> np.ndarray:
    w = 2 * np.pi * f / SR
    z = np.exp(-1j * w)
    return np.abs((b[0] + b[1] * z + b[2] * z * z) / (a[0] + a[1] * z + a[2] * z * z))


def _k_weight(f: np.ndarray) -> np.ndarray:
    """BS.1770 K-weighting's magnitude (the shelf and high pass pyloudnorm uses)."""
    G, Q, fc = 4.0, 1 / math.sqrt(2), 1500.0
    A = 10 ** (G / 40)
    w0 = 2 * math.pi * fc / SR
    al = math.sin(w0) / (2 * Q)
    c = math.cos(w0)
    shelf = _biquad_mag(
        [A * ((A + 1) + (A - 1) * c + 2 * math.sqrt(A) * al), -2 * A * ((A - 1) + (A + 1) * c),
         A * ((A + 1) + (A - 1) * c - 2 * math.sqrt(A) * al)],
        [(A + 1) - (A - 1) * c + 2 * math.sqrt(A) * al, 2 * ((A - 1) - (A + 1) * c),
         (A + 1) - (A - 1) * c - 2 * math.sqrt(A) * al], f)
    Q, fc = 0.5, 38.0
    w0 = 2 * math.pi * fc / SR
    al = math.sin(w0) / (2 * Q)
    c = math.cos(w0)
    hp = _biquad_mag([(1 + c) / 2, -(1 + c), (1 + c) / 2], [1 + al, -2 * c, 1 - al], f)
    return shelf * hp


# ---------------------------------------------------------------- loudness

_K_CACHE: dict[int, np.ndarray] = {}


def _k(y: np.ndarray) -> np.ndarray:
    nfft = _nfft(y.shape[1])
    if nfft not in _K_CACHE:
        # The weighting's magnitude for this length, kept: it is asked for
        # a dozen times a track.
        _K_CACHE.clear()
        _K_CACHE[nfft] = _k_weight(_freqs(nfft))
    return _filter(y, _K_CACHE[nfft], nfft)


def _steps(y: np.ndarray, weighted: bool = False) -> np.ndarray:
    """K-weighted mean square of every 100 ms, summed over channels."""
    k = y if weighted else _k(y)
    step = SR // 10
    n = k.shape[1] // step
    if n == 0:
        return np.zeros(0)
    return (k[:, : n * step].reshape(k.shape[0], n, step) ** 2).mean(axis=2).sum(axis=0)


def _windows(steps: np.ndarray, width: int) -> np.ndarray:
    if len(steps) < width:
        return np.zeros(0)
    c = np.cumsum(np.r_[0.0, steps])
    return (c[width:] - c[:-width]) / width


def integrated(y: np.ndarray, steps: np.ndarray | None = None) -> float:
    """Integrated loudness, BS.1770-4: 400 ms blocks, 75 per cent overlap,
    gated at -70 LUFS and 10 LU under the ungated mean."""
    s = _steps(y) if steps is None else steps
    z = _windows(s, 4)
    if len(z) == 0:
        return -70.0
    lk = -0.691 + 10 * np.log10(np.maximum(z, 1e-12))
    z = z[lk > -70]
    if len(z) == 0:
        return -70.0
    rel = -0.691 + 10 * math.log10(z.mean()) - 10
    z = z[-0.691 + 10 * np.log10(z) > rel]
    return float(-0.691 + 10 * math.log10(z.mean())) if len(z) else -70.0


def short_term(y: np.ndarray, seconds: float = 1.0, steps: np.ndarray | None = None) -> np.ndarray:
    """Loudness of every `seconds` window, one value per 100 ms (window start)."""
    s = _steps(y) if steps is None else steps
    return -0.691 + 10 * np.log10(np.maximum(_windows(s, int(round(seconds * 10))), 1e-12))


def _mean_db(v: np.ndarray) -> float:
    return float(10 * np.log10(np.mean(10 ** (v / 10)))) if len(v) else -70.0


def rise(y: np.ndarray, at: float, steps: np.ndarray | None = None) -> tuple[float, float]:
    """How far the 2 s from `at` climb over the 4 s before it (1 s
    short-term loudness), and how much louder the loudest 2 s of the track
    are than those 2 s (0 when the drop is the loudest moment)."""
    s = _steps(y) if steps is None else steps
    st1 = short_term(y, 1.0, s)
    st2 = short_term(y, 2.0, s)
    i = int(round(at * 10))
    if i < 10 or i >= len(st2):
        return 0.0, 0.0
    after = _mean_db(st1[i:i + 11])
    before = _mean_db(st1[max(0, i - 40):max(1, i - 9)])
    # The drop's own level: its loudest 2 s starting within a second of it.
    return after - before, float(max(0.0, st2.max() - st2[i:i + 11].max()))


def true_peak(y: np.ndarray) -> float:
    """The 4x oversampled peak (dBTP), read 10 s at a time with a little
    overlap, so a four minute cue never makes a gigabyte of oversampled audio."""
    n = y.shape[1]
    hop, edge = 10 * SR, 4096
    if n <= hop + 2 * edge:
        return 20 * math.log10(max(float(_oversampled_block_peaks(y, 64).max()), 1e-9))
    best = 0.0
    for a in range(0, n, hop):
        lo, hi = max(0, a - edge), min(n, a + hop + edge)
        p = _oversampled_block_peaks(y[:, lo:hi], 64)
        # Only the blocks inside this chunk's own stretch: the overlap's are
        # read by its neighbour without the wrap at the chunk's edges.
        first, last = (a - lo) // 64, (min(n, a + hop) - lo + 63) // 64
        best = max(best, float(p[first:last].max()))
    return 20 * math.log10(max(best, 1e-9))


def _oversampled_block_peaks(y: np.ndarray, block: int) -> np.ndarray:
    """The 4x oversampled peak of every `block` samples, over both channels."""
    n = y.shape[1]
    nb = int(math.ceil(n / block))
    # Padded to a length the FFT does quickly (a block count with a factor
    # of 17 or 19 took three times as long, 2026-12-04); the padding is
    # silence after the take, read and left.
    m = fast_len(nb * block)
    x = np.pad(y, ((0, 0), (0, m - n)))
    up = np.fft.irfft(np.fft.rfft(x, axis=1), n=4 * m, axis=1)[:, : 4 * nb * block] * 4
    return np.abs(up).reshape(y.shape[0], nb, 4 * block).max(axis=2).max(axis=0)


# ---------------------------------------------------------------- the stages

def band_levels(y: np.ndarray) -> dict:
    mono = y.mean(axis=0)
    p = np.abs(np.fft.rfft(mono)) ** 2
    f = np.fft.rfftfreq(len(mono), 1.0 / SR)
    total = p[(f >= 20) & (f <= 16000)].sum()
    return {name: 10 * math.log10(max(p[(f >= lo) & (f < hi)].sum(), 1e-20) / max(total, 1e-20))
            for name, lo, hi in BANDS}


# Width is read per band: side against mid (dB), the lows mono.
WIDTH_BANDS = [("low", 20, 120), ("lowMid", 120, 500), ("mid", 500, 2000), ("high", 2000, 8000),
               ("air", 8000, 16000)]


def width_levels(y: np.ndarray) -> dict:
    """How wide each band is: its side's energy against its mid's (dB). A
    mono band reads very low (-60 at most), a band with nothing in common
    between left and right reads 0."""
    mid = np.fft.rfft((y[0] + y[1]) / 2)
    side = np.fft.rfft((y[0] - y[1]) / 2)
    f = np.fft.rfftfreq(y.shape[1], 1.0 / SR)
    pm, ps = np.abs(mid) ** 2, np.abs(side) ** 2
    out = {}
    for name, lo, hi in WIDTH_BANDS:
        m = (f >= lo) & (f < hi)
        out[name] = max(-60.0, 10 * math.log10(max(float(ps[m].sum()), 1e-20) / max(float(pm[m].sum()), 1e-20)))
    return out


def eq_curve(y: np.ndarray, f: np.ndarray, curve: dict | None = None, strength: float = EQ_STRENGTH,
             most: float | None = None, limits: dict | None = None) -> tuple[np.ndarray, dict]:
    """The corrective EQ for `y` as a smooth gain over frequency, and its
    per-band gains in dB, toward `curve` (one kind of music's tonal balance;
    every kind's by default). Band shares move together (raising one lowers
    the others' share), so the gains are found over a few rounds. `most`
    widens the limits: cuts to -most, boosts to three quarters of it (the
    sub to half: a boost there finds rumble, not music)."""
    CURVE_ = curve or CURVE
    limits = limits or (EQ_MOST if most is None else {
        b: (-most, most * (0.5 if b == "sub" else 0.75)) for b in CURVE})
    have = band_levels(y)
    # A band the music hardly plays (ambient pads with nothing under 60 Hz)
    # is not chased: an EQ can only lift what is there, so the curve's share
    # for it goes to the bands it does play.
    if curve is not None:
        played = {b: CURVE_[b] for b in CURVE if have[b] >= CURVE_[b] - ABSENT_DB}
        missing = {b: have[b] for b in CURVE if b not in played}
        if missing and played:
            room = 1.0 - sum(10 ** (v / 10) for v in missing.values())
            scale = room / sum(10 ** (v / 10) for v in played.values())
            CURVE_ = {**{b: v + 10 * math.log10(scale) for b, v in played.items()}, **missing}
    full = {b: 0.0 for b in CURVE}
    for _ in range(8):
        lin = {b: 10 ** ((have[b] + full[b]) / 10) for b in CURVE}
        total = sum(lin.values())
        for b in CURVE:
            full[b] += CURVE_[b] - 10 * math.log10(lin[b] / total)
    # Part of the way, within limits: corrective, not a new sound.
    gains = {}
    for b in CURVE:
        lo, hi = limits[b]
        gains[b] = float(min(hi, max(lo, strength * full[b])))
    # Gains placed at each band's centre on a log axis, joined smoothly.
    centres = np.array([math.sqrt(lo * hi) for _, lo, hi in BANDS])
    lf = np.log10(np.maximum(f, 1.0))
    # A gentle high pass at 25 Hz takes rumble nobody hears.
    hp = 1.0 / np.sqrt(1.0 + (25.0 / np.maximum(f, 1e-3)) ** 8)

    def shape_of(gs: dict) -> np.ndarray:
        return 10 ** (np.interp(lf, np.log10(centres), np.array([gs[b] for b, _, _ in BANDS])) / 20) * hp

    if curve is not None:
        # Joined smoothly, a band's gain leaks into its neighbours, so on a
        # lopsided spectrum the bands land off where they were asked. The
        # gains are found against the spectrum they make: the shares asked
        # for (part of the way to the curve) and a few rounds of nudging.
        mono = y.mean(axis=0)
        P = np.abs(np.fft.rfft(mono, n=2 * (len(f) - 1))) ** 2
        inband = {b: (f >= lo) & (f < hi) for b, lo, hi in BANDS}
        audible = (f >= 20) & (f <= 16000)
        want = {b: have[b] + strength * (CURVE_[b] - have[b]) for b in CURVE}
        tot = sum(10 ** (v / 10) for v in want.values())
        want = {b: v - 10 * math.log10(tot) for b, v in want.items()}
        for _ in range(10):
            Q = P * shape_of(gains) ** 2
            total = max(float(Q[audible].sum()), 1e-20)
            got = {b: 10 * math.log10(max(float(Q[inband[b]].sum()), 1e-20) / total) for b in CURVE}
            for b in CURVE:
                lo, hi = limits[b]
                gains[b] = float(min(hi, max(lo, gains[b] + 0.8 * (want[b] - got[b]))))
    return shape_of(gains), gains


def _envelope_db(x: np.ndarray, block: int) -> np.ndarray:
    nb = len(x) // block
    if nb == 0:
        return np.zeros(0)
    return 10 * np.log10(np.maximum((x[: nb * block].reshape(nb, block) ** 2).mean(axis=1), 1e-12))


def _compress_gain(env_db: np.ndarray, threshold: float, ratio: float, knee: float,
                   attack: float, release: float, block_s: float) -> np.ndarray:
    """Gain in dB for each block: a soft-knee compressor's static curve,
    smoothed with attack and release time constants."""
    over = env_db - threshold
    gr = np.where(over <= -knee / 2, 0.0,
                  np.where(over >= knee / 2, over * (1 - 1 / ratio),
                           (1 - 1 / ratio) * (over + knee / 2) ** 2 / (2 * knee)))
    a = math.exp(-block_s / attack)
    r = math.exp(-block_s / release)
    out = np.zeros_like(gr)
    g = 0.0
    for i, v in enumerate(gr):
        g = a * g + (1 - a) * v if v > g else r * g + (1 - r) * v
        out[i] = g
    return -out


def _apply_block_gain(y: np.ndarray, gain_db: np.ndarray, block: int) -> np.ndarray:
    n = y.shape[1]
    centres = (np.arange(len(gain_db)) + 0.5) * block
    g = np.interp(np.arange(n), centres, 10 ** (gain_db / 20)) if len(gain_db) else np.ones(n)
    return y * g[None, :]


def low_end(y: np.ndarray, f: np.ndarray, nfft: int, top: float = 70.0, ratio: float = 3.0) -> np.ndarray:
    """Below 120 Hz: mono, and held steady by a slow 3:1 compressor (over
    the 70th percentile of its level; an arranged take passes its loudest
    few per cent and 2:1, so the plan's quiet sections stay quiet)."""
    lowmag = 1.0 / np.sqrt(1.0 + (f / 120.0) ** 8)
    low = _filter(y, lowmag, nfft)
    high = y - low
    mono = low.mean(axis=0)
    block = 441
    env = _envelope_db(mono, block)
    if len(env) == 0:
        return y
    thr = float(np.percentile(env, top))
    gain = _compress_gain(env, thr, ratio, 6.0, 0.03, 0.25, block / SR)
    low = _apply_block_gain(np.stack([mono, mono]), gain, block)
    return high + low


def glue(y: np.ndarray, top: float = 90.0, under: float = 3.0) -> np.ndarray:
    """2:1 over the whole mix, about 2 dB on the loudest passages (an
    arranged take: only over its loudest few per cent)."""
    block = 441
    env = _envelope_db(y.mean(axis=0), block)
    if len(env) == 0:
        return y
    thr = float(np.percentile(env, top)) - under
    gain = _compress_gain(env, thr, 2.0, 6.0, 0.03, 0.3, block / SR)
    return _apply_block_gain(y, gain, block)


RANGE_FREE = 6.0
RANGE_RATIO = 2.0
RANGE_MOST = 8.0


def level_range(y: np.ndarray) -> tuple[np.ndarray, float]:
    """A slow ride on passages far under the track's loud level: more than
    RANGE_FREE LU under it, the 3 s loudness is brought up at RANGE_RATIO:1
    (at most RANGE_MOST dB), so a build lifts with purpose instead of
    wandering from near silence. Silence, the first second and the ring-out
    at the end are left alone. Answers the audio and the most it raised."""
    n = y.shape[1]
    st3 = short_term(y, 3.0)
    if len(st3) < 10:
        return y, 0.0
    loud = float(np.percentile(st3[st3 > -70], 95)) if (st3 > -70).any() else -70.0
    deficit = loud - st3
    lift = np.clip((deficit - RANGE_FREE) * (1 - 1 / RANGE_RATIO), 0.0, RANGE_MOST)
    lift[deficit > 30] = 0.0  # silence and breaths stay as they are
    if lift.max() < 0.1:
        return y, 0.0
    lift = np.convolve(np.pad(lift, 10, mode="edge"), np.ones(21) / 21, mode="valid")
    t = (np.arange(len(lift)) / 10 + 1.5) * SR
    gain = np.interp(np.arange(n), t, lift, left=float(lift[0]), right=0.0)
    # Not into the ring-out: eased off over the last 3 s.
    gain *= np.interp(np.arange(n), [n - 3 * SR, n - 1.5 * SR], [1.0, 0.0])
    gain *= np.interp(np.arange(n), [0, SR], [0.0, 1.0])
    return y * (10 ** (gain / 20))[None, :], float(lift.max())


STEADY_FREE = 1.0
STEADY_RATIO = 6.0
STEADY_MOST = 6.0


def hold_steady(y: np.ndarray) -> tuple[np.ndarray, float]:
    """A slow two way ride for music that is asked to stay even (no build:
    the Ambient genre, Peak None): wherever the 3 s loudness strays more
    than STEADY_FREE LU from the track's median it is brought back toward it
    at STEADY_RATIO:1 (at most STEADY_MOST dB), so a quiet patch of the
    model's own does not read as a dip and nothing swells. It reads the
    level over 1.5 s, so a 3 s dip is caught whole. The fade in, the ring
    out and silence are left alone. Answers the audio and the most it
    moved."""
    n = y.shape[1]
    st3 = short_term(y, 1.5)
    if len(st3) < 40:
        return y, 0.0
    body = st3[20:len(st3) - 15]
    body = body[body > -70]
    if not len(body):
        return y, 0.0
    med = float(np.median(body))
    dev = st3 - med
    move = -np.sign(dev) * np.clip(np.abs(dev) - STEADY_FREE, 0.0, None) * (1 - 1 / STEADY_RATIO)
    move = np.clip(move, -STEADY_MOST, STEADY_MOST)
    move[st3 < med - 30] = 0.0
    if np.abs(move).max() < 0.1:
        return y, 0.0
    move = np.convolve(np.pad(move, 5, mode="edge"), np.ones(11) / 11, mode="valid")
    t = (np.arange(len(move)) / 10 + 0.75) * SR
    gain = np.interp(np.arange(n), t, move, left=float(move[0]), right=0.0)
    gain *= np.interp(np.arange(n), [n - 3 * SR, n - 1.5 * SR], [1.0, 0.0])
    gain *= np.interp(np.arange(n), [0, 2 * SR], [0.0, 1.0])
    return y * (10 ** (gain / 20))[None, :], float(np.abs(move).max())


def narrow(y: np.ndarray) -> tuple[np.ndarray, float]:
    """Side lowered until it sits at least 4 dB under mid (a mono sum then
    loses about a dB at most). Answers the side gain used."""
    mid, side = (y[0] + y[1]) / 2, (y[0] - y[1]) / 2
    em, es = float((mid ** 2).mean()), float((side ** 2).mean())
    if em <= 0 or es <= 0:
        return y, 1.0
    ratio = 10 * math.log10(es / em)
    if ratio <= -4.0:
        return y, 1.0
    k = 10 ** ((-4.0 - ratio) / 20)
    side = side * k
    return np.stack([mid + side, mid - side]), k


MONO_MOST = -1.4


def mono_guard(y: np.ndarray) -> tuple[np.ndarray, float]:
    """Side lowered until the mono sum loses no more than MONO_MOST LU (a
    phone or a hall's mono speaker plays the mix as the mono sum). Answers the
    side gain used."""
    mid, side = (y[0] + y[1]) / 2, (y[0] - y[1]) / 2
    # The weighting is linear: weighted once, mixed at any side gain.
    km, ks = _k(np.stack([mid, side]))
    mono = integrated(None, _steps(np.stack([km, km]), weighted=True))
    k = 1.0
    for _ in range(6):
        loss = mono - integrated(None, _steps(np.stack([km + k * ks, km - k * ks]), weighted=True))
        if loss >= MONO_MOST:
            break
        k *= 10 ** ((loss - MONO_MOST - 0.2) / 20)
    return np.stack([mid + k * side, mid - k * side]), k


# The step the chain keeps under: shape.clarity calls a 3 s loudness move of
# more than 4 dB within 2 s a lurch; the chain's EQ can nudge a step the
# music already makes (a breakdown's 3.4 dB) over it.
STEP_GUARD = 3.7
STEP_GUARD_MOST = 1.5


def even_steps(y: np.ndarray, sections: list[dict] | None = None,
               peak: float | None = None) -> tuple[np.ndarray, float]:
    """Where the 3 s loudness moves more than STEP_GUARD within 2 s (not a
    rise into a planned hit or lift, not the ending's fall, not out of
    silence), the window after the move is eased toward the one before by
    the excess, smoothed over a second and never more than STEP_GUARD_MOST
    dB: a few tenths of a dB nobody hears as a ride, so a step the music
    makes stays a step and never a lurch. Answers the audio and the most it
    moved."""
    n = y.shape[1]
    seconds = n / SR
    full = [s for s in sections or [] if s["kind"] in ("hit", "lift")]
    # The moments it is asked to rise into: the plan's hits and lifts, or
    # the asked drop of a take with no plan.
    hits = [s["start"] for s in full if s["start"] > 0] + ([peak] if peak else [])
    ends = [s for s in sections or [] if s["kind"] == "end"]
    tail = min(seconds - 3.0, ends[0]["start"], seconds - ends[0].get("fade", 0.0)) if ends else seconds - 3.0
    k = 20
    gain = np.zeros(int(math.ceil(n / (SR // 10))) + 1)
    # The gain moves over a second, slowly next to the weighting's response,
    # so the weighted signal is made once and scaled (as in _to_loudness).
    ky = _k(y)
    for _ in range(4):
        steps = _steps(ky * _step_gain(gain, n)[None, :], weighted=True)
        c = np.cumsum(np.r_[0.0, steps])
        if len(steps) < 30 + k:
            break
        st3 = np.full(len(steps), -70.0)
        st3[29:] = -0.691 + 10 * np.log10(np.maximum((c[30:] - c[:-30]) / 30, 1e-12))
        st1 = -0.691 + 10 * np.log10(np.maximum((c[10:] - c[:-10]) / 10, 1e-12))
        loud = float(np.percentile(st1[st1 > -70], 90)) if (st1 > -70).any() else -70.0
        bump = np.zeros_like(gain)
        for i in range(29 + k, len(st3)):
            a, b = st3[i - k], st3[i]
            d = b - a
            t = (i + 1) / 10
            if abs(d) <= STEP_GUARD or min(a, b) < loud - 30.0:
                continue
            if d > 0 and any(t - 5.0 < h < t for h in hits):
                continue
            if d < 0 and t > tail:
                continue
            ex = (abs(d) - STEP_GUARD + 0.1) * (1.0 if d < 0 else -1.0)
            lo, hi = i - 29, i + 1
            seg = bump[lo:hi]
            bump[lo:hi] = np.where(np.abs(ex) > np.abs(seg), ex, seg)
        if not np.any(bump):
            break
        bump = np.convolve(np.pad(bump, 5, mode="edge"), np.ones(11) / 11, mode="valid")[:len(gain)]
        gain = np.clip(gain + bump, -STEP_GUARD_MOST, STEP_GUARD_MOST)
    if not np.any(gain):
        return y, 0.0
    return y * _step_gain(gain, n)[None, :], float(np.abs(gain).max())


def _step_gain(gain_db: np.ndarray, n: int) -> np.ndarray:
    step = SR // 10
    centres = (np.arange(len(gain_db)) + 0.5) * step
    return 10 ** (np.interp(np.arange(n), centres, gain_db) / 20)


def ride(y: np.ndarray, at: float) -> tuple[np.ndarray, float, float]:
    """The fader ride that keeps the asked moment the biggest: the build is
    lowered until the drop rises DROP_RISE over it (at most 6 dB, with a short
    breath before the drop), and every 2 s after the drop louder than the
    drop is brought down to it. Answers the audio, the build cut and the most
    taken off after the drop."""
    n = y.shape[1]
    i = int(at * SR)
    k = int(round(at * 10))
    total_cut = total_took = 0.0
    for _ in range(3):
        steps = _steps(y)
        st2 = short_term(y, 2.0, steps)
        if k + 11 >= len(st2):
            break
        gain_db = np.zeros(n)
        drop = float(st2[k:k + 11].max())
        excess = np.maximum(0.0, st2[k + 11:] - drop)
        took = 0.0
        if len(excess) > 10 and excess.max() > 0.1:
            # Smoothed over a second so it reads as a ride, not a pump; the
            # max comes first so every loud window stays covered.
            wide = np.lib.stride_tricks.sliding_window_view(np.pad(excess, 10, mode="edge"), 21).max(axis=1)
            excess = np.convolve(np.pad(wide, 5, mode="edge"), np.ones(11) / 11, mode="valid")
            took = float(excess.max())
            # Window j covers j/10 to j/10 + 2 s; its cut sits at its centre.
            t = ((np.arange(len(excess)) + k + 11) / 10 + 1.0) * SR
            ramp_in = np.interp(np.arange(n), [i + 1.5 * SR, i + 2.5 * SR], [0.0, 1.0])
            gain_db -= np.interp(np.arange(n), t, excess, left=0.0, right=float(excess[-1])) * ramp_in
        y2 = y * (10 ** (gain_db / 20))[None, :]
        r, _ = rise(y2, at)
        cut = float(min(6.0 - total_cut, max(0.0, DROP_RISE - r)))
        if cut > 0.05:
            build = np.zeros(n)
            build[:i] = -cut
            breath = int(0.5 * SR)
            if total_cut == 0:
                build[max(0, i - breath):i] = np.linspace(-cut, -cut - 6.0, i - max(0, i - breath))
            y2 = y2 * (10 ** (build / 20))[None, :]
        y = y2
        total_cut += max(cut, 0.0)
        total_took = max(total_took, took)
        if cut <= 0.05 and took <= 0.1:
            break
    return y, total_cut, total_took


LIMIT_RELEASE = 0.08


def _limiter_gain(peaks: np.ndarray, level: float, ceiling: float, block: int, n: int,
                  release: float = LIMIT_RELEASE) -> np.ndarray:
    """The per-sample gain of a true peak limiter for a signal whose 4x
    oversampled block peaks are `peaks`, played at `level` (linear): 6 ms
    look-ahead, `release` (80 ms) release; at any block it is never more
    than that block needs."""
    need = np.minimum(1.0, ceiling / np.maximum(peaks * level, 1e-12))
    if need.min() >= 1.0:
        return np.ones(n)
    L = 4
    gmin = np.lib.stride_tricks.sliding_window_view(np.pad(need, L, mode="edge"), 2 * L + 1).min(axis=1)
    smooth = np.lib.stride_tricks.sliding_window_view(np.pad(gmin, L, mode="edge"), 2 * L + 1).mean(axis=1)
    rel = 1 - math.exp(-block / SR / release)
    g = np.empty_like(smooth)
    cur = 1.0
    for j, v in enumerate(smooth.tolist()):
        cur = v if v < cur else min(v, cur + (1.0 - cur) * rel)
        g[j] = cur
    centres = (np.arange(len(g)) + 0.5) * block
    return np.interp(np.arange(n), centres, g)


def limit(y: np.ndarray, ceiling_db: float = LIMIT_AT) -> np.ndarray:
    """True peak limiter on its own (see `_limiter_gain`)."""
    block = 64
    peaks = _oversampled_block_peaks(y, block)
    return y * _limiter_gain(peaks, 1.0, 10 ** (ceiling_db / 20), block, y.shape[1])[None, :]


def _loudness_gain(kpre: np.ndarray, peaks: np.ndarray, n: int, target: float, limit_at: float,
                   block: int = 64, release: float = LIMIT_RELEASE) -> np.ndarray:
    """The per-sample gain that plays a signal (K-weighted `kpre`, 4x
    oversampled `block` peaks `peaks`) at `target` LUFS through the true
    peak limiter aiming at `limit_at`: gain to the target, the limiter, and
    the gain corrected by what the limiter took, until the level lands. The
    limiter's gain moves slowly next to the K-weighting's response, so each
    try's loudness is read from the weighted signal times that gain rather
    than weighted again."""
    ceiling = 10 ** (limit_at / 20)
    g = target - integrated(None, _steps(kpre, weighted=True))
    last = None
    for _ in range(20):
        gain = _limiter_gain(peaks, 10 ** (g / 20), ceiling, block, n, release) * 10 ** (g / 20)
        miss = target - integrated(None, _steps(kpre * gain[None, :], weighted=True))
        if abs(miss) < 0.05:
            break
        # A hard working limiter gives back less than each dB asked of it,
        # so the next step follows the slope the last two tries measured.
        slope = 1.0
        if last is not None and abs(g - last[0]) > 1e-6:
            slope = min(1.0, max(0.05, ((target - miss) - (target - last[1])) / (g - last[0])))
        last = (g, miss)
        g += miss / slope
    return gain


def _to_loudness(pre: np.ndarray, n: int, target: float = TARGET_LUFS, limit_at: float = LIMIT_AT) -> np.ndarray:
    """`pre` played at `target` through the true peak limiter (`_loudness_gain`)."""
    return pre * _loudness_gain(_k(pre), _oversampled_block_peaks(pre, 64), n, target, limit_at)[None, :]


# ---------------------------------------------------------------- the four stage master

# The most the limiter takes off the loudest peaks; whatever more the genre's
# loudness asks for is the compressor's to take, slowly enough to sound like
# a mix and not a limiter working hard.
LIMITER_BUDGET = 3.0
COMP_THRESHOLD_PCT = 80.0
COMP_MOST_RATIO = 4.0
COMP_ATTACK, COMP_RELEASE, COMP_KNEE = 0.005, 0.15, 6.0
# It reads the level every 128 samples (2.9 ms): generated music's loudest
# peaks are drum hits a few milliseconds long, which a 10 ms reading misses.
COMP_BLOCK = 128
# The most the compressor may move any band's share of the balance the EQ set
# (dB): a compressor that ducks every kick takes the low end down with it.
TONE_MOST = 0.9
# A take asked to stay even (no plan, no peak): the compressor levels it
# instead, reading every 100 ms, slow both ways, its threshold at the median
# level so whatever swells over it is brought in.
STEADY_BLOCK = 4410
STEADY_ATTACK, STEADY_RELEASE = 0.3, 1.5
STEADY_THRESHOLD_PCT = 50.0
# The references' true peaks read over 0 dBTP as decoded from a stream, so
# their ceiling is never copied over this: a file over -1 dBTP clips once it
# is encoded to AAC with the video.
FOUR_CEILING = CEILING_DBTP
SIDE_MOST = (-12.0, 6.0)
# Under this the side goes (8th order): the width band "low" (20 to 120 Hz)
# reads at least 20 dB under its mid.
MONO_UNDER = 160.0


def lra_of(steps: np.ndarray) -> float:
    """The 3 s loudness range (EBU Tech 3342: 10th to 95th percentile, gated
    at -70 LUFS and 20 LU under the mean) from 100 ms K-weighted steps."""
    st = -0.691 + 10 * np.log10(np.maximum(_windows(steps, 30), 1e-12))
    st = st[st > -70]
    if len(st) < 2:
        return 0.0
    st = st[st > 10 * math.log10(float(np.mean(10 ** (st / 10)))) - 20]
    return float(np.percentile(st, 95) - np.percentile(st, 10)) if len(st) > 1 else 0.0


def compressor_for(x: np.ndarray, lufs: float, ceiling: float = FOUR_CEILING,
                   steady_lra: float | None = None, plan: list[dict] | None = None,
                   range_floor: float | None = None) -> dict:
    """The one compressor's settings, worked out from the measured gap and
    solved on the compressor's own gain curve (attack and release included),
    so they are exact, not a rule of thumb, and nothing is listened to or
    retried.

    A take with a shape (a plan or a drop): the threshold sits at its loud
    level (the COMP_THRESHOLD_PCT percentile of its 3 ms level, so quiet
    passages and builds pass untouched) and the ratio is the gentlest that
    leaves the limiter no more than LIMITER_BUDGET to take off the loudest
    peaks once the take plays at the genre's loudness, unless that moves the
    balance the EQ set by more than TONE_MOST or takes more than
    RISE_KEEP / 2 off a planned hit's rise (then the most it can take
    without, and the limiter takes the rest).

    A take asked to stay even (`steady_lra`, the references' range at its
    length): a slow leveller instead (0.3 s attack, 1.5 s release, reading
    every 100 ms, threshold at its median level), at the gentlest ratio that
    brings its 3 s range to theirs, under the same TONE_MOST.

    Either way it never takes the 3 s loudness range under `range_floor`
    (LU, RANGE_KEEP of what the take brought to the master): a leveller
    stops there, and a compressor whose ratio would go under it is held to
    the most it can take without."""
    steady = steady_lra is not None
    block = STEADY_BLOCK if steady else COMP_BLOCK
    attack, release = (STEADY_ATTACK, STEADY_RELEASE) if steady else (COMP_ATTACK, COMP_RELEASE)
    env = _envelope_db(x.mean(axis=0), block)
    nb = len(env)
    flat = {"threshold": 0.0, "ratio": 1.0, "block": block, "attack": attack, "release": release}
    if nb == 0:
        return flat
    k = _k(x)
    loud = env[env > env.max() - 40.0]
    thr = float(np.percentile(loud, STEADY_THRESHOLD_PCT if steady else COMP_THRESHOLD_PCT))
    centres = (np.arange(nb) + 0.5) * block

    def gain_of(ratio: float) -> np.ndarray:
        if ratio <= 1.0:
            return np.zeros(nb)
        return _compress_gain(env, thr, ratio, COMP_KNEE, attack, release, block / SR)

    def steps_of(gain: np.ndarray) -> np.ndarray:
        lin = np.interp(np.arange(k.shape[1]), centres, 10 ** (gain / 20))
        return _steps(k * lin[None, :], weighted=True)

    def solve(bad) -> float:
        """The gentlest ratio up to COMP_MOST_RATIO at which `bad` (true
        from 1:1 up to some ratio) turns false."""
        if bad(COMP_MOST_RATIO):
            return COMP_MOST_RATIO
        lo, hi = 1.0, COMP_MOST_RATIO
        for _ in range(10):
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if bad(mid) else (lo, mid)
        return hi

    # What a setting does to the balance the EQ just set: band energies every
    # 23 ms, weighted by the compressor's gain over that stretch.
    hop = 1024
    mono = x.mean(axis=0)
    nf = len(mono) // hop
    spec = np.abs(np.fft.rfft(mono[: nf * hop].reshape(nf, hop) * np.hanning(hop)[None, :], axis=1)) ** 2
    fb = np.fft.rfftfreq(hop, 1.0 / SR)
    E = np.stack([spec[:, (fb >= lo) & (fb < hi)].sum(axis=1) for _, lo, hi in BANDS], axis=1)
    share0 = E.sum(axis=0) / max(float(E.sum()), 1e-20)
    played = share0 > 10 ** (-45.0 / 10)
    per = block * np.arange(nb) // hop
    keep = per < nf
    count = np.maximum(np.bincount(per[keep], minlength=nf), 1)

    def moved(ratio: float) -> float:
        """The most the compressor at `ratio` moves any band's share (dB)."""
        G = np.bincount(per[keep], weights=10 ** (gain_of(ratio)[keep] / 10), minlength=nf) / count
        Eg = (E * G[:, None]).sum(axis=0)
        share = Eg / max(float(Eg.sum()), 1e-20)
        return float(np.abs(10 * np.log10(np.maximum(share[played], 1e-20) / share0[played])).max())

    rises0 = plan_rises(steps_of(gain_of(1.0)), plan) if plan else {}

    def harms(ratio: float) -> bool:
        """Whether the compressor at `ratio` moves the balance the EQ set by
        more than TONE_MOST or takes more than RISE_KEEP / 2 off the plan's
        rises (both grow with the ratio)."""
        if moved(ratio) > TONE_MOST:
            return True
        if range_floor is not None and lra_of(steps_of(gain_of(ratio))) < range_floor:
            return True
        got = plan_rises(steps_of(gain_of(ratio)), plan) if rises0 else {}
        return any(got[k] < rises0[k] - RISE_KEEP / 2 for k in rises0)

    def tone_cap(wanted: float) -> float:
        """`wanted`, or the most the compressor can take below it without
        harm."""
        if not harms(wanted):
            return wanted
        lo, hi = 1.0, wanted
        for _ in range(10):
            mid = (lo + hi) / 2
            lo, hi = (lo, mid) if harms(mid) else (mid, hi)
        return lo

    if steady:
        # Read on the body: the ring-out at the end (and the first second)
        # is no part of the range a listener hears as the music wandering.
        def body_lra(r: float) -> float:
            st = steps_of(gain_of(r))
            return lra_of(st[10:-40]) if len(st) > 80 else lra_of(st)

        have = body_lra(1.0)
        if range_floor is not None:
            steady_lra = max(steady_lra, range_floor)
        if have <= steady_lra + 0.5:
            return {**flat, "lra": round(have, 1)}
        ratio = tone_cap(solve(lambda r: body_lra(r) > steady_lra + 0.5))
        return {**flat, "threshold": round(thr, 1), "ratio": round(ratio, 2), "lraBefore": round(have, 1),
                "lra": round(body_lra(ratio), 1)}

    peaks = 20 * np.log10(np.maximum(_oversampled_block_peaks(x, block)[:nb], 1e-9))

    def over(ratio: float) -> float:
        """How far the loudest peaks land over the ceiling at the genre's
        loudness after the compressor at `ratio` (dB)."""
        gain = gain_of(ratio)
        level = integrated(None, steps_of(gain))
        return float(np.percentile(peaks + gain, 99.5)) + (lufs - level) - ceiling

    o1 = over(1.0)
    if o1 <= LIMITER_BUDGET:
        return {**flat, "over": round(o1, 1), "limiter": round(max(0.0, o1), 1)}
    wanted = solve(lambda r: over(r) > LIMITER_BUDGET)
    ratio = tone_cap(wanted)
    return {**flat, "threshold": round(thr, 1), "ratio": round(ratio, 2), "wanted": round(wanted, 2),
            "over": round(o1, 1), "limiter": round(max(0.0, over(ratio)), 1)}


def compress_gain(x: np.ndarray, c: dict) -> np.ndarray | None:
    """The gain (dB, one value a block) the one broadband compressor puts on
    `x` at the settings `compressor_for` worked out (it reads the mono sum's
    level), or None when it does nothing."""
    if c["ratio"] <= 1.0:
        return None
    env = _envelope_db(x.mean(axis=0), c["block"])
    return _compress_gain(env, c["threshold"], c["ratio"], COMP_KNEE, c["attack"], c["release"], c["block"] / SR)


def compress(x: np.ndarray, c: dict) -> np.ndarray:
    """The one broadband compressor, soft knee (`compress_gain`)."""
    gain = compress_gain(x, c)
    return x if gain is None else _apply_block_gain(x, gain, c["block"])


def width_to(x: np.ndarray, f: np.ndarray, nfft: int, want: dict, curve_out: list | None = None) -> tuple[np.ndarray, dict]:
    """Each band's side brought to the width the references have (side
    against mid, `want`), the lows made mono. One smooth gain over frequency
    on the side alone, so the mid (and with it the tonal balance and the
    loudness of the mono sum) is untouched. Joined smoothly, a band's gain
    leaks into its neighbours (and the mono crossover into the low mids), so
    the gains are solved against the widths they make, as the EQ's are."""
    mid, side = (x[0] + x[1]) / 2, (x[0] - x[1]) / 2
    pad = SR
    M_ = np.abs(np.fft.rfft(np.pad(mid, (pad, nfft - len(mid) - pad)))) ** 2
    S_ = np.abs(np.fft.rfft(np.pad(side, (pad, nfft - len(side) - pad)))) ** 2
    names = [b for b, _, _ in WIDTH_BANDS if b != "low"]
    inband = {b: (f >= lo) & (f < hi) for b, lo, hi in WIDTH_BANDS}
    centres = np.log10(np.array([math.sqrt(lo * hi) for b, lo, hi in WIDTH_BANDS if b != "low"]))
    lf = np.log10(np.maximum(f, 1.0))
    mono = 1.0 - 1.0 / np.sqrt(1.0 + (f / MONO_UNDER) ** 8)

    def curve_of(gs: dict) -> np.ndarray:
        return 10 ** (np.interp(lf, centres, np.array([gs[b] for b in names])) / 20) * mono

    def widths(c: np.ndarray) -> dict:
        Sc = S_ * c ** 2
        return {b: 10 * math.log10(max(float(Sc[inband[b]].sum()), 1e-20) / max(float(M_[inband[b]].sum()), 1e-20))
                for b in names}

    have = widths(np.ones_like(f))
    gains = {b: float(min(SIDE_MOST[1], max(SIDE_MOST[0], want[b] - have[b]))) for b in names}
    for _ in range(6):
        got = widths(curve_of(gains))
        gains = {b: float(min(SIDE_MOST[1], max(SIDE_MOST[0], gains[b] + 0.8 * (want[b] - got[b])))) for b in names}
    curve = curve_of(gains)
    if curve_out is not None:
        # The side's gain over frequency, for whatever else must be made as
        # wide the same way (a take's stems, `_four`).
        curve_out.append(curve)
    side = _filter(side[None, :], curve, nfft)[0]
    return np.stack([mid + side, mid - side]), {b: round(v, 1) for b, v in gains.items()}


def target_of(style: str | None) -> dict:
    return produce.MATCH.get(style or "general", produce.MATCH["general"])


def _four(x: np.ndarray, f: np.ndarray, nfft: int, style: str, steady: bool = False,
          plan: list[dict] | None = None, range_floor: float | None = None) -> tuple[np.ndarray, dict]:
    """EQ, compressor, width, then the caller's limiter: each stage one job,
    each set from the take's measured gap to its genre's references."""
    t = target_of(style)
    # 1. EQ: all the way to the references' balance, within the EQ's limits.
    limits = SCAPE_EQ_MOST if produce.STYLES.get(style, {}).get("kind") == "soundscape" else FOUR_EQ_MOST
    if TOP_CUT_MOST is not None:
        limits = {**limits, **{b: (max(limits[b][0], TOP_CUT_MOST), limits[b][1]) for b in ("presence", "air")}}
    mag, gains = eq_curve(x, f, produce.CURVES.get(style, produce.CURVES["general"]), 1.0, limits=limits)
    x = _filter(x, mag, nfft)
    eq_bands = band_levels(x)
    # 2. Compressor: what the genre's loudness asks of the peaks beyond the
    # limiter's share.
    seconds = x.shape[1] / SR
    eq_rises = plan_rises(_steps(x), plan) if plan else {}
    c = compressor_for(x, t["lufs"], steady_lra=float(np.interp(seconds, [30.0, 60.0], [t["lra30"], t["lra60"]]))
                       if steady else None, plan=plan, range_floor=range_floor)
    cgain = compress_gain(x, c)
    if cgain is not None:
        x = _apply_block_gain(x, cgain, c["block"])
    comp_bands = band_levels(x)
    # 3. Width per band.
    curve: list = []
    x, side = width_to(x, f, nfft, t["width"], curve)
    played = [b for b in eq_bands if eq_bands[b] > -45.0]
    c["eqMoved"] = round(max(abs(comp_bands[b] - eq_bands[b]) for b in played), 1)

    def again(part: np.ndarray) -> np.ndarray:
        # The same three stages, as set for the take, on a part of it (a
        # stem): the EQ and the width are filters and the compressor one
        # gain over time, so the parts made this way add back to the take
        # made this way.
        part = _filter(part, mag, nfft)
        if cgain is not None:
            part = _apply_block_gain(part, cgain, c["block"])
        mid, sd = (part[0] + part[1]) / 2, (part[0] - part[1]) / 2
        sd = _filter(sd[None, :], curve[0], nfft)[0]
        return np.stack([mid + sd, mid - sd])

    return x, {"eq": {b: round(v, 1) for b, v in gains.items()}, "eqBands": eq_bands, "eqRises": eq_rises,
               "compressor": c, "side": side, "target": t, "again": again}


# How far the one EQ may move each band (dB): generated music's top is hiss
# more than music, up to 16 dB over a dark genre's references above 8 kHz
# (2026-11-30), so it may cut deep there; it lifts less, since a lift finds
# rumble under the music and hiss over it as readily as music.
FOUR_EQ_MOST = {"sub": (-12.0, 6.0), "bass": (-12.0, 8.0), "lowMid": (-12.0, 8.0), "mid": (-12.0, 8.0),
                "presence": (-18.0, 8.0), "air": (-20.0, 8.0)}


# The open top (2026-12-10, on trial): the most the EQ may cut the presence
# and air bands (dB), or None for FOUR_EQ_MOST's. Before the master the model
# is brighter than each genre's references on all five genres measured
# (stage_study.py), and the EQ cuts 8 to 18 dB of top to match them; epic's
# and ambient's references are dark, and the user heard the result as
# muffled. With -4 the top the model made is kept, near enough. A blind
# Listen round decides it (music-sounds-crisp-and-open-our-processing-stops);
# until then the references' balance stands.
TOP_CUT_MOST: float | None = None


# A soundscape may be cut much deeper: field recordings are high passed and
# their tops tamed as a matter of course, and the model's wind, forest and
# night carried rumble and hiss 20 to 30 dB over real ones (2026-12-03). It
# lifts no more than music does.
SCAPE_EQ_MOST = {b: (-30.0, hi) for b, (lo, hi) in FOUR_EQ_MOST.items()}


# How much of a hit's rise (or a breakdown's fall) the limiter may take.
RISE_KEEP = 1.0

# How much of the loudness range a take brings to the master it leaves with
# (EBU 3 s range, LU): the limiter stops short of the genre's loudness and the
# compressor eases off rather than take more (2026-12-10, the user: "over
# compressed"; a minimal piano take went from 7.8 to 5.1 LU, seed 11).
RANGE_KEEP = 0.7


def plan_rises(steps: np.ndarray, plan: list[dict]) -> dict:
    """What the plan's shape stands on, read as shape.report reads it (the
    first hit's 2 bars over the 4 before it, and the hit over the first
    breakdown), in LU, from 100 ms K-weighted steps."""
    hits = [s for s in (plan or []) if s["kind"] in ("hit", "lift")]
    if not hits:
        return {}
    # The app's plans carry their tempo (compose.py); one without reads
    # 120 bpm bars, the middle of the sizzle set's tempos.
    bar = 4 * 60.0 / (plan[0].get("tempo") or 120.0)

    def mean_db(a: float, b: float) -> float:
        i, j = max(0, int(round(a * 10))), min(len(steps), int(round(b * 10)))
        return -0.691 + 10 * math.log10(max(float(steps[i:j].mean()), 1e-12)) if j > i else -70.0

    first = hits[0]
    hit = mean_db(first["start"], min(first["end"], first["start"] + 2 * bar))
    out = {"hit": hit - mean_db(first["start"] - 4 * bar, first["start"])}
    downs = [s for s in plan if s["kind"] == "breakdown"]
    if downs:
        out["breakdown"] = hit - mean_db(downs[0]["start"], downs[0]["end"])
    return out


def master_four(x: np.ndarray, f: np.ndarray, nfft: int, style: str, peak: float | None = None,
                plan: list[dict] | None = None, steady: bool = False,
                release: float = LIMIT_RELEASE, staged: tuple | None = None,
                rises_from: dict | None = None, clip: float = 0.0,
                range_floor: float | None = None, range_from: float | None = None) -> tuple[np.ndarray, dict]:
    """The four stage master of `x` (2, samples) float64: EQ, compressor and
    width (`_four`), then a true peak limiter to the genre's loudness.

    The limiter never flattens the asked moment. A planned take's hits keep
    the rise over the bars before them (and the fall into a breakdown) they
    reach it with, within RISE_KEEP (the compressor has already kept to half
    that): where the genre's loudness would
    take more, the limiter stops short of it, at the loudest level that
    keeps them, and says how far short (`short`). An unplanned take's drop
    keeps DROP_RISE over its build: the build goes down by the rest before
    the limiter runs again. Nothing rides a planned take's level (the user
    heard that as the volume jumping on 2026-11-30).

    `staged` is (x, what `_four` answered) for an `x` already through the
    first three stages (a take's stems shaped after them, `_shaped_masters`);
    the answer carries the same under "stages" for that. `rises_from` is
    the rises to keep when they are not `x`'s own (the take's as it reached
    the limiter before its stems were shaped: shaping takes a little off a
    hit too, and the limiter may take only the rest of RISE_KEEP). `clip`
    (dB) is how far the limiter's clipper takes the loudest peak down
    before the limiter itself runs (`clip_peaks`); none unless asked.

    `range_floor` (LU): the 3 s loudness range the master may not take the
    take under (RANGE_KEEP of what it came in with, `master`). Where the
    genre's loudness would, the limiter stops short of it at the loudest
    level that keeps it, and says how far short (`short`), as it does for a
    planned hit: the references are the most it is made, never a level it
    is squeezed to (2026-12-10). `range_from` is a level already known to
    keep it (the take's own master's, for a rung), where the search starts."""
    n = x.shape[1]
    if staged is None:
        if range_floor is None:
            range_floor = RANGE_KEEP * lra_of(_steps(x))
        x, done = _four(x, f, nfft, style, steady and not plan and peak is None, plan, range_floor)
    else:
        x, done = staged[0], dict(staged[1])
    stages = dict(done)
    staged_x = x
    if clip > 0.0:
        x = clip_peaks(x, clip)
    done.pop("again")
    eq_rises = done.pop("eqRises")
    t = done.pop("target")
    eq_bands = done.pop("eqBands")
    pre = x
    # The rises as they reach the limiter (the EQ and the width move a
    # section's loudness with its sound, and the compressor has had its
    # RISE_KEEP / 2): the limiter may take no more than RISE_KEEP of them.
    arranged = (rises_from or plan_rises(_steps(pre), plan)) if plan else {}
    at = peak if peak is not None and 1.0 < peak < n / SR - 2.0 and not plan else None

    read: dict = {}

    def limiter_input() -> tuple[np.ndarray, np.ndarray]:
        """`pre` K-weighted and its 4x oversampled peaks, read once for
        each `pre` (the build cut below makes a new one)."""
        if read.get("of") is not pre:
            read.update({"of": pre, "k": _k(pre), "peaks": _oversampled_block_peaks(pre, 64)})
        return read["k"], read["peaks"]

    def land(level: float) -> np.ndarray:
        # The limiter aims a little under the ceiling; where the measured
        # true peak still lands over it (the gain is joined between blocks),
        # it runs again aiming lower by the excess, so the level lands where
        # it is asked and is never scaled down afterwards.
        kpre, peaks = limiter_input()
        aim = FOUR_CEILING - 0.3
        for _ in range(3):
            o = pre * _loudness_gain(kpre, peaks, n, level, aim, release=release)[None, :]
            over_by = true_peak(o) - (FOUR_CEILING - 0.1)
            if over_by <= 0.0:
                break
            aim -= over_by + 0.05
        return o

    level = t["lufs"]
    if arranged:
        # The loudest level up to the genre's that keeps them, read from the
        # limiter's gain alone (the true peak is settled once, after).
        kpre, peaks = limiter_input()

        def keeps(lv: float) -> bool:
            got = plan_rises(_steps(kpre * _loudness_gain(kpre, peaks, n, lv, FOUR_CEILING - 0.3,
                                                          release=release)[None, :], weighted=True), plan)
            return all(got[k] >= arranged[k] - RISE_KEEP for k in arranged)

        if not keeps(level):
            # Between the level where the limiter takes nothing and the genre's.
            lo = integrated(None, _steps(kpre, weighted=True)) + (FOUR_CEILING - 0.3) - true_peak(pre)
            hi = level
            level = min(lo, hi)
            for _ in range(6 if lo < hi else 0):
                mid = (lo + hi) / 2
                lo, hi, level = (mid, hi, mid) if keeps(mid) else (lo, mid, level)
    def range_level(top: float) -> float:
        """The loudest level up to `top` at which the limiter leaves the
        range at `range_floor` or more, read from its gain alone, as the
        rises are."""
        if not range_floor:
            return top
        kp, pk = limiter_input()

        def ranged(lv: float) -> bool:
            return lra_of(_steps(kp * _loudness_gain(kp, pk, n, lv, FOUR_CEILING - 0.3,
                                                     release=release)[None, :], weighted=True)) >= range_floor

        if ranged(top):
            return top
        # Where the limiter takes nothing (its own 4x peaks are the true peak).
        lo = integrated(None, _steps(kp, weighted=True)) + (FOUR_CEILING - 0.3) \
            - 20 * math.log10(max(float(pk.max()), 1e-9))
        if range_from is not None and lo < range_from < top:
            # A rung's clipper only lowers the peaks, so it keeps the range
            # at least as loud as the take's own master did.
            lo = range_from
        hi, got = top, min(lo, top)
        # Halved to within a quarter LU.
        while hi - lo > 0.25:
            mid = (lo + hi) / 2
            lo, hi, got = (mid, hi, mid) if ranged(mid) else (lo, mid, got)
        return got

    asked_level = level
    level = range_level(level)
    range_bound = level < asked_level - 0.05
    out = land(level)
    cut = 0.0
    for _ in range(3 if at is not None else 0):
        r, _ = rise(out, at)
        if r >= DROP_RISE - 0.3 or cut >= 6.0:
            break
        more = min(6.0 - cut, DROP_RISE + 0.3 - r)
        pre = pre * np.where(np.arange(n) < int(at * SR), 10 ** (-more / 20), 1.0)[None, :]
        cut += more
        # The build went down, so the range is wider: the level it keeps is
        # read again.
        level = range_level(asked_level)
        range_bound = level < asked_level - 0.05
        out = land(level)
    tp = true_peak(out)
    if tp > FOUR_CEILING - 0.05:
        out = out * 10 ** ((FOUR_CEILING - 0.1 - tp) / 20)
        tp = FOUR_CEILING - 0.1
    fade = min(n, int(0.02 * SR))
    out[:, -fade:] *= np.linspace(1, 0, fade)[None, :]
    steps = _steps(out)
    after = band_levels(out)
    done.update(style=style, chain="four", buildCut=round(cut, 1), lufs=round(integrated(out, steps), 1),
                target=t["lufs"], short=round(max(0.0, t["lufs"] - integrated(out, steps)), 1), truePeak=round(tp, 1),
                # What the compressor (done["compressor"]["eqMoved"]) and
                # everything after the EQ moved the balance it set (dB).
                eqMoved=round(max(abs(after[b] - eq_bands[b]) for b in eq_bands if eq_bands[b] > -45.0), 1),
                punch=round(punch(out), 1), targetPunch=t["micro"], clip=clip, stages=(staged_x, stages),
                rangeFloor=round(range_floor, 2) if range_floor else None, lra=round(lra_of(steps), 1),
                rangeBound=range_bound)
    if at is not None:
        r, gap = rise(out, at, steps)
        done.update(rise=round(r, 1), loudestGap=round(gap, 1))
    if arranged:
        got = plan_rises(steps, plan)
        # Each rise as the EQ left it, as it reached the limiter, and as it
        # came out.
        done["rises"] = {k: [round(eq_rises[k], 1), round(arranged[k], 1), round(got[k], 1)] for k in arranged}
    return out, done


# ---------------------------------------------------------------- short of the genre's loudness

# Short of its genre's loudness by more than this (LU), a take is mastered
# again down the rungs of SHAPE_RUNGS.
SHAPE_SHORT = 0.4
# The rungs tried in turn, gentlest first, until one lands within
# SHAPE_SHORT: how far each stem's peaks may stand over its own body (dB,
# none: the stems are not split for it), the limiter's release, and how far
# the limiter's clipper takes the loudest peak down before the limiter runs
# (dB, `clip_peaks`).
#
# The clipper comes first. Measured 2026-12-06 on the 13 genre request set
# (sets/prod-raw, mastered from its stems): a clipper with its line 4.5 dB
# under the loudest peak changed a take by 26 to 33 dB under it, where
# shaping the drum stem alone changed it by 13 to 19 dB under, and it costs
# the punch less, since a peak a few samples long is most of the true peak
# and little of the 10 ms the punch reads. With it every genre lands within
# SHAPE_SHORT, inside its punch, rise and lurch bars, where the stem rungs
# alone had left energetic 1.0, epic 1.1 and fun 1.6 LU short (2026-12-04),
# and five genres the stems had brought there (dark epic, electronic,
# emotional and heroic epic) now need no stem shaped at all.
#
# Drum heavy hits (energetic, emotional epic) need only their drums; dense
# ones (epic, electronic, dark epic) have their loudest peaks in the bass
# and chords too (47 and 32 per cent of an epic hit's), so the deeper rungs
# take those as well, and a 30 ms release lets a hit's body back up between
# its beats (80 ms held a dense hit down the whole way).
#
# The last rung clips deeper, on the master alone: it changes the take by 22
# to 27 dB under it (4.5 dB: 26 to 33), so it is tried only once nothing
# gentler lands. Fun needs it: its clipper alone at 4.5 took its hit under
# HIT_KEEP and every stem rung lifted its entrance into the build into a
# lurch.
SHAPE_RUNGS = (({}, LIMIT_RELEASE, 3.0),
               ({}, LIMIT_RELEASE, 4.5),
               ({"drums": 4.0}, LIMIT_RELEASE, 4.5),
               ({"drums": 2.0}, 0.03, 4.5),
               ({"drums": 3.0, "bass": 4.0, "chords": 4.0}, LIMIT_RELEASE, 4.5),
               ({"drums": 2.0, "bass": 3.0, "chords": 3.0}, 0.03, 4.5),
               ({}, LIMIT_RELEASE, 6.0))
SHAPE_AT_ONCE = 2
# A planned hit that stood this far over its build (LU) as the take's own
# master left it is never taken under it by a rung: shape.HIT_DB, the bar a
# reel cue's hit is held to (on 2026-12-06 the clipper alone took fun's hit
# from 1.5 to 1.4, inside RISE_KEEP but under the bar).
HIT_KEEP = 1.5
# The clipper's knee: from this far under its top a tanh bends the wave
# toward it, never cutting it square.
CLIP_KNEE = 1.5
# A peak is held against its stem's level over this long, and rounded off
# from this far under its cap (a tanh knee), never cut square.
SHAPE_BODY = 0.4
SHAPE_KNEE = 3.0
# The punch (production.py's micro: the loudest 10 ms of each second over
# that second) a rung may cost: never under the genre's references by more
# than this, or under what the take had if it was already there.
PUNCH_KEEP = 1.5


def punch(x: np.ndarray) -> float:
    """How far the loudest 10 ms of each second stand over that second (dB,
    the median over the take's sounding seconds), as
    Scripts/music-score/production.py reads the references' "micro"."""
    mono = x.mean(axis=0).astype(np.float64)
    b = int(0.01 * SR)
    nb = len(mono) // b
    p = (mono[: nb * b].reshape(nb, b) ** 2).mean(axis=1)
    ns = nb // 100
    if ns == 0:
        return 0.0
    p = p[: ns * 100].reshape(ns, 100)
    mean = p.mean(axis=1)
    keep = mean > mean.max() * 10 ** (-30 / 10)
    v = 10 * np.log10(np.maximum(p.max(axis=1), 1e-20) / np.maximum(mean, 1e-20))
    return float(np.median(v[keep])) if keep.any() else 0.0


def shape_peaks(x: np.ndarray, over_db: float, body: float = SHAPE_BODY, knee: float = SHAPE_KNEE) -> np.ndarray:
    """`x` (channels, samples) with every peak more than `over_db` over its
    own level (RMS over `body` seconds) rounded off: from `knee` dB under
    that cap a tanh bends it toward the cap, 4x oversampled so the rounding
    makes no aliasing of its own. Under the knee nothing moves, so a held
    note (3 dB over its level) is left alone by a cap over 6 dB, and
    rounded a little, as a saturator would, by a lower one. Read 10 s at a
    time, so a four minute cue never makes a gigabyte of oversampled audio."""
    n = x.shape[1]
    blk = 64
    nb = -(-n // blk)
    pw = np.pad((x ** 2).mean(axis=0), (0, nb * blk - n)).reshape(nb, blk).mean(axis=1)
    w = max(1, int(body * SR / blk))
    # Averaged over the blocks there are, so the take's first and last
    # moments are not read as quieter than they are.
    count = np.convolve(np.ones(nb), np.ones(w), mode="same")
    level = np.sqrt(np.convolve(pw, np.ones(w), mode="same") / count + 1e-12)
    level = np.interp(np.arange(n), (np.arange(nb) + 0.5) * blk, level)
    top = level * 10 ** (over_db / 20)
    bend = top * 10 ** (-knee / 20)
    return _bend(x, bend, top)


def _bend(x: np.ndarray, bend: np.ndarray, top: np.ndarray) -> np.ndarray:
    """`x` (channels, samples) 4x oversampled, every sample over `bend`
    (per sample, linear) rounded by a tanh toward `top`, and back: so the
    rounding makes no aliasing of its own. Read 10 s at a time, so a four
    minute cue never makes a gigabyte of oversampled audio."""
    n = x.shape[1]
    out = np.empty_like(x)
    hop, edge = 10 * SR, 4096
    for a in range(0, n, hop):
        lo, hi = max(0, a - edge), min(n, a + hop + edge)
        m = fast_len(hi - lo)
        seg = np.pad(x[:, lo:hi], ((0, 0), (0, m - (hi - lo))))
        up = np.fft.irfft(np.fft.rfft(seg, axis=1), n=4 * m, axis=1) * 4
        k = np.repeat(np.pad(bend[lo:hi], (0, m - (hi - lo)), mode="edge"), 4)
        room = np.repeat(np.pad(top[lo:hi] - bend[lo:hi], (0, m - (hi - lo)), mode="edge"), 4)
        mag = np.abs(up)
        over = mag > k
        mag = np.where(over, k + room * np.tanh((mag - k) / np.maximum(room, 1e-12)), mag)
        up = np.sign(up) * mag
        back = np.fft.irfft(np.fft.rfft(up, axis=1)[:, : m // 2 + 1], n=m, axis=1) / 4
        out[:, a:min(n, a + hop)] = back[:, a - lo:min(n, a + hop) - lo]
    return out


def clip_peaks(x: np.ndarray, down_db: float, knee: float = CLIP_KNEE) -> np.ndarray:
    """The limiter's clipper: `x` (channels, samples) with every (4x
    oversampled) peak over a line `down_db` under its loudest rounded off
    toward that line by a tanh from `knee` dB under it. The tanh only nears
    its line, so the true peak comes down about 1 dB less than `down_db`
    (measured 2026-12-06 on generated takes: 3.5 to 3.6 dB for 4.5). A peak
    a few samples long is most of the true peak and little of the music's
    level, so this takes off what the limiter would otherwise duck the whole
    hit for."""
    n = x.shape[1]
    top = 10 ** ((true_peak(x) - down_db) / 20)
    return _bend(x, np.full(n, top * 10 ** (-knee / 20)), np.full(n, top))


def _shaped_masters(x: np.ndarray, stems_of, f: np.ndarray, nfft: int, style: str, peak, plan, steady,
                    first: tuple[np.ndarray, dict]) -> tuple[np.ndarray, dict]:
    """The take mastered again down the rungs of SHAPE_RUNGS, gentlest
    first, two at a time, until one lands within SHAPE_SHORT of its genre's
    loudness (that one is kept, else the nearest). The clipper's rungs run
    on the take as it left the first three stages, so only the limiter runs
    again; a rung that shapes stems asks `stems_of()` for them (each
    (channels, samples), adding back to `x`, or None when there are none,
    when it and every rung after it is passed over), once. A rung counts
    only when it costs neither the punch (PUNCH_KEEP) nor a planned rise
    (RISE_KEEP, against the take as it reached the limiter unshaped, and
    never under HIT_KEEP where the take's own master met it) and brings no
    lurch its own master did not have; the take's own master is kept when
    none does."""
    best, bd = first
    base = bd
    staged = base["stages"]
    floor = min(base.get("punch", 0.0), base.get("targetPunch", 0.0) - PUNCH_KEEP) - 0.05
    # The rises the limiter keeps are the take's own, unshaped: shaping
    # takes a little off a hit too, and the limiter may take only the rest.
    keep = {k: v[1] for k, v in base.get("rises", {}).items()} or None
    asked: list = []
    import shape  # here, not at the top: shape reads masters, never the other way

    def lurches(out: np.ndarray) -> int:
        # The steps shape.clarity reads as a lurch (a 3 s loudness moving
        # more than shape.STEP_DB in 2 s outside a planned hit or the
        # ending), as production.py's bars read them: on 2026-12-06 a rung
        # that brought fun to its loudness took its entrance into the build
        # from a 3.6 dB step to 4.1.
        c = shape.clarity(out.T, plan, bars=plan[0].get("bars")) if plan else shape.clarity(out.T, steady=True)
        return len(c["lurches"])

    own_lurches = lurches(best)

    def rung(r: tuple) -> tuple[np.ndarray, dict]:
        caps, release, clip = r
        if not caps:
            return master_four(staged[0], f, nfft, style, peak, plan, steady, release=release,
                               staged=staged, rises_from=keep, clip=clip, range_floor=base.get("rangeFloor"),
                               range_from=base["lufs"] if base.get("rangeBound") else None)
        # Shaped before the EQ: measured 2026-12-04, shaping the stems after
        # the compressor (only the limiter run again) cost more punch and
        # left energetic 4.0 LU short, where this way it is 1.6.
        mix = np.zeros_like(x)
        for name, part in asked[0].items():
            mix += shape_peaks(part, caps[name]) if name in caps else part
        return master_four(mix, f, nfft, style, peak, plan, steady, release=release, rises_from=keep, clip=clip,
                           range_floor=base.get("rangeFloor"))

    # Two at a time (numpy's FFTs and reductions let go of the interpreter):
    # measured 2026-12-04 on a 60 s take, the four stem rungs took 17.7 s
    # one by one, 10.5 s two at a time and 7.5 s all at once, and each
    # master held about 0.9 GB while it ran, so two is the most this adds to
    # the music tools' footprint while the music model is still loaded.
    from concurrent.futures import ThreadPoolExecutor
    tried = []
    rungs = list(SHAPE_RUNGS)
    with ThreadPoolExecutor(max_workers=SHAPE_AT_ONCE) as pool:
        while rungs and bd["short"] > SHAPE_SHORT:
            pair = rungs[:SHAPE_AT_ONCE]
            if any(r[0] for r in pair) and not asked:
                asked.append(stems_of())
            if any(r[0] for r in pair) and not asked[0]:
                pair = [r for r in pair if not r[0]]
                rungs = []
            else:
                rungs = rungs[SHAPE_AT_ONCE:]
            for (caps, release, clip), (out, done) in zip(pair, pool.map(rung, pair)):
                got = done.get("rises", {})
                rises_ok = all(got.get(k, [0, 0, 99])[2] >= v - RISE_KEEP - 0.05
                               for k, v in (keep or {}).items())
                had = base.get("rises", {}).get("hit", [0, 0, -99])[2]
                rises_ok = rises_ok and got.get("hit", [0, 0, 99])[2] >= min(had, HIT_KEEP) - 0.05
                lurched = lurches(out)
                ok = done["punch"] >= floor and rises_ok and lurched <= own_lurches
                tried.append({"caps": caps, "release": release, "clip": clip, "short": done["short"],
                              "punch": done["punch"], "lurches": lurched, "kept": False})
                # The gentlest rung that lands is kept; short of that, the nearest.
                if ok and bd["short"] > SHAPE_SHORT and done["short"] < bd["short"] - 0.1:
                    best, bd = out, done
                    for t_ in tried:
                        t_["kept"] = False
                    tried[-1]["kept"] = True
                    bd["peaksShaped"] = {"caps": caps, "release": release, "clip": clip}
    bd["shapeTried"] = tried
    bd["shortUnshaped"] = base["short"]
    bd["lurchesUnshaped"] = own_lurches
    return best, bd


def master(y: np.ndarray, peak: float | None = None, shaped: bool = False,
           plan: list[dict] | None = None, steady: bool = False, words: str = "",
           chain: bool | str = "four", parts=None) -> tuple[np.ndarray, dict]:
    """The whole stage. `chain` "four" (every take since 2026-12-02): four
    stages matched to the references of the kind of music `words` asks for
    (`master_four`). "produced" (or True): the chain before it, kept so the
    two can be heard side by side on the Listen page (the per part stages of
    produce.py, two EQs, five compressors, -14 LUFS for every kind). False:
    the master before that, one average curve and no parts. `y` is (samples, channels) or (samples,) float audio
    at 44.1 kHz, as the generator writes it; answers the same shape and what
    was done. `shaped` (or a `plan`, shape.py) is a take already arranged to
    an energy plan: its quiet passages are the plan's, so the range lift that
    brings quiet passages up is left out, so are the drop ride and the glue
    compressor, and the low end's compressor works only on its loudest few
    per cent. Nothing rides its level: a held back section is quieter only by
    the parts it leaves out (shape.arrange). `steady`
    is music asked to stay even (no peak, no plan): held to its median
    level by a slow two way ride instead of the range lift. `parts` is the
    take's stems (name to (samples, channels), adding back to `y`) or what
    answers them for `y` (split.Splitter): asked for only when the four
    stage master stops more than SHAPE_SHORT under the genre's loudness,
    when their peaks are shaped before the sum (`_shaped_masters`)."""
    shaped = shaped or bool(plan)
    steady = steady and not shaped and peak is None
    mono_in = y.ndim == 1
    x = np.stack([y, y]) if mono_in else y.T.astype(np.float64)
    n = x.shape[1]
    if n < SR:
        return y, {}
    nfft = _nfft(n)
    f = _freqs(nfft)
    if chain == "four":
        style = produce.style_of(words)
        out, done = master_four(x, f, nfft, style, peak, plan, steady)
        # Short of it (the range keep included): the rungs shape the peaks
        # and clip, each of them held to the same keep.
        if done["short"] > SHAPE_SHORT:
            def stems_of() -> dict | None:
                if parts is None or mono_in:
                    return None
                stems = parts(y) if callable(parts) else parts
                stems = {k: np.asarray(v, dtype=np.float64).T for k, v in (stems or {}).items()}
                return stems if stems and all(v.shape == x.shape for v in stems.values()) else None

            out, done = _shaped_masters(x, stems_of, f, nfft, style, peak, plan, steady, (out, done))
        done.pop("stages", None)
        out = out.astype(np.float32)
        return (out[0] if mono_in else out.T), done
    style, produced = None, {}
    if chain:
        # The part chain and this kind of music's settings (produce.py).
        style = produce.style_of(words)
        st = produce.settings(style)
        x, produced = produce.parts(x, style)
        mag, gains = eq_curve(x, f, st["curve"], st["eq"], st["most"])
    else:
        mag, gains = eq_curve(x, f)
    x = _filter(x, mag, nfft)
    x = low_end(x, f, nfft, *((95.0, 1.5) if shaped else ()))
    if chain:
        # In place of the glue: a multiband compressor over its loudest few
        # per cent (so a plan's builds stay under its hits), saturation for
        # density, and a wider top.
        x = produce.multiband(x, st["squeeze"])
        x = produce.warmth(x, st["warmth"])
        x = produce.widths(x, st["air"])
        # What the stages after the EQ moved (the low end's compressor, the
        # bass's overtones, the saturation) set right: a second, small EQ the
        # rest of the way to the curve.
        mag2, again = eq_curve(x, f, st["curve"], st["settle"], st["most"] / 2)
        x = _filter(x, mag2, nfft)
        gains = {b: gains[b] + again[b] for b in gains}
    else:
        x = glue(x) if not shaped else x
    x, lifted = level_range(x) if not (shaped or steady) else (x, 0.0)
    evened = 0.0
    if steady:
        x, evened = hold_steady(x)
    x, side_gain = mono_guard(x) if chain else narrow(x)
    cut = took = 0.0
    if peak is not None and 1.0 < peak < n / SR - 2.0:
        x, cut, took = ride(x, peak)
    stepped = 0.0
    if chain:
        x, stepped = even_steps(x, plan, peak if peak is not None and 1.0 < peak < n / SR - 2.0 else None)
    pre = x
    held = 0.0
    if plan:
        # A planned take is mastered as it was arranged: nothing pushes its
        # held back sections down to win back what the limiter took off its
        # hits (until 2026-11-30 up to 8 dB did, a level ride the user heard
        # as the volume jumping), so its hits only come out a little nearer
        # its builds.
        out = _to_loudness(pre, n)
    for _ in range(0 if plan else 3):
        out = _to_loudness(pre, n)
        if peak is None or not 1.0 < peak < n / SR - 2.0:
            break
        # The limiter takes most from the loudest passage, the drop: if
        # that took the rise under 3 dB, the build goes down by the rest.
        r, _ = rise(out, peak)
        if r >= DROP_RISE - 0.3 or cut >= 6.0:
            break
        more = min(6.0 - cut, DROP_RISE + 0.3 - r)
        pre = pre * np.where(np.arange(n) < int(peak * SR), 10 ** (-more / 20), 1.0)[None, :]
        cut += more
    # A last guard: the measured true peak at or under the ceiling (the
    # gain is joined between blocks, so a sample can sit a hair over).
    tp = true_peak(out)
    if tp > CEILING_DBTP - 0.05:
        out = out * 10 ** ((CEILING_DBTP - 0.1 - tp) / 20)
        tp = CEILING_DBTP - 0.1
    # Keep the file's last samples ending on silence, as the generator left them.
    fade = min(n, int(0.02 * SR))
    out[:, -fade:] *= np.linspace(1, 0, fade)[None, :]
    steps = _steps(out)
    done = {"eq": {b: round(v, 1) for b, v in gains.items()}, "sideGain": round(side_gain, 2),
            **({"style": style, "produced": produced, "steps": round(stepped, 1)} if chain else {}),
            "buildCut": round(cut, 1), "afterDropCut": round(took, 1),
            "rangeLift": round(lifted, 1), "evened": round(evened, 1), "heldBack": round(held, 1), "lufs": round(integrated(out, steps), 1), "truePeak": round(tp, 1)}
    if peak is not None:
        r, gap = rise(out, peak, steps)
        done.update(rise=round(r, 1), loudestGap=round(gap, 1))
    out = out.astype(np.float32)
    return (out[0] if mono_in else out.T), done
