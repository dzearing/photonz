"""Checks of the register measure (register.py), on made-up tones whose
register is known.

    <music tools python> Scripts/music-model/test_register.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import register as R  # noqa: E402

SR = R.SR


def tones(freqs, seconds=10.0, stereo=True):
    t = np.arange(int(seconds * SR)) / SR
    y = sum(0.1 * np.sin(2 * np.pi * f * t) for f in freqs)
    return np.stack([y, y], axis=1) if stereo else y


def test_reads_where_the_notes_sit():
    assert abs(R.register(tones([70.0]))["hz"] - 70.0) < 6
    assert abs(R.register(tones([440.0]))["hz"] - 440.0) < 6
    # An octave down reads an octave down, stereo either way round.
    hi = R.register(tones([370.0, 554.0]))["hz"]
    lo = R.register(tones([185.0, 277.0]).T)["hz"]
    assert abs(np.log2(hi / lo) - 1.0) < 0.1, (hi, lo)


def test_bright_is_the_share_over_a_kilohertz():
    assert R.register(tones([110.0]))["bright"] < 0.01
    b = R.register(tones([110.0, 2200.0]))["bright"]
    assert 0.4 < b < 0.6, b


def test_low_words_and_the_rank():
    assert R.asked_low("abstract solo piano in the low register, left hand only")
    assert R.asked_low("quiet deep low tones, a sustained warm low drone")
    assert not R.asked_low("energetic dance pop, punchy drums, bright synth lead")
    # "Low end" is a mix's bass, not where the notes sit.
    assert not R.asked_low("heavy dubstep with a huge low end wobble")
    # Nothing off in the register asked for, LOW_COST an octave over, capped.
    assert R.rank_bonus({"hz": 150.0}, True) == 0.0
    assert abs(R.rank_bonus({"hz": 2 * R.LOW_BAR}, True) + R.LOW_COST) < 1e-9
    assert R.rank_bonus({"hz": 16 * R.LOW_BAR}, True) == -R.LOW_MOST
    assert R.rank_bonus({"hz": 800.0}, False) == 0.0


def test_silence_and_a_short_clip_read_nothing():
    assert R.register(np.zeros((SR * 2, 2)))["hz"] == 0.0
    assert R.register(np.zeros(100))["hz"] == 0.0


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok", name)
