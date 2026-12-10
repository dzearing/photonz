"""Scores an edit with Stable Audio 3 (Stability AI Community License): one
instrumental track of an exact length, its biggest moment where the edit
needs it, and a real ending at the edit's end.

Nothing here knows about any particular kind of music. The request's own
words describe it; what this adds is general to any request:

* Length. The model is told a little more than the edit's length, since it
  rings out a couple of seconds before the length it is told (measured
  2026-11-28: a median of 2.4 s early over 12 takes), so its ending lands on
  the edit's end instead of before it.
* The peak. When the edit asks for one, the track is still ONE generation
  from one description and one seed over its whole length, so its key,
  tempo, chords and instruments are the same either side of the moment
  (the user, 2026-11-29: two generations joined at the drop sounded "as if
  it was doing music format A until time X came along and then it did B").
  The moment is made by arranging that same music to an energy plan on its
  own bar lines (shape.py): an open with the kick and bass held back, a
  build that lets them in bar by bar with a riser, a hit on the moment with
  an impact, a breakdown, and a lift to the end. Every section is full band
  and nothing rides the level (shape.clarity, the user on 2026-11-30: never
  muffled, never jumping).
* The ending. A final hit that lands on the edit's end rings out
  (shape.lands); one that would not plays on and fades down to it. A take
  of the model's own ending told again by how far it missed, twice at
  most; one that still rings out early by no more than 2 per cent of its
  length is played that much slower (a third of a semitone at most), so it
  lands on the edit's end.
* The master. Every take goes through the production chain for the kind of
  music its words ask for (produce.py: drums, bass and the rest finished
  apart, the hiss taken out of the top) and the mix and master stage
  (master.py): EQ toward the balance of that kind of production music, a
  mono and steady low end, multiband compression, the drop kept the loudest
  moment, -14 LUFS with true peaks at or under -1 dBTP.
* Takes. A few seeds are tried and each is measured the way the sizzle board
  measures launch films (level every 0.25 s); the take whose peak jumps most
  and whose ending lands nearest the edit's end is kept, and the rest are
  returned too, so a person can pick another.
"""
from __future__ import annotations

import math
import wave

import numpy as np

import apart
import coherence
import master as mastering
import produce
import register
import shape

SAMPLE_RATE = 44_100
SAMPLES_PER_LATENT = 4096
# How much more a take with a moment is told, so its first seconds (the
# model's own intro, which is where it most often plays dull and quiet:
# 2026-11-30, 9 of 13 genres had their dull seconds there) can be left out
# and the open made from the music's body with its kick and bass held back.
INTRO_SKIP = 6.0
# Only for an edit at least this long: a 15 s request told 6 s more is told
# 40 per cent longer and lays its own build out over that, so its hit fell
# under its build in 2 of 3 seeds with the skip and in none of 3 without
# (2026-11-30); a 20 s request and longer came out clearer with it.
INTRO_SKIP_FROM = 20.0


def intro_skip(seconds: float, planned: bool) -> float:
    """How much of the model's own intro a take of `seconds` leaves out."""
    return INTRO_SKIP if planned and seconds >= INTRO_SKIP_FROM else 0.0


def lead_for(seconds: float, planned: bool, bpm: float | None, cue: float | None) -> float:
    """How much more than the edit (and its TAIL) a planned take is told, so
    that one of the model's own phrase lines can land on the cue: the model
    starts its music on a downbeat and counts its phrases from there, so at
    the asked tempo the take must start (-cue) modulo a phrase late, plus
    whole phrases until the model's intro is left out (`intro_skip`), plus
    half a bar for where the take really plays its phrases."""
    if not planned or cue is None:
        return 0.0
    bar = bar_seconds(bpm or 120.0)
    phrase = shape.PHRASE * bar
    base = intro_skip(seconds, planned)
    target = (-cue) % phrase
    while target < base - bar / 2:
        target += phrase
    return round(target + bar / 2, 3)
# How much longer than the edit the model is told, so it rings out on the
# edit's end rather than before it (it rings out about 2.4 s before the
# length it is told; a little less than that, so takes land just inside).
RING_OUT = 1.6
# A planned take is told this much more than the edit and its lead, so the
# model's own ending (about 2.4 s before what it is told) always falls after
# the edit's end however late the take starts: a planned take ends on its
# own final hit (shape.plan's `end`), never on the model's ending or the end
# of the audio. The clear-4 dance take was cut where its audio ran out and
# stopped dead mid beat (the user, 2026-11-30).
TAIL = 3.0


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


# When a track's sound is gone: this far under its loud passages.
GONE_DB = 45.0


def sound_ends(y: np.ndarray) -> float:
    """When the track falls GONE_DB under its loud passages for good: where
    its ring out has died away. (30 dB until 2026-11-30, which put the end
    of a ring out over a second early.)"""
    db = levels(y, 0.05)
    if len(db) == 0:
        return 0.0
    audible = np.where(db > np.percentile(db, 90) - GONE_DB)[0]
    return float((audible[-1] + 1) * 0.05) if len(audible) else 0.0


def real_ending(y: np.ndarray) -> bool:
    """The track rings out: after its last loud moment it decays for at
    least a second to 40 dB under, and nothing is cut off above -30 dB
    (shape.ending). Until 2026-11-30 this asked only that the last quarter
    second be quiet, which a hard stop followed by silence passed."""
    return bool(shape.ending(y)["pass"])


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


def take(model, prompt: str, seconds: float, bpm: float | None, peak: float | None, seed: int,
         steps: int = 8, stop=None, told: float | None = None, arrange: bool = True, split=None,
         words: str | None = None) -> dict:
    """One generation of `prompt` (told to the model as `words` when given:
    apart.variant); with a `peak`, arranged to the reel plan
    whose big moment lands on the bar line nearest it, played on the take's
    own parts when `split` (the take, samples by channels, to its stems:
    split.Splitter) can split it."""
    words = (words or prompt).strip()
    if bpm:
        words += f", {round(bpm)} BPM"
    planned = peak is not None and 0 < peak < seconds
    lead = lead_for(seconds, planned, bpm, peak)
    told = told if told is not None else seconds + (TAIL if planned else RING_OUT) + lead
    latents = _sample(model, words, told, steps, seed, stop=stop)
    sections: list[dict] = []
    at = None
    if planned:
        # Decoded whole, so the take can start late enough for its phrase
        # line to land on the moment, after the model's intro, and still
        # play to its own final hit.
        y = _decode(model, latents, told)
        y, sections, at = shaped(y, seconds, bpm, peak, seed, arrange,
                                 lead=intro_skip(seconds, planned), most=max(0.0, told - seconds - TAIL),
                                 split=split)
    else:
        y = finished(_decode(model, latents, seconds), seconds, bpm, seed, split=split)
    return by_plan({**measure(y, seconds, bpm, at, seed, told), "plan": sections, "arranged": arrange}, sections)


def by_plan(m: dict, plan: list[dict] | None) -> dict:
    """`m` (a measured take) read with its plan: a take whose final hit
    would not land fades down to the edit's end (shape.lands), which is a
    real ending on the edit's end even though the fade's last second is
    under GONE_DB, so it is never told again or slowed to land a hit it
    does not have."""
    end = next((p for p in plan or [] if p.get("kind") == "end"), None)
    if end is not None and end.get("ring") == "fade":
        m["realEnding"] = True
        m["endsWithinBeat"] = True
    return m


def aligned(y: np.ndarray, seconds: float, bars: list[float], cue: float,
            lead: float = 0.0, most: float | None = None) -> tuple[np.ndarray, float]:
    """`y` started late so that one of its own bar lines falls exactly on
    `cue`: by up to a bar, or with a `lead`, on the first such bar line at
    least `lead` s in (less half a bar), so the model's own intro is left
    out and the open is the music's body (shape.arrange holds its parts
    back). Never later than leaves `seconds` of audio. Answers `seconds`
    of audio and how much was left out.

    With `most`, `bars` are the take's PHRASE lines: the take starts late
    by at most `most`, on the first phrase line at least `lead` in (less
    half a bar) that lands on the cue, else the latest that does, so the
    hit is where the music itself starts a phrase."""
    bar = (bars[1] - bars[0]) if len(bars) > 1 else 0.0
    room = len(y) / SAMPLE_RATE - seconds
    later = [b for b in bars if b >= cue - 1e-3]
    if most is not None:
        reach = min(most, room)
        fits = [b - cue for b in later if b - cue <= reach + 1e-3]
        half = bar / shape.PHRASE / 2
        far = [k for k in fits if k >= lead - half]
        skip = max(0.0, far[0] if far else fits[-1] if fits else min(lead, reach))
    elif lead > 0 and later:
        fits = [b - cue for b in later if b - cue <= room + 1e-3]
        far = [k for k in fits if k >= lead - bar / 2]
        skip = far[0] if far else (fits[-1] if fits else 0.0)
    elif lead > 0:
        skip = max(0.0, min(lead, room))
    else:
        skip = (later[0] - cue) if later else 0.0
        if bar and skip > bar:
            skip = 0.0
    a = int(round(skip * SAMPLE_RATE))
    want = int(round(seconds * SAMPLE_RATE))
    out = y[a:a + want]
    if len(out) < want:
        out = np.concatenate([out, np.zeros((want - len(out),) + out.shape[1:], dtype=out.dtype)])
    out = out.copy()
    n = min(len(out), int(0.02 * SAMPLE_RATE))
    out[-n:] *= np.linspace(1, 0, n)[:, None] if out.ndim == 2 else np.linspace(1, 0, n)
    if a > 0:
        # Cut into the music: in over 10 ms, so it starts without a click.
        k = min(len(out), int(0.01 * SAMPLE_RATE))
        out[:k] *= np.linspace(0, 1, k)[:, None] if out.ndim == 2 else np.linspace(0, 1, k)
    return out, skip


def played_tempo(y: np.ndarray, bpm: float | None) -> float | None:
    """The tempo the take really plays: the asked one when the heard one
    agrees within 3 per cent (or at half or double), else the heard one,
    since the model does not always keep to the tempo in its words."""
    heard = estimate_tempo(y)
    if not bpm:
        return heard
    if heard is None:
        return bpm
    for k in (1.0, 2.0, 0.5):
        if abs(heard * k / bpm - 1.0) <= 0.03:
            return bpm
    return heard


def parts_of(y: np.ndarray, split) -> dict | None:
    """The take's stems by `split`, or None when there is nothing to split
    with or the split fails (the take is then arranged from one stream, as
    before stems)."""
    if split is None:
        return None
    try:
        return split(y)
    except Exception:  # noqa: BLE001 - the take still lands, from one stream
        return None


def shaped(y: np.ndarray, seconds: float, bpm: float | None, peak: float, seed: int, arrange: bool = True,
           lead: float = 0.0, most: float | None = None, split=None):
    """`y` (the whole decoded take, at least `seconds` long) lined up so one
    of its own phrase lines falls on `peak` (a bar line when no phrase line
    fits in `most`) and arranged to the reel plan there, on the take's own
    bar lines (its beats at the asked tempo, else the heard one). Answers
    `seconds` of audio, the plan, and where the asked moment landed (None
    and the audio as it was when there is no room for a plan)."""
    full = len(y) / SAMPLE_RATE
    tempo = played_tempo(y, bpm)
    if not tempo:
        return aligned(y, seconds, [], peak)[0], [], None
    beats = beat_grid(y, tempo, full)
    bar = bar_seconds(tempo)
    # The phrase lines the model wrote its parts on (shape.phrase_origin),
    # not the kick's strongest beat: on four on the floor that was beat 3
    # as often as beat 1, and the plan landed half a bar early.
    origin = shape.phrase_origin(y, beats, full)
    lines = shape.phrase_bars(origin, shape.PHRASE * bar, full)
    skip = None
    if most is not None:
        y2, skip = aligned(y, seconds, lines, peak, lead, most=most)
        on_phrase = any(abs(l - skip - peak) < 1e-3 for l in lines)
    if skip is None or not on_phrase:
        y2, skip = aligned(y, seconds, shape.phrase_bars(origin, bar, full), peak, lead)
        on_phrase = any(abs(l - skip - peak) < 1e-3 for l in lines)
    y = y2
    bars = [round(b - skip, 3) for b in shape.phrase_bars(origin, bar, full)
            if b - skip >= -1e-3 and b - skip < seconds]
    sections = shape.plan(seconds, peak, bars)
    if not sections:
        return y, [], None
    cue = next((s for s in sections if s.get("cue")), sections[-1])
    # The plan carries the bar lines it was laid on and the tempo they
    # are at, so the shape is judged on the take's own grid, and where the
    # take's own phrases start, so its changes are judged against them.
    sections[0]["bars"] = bars
    sections[0]["tempo"] = tempo
    sections[0]["phrase"] = {"origin": round(origin - skip, 3), "onCue": bool(on_phrase), "skip": round(skip, 3)}
    # The take's own top, each second, so full band is judged by what the
    # arrangement and master did to it, not by what the model wrote
    # (shape.clarity).
    sections[0]["hfRaw"] = [None if not np.isfinite(v) else round(float(v), 6) for v in shape.hf_shares(y)]
    # Not arranged (measuring only): the plan is answered for the score.
    if not arrange:
        return y, sections, cue["start"]
    # Played on the take's own parts (stems), when it can be split.
    stems = parts_of(y, split)
    sections[0]["playedOn"] = "stems" if stems else "mask"
    return played(y, sections, tempo, seed, stems), sections, cue["start"]


def played(y: np.ndarray, sections: list[dict], tempo: float, seed: int, stems: dict | None = None) -> np.ndarray:
    """`y` arranged to `sections` (shape.arrange), on its `stems` when it
    has them. A drum part the model brings in or takes out part way through
    a phrase is held to the phrase line (shape.holds, written into
    sections[0]), and the take played again with it."""
    out = shape.arrange(y, sections, tempo, seed, stems=stems)
    held = shape.holds(out, sections, tempo)
    if held:
        sections[0]["holds"] = held
        tried = shape.arrange(y, sections, tempo, seed, stems=stems)
        # Only the holds that took their change away.
        kept = shape.kept_holds(tried, sections, tempo, held)
        sections[0]["holds"] = kept
        if len(kept) == len(held):
            out = tried
        elif kept:
            out = shape.arrange(y, sections, tempo, seed, stems=stems)
    return out


def phrase_strays(y: np.ndarray, plan: list[dict]) -> list[dict]:
    """The take's own parts plainly arriving or leaving part way through a
    phrase (shape.changes, STRAY_DB or more), counted from the plan's cue,
    up to its ending."""
    tempo = plan[0].get("tempo")
    cue = next((p for p in plan if p.get("cue")), None)
    if not tempo or cue is None:
        return []
    end = next((p for p in plan if p["kind"] == "end"), None)
    until = end["start"] if end else len(y) / SAMPLE_RATE
    return [c for c in shape.changes(y, 60.0 / tempo, cue["start"], until)
            if c["where"] == "stray" and abs(c["db"]) >= shape.STRAY_DB]


def finished(y: np.ndarray, seconds: float, bpm: float | None, seed: int = 1, split=None) -> np.ndarray:
    """A take with no plan (Ambient, Peak None) that does not already ring
    out (shape.ending) given an ending: a final hit on its last phrase line
    (else bar line) RING_LEAST to RING_MOST before its end, rung out, or
    with no beat to find, its last 3 s faded the way a held chord dies."""
    if shape.ending(y)["pass"]:
        return y
    tempo = played_tempo(y, bpm)
    if tempo:
        beats = beat_grid(y, tempo, seconds)
        bar = bar_seconds(tempo)
        origin = shape.phrase_origin(y, beats, seconds)
        bars = shape.phrase_bars(origin, bar, seconds)
        if len(bars) >= 2:
            home = int(round((origin - bars[0]) / bar))
            e = shape.end_bar(bars, home, seconds, start=2)
            if e is not None:
                sections = [{"kind": "lift", "start": 0.0, "end": bars[e]},
                            {"kind": "end", "start": bars[e], "end": seconds}]
                return shape.arrange(y, sections, tempo, seed, end_impact=False, stems=parts_of(y, split))
    # No beat to land a hit on: faded down, as a cue that does not land is.
    x = y.T if y.ndim == 2 else y[None, :]
    out = shape.fade_down(x.astype(np.float64), 0.5, length=3.0)[0].astype(np.float32)
    return out.T if y.ndim == 2 else out[0]


def stretched_plan(plan: list[dict], rate: float, seconds: float) -> list[dict]:
    """`plan` for its take played `rate` times slower: the sections, the bar
    lines they were laid on and the tempo move together, so the shape is
    judged on the bars the music now plays."""
    out = [{**p, "start": round(p["start"] * rate, 3), "end": round(min(seconds, p["end"] * rate), 3)} for p in plan]
    if out and out[0].get("bars"):
        out[0]["bars"] = [round(b * rate, 3) for b in out[0]["bars"] if b * rate < seconds]
    if out and out[0].get("tempo"):
        out[0]["tempo"] = round(out[0]["tempo"] / rate, 3)
    if out and out[0].get("hfRaw"):
        raw = out[0]["hfRaw"]
        out[0]["hfRaw"] = [raw[min(len(raw) - 1, int(i / rate))] for i in range(int(seconds))]
    if out and out[0].get("holds"):
        out[0]["holds"] = [{**h, "start": round(h["start"] * rate, 3), "end": round(h["end"] * rate, 3)}
                           for h in out[0]["holds"]]
    return out


def measure(y: np.ndarray, seconds: float, bpm: float | None, at: float | None, seed: int,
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
        # Kept for the app's reply shape: nothing is mixed under a drop now.
        "mixedDb": 0.0,
        "peak": at,
        "jump": round(jump_at(y, at), 1) if at is not None else None,
        "ends": round(ends, 2),
        "realEnding": real_ending(y),
        "endsWithinBeat": real_ending(y) and seconds - ends <= beat,
        # How it ends, as heard (shape.ending): the decay after the last
        # loud moment and anything cut off above -30 dB.
        "ending": {k: v for k, v in shape.ending(y).items() if k != "tail"},
        "bpm": round(heard, 1) if heard else None,
        "beats": beat_grid(y, heard, seconds) if heard else [],
        "stretch": round(stretch, 4),
        # One song: the key held, no silent opening or dropout, and a beat
        # that never trips (coherence.py; `stumbles`, at the take's tempo).
        "coherence": {**coherence.measure(y), "stumbles": coherence.stumbles(y, heard)},
        # Where its notes sit (register.py): ranked on only when the words
        # ask for a low register (the user, 2026-12-04, abstract piano:
        # "down an octave").
        "register": register.register(y),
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
    return slower(y, rate, int(round(seconds * SAMPLE_RATE))), float(rate)


def slower(y: np.ndarray, rate: float, want: int) -> np.ndarray:
    """`y` (samples, or samples by channels) played `rate` times slower,
    `want` samples long (silence past its end), band limited: resampled in
    frequency, so nothing under the old top is lost. Straight lines between
    samples (np.interp, until 2026-12-10) are a low pass, and took 2 to 3.5
    dB off everything over 8 kHz (stage_study.py). Padded with a second of
    silence so the end does not wrap into the start."""
    x = y if y.ndim == 2 else y[:, None]
    need = min(len(x), int(np.ceil(want / rate)) + 1)
    pad = SAMPLE_RATE
    n_in = need + pad
    n_out = int(round(n_in * rate))
    seg = np.zeros((n_in, x.shape[1]), dtype=np.float64)
    seg[:need] = x[:need]
    X = np.fft.rfft(seg, axis=0)
    bins = n_out // 2 + 1
    Y = np.zeros((bins, x.shape[1]), dtype=complex)
    keep = min(bins, X.shape[0])
    Y[:keep] = X[:keep]
    out = np.fft.irfft(Y, n=n_out, axis=0) * (n_out / n_in)
    out = out[:want] if len(out) >= want else np.pad(out, ((0, want - len(out)), (0, 0)))
    out = out.astype(np.float32)
    return out if y.ndim == 2 else out[:, 0]


# At most this many takes past the asked number when none so far is one song
# in the mode the words ask for with a clear key.
MORE_FOR_MODE = 3
# At most this many near copies made again in one request (apart.NEAR_COPY).
REMAKES = 2


def score(t: dict, seconds: float, asked: str | None = None) -> float:
    """Higher is better: a real ending on the edit's end, a take that holds
    together as one song (its key held, no silent opening: the user,
    2026-11-29, "totally different song" at a take's drop) in the mode its
    words ask for (`asked`, coherence.asked_mode: an uplifting request that
    comes out minor reads as sad), then the peak."""
    s = -abs(seconds - t["ends"]) - (0.0 if t["realEnding"] else 6.0) + (10.0 if t["endsWithinBeat"] else 0.0)
    if t["jump"] is not None:
        s += min(t["jump"], 8.0) * 0.5 - (4.0 if t["jump"] < 3.0 else 0.0)
    if t.get("coherence"):
        s += coherence.rank_bonus(t["coherence"], asked)
    # A planned take that keeps its shape through the master (shape.report):
    # 2 for each of its checks it meets.
    if t.get("shape") and t["shape"].get("checks"):
        s += 2.0 * sum(1 for v in t["shape"]["checks"].values() if v)
    # A take asked to stay even: 2 for each of the steady checks it meets
    # (within 3 dB of its median, no 1 s rise over 2 dB, the end no louder).
    if t.get("steady"):
        st = t["steady"]
        s += 2.0 * ((st["fromMedian"] <= 3.0) + (st["most1sRise"] <= 2.0) + (st["lastThirdOverFirst"] <= 0.0))
    # Soothing and soft, not struck notes, for a take asked to stay even
    # (only those are measured for it; shape.struck: the user, 2026-12-01,
    # "piano and bells are not ambient"): 4 off for every tenth of the
    # upper band struck past SOFT_STRUCK, so a take of plinks loses to a
    # held one, and two soft takes rank on the rest.
    if t.get("struck") is not None and not t.get("shape"):
        s -= 40.0 * max(0.0, t["struck"] - shape.SOFT_STRUCK)
    # Clear (full band, no lurch) as it was arranged: the clearest first.
    if t.get("clear") is not None:
        s += 4.0 if t["clear"] else 0.0
    # On the phrase as it was arranged (the user, 2026-11-30: "it adds
    # layers at weird spots").
    if t.get("onPhrase") is not None:
        s += 4.0 if t["onPhrase"] else 0.0
    if t.get("clarity") and not t.get("shape"):
        s += 2.0 * sum(1 for v in t["clarity"]["checks"].values() if v)
    # In the register the words ask for (register.asked_low, set on the take
    # by compose): LOW_COST off for every octave over register.LOW_BAR.
    s += register.rank_bonus(t.get("register"), bool(t.get("askedLow")))
    return s


def heard_clear(c: dict, steady: bool) -> bool:
    """Whether a take reads clear as played, from shape.clarity: no lurch,
    and for a take that builds no dark second (a dull intro or a drop out of
    the top). A take asked to stay even (Ambient's warm soft pads) has next
    to no top by its own words, so its dark seconds are noise in a share of
    about nothing, not a muffled passage: only a lurch counts there."""
    if not c["checks"].get("noLurch"):
        return False
    return steady or not c["darkSeconds"]


# A soundscape (wind, waves, rain, a room: produce.kind_of) is a loop with no
# seam, so it plays under an edit of any length (the user, 2026-12-03): no
# beats, bars, ending or drop plan, the model's first second and its last
# seconds left out (it fades in and rings out early), and the end joined back
# into the start over LOOP_JOIN with an equal power crossfade.
LOOP_SKIP = 1.0
LOOP_GUARD = 3.0


def loop_join(seconds: float) -> float:
    return min(4.0, max(0.5, 0.2 * seconds))


def loop_told(seconds: float) -> float:
    """How long the model is told for a loop of `seconds`."""
    return seconds + LOOP_SKIP + loop_join(seconds) + LOOP_GUARD


def looped(y: np.ndarray, seconds: float) -> np.ndarray:
    """`y` (samples, channels) made into a loop of exactly `seconds`: its body
    from LOOP_SKIP on, with the sound that follows the body crossfaded under
    its start, so the last sample runs straight into the first. A take too
    short for that is answered at the length, as it is."""
    m = int(round(seconds * SAMPLE_RATE))
    j = int(round(loop_join(seconds) * SAMPLE_RATE))
    s0 = int(round(LOOP_SKIP * SAMPLE_RATE))
    if len(y) < s0 + m + j:
        out = y[:m]
        return out if len(out) == m else np.pad(out, [(0, m - len(out))] + [(0, 0)] * (y.ndim - 1))
    body = y[s0:s0 + m].astype(np.float32).copy()
    tail = y[s0 + m:s0 + m + j]
    a = np.linspace(0.0, np.pi / 2, j, dtype=np.float32)
    fin, fout = np.sin(a), np.cos(a)
    if y.ndim == 2:
        fin, fout = fin[:, None], fout[:, None]
    body[:j] = body[:j] * fin + tail * fout
    return body


def seam_db(y: np.ndarray, window: float = 0.5) -> float:
    """How much more the level jumps where the loop starts again (its last
    half second against its first) than it moves between neighbouring half
    seconds anywhere else (the 90th percentile of those), in dB: a surf that
    swells moves on its own, and only a jump past that is heard as a seam."""
    k = int(window * SAMPLE_RATE)
    z = np.asarray(y, dtype=np.float64)
    n = len(z) // k
    if n < 4:
        return 0.0
    lv = 10 * np.log10((z[: n * k].reshape(n, k, -1) ** 2).mean(axis=(1, 2)) + 1e-12)
    join = abs(lv[-1] - lv[0])
    return max(0.0, float(join - np.percentile(np.abs(np.diff(lv)), 90)))


def compose_loop(model, prompt: str, seconds: float, seed: int = 1, takes: int = 4, steps: int = 8,
                 stop=None, progress=None, master: bool = True) -> list[dict]:
    """A soundscape's `takes` tries, best first: each mastered held even to
    its own references' numbers (produce.style_of), then looped. Ranked on
    staying even and clear, then the smallest seam."""
    found = []
    told = loop_told(seconds)
    for i in range(takes):
        if progress:
            progress(i, takes)
        y = _decode(model, _sample(model, prompt.strip(), told, steps, seed + 7 * i, stop=stop), told)
        done: dict = {}
        if master:
            y, done = mastering.master(y, None, steady=True, words=prompt)
        y = looped(y, seconds)
        c = {k: v for k, v in shape.clarity(y, steady=True).items() if k != "perSecond"}
        found.append({"audio": y, "seed": seed + 7 * i, "told": round(told, 2), "mixedDb": 0.0, "peak": None,
                      "jump": None, "ends": round(seconds, 2), "realEnding": True, "endsWithinBeat": True,
                      "ending": {"loops": True}, "bpm": None, "beats": [], "stretch": 1.0, "loops": True,
                      "seamDb": round(seam_db(y), 2), "plan": [], "master": done,
                      "steady": shape.report(y, steady=True)["steady"], "clarity": c,
                      "clear": heard_clear(c, steady=True)})
    return sorted(found, key=lambda t: (-score(t, seconds), t["seamDb"]))


# Words that ask for a struck instrument: a bed of them (abstract piano, solo
# guitar) is plinks by its nature, so the soft held tone Ambient is ranked on
# (shape.struck, the user on 2026-12-01: "piano and bells are not ambient")
# is not asked of it.
STRUCK_ASKED = r"\b(piano|guitar|ukulele|bells?|celesta|harp|marimba|pluck\w*|glockenspiel|mallets?)\b"


def compose(model, prompt: str, seconds: float, bpm: float | None = None, peak: float | None = None,
            seed: int = 1, takes: int = 4, steps: int = 8, stop=None, progress=None,
            master: bool = True, arrange: bool = True, split=None, steer: bool = True) -> list[dict]:
    """`takes` tries, best first. A soundscape is made as a loop
    (`compose_loop`), whatever tempo or peak was asked: it has neither.
    `split` (split.Splitter) plays each take's plan on its stems. With
    `steer`, each take after the first is told its own words and tempo
    (apart.variant) so the takes are real options, and a take that still
    comes out a near copy of one before it is made again (apart.NEAR_COPY,
    at most REMAKES times a request); the request's own words still pick
    the master and what the takes are ranked on."""
    kind = produce.kind_of(prompt)
    if kind == "soundscape":
        return compose_loop(model, prompt, seconds, seed, takes, steps, stop, progress, master)
    # A bed (held music with no beat to keep: abstract piano, low drones) is
    # asked for no peak by its menu entry (MusicGenre.builds); one asked for
    # a peak anyway gets it.
    struck_ok = bool(__import__("re").search(STRUCK_ASKED, prompt.lower()))
    low = register.asked_low(prompt)
    found = []
    asked = coherence.asked_mode(prompt)
    total = takes
    remade = 0
    prints: list[dict] = []
    i = -1
    while i + 1 < total:
        i += 1
        if progress:
            progress(i, total)
        v = apart.variant(prompt, bpm, i, seed) if steer else apart.Variant(prompt, bpm)
        tempo = v.bpm
        beat = 60.0 / tempo if tempo else 0.5
        t = take(model, prompt, seconds, tempo, peak, seed + 7 * i, steps, stop, arrange=arrange, split=split,
                 words=v.words)
        # Up to two corrections: told again by how far its ending missed, the
        # way an editor nudges a cue; the model's ending moves with the length
        # it is told.
        for _ in range(2):
            if t["endsWithinBeat"]:
                break
            miss = (seconds - t["ends"]) if t["realEnding"] else -1.0
            again = take(model, prompt, seconds, tempo, peak, seed + 7 * i, steps, stop, arrange=arrange, split=split,
                         words=v.words, told=t["told"] + (miss + beat / 4) if t["realEnding"] else t["told"] - 1.0)
            if score(again, seconds, asked) > score(t, seconds, asked):
                t = again
        # Still ringing out a little early: played a touch slower, never
        # by more than MOST_STRETCH, so the ending lands on the edit's end.
        if not t["endsWithinBeat"] and t["realEnding"]:
            heard = 60.0 / t["bpm"] if t["bpm"] else beat
            y, rate = stretched(t["audio"], seconds, heard)
            if rate != 1.0:
                at = t["peak"] * rate if t["peak"] is not None else None
                plan = stretched_plan(t["plan"], rate, seconds)
                slower = {**measure(y, seconds, tempo, at, t["seed"], t["told"], rate), "plan": plan, "arranged": t["arranged"]}
                if score(slower, seconds, asked) > score(t, seconds, asked):
                    t = slower
        # Full band in every second and no lurch, as played (shape.clarity):
        # the model now and then writes a dull, filtered sounding intro or
        # drops out of its own accord, and a take that does is the one a
        # person hears as muffled or jumping (the user, 2026-11-30).
        if t.get("audio") is not None:
            plan = t.get("plan") or None
            c = shape.clarity(t["audio"], plan, steady=peak is None,
                              bars=plan[0].get("bars") if plan else None)
            # Ranked on every dark second, the model's own included (its
            # dull intros are heard as muffled even though nothing here
            # took the top away; shape.clarity's fullBand judges only that).
            t["clear"] = heard_clear(c, steady=peak is None)
            # On the phrase, as played: no part of the take's own plainly
            # arriving or leaving part way through a phrase (shape.changes).
            if plan:
                t["onPhrase"] = not phrase_strays(t["audio"], plan)
            # Asked to stay even (Ambient, Peak None): soothing held tone,
            # not struck notes (shape.struck, SOFT_STRUCK), read as the
            # person will hear it: the master's tonal balance lifts the top
            # a little, and with it the attacks (0.225 raw, 0.265 mastered).
            if peak is None and not struck_ok:
                heard_as = mastering.master(t["audio"], None, steady=True, words=prompt)[0] if master else t["audio"]
                t["struck"] = round(shape.struck(heard_as), 3)
        t["askedLow"] = low
        t["words"] = v.words
        t["askedBpm"] = tempo
        # A near copy of a take already kept is dropped and made again on
        # the next variant, REMAKES times a request at most (the user,
        # 2026-12-10: "numerous redundant tracks").
        if steer and t.get("audio") is not None:
            mine = apart.fingerprint(t["audio"], SAMPLE_RATE)
            like = max((apart.likeness(mine, p) for p in prints), default=0.0)
            t["likeness"] = round(like, 3)
            if like > apart.NEAR_COPY and remade < REMAKES:
                remade += 1
                total += 1
                continue
            prints.append(mine)
        found.append(t)
        # None yet that holds together in the mode the words ask for (an
        # uplifting request that reads minor got 1 of 5 from the user every
        # time, 2026-11-30), or none yet that is clear: a few more tries,
        # stopping at the first that is.
        # A take counts when it is one song in the asked mode with a key as
        # clear as real cues' (coherence.KEY_CLEAR) and a beat that never
        # trips (coherence.stumbles): when none is, more tries.
        # A bed (no beat, often no settled key: abstract piano, drones) need
        # only hold together as one piece. Either kind needs a top line not
        # plainly between notes (coherence.TRY_AGAIN_PITCH: the user,
        # 2026-12-04, "the key is REALLY OFF when the lead dips").
        moded = any((not asked or (f.get("coherence") or {}).get("mode") == asked)
                    and (f.get("coherence") or {}).get("oneSong")
                    and (f.get("coherence") or {}).get("offPitch", 0.0) <= coherence.TRY_AGAIN_PITCH
                    and (kind == "bed" or (f["coherence"].get("keyClarity", 1.0) >= coherence.KEY_CLEAR
                                           and not f["coherence"].get("stumbles")))
                    for f in found)
        clear = any(f.get("clear", True) and f.get("onPhrase", True) for f in found)
        # And for a take asked to stay even, none yet that is soft.
        soft = peak is not None or struck_ok or any(f.get("struck", 0.0) <= shape.SOFT_STRUCK for f in found)
        # And for words asking a low register, none yet that sits in it.
        deep = not low or any(register.octaves_over((f.get("register") or {}).get("hz", 0.0)) == 0.0 for f in found)
        if i + 1 == total and total < takes + MORE_FOR_MODE and not (moded and clear and soft and deep):
            total += 1
    if master:
        found = [mastered(t, seconds, t.get("askedBpm", bpm), steady=peak is None, words=prompt, split=split)
                 for t in found]
    return sorted(found, key=lambda t: -score(t, seconds, asked))


def mastered(t: dict, seconds: float, bpm: float | None, steady: bool = False, words: str = "",
             split=None) -> dict:
    """A take through the production chain for the kind of music its `words`
    ask for (produce.py) and the mix and master stage (master.py), measured again:
    its ending, peak and shape as the person will hear them. A planned take
    is mastered without the stages that would flatten its plan; a `steady`
    one (asked for no peak: Ambient, Peak None) is held even, and measured
    for it. With `split` (split.Splitter), a take the master leaves short of
    its genre's loudness is split and its stems' peaks shaped before the
    sum (master.SHAPE_RUNGS); one already there is never split."""
    plan = t.get("plan") or []
    arranged = bool(plan) and t.get("arranged", True)
    y, done = mastering.master(t["audio"], None if arranged else t["peak"], plan=plan if arranged else None,
                               steady=steady and not plan, words=words,
                               parts=(lambda take: parts_of(take, split)) if split is not None else None)
    m = measure(y, seconds, bpm, t["peak"], t["seed"], t["told"], t.get("stretch", 1.0))
    m["master"] = done
    m["plan"] = plan
    by_plan(m, plan)
    for k in ("askedLow", "words", "askedBpm", "likeness"):
        if k in t:
            m[k] = t[k]
    if "clear" in t:
        m["clear"] = t["clear"]
    if "onPhrase" in t:
        m["onPhrase"] = t["onPhrase"]
    # The jump of a mastered take is read as a listener hears it (K-weighted
    # loudness, the measure the master holds the drop to), not raw level:
    # after EQ and the limiter the two differ by a few tenths of a dB.
    if done.get("rise") is not None:
        m["jump"] = done["rise"]
    if plan:
        r = shape.report(y, plan[0].get("tempo") or m["bpm"], sections=plan, bars=plan[0].get("bars"))
        m["shape"] = {k: r[k] for k in ("rangeDb", "hit", "breakdown", "lift", "checks", "pass", "densityAtHit", "acrossCue", "phrase", "ending") if k in r}
        m["shape"]["unprepared"] = r["unprepared"]
        m["jump"] = r["hit"]["overBefore"]
    elif steady:
        m["steady"] = shape.report(y, steady=True)["steady"]
        m["struck"] = round(shape.struck(y), 3)
        # Full band, no lurch, a range of at most 4 LU (shape.clarity).
        m["clarity"] = {k: v for k, v in shape.clarity(y, steady=True).items() if k != "perSecond"}
    return m
