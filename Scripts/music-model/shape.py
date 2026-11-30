"""The shape of a reel cue: an energy plan over its length, the arrangement
that plays the plan from ONE generation, and the numbers that say whether a
track has a shape at all.

The user, 2026-11-29: the music "does not sound dynamic ... no buildups,
reveals", and on cues joined from two generations: "as if it was doing music
format A until time X came along and then it did B". So a track with a cue is
one generation from one description and one seed over its whole length, and
the cue changes how that same music is ARRANGED, never what it is:

* The plan (`plan`): open, build, hit on the cue, breakdown, rebuild, lift,
  on the take's own bar lines. A cue late in the track becomes the lift and a
  first hit lands earlier, so there is always a reveal, a breath and a bigger
  last lift when there is room for them.
* The arrangement (`arrange`): per section the drums (the percussive part of
  the sound, split from the sustained part by median filtering, the standard
  harmonic and percussive split), the bass (below 120 Hz) and the top (a low
  pass that opens through a build) are held back or let in, with a level
  ride on top. Every note, chord and tempo is the generation's own.
* Risers into each hit and an impact on it (`riser`, `impact`), synthesised
  per request from noise and a falling sine: a technique, no stored sounds.

`report` measures any audio file the same way (references, before, after):
3 s loudness every 3 s, the quiet to loud range, every rise of 6 dB within
2 s and whether it was prepared and landed on a bar line, the same at half a
second on 400 ms loudness, and arrangement density per bar (onsets and
active bands), so a track cannot pass by turning the volume up and down on
the same texture. Pure numpy: it ships beside master.py in the music tools.

    <music tools python> Scripts/music-model/shape.py <file.wav|folder> [--bpm 120] [--cue 20] [--prompts prompts.json] [--json out.json]
"""
from __future__ import annotations

import json
import math
import os
import sys
import wave

import numpy as np

SR = 44_100
N_FFT = 2048
HOP = 512

# ---------------------------------------------------------------- the plan's numbers

# What each kind of section holds back: the low pass's corner (Hz, None for
# open), the drums (dB on the percussive part) and the bass (dB below 120 Hz),
# and the loudness it is ridden to against the hit (`level`, dB). Builds ride
# from the section before them to the state under the section they lead
# into (BUILT before a hit or lift, GROOVE before a groove); hits and lifts
# land full on their downbeat.
OPEN = {"level": -11.0, "lp": 1800.0, "drums": -14.0, "bass": -8.0}
# A build that follows a full section starts pulled back to this.
PULL = {"level": -12.5, "lp": 1500.0, "drums": -14.0, "bass": -8.0}
GROOVE = {"level": -6.0, "lp": 9000.0, "drums": -3.0, "bass": -2.0}
BREAKDOWN = {"level": -9.5, "lp": 1100.0, "drums": -18.0, "bass": -7.0}
BUILT = {"level": -5.0, "lp": 5000.0, "drums": -8.0, "bass": -5.0}
HIT = {"level": 0.0, "lp": None, "drums": 0.0, "bass": 0.0}
LIFT = {"level": 1.0, "lp": None, "drums": 0.0, "bass": 0.0}
STATES = {"open": OPEN, "groove": GROOVE, "breakdown": BREAKDOWN, "hit": HIT, "lift": LIFT}
# The most the level ride raises or lowers the music, and how long a stretch
# it reads the music's own level over (it never evens out a bar's dynamics).
RIDE_MOST = (-18.0, 9.0)
RIDE_BARS = 2.0
# A riser's loudness at its end against the music at full, and an impact's.
RISER_DB = -10.0
IMPACT_DB = -5.0

# The shape a reel cue is held to (the task's bar): the quietest 3 s at least
# RANGE_DB under the loudest, the hit HIT_DB over the 4 bars before it, the
# breakdown BREAK_DB under the hit, the last lift no quieter than the first hit.
RANGE_DB = 10.0
HIT_DB = 6.0
# The same music either side of the cue: the chroma of the 8 bars before
# against the 8 after at least the 10th percentile of 26 real sizzle cues
# across their biggest rise (measured 2026-11-30: median 0.89, p10 0.77).
SAME_CHROMA = 0.77
BREAK_DB = 6.0
# How long a breakdown and its rebuild last together, at least (s).
BREATH = 9.5


def downbeats(y: np.ndarray, beats: list[float], seconds: float) -> list[float]:
    """Bar lines at the beat grid's spacing, phased by the kick: of every
    start within a bar (10 ms apart), the one whose beats, and most of all
    whose first beats, carry the most low onsets (below 200 Hz). The beat
    grid's own phase is not trusted: on bright music it can sit on the hats'
    off beats."""
    if len(beats) < 8:
        return list(beats)
    beat = beats[1] - beats[0]
    bar = 4 * beat
    mono = _mono(y)
    S = np.abs(_stft(mono))
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR)
    low = np.log1p(S[:, f < 200]).sum(axis=1)
    flux = np.r_[0.0, np.maximum(np.diff(low), 0)]
    # Each frame credited with the strongest onset within 30 ms of it.
    pad = np.pad(flux, 2)
    flux = np.lib.stride_tricks.sliding_window_view(pad, 5).max(axis=1)
    rate = SR / HOP

    def strength(t0: float, step: float) -> float:
        idx = (np.arange(t0, seconds, step) * rate).astype(int)
        idx = idx[idx < len(flux)]
        return float(flux[idx].mean()) if len(idx) else 0.0

    best, phase = -1.0, 0.0
    for p in np.arange(0.0, bar, 0.01):
        v = 2.0 * strength(p, bar) + strength(p % beat, beat)
        if v > best:
            best, phase = v, float(p)
    return [round(float(t), 3) for t in np.arange(phase, seconds + 1e-6, bar)]


def plan(seconds: float, cue: float | None, bars: list[float]) -> list[dict]:
    """The sections of a reel cue `seconds` long whose big moment is `cue`,
    on the bar lines `bars`. Answers [] when there is no room for a shape
    (a cue in the first two bars, or fewer than six bars in all). The
    section on the cue carries `"cue": true`."""
    if cue is None or len(bars) < 6:
        return []
    bar = bars[1] - bars[0]
    n = len(bars)
    c = int(np.argmin([abs(b - cue) for b in bars]))
    if c < 2:
        return []
    after = int((seconds - bars[c]) / bar)  # whole bars after the cue

    def section(kind, a, b):
        s = {"kind": kind, "start": round(bars[a], 3) if a > 0 else 0.0,
             "end": round(bars[b] if b < n else seconds, 3)}
        if a == c and kind in ("hit", "lift"):
            s["cue"] = True
        return s

    def before(at):
        """From the start to the bar `at`, where a hit lands: an open and a
        build of at least BREATH s (so the 6 s before the hit are heard
        climbing), with a groove between them when the open would run over
        6 bars (a reel never sits filtered for half a minute)."""
        build = min(at, max(2, math.ceil(BREATH / bar)))
        room = at - build
        if room <= 6:
            return ([section("open", 0, room)] if room > 0 else []) + [section("build", room, at)]
        opening = max(2, min(4, room // 4))
        rise = 2
        return [section("open", 0, opening), section("build", opening, opening + rise),
                section("groove", opening + rise, room), section("build", room, at)]

    # A breakdown and its rebuild last at least BREATH s together, so the
    # rise into the lift is heard coming (the 6 s before it climb, read on
    # 3 s loudness, clear of the hit before).
    breath = max(4, math.ceil(BREATH / bar))
    rebuild = max(2, breath // 2)
    down = breath - rebuild
    if after >= breath + 5:
        # Hit on the cue, breathe, lift bigger to the end; the lift gets
        # its room first, so it is heard before the ending rings out.
        lift = max(3, round(after * 0.35))
        if after - lift - down - rebuild >= 6:
            down += 1
        hit = after - lift - down - rebuild
        if hit < 2:
            lift -= 2 - hit
            hit = 2
        if hit > 8:
            lift += hit - 8
            hit = 8
        return before(c) + [section("hit", c, c + hit), section("breakdown", c + hit, c + hit + down),
                            section("rebuild", c + hit + down, c + hit + down + rebuild),
                            section("lift", c + hit + down + rebuild, n)]
    if c >= breath + 2 + math.ceil(BREATH / bar):
        # A late cue is the lift: a first hit before it, a breakdown, and
        # the cue lands bigger.
        hit = max(2, min(4, c - breath - math.ceil(BREATH / bar)))
        first = c - breath - hit
        return before(first) + [section("hit", first, first + hit),
                                section("breakdown", first + hit, first + hit + down),
                                section("rebuild", c - rebuild, c), section("lift", c, n)]
    return before(c) + [section("lift", c, n)]


def default_cue(seconds: float) -> float:
    """Where the first big moment of a reel goes when the edit names none:
    three tenths of the way in (the 26 sizzle references come within 3 dB of
    their loud level a median 26 per cent into their first minute), at
    least 4 s in."""
    return max(4.0, 0.3 * seconds)


# ---------------------------------------------------------------- spectra

def _mono(y: np.ndarray) -> np.ndarray:
    if y.ndim == 1:
        return y.astype(np.float64)
    return y.mean(axis=1 if y.shape[1] <= 2 else 0).astype(np.float64)


def _window() -> np.ndarray:
    return np.hanning(N_FFT + 1)[:-1]


def _stft(x: np.ndarray) -> np.ndarray:
    pad = N_FFT // 2
    xp = np.pad(x, (pad, pad + N_FFT))
    frames = np.lib.stride_tricks.sliding_window_view(xp, N_FFT)[::HOP]
    n = 1 + len(x) // HOP
    return np.fft.rfft(frames[:n] * _window(), axis=1).astype(np.complex64)


def _istft(X: np.ndarray, length: int) -> np.ndarray:
    w = _window()
    frames = np.fft.irfft(X, n=N_FFT, axis=1) * w
    pad = N_FFT // 2
    out = np.zeros(len(X) * HOP + N_FFT)
    norm = np.zeros_like(out)
    for i, fr in enumerate(frames):
        out[i * HOP:i * HOP + N_FFT] += fr
        norm[i * HOP:i * HOP + N_FFT] += w * w
    out /= np.maximum(norm, 1e-8)
    return out[pad:pad + length]


def _median_filter(S: np.ndarray, width: int, axis: int) -> np.ndarray:
    """Median over `width` along `axis` of a frames x bins array, in chunks."""
    half = width // 2
    out = np.empty_like(S)
    if axis == 0:
        P = np.pad(S, ((half, half), (0, 0)), mode="edge")
        for a in range(0, len(S), 256):
            b = min(len(S), a + 256)
            out[a:b] = np.median(np.lib.stride_tricks.sliding_window_view(P[a:b + 2 * half], width, axis=0), axis=-1)
    else:
        P = np.pad(S, ((0, 0), (half, half)), mode="edge")
        for a in range(0, len(S), 256):
            b = min(len(S), a + 256)
            out[a:b] = np.median(np.lib.stride_tricks.sliding_window_view(P[a:b], width, axis=1), axis=-1)
    return out


def percussive_mask(S: np.ndarray) -> np.ndarray:
    """The share of each bin that is drums (a click across frequency) rather
    than sustained sound (a line across time): the harmonic and percussive
    median split, soft."""
    H = _median_filter(S, 17, axis=0)
    P = _median_filter(S, 17, axis=1)
    return (P * P / np.maximum(H * H + P * P, 1e-12)).astype(np.float32)


# ---------------------------------------------------------------- the arrangement

def _states(sections: list[dict]) -> list[tuple[dict, dict]]:
    """Each section's state at its start and at its end."""
    out = []
    prev = OPEN
    for i, s in enumerate(sections):
        if s["kind"] in ("build", "rebuild"):
            nxt = sections[i + 1]["kind"] if i + 1 < len(sections) else "lift"
            # A build that starts the track (a short reel, no room for an
            # open) starts as far back as a build after a hit does, so its
            # first 3 s are as quiet as an open's.
            start = PULL if i == 0 else prev if prev in (OPEN, BREAKDOWN, PULL) else PULL
            out.append((start, GROOVE if nxt == "groove" else BUILT))
        else:
            st = STATES[s["kind"]]
            out.append((st, st))
        prev = out[-1][1]
    return out


def _tracks(sections: list[dict], times: np.ndarray, beat: float) -> dict:
    """Each control (level, low pass, drums, bass) at each frame time."""
    level = np.zeros(len(times))
    lp = np.full(len(times), 18000.0)
    drums = np.zeros(len(times))
    bass = np.zeros(len(times))
    for s, (state0, state1) in zip(sections, _states(sections)):
        m = (times >= s["start"]) & (times < s["end"])
        u = np.clip((times[m] - s["start"]) / max(s["end"] - s["start"], 1e-3), 0, 1)
        # Builds rise slowly then fast, the way a filter sweep is ridden.
        u = u ** 1.8
        level[m] = state0["level"] + (state1["level"] - state0["level"]) * u
        drums[m] = state0["drums"] + (state1["drums"] - state0["drums"]) * u
        bass[m] = state0["bass"] + (state1["bass"] - state0["bass"]) * u
        lo = state0["lp"] or 18000.0
        hi = state1["lp"] or 18000.0
        lp[m] = np.exp(np.log(lo) + (np.log(hi) - np.log(lo)) * u)
    # Down into a quieter section over half a beat rather than in one frame.
    k = max(1, int(round(0.5 * beat * SR / HOP)))
    for s in sections[1:]:
        i = int(np.searchsorted(times, s["start"]))
        if i <= 0 or i >= len(times) or level[i] >= level[i - 1]:
            continue
        j = min(len(times) - 1, i + k)
        for arr in (level, drums, bass):
            arr[i:j] = np.linspace(arr[i - 1], arr[j], j - i)
        lp[i:j] = np.exp(np.linspace(np.log(lp[i - 1]), np.log(lp[j]), j - i))
    return {"level": level, "lp": lp, "drums": drums, "bass": bass}


def _ride(power: np.ndarray, sections: list[dict], target: np.ndarray, bar: float, ring_out: float) -> np.ndarray:
    """The level ride, per 100 ms step: what brings the music's own level
    (read over RIDE_BARS bars) to `target`, section by section, so a
    downbeat that should step up does. Held from where the take starts to
    ring out, so its ending is never pushed up."""
    n = len(power)
    w = max(1, int(round(RIDE_BARS * bar * 10)))
    gain = np.zeros(n)
    for s in sections:
        a, b = int(round(s["start"] * 10)), min(n, int(round(s["end"] * 10)))
        if b <= a:
            continue
        seg = power[a:b]
        c = np.cumsum(np.r_[0.0, seg])
        half = w // 2
        lo = np.clip(np.arange(len(seg)) - half, 0, len(seg))
        hi = np.clip(np.arange(len(seg)) + half + 1, 0, len(seg))
        own = -0.691 + 10 * np.log10(np.maximum((c[hi] - c[lo]) / np.maximum(hi - lo, 1), 1e-12))
        gain[a:b] = np.clip(target[a:b] - own, *RIDE_MOST)
    hold = int(ring_out * 10)
    if 0 < hold < n:
        gain[hold:] = gain[hold - 1]
    return gain


def arrange(y: np.ndarray, sections: list[dict], bpm: float, seed: int = 1) -> np.ndarray:
    """`y` (samples, channels) played to the plan `sections`: drums, bass and
    top held back and let in per section, each section ridden to its level
    against the hit, a riser into every hit and lift and an impact on it.
    Same shape out."""
    if not sections:
        return y
    stereo = y.ndim == 2
    x = y.T.astype(np.float64) if stereo else y[None, :].astype(np.float64)
    n = x.shape[1]
    seconds = n / SR
    beat = 60.0 / bpm
    bar = 4 * beat
    specs = [_stft(c) for c in x]
    mid = np.abs(sum(specs) / len(specs))
    pm = percussive_mask(mid)
    times = np.arange(len(mid)) * HOP / SR
    tr = _tracks(sections, times, beat)
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR).astype(np.float32)
    lp = 1.0 / np.sqrt(1.0 + (f[None, :] / tr["lp"][:, None].astype(np.float32)) ** 4)
    lowshare = np.clip((np.log(250.0) - np.log(np.maximum(f, 1.0))) / (np.log(250.0) - np.log(120.0)), 0, 1)
    bass = 10 ** ((tr["bass"][:, None] * lowshare[None, :]) / 20)
    drums = 10 ** (tr["drums"] / 20)
    G = (lp * bass * ((1 - pm) + drums[:, None] * pm)).astype(np.float32)
    held = np.stack([_istft(S * G, n) for S in specs])
    # The ride: each section to its level against the hits as they play.
    power = _kpower(held.T)
    full = [s for s in sections if s["kind"] in ("hit", "lift")]
    ref = float(np.mean(np.concatenate([power[int(s["start"] * 10):int(s["end"] * 10)] for s in full]) if full else power))
    ref_db = -0.691 + 10 * np.log10(max(ref, 1e-12))
    steps_t = np.arange(len(power)) / 10 + 0.05
    target = ref_db + np.interp(steps_t, times, tr["level"])
    ends = _sound_ends(power)
    # Held from where the take rings out, but never before the last
    # section has played a bar at its level.
    hold = max(min(ends - bar / 2, seconds - 1.0), sections[-1]["start"] + bar)
    gain = _ride(power, sections, target, bar, hold)
    g = np.interp(np.arange(n) / SR, steps_t, gain)
    out = held * (10 ** (g / 20))[None, :]
    # Risers and impacts against the music at full, as the hits play it.
    hits = np.concatenate([out[:, int(s["start"] * SR):int(s["end"] * SR)] for s in full], axis=1) if full else out
    level = float(np.sqrt(np.mean(hits ** 2))) or 1e-4
    rng = np.random.default_rng(seed)
    for i, s in enumerate(sections):
        nxt = sections[i + 1]["kind"] if i + 1 < len(sections) else None
        if s["kind"] in ("build", "rebuild") and nxt in ("hit", "lift"):
            length = min(s["end"] - s["start"], 4 * 4 * beat)
            r = riser(length, rng)
            _mix(out, r * level * 10 ** (RISER_DB / 20), int(round(s["end"] * SR)) - r.shape[1])
        if s["kind"] in ("hit", "lift") and s["start"] > 0:
            _mix(out, impact(rng, beat) * level * 10 ** (IMPACT_DB / 20), int(round(s["start"] * SR)))
    out = out.astype(np.float32)
    return out.T if stereo else out[0]


def _sound_ends(power: np.ndarray) -> float:
    """When the music falls 25 dB under its loud passages for good, in s."""
    db = -0.691 + 10 * np.log10(np.maximum(power, 1e-12))
    loud = float(np.percentile(db, 90))
    on = np.where(db > loud - 25)[0]
    return float((on[-1] + 1) / 10) if len(on) else len(power) / 10


def _mix(out: np.ndarray, sound: np.ndarray, at: int) -> None:
    a = max(0, at)
    b = min(out.shape[1], at + sound.shape[1])
    if b > a:
        out[:, a:b] += sound[:, a - at:b - at] if sound.ndim == 2 else sound[a - at:b - at]


def riser(seconds: float, rng: np.random.Generator) -> np.ndarray:
    """A noise riser `seconds` long, stereo, RMS 1 over its last half second:
    a band of noise sweeping up from 300 Hz to 9 kHz, swelling about 30 dB,
    cut off at its end (the hit takes over there)."""
    n = max(HOP * 4, int(seconds * SR))
    frames = 1 + n // HOP
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR)
    u = np.linspace(0, 1, frames)[:, None]
    fc = 300.0 * (9000.0 / 300.0) ** (u ** 1.3)
    band = np.exp(-0.5 * (np.log2(np.maximum(f[None, :], 1.0) / fc) / 0.9) ** 2)
    env = 10 ** ((-30.0 + 30.0 * u ** 2) / 20)
    ch = []
    for _ in range(2):
        phase = np.exp(2j * np.pi * rng.random((frames, len(f))))
        ch.append(_istft((band * env * phase).astype(np.complex64), n))
    r = np.stack(ch)
    tail = r[:, -int(0.5 * SR):]
    return r / max(float(np.sqrt(np.mean(tail ** 2))), 1e-9)


def impact(rng: np.random.Generator, beat: float) -> np.ndarray:
    """An impact, stereo, RMS 1 over its first 300 ms: a sub drop (a sine
    falling from 75 to 38 Hz), a short burst of noise for the crack, and a
    long noise tail that rings like a hall."""
    n = int(3.0 * SR)
    t = np.arange(n) / SR
    freq = 38.0 + 37.0 * np.exp(-t / 0.12)
    sub = np.sin(2 * np.pi * np.cumsum(freq) / SR) * np.exp(-t / 0.7) * np.minimum(1, t / 0.002)
    burst = rng.standard_normal((2, n)) * np.exp(-t / 0.05)
    X = np.fft.rfft(burst, axis=1)
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    burst = np.fft.irfft(X / np.sqrt(1 + (fr / 3500.0) ** 2), n=n, axis=1)
    tail = rng.standard_normal((2, n))
    X = np.fft.rfft(tail, axis=1)
    tail = np.fft.irfft(X * np.exp(-0.5 * (np.log2(np.maximum(fr, 1) / 900.0) / 1.6) ** 2), n=n, axis=1)
    tail *= np.exp(-t / 0.9) * np.minimum(1, t / 0.03)
    def unit(v):
        return v / max(float(np.sqrt(np.mean(v[..., : int(0.3 * SR)] ** 2))), 1e-9)
    out = 0.8 * unit(np.stack([sub, sub])) + 0.45 * unit(burst) + 0.25 * unit(tail)
    # A 4 ms attack: hard enough to hit, soft enough for the limiter to catch.
    out *= np.minimum(1.0, t / 0.004)[None, :]
    return out / max(float(np.sqrt(np.mean(out[:, : int(0.3 * SR)] ** 2))), 1e-9)


# ---------------------------------------------------------------- measuring

def _kpower(y: np.ndarray) -> np.ndarray:
    """K-weighted mean square of every 100 ms (BS.1770), channels summed."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import master
    x = y.T.astype(np.float64) if y.ndim == 2 else np.stack([y, y]).astype(np.float64)
    return master._steps(x)


def _lufs(p: np.ndarray) -> np.ndarray:
    return -0.691 + 10 * np.log10(np.maximum(p, 1e-12))


def loudness_track(steps: np.ndarray, seconds: float) -> np.ndarray:
    """Loudness of the `seconds` window ENDING at each 100 ms step."""
    w = int(round(seconds * 10))
    c = np.cumsum(np.r_[0.0, steps])
    out = np.full(len(steps), -70.0)
    if len(steps) >= w:
        out[w - 1:] = _lufs((c[w:] - c[:-w]) / w)
    return out


def _mean_db(steps: np.ndarray, a: float, b: float) -> float:
    i, j = max(0, int(round(a * 10))), min(len(steps), int(round(b * 10)))
    return float(_lufs(np.array([steps[i:j].mean()]))[0]) if j > i else -70.0


def _near(t: float, grid: list[float]) -> float:
    return min((abs(t - g) for g in grid), default=float("inf"))


def jumps(steps: np.ndarray, bars: list[float], beat: float, *, window: float, within: float,
          rise_db: float, mono: np.ndarray | None = None, onsets: np.ndarray | None = None) -> list[dict]:
    """Every rise of `rise_db` in `window` loudness inside `within` seconds:
    when it arrived (the 100 ms step that rose most), whether it was
    prepared (the 6 s before it rose 2 dB: a build, a riser, a fill) or a
    stop then hit (half a beat 20 dB down, or a filtered passage, right
    before it), and whether it lands within a sixteenth of a bar line."""
    lt = loudness_track(steps, window)
    st3 = loudness_track(steps, 3.0)
    mom = loudness_track(steps, 0.4)
    k = int(round(within * 10))
    w = int(round(window * 10))
    events = []
    i = w + k
    while i < len(lt):
        if lt[i] > -60 and lt[i] - lt[i - k] >= rise_db:
            j = i
            while j + 1 < len(lt) and lt[j + 1] - lt[j + 1 - k] >= rise_db:
                j += 1
            # The arrival: the moment the 400 ms after it are loudest over
            # the 400 ms before it, in the run (tracks end at their step, so
            # mom[a] is the 400 ms before step a and mom[a + 4] the 400 after).
            lo = max(4, i - k - w)
            hi = min(len(mom) - 4, j + 1)
            if hi > lo:
                # Only where it reaches its new level (within 3 dB of the
                # run's loudest): a riser swelling into a hit is the
                # preparation, the hit is the arrival.
                rise_at = mom[lo + 4:hi + 4] - mom[lo:hi]
                reach = mom[lo + 4:hi + 4] >= mom[lo + 4:hi + 4].max() - 3.0
                a0 = lo + int(np.argmax(np.where(reach, rise_at, -np.inf)))
            else:
                a0 = i
            arrive = step_t = (a0 + 1) / 10
            if onsets is not None and len(onsets):
                # Heard as landing on its strongest drum hit: the strongest
                # onset within half a second of the loudness step.
                f0 = max(0, int((arrive - 0.5) * SR / HOP))
                f1 = min(len(onsets), int((arrive + 0.5) * SR / HOP) + 1)
                if f1 > f0:
                    arrive = (f0 + int(np.argmax(onsets[f0:f1]))) * HOP / SR
            # Whether it was prepared is read from the loudness step itself.
            a = int(round(step_t * 10))
            before = st3[max(0, a - 1)]
            earlier = st3[max(0, a - 61)] if a >= 61 else None
            prepared = earlier is not None and before - earlier >= 2.0
            after = _mean_db(steps, arrive, arrive + 1.0)
            half = max(1, int(round(beat * 5)))
            gap = float(mom[max(0, a - half):a].min()) if a > half else 0.0
            stop = gap <= after - 20.0
            if not stop and mono is not None:
                stop = _filtered_before(mono, arrive)
            events.append({"t": round(arrive, 2), "rise": round(float(lt[j] - lt[i - k]), 1),
                           "prepared": bool(prepared), "stopThenHit": bool(stop and not prepared),
                           "onBar": bool(bars) and _near(arrive, bars) <= beat / 4,
                           "fromBar": round(_near(arrive, bars), 3) if bars else None})
            i = j + k
        else:
            i += 1
    return events


def _centroid(mono: np.ndarray, a: float, b: float) -> float:
    seg = mono[max(0, int(a * SR)):max(0, int(b * SR))]
    if len(seg) < 2048:
        return 0.0
    p = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2
    f = np.fft.rfftfreq(len(seg), 1.0 / SR)
    return float((p * f).sum() / max(p.sum(), 1e-12))


def _filtered_before(mono: np.ndarray, t: float) -> bool:
    """The 2 s before `t` are a filtered passage: their brightness under half
    the 2 s after."""
    a, b = _centroid(mono, t - 2.0, t), _centroid(mono, t, t + 2.0)
    return a > 0 and b > 0 and a < 0.5 * b


def onset_strength(y: np.ndarray) -> np.ndarray:
    """How strongly drums hit in each STFT frame (HOP samples)."""
    mono = _mono(y)
    S = np.abs(_stft(mono))
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR)
    # Onsets from third octave band energies (40 Hz to 16 kHz), not single
    # bins: noise flickers bin by bin, not band by band.
    edges = 40.0 * 2 ** (np.arange(28) / 3)
    # Drum hits only: the percussive part of the sound, so a riser's steady
    # swell or a held chord changing is never counted as an onset.
    Sp = S * percussive_mask(S)
    E = np.stack([(Sp[:, (f >= lo) & (f < hi)] ** 2).sum(axis=1) for lo, hi in zip(edges[:-1], edges[1:])], axis=1)
    return np.r_[0.0, np.maximum(np.diff(np.log1p(E / max(float(E.mean()), 1e-12)), axis=0), 0).sum(axis=1)]


OCTAVES = [31.5, 63, 125, 250, 500, 1000, 2000, 4000, 8000]


def density(y: np.ndarray, bars: list[float], seconds: float) -> list[dict]:
    """Per bar: onsets (spectral flux peaks, against the track's own flux)
    and active bands (octaves within 12 dB of that octave's loud level)."""
    flux = onset_strength(y)
    S = np.abs(_stft(_mono(y)))
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR)
    # A peak counts over its own neighbourhood (a quarter second each way).
    k = int(0.25 * SR / HOP)
    local = np.lib.stride_tricks.sliding_window_view(np.pad(flux, k, mode="edge"), 2 * k + 1).mean(axis=1)
    # An audible hit: over a twelfth of the track's strongest onsets as well
    # (a drum held 18 dB back is a texture, not a hit).
    thr = np.maximum(1.5 * local, 0.08 * float(np.percentile(flux, 99)))
    peaks = (flux > thr) & (flux >= np.r_[flux[1:], 0]) & (flux > np.r_[0, flux[:-1]])
    # Peaks closer than 50 ms are one onset.
    idx = np.where(peaks)[0]
    keep, last = [], -10
    for i in idx:
        if i - last >= 4:
            keep.append(i)
            last = i
    onset_t = np.array(keep) * HOP / SR
    bands = np.stack([(S[:, (f >= c / math.sqrt(2)) & (f < c * math.sqrt(2))] ** 2).sum(axis=1) for c in OCTAVES], axis=1)
    edges = list(bars) + [seconds]
    per = []
    levels = []
    for a, b in zip(edges[:-1], edges[1:]):
        i, j = int(a * SR / HOP), int(b * SR / HOP)
        if j <= i:
            continue
        levels.append(10 * np.log10(np.maximum(bands[i:j].mean(axis=0), 1e-12)))
        per.append({"t": round(a, 2), "onsets": int(((onset_t >= a) & (onset_t < b)).sum())})
    if not per:
        return []
    L = np.stack(levels)
    loud = np.percentile(L, 90, axis=0)
    for p, lv in zip(per, L):
        p["bands"] = int((lv >= loud - 12.0).sum())
    return per


def _density_of(dens: list[dict], a: float, b: float) -> dict | None:
    rows = [d for d in dens if a - 1e-3 <= d["t"] < b - 1e-3]
    if not rows:
        return None
    return {"onsets": round(float(np.mean([d["onsets"] for d in rows])), 1),
            "bands": round(float(np.mean([d["bands"] for d in rows])), 1)}


def curve_shape(st3: np.ndarray, seconds: float) -> dict:
    """The shape of any track's 3 s loudness, plan or none: where it first
    comes within 3 dB of its loud level (its first hit, as a share of the
    length), how far it falls after that before rising again (its deepest
    breakdown, the last tenth aside), and how much louder its last third's
    loudest moment is than the first hit's."""
    body = st3[30:]
    if len(body) < 40:
        return {}
    loud = float(np.percentile(body[body > -60], 95)) if (body > -60).any() else -70.0
    i = int(np.argmax(body >= loud - 3.0))
    hit = float(body[i:i + 30].max())
    end = int(len(body) * 0.9)
    later = body[i + 30:end]
    deepest = float(hit - later.min()) if len(later) else 0.0
    last = body[int(len(body) * 2 / 3):]
    return {"firstHit": round((i + 30) / 10 / seconds, 2), "firstHitS": round((i + 30) / 10, 1),
            "breakdownDb": round(deepest, 1), "lastOverFirst": round(float(last.max()) - hit, 1)}


def across(y: np.ndarray, at: float, span: float) -> dict:
    """The same music either side of `at`? The key (a relative major and
    minor counted as one) and tempo of the `span` s before against the
    `span` s after, and how alike their chroma is (cosine, 1 is the same
    harmony)."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import coherence
    import compose
    mono = _mono(y)
    a, b = int(max(0.0, at - span) * SR), int(at * SR)
    c = int(min(len(mono), (at + span) * SR))
    if b - a < SR * 2 or c - b < SR * 2:
        return {}
    ca, cb = coherence.chroma(mono[a:b]).mean(axis=1), coherence.chroma(mono[b:c]).mean(axis=1)
    ka, kb = coherence.key_of(ca), coherence.key_of(cb)
    fa, fb = coherence._family(ka[0], ka[1]), coherence._family(kb[0], kb[1])
    ya = y[a:b] if y.ndim == 2 else y[a:b, None]
    yb = y[b:c] if y.ndim == 2 else y[b:c, None]
    ta, tb = compose.estimate_tempo(ya), compose.estimate_tempo(yb)
    same_tempo = None
    if ta and tb:
        same_tempo = any(abs(ta * k / tb - 1.0) <= 0.02 for k in (1.0, 2.0, 0.5))
    cos = float(ca @ cb / max(np.linalg.norm(ca) * np.linalg.norm(cb), 1e-12))
    return {"keyBefore": f"{coherence.NOTES[ka[0]]} {ka[1]}", "keyAfter": f"{coherence.NOTES[kb[0]]} {kb[1]}",
            "sameKey": fa == fb, "tempoBefore": ta, "tempoAfter": tb, "sameTempo": same_tempo,
            "chroma": round(cos, 3)}


def report(y: np.ndarray, bpm: float | None = None, cue: float | None = None,
           sections: list[dict] | None = None, steady: bool = False,
           bars: list[float] | None = None) -> dict:
    """The shape numbers of `y` (see the module note). With `sections` (or
    a `cue`, from which the plan is drawn) the plan's own numbers too."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import compose
    seconds = (y.shape[0] if y.ndim == 2 else len(y)) / SR
    stereo = y if y.ndim == 2 else np.stack([y, y], axis=1)
    if sections and sections[0].get("tempo"):
        bpm = sections[0]["tempo"]
    tempo = bpm or compose.estimate_tempo(stereo)
    beat = 60.0 / tempo if tempo else 0.5
    beats = compose.beat_grid(stereo, tempo, seconds) if tempo else []
    if not bars and sections:
        bars = sections[0].get("bars")
        bpm = sections[0].get("tempo") or bpm
    if not bars:
        # The take's own bar lines when the caller has them (read from the
        # take before it was arranged), else read from this audio.
        bars = downbeats(stereo, beats, seconds) if beats else []
    steps = _kpower(y)
    st3 = loudness_track(steps, 3.0)
    every3 = [round(float(st3[min(len(st3) - 1, i)]), 1) for i in range(29, len(st3), 30)]
    # The quietest and loudest 3 s, the fade in and ring out aside.
    body = st3[30:max(31, len(st3) - 30)]
    body = body[body > -60]
    out = {"seconds": round(seconds, 2), "bpm": round(tempo, 1) if tempo else None,
           "lufs": round(float(_lufs(np.array([steps.mean()]))[0]), 1),
           "every3s": every3,
           "rangeDb": round(float(body.max() - body.min()), 1) if len(body) else 0.0}
    mono = _mono(y)
    hits = onset_strength(y)
    j3 = jumps(steps, bars, beat, window=3.0, within=2.0, rise_db=6.0, mono=mono, onsets=hits)
    jm = jumps(steps, bars, beat, window=0.4, within=0.5, rise_db=7.0, mono=mono, onsets=hits)
    out["jumps"] = j3
    out["momentJumps"] = jm
    out["unprepared"] = [j for j in j3 if not (j["prepared"] or j["stopThenHit"]) or not j["onBar"]]
    dens = density(y, bars, seconds) if bars else []
    out["density"] = dens
    out["curve"] = curve_shape(st3, seconds)
    if j3:
        big = max(j3, key=lambda j: j["rise"])
        out["acrossBiggestRise"] = {"t": big["t"], **across(y, big["t"], 8 * beat * 4)}
    if steady:
        st1 = loudness_track(steps, 1.0)
        rest = st3[int(5.0 * 10):max(51, len(st3) - 20)]
        med = float(np.median(rest)) if len(rest) else 0.0
        rises = st3[30:] - st3[20:-10] if len(st3) > 40 else np.zeros(0)
        third = len(steps) // 3
        out["steady"] = {"fromMedian": round(float(np.abs(rest - med).max()), 1) if len(rest) else 0.0,
                         "most1sRise": round(float(rises[20:max(21, len(rises) - 20)].max()), 1) if len(rises) > 41 else 0.0,
                         "lastThirdOverFirst": round(_mean_db(steps, 2 * third / 10, seconds) - _mean_db(steps, 2.0, third / 10), 1)}
        s = out["steady"]
        out["steady"]["pass"] = s["fromMedian"] <= 3.0 and s["most1sRise"] <= 2.0 and s["lastThirdOverFirst"] <= 0.0
        del st1
        return out
    if sections is None and cue is not None and bars:
        sections = plan(seconds, cue, bars)
    if sections:
        out["sections"] = sections
        bar = 4 * beat
        hits = [s for s in sections if s["kind"] in ("hit", "lift")]
        first = hits[0]
        lift = hits[-1]
        hit_db = _mean_db(steps, first["start"], min(first["end"], first["start"] + 2 * bar))
        before = _mean_db(steps, first["start"] - 4 * bar, first["start"])
        lift_db = _mean_db(steps, lift["start"], min(lift["end"], lift["start"] + 2 * bar))
        out["hit"] = {"t": first["start"], "overBefore": round(hit_db - before, 1)}
        downs = [s for s in sections if s["kind"] == "breakdown"]
        if downs:
            d = downs[0]
            out["breakdown"] = {"t": d["start"], "underHit": round(hit_db - _mean_db(steps, d["start"], d["end"]), 1)}
        if lift is not first:
            out["lift"] = {"t": lift["start"], "overHit": round(lift_db - hit_db, 1)}
        if dens:
            dc = {"before": _density_of(dens, first["start"] - 4 * bar, first["start"]),
                  "hit": _density_of(dens, first["start"], min(first["end"], first["start"] + 2 * bar))}
            if downs:
                dc["breakdown"] = _density_of(dens, downs[0]["start"], downs[0]["end"])
            out["densityAtHit"] = dc
        checks = {"range": out["rangeDb"] >= RANGE_DB, "hit": out["hit"]["overBefore"] >= HIT_DB}
        if downs:
            checks["breakdown"] = out["breakdown"]["underHit"] >= BREAK_DB
        if "lift" in out:
            checks["lift"] = out["lift"]["overHit"] >= -0.5
        if dens and dc["before"] and dc["hit"]:
            more = lambda a, b: a["onsets"] + a["bands"] > b["onsets"] + b["bands"]
            checks["densityRises"] = more(dc["hit"], dc["before"])
            if downs and dc.get("breakdown"):
                checks["densityFalls"] = more(dc["hit"], dc["breakdown"])
        checks["prepared"] = not out["unprepared"]
        cue = next((s for s in sections if s.get("cue")), first)
        out["acrossCue"] = across(y, cue["start"], 8 * bar)
        if out["acrossCue"].get("chroma") is not None:
            checks["sameMusic"] = out["acrossCue"]["chroma"] >= SAME_CHROMA
        out["checks"] = checks
        out["pass"] = all(checks.values())
    return out


# ---------------------------------------------------------------- the command

def read_wav(path: str) -> np.ndarray:
    with wave.open(path) as w:
        ch, width, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    if width == 2:
        y = np.frombuffer(raw, "<i2").astype(np.float32) / 32768
    elif width == 3:
        b = np.frombuffer(raw, np.uint8).reshape(-1, 3)
        v = (b[:, 0].astype(np.int32) | (b[:, 1].astype(np.int32) << 8) | (b[:, 2].astype(np.int32) << 16))
        y = (np.where(v >= 1 << 23, v - (1 << 24), v) / float(1 << 23)).astype(np.float32)
    else:
        y = np.frombuffer(raw, "<i4").astype(np.float32) / 2 ** 31
    y = y.reshape(-1, ch)
    if rate != SR:
        raise SystemExit(f"{path}: {rate} Hz, want {SR}")
    return y if ch == 2 else np.repeat(y, 2, axis=1)


def _main(argv: list[str]) -> None:
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--bpm", type=float)
    ap.add_argument("--cue", type=float)
    ap.add_argument("--prompts", help="prompts.json: each file named <id>.wav takes its genre's bpm and cue")
    ap.add_argument("--made", help="made.json beside the set: each take's own plan")
    ap.add_argument("--most", type=float, help="measure at most this many seconds of each file")
    ap.add_argument("--json")
    a = ap.parse_args(argv)
    prompts = {p["id"]: p for p in json.load(open(a.prompts))} if a.prompts else {}
    files = []
    for p in a.paths:
        files += sorted(os.path.join(p, f) for f in os.listdir(p) if f.endswith(".wav")) if os.path.isdir(p) else [p]
    made = {}
    if a.made:
        made = {m["id"]: m for m in json.load(open(a.made))}
    rows = []
    for path in files:
        name = os.path.basename(path)[:-4]
        y = read_wav(path)
        if a.most:
            y = y[: int(a.most * SR)]
        p = prompts.get(name, {})
        bpm = a.bpm or p.get("bpm")
        cue = a.cue if a.cue is not None else p.get("peak")
        sections = made.get(name, {}).get("plan") or None
        bpm = made.get(name, {}).get("bpm") or bpm
        r = report(y, bpm, cue, sections, steady=(name == "ambient" and bool(prompts)),
                   bars=made.get(name, {}).get("bars"))
        r["file"] = name
        rows.append(r)
        line = f"{name:<18} {r['seconds']:>5.1f}s range {r['rangeDb']:>4.1f} jumps {len(r['jumps'])} unprepared {len(r['unprepared'])}"
        if "hit" in r:
            line += f"  hit +{r['hit']['overBefore']}"
        if "breakdown" in r:
            line += f" break -{r['breakdown']['underHit']}"
        if "lift" in r:
            line += f" lift {r['lift']['overHit']:+}"
        if "pass" in r:
            line += "  PASS" if r["pass"] else "  fail " + ",".join(k for k, v in r["checks"].items() if not v)
        if "steady" in r:
            line += f"  steady {r['steady']}"
        print(line, flush=True)
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    _main(sys.argv[1:])
