"""Checks of the one song check (coherence.py), on made-up music whose key
and silences are known.

    <music tools python> Scripts/music-model/test_coherence.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import coherence as C  # noqa: E402

SR = C.SR

# Chords as semitones over C.
C_MAJOR_SONG = [(0, 4, 7), (5, 9, 0), (7, 11, 2), (0, 4, 7)]          # C F G C
FS_MAJOR_SONG = [(6, 10, 1), (11, 3, 6), (1, 5, 8), (6, 10, 1)]       # F# B C# F#
A_MINOR_SONG = [(9, 0, 4), (2, 5, 9), (4, 8, 11), (9, 0, 4)]          # Am Dm E Am
C_LIFTED_SONG = [tuple((p + 1) % 12 for p in c) for c in C_MAJOR_SONG]  # the same a half step up


def song(progressions, bar=1.25, bars=16, quiet_open=0.0, gap_at=None, stereo=True, pad=False):
    """Each progression in turn, `bars` bars of it, one chord a bar, as
    plucked piano-ish tones with a bass note, after `quiet_open` s of
    silence; `gap_at` silences one second at that time."""
    out = [np.zeros(int(quiet_open * SR))]
    for prog in progressions:
        for b in range(bars):
            chord = prog[b % len(prog)]
            n = int(bar * SR)
            t = np.arange(n) / SR
            env = np.ones(n) if pad else np.exp(-t / 1.2)
            x = np.zeros(n)
            for i, pc in enumerate(chord):
                f = 261.63 * 2 ** (pc / 12)
                for h, a in ((1, 1.0), (2, 0.4), (3, 0.2)):
                    x += a * np.sin(2 * np.pi * f * h * t) * env
            root = 65.41 * 2 ** (chord[0] / 12)
            x += 0.8 * np.sin(2 * np.pi * root * t) * env
            out.append(x * 0.1)
    y = np.concatenate(out).astype(np.float32)
    if gap_at is not None:
        i = int(gap_at * SR)
        y[i:i + SR] = 0
    return np.stack([y, y], axis=1) if stereo else y


def drums(bpm=138.0, beats=40, out_from=16, out_beats=4, fill=None, hats_through=False, offbeat_bass=False, seed=3):
    """A drum track at `bpm`: a kick on every beat and a hat on every
    eighth, silent for `out_beats` beats from beat `out_from` (a drop out),
    with `fill` low hits (beat positions, counted from the drop out's first
    beat) played inside it. `hats_through` keeps the hats going through the
    drop out; `offbeat_bass` adds a bass note on the e and a of every beat."""
    rng = np.random.default_rng(seed)
    beat = 60.0 / bpm
    y = np.zeros(int((beats * beat + 1.0) * SR))

    def hit(t, kind, gain=1.0):
        i = int(t * SR)
        if kind == "kick":
            n = int(0.18 * SR)
            tt = np.arange(n) / SR
            x = np.sin(2 * np.pi * (55 + 90 * np.exp(-tt * 30)) * tt) * np.exp(-tt * 18)
        elif kind == "low":
            n = int(0.15 * SR)
            tt = np.arange(n) / SR
            x = np.sin(2 * np.pi * 70 * tt) * np.exp(-tt * 20) + 0.3 * rng.standard_normal(n) * np.exp(-tt * 60)
        else:
            n = int(0.05 * SR)
            tt = np.arange(n) / SR
            x = 0.25 * rng.standard_normal(n) * np.exp(-tt * 90)
            x = np.diff(np.r_[0.0, x])  # brighter
        y[i:i + n] += gain * x[: len(y) - i]

    for k in range(beats):
        out = out_from <= k < out_from + out_beats
        for half in (0, 1):
            t = (k + half / 2) * beat
            if not out or hats_through:
                hit(t, "hat")
            if offbeat_bass and not out:
                hit((k + 0.25 + half / 2) * beat, "low", 0.6)
        if not out:
            hit(k * beat, "kick")
    for f in fill or []:
        hit((out_from + f) * beat, "low", 1.2)
    return np.stack([y, y], axis=1).astype(np.float32) * 0.5


def check(name, cond, detail=""):
    print(("ok   " if cond else "FAIL ") + name + (f"  ({detail})" if detail else ""))
    return bool(cond)


def main():
    good = True

    one = C.measure(song([C_MAJOR_SONG, C_MAJOR_SONG]))
    good &= check("a song that holds C major holds its key", one["keyFit"] >= 0.9 and one["oneSong"], one)
    good &= check("and reads major", one["mode"] == "major", one["mainKey"])

    two = C.measure(song([C_MAJOR_SONG, FS_MAJOR_SONG]))
    good &= check("a song that turns into another key half way fails", not two["oneSong"] and two["moved"], two)
    lift = C.measure(song([C_MAJOR_SONG, C_LIFTED_SONG]))
    good &= check("a song lifted a half step half way fails", not lift["oneSong"] and lift["moved"], lift)

    # One chord every five seconds: each window reads as its chord's own key
    # (the G window as G major), which the old window key share counted as
    # wandering; real cues do this all the time (2026-11-30: 40 of 52 cuts
    # of real production cues failed that measure).
    slow = C.measure(song([C_MAJOR_SONG], bar=5.0, bars=8, pad=True))
    good &= check("slow chords of one key hold the key", slow["oneSong"] and not slow["moved"] and slow["keyFit"] >= 0.5, slow)
    good &= check("and rank no lower than one chord held still", C.rank_bonus(slow) >= C.rank_bonus(one) - 0.01,
                  f"{C.rank_bonus(slow):.1f} vs {C.rank_bonus(one):.1f}")

    rel = C.measure(song([C_MAJOR_SONG, A_MINOR_SONG]))
    good &= check("its relative minor counts as the same key", rel["keyFit"] >= 0.8 and not rel["moved"], rel)

    minor = C.measure(song([A_MINOR_SONG, A_MINOR_SONG]))
    good &= check("a song in A minor reads minor", minor["mode"] == "minor", minor["mainKey"])

    late = C.measure(song([C_MAJOR_SONG, C_MAJOR_SONG], quiet_open=3.0))
    good &= check("three seconds of silence at the start fails", not late["oneSong"] and late["openingSilence"] >= 2.5, late)

    gap = C.measure(song([C_MAJOR_SONG, C_MAJOR_SONG], gap_at=12.0))
    good &= check("a second of silence in the middle fails", not gap["oneSong"] and gap["dropout"] >= 0.5, gap)

    mono = C.measure(song([C_MAJOR_SONG], stereo=False))
    good &= check("a mono array is measured too", mono["windows"] >= 2, mono)

    y = song([C_MAJOR_SONG] * 4, bars=13)  # 65 s
    t0 = time.perf_counter()
    C.measure(y)
    took = time.perf_counter() - t0
    good &= check("a minute of music is measured in under a second and a half", took < 1.5, f"{took:.2f} s")

    a, b = C.measure(y), C.measure(y)
    good &= check("deterministic", a == b)

    pads = song([C_MAJOR_SONG, C_MAJOR_SONG], pad=True)
    good &= check("sustained music has no holes", C.holes(C._mono(pads)) == [])
    joined = pads.copy()
    i = int(19.7 * SR)
    joined[i:i + int(0.2 * SR)] *= 0.05
    j = C.measure(joined)
    good &= check("a lone dip where a passage was joined on is a hole", j["holes"] and abs(j["holes"][0] - 19.7) < 0.3 and not j["oneSong"], j)
    good &= check("a take with a hole ranks under one without", C.rank_bonus(j) < C.rank_bonus(C.measure(pads)) - 10)

    # The key the words ask for: the user graded every reel lab 2 take that
    # reads minor 1 of 5 ("every single onedrive take you have made has SAD
    # music!"), every one that reads major 2 to 5 (2026-11-30).
    good &= check("words that ask for a major key are read as major",
                  C.asked_mode("uplifting, major key, instrumental") == "major")
    good &= check("words that ask for a minor key are read as minor", C.asked_mode("dark, in a minor key") == "minor")
    good &= check("words that ask for neither ask for nothing", C.asked_mode("driving electronic, 120 BPM") is None)
    good &= check("words that ask for both ask for nothing", C.asked_mode("major key into a minor key bridge") is None)
    good &= check("a minor take ranks under a major one when major is asked",
                  C.rank_bonus(minor, "major") < C.rank_bonus(one, "major") - 10,
                  f"{C.rank_bonus(minor, 'major'):.1f} vs {C.rank_bonus(one, 'major'):.1f}")
    good &= check("and loses nothing when minor is asked", C.rank_bonus(minor, "minor") == C.rank_bonus(minor))
    good &= check("nor when nothing is asked", C.rank_bonus(minor, None) == C.rank_bonus(minor))
    good &= check("a major take loses nothing when major is asked", C.rank_bonus(one, "major") == C.rank_bonus(one))
    good &= check("a held key in the wrong mode still ranks over a broken take in the asked one",
                  C.rank_bonus(minor, "major") > C.rank_bonus(j, "minor"))

    import compose  # noqa: E402  (numpy only at import)
    take = {"ends": 30.0, "realEnding": True, "endsWithinBeat": True, "jump": 6.0}
    sad, bright = {**take, "coherence": minor}, {**take, "coherence": one}
    asked = C.asked_mode("modern electronic, sleek and exciting, major key, instrumental")
    good &= check("compose ranks the major take first when the words ask for a major key",
                  compose.score(bright, 30.0, asked) > compose.score(sad, 30.0, asked) + 10)

    # Key clarity: how well the whole take fits its main key. Real
    # production cues fit at KEY_CLEAR or better nine times in ten (104 cuts);
    # the three fixed-set takes the measuring score failed on key strength on
    # 2026-12-01 fit 0.70 to 0.75 and each had a clearer take beside it.
    good &= check("a song that holds one key reads clear", one["keyClarity"] >= C.KEY_CLEAR, one["keyClarity"])
    good &= check("slow chords of one key read clear too", slow["keyClarity"] >= C.KEY_CLEAR, slow["keyClarity"])
    every = [tuple((r + i) % 12 for i in (0, 4, 7)) for r in (0, 6, 3, 9, 1, 7, 4, 10)]  # roots round the circle
    blur = C.measure(song([every, every], bar=0.6, bars=16, pad=True))
    good &= check("chords from every key at once read unclear", blur["keyClarity"] < C.KEY_CLEAR, blur["keyClarity"])
    clear_c = {**one, "keyClarity": C.KEY_CLEAR + 0.05}
    vague_c = {**one, "keyClarity": C.KEY_CLEAR - 0.05}
    good &= check("a take with an unclear key ranks under the same take with a clear one",
                  C.rank_bonus(vague_c) <= C.rank_bonus(clear_c) - C.UNCLEAR_KEY + 0.01,
                  f"{C.rank_bonus(vague_c):.1f} vs {C.rank_bonus(clear_c):.1f}")
    good &= check("a take measured before key clarity existed loses nothing",
                  C.rank_bonus({k: v for k, v in one.items() if k != "keyClarity"}) == C.rank_bonus(one))
    good &= check("an unclear key still ranks over a hole", C.rank_bonus(vague_c) > C.rank_bonus(j))

    good &= check("a held key ranks over a wandering one", C.rank_bonus(one) > C.rank_bonus(two) + 3)
    good &= check("a silent opening ranks under everything that sounds", C.rank_bonus(late) < C.rank_bonus(two) - 5)

    # A beat that trips (the user, 2026-11-30, on a trance take at 13 s): in
    # a drop out with nothing keeping time, three low hits evenly spaced but
    # a fifth of a beat off the grid, then the drums come back on the grid
    # they left. The ear takes the fill for the beat, so the return lands
    # like an extra beat.
    late = [1.2, 1.7, 2.2]
    tripped = C.stumbles(drums(fill=late), 138.0)
    at = 16 * 60 / 138 + 1.2 * 60 / 138
    good &= check("a late fill alone in a drop out stumbles", len(tripped) == 1 and abs(tripped[0] - at) < 0.1, tripped)
    good &= check("the same fill on the grid does not", C.stumbles(drums(fill=[1.0, 1.5, 2.0]), 138.0) == [],
                  C.stumbles(drums(fill=[1.0, 1.5, 2.0]), 138.0))
    good &= check("nor with the hats still keeping time under it",
                  C.stumbles(drums(fill=late, hats_through=True), 138.0) == [])
    good &= check("a steady groove with a bass on the off sixteenths does not",
                  C.stumbles(drums(out_beats=0, offbeat_bass=True), 138.0) == [])
    good &= check("nor a drop out with no fill", C.stumbles(drums(), 138.0) == [])
    good &= check("and at a tempo read off the take", C.stumbles(drums(fill=late), None) != [])
    steady = {**one, "stumbles": []}
    trips = {**one, "stumbles": [13.3]}
    good &= check("a take that stumbles ranks under the same take that does not",
                  C.rank_bonus(trips) <= C.rank_bonus(steady) - C.STUMBLE + 0.01,
                  f"{C.rank_bonus(trips):.1f} vs {C.rank_bonus(steady):.1f}")
    good &= check("but over one with a hole", C.rank_bonus(trips) > C.rank_bonus({**one, "holes": [12.0]}))
    import compose  # noqa: E402,F811
    made = compose.measure(drums(fill=late), 18.0, 138.0, None, 1, 18.0)
    good &= check("Make Music measures the stumble on every take", made["coherence"]["stumbles"] == tripped,
                  made["coherence"].get("stumbles"))
    plain = {"ends": 30.0, "realEnding": True, "endsWithinBeat": True, "jump": 6.0}
    good &= check("and ranks a take that stumbles under the same take that does not",
                  compose.score({**plain, "coherence": trips}, 30.0) < compose.score({**plain, "coherence": steady}, 30.0) - 10)

    # A take asked to stay even (Ambient: warm soft pads) has next to no top
    # by its own words (its top band share reads 0.0 per cent), so a second
    # under half of that is noise, not a muffled passage (2026-12-01: every
    # ambient take of round 16 failed on it, none for a lurch).
    pad = {"darkSeconds": [7, 8], "checks": {"noLurch": True}}
    good &= check("a held pad's quieter top is not a muffled passage", compose.heard_clear(pad, steady=True))
    good &= check("but dark seconds in a take that builds are", not compose.heard_clear(pad, steady=False))
    good &= check("and a lurch fails either", not compose.heard_clear({"darkSeconds": [], "checks": {"noLurch": False}}, True))

    # The top line between notes (off_pitch). A lead of plain tones over a
    # pad: on the semitones, every note reads in tune; the same lead with
    # every third note slid 45 cents (the noted electronic take's C# to B by
    # way of a C 44 cents flat) reads a third of its frames between notes.
    def lead(cents_every_third, sharp_all=0.0):
        notes = [74, 72, 71, 69, 67, 69, 71, 74] * 3
        n = int(0.5 * SR)
        t = np.arange(n) / SR
        parts = []
        for i, m in enumerate(notes):
            c = (cents_every_third if i % 3 == 2 else 0.0) + sharp_all
            f = 440.0 * 2 ** ((m - 69 + c / 100) / 12)
            parts.append(0.2 * np.sin(2 * np.pi * f * t) + 0.08 * np.sin(4 * np.pi * f * t))
        y = np.concatenate(parts)
        return np.stack([y, y], axis=1).astype(np.float32)
    in_tune, sliding, sharp = C.off_pitch(lead(0.0)), C.off_pitch(lead(45.0)), C.off_pitch(lead(0.0, 20.0))
    good &= check("a lead on the semitones reads in tune", in_tune < 0.05, f"{in_tune:.3f}")
    good &= check("a lead with every third note 45 cents off reads about a third between notes",
                  0.2 < sliding < 0.45, f"{sliding:.3f}")
    good &= check("a lead 20 cents sharp all through is in tune with itself", sharp < 0.05, f"{sharp:.3f}")
    # The reel plan's riser is band noise sweeping up through the lead's
    # range; it is not a line, so over a lead in tune it reads in tune.
    import shape
    tune = lead(0.0)
    r = shape.riser(len(tune) / SR, np.random.default_rng(3)).T[: len(tune)]
    with_riser = C.off_pitch(tune + 0.1 * r / np.abs(r).max())
    good &= check("a noise riser over a lead in tune is not a lead between notes", with_riser < C.OFF_PITCH,
                  f"{with_riser:.3f}")
    # How major the chords are (major_chords): C F G C is all major, Am Dm E
    # Am is three minor chords in four.
    maj, mnr = C.major_chords(song([C_MAJOR_SONG], pad=True)), C.major_chords(song([A_MINOR_SONG], pad=True))
    good &= check("major triads read major", maj > 0.9, f"{maj:.2f}")
    good &= check("a minor progression reads mostly minor", mnr < 0.4, f"{mnr:.2f}")
    held = {"keyFit": 1.0, "keyClarity": 0.9, "moved": False, "openingSilence": 0.0, "dropout": 0.0, "holes": [],
            "endInKey": True, "mode": "minor"}
    good &= check("a take whose lead slides between notes ranks under the same take in tune",
                  C.rank_bonus({**held, "offPitch": 0.098}) < C.rank_bonus({**held, "offPitch": 0.02}) - 7)
    good &= check("and a lead in tune as three real cues in four costs nothing",
                  C.rank_bonus({**held, "offPitch": 0.05}) == C.rank_bonus({**held, "offPitch": 0.0}))
    good &= check("but a lead between notes never costs more than a silent opening",
                  C.rank_bonus({**held, "offPitch": 0.6}) == C.rank_bonus({**held, "offPitch": 0.0}) - C.OFF_PITCH_MOST)
    good &= check("words asking for a minor key rank bright major chords under dark ones",
                  C.rank_bonus({**held, "majorChords": 0.85}, "minor") < C.rank_bonus({**held, "majorChords": 0.25}, "minor") - 8)
    good &= check("and words asking for no mode do not care",
                  C.rank_bonus({**held, "majorChords": 0.85}) == C.rank_bonus({**held, "majorChords": 0.25}))

    print("all passed" if good else "SOME FAILED")
    sys.exit(0 if good else 1)


if __name__ == "__main__":
    main()
