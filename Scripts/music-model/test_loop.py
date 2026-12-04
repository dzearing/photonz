"""Checks of the seamless loop a soundscape is made into (compose.looped):
played end to start, nothing jumps at the join, and its level holds through it.

    <music tools python> Scripts/music-model/test_loop.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compose as C  # noqa: E402

SR = C.SAMPLE_RATE


def check(name, ok, detail=""):
    print(("ok   " if ok else "FAIL ") + name + "  " + detail)
    return ok


def surf(seconds, seed=3):
    """Made-up waves: noise swelling and falling every 7 s, louder as it
    goes (a take whose end and start differ, as a model's do)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    env = 0.15 + 0.1 * np.sin(2 * np.pi * t / 7.0) + 0.05 * t / seconds
    return (rng.standard_normal((n, 2)) * env[:, None] * 0.3).astype(np.float32)


def main():
    results = []
    seconds = 20.0
    told = C.loop_told(seconds)
    results.append(check("a loop is told a little more than its length", seconds + 2.0 <= told <= seconds + 10.0,
                         f"{told:.1f} s"))
    y = surf(told)
    out = C.looped(y, seconds)
    results.append(check("it is exactly the length asked", len(out) == int(round(seconds * SR)), str(len(out))))
    # Played end to start: the last samples run straight into the first.
    jump = float(np.abs(out[0] - out[-1]).max())
    step = float(np.median(np.abs(np.diff(out[:, 0]))))
    results.append(check("no click at the join", jump < 8 * step + 1e-3, f"join step {jump:.4f}, typical {step:.4f}"))
    seam = C.seam_db(out)
    results.append(check("its level holds through the join (within 1.5 dB)", seam <= 1.5, f"{seam:.2f} dB"))
    # Looped three times, its level never dips at a join.
    three = np.concatenate([out, out, out])
    lv = C.levels(three, 0.25)
    joins = [int(seconds / 0.25), int(2 * seconds / 0.25)]
    med = float(np.median(lv))
    dips = [float(med - lv[j - 1:j + 1].min()) for j in joins]
    results.append(check("looped three times, no dip at a join over 3 dB", max(dips) <= 3.0, str([round(d, 1) for d in dips])))
    # And it is not a fade: the join is full level, not silence.
    results.append(check("the join plays at full level, never faded", float(np.abs(out[:SR // 10]).mean()) > 0.02, ""))
    # A take too short for its join is answered as it is, never stretched.
    short = surf(5.0)
    results.append(check("a short take keeps its length", len(C.looped(short, 5.0)) == int(5.0 * SR), ""))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
