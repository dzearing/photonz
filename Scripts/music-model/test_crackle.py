"""Checks crackle.py, and that nothing between the model and the file adds
noise a person can hear: run with the music tools' python.

    PY=~/Library/Application\\ Support/Photonz/Models/music-tools/env/bin/python
    $PY Scripts/music-model/test_crackle.py
"""
from __future__ import annotations

import sys

import numpy as np

import compose
import crackle
import master as M
from test_master import check, planned_hit

SR = 44_100


def dense(seconds: float = 8.0, seed: int = 3) -> np.ndarray:
    """A loud low note under a brassy chord and a little air, (2, n)."""
    t = np.arange(int(seconds * SR)) / SR
    low = 0.6 * np.sin(2 * np.pi * 45 * t)
    brass = sum(0.12 / k * np.sin(2 * np.pi * 220 * k * t + k) for k in range(1, 9))
    air = np.random.default_rng(seed).normal(0, 0.002, (2, len(t)))
    return np.stack([low + brass, low + 0.9 * brass]) + air


def main() -> None:
    results = []
    x = dense()
    t = np.arange(x.shape[1]) / SR
    ridden = x * (0.6 + 0.3 * np.sin(2 * np.pi * 0.7 * t))[None, :]
    r = crackle.added(x, ridden)
    results.append(check("a level that rides up and down adds nothing heard", not r["heard"], str(r)))
    loud = M.limit(x * 2.0)
    r = crackle.added(x, loud)
    results.append(check("the limiter on its own adds nothing heard", not r["heard"], str(r)))
    top = np.abs(x).max() * 10 ** (-4.5 / 20)
    bent = np.where(np.abs(x) > 0.8 * top, np.sign(x) * (0.8 * top + 0.2 * top * np.tanh((np.abs(x) - 0.8 * top) / (0.2 * top))), x)
    r = crackle.added(x, bent)
    results.append(check("a wave bent 4.5 dB under its peak is heard", r["heard"], str(r)))
    results.append(check("and its crests pile at the ceiling where the plain wave's do not",
                         crackle.pile(bent) > crackle.PILE_MOST > 0.0, f"{crackle.pile(bent)}"))

    # The master, on a take every loud genre's references ask more of than
    # it can give: short of them, never bent toward them.
    hy, plan = planned_hit()
    for words in ("energetic upbeat", "epic modern hybrid trailer", "modern electronic", "dark cinematic score"):
        out, d = M.master(hy, plan=plan, words=words)
        results.append(check(f"{words}: the master adds nothing heard to a loud hit",
                             not d["crackle"]["heard"] and crackle.pile(out.T) <= crackle.PILE_MOST,
                             f"{d['crackle']}, pile {crackle.pile(out.T)}, {d['lufs']} of {d['target']} LUFS, quieted {d['quieted']}"))

    # The model's own peaks over full scale are turned down, never cut off.
    over = (x * 1.5 / np.abs(x).max()).T.astype(np.float32)
    kept = compose.under_full(over)
    results.append(check("a take the model wrote over full scale keeps its shape",
                         np.abs(kept).max() <= 1.0 and np.abs(kept * 1.5 - over).max() < 1e-3,
                         f"peak {np.abs(over).max():.2f} -> {np.abs(kept).max():.2f}"))
    quiet = (x * 0.5).T.astype(np.float32)
    results.append(check("and one under it is left as it is", np.array_equal(compose.under_full(quiet), quiet), ""))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
