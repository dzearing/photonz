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
* The arrangement (`arrange`): per section the kick, the bass and the drums'
  top (the percussive part of the sound, split from the sustained part by
  median filtering, the standard harmonic and percussive split) are held
  back or let in, bar by bar through a build, at full bandwidth. Nothing is
  filtered and nothing rides the level (`clarity` holds every take to
  that). Every note, chord and tempo is the generation's own.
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

# What each kind of section holds back, in dB, by part: the kick (the
# percussive part of the sound below about 250 Hz), the bass (the sustained
# part below about 150 Hz) and the drums' top (the percussive part above:
# hats, snares, claps; only TOP_HELD back in the open and at a build's
# start, since it carries most of a dance track's high band, and let in
# bar by bar over the build: with the top at full from the first second,
# 8 of 14 takes built flat, their last three bars within 0.5 dB, and 4
# did with it 4.5 dB back, none of them muffled, 2026-12-01; 6 dB back
# nudged the mastered ending of a made-up take under its 1 s ring, 9 dB a
# take's rise read unprepared). The rest of the music, the sustained part above the
# bass, plays as it was generated in every section. Nothing is filtered
# and nothing rides the level: a section is quieter only by what it leaves
# out, at full bandwidth, the way a producer mutes parts (the user,
# 2026-11-30, on an open held back by a low pass on the whole mix and a
# level ride: "the intro is excessively muffled ... the volume and quality
# just jumps and jumps"). Builds let the parts in bar by bar from the
# section before them to the state under the section they lead into (BUILT
# before a hit or lift, GROOVE before a groove); hits and lifts land full
# on their downbeat.
TOP_HELD = -4.5
OPEN = {"kick": -24.0, "bass": -16.0, "top": TOP_HELD}
# A build that follows a full section starts pulled back to this.
PULL = {"kick": -24.0, "bass": -16.0, "top": TOP_HELD}
GROOVE = {"kick": -3.0, "bass": -1.5, "top": 0.0}
BREAKDOWN = {"kick": -24.0, "bass": -12.0, "top": -3.0}
BUILT = {"kick": -12.0, "bass": -6.0, "top": 0.0}
HIT = {"kick": 0.0, "bass": 0.0, "top": 0.0}
LIFT = {"kick": 0.0, "bass": 0.0, "top": 0.0}
# The ending plays full on its downbeat; `arrange` then rings it out.
END = HIT
STATES = {"open": OPEN, "groove": GROOVE, "breakdown": BREAKDOWN, "hit": HIT, "lift": LIFT, "end": END}
PARTS = ("kick", "bass", "top")
# The gap before a hit: this many beats with the kick out and the bass at
# PRE_DROP_BASS.
PRE_DROP_BEATS = 2
PRE_DROP_BASS = -18.0
# A riser's loudness at its end against the music at full, and an impact's.
RISER_DB = -10.0
IMPACT_DB = -5.0
# The final hit's impact, a little under a hit's: it closes, it does not drop.
END_IMPACT_DB = -8.0
# The ending's ring out: the chord on the final downbeat held and falling to
# END_FLOOR_DB under it by the edit's end, through -30 dB a little before.
END_FLOOR_DB = -50.0
# How the music ends is its own (`ending_kind`): a chord struck and dying
# STOP_DECAY_DB inside the beat after the final downbeat stops there and the
# room rings; a chord the music itself holds to the end, its shape within
# PLAY_SAME and every note within PLAY_CENTS, is played out as written; any
# other is held. Until 2026-12-08 every ending was the same held chord, frozen
# with a fresh random phase every 12 ms, and every note of it wandered up to
# 51 cents either way as it rang (the user: "every music ending has the same
# odd signature ... moves down a tone").
STOP_DECAY_DB = 12.0
# A hit the drums carry (the music held under STOP_MUSIC_SHARE of its power
# through the first beat: energetic's was 0.06, every other of five takes
# 0.19 or more, 2026-12-08) also ends on the hit and its room: a held chord
# under it was a pad nobody had heard until then.
STOP_MUSIC_SHARE = 0.1
PLAY_SAME = 0.95
PLAY_CENTS = 10.0
# The room the final hit rings in (`room`): its reverberation time, and its
# level against the ring it is fed (ROOM_DB) or, on a stopped ending, against
# the chord held at the level it had through the hit's first beat
# (STOP_ROOM_DB: all that is heard after the stop).
ROOM_RT60 = 2.0
ROOM_DB = -6.0
STOP_ROOM_DB = -4.0
# A stopped ending rings the chord wide (each note a fixed phase apart in
# the two ears, at most WIDE_TURN of a turn, so a mono sum loses a note
# 3 dB at most) with the room STOP_WET_DB under it. Rung through the room
# alone, about one note in ten sat in a notch of its response (10 dB down)
# and read as noise: energetic's 736 Hz, 2026-12-08; with the chord dry
# under the room the two cancelled a note as often (its 1174 Hz).
WIDE_TURN = 0.25
STOP_WET_DB = -9.0
# How fast the music before the stop is taken out (s), and how long the
# music as written takes to hand over to a held or played ring.
STOP_FADE = 0.04
HANDOVER = 0.15
# The final impact's hall: its own time constant on top of the ring's fall
# (None: it falls with the ring alone) and its share of the impact. At 0.9 s
# the hall died faster than the chord and the ring lost a third of its
# brightness as it fell (tense epic, 1031 to 700 Hz; a held A major, 1062 to
# 544), heard as falling; falling with the ring alone, its noise covered a
# quiet note of a held chord (energetic's 440 Hz, read off by 14 cents). At
# 8 s the ring keeps four fifths of its brightness or more on a held A
# major over three halls, and every note of five takes stands clear.
# Measured 2026-12-08 (Scripts/music-model/ending_study.py).
END_HALL = 8.0
END_HALL_LEVEL = 0.3

# The shape a reel cue is held to: the hit at least HIT_DB over the 4 bars
# before it (heard as a hit), the breakdown at least BREAK_DB under the hit,
# the last lift no quieter than the first hit. How far apart they may sit
# at most is clarity's (a hit at most HIT_MOST over its build, the whole
# track's LRA at most LRA_MOST). Until 2026-11-30 the floor was 10 dB of
# range and a 6 dB hit, reached with a low pass and a level ride.
HIT_DB = 1.5
# The same music either side of the cue: the chroma of the 8 bars before
# against the 8 after at least the 10th percentile of 26 real sizzle cues
# across their biggest rise (measured 2026-11-30: median 0.89, p10 0.77).
SAME_CHROMA = 0.77
BREAK_DB = 2.0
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


# A phrase is this many bars: every change of the plan lands on one of its
# lines, counted from the cue both ways (the user, 2026-11-30, on a dance
# take whose layers came in half a bar early and whose build started a bar
# before the 8 bar line: "it transitions on the build up too soon, it adds
# layers at weird spots").
PHRASE = 4
# A build is a whole phrase (4 bars) when that is at least this long, else
# two (at 160 BPM and over), so the 6 s before a hit are heard climbing.
BUILD_LEAST = 6.0
# The ending: a final downbeat this far before the edit's end at least (a
# beat of the hit, then RING_LEAST of ring out, so it decays a full second
# to 40 dB under: a ring of 1.52 s at 118 BPM left 0.8 s, 2026-11-30) and
# at most RING_MOST, so the end card is not left in silence.
RING_LEAST = 1.4
RING_MOST = 4.5


def ring_least(bar: float) -> float:
    """The least time from the final downbeat to the edit's end."""
    return bar / 4 + RING_LEAST


# Whether a final hit lands (the user, 2026-12-08: "a better default for
# music that doesn't quite end on the beat is to just fade down the music
# rather than stop it and reverb out"): its downbeat leaves the edit's end
# the least ring (`ring_least`) to its beat and LAND_RING, give or take a
# quarter beat. LAND_RING is the room's own ring (ROOM_RT60): a hit that
# leaves more is held up over 3 to 4.5 s of falling chord, heard as the
# music stopping early and trailing off.
LAND_RING = ROOM_RT60
# The fade a cue that does not land ends on: the music plays on as written
# and falls linearly in dB (an even fall to the ear) to FADE_FLOOR_DB at the
# edit's end, over FADE_BARS bars held between FADE_LEAST and FADE_MOST s.
FADE_BARS = 2
FADE_LEAST = 2.0
FADE_MOST = 5.0
FADE_FLOOR_DB = -60.0


def lands(seconds: float, at: float, beat: float) -> bool:
    """Whether a final downbeat at `at` lands on an edit `seconds` long at
    a beat of `beat` s: its ring fills the room to the end and no more."""
    gap = seconds - at
    q = beat / 4
    return bool(ring_least(4 * beat) - q - 1e-6 <= gap <= beat + LAND_RING + q + 1e-6)


def fade_seconds(beat: float, seconds: float | None = None, cue: float | None = None) -> float:
    """How long a cue that does not land fades down: FADE_BARS bars,
    between FADE_LEAST and FADE_MOST s, and starting no sooner than a bar
    after the big moment at `cue` (on an edit `seconds` long), so the
    moment is heard at full before the music falls away."""
    length = min(FADE_MOST, max(FADE_LEAST, FADE_BARS * 4 * beat))
    if seconds is not None and cue is not None:
        length = min(length, max(FADE_LEAST, seconds - (cue + 4 * beat)))
    return float(length)


def fade_curve(t: np.ndarray, seconds: float, length: float) -> np.ndarray:
    """The fade's level (dB) at times `t`: 0 until `length` s before the
    edit's end, then falling in a straight line in dB to FADE_FLOOR_DB at
    it."""
    t0 = seconds - length
    return np.where(t <= t0, 0.0, FADE_FLOOR_DB * np.clip((t - t0) / max(length, 1e-6), 0.0, 1.0))


def fade_down(out: np.ndarray, beat: float, length: float | None = None) -> tuple[np.ndarray, float]:
    """`out` (channels, samples) faded down to silence at its end over
    `length` s (`fade_seconds` of `beat` when None): the music plays on as
    written under the fade, its last sample silent. Answers the audio and
    the fade's length."""
    n = out.shape[1]
    seconds = n / SR
    length = min(fade_seconds(beat) if length is None else length, seconds / 2)
    g = 10 ** (fade_curve(np.arange(n) / SR, seconds, length) / 20)
    g[-1] = 0.0
    return out * g[None, :], length


def end_bar(bars: list[float], c: int, seconds: float, start: int | None = None) -> int | None:
    """The bar whose downbeat is the final hit: `ring_least` to RING_MOST
    before the edit's end, one that `lands` when one does, on a phrase line
    counted from bar `c` (the cue) when one falls there, else on a two bar
    line, else the latest bar; never before bar `start` (by default the one
    after the cue). None when no such bar leaves `ring_least`."""
    first = c + 1 if start is None else max(0, start)
    bar = bars[1] - bars[0] if len(bars) > 1 else 0.0
    least = ring_least(bar) if bar else RING_LEAST
    fits = [e for e in range(first, len(bars)) if seconds - bars[e] >= least - 1e-6]
    if not fits:
        return None
    window = [e for e in fits if seconds - bars[e] <= RING_MOST + 1e-6]
    landing = [e for e in window if bar and lands(seconds, bars[e], bar / 4)]
    for among in (landing, window):
        for step in (PHRASE, 2, 1):
            on = [e for e in among if (e - c) % step == 0]
            if on:
                return on[-1]
    return fits[-1]


# The bands a change of parts is read in: the kick, the low mids, the mids
# and the top (hats, cymbals, the air of a lead).
CHANGE_BANDS = ((20.0, 150.0), (150.0, 1000.0), (1000.0, 4000.0), (4000.0, 20000.0))
# A band that steps by more than this (a bar's mean either side) is a part
# arriving or leaving.
CHANGE_DB = 3.0
# A change this big part way through a phrase is a part plainly arriving or
# leaving off the phrase (the clear-4 dance take's top came in 7 dB half a
# bar early); smaller ones are the music's own movement.
STRAY_DB = 6.0


def _band_steps(y: np.ndarray, grid: list[float]) -> np.ndarray:
    """Each band's level (dB) in every step of `grid` (times, evenly spaced)."""
    mono = _mono(y)
    rows = []
    for a, b in zip(grid[:-1], grid[1:]):
        seg = mono[int(a * SR):int(b * SR)]
        if len(seg) < 64:
            rows.append([-120.0] * len(CHANGE_BANDS))
            continue
        p = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2
        f = np.fft.rfftfreq(len(seg), 1.0 / SR)
        rows.append([10 * np.log10(max(float(p[(f >= lo) & (f < hi)].sum()), 1e-12)) for lo, hi in CHANGE_BANDS])
    return np.array(rows)


def changes(y: np.ndarray, beat: float, origin: float, seconds: float, *, quiet_db: float = 40.0,
            least: float = CHANGE_DB) -> list[dict]:
    """Where the parts change: on every beat from `origin` (a phrase line),
    the bar after against the bar before in each band; a step of `least`
    dB or more, the biggest within a beat either way, is a change. Answers
    each with its time, its band, its size, the bar it falls on counted
    from `origin`, how far it sits from the nearest phrase line in bars
    (`fromPhrase`), and `where`: on a phrase line (`line`), in the bar
    before one (`leadIn`: a fill, a riser, a pickup, a stop before a hit), or
    part way through a phrase (`stray`). Passages more than `quiet_db`
    under the track's loudest bar are left out (the ring out of an ending
    is not a part leaving)."""
    start = origin - math.floor(origin / beat) * beat
    grid = list(np.arange(start, seconds + 1e-6, beat))
    if len(grid) < 12:
        return []
    E = _band_steps(y, grid)
    total = 10 * np.log10(np.maximum((10 ** (E / 10)).sum(axis=1), 1e-12))
    loud = float(np.percentile(total, 95))
    w = 4  # beats in a bar
    d = np.zeros_like(E)
    for i in range(w, len(E) - w + 1):
        d[i] = E[i:i + w].mean(axis=0) - E[i - w:i].mean(axis=0)
    mag = np.abs(d).max(axis=1)
    bar = 4 * beat
    out = []
    for i in range(w, len(E) - w + 1):
        if mag[i] < least or mag[i] < mag[max(0, i - 1):i + 2].max():
            continue
        if total[i - w:i + w].min() < loud - quiet_db:
            continue
        k = int(np.argmax(np.abs(d[i])))
        t = grid[i]
        pos = (t - origin) / bar
        off = pos - PHRASE * round(pos / PHRASE)
        if abs(off) < 1e-3:
            where = "line"
        elif -1.0 - 1e-3 <= off < 0:
            where = "leadIn"
        else:
            where = "stray"
        out.append({"t": round(float(t), 3), "band": ("kick", "lowmid", "mid", "top")[k],
                    "db": round(float(d[i][k]), 1), "bar": round(float(pos), 2),
                    "fromPhrase": round(float(off), 2), "where": where})
    return out


# The most a part of the take is held back to its phrase line: as far as
# the open holds the kick, out of the mix.
HOLD_MOST = 24.0
# Where the hats and cymbals are read and held (the change bands' top).
HATS_HZ = 4000.0


def holds(y: np.ndarray, sections: list[dict], bpm: float) -> list[dict]:
    """Where the arranged take `y` still has a drum part of the model's own
    (the kick and bass below 150 Hz, the drums' top above 4 kHz) plainly
    arriving or leaving part way through a phrase (`changes`, STRAY_DB or
    more, counted from the cue): that part held back, by the size of the
    change (at most HOLD_MOST dB), from the beat it arrived on to the next
    phrase line, or from the phrase line before to where it left. Only in
    the open, a groove and a breakdown: a build is parts arriving, and a hit
    or a lift plays as written. Each hold carries the change it answers
    ("for": its time and band), so one that does not take it away can be
    dropped (`kept_holds`). So the change
    lands on the line by what plays, never a filter or a fade. Answers
    [{"parts", "start", "end", "db"}] for the plan's first section's
    "holds"; the mids are the music's own sound and are left alone."""
    cue = next((s for s in sections if s.get("cue")), None)
    if cue is None or not bpm:
        return []
    seconds = (y.shape[0] if y.ndim == 2 else len(y)) / SR
    end = next((s for s in sections if s["kind"] == "end"), None)
    until = end["start"] if end else seconds
    beat = 60.0 / bpm
    bar = 4 * beat
    phrase = PHRASE * bar
    out = []
    for c in changes(y, beat, cue["start"], until):
        if c["where"] != "stray" or abs(c["db"]) < STRAY_DB or c["band"] not in ("kick", "top"):
            continue
        k = math.floor((c["t"] - cue["start"]) / phrase + 1e-6)
        before = cue["start"] + k * phrase
        after = before + phrase
        if c["db"] > 0:
            # From the beat it arrives on, so its step there is taken away
            # and the rest of the music before it is left as written.
            a, b = c["t"], min(after, until)
        else:
            a, b = max(before, 0.0), c["t"]
        # A hit or a lift plays as the model wrote it: a part it drops two
        # bars into the hit, taken out from the hit's downbeat, took the hit
        # with it (epic seed 138), and a kick it brings in half a bar late,
        # held to the next line, left the lift without one (dark epic seed
        # 262, 2026-12-01).
        # A build is parts arriving: one the model brings in part way
        # through it is the build doing its job, and held to the hit it
        # flattened the build (dubstep, emotional epic, 2026-12-01).
        if any(s["kind"] in ("hit", "lift", "end", "build", "rebuild") and s["start"] < b and a < s["end"]
               for s in sections):
            continue
        if b - a < beat / 2:
            continue
        out.append({"parts": ["kick", "bass"] if c["band"] == "kick" else ["hats"],
                    "start": round(a, 3), "end": round(b, 3), "db": -min(abs(c["db"]), HOLD_MOST),
                    "for": {"t": c["t"], "band": c["band"]}})
    return out


def kept_holds(y: np.ndarray, sections: list[dict], bpm: float, held: list[dict]) -> list[dict]:
    """Of the holds `held` that `y` (the take arranged with them) was played
    with, the ones that took their change away: a change the parts cannot
    reach (a synth's top read as the hats, a long sub read as the kick)
    is left as it was, rather than holding back a part for nothing."""
    cue = next((s for s in sections if s.get("cue")), None)
    if cue is None or not held:
        return []
    seconds = (y.shape[0] if y.ndim == 2 else len(y)) / SR
    end = next((s for s in sections if s["kind"] == "end"), None)
    beat = 60.0 / bpm
    left = [c for c in changes(y, beat, cue["start"], end["start"] if end else seconds)
            if c["where"] == "stray" and abs(c["db"]) >= STRAY_DB]
    return [h for h in held if not any(c["band"] == h["for"]["band"] and abs(c["t"] - h["for"]["t"]) <= beat
                                       for c in left)]


def phrase_origin(y: np.ndarray, beats: list[float], seconds: float) -> float:
    """A phrase line of the take (a downbeat that starts a PHRASE bar
    phrase): of the beats of a phrase, the one whose phrase lines the parts
    change on most, by how much they change (each band a bar either side).
    The model starts its music on a downbeat and counts its phrases from
    there, so the line on the beat nearest the music's start wins a near
    tie. The kick alone cannot tell: on four on the floor every beat is
    alike, and on 2026-11-30 it put a dance take's bar lines half a bar
    late."""
    if len(beats) < 8:
        return float(beats[0]) if beats else 0.0
    beat = beats[1] - beats[0]
    # Which beat is a beat is the kick's to say (the beat grid can sit on
    # the hats' off beats: dance's did, 0.21 s off); which beat starts the
    # bar and the phrase is the parts'.
    kicked = downbeats(y, beats, seconds)
    phase = kicked[0] if kicked else beats[0]
    first = phase - math.floor(phase / beat) * beat
    grid = list(np.arange(first, seconds + 1e-6, beat))
    E = _band_steps(y, grid)
    w = 4  # beats in a bar
    nov = np.zeros(len(E))
    # The model's own ending is not a change of parts: only up to a bar
    # before the music last plays within 10 dB of its loud level.
    total = 10 * np.log10(np.maximum((10 ** (E / 10)).sum(axis=1), 1e-12))
    loud = np.where(total >= float(np.percentile(total, 90)) - 10.0)[0]
    usable = (int(loud[-1]) if len(loud) else len(E)) - w
    for i in range(w, min(len(E) - w + 1, usable)):
        d = E[i:i + w].mean(axis=0) - E[i - w:i].mean(axis=0)
        # At most 15 dB a change, so one part arriving from silence does
        # not outvote every other change in the take.
        nov[i] = min(15.0, float(np.maximum(np.abs(d) - 2.0, 0.0).sum()))
    peaks = np.array([v if v > 0 and v >= nov[max(0, i - 1):i + 2].max() else 0.0 for i, v in enumerate(nov)])
    span = PHRASE * 4  # beats in a phrase
    score = np.zeros(span)
    for i, v in enumerate(peaks):
        score[i % span] += v
        # Half a phrase on is a weaker line of the same phrase.
        score[(i + span // 2) % span] += 0.25 * v
    # The music's own start: the beat nearest 0 s (which may sit a hair
    # before it).
    near = first - round(first / beat) * beat
    home = int(round((near - first) / beat)) % span
    score[home] += 0.2 * float(score.max()) + 1e-6
    best = int(np.argmax(score))
    return round(float(first + best * beat), 3)


def phrase_bars(origin: float, bar: float, seconds: float) -> list[float]:
    """Bar lines every `bar` through the phrase line `origin`, from the first
    at or after 0 s to `seconds`."""
    a = origin - math.floor(origin / bar + 1e-9) * bar
    return [round(float(t), 3) for t in np.arange(a, seconds + 1e-6, bar)]


def plan(seconds: float, cue: float | None, bars: list[float]) -> list[dict]:
    """The sections of a reel cue `seconds` long whose big moment is `cue`,
    on the bar lines `bars`. Answers [] when there is no room for a shape
    (a cue in the first two bars, or fewer than six bars in all). The
    section on the cue carries `"cue": true`.

    Every change lands on a phrase line: every PHRASE bars from the cue,
    both ways, the way an editor back-times music so its downbeat lands on
    the picture's moment; the start of the track is the pickup into the
    first phrase line. A build is a whole phrase (two at a fast tempo)
    ending on the downbeat it leads to. The last section is the ending
    (`end`): a final hit on a bar line (a phrase line when one falls there)
    that rings out to the edit's end."""
    if cue is None or len(bars) < 6:
        return []
    bar = bars[1] - bars[0]
    n = len(bars)
    c = int(np.argmin([abs(b - cue) for b in bars]))
    if c < 2:
        return []
    e = end_bar(bars, c, seconds)
    last = e if e is not None else n
    build = PHRASE if PHRASE * bar >= BUILD_LEAST else 2 * PHRASE

    def section(kind, a, b):
        s = {"kind": kind, "start": round(bars[a], 3) if a > 0 else 0.0,
             "end": round(bars[b] if b < n else seconds, 3)}
        if a == c and kind in ("hit", "lift"):
            s["cue"] = True
        return s

    def before(at):
        """From the start to the bar `at` (a phrase line), where a hit lands:
        an open, then a build of a whole phrase. An open of two phrases or
        more lets the groove in on a phrase line (a reel never sits held
        back for half a minute), rising into it over a phrase when there
        is room."""
        if at <= build:
            return [section("build", 0, at)]
        start = at - build
        # The first phrase line at least a phrase in: the open's end.
        o = PHRASE + (at - PHRASE) % PHRASE
        if start - o >= 2 * PHRASE:
            return [section("open", 0, o), section("build", o, o + PHRASE),
                    section("groove", o + PHRASE, start), section("build", start, at)]
        if start - o >= PHRASE:
            return [section("open", 0, o), section("groove", o, start), section("build", start, at)]
        return [section("open", 0, start), section("build", start, at)]

    after = last - c
    rebuild = build
    ending = [section("end", e, n)] if e is not None else []
    if after >= 2 * PHRASE + rebuild + PHRASE:
        # Hit on the cue, breathe for a phrase, rebuild, and lift bigger to
        # the end: the hit a phrase (two when there is room for a lift of
        # two after it), the lift the rest.
        hit = 2 * PHRASE if after - PHRASE - rebuild - 2 * PHRASE >= 2 * PHRASE else PHRASE
        d = c + hit
        r = d + PHRASE
        return before(c) + [section("hit", c, d), section("breakdown", d, r),
                            section("rebuild", r, r + rebuild), section("lift", r + rebuild, last)] + ending
    first = c - PHRASE - PHRASE - rebuild
    if first >= 2:
        # A late cue is the lift: a first hit a phrase long before it, a
        # breakdown, a rebuild, and the cue lands bigger.
        return before(first) + [section("hit", first, first + PHRASE),
                                section("breakdown", first + PHRASE, first + 2 * PHRASE),
                                section("rebuild", c - rebuild, c), section("lift", c, last)] + ending
    return before(c) + [section("lift", c, last)] + ending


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


def _tracks(sections: list[dict], times: np.ndarray, bar: float) -> dict:
    """Each part's gain (dB) at each frame time. In a build each part steps
    from its state at the build's start to its state at the end on the bar
    lines, a part arriving with every bar, never a fade."""
    out = {k: np.zeros(len(times)) for k in PARTS + ("hats",)}
    for s, (state0, state1) in zip(sections, _states(sections)):
        m = (times >= s["start"]) & (times < s["end"])
        span = max(s["end"] - s["start"], 1e-3)
        bars_in = max(1, int(round(span / bar)))
        # Which bar of the section each frame is in, 1 to bars_in: the
        # build reaches its end state in its last bar.
        k = np.minimum(np.floor((times[m] - s["start"]) / bar) + 1, bars_in)
        u = k / bars_in if s["kind"] in ("build", "rebuild") else np.ones(int(m.sum()))
        for part in PARTS:
            out[part][m] = state0[part] + (state1[part] - state0[part]) * u
    # Into a breakdown over the bar before it: the parts go half way on the
    # last bar of the section before and the rest of the way on the
    # breakdown's downbeat, so the level eases down rather than falling at
    # once (a breakdown that dropped everything on its downbeat fell 4.7 dB
    # in 2 s, 2026-11-30), and the breakdown itself still starts on its
    # phrase line (until the same day the second step came a bar into it,
    # part way through the phrase).
    prev = None
    for s, (state0, _) in zip(sections, _states(sections)):
        if s["kind"] == "breakdown" and prev is not None:
            m = (times >= max(0.0, s["start"] - bar)) & (times < s["start"])
            for part in PARTS:
                out[part][m] = (prev[part] + state0[part]) / 2
        prev = _states([s])[0][1] if s["kind"] not in ("build", "rebuild") else BUILT
    # The take's own parts held to the phrase line (`holds`): a part the
    # model brings in part way through a phrase waits for the next line, one
    # it takes out goes on the line before.
    for h in (sections[0].get("holds") or []) if sections else []:
        m = (times >= h["start"]) & (times < h["end"])
        for part in h["parts"]:
            out[part][m] += h["db"]
    # The last two beats of a build into a hit or lift drop the kick and the
    # bass (the riser and the rest play on), so the hit lands out of a
    # gap the way a producer cuts into a drop.
    beat = bar / 4
    for i, s in enumerate(sections[:-1]):
        if s["kind"] in ("build", "rebuild") and sections[i + 1]["kind"] in ("hit", "lift") \
                and s["end"] - s["start"] >= 2 * bar:
            m = (times >= s["end"] - PRE_DROP_BEATS * beat) & (times < s["end"])
            out["kick"][m] = OPEN["kick"]
            out["bass"][m] = PRE_DROP_BASS
    # Joined over 40 ms, so a part comes in on its downbeat without a click.
    w = max(1, int(round(0.04 * SR / HOP)))
    for part in out:
        v = np.pad(out[part], w, mode="edge")
        out[part] = np.convolve(v, np.ones(2 * w + 1) / (2 * w + 1), mode="same")[w:-w]
    return out


def arrange(y: np.ndarray, sections: list[dict], bpm: float, seed: int = 1, end_impact: bool = True,
            stems: dict[str, np.ndarray] | None = None) -> np.ndarray:
    """`y` (samples, channels) played to the plan `sections`: the kick, the
    bass and the drums' top held back and let in per section at full
    bandwidth, the rest of the music as generated, a riser into every hit
    and lift and an impact on it. Same shape out.

    With `stems` (the take's parts, split.py, each shaped like `y`), the
    drums are the drum stem (`_arrange_stems`): its kick and top held back
    and let in, and the rest of the music, its pitched attacks included,
    plays as written. Without them the drums are the harmonic and
    percussive median split, which carries the music's pitched attacks with
    the drums and the cymbals' wash with the music (measured 2026-12-03: 8 dB
    more pitched sound in its drums than the drum stem's)."""
    if not sections:
        return y
    stereo = y.ndim == 2
    x = y.T.astype(np.float64) if stereo else y[None, :].astype(np.float64)
    n = x.shape[1]
    beat = 60.0 / bpm
    bar = 4 * beat
    f = np.fft.rfftfreq(N_FFT, 1.0 / SR).astype(np.float32)
    if stems and "drums" in stems:
        return _arrange_stems(x, stems, sections, beat, seed, end_impact, f, stereo)
    specs = [_stft(c) for c in x]
    mid = np.abs(sum(specs) / len(specs))
    pm = percussive_mask(mid)
    times = np.arange(len(mid)) * HOP / SR
    tr = _tracks(sections, times, bar)
    bass_band = _below(f, 110.0, 180.0)
    perc = _drum_gain(tr, f)
    g = lambda part: (10 ** (tr[part] / 20))[:, None].astype(np.float32)
    harm = bass_band * g("bass") + (1 - bass_band)
    G = (pm * perc + (1 - pm) * harm).astype(np.float32)
    out = np.stack([_istft(S * G, n) for S in specs])
    return _finish(out, sections, beat, seed, end_impact, (specs, G, pm), stereo)


def _below(f: np.ndarray, lo: float, hi: float) -> np.ndarray:
    """1 under `lo`, 0 over `hi`, a straight line in log frequency between."""
    return np.clip((np.log(hi) - np.log(np.maximum(f, 1.0))) / (np.log(hi) - np.log(lo)), 0, 1)[None, :]


def _drum_gain(tr: dict, f: np.ndarray) -> np.ndarray:
    """The drums' gain per frame and bin: the kick (under 150 to 300 Hz) and
    the top each at its part's level, the hats and cymbals (above HATS_HZ)
    held on their own when the model brings them in off the phrase (`holds`)."""
    kick_band = _below(f, 150.0, 300.0)
    hats_band = 1 - _below(f, HATS_HZ * 0.75, HATS_HZ)
    g = lambda part: (10 ** (tr[part] / 20))[:, None].astype(np.float32)
    return (kick_band * g("kick") + (1 - kick_band) * g("top") * (1 + hats_band * (g("hats") - 1))).astype(np.float32)


def _arrange_stems(x: np.ndarray, stems: dict[str, np.ndarray], sections: list[dict], beat: float, seed: int,
                   end_impact: bool, f: np.ndarray, stereo: bool) -> np.ndarray:
    """`arrange` with the drums as their own part (`x` channels first;
    `stems["drums"]` shaped as the take): the drum stem through the kick and
    top gains, and everything else (the take less the drums) with its bass
    held by its low band, as from one stream.

    The bass is held by its low band rather than as a whole stem: muting
    the whole bass part took its overtones out of the open too, and on five
    takes of 2026-12-04 that left the open of a dance take 1.1 LU deeper
    than the loudness range allows (LRA_MOST) and three takes failing
    checks one stream passed; with only the drums from their stem the
    checks held (one 0.1 dB short of a build's rise) and every open's drums
    sat 4 to 8 dB further back (Scripts/music-model/stems_arrange.py)."""
    n = x.shape[1]
    drums = (np.asarray(stems["drums"], dtype=np.float64).T if stereo
             else np.asarray(stems["drums"], dtype=np.float64)[None, :])[:, :n]
    music = x - drums
    dspecs = [_stft(c) for c in drums]
    times = np.arange(len(dspecs[0])) * HOP / SR
    tr = _tracks(sections, times, 4 * beat)
    Gd = _drum_gain(tr, f)
    played = np.stack([_istft(S * Gd, n) for S in dspecs])
    del dspecs
    bass_band = _below(f, 110.0, 180.0)
    Gm = (bass_band * (10 ** (tr["bass"] / 20))[:, None] + (1 - bass_band)).astype(np.float32)
    mspecs = [_stft(c) for c in music]
    out = played + np.stack([_istft(S * Gm, n) for S in mspecs])
    # The ending holds the music, never the drums.
    ring = (mspecs, Gm, np.zeros((len(times), 1), np.float32))
    return _finish(out, sections, beat, seed, end_impact, ring, stereo)


def _finish(out: np.ndarray, sections: list[dict], beat: float, seed: int, end_impact: bool, ring,
            stereo: bool) -> np.ndarray:
    """The arranged music `out` (channels, samples) with a riser into every
    hit and lift, an impact on it, and the ending rung out from `ring`
    (the spectra, gains and drum share `ring_out` holds the chord from)."""
    full = [s for s in sections if s["kind"] in ("hit", "lift")]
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
    end = next((s for s in sections if s["kind"] == "end"), None)
    if end is not None and not lands(out.shape[1] / SR, end["start"], beat):
        # The hit would not land: no hit, no hold, no room; the music plays
        # on and fades down to the edit's end.
        cue = next((s["start"] for s in sections if s.get("cue")), None)
        out, length = fade_down(out, beat, fade_seconds(beat, out.shape[1] / SR, cue))
        end["ring"] = "fade"
        end["fade"] = round(length, 3)
    elif end is not None and ring is not None:
        specs, G, pm = ring
        end["ring"] = ending_kind(specs, G, pm, end["start"], beat, full=out)
        out = ring_out(out, specs, G, pm, end["start"], beat, level, rng, end_impact, kind=end["ring"])
    out = out.astype(np.float32)
    return out.T if stereo else out[0]


def end_curve(t: np.ndarray, t0: float, seconds: float, beat: float) -> np.ndarray:
    """The ending's level (dB) at times `t`: 0 until `t0`, then falling in a
    straight line in dB (a natural, exponential decay) to -30 a little
    before the edit's end and on to END_FLOOR_DB at it."""
    t30 = max(t0 + 0.6, seconds - max(0.35 * beat, 0.2))
    out = np.zeros(len(t))
    m = (t > t0) & (t <= t30)
    out[m] = -30.0 * (t[m] - t0) / (t30 - t0)
    m = t > t30
    out[m] = -30.0 + (END_FLOOR_DB + 30.0) * np.minimum(1.0, (t[m] - t30) / max(seconds - t30, 1e-3))
    return out


def _harmonic(specs: list[np.ndarray], G: np.ndarray, pm: np.ndarray, rows) -> np.ndarray:
    """The arranged music's sustained magnitude (frames `rows`, bins), the
    channels averaged: what is left of it with the drums out."""
    return sum(np.abs(S[rows]) for S in specs) / len(specs) * G[rows] * (1 - pm[rows])


def _peak_bins(mag: np.ndarray, most: int, lo: float = 100.0, hi: float = 4000.0) -> np.ndarray:
    """The `most` strongest local maxima of `mag` (bins of an N_FFT spectrum)
    between `lo` and `hi` Hz, within 30 dB of the strongest."""
    f = np.arange(len(mag)) * SR / N_FFT
    i = np.where((mag[1:-1] >= mag[:-2]) & (mag[1:-1] > mag[2:]))[0] + 1
    i = i[(f[i] >= lo) & (f[i] <= hi)]
    if not len(i):
        return i
    i = i[mag[i] >= mag[i].max() * 10 ** (-30 / 20)]
    return np.sort(i[np.argsort(mag[i])[::-1][:most]])


def ending_kind(specs: list[np.ndarray], G: np.ndarray, pm: np.ndarray, at: float, beat: float,
                full: np.ndarray | None = None) -> str:
    """How the music ends after its final downbeat at `at`, chosen by the
    music itself: "stop" when the chord it struck there dies STOP_DECAY_DB
    within the beat (a stab: the music stops, and the room rings) or when
    the drums carry the hit (the music under STOP_MUSIC_SHARE of the
    arranged mix `full`, channels by samples, through that beat),
    "play" when the music itself holds that chord to the edit's end (its
    sustained spectrum within PLAY_SAME of the downbeat's, every note within
    PLAY_CENTS), else "hold" (the chord held in tune while it rings out).
    `specs` are the take's channels' spectra, `G` the arrangement's gains and
    `pm` its drum share, as `ring_out` takes them."""
    frames = len(G)
    times = np.arange(frames) * HOP / SR
    seconds = times[-1] if frames else 0.0
    take = np.where((times >= at) & (times < at + beat / 2))[0]
    if not len(take):
        return "hold"
    ref = _harmonic(specs, G, pm, take).mean(axis=0)
    pk = _peak_bins(ref, 6)
    if not len(pk):
        return "hold"
    near = np.unique(np.clip(np.concatenate([pk - 1, pk, pk + 1]), 0, len(ref) - 1))

    def level(a: float, b: float) -> float | None:
        rows = np.where((times >= a) & (times < b))[0]
        return float(_harmonic(specs, G, pm, rows)[:, near].sum(axis=1).mean()) if len(rows) else None

    attack = level(at + 0.02, at + 0.12)
    late = level(at + 0.6 * beat, at + 0.95 * beat)
    if attack and late is not None and late < attack * 10 ** (-STOP_DECAY_DB / 20):
        return "stop"
    a, b = int(at * SR), int((at + beat) * SR)
    if full is not None and b <= full.shape[1]:
        first = int(max(0.0, at - 0.1) * SR)
        lo, hi = first // HOP, b // HOP + 4
        played = np.stack([_istft(S[lo:hi] * G[lo:hi] * (1 - pm[lo:hi]), (hi - lo) * HOP) for S in specs])
        # The frames' own clock: frame `lo` is centred on sample lo * HOP.
        u, v = a - lo * HOP, b - lo * HOP
        heard = float(np.mean(full[:, a:b] ** 2))
        if heard > 0 and float(np.mean(played[:, u:v] ** 2)) < STOP_MUSIC_SHARE * heard:
            return "stop"
    # Held by the music itself to where the ring is 30 dB down: its shape
    # the downbeat's, and its notes read as finely as `ring_pitch` reads
    # the ring (the arrangement's 2048 sample frames read 12 to 38 cents of
    # noise off a chord the model held steady).
    t30 = max(at + beat + 0.6, seconds - max(0.35 * beat, 0.2))
    band = (np.arange(len(ref)) * SR / N_FFT >= 100) & (np.arange(len(ref)) * SR / N_FFT <= 4000)
    r = ref[band]
    a = at + beat
    while a + beat / 2 <= t30:
        rows = np.where((times >= a) & (times < a + beat / 2))[0]
        if len(rows) < 2:
            break
        h = _harmonic(specs, G, pm, rows).mean(axis=0)
        if float(np.dot(h[band], r) / max(np.linalg.norm(h[band]) * np.linalg.norm(r), 1e-12)) < PLAY_SAME:
            return "hold"
        a += beat / 2
    n = int(min(len(G) * HOP, (t30 + RING_N / SR) * SR))
    music = np.stack([_istft(S[: n // HOP + 1] * G[: n // HOP + 1] * (1 - pm[: n // HOP + 1]), n) for S in specs])
    read = ring_pitch(music.T, at, beat, gone=200.0)
    if not read["partials"] or max(read["worstCents"]) > PLAY_CENTS:
        return "hold"
    return "play"


# The held chord is read off the music over the hit's first beat in windows
# of HOLD_N samples, every HOLD_HOP: fine enough to tell apart two notes 11 Hz
# apart (the STFT the arrangement uses, 2048, blended a detuned pair 48
# cents apart near 650 Hz into one note at the lower, 2026-12-08).
HOLD_N = 8192
HOLD_HOP = 1024


def _held(music: np.ndarray, at: float, beat: float, n: int, struck: bool = False,
          wide: np.random.Generator | None = None) -> np.ndarray:
    """The chord the music (channels, `n` samples, drums out) struck at `at`
    held in tune from its first beat to the end (channels, `n` samples; zero
    before): its spectrum over that beat, every bin turning at the
    frequency of the peak it belongs to, from the phase it had in the middle
    of the beat (a phase vocoder freeze with each peak's bins locked to it,
    so every note rings as the sinusoid it was rather than as noise around
    it). `struck`: each note at its loudest in that beat (the chord as it
    was hit, for a room to ring), else at its power through it. `wide`
    (a random generator): each note turned a fixed random phase, up to
    WIDE_TURN of a turn, between the ears (a still, wide image that never
    moves a note's pitch). Either way
    every note comes out at its own level, so nothing
    is matched afterwards: matching the whole sound took the music's attacks
    and the cymbal wash a median split leaves in it for chord, and pushed
    the chord up 3 to 9 dB."""
    w = np.hanning(HOLD_N + 1)[:-1]
    a, e = int(at * SR), int((at + beat) * SR)
    starts = list(range(a, max(a + 1, e - HOLD_N + 1), HOLD_HOP))
    starts = [s0 for s0 in starts if s0 + HOLD_N <= n] or [max(0, n - HOLD_N)]
    F = [np.stack([np.fft.rfft(c[s0:s0 + HOLD_N] * w) for s0 in starts]) for c in music]
    mags = [np.abs(X).max(axis=0) if struck else np.sqrt((np.abs(X) ** 2).mean(axis=0)) for X in F]
    mag = sum(mags)
    k = np.arange(len(mag))
    expected = 2 * np.pi * k * HOLD_HOP / HOLD_N
    if len(starts) >= 2:
        X = sum(F)
        prod = (X[1:] * np.conj(X[:-1])).sum(axis=0)
        adv = expected + np.angle(prod * np.exp(-1j * expected))
    else:
        adv = expected
    peaks = np.where((mag[1:-1] >= mag[:-2]) & (mag[1:-1] > mag[2:]))[0] + 1
    if len(peaks):
        # Each bin to the peak whose lobe it is in: bounded by the lowest
        # bin between neighbouring peaks.
        cuts = np.array([p + int(np.argmin(mag[p:q + 1])) for p, q in zip(peaks[:-1], peaks[1:])], dtype=int)
        owner = np.searchsorted(cuts, k, side="right")
        adv = adv[peaks[owner]]
    else:
        owner = k
    turn = (wide.uniform(-0.5, 0.5, int(owner.max()) + 1)[owner] * 2 * np.pi * WIDE_TURN if wide is not None
            else np.zeros(len(mag)))
    r = len(starts) // 2
    # From a whole window before the downbeat, so every sample from it on
    # is covered by as many windows as any other.
    first = -((starts[r] - a) // HOLD_HOP) - HOLD_N // HOLD_HOP
    begin = starts[r] + first * HOLD_HOP
    frames = (n - begin) // HOLD_HOP + 1
    out = np.zeros((len(music), max(0, begin) + frames * HOLD_HOP + HOLD_N))
    norm = np.zeros(out.shape[1])
    ww = w * w
    for c, (X, mg) in enumerate(zip(F, mags)):
        for lo in range(0, frames, 64):
            rows = (first + np.arange(lo, min(frames, lo + 64)))[:, None]
            side = turn * ((0.5 if c == 0 else -0.5) if len(F) == 2 else 0.0)
            Y = np.fft.irfft(mg[None, :] * np.exp(1j * (np.angle(X[r])[None, :] + side[None, :] + rows * adv[None, :])),
                             n=HOLD_N, axis=1) * w
            for j, fr in enumerate(Y):
                i = begin + (lo + j) * HOLD_HOP
                cut = max(0, -i)
                out[c, i + cut:i + HOLD_N] += fr[cut:]
                if c == 0:
                    norm[i + cut:i + HOLD_N] += ww[cut:]
    out /= np.maximum(norm, 1e-8)
    return out[:, :n]


def room(x: np.ndarray, rng: np.random.Generator, envelope: np.ndarray | None = None) -> np.ndarray:
    """`x` (channels, samples) as heard in a room: convolved with a stereo
    impulse response of noise, a little different in each ear, 12 ms after
    the sound and falling ROOM_RT60 to 60 dB down, or along `envelope` (its
    level per sample, from the sound) when given. Each ear's response has
    unit energy, so a steady sound comes back about as loud as it went in.
    Same shape out. A room is linear: every note in it rings at its own
    pitch."""
    n = x.shape[1]
    if envelope is None:
        length = min(n, int(1.5 * ROOM_RT60 * SR))
        envelope = 10 ** (-3.0 * np.arange(length) / SR / ROOM_RT60)
    length = len(envelope)
    pre = int(0.012 * SR)
    t = np.arange(length) / SR
    env = envelope * np.minimum(1.0, t / 0.02)
    out = np.zeros_like(x)
    size = 1 << int(np.ceil(np.log2(n + length + pre)))
    for c in range(x.shape[0]):
        h = np.zeros(length + pre)
        h[pre:] = rng.standard_normal(length) * env
        h /= max(float(np.sqrt(np.sum(h ** 2))), 1e-12)
        out[c] = np.fft.irfft(np.fft.rfft(x[c], size) * np.fft.rfft(h, size), size)[:n]
    return out


def ring_out(out: np.ndarray, specs: list[np.ndarray], G: np.ndarray, pm: np.ndarray, at: float,
             beat: float, level: float, rng: np.random.Generator, with_impact: bool = True,
             kind: str | None = None) -> np.ndarray:
    """The final hit: the downbeat at `at` plays its first beat as written,
    then the drums stop and the music ends the way it chose
    (`ending_kind`, or `kind`): the chord it struck there held in tune and
    rung out ("hold"), the music as written rung out with the drums out
    ("play"), or the music stopped with only the room ringing ("stop").
    The ring falls on `end_curve` to the edit's end, in a room (`room`),
    with an impact under the downbeat whose hall rings as long as the chord
    (`with_impact`: never under music asked to stay even, where a boom would
    be a hit nobody asked for). `out` is (channels, samples), already
    arranged; `specs` its channels' spectra before the arrangement's gains
    `G`, `pm` its drum share."""
    n = out.shape[1]
    seconds = n / SR
    times = np.arange(len(G)) * HOP / SR
    t0 = at + beat
    if t0 >= seconds - 0.5:
        return out
    take = (times >= at) & (times < at + beat / 2)
    if not take.any():
        return out
    kind = kind or ending_kind(specs, G, pm, at, beat)
    t = np.arange(n) / SR
    curve = 10 ** (end_curve(t, t0, seconds, beat) / 20)
    # The music as written, drums out: what the ring and the room are made of.
    music = np.stack([_istft(S * G * (1 - pm), n) for S in specs])
    if kind == "stop":
        # Out by the end of the beat: the next one never starts.
        u = np.clip((t - t0 + STOP_FADE) / STOP_FADE, 0.0, 1.0)
        gate = np.cos(0.5 * np.pi * u)
        # What rings is the chord struck on the downbeat, held in tune,
        # wide, and falling on end_curve, in its room: a room fed only the
        # hit rang each note as a band of noise around it as it died, which
        # wandered 20 to 50 cents.
        held = _held(music, at, beat, n, struck=True, wide=rng)
        rung = held * (curve * (t >= at))[None, :]
        out = (out * gate[None, :] + rung * (1 - gate)[None, :] * 10 ** (STOP_ROOM_DB / 20)
               + room(rung, rng) * 10 ** ((STOP_ROOM_DB + STOP_WET_DB) / 20))
    else:
        # Handed over through the last HANDOVER s of the first beat, so the
        # next beat (the music moving on, its kick) never starts under the
        # ring: from the end of the beat it leaked 150 ms of the next one.
        u = np.clip((t - t0 + HANDOVER) / HANDOVER, 0.0, 1.0)
        gate = np.cos(0.5 * np.pi * u)
        after = (t >= t0 - HANDOVER - 1e-9)[None, :]
        if kind == "play":
            # The same music on both sides of the join: a straight crossfade.
            ring = music * (1 - gate)[None, :] * curve[None, :] * after
        else:
            held = _held(music, at, beat, n)
            ring = held * (np.sin(0.5 * np.pi * u) * curve)[None, :] * after
        # The room blooms as the music hands over to the ring: fed the
        # first beat too, it rang the hit into the ring and held it up.
        out = out * gate[None, :] + ring + room(ring, rng) * 10 ** (ROOM_DB / 20)
    # Whatever still rings falls to the floor with the edit's end.
    straight = -30.0 * np.maximum(0.0, t - t0) / max(1e-3, max(t0 + 0.6, seconds - max(0.35 * beat, 0.2)) - t0)
    out *= 10 ** (np.minimum(0.0, end_curve(t, t0, seconds, beat) - straight) / 20)[None, :]
    if not with_impact:
        return out
    # An impact on the downbeat; its hall rings with the chord, so the ring
    # keeps its brightness as it falls (a hall dying faster than the chord
    # took half its brightness away, heard as falling).
    k = int(round(at * SR))
    hit = impact(rng, beat, length=max(3.0, seconds - at), hall=END_HALL,
                 hall_level=END_HALL_LEVEL) * level * 10 ** (END_IMPACT_DB / 20)
    span = min(hit.shape[1], n - k)
    if span > 0:
        out[:, k:k + span] += hit[:, :span] * np.minimum(1.0, curve[k:k + span])[None, :]
    return out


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


def impact(rng: np.random.Generator, beat: float, length: float = 3.0, hall: float | None = 0.9,
           hall_level: float = 0.3) -> np.ndarray:
    """An impact, stereo, RMS 1 over its first 300 ms: a sub drop (a sine
    falling from 75 to 38 Hz), a short burst of bright noise for the crack,
    and a long noise tail that rings like a hall, full band like the music
    it lands on (a crack low passed at 3.5 kHz under a loud sub made the
    second of every hit read as muffled, 2026-11-30). `length` s long, its
    hall falling with a time constant of `hall` s (None: never on its own,
    for a hall the caller fades), `hall_level` its share."""
    n = int(length * SR)
    t = np.arange(n) / SR
    freq = 38.0 + 37.0 * np.exp(-t / 0.12)
    sub = np.sin(2 * np.pi * np.cumsum(freq) / SR) * np.exp(-t / 0.7) * np.minimum(1, t / 0.002)
    burst = rng.standard_normal((2, n)) * np.exp(-t / 0.05)
    X = np.fft.rfft(burst, axis=1)
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    burst = np.fft.irfft(X / np.sqrt(1 + (fr / 12000.0) ** 2), n=n, axis=1)
    tail = rng.standard_normal((2, n))
    X = np.fft.rfft(tail, axis=1)
    tail = np.fft.irfft(X * np.exp(-0.5 * (np.log2(np.maximum(fr, 1) / 1500.0) / 2.2) ** 2), n=n, axis=1)
    tail *= (np.exp(-t / hall) if hall else 1.0) * np.minimum(1, t / 0.03)
    def unit(v):
        return v / max(float(np.sqrt(np.mean(v[..., : int(0.3 * SR)] ** 2))), 1e-9)
    out = 0.6 * unit(np.stack([sub, sub])) + 0.45 * unit(burst) + hall_level * unit(tail)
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
# An octave is playing in a bar when it is within this of its loudest. 6 dB
# since 2026-11-30: a build now holds the kick and bass back by 6 to 24 dB
# at full bandwidth rather than filtering the top away, and at 12 dB a bass
# held 9 dB back still read as playing.
BAND_ON = 6.0


def density(y: np.ndarray, bars: list[float], seconds: float) -> list[dict]:
    """Per bar: onsets (spectral flux peaks, against the track's own flux)
    and active bands (octaves within BAND_ON dB of that octave's loud level)."""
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
        p["bands"] = int((lv >= loud - BAND_ON).sum())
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
        checks = {"hit": out["hit"]["overBefore"] >= HIT_DB}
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
        # On the phrase: every change of the plan on a phrase line counted
        # from the cue, and no part of the take's own clearly arriving or
        # leaving part way through a phrase (STRAY_DB or more, the ending's
        # ring aside); and a real ending (`ending`).
        end = next((s for s in sections if s["kind"] == "end"), None)
        until = end["start"] if end else seconds
        ch = changes(y, beat, cue["start"], until)
        planned = [{"kind": s["kind"], "t": s["start"], "bar": round((s["start"] - cue["start"]) / bar, 2),
                    "fromPhrase": round((s["start"] - cue["start"]) / bar
                                        - PHRASE * round((s["start"] - cue["start"]) / bar / PHRASE), 2)}
                   for s in sections if s["start"] > 0]
        out["phrase"] = {"plan": planned, "changes": ch,
                         "stray": [c for c in ch if c["where"] == "stray" and abs(c["db"]) >= STRAY_DB]}
        checks["onPhrase"] = (not out["phrase"]["stray"]
                              and all(abs(p["fromPhrase"]) < 1e-3 for p in planned if p["kind"] != "end"))
        out["ending"] = {k: v for k, v in ending(y).items() if k != "tail"}
        checks["ending"] = out["ending"]["pass"]
        # Full band, no lurch, a hit that is not a slam (clarity's bars).
        c = clarity(y, sections, bars=bars)
        out["clarity"] = {k: v for k, v in c.items() if k != "perSecond"}
        for k in ("fullBand", "noLurch", "lra", "hitSize", "buildRises", "neverUnderHit"):
            if k in c["checks"]:
                checks[k] = c["checks"][k]
        out["checks"] = checks
        out["pass"] = all(checks.values())
    return out


# ---------------------------------------------------------------- the ending

# How a track ends, the user on 2026-11-30 ("it doesn't wrap up at all,
# just stops mid beat"): after its last loud moment it decays for at least
# ENDING_DECAY s to ENDING_GONE dB under its loud passages, and nothing in
# that decay falls CUT_STEP dB inside 100 ms from above CUT_ABOVE dB.
ENDING_LOUD = -12.0
ENDING_GONE = -40.0
ENDING_DECAY = 1.0
CUT_ABOVE = -30.0
CUT_STEP = 15.0


def ending(y: np.ndarray) -> dict:
    """How `y` ends, read in 100 ms blocks against its loud level (the 90th
    percentile): when its last loud block is (`lastLoud`), how long it takes
    from there to fall ENDING_GONE under (`decay`; None when it never does
    before the file ends), the level it was cut off from (`cutDb`: the
    highest block that fell CUT_STEP dB into the next, or the last block
    when it never falls ENDING_GONE; -120 when nothing was cut), and
    `pass`. Silence after a cut is still a cut: the clear-4 dance take
    played its full beat to 29.7 s and fell 50 dB inside 100 ms, and the
    old check read the silence after it as a ring out."""
    mono = _mono(y)
    w = int(0.1 * SR)
    nb = len(mono) // w
    if nb < 10:
        return {"pass": False, "decay": None, "cutDb": 0.0, "lastLoud": None}
    rms = np.sqrt((mono[: nb * w].reshape(nb, w) ** 2).mean(axis=1))
    db = 20 * np.log10(np.maximum(rms, 1e-9))
    r = db - float(np.percentile(db, 90))
    loud = np.where(r >= ENDING_LOUD)[0]
    last = int(loud[-1]) if len(loud) else 0
    gone = [j for j in range(last + 1, nb) if r[j] <= ENDING_GONE]
    decay = round((gone[0] - last) * 0.1, 2) if gone else None
    cut = -120.0
    for j in range(last + 1, nb):
        if r[j - 1] > CUT_ABOVE and r[j - 1] - r[j] >= CUT_STEP:
            cut = max(cut, float(r[j - 1]))
    if not gone:
        cut = max(cut, float(r[-1]))
    ok = decay is not None and decay >= ENDING_DECAY and cut <= CUT_ABOVE
    return {"pass": bool(ok), "decay": decay, "cutDb": round(cut, 1),
            "lastLoud": round((last + 1) * 0.1, 2), "tail": [round(float(v), 1) for v in r[-25:]]}


# How the ending's chord is read (`ring_pitch`): an 8192 sample window
# zero padded eight times (a coarser one cannot tell 8 cents apart), a note
# looked for within RING_SEARCH cents of where it sat (a reading at the edge
# is as far off as can be told), and only while it stands RING_TONAL dB over
# the spectrum around it (under that it is not a note any more).
RING_N = 8192
RING_SEARCH = 60.0
RING_TONAL = 10.0


def _ring_spectrum(mono: np.ndarray, t: float) -> tuple[np.ndarray, float]:
    a = max(0, int(t * SR))
    seg = mono[a:a + RING_N]
    if len(seg) < RING_N:
        seg = np.pad(seg, (0, RING_N - len(seg)))
    S = np.abs(np.fft.rfft(seg * np.hanning(RING_N), 8 * RING_N))
    return S, 20 * math.log10(float(np.sqrt(np.mean(seg ** 2))) + 1e-12)


def _refined(S: np.ndarray, i: int) -> float:
    """The frequency of the peak at bin `i` of a `_ring_spectrum`, between
    bins (a parabola through the log magnitudes either side)."""
    hz = SR / (8 * RING_N)
    if 0 < i < len(S) - 1:
        a, b, c = (math.log(max(float(v), 1e-20)) for v in S[i - 1:i + 2])
        d = a - 2 * b + c
        if d < 0:
            return (i + 0.5 * (a - c) / d) * hz
    return i * hz


def ring_pitch(y: np.ndarray, at: float, beat: float, partials: int = 3, step: float = 0.1,
               gone: float = 40.0, notes: list[float] | None = None) -> dict:
    """Whether the ending holds its chord in tune as it rings: the strongest
    `partials` notes of the final downbeat at `at` (peaks 120 Hz to 2 kHz
    standing RING_TONAL dB over the spectrum around them through the hit's
    first beat, so not a drum, and a semitone apart at least), found again
    every `step` s from the end of that beat until the ring is `gone` dB
    under the downbeat, and each one's worst distance from where it sat
    (`worstCents`; `ringDrift`, how far apart its readings in the ring were;
    `downbeatSpread`, how far apart they were through the hit's beat, all in
    cents), every reading counted: a note smeared into noise reads
    wherever its noise peaks, which is what is heard. `lost` counts the
    readings where a note no longer stood over the spectrum around it. With
    the ring's brightness (spectral centroid, 60 Hz to 4 kHz, by magnitude)
    in the first quarter second after the hit and when last read
    (`centroidFall`, the share it lost), and how long after the hit the
    sound is `gone` dB under the hit's loudest 100 ms (`tail`, s). `notes`
    (Hz) are the chord's notes when known (read off the music with its
    drums out: a drum's ring reads as a note in the whole mix)."""
    mono = _mono(y)
    f = np.fft.rfftfreq(8 * RING_N, 1.0 / SR)
    _, db0 = _ring_spectrum(mono, at)
    starts = np.arange(at, max(at, at + beat - RING_N / SR) + 1e-9, 0.05)
    S0 = np.mean([_ring_spectrum(mono, s)[0] for s in starts], axis=0)

    def stands(S: np.ndarray, j: int) -> bool:
        around = np.where((f >= f[j] * 2 ** (-1 / 3)) & (f <= f[j] * 2 ** (1 / 3)))[0]
        return 20 * math.log10(max(float(S[j]), 1e-20) / max(float(np.median(S[around])), 1e-20)) >= RING_TONAL

    band = np.where((f >= 120) & (f <= 2000))[0]
    i = band[1:-1][(S0[band[1:-1]] >= S0[band[:-2]]) & (S0[band[1:-1]] > S0[band[2:]])]
    chosen: list[float] = list(notes or [])
    for j in ([] if notes else i[np.argsort(S0[i])[::-1]]):
        if not stands(S0, int(j)):
            continue
        hz = _refined(S0, int(j))
        if all(abs(1200 * math.log2(hz / c)) >= 100 for c in chosen):
            chosen.append(hz)
        if len(chosen) == partials:
            break
    def read(S: np.ndarray, hz: float) -> float:
        k = np.where((f >= hz * 2 ** (-RING_SEARCH / 1200)) & (f <= hz * 2 ** (RING_SEARCH / 1200)))[0]
        j = int(k[np.argmax(S[k])])
        return _refined(S, j) if j not in (k[0], k[-1]) else float(f[j])

    # How far apart each note's readings through the hit's beat were: a
    # note the music itself wobbles there (a detuned pair beating 7 Hz
    # apart reads 80 to 100 cents wide) has no one place it sat.
    beat_spectra = [_ring_spectrum(mono, s)[0] for s in starts]
    spread = []
    for hz in chosen:
        got = [read(S, hz) for S in beat_spectra]
        spread.append(round(1200 * math.log2(max(got) / min(got)), 1))
    ring: list[list[float]] = [[] for _ in chosen]
    lo = (f > 60) & (f < 4000)
    centroid = lambda S: float((S[lo] * f[lo]).sum() / max(float(S[lo].sum()), 1e-20))
    first = centroid(_ring_spectrum(mono, at + 0.1)[0])
    last = first
    worst = [0.0] * len(chosen)
    lost = [0] * len(chosen)
    steps = 0
    t = at + beat
    while t + RING_N / SR <= len(mono) / SR:
        S, db = _ring_spectrum(mono, t)
        if db < db0 - gone:
            break
        steps += 1
        last = centroid(S)
        for p, hz in enumerate(chosen):
            got = read(S, hz)
            ring[p].append(got)
            worst[p] = max(worst[p], abs(1200 * math.log2(got / hz)))
            lost[p] += 0 if stands(S, int(np.argmin(np.abs(f - got)))) else 1
        t += step
    w = int(0.1 * SR)
    blocks = mono[int(at * SR):]
    nb = len(blocks) // w
    rms = 20 * np.log10(np.sqrt((blocks[:nb * w].reshape(nb, w) ** 2).mean(axis=1)) + 1e-12)
    hit = float(rms[:max(1, int(round(beat / 0.1)))].max()) if nb else 0.0
    under = np.where(rms < hit - gone)[0]
    tail = float(under[0] * 0.1) if len(under) else nb * 0.1
    return {"partials": [round(h, 2) for h in chosen], "worstCents": [round(c, 1) for c in worst],
            "downbeatSpread": spread,
            "ringDrift": [round(1200 * math.log2(max(r) / min(r)), 1) if r else 0.0 for r in ring],
            "lost": lost, "steps": steps, "centroidFirst": round(first), "centroidLast": round(last),
            "centroidFall": round(max(0.0, 1 - last / max(first, 1e-9)), 3), "tail": round(tail, 2)}


# ---------------------------------------------------------------- clarity

# What the user asked of every reel track on 2026-11-30, after an
# arrangement that held sections back with a low pass on the whole mix and
# rode their level ("the intro is excessively muffled ... the volume and
# quality just jumps and jumps"): full band in every second, and a level
# that builds and hits but never lurches.
# Each 1 s window's share of energy above HF_HZ is at least HF_FLOOR of the
# median share in the track's full sections (its hits and lifts; with no
# plan, its loud seconds).
HF_HZ = 4000.0
HF_FLOOR = 0.5
# 3 s loudness never moves more than STEP_DB within STEP_S, except rising
# into a planned hit or lift.
STEP_DB = 4.0
STEP_S = 2.0
# A hit rises at most HIT_MOST over the end of its build, and at least
# HIT_LEAST so it is heard as a hit.
HIT_MOST = 6.0
HIT_LEAST = 1.0
# A build has risen steadily over its last bars: up BUILD_RISE in two bars,
# no bar more than BUILD_SLACK under the one before.
BUILD_RISE = 0.5
BUILD_SLACK = 0.3
# After the first hit, nothing falls more than UNDER_HIT under it but one
# breakdown.
UNDER_HIT = 6.0
# The quiet to loud range (EBU Tech 3342 LRA) of a whole track.
LRA_MOST = 8.0
# The fade in at the very start: seconds this far under the median level.
FADE_IN_DB = 6.0
LRA_STEADY = 4.0


def hf_shares(y: np.ndarray, window: float = 1.0) -> np.ndarray:
    """Each `window` s's share of its energy above HF_HZ (0 to 1), and NaN
    where it is silent."""
    mono = _mono(y)
    w = int(window * SR)
    n = len(mono) // w
    if n == 0:
        return np.zeros(0)
    blocks = mono[: n * w].reshape(n, w) * np.hanning(w)[None, :]
    p = np.abs(np.fft.rfft(blocks, axis=1)) ** 2
    f = np.fft.rfftfreq(w, 1.0 / SR)
    total = p[:, f >= 20].sum(axis=1)
    return np.where(total > 1e-9, p[:, f >= HF_HZ].sum(axis=1) / np.maximum(total, 1e-12), np.nan)


def lra(steps: np.ndarray) -> float:
    """Loudness range, EBU Tech 3342: the 10th to the 95th percentile of the
    3 s loudness, every 100 ms, gated at -70 LUFS and 20 LU under the mean."""
    st = loudness_track(steps, 3.0)[29:]
    st = st[st > -70]
    if len(st) < 2:
        return 0.0
    rel = float(_lufs(np.array([np.mean(10 ** ((st + 0.691) / 10))]))[0]) - 20.0
    st = st[st > rel]
    if len(st) < 2:
        return 0.0
    return float(np.percentile(st, 95) - np.percentile(st, 10))


# Struck against held (the user, 2026-12-01, of Ambient: "piano and bells
# are not ambient", "Ambient should not have harsh tones like piano notes, it
# needs to be soothing and soft"). The share of the 500 Hz to 10 kHz band's
# energy that a harmonic/percussive split (median filters across time and
# across frequency) puts in the struck part. A soft real ambient cue
# (Singularity, Audio Network) reads 0.10; eleven Ambient takes with bells
# and piano in their words read 0.15 to 0.41, median 0.32. A steady take
# over SOFT_STRUCK is ranked under one that is not (compose.score).
SOFT_STRUCK = 0.20
_STRUCK_FFT = 2048
_STRUCK_HOP = 512
_STRUCK_KERNEL = 31


def _median_along(S: np.ndarray, axis: int, n: int) -> np.ndarray:
    """A running median of `n` along `axis` (edges held), in row blocks so a
    minute of music stays a few tens of MB."""
    h = n // 2
    out = np.empty_like(S)
    step = 32
    if axis == 1:
        P = np.pad(S, [(0, 0), (h, h)], mode="edge")
        for r in range(0, S.shape[0], step):
            out[r:r + step] = np.median(np.lib.stride_tricks.sliding_window_view(P[r:r + step], n, axis=1), axis=-1)
    else:
        P = np.pad(S, [(h, h), (0, 0)], mode="edge")
        for c in range(0, S.shape[1], step * 8):
            out[:, c:c + step * 8] = np.median(np.lib.stride_tricks.sliding_window_view(P[:, c:c + step * 8], n, axis=0), axis=-1)
    return out


def struck(y: np.ndarray) -> float:
    """How much of `y`'s upper band is struck notes (attacks that die away:
    piano, bells, plucks, hits) rather than held tone, 0 to 1."""
    m = (y.mean(axis=1) if y.ndim == 2 else y).astype(np.float32)
    if len(m) < _STRUCK_FFT * 4:
        return 0.0
    frames = np.lib.stride_tricks.sliding_window_view(m, _STRUCK_FFT)[::_STRUCK_HOP] * np.hanning(_STRUCK_FFT).astype(np.float32)
    k = np.fft.rfftfreq(_STRUCK_FFT, 1.0 / SR)
    band = (k >= 500.0) & (k < 10000.0)
    S = (np.abs(np.fft.rfft(frames, axis=1))[:, band].T ** 2).astype(np.float32)
    total = float(S.sum())
    if total <= 0.0:
        return 0.0
    held = _median_along(S, 1, _STRUCK_KERNEL)
    hit = _median_along(S, 0, _STRUCK_KERNEL)
    return float(np.sum(hit * (hit > held)) / total)


def clarity(y: np.ndarray, sections: list[dict] | None = None, steady: bool = False,
            bars: list[float] | None = None) -> dict:
    """Whether `y` is full band in every second and moves without lurching
    (the bars above), with every number they are read from: per second its
    3 s loudness and high band share, every step, the hit's rise over its
    build, what falls under the hit, and the LRA."""
    seconds = (y.shape[0] if y.ndim == 2 else len(y)) / SR
    steps = _kpower(y)
    st3 = loudness_track(steps, 3.0)
    st1 = loudness_track(steps, 1.0)
    hf = hf_shares(y)
    n1 = len(hf)
    # Loudness of each 1 s window (the one ending at its end).
    l1 = np.array([st1[min(len(st1) - 1, (i + 1) * 10 - 1)] for i in range(n1)]) if len(st1) else np.zeros(n1)
    loud = float(np.percentile(l1[l1 > -70], 90)) if (l1 > -70).any() else -70.0
    silent = (l1 < loud - 30.0) | ~np.isfinite(hf)
    full = [s for s in (sections or []) if s["kind"] in ("hit", "lift")]
    if full:
        ref = [i for i in range(n1) if any(s["start"] <= i and i + 1 <= s["end"] for s in full) and not silent[i]]
    else:
        ref = [i for i in range(n1) if not silent[i] and l1[i] >= loud - 6.0]
    ref_share = float(np.median(hf[ref])) if ref else float(np.nanmedian(hf)) if n1 else 0.0
    floor = HF_FLOOR * ref_share
    # The ending rings out (its top goes first, as a real one does): the
    # last 3 s are read for loudness only. The start fades in: the seconds
    # before the music first comes within FADE_IN_DB of its median level
    # (2 s at most) are the first notes arriving, not a muffled passage.
    tail = seconds - 3.0
    ends = [s for s in (sections or []) if s["kind"] == "end"]
    if ends:
        tail = min(tail, ends[0]["start"])
    heard = l1[~silent] if (~silent).any() else l1
    med = float(np.median(heard)) if len(heard) else -70.0
    start = 0
    while start < min(2, n1) and l1[start] < med - FADE_IN_DB:
        start += 1
    dark = [i for i in range(start, n1) if not silent[i] and hf[i] < floor and i + 1 <= tail]
    # Dull is a dark second WE made: with the model's own take's shares in
    # the plan ("hfRaw", per second on this take's time line), a second is
    # dull only where its share fell under HF_FLOOR of what the take had
    # there (against the full sections' ratio, so the master's steady tone
    # is not counted). A dark passage the model wrote (its low strings
    # alone) is the music: 26 of 26 real library cues have 3 to 27 s under
    # the absolute floor in their first minute (2026-12-01).
    raw = (sections[0].get("hfRaw") if sections else None) or []
    if raw:
        rawv = np.array([np.nan if v is None else float(v) for v in raw], dtype=float)
        ratio = lambda i: hf[i] / rawv[i] if i < len(rawv) and np.isfinite(rawv[i]) and rawv[i] > 0 else np.nan
        rs = [ratio(i) for i in ref]
        rs = [r for r in rs if np.isfinite(r)]
        norm = float(np.median(rs)) if rs else 1.0
        # Past the take's own shares, the absolute reading; where the take
        # itself had no top (or no sound), the model wrote it so.
        dull = [i for i in dark if i >= len(rawv)
                or (np.isfinite(ratio(i)) and ratio(i) < HF_FLOOR * norm)]
    else:
        dull = dark
    hits = [s["start"] for s in full if s["start"] > 0]
    k = int(round(STEP_S * 10))
    lurches = []
    # The first 3 s window that starts after the fade in.
    i = max(29 + k, int(start * 10) + 29 + k)
    while i < len(st3):
        a, b = st3[i - k], st3[i]
        t = (i + 1) / 10
        d = b - a
        quiet = min(a, b) < loud - 30.0
        planned = d > 0 and any(t - 5.0 < h < t for h in hits)
        ending = d < 0 and t > tail
        if abs(d) > STEP_DB and not (quiet or planned or ending):
            lurches.append({"t": round(t - STEP_S, 1), "db": round(float(d), 1),
                            "from": round(float(a), 1), "to": round(float(b), 1)})
            i += k
        else:
            i += 1
    out = {"seconds": round(seconds, 2), "lra": round(lra(steps), 1),
           "hfFull": round(ref_share * 100, 1), "hfFloor": round(floor * 100, 1),
           "perSecond": [{"t": i, "lufs1": round(float(l1[i]), 1),
                          "lufs3": round(float(st3[min(len(st3) - 1, (i + 1) * 10 - 1)]), 1),
                          "hf": None if not np.isfinite(hf[i]) else round(float(hf[i]) * 100, 1)}
                         for i in range(n1)],
           "dull": dull, "darkSeconds": dark, "lurches": lurches}
    checks = {"fullBand": not dull, "noLurch": not lurches,
              "lra": out["lra"] <= (LRA_STEADY if steady or not full else LRA_MOST)}
    if not full and not steady:
        checks["lra"] = out["lra"] <= LRA_MOST
    if full:
        bar = (bars[1] - bars[0]) if bars and len(bars) > 1 else 2.0
        first = full[0]
        hit_db = _mean_db(steps, first["start"], min(first["end"], first["start"] + 2 * bar))
        # The build's last three bars before its gap (the kick and bass out
        # for PRE_DROP_BEATS), each its mean loudness: the end of the build
        # is the loudest it gets, so the hit is read against that.
        gap = first["start"] - PRE_DROP_BEATS * bar / 4
        b3 = [_mean_db(steps, gap - (j + 1) * bar, gap - j * bar) for j in (2, 1, 0)]
        out["hit"] = {"t": first["start"], "overBuild": round(hit_db - b3[-1], 1),
                      "buildBars": [round(v, 1) for v in b3]}
        # Risen steadily: each bar at least as loud as the one before (within
        # BUILD_SLACK) and the last two bars up by BUILD_RISE in all.
        steady_rise = (b3[2] - b3[0] >= BUILD_RISE and b3[1] >= b3[0] - BUILD_SLACK
                       and b3[2] >= b3[1] - BUILD_SLACK)
        checks["hitSize"] = HIT_LEAST <= hit_db - b3[-1] <= HIT_MOST
        checks["buildRises"] = bool(first["start"] >= 3 * bar and steady_rise)
        downs = [s for s in sections or [] if s["kind"] == "breakdown"][:1]
        under = []
        for j in range(int(first["start"] * 10) + 29, len(st3)):
            t = (j + 1) / 10
            if t > tail or st3[j] >= hit_db - UNDER_HIT:
                continue
            # The 3 s window ending at t overlaps the breakdown.
            if any(d["start"] < t and t - 3.0 < d["end"] + 1.0 for d in downs):
                continue
            under.append(round(t, 1))
        out["underHit"] = {"hit": round(hit_db, 1), "under": under[:20], "count": len(under)}
        checks["neverUnderHit"] = not under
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
        if "phrase" in r:
            line += f"  stray {len(r['phrase']['stray'])}"
        if "ending" in r:
            e = r["ending"]
            line += f"  ending {'ok' if e['pass'] else 'NO'} decay {e['decay']} cut {e['cutDb']}"
        if "pass" in r:
            line += "  PASS" if r["pass"] else "  fail " + ",".join(k for k, v in r["checks"].items() if not v)
        if "steady" in r:
            line += f"  steady {r['steady']}"
        print(line, flush=True)
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    _main(sys.argv[1:])
