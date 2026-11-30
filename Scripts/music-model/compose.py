"""Scores an edit with Stable Audio 3 (Stability AI Community License): one
instrumental track of an exact length, its biggest moment where the edit
needs it, and a real ending at the edit's end.

Nothing here knows about any particular kind of music. The request's own
words describe it; what this adds is general to any request:

* Length. The model is told a little more than the edit's length, since it
  rings out a couple of seconds before the length it is told (measured
  2026-11-28: a median of 2.4 s early over 12 takes), so its ending lands on
  the edit's end instead of before it.
* The peak. When the edit asks for one, the track is made in two sections
  joined on the bar line nearest the asked moment: the build is made first,
  then kept fixed while the model fills in the rest from a description of
  the same music at full energy (in-painting in the model's own latent
  space, so the join has no seam to hear).
* The form (off unless asked, `form`). The music after the drop drawn
  from the build's last phrase (4 bars, played again on the same bar grid)
  at partial strength, so the drop brings the build's progression back
  instead of wandering off into new chords. It does that (the bars after
  the drop match the build's 0.15 better than mismatched bars, 0.02
  without), but the drop then jumps less than 3 dB on its own in 11 of 12
  requests, so it waits for the user's ears (FORM_START).
* The ending. A take told again by how far its ending missed, twice at
  most; one that still rings out early by no more than 2 per cent of its
  length is played that much slower (a third of a semitone at most), so it
  lands on the edit's end.
* The master. Every take goes through the mix and master stage (master.py):
  EQ toward the balance of real production music, a mono and steady low
  end, glue compression, the drop kept the loudest moment, -14 LUFS with
  true peaks at or under -1 dBTP.
* Takes. A few seeds are tried and each is measured the way the sizzle board
  measures launch films (level every 0.25 s); the take whose peak jumps most
  and whose ending lands nearest the edit's end is kept, and the rest are
  returned too, so a person can pick another.
"""
from __future__ import annotations

import math
import wave

import numpy as np

import coherence
import master as mastering

SAMPLE_RATE = 44_100
SAMPLES_PER_LATENT = 4096
# How much longer than the edit the model is told, so it rings out on the
# edit's end rather than before it (it rings out about 2.4 s before the
# length it is told; a little less than that, so takes land just inside).
RING_OUT = 1.6
BUILD = "sparse, quiet, holding back, building tension towards a drop"
DROP = "the same music at full energy, the drop, powerful, loud, full arrangement, big drums"


def bar_seconds(bpm: float, beats_per_bar: int = 4) -> float:
    return beats_per_bar * 60.0 / bpm


def snap_to_bar(t: float, bpm: float) -> float:
    bar = bar_seconds(bpm)
    return round(t / bar) * bar


def frames(seconds: float) -> int:
    return max(1, math.ceil(seconds * SAMPLE_RATE / SAMPLES_PER_LATENT))


def levels(y: np.ndarray, step: float = 0.25) -> np.ndarray:
    """RMS level in dB every `step` seconds, mono."""
    mono = y.mean(axis=1) if y.ndim == 2 else y
    hop = int(SAMPLE_RATE * step)
    n = len(mono) // hop
    if n == 0:
        return np.zeros(0)
    blocks = mono[: n * hop].reshape(n, hop)
    return 20 * np.log10(np.maximum(np.sqrt((blocks ** 2).mean(axis=1)), 1e-6))


def jump_at(y: np.ndarray, t: float) -> float:
    """Loudness of the second from `t` against the 4 s before it, in dB."""
    db = levels(y)
    i = int(round(t / 0.25))
    if i < 1 or i + 4 > len(db):
        return 0.0
    after = 10 * np.log10(np.mean(10 ** (db[i:i + 4] / 10)))
    before = 10 * np.log10(np.mean(10 ** (db[max(0, i - 16):i] / 10)))
    return float(after - before)


def sound_ends(y: np.ndarray) -> float:
    """When the track falls 30 dB under its loud passages for good."""
    db = levels(y, 0.05)
    if len(db) == 0:
        return 0.0
    audible = np.where(db > np.percentile(db, 90) - 30)[0]
    return float((audible[-1] + 1) * 0.05) if len(audible) else 0.0


def real_ending(y: np.ndarray) -> bool:
    """The last quarter second is well under the loud passages (20 dB): the
    track has rung out, it was not cut off mid-note."""
    db = levels(y)
    return len(db) > 4 and float(db[-1]) <= float(np.percentile(db, 90)) - 20


def onset_flux(y: np.ndarray, hop: int = 512) -> np.ndarray:
    """How much new sound starts in each `hop` of samples (spectral flux)."""
    mono = y.mean(axis=1) if y.ndim == 2 else y
    n = len(mono) // hop
    if n < 4:
        return np.zeros(0)
    window = np.hanning(2048)
    padded = np.pad(mono, (0, 2048))
    spectra = np.abs(np.stack([np.fft.rfft(padded[i * hop:i * hop + 2048] * window) for i in range(n)]))
    return np.maximum(np.diff(np.log1p(spectra), axis=0), 0).sum(axis=1)


def estimate_tempo(y: np.ndarray, hop: int = 512) -> float | None:
    """The track's tempo in beats a minute (60 to 180), from how its onsets
    repeat, or None when nothing repeats. Leans gently towards 120, where
    most music sits, so a half or double tempo does not win on a near tie.
    On clicks at 90 to 160 it reads within half a beat a minute; at the
    ends of the range it can read half or double, whose grid still falls
    on the beats."""
    flux = onset_flux(y, hop)
    if len(flux) < 64:
        return None
    flux = flux - flux.mean()
    ac = np.correlate(flux, flux, mode="full")[len(flux) - 1:]
    if ac[0] <= 0:
        return None
    rate = SAMPLE_RATE / hop
    def at(lag: float) -> float:
        lo = int(math.floor(lag))
        if lo + 1 >= len(ac):
            return 0.0
        frac = lag - lo
        return float((1 - frac) * ac[lo] + frac * ac[lo + 1])

    best, tempo = 0.0, None
    for bpm in np.arange(60.0, 180.5, 0.5):
        lag = 60.0 / bpm * rate
        # A real beat repeats: one, two, three and four beats on, alike.
        strength = sum(at(k * lag) for k in (1, 2, 3, 4))
        strength *= math.exp(-0.5 * (math.log2(bpm / 120.0) / 1.0) ** 2)
        if strength > best:
            best, tempo = strength, float(bpm)
    if tempo is None or best / (4 * ac[0]) < 0.05:
        return None
    return tempo


def beat_grid(y: np.ndarray, bpm: float, seconds: float) -> list[float]:
    """Beat times at `bpm`, phased to where the track's onsets fall."""
    hop = 512
    flux = onset_flux(y, hop)
    if len(flux) == 0:
        return []
    beat = 60.0 / bpm
    best, phase = -1.0, 0.0
    for p in np.arange(0, beat, 0.01):
        idx = ((np.arange(p, seconds, beat)) * SAMPLE_RATE / hop).astype(int)
        idx = idx[idx < len(flux)]
        score = float(flux[idx].sum()) if len(idx) else 0.0
        if score > best:
            best, phase = score, float(p)
    return [round(float(t), 3) for t in np.arange(phase, seconds, beat)]


# The drop should land at least this much louder than the 4 s before it:
# 13 of the board's 16 launch films jump 3 dB or more into the reveal.
DROP_JUMP = 3.5
MAX_MIX = 4.0


def stage_the_drop(y: np.ndarray, at: float, bpm: float | None) -> tuple[np.ndarray, float]:
    """Mixes the build under the drop when the music alone did not jump
    enough: the build is lowered by the shortfall (at most 4 dB), easing back
    to full level over its last bar, with a short dip just before the drop
    (7 of the board's 16 films dip about 13 dB for under a second there)."""
    short = DROP_JUMP - jump_at(y, at)
    if short <= 0:
        return y, 0.0
    cut = min(short, MAX_MIX)
    i = int(at * SAMPLE_RATE)
    gain = np.ones(len(y), dtype=np.float32)
    gain[:i] = 10 ** (-cut / 20)
    beat = 60.0 / bpm if bpm else 0.5
    gap = int(min(0.75, beat * 1.5) * SAMPLE_RATE)
    ramp = np.linspace(10 ** (-cut / 20), 10 ** (-(cut + 10) / 20), gap, dtype=np.float32)
    gain[max(0, i - gap):i] = ramp[-(i - max(0, i - gap)):]
    out = y * (gain[:, None] if y.ndim == 2 else gain)
    return out, cut


def write_wav(path: str, y: np.ndarray) -> None:
    pcm = (np.clip(y, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as out:
        out.setnchannels(pcm.shape[1] if pcm.ndim == 2 else 1)
        out.setsampwidth(2)
        out.setframerate(SAMPLE_RATE)
        out.writeframes(pcm.tobytes())


def _cross(model, text: str, seconds: float):
    import mlx.core as mx
    embed = model._seconds_embedding(seconds)
    return mx.concatenate([model._encode_text(text), embed[:, None]], axis=1), embed


def _sample(model, text: str, told: float, steps: int, seed: int, known=None, known_frames: int = 0, stop=None,
            init=None, start: float = 0.0):
    """The model's own ping-pong sampler, with the first `known_frames` of the
    latent kept to `known` at every step when given (in-painting). With
    `init`, sampling starts from `init` noised to level `start` (0 to 1):
    the model keeps its coarse shape and redraws the detail."""
    import mlx.core as mx
    from mlx_audio.music.models.stable_audio_3.stable_audio_3 import IO_CHANNELS, sampling_schedule

    length = frames(told)
    cross, glob = _cross(model, text, told)
    key, noise_key = mx.random.split(mx.random.key(seed))
    x = mx.random.normal((1, length, IO_CHANNELS), key=noise_key).astype(model.dtype)
    sigmas = sampling_schedule(steps)
    mask = None
    if known is not None and known_frames > 0:
        mask = (mx.arange(length) < known_frames)[None, :, None]
        known = known[:, :length]
    last = sigmas.shape[0] - 2
    if init is not None and start:
        # Starts from `init` at noise level `start` (0 to 1), then follows
        # the schedule's own steps below that level.
        below = [float(v) for v in np.asarray(sigmas) if float(v) < start]
        sigmas = mx.array([float(start)] + below, dtype=mx.float32)
        last = sigmas.shape[0] - 2
        key, k = mx.random.split(key)
        x = ((1 - start) * init[:, :length] + start * mx.random.normal(x.shape, key=k)).astype(model.dtype)
    start = 0
    for step in range(start, last + 1):
        if stop and stop():
            raise InterruptedError
        sigma, next_sigma = sigmas[step], sigmas[step + 1]
        if mask is not None:
            key, k = mx.random.split(key)
            noised = (1 - sigma) * known + sigma * mx.random.normal(x.shape, key=k).astype(x.dtype)
            x = mx.where(mask, noised.astype(x.dtype), x)
        denoised = x - sigma.astype(x.dtype) * model.dit(x, sigma[None], cross, glob)
        if step == last:
            x = denoised
        else:
            key, k = mx.random.split(key)
            x = (1.0 - next_sigma).astype(x.dtype) * denoised + next_sigma.astype(x.dtype) * mx.random.normal(x.shape, dtype=x.dtype, key=k)
        mx.eval(x)
    if mask is not None:
        x = mx.where(mask, known.astype(x.dtype), x)
    return x


def _decode(model, latents, seconds: float) -> np.ndarray:
    import mlx.core as mx
    audio = model.decoder.decode(latents.astype(mx.float32))
    audio = mx.clip(audio[0, : round(seconds * SAMPLE_RATE)], -1.0, 1.0)
    mx.eval(audio)
    y = np.asarray(audio, dtype=np.float32)
    # A 20 ms fade on the very last samples only, so the file never ends on a click.
    n = min(len(y), int(0.02 * SAMPLE_RATE))
    y[-n:] *= np.linspace(1, 0, n)[:, None] if y.ndim == 2 else np.linspace(1, 0, n)
    return y


def phrase_init(build, at_frames: int, bpm: float, end_frames: int):
    """A starting point for the music after the drop: the build's last
    phrase (4 bars) played again and again up to the drop's end, then the
    build's own last 2 bars, in latent frames. Sampled from this at partial
    strength, the drop keeps the build's chords and beat on the same bar
    grid and redraws the arrangement at full energy, the way a real cue
    brings its progression back bigger after the drop. General to any
    music: it repeats whatever the build played."""
    import mlx.core as mx
    per_bar = bar_seconds(bpm) * SAMPLE_RATE / SAMPLES_PER_LATENT
    phrase = int(round(4 * per_bar))
    tail = int(round(2 * per_bar))
    length = build.shape[1]
    if at_frames < phrase or at_frames + tail >= length:
        return None
    src = build[:, at_frames - phrase:at_frames]
    reps = -(-(length - at_frames) // phrase)
    tiled = mx.concatenate([src] * reps, axis=1)[:, : max(0, end_frames - tail - at_frames)]
    return mx.concatenate([build[:, :at_frames], tiled, build[:, at_frames + tiled.shape[1]:]], axis=1)


# The noise level sampling the drop starts from when it is drawn from the
# build's phrase: lower keeps more of the phrase, higher leaves the drop
# prompt more room to make it bigger. Measured 2026-11-29 on the 12 test
# requests: at 0.89 the bars after the drop match the build's phrase 0.15
# better than mismatched bars (0.06 at 0.96, 0.02 without); 0.93 was worse
# on the drop than either. A drop drawn this way jumps less on its own, so
# one that jumps under FORM_KEEPS_JUMP is drawn again the old way. OFF by
# default (compose's `form`): with that net, 11 of the 12 drops were drawn
# again, so the form cost twice the time for one take in twelve. Blind round
# 2 on the dashboard's Listen page asks whether it is worth more contrast work.
FORM_START = 0.891
FORM_KEEPS_JUMP = 3.0


def take(model, prompt: str, seconds: float, bpm: float | None, peak: float | None, seed: int,
         steps: int = 8, stop=None, told: float | None = None, form: float | None = None) -> dict:
    words = prompt.strip()
    if bpm:
        words += f", {round(bpm)} BPM"
    told = told if told is not None else seconds + RING_OUT
    if peak is not None and 0 < peak < seconds:
        at = snap_to_bar(peak, bpm) if bpm else peak
        at = min(max(at, 1.0), seconds - 1.0)
        build = _sample(model, f"{words}, {BUILD}", told, steps, seed, stop=stop)
        at_frames = int(at * SAMPLE_RATE / SAMPLES_PER_LATENT)
        init = None
        if form:
            # The phrase is 4 bars of the asked tempo, else of the one heard
            # in the build (a decode of the build, about a second).
            tempo = bpm or estimate_tempo(_decode(model, build, seconds))
            if tempo:
                init = phrase_init(build, at_frames, tempo, frames(seconds))
        latents = _sample(model, f"{words}, {DROP}", told, steps, seed + 1, known=build,
                          known_frames=at_frames, stop=stop, init=init, start=form or 0)
        y = _decode(model, latents, seconds)
        formed = init is not None
        if formed and jump_at(y, at) < FORM_KEEPS_JUMP:
            formed = False
            latents = _sample(model, f"{words}, {DROP}", told, steps, seed + 1, known=build,
                              known_frames=at_frames, stop=stop)
            y = _decode(model, latents, seconds)
    else:
        at, formed = None, False
        latents = _sample(model, words, told, steps, seed, stop=stop)
        y = _decode(model, latents, seconds)
    mixed = 0.0
    if at is not None:
        y, mixed = stage_the_drop(y, at, bpm)
    return {**measure(y, seconds, bpm, at, mixed, seed, told), "formed": formed}


def measure(y: np.ndarray, seconds: float, bpm: float | None, at: float | None, mixed: float, seed: int,
            told: float, stretch: float = 1.0) -> dict:
    """What a take is answered with: where it ends and peaks, and its beats."""
    ends = sound_ends(y)
    # The tempo asked for, else the one heard in the take, so every take can
    # be cut on its beats.
    heard = (bpm / stretch if bpm else None) or estimate_tempo(y)
    beat = 60.0 / heard if heard else 0.5
    return {
        "audio": y,
        "seed": seed,
        "told": round(told, 2),
        "mixedDb": round(mixed, 1),
        "peak": at,
        "jump": round(jump_at(y, at), 1) if at is not None else None,
        "ends": round(ends, 2),
        "realEnding": real_ending(y),
        "endsWithinBeat": real_ending(y) and seconds - ends <= beat,
        "bpm": round(heard, 1) if heard else None,
        "beats": beat_grid(y, heard, seconds) if heard else [],
        "stretch": round(stretch, 4),
        # One song: the key held, no silent opening or dropout (coherence.py).
        "coherence": coherence.measure(y),
    }


# The most a take is slowed to land its ending on the edit's end: 2 per
# cent, a third of a semitone lower, under what a listener hears as a change
# of key (a DJ's varispeed rides further than this unnoticed).
MOST_STRETCH = 0.02


def stretched(y: np.ndarray, seconds: float, beat: float) -> tuple[np.ndarray, float]:
    """A take that rang out early, by no more than MOST_STRETCH of its
    length, played that much slower so its ending lands a quarter beat
    before the edit's end. Answers the audio and how much slower (1.0 for
    a take left as it was)."""
    ends = sound_ends(y)
    if not real_ending(y) or ends <= 0 or seconds - ends <= beat:
        return y, 1.0
    rate = (seconds - beat / 4) / ends
    if rate - 1.0 > MOST_STRETCH:
        return y, 1.0
    want = int(round(seconds * SAMPLE_RATE))
    at = np.arange(want, dtype=np.float64) / rate
    have = np.arange(len(y), dtype=np.float64)
    if y.ndim == 2:
        out = np.stack([np.interp(at, have, y[:, c], right=0.0) for c in range(y.shape[1])], axis=1)
    else:
        out = np.interp(at, have, y, right=0.0)
    return out.astype(np.float32), float(rate)


def score(t: dict, seconds: float) -> float:
    """Higher is better: a real ending on the edit's end, a take that holds
    together as one song (its key held, no silent opening: the user,
    2026-11-29, "totally different song" at a take's drop), then the peak."""
    s = -abs(seconds - t["ends"]) - (0.0 if t["realEnding"] else 6.0) + (10.0 if t["endsWithinBeat"] else 0.0)
    if t["jump"] is not None:
        s += min(t["jump"], 8.0) * 0.5 - (4.0 if t["jump"] < 3.0 else 0.0)
    if t.get("coherence"):
        s += coherence.rank_bonus(t["coherence"])
    return s


def compose(model, prompt: str, seconds: float, bpm: float | None = None, peak: float | None = None,
            seed: int = 1, takes: int = 4, steps: int = 8, stop=None, progress=None,
            master: bool = True, form: float | None = None) -> list[dict]:
    """`takes` tries, best first."""
    found = []
    beat = 60.0 / bpm if bpm else 0.5
    for i in range(takes):
        if progress:
            progress(i, takes)
        t = take(model, prompt, seconds, bpm, peak, seed + 7 * i, steps, stop, form=form)
        # Up to two corrections: told again by how far its ending missed, the
        # way an editor nudges a cue; the model's ending moves with the length
        # it is told.
        for _ in range(2):
            if t["endsWithinBeat"]:
                break
            miss = (seconds - t["ends"]) if t["realEnding"] else -1.0
            again = take(model, prompt, seconds, bpm, peak, seed + 7 * i, steps, stop, form=form,
                         told=t["told"] + (miss + beat / 4) if t["realEnding"] else t["told"] - 1.0)
            if score(again, seconds) > score(t, seconds):
                t = again
        # Still ringing out a little early: played a touch slower, never
        # by more than MOST_STRETCH, so the ending lands on the edit's end.
        if not t["endsWithinBeat"] and t["realEnding"]:
            heard = 60.0 / t["bpm"] if t["bpm"] else beat
            y, rate = stretched(t["audio"], seconds, heard)
            if rate != 1.0:
                at = t["peak"] * rate if t["peak"] is not None else None
                slower = {**measure(y, seconds, bpm, at, t["mixedDb"], t["seed"], t["told"], rate), "formed": t.get("formed", False)}
                if score(slower, seconds) > score(t, seconds):
                    t = slower
        found.append(t)
    if master:
        found = [mastered(t, seconds, bpm) for t in found]
    return sorted(found, key=lambda t: -score(t, seconds))


def mastered(t: dict, seconds: float, bpm: float | None) -> dict:
    """A take through the mix and master stage (master.py), measured again:
    its ending and peak as the person will hear them."""
    y, done = mastering.master(t["audio"], t["peak"])
    m = measure(y, seconds, bpm, t["peak"], t["mixedDb"], t["seed"], t["told"], t.get("stretch", 1.0))
    m["master"] = done
    m["formed"] = t.get("formed", False)
    # The jump of a mastered take is read as a listener hears it (K-weighted
    # loudness, the measure the master holds the drop to), not raw level:
    # after EQ and the limiter the two differ by a few tenths of a dB.
    if done.get("rise") is not None:
        m["jump"] = done["rise"]
    return m
