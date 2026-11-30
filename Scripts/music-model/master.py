"""The mix and master stage every generated track passes through before it
reaches the person: what a mastering engineer does to a cue before it goes
under a product film, done the same way on any music.

1. Corrective EQ toward the tonal balance of real production music (the
   median of the reference cues `Scripts/music-score/score.sh calibrate`
   measured), part of the way and within a few dB, so a muddy take is
   cleared and a dull one opened up without erasing what it is.
2. Low end: below 120 Hz made mono (it carries no width a listener hears and
   costs a mono sum) and held steady by a slow compressor of its own.
3. Glue: a gentle 2:1 compressor over the whole mix, slow attack so drums keep
   their snap.
4. Range: passages far under the loud level brought up slowly (2:1 beyond
   6 LU under it), so a build lifts with purpose instead of wandering.
5. Width: side narrowed when a mono sum would lose too much.
6. The asked moment stays the biggest: the build stays at least DROP_RISE
   under the drop and nothing after the drop is louder than it (a fader ride,
   applied before the limiter so the limiter never flattens the build).
7. Loudness: to TARGET_LUFS integrated (BS.1770, gated), then a true peak
   limiter (4x oversampled, look-ahead) to CEILING_DBTP, iterated so the
   level lands within a tenth of a LU whatever the take's crest.

Pure numpy (BSD): it ships with the music tools the app already installs, is
deterministic, and takes about a second for a minute of music.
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
    return 20 * math.log10(max(float(_oversampled_block_peaks(y, 64).max()), 1e-9))


def _oversampled_block_peaks(y: np.ndarray, block: int) -> np.ndarray:
    """The 4x oversampled peak of every `block` samples, over both channels."""
    n = y.shape[1]
    nb = int(math.ceil(n / block))
    x = np.pad(y, ((0, 0), (0, nb * block - n)))
    up = np.fft.irfft(np.fft.rfft(x, axis=1), n=4 * x.shape[1], axis=1) * 4
    return np.abs(up).reshape(y.shape[0], nb, 4 * block).max(axis=2).max(axis=0)


# ---------------------------------------------------------------- the stages

def band_levels(y: np.ndarray) -> dict:
    mono = y.mean(axis=0)
    p = np.abs(np.fft.rfft(mono)) ** 2
    f = np.fft.rfftfreq(len(mono), 1.0 / SR)
    total = p[(f >= 20) & (f <= 16000)].sum()
    return {name: 10 * math.log10(max(p[(f >= lo) & (f < hi)].sum(), 1e-20) / max(total, 1e-20))
            for name, lo, hi in BANDS}


def eq_curve(y: np.ndarray, f: np.ndarray, curve: dict | None = None, strength: float = EQ_STRENGTH,
             most: float | None = None) -> tuple[np.ndarray, dict]:
    """The corrective EQ for `y` as a smooth gain over frequency, and its
    per-band gains in dB, toward `curve` (one kind of music's tonal balance;
    every kind's by default). Band shares move together (raising one lowers
    the others' share), so the gains are found over a few rounds. `most`
    widens the limits: cuts to -most, boosts to three quarters of it (the
    sub to half: a boost there finds rumble, not music)."""
    CURVE_ = curve or CURVE
    limits = EQ_MOST if most is None else {
        b: (-most, most * (0.5 if b == "sub" else 0.75)) for b in CURVE}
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
    tail = min(seconds - 3.0, ends[0]["start"]) if ends else seconds - 3.0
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


def _limiter_gain(peaks: np.ndarray, level: float, ceiling: float, block: int, n: int) -> np.ndarray:
    """The per-sample gain of a true peak limiter for a signal whose 4x
    oversampled block peaks are `peaks`, played at `level` (linear): 6 ms
    look-ahead, 80 ms release; at any block it is never more than that
    block needs."""
    need = np.minimum(1.0, ceiling / np.maximum(peaks * level, 1e-12))
    if need.min() >= 1.0:
        return np.ones(n)
    L = 4
    gmin = np.lib.stride_tricks.sliding_window_view(np.pad(need, L, mode="edge"), 2 * L + 1).min(axis=1)
    smooth = np.lib.stride_tricks.sliding_window_view(np.pad(gmin, L, mode="edge"), 2 * L + 1).mean(axis=1)
    rel = 1 - math.exp(-block / SR / 0.08)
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


def _to_loudness(pre: np.ndarray, n: int) -> np.ndarray:
    """Gain to the target, the limiter, and the gain corrected by what the
    limiter took, until the level lands. The limiter's gain moves slowly next
    to the K-weighting's response, so each try's loudness is read from the
    weighted signal times that gain rather than weighted again."""
    kpre = _k(pre)
    block = 64
    peaks = _oversampled_block_peaks(pre, block)
    ceiling = 10 ** (LIMIT_AT / 20)
    g = TARGET_LUFS - integrated(pre, _steps(kpre, weighted=True))
    for _ in range(6):
        gain = _limiter_gain(peaks, 10 ** (g / 20), ceiling, block, n) * 10 ** (g / 20)
        miss = TARGET_LUFS - integrated(None, _steps(kpre * gain[None, :], weighted=True))
        if abs(miss) < 0.05:
            break
        g += miss
    return pre * gain[None, :]


def master(y: np.ndarray, peak: float | None = None, shaped: bool = False,
           plan: list[dict] | None = None, steady: bool = False, words: str = "",
           chain: bool = True) -> tuple[np.ndarray, dict]:
    """The whole stage. `y` is (samples, channels) or (samples,) float audio
    at 44.1 kHz, as the generator writes it; answers the same shape and what
    was done. `shaped` (or a `plan`, shape.py) is a take already arranged to
    an energy plan: its quiet passages are the plan's, so the range lift that
    brings quiet passages up is left out, so are the drop ride and the glue
    compressor, and the low end's compressor works only on its loudest few
    per cent. Nothing rides its level: a held back section is quieter only by
    the parts it leaves out (shape.arrange). `steady`
    is music asked to stay even (no peak, no plan): held to its median
    level by a slow two way ride instead of the range lift."""
    shaped = shaped or bool(plan)
    steady = steady and not shaped and peak is None
    mono_in = y.ndim == 1
    x = np.stack([y, y]) if mono_in else y.T.astype(np.float64)
    n = x.shape[1]
    if n < SR:
        return y, {}
    nfft = _nfft(n)
    f = _freqs(nfft)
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
