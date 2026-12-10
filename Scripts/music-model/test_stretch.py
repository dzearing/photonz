"""Checks of the slow-down that lands a take's early ending on the edit's end
(compose.stretched): it keeps the top end, and moves time by what it says.

    <music tools python> Scripts/music-model/test_stretch.py

Until 2026-12-10 it read between samples by straight lines, which is a low
pass: 2 to 3.5 dB off everything over 8 kHz on all five genres measured
(Scripts/music-model/stage_study.py, music-sounds-crisp-and-open-our-
processing-stops). Plain asserts and numpy only, so it runs in the app's own
music tools.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose as C  # noqa: E402

SR = C.SAMPLE_RATE


def check(name, ok, detail=""):
    print(("ok   " if ok else "FAIL ") + name + "  " + detail)
    return ok


def over(y, hz):
    """The share of `y`'s energy above `hz` (dB)."""
    m = y.mean(axis=1) if y.ndim == 2 else y
    n = 8192
    frames = m[: len(m) // n * n].reshape(-1, n) * np.hanning(n)
    P = (np.abs(np.fft.rfft(frames, axis=1)) ** 2).mean(0)
    f = np.fft.rfftfreq(n, 1 / SR)
    return 10 * np.log10(P[f > hz].sum() / P[f > 40].sum())


def main():
    rng = np.random.default_rng(7)
    seconds = 12.0
    n = int(seconds * SR)
    # Bright made-up music: white noise (as much top as there is anything),
    # and a click one second in to read the timing by. The take ends 0.5 s
    # early: the last half second is silence.
    y = rng.standard_normal((n, 2)).astype(np.float32) * 0.1
    y[int(11.5 * SR):] = 0
    y[SR] += 0.9
    rate = 1.0 + C.MOST_STRETCH
    out = C.slower(y, rate, n)
    results = []
    results.append(check("it answers exactly the length asked, channels kept",
                         out.shape == y.shape and out.dtype == np.float32, str(out.shape)))
    body = slice(int(2 * SR), int(10 * SR))
    for hz in (8000, 12000, 16000):
        a, b = over(y[body], hz), over(out[body], hz)
        results.append(check(f"the share over {hz // 1000} kHz is kept within 0.3 dB",
                             abs(a - b) <= 0.3, f"{a:.2f} -> {b:.2f} dB"))
    click = int(np.argmax(np.abs(out[: 2 * SR, 0])))
    results.append(check("a moment one second in lands at one second times the rate",
                         abs(click - SR * rate) <= 2, f"{click / SR:.4f} s against {rate:.4f} s"))
    # And compose.stretched uses it: a take read as ringing out 0.2 s early
    # (its ending detector answered here, the slow-down is what is checked)
    # is slowed with its top intact.
    C.real_ending, C.sound_ends = (lambda _: True), (lambda _: seconds - 0.2)
    early = y.copy()
    s, r = C.stretched(early, seconds, 0.1)
    if r != 1.0:
        a, b = over(early[body], 12000), over(s[body], 12000)
        results.append(check("stretched keeps the top on a take it slows", abs(a - b) <= 0.3,
                             f"rate {r:.4f}, {a:.2f} -> {b:.2f} dB"))
    else:
        results.append(check("stretched slowed the made-up take", False, "it was left as it was"))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
