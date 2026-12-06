"""Checks of arrival.py, on made-up music whose arrival is known.

    <music tools python> Scripts/music-model/test_arrival.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import arrival as A  # noqa: E402

SR = A.SR


def track(level_db, seconds=30.0, seed=0):
    """Steady pink-ish noise played to `level_db(t)` (dB, t in seconds)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    x = rng.standard_normal((2, n))
    X = np.fft.rfft(x, axis=1)
    f = np.fft.rfftfreq(n, 1 / SR)
    x = np.fft.irfft(X / np.sqrt(np.maximum(f, 20.0)), n=n, axis=1)
    x /= np.sqrt(np.mean(x ** 2))
    t = np.arange(n) / SR
    return 0.05 * x * 10 ** (np.vectorize(level_db)(t) / 20)[None, :]


def test_slammed_hit_jumps_and_is_not_built():
    # Take 1's shape: a build of 4 dB, a second 7 dB under it, then back up.
    y = track(lambda t: -5 + 4 * min(t, 12.5) / 12.5 - (7 if 13.5 <= t < 14.5 else 0) + (1.5 if t >= 14.5 else 0))
    m = A.measure(y, 14.5)
    assert m["jump"] > 8, m
    assert m["rise1"] > 6, m
    assert m["built"] < 0.6, m


def test_built_hit_arrives_through_the_build():
    # 10 dB climbed over 12 s, then 2 dB more on the hit.
    y = track(lambda t: -12 + 10 * min(t, 14.5) / 14.5 + (2 if t >= 14.5 else 0))
    m = A.measure(y, 14.5)
    assert m["jump"] < 5, m
    assert m["built"] > 0.7, m


def test_drop_is_found_without_being_told():
    y = track(lambda t: -15 if t < 18 else -5)
    m = A.measure(y)
    assert m["found"] and abs(m["hit"] - 18.0) <= 0.3, m
    assert m["largest"] > 8 and abs(m["largestAt"] - 18.0) <= 1.0, m


def test_wants_channels_first():
    try:
        A.measure(np.zeros((1000, 2)), 1.0)
    except ValueError:
        return
    raise AssertionError("a (samples, 2) array was taken as (2, samples)")


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok", name)
