"""How a cue arrives at its big moment: through a build, or by a sudden jump
in level.

The user, 2026-12-04, on the Photonz reel take 1: "The music was good but
there were places where i felt like the volume cranked up too abruptly."
Measured there with ffmpeg ebur128: momentary loudness -26 LUFS at 14.1 s
and -14 at 14.9 s, 12 LU in under a second, at the reveal. A hit should feel
bigger because the music built toward it and because of the impact itself,
not because everything got much louder at once. These numbers say which a
track does, the same way for a generated cue and for a real one:

* `jump`: the most the momentary loudness (400 ms) rises from its lowest
  in the second before the hit to its highest in the second after. A hole
  before a hit (parts cut out, then back) reads here even when the 3 s
  loudness barely moves.
* `rise1` / `rise3`: the 1 s and the 3 s after the hit against the 1 s and
  the 3 s before (energy means, K-weighted, BS.1770).
* `gap`: the 2 s from the hit against the open (the first 4 s of sound).
* `built`: the share of that gap the music has already climbed in the 2 s
  before the hit (1 is all of it, 0 is none: the whole rise in one step).
* `largest`: the biggest momentary rise within a second anywhere in the
  track (from a second after the sound starts to 2 s before its end), and
  where.

A track with no hit given has its drop found: the moment the 2 s after
rise most over the 2 s before, landing on one of its loud parts.

    <music tools python> Scripts/music-model/arrival.py <file.wav|folder> [--hit 14.5] [--json out.json]

Pure numpy, beside master.py.
"""
from __future__ import annotations

import json
import math
import os
import sys

import numpy as np

import master

SR = master.SR
STEP = 0.1
FLOOR = -70.0


def _db(e: np.ndarray | float) -> np.ndarray | float:
    return -0.691 + 10 * np.log10(np.maximum(e, 1e-12))


class Track:
    """K-weighted 100 ms steps of a track and the loudness read from them."""

    def __init__(self, y: np.ndarray):
        self.steps = master._steps(y)
        self.n = len(self.steps)
        c = np.cumsum(np.r_[0.0, self.steps])
        self._c = c
        # Momentary loudness of the 400 ms window ENDING at step e (e >= 4),
        # as ffmpeg's ebur128 prints it.
        m = np.full(self.n + 1, FLOOR)
        if self.n >= 4:
            m[4:] = _db((c[4:] - c[:-4]) / 4)
        self.m = m

    def level(self, a: float, b: float) -> float:
        """Energy mean loudness of a to b seconds."""
        i, j = max(0, int(round(a / STEP))), min(self.n, int(round(b / STEP)))
        if j <= i:
            return FLOOR
        return float(_db((self._c[j] - self._c[i]) / (j - i)))

    def momentary(self, a: float, b: float) -> np.ndarray:
        """Momentary values of windows ending from a to b seconds."""
        i, j = max(4, int(round(a / STEP))), min(self.n, int(round(b / STEP)))
        return self.m[i:j + 1] if j >= i else np.zeros(0)

    def sound_starts(self) -> float:
        on = np.nonzero(self.m > -45.0)[0]
        return float(on[0] * STEP) if len(on) else 0.0

    def sound_ends(self) -> float:
        on = np.nonzero(self.m > -45.0)[0]
        return float(on[-1] * STEP) if len(on) else self.n * STEP


def jump(t: Track, hit: float) -> float:
    after = t.momentary(hit + STEP, hit + 1.0)
    before = t.momentary(hit - 1.0, hit)
    if len(after) == 0 or len(before) == 0:
        return 0.0
    return float(after.max() - before.min())


def largest(t: Track) -> tuple[float, float]:
    """The biggest rise of momentary loudness within one second, and when
    (the window's end, s)."""
    a = int(round((t.sound_starts() + 1.0) / STEP))
    b = int(round((t.sound_ends() - 2.0) / STEP))
    best, when = 0.0, 0.0
    for e in range(max(a, 14), b + 1):
        r = float(t.m[e] - t.m[e - 10:e].min())
        if r > best:
            best, when = r, e * STEP
    return best, when


def find_drop(t: Track) -> float:
    """The moment the 2 s after rise most over the 2 s before, among those
    that land on a loud part of the track (within 4 LU of its loudest 2 s)."""
    s, e = t.sound_starts() + 4.0, t.sound_ends() - 3.0
    loud = max((t.level(x, x + 2.0) for x in np.arange(s, e, STEP)), default=FLOOR)
    best, at = -99.0, s
    for x in np.arange(s, e, STEP):
        after = t.level(x, x + 2.0)
        if after < loud - 4.0:
            continue
        r = after - t.level(x - 2.0, x)
        if r > best:
            best, at = r, float(x)
    # To the onset itself: within half a second, where the 1 s after rise
    # most over the 1 s before.
    near = np.arange(at - 0.5, at + 0.5 + 1e-6, STEP)
    return float(round(max(near, key=lambda x: t.level(x, x + 1.0) - t.level(x - 1.0, x)), 1))


def measure(y: np.ndarray, hit: float | None = None) -> dict:
    """`y` is (2, samples), as master.py takes it."""
    if y.ndim != 2 or y.shape[0] != 2:
        raise ValueError(f"want (2, samples), got {y.shape}")
    t = Track(y)
    found = hit is None
    h = find_drop(t) if found else float(hit)
    s0 = t.sound_starts()
    opened = t.level(s0, s0 + 4.0)
    after2 = t.level(h, h + 2.0)
    before2 = t.level(h - 2.0, h)
    gap = after2 - opened
    big, when = largest(t)
    return {
        "hit": round(h, 1),
        "found": found,
        "jump": round(jump(t, h), 1),
        "rise1": round(t.level(h, h + 1.0) - t.level(h - 1.0, h), 1),
        "rise3": round(t.level(h, h + 3.0) - t.level(h - 3.0, h), 1),
        "gap": round(gap, 1),
        "built": round(float(np.clip((before2 - opened) / gap, 0.0, 1.0)), 2) if gap > 1.0 else 1.0,
        "largest": round(big, 1),
        "largestAt": round(when, 1),
    }


def main(argv: list[str]) -> None:
    import shape
    paths, hit, out = [], None, None
    it = iter(argv)
    for a in it:
        if a == "--hit":
            hit = float(next(it))
        elif a == "--json":
            out = next(it)
        else:
            paths.append(a)
    files = []
    for p in paths:
        if os.path.isdir(p):
            files += sorted(os.path.join(p, f) for f in os.listdir(p) if f.endswith(".wav"))
        else:
            files.append(p)
    rows = []
    for f in files:
        r = {"file": os.path.basename(f), **measure(np.ascontiguousarray(shape.read_wav(f).T, dtype=np.float64), hit)}
        rows.append(r)
        print(json.dumps(r), flush=True)
    if out:
        json.dump(rows, open(out, "w"), indent=1)


if __name__ == "__main__":
    main(sys.argv[1:])
