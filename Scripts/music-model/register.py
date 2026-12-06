"""Where a take's notes sit, and how much of it is bright upper sound (numpy
only, so it ships in the app's music tools beside coherence.py).

The user, 2026-12-04, on the Listen round "Music in depth": of an abstract
piano take, "down an octave for more abstract and not so noisy and
distracting"; of the low drones reference cue, "this is not in any way low
drones". Both are about register, which loudness and the six band tonal
balance did not see: the drones cue matched its entry's bands well enough
while its tones sat around 490 Hz, and the piano take's balance was inside
its references' while its notes rang an octave above the deeper of them.

* `hz`: the energy weighted median frequency of the sound between LOW_HZ and
  HIGH_HZ, the octave a listener hears the music sit in. A real low drone
  reads 65 to 118 Hz; the cue the user turned down read 490.
* `bright`: the share of all the energy above BRIGHT_HZ, the plinks and
  sheen a quiet bed is distracted by.

`asked_low` reads the words for a low register ("low tones", "lower
octaves", "drone"), and `rank_bonus` is what compose's ranking takes off a
take that sits above LOW_BAR when the words asked for low: LOW_COST for
every octave over it, at most LOW_MOST, so a take an octave too high never
outranks one in the register asked for.
"""
from __future__ import annotations

import math
import re

import numpy as np

SR = 44_100
FFT = 8192
HOP = 4096
LOW_HZ = 40.0
HIGH_HZ = 4000.0
BRIGHT_HZ = 1000.0
# Words that ask for a low register: the median a take asked for low should
# sit at or under. Set between the deeper abstract piano reference (151 Hz)
# and the take the user asked to go down an octave from (371 Hz), and over
# the real low drone references (65 to 118 Hz).
LOW_BAR = 200.0
LOW_COST = 8.0
LOW_MOST = 16.0

_LOW_WORDS = re.compile(
    r"\b(low|lower|deep|deeper|bass)\s+(register|octaves?|tones?|notes?|drones?|keys)\b"
    r"|\bdrones?\b|\blow\s+and\s+(deep|dark)\b")


def _mono(y: np.ndarray) -> np.ndarray:
    y = np.asarray(y, dtype=np.float64)
    if y.ndim == 2:
        # (frames, channels) as compose holds it, or (channels, frames).
        y = y.mean(axis=1) if y.shape[1] <= 2 else y.mean(axis=0)
    return y


def register(y: np.ndarray, sr: int = SR) -> dict:
    """`hz` and `bright` (see the module notes) of `y`, mono or stereo."""
    m = _mono(y)
    n = (len(m) - FFT) // HOP + 1
    if n < 1:
        return {"hz": 0.0, "bright": 0.0}
    win = np.hanning(FFT)
    power = np.zeros(FFT // 2 + 1)
    # In blocks, so an hour of audio never makes one large array.
    for a in range(0, n, 256):
        idx = np.arange(FFT)[None, :] + HOP * np.arange(a, min(n, a + 256))[:, None]
        power += (np.abs(np.fft.rfft(m[idx] * win, axis=1)) ** 2).sum(axis=0)
    f = np.fft.rfftfreq(FFT, 1 / sr)
    total = power[f >= 20].sum()
    if total <= 0:
        return {"hz": 0.0, "bright": 0.0}
    band = (f >= LOW_HZ) & (f < HIGH_HZ)
    c = np.cumsum(power[band])
    hz = float(f[band][min(len(c) - 1, int(np.searchsorted(c, c[-1] / 2)))]) if c[-1] > 0 else 0.0
    return {"hz": round(hz, 1), "bright": round(float(power[f >= BRIGHT_HZ].sum() / total), 4)}


def asked_low(words: str) -> bool:
    """Whether the words ask for a low register."""
    return bool(_LOW_WORDS.search((words or "").lower()))


def octaves_over(hz: float, bar: float = LOW_BAR) -> float:
    """How many octaves `hz` sits over `bar` (0 at or under it)."""
    return max(0.0, math.log2(hz / bar)) if hz > 0 else 0.0


def rank_bonus(r: dict | None, low: bool) -> float:
    """What a take's register takes off its rank when its words asked for a
    low one (0 otherwise)."""
    if not low or not r:
        return 0.0
    return -min(LOW_MOST, LOW_COST * octaves_over(r.get("hz", 0.0)))
