"""A take as stems: its parts (drums, bass, the rest) as separate audio that
stays in time to the sample, and the moves an edit makes with them on the
take's own bar lines.

    <music tools python> Scripts/music-model/stems.py ...   (used by stems.sh and the study)

Audio is (samples, 2) float at 44.1 kHz, as compose.py writes it. Every
stem of a take is the same length as the take, so a sample in one is the
same moment in every other, and the stems added up are the take
(`residual_db` says how nearly; `exact` makes it so).

The moves:

* `levels`: each stem's level, bar by bar (a stem dropped for eight bars
  and brought back on the bar). A change of level is a short ramp that ends
  just before the bar line (RAMP_S, GUARD_S), so the downbeat that brings a
  part back plays in full and the one that leaves it is gone.
* `repeat_bars`: whole bars played again (a cue stretched to a longer cut,
  a chorus reused), every stem cut at the same samples, each join a short
  crossfade (XFADE_S) so nothing clicks.
* `seam_db`: how loud a join is against the take's own bar lines: the
  high-frequency energy in a few milliseconds round the join over the
  median of the same window on every bar line the take plays (bar lines
  carry their own hits, so a join is judged against like). A click reads
  high; a clean join reads at or under the take's own downbeats.

Nothing here knows about a kind of music: the bars are the take's own beat
grid and phrase line (compose.played_tempo, shape.phrase_origin).
"""
from __future__ import annotations

import math
import os
import sys
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

SR = 44_100
# A change of a stem's level is a ramp this long, ending this far before
# the bar line it lands on.
RAMP_S = 0.020
GUARD_S = 0.008
# A join of two stretches of the take is a crossfade this long, centred on
# the bar line.
XFADE_S = 0.012
# The window either side of a join's crossfade its click is looked for in,
# and the slice of it the loudest moment is read over.
SEAM_WIN_S = 0.006
SEAM_STEP_S = 0.0015
# Above this a stem is silent (dB under the take) and not worth a lane.
SILENT_DB = -45.0

# What each stem is called for a person, in the order lanes show them.
NAMES = {"drums": "Drums", "bass": "Bass", "other": "Chords and pads", "vocals": "Lead and voices",
         "guitar": "Guitar", "piano": "Piano", "rest": "The rest"}
ORDER = ("drums", "bass", "other", "piano", "guitar", "vocals", "rest")


# ---------------------------------------------------------------- files

def read_wav(path: str) -> np.ndarray:
    """A 16 or 24 bit PCM WAV as (samples, 2) float64 (a mono file is doubled)."""
    with wave.open(path, "rb") as w:
        ch, width, n = w.getnchannels(), w.getsampwidth(), w.getnframes()
        raw = w.readframes(n)
        if w.getframerate() != SR:
            raise ValueError(f"{path}: {w.getframerate()} Hz, want {SR}")
    if width == 2:
        x = np.frombuffer(raw, "<i2").astype(np.float64) / 32768.0
    elif width == 3:
        b = np.frombuffer(raw, np.uint8).reshape(-1, 3).astype(np.int32)
        v = b[:, 0] | (b[:, 1] << 8) | (b[:, 2] << 16)
        x = np.where(v >= 1 << 23, v - (1 << 24), v).astype(np.float64) / float(1 << 23)
    else:
        raise ValueError(f"{path}: {8 * width} bit, want 16 or 24")
    x = x.reshape(-1, ch)
    return np.repeat(x, 2, axis=1) if ch == 1 else x[:, :2]


def write_wav(path: str, y: np.ndarray, bits: int = 24) -> None:
    """(samples, 2) float to PCM. Stems are written at 24 bit so a stem
    that is quiet on its own keeps its detail, and the sum of four of them
    is still the take within -100 dB."""
    y = np.clip(np.asarray(y, dtype=np.float64), -1.0, 1.0)
    if y.ndim == 1:
        y = y[:, None]
    with wave.open(path, "wb") as w:
        w.setnchannels(y.shape[1])
        w.setframerate(SR)
        if bits == 16:
            w.setsampwidth(2)
            w.writeframes((y * 32767).astype("<i2").tobytes())
        else:
            w.setsampwidth(3)
            v = np.round(y * ((1 << 23) - 1)).astype(np.int32).reshape(-1)
            b = np.stack([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF], axis=1).astype(np.uint8)
            w.writeframes(b.tobytes())


def read_stems(folder: str) -> dict[str, np.ndarray]:
    """Every <stem>.wav in `folder` whose name is a known stem, in lane order."""
    have = {n[:-4] for n in os.listdir(folder) if n.endswith(".wav")}
    return {s: read_wav(os.path.join(folder, s + ".wav")) for s in ORDER if s in have}


# ---------------------------------------------------------------- summing back

def _rms(x: np.ndarray) -> float:
    return float(np.sqrt(np.mean(np.square(x)) + 1e-20))


def db(x: float) -> float:
    return 20.0 * math.log10(max(x, 1e-10))


def total(parts: dict[str, np.ndarray]) -> np.ndarray:
    return np.sum(np.stack(list(parts.values())), axis=0)


def residual_db(take: np.ndarray, parts: dict[str, np.ndarray]) -> float:
    """How loud the take minus the stems' sum is, in dB under the take."""
    return round(db(_rms(take - total(parts))) - db(_rms(take)), 1)


def exact(take: np.ndarray, parts: dict[str, np.ndarray], into: str = "other") -> dict[str, np.ndarray]:
    """The stems with whatever they leave out of the take added to `into`
    (the last stem when there is no such stem), so they sum to the take."""
    out = dict(parts)
    key = into if into in out else list(out)[-1]
    out[key] = out[key] + (take - total(parts))
    return out


def stem_levels(take: np.ndarray, parts: dict[str, np.ndarray]) -> dict[str, float]:
    """Each stem's level in dB under the take."""
    ref = db(_rms(take))
    return {k: round(db(_rms(v)) - ref, 1) for k, v in parts.items()}


# ---------------------------------------------------------------- today's split (the before)

def median_split(take: np.ndarray) -> dict[str, np.ndarray]:
    """The split produce.py and shape.py make today: the harmonic and
    percussive median filter into drums (the clicks across frequency),
    bass (the sustained sound under about 150 Hz) and the rest, with none of
    the chain's finishing. Same length as the take; sums back to it."""
    import shape
    n = len(take)
    specs = [shape._stft(take[:, c]) for c in range(2)]
    mid = np.abs((specs[0] + specs[1]) / 2)
    f = np.fft.rfftfreq(shape.N_FFT, 1.0 / SR).astype(np.float32)
    pm = shape.percussive_mask(mid)
    low = np.clip((np.log(180.0) - np.log(np.maximum(f, 1.0))) / (np.log(180.0) - np.log(110.0)), 0, 1)[None, :]
    masks = {"drums": pm, "bass": (1 - pm) * low, "rest": (1 - pm) * (1 - low)}
    return {k: np.stack([shape._istft(S * m, n) for S in specs], axis=1) for k, m in masks.items()}


# ---------------------------------------------------------------- bleed

def _spec(x: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    import shape
    S = np.abs(shape._stft(x.mean(axis=1)))
    return S, np.fft.rfftfreq(shape.N_FFT, 1.0 / SR)


def bleed(parts: dict[str, np.ndarray]) -> dict[str, dict]:
    """How much of each stem is sound that belongs in another, with no
    reference to say what the parts really were, so read from what each
    kind of part is not:

    * a drum stem's pitched share: the sustained (harmonic) share of its
      energy above 150 Hz, pitched notes and pads that leaked in.
    * a bass stem's top share: its energy above 300 Hz (anything but the
      bass's own low notes and first overtones), and its hit share: the
      percussive share of that top (hats and snare in the bass).
    * every other stem's hit share: the percussive share of its energy
      (drum hits leaking into the chords, the lead or the rest).

    Each in dB of the stem's own energy: lower is cleaner."""
    import shape
    out = {}
    for k, x in parts.items():
        S, f = _spec(x)
        E = S ** 2
        whole = float(E.sum()) + 1e-20
        pm = shape.percussive_mask(S)
        row = {}
        if k == "drums":
            hi = f >= 150.0
            row["pitchedDb"] = round(db(math.sqrt(float((E[:, hi] * (1 - pm[:, hi])).sum()) / whole + 1e-20)), 1)
        elif k == "bass":
            top = f >= 300.0
            row["topDb"] = round(db(math.sqrt(float(E[:, top].sum()) / whole + 1e-20)), 1)
            row["hitsDb"] = round(db(math.sqrt(float((E[:, top] * pm[:, top]).sum()) / whole + 1e-20)), 1)
        else:
            row["hitsDb"] = round(db(math.sqrt(float((E * pm).sum()) / whole + 1e-20)), 1)
        out[k] = row
    return out


# ---------------------------------------------------------------- bars

def bars_of(take: np.ndarray, bpm: float | None) -> tuple[list[float], float, int]:
    """The take's own bar lines (seconds), its bar length, and the index of
    the first bar line that starts a phrase: its beats at the asked tempo
    (else the heard one), phased to its phrase line, the way compose.shaped
    finds them."""
    import compose
    import shape
    seconds = len(take) / SR
    tempo = compose.played_tempo(take, bpm)
    if not tempo:
        raise ValueError("no tempo: the take keeps no beat")
    beats = compose.beat_grid(take, tempo, seconds)
    bar = compose.bar_seconds(tempo)
    origin = shape.phrase_origin(take, beats, seconds)
    bars = shape.phrase_bars(origin, bar, seconds)
    return bars, bar, int(round((origin - bars[0]) / bar)) % shape.PHRASE


def bar_at(bars: list[float], bar: float, i: int) -> float:
    """Bar line `i`: the take's own line (as `snap_bars` placed it) when it
    has one, else counted on by whole bars from its nearest end."""
    if 0 <= i < len(bars):
        return bars[i]
    return bars[0] + i * bar if i < 0 else bars[-1] + (i - len(bars) + 1) * bar


# How far from the grid's bar line the downbeat the music really plays is
# looked for, and the steps its rise is read in.
SNAP_WITHIN_S = 0.070
SNAP_STEP_S = 0.001


def onset_near(x: np.ndarray, t: float, within: float = SNAP_WITHIN_S, full: bool = False) -> tuple[float, float]:
    """The steepest rise of `x`'s high-passed level within `within` of `t`
    (seconds) and how steep it is (dB, one 4 ms window over the one before),
    no more than it stands over the window's median level, read in 1 ms steps: where
    a hit really starts, to the millisecond, which a beat grid read at 11.6 ms
    a frame cannot say."""
    m = x.mean(axis=1) if x.ndim == 2 else x
    step = max(1, int(SNAP_STEP_S * SR))
    a = max(1, int((t - within - 0.01) * SR))
    b = min(len(m), int((t + within + 0.01) * SR))
    if b - a < 8 * step:
        return t, 0.0
    # High passed (a first difference) by default, which a drums stem's hits
    # stand out in; `full` reads the whole band, for a mix whose top is full
    # of other parts and whose hit is the kick.
    d = m[a:b] if full else np.diff(m[a - 1:b])
    k = len(d) // step
    e = (d[: k * step] ** 2).reshape(k, step).mean(axis=1)
    # Level over a 4 ms window (one cycle of a low note), so a steady note's
    # own waveform does not read as a rise; the rise is over the next 4 ms.
    w = 4
    if len(e) <= 2 * w:
        return t, 0.0
    env = 10 * np.log10(np.convolve(e, np.ones(w) / w, mode="valid") + 1e-20)
    rise = env[w:] - env[:-w]
    # env[j] covers steps j..j+w-1; rise[j] compares the window starting at
    # j + w with the one before it, so the hit starts at step j + w.
    times = a / SR + (np.arange(len(rise)) + w) * SNAP_STEP_S
    # A hit also stands over the level around it; a chord beating against
    # itself rises as steeply but never climbs over its own median.
    over = env[w:] - float(np.median(env))
    rise = np.minimum(rise, over)
    ok = np.abs(times - t) <= within
    if not ok.any():
        return t, 0.0
    i = int(np.argmax(np.where(ok, rise, -1e9)))
    return float(times[i]), float(rise[i])


def snap_bars(x: np.ndarray, bars: list[float], least_db: float = 6.0) -> list[float]:
    """Each bar line moved to the downbeat the music plays near it (the
    drums stem is the clearest place to look), where that downbeat rises by
    at least `least_db`; a line with no clear hit stays on the grid."""
    out = []
    for t in bars:
        at, rise = onset_near(x, t)
        out.append(round(at, 4) if rise >= least_db else t)
    return out


# ---------------------------------------------------------------- moves

def levels(n: int, moves: list[dict], bars: list[float], bar: float) -> np.ndarray:
    """A gain curve of `n` samples for one stem from its `moves`, each
    {"from": bar index, "to": bar index (exclusive, None for the end),
    "db": level, None for silent}, later moves over earlier. Each change is
    a RAMP_S ramp ending GUARD_S before its bar line."""
    want = np.ones(n)
    edges = []
    for m in moves:
        a = 0 if m.get("from") is None else int(round((bar_at(bars, bar, m["from"]) - GUARD_S) * SR))
        b = n if m.get("to") is None else int(round((bar_at(bars, bar, m["to"]) - GUARD_S) * SR))
        a, b = max(0, a), min(n, b)
        g = 0.0 if m.get("db") is None else 10 ** (m["db"] / 20.0)
        want[a:b] = g
        edges += [a, b]
    # Every step in `want` becomes a ramp that ends at the step.
    r = max(1, int(RAMP_S * SR))
    out = want.copy()
    for e in sorted(set(edges)):
        if 0 < e < n and want[e - 1] != want[e]:
            s = max(0, e - r)
            t = np.linspace(0.0, 1.0, e - s, endpoint=False)
            t = 0.5 - 0.5 * np.cos(np.pi * t)
            out[s:e] = want[e - 1] + (want[e] - want[e - 1]) * t
    return out


def mix(parts: dict[str, np.ndarray], moves: dict[str, list[dict]], bars: list[float], bar: float) -> np.ndarray:
    """The stems summed, each through its own `moves` (a stem with none plays as it is)."""
    out = np.zeros_like(next(iter(parts.values())))
    for k, x in parts.items():
        g = levels(len(x), moves.get(k, []), bars, bar) if moves.get(k) else 1.0
        out += x * (g[:, None] if np.ndim(g) else g)
    return out


def _spans(n: int, plan: list[tuple[int, int]], bars: list[float], bar: float) -> list[tuple[int, int]]:
    """Bar index spans [a, b) as sample spans [a, b) (None for an end). Each
    bar line is taken GUARD_S early, so a join's crossfade is over before the
    downbeat that follows it."""
    out = []
    for a, b in plan:
        s = 0 if a is None else int(round((bar_at(bars, bar, a) - GUARD_S) * SR))
        e = n if b is None else int(round((bar_at(bars, bar, b) - GUARD_S) * SR))
        out.append((max(0, s), min(n, e)))
    return out


def splice(x: np.ndarray, spans: list[tuple[int, int]]) -> np.ndarray:
    """The sample spans of `x` played one after another. Each join is an
    equal gain crossfade of XFADE_S that ends at the join: the outgoing span
    fades over its last XFADE_S while the incoming one fades in over the
    XFADE_S of the take just before its own start (the end of the bar before
    it, the way it is reached in the take), so its first downbeat plays
    whole."""
    F = max(1, int(XFADE_S * SR))
    n = sum(e - s for s, e in spans)
    out = np.zeros((n,) + x.shape[1:])
    at = 0
    for i, (s, e) in enumerate(spans):
        if i > 0:
            L = min(F, s, at)
            if L:
                up = (0.5 - 0.5 * np.cos(np.pi * np.arange(L) / L))[:, None]
                out[at - L:at] = out[at - L:at] * (1.0 - up) + x[s - L:s] * up
        out[at:at + e - s] = x[s:e]
        at += e - s
    return out


def repeat_bars(parts: dict[str, np.ndarray], bars: list[float], bar: float, plan: list[tuple]) -> tuple[dict, list[int], list[int]]:
    """Every stem played as `plan`, a list of bar index spans [a, b) (None
    for the take's start or end), all cut at the same samples. Answers the
    new stems, where each join landed (samples of the result) and, for each,
    the two moments of the take it joins (samples of the take: where the
    music before it ends and where the music after it starts)."""
    n = len(next(iter(parts.values())))
    spans = _spans(n, plan, bars, bar)
    joins, sources, at = [], [], 0
    for (s, e), (s2, _) in zip(spans[:-1], spans[1:]):
        at += e - s
        joins.append(at)
        sources.append((e, s2))
    return {k: splice(x, spans) for k, x in parts.items()}, joins, sources


def stretch_plan(bars: list[float], bar: float, seconds: float, want: float, phrase0: int = 0,
                 phrase: int = 4, keep_end_bars: int = 4) -> list[tuple]:
    """A plan that takes a take of `seconds` to about `want` seconds by
    playing bars of its body again: the latest phrase (on the take's own
    phrase lines, `phrase0` the bar index of its first) that ends before the
    last `keep_end_bars` bars, so the ending stays the ending. Whole phrases
    first, then its second half when half a phrase lands nearer `want`.
    `want` at or under `seconds` asks for nothing more."""
    lines = int((seconds - bars[0]) / bar + 1e-6)
    end_from = max(phrase0 + phrase, lines - keep_end_bars)
    b = phrase0 + ((end_from - phrase0) // phrase) * phrase
    a = b - phrase
    half = phrase // 2
    add = max(0, int(round((want - seconds) / (half * bar))))  # half phrases
    plan: list[tuple] = [(None, b)]
    plan += [(a, b)] * (add // 2)
    if add % 2:
        plan.append((b - half, b))
    return plan + [(b, None)] if len(plan) > 1 else [(None, None)]


# ---------------------------------------------------------------- the seam measure

def _hf_energy(mono: np.ndarray, at: int, win: int) -> float:
    a, b = max(1, at - win // 2), min(len(mono), at + win // 2)
    d = np.diff(mono[a - 1:b])  # a first difference is a gentle high pass
    return float(np.mean(d * d)) + 1e-20


def seam_db(y: np.ndarray, joins: list[int], take: np.ndarray, sources: list[tuple[int, int]]) -> list[float]:
    """Each join's high-frequency energy over that of the take at the two
    moments it joins (`sources`, from repeat_bars), the louder of them, in
    dB, over the crossfade and a window either side. A join the ear cannot
    find reads 0 or under; a click reads well over."""
    win = max(8, int(SEAM_WIN_S * SR))
    F = int(XFADE_S * SR)
    ym = y.mean(axis=1) if y.ndim == 2 else y
    tm = take.mean(axis=1) if take.ndim == 2 else take

    step = max(4, int(SEAM_STEP_S * SR))

    def hf(m: np.ndarray, at: int) -> float:
        # The loudest few milliseconds of the first difference (a gentle
        # high pass): a click is short, so a mean over the window hides it.
        a, b = max(1, at - F - win), min(len(m), at + win)
        d = np.diff(m[a - 1:b])
        k = len(d) // step
        if k == 0:
            return float(np.mean(d * d)) + 1e-20
        return float((d[: k * step] ** 2).reshape(k, step).mean(axis=1).max()) + 1e-20
    return [round(10 * math.log10(hf(ym, j) / max(hf(tm, e), hf(tm, s))), 1) for j, (e, s) in zip(joins, sources)]
