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

    good &= check("a held key ranks over a wandering one", C.rank_bonus(one) > C.rank_bonus(two) + 3)
    good &= check("a silent opening ranks under everything that sounds", C.rank_bonus(late) < C.rank_bonus(two) - 5)

    print("all passed" if good else "SOME FAILED")
    sys.exit(0 if good else 1)


if __name__ == "__main__":
    main()
