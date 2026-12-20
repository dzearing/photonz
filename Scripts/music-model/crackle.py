"""Whether a processing stage adds noise a person can hear
(music-sounds-crisp-and-open-our-processing-stops, 2026-12-20, the user on a
sports car score: "really obvious sound compression issues on the loud parts -
clipping and staticy noise").

Two readings:

* `added(a, b)`: what a stage put into the sound. Everything in `b` that is
  not `a` at some smoothly moving level is noise, read per 46 ms and per half
  Bark band against the level the music itself masks there (a simplified
  noise to mask ratio, after ITU-R BS.1387). A stage that only turns the level
  up and down reads 0; one that bends or cuts the wave does not.
* `pile(x)`: from a finished file alone, how far wave crests pile up at its
  ceiling. A limiter leaves fewer crests in the top half dB than in the half
  dB under it (0.5 to 1.0); a clipper leaves more (1.6 to 5.3, measured on six
  takes mastered both ways).

Pure numpy, like the master it checks.
"""
from __future__ import annotations

import math

import numpy as np

SR = 44_100
N = 2048
HOP = 1024
# How quickly the level may move and still count as level, not noise.
LEVEL_S = 0.03
# Noise this far under the music's spread energy in a band is masked.
MASK_DB = 14.5
# Nothing under about -93 dBFS in a band is heard.
FLOOR = 5e-10
# The most a stage may add: the share of 46 ms frames with noise over the
# mask, and with noise 6 dB over it. The limiter alone reads 0 to 0.9 and 0.
OVER_MOST = 0.01
FAR_OVER_MOST = 0.002
# A finished file with more crests piled at its ceiling than this was clipped.
PILE_MOST = 1.3

_f = np.fft.rfftfreq(N, 1 / SR)
_bark = 13 * np.arctan(0.00076 * _f) + 3.5 * np.arctan((_f / 7500) ** 2)
_band = np.minimum((_bark * 2).astype(int), 48)
_bands = int(_band.max()) + 1
_to_band = np.zeros((len(_f), _bands))
_to_band[np.arange(len(_f)), _band] = 1
_apart = (np.arange(_bands)[:, None] - np.arange(_bands)[None, :]) / 2
# The music in one band masks the bands over it 12 dB a Bark down, and the
# ones under it 27.
_spread = 10 ** (np.where(_apart >= 0, -12 * _apart, 27 * _apart) / 10)


def _energy(x: np.ndarray) -> np.ndarray:
    """(frames, bands) energy of `x` (channels, samples)."""
    n = max(0, (x.shape[1] - N) // HOP + 1)
    out = np.zeros((n, _bands))
    win = np.hanning(N)
    for c in x:
        frames = np.lib.stride_tricks.sliding_window_view(c, N)[::HOP][:n]
        for a in range(0, n, 1000):
            out[a:a + 1000] += (np.abs(np.fft.rfft(frames[a:a + 1000] * win, axis=1)) ** 2) @ _to_band
    return out / (N * N / 4)


def _smooth(v: np.ndarray, seconds: float) -> np.ndarray:
    k = int(seconds * SR) | 1
    h = np.hanning(k + 2)[1:-1]
    m = 1 << math.ceil(math.log2(len(v) + k))
    return np.fft.irfft(np.fft.rfft(v, m) * np.fft.rfft(h / h.sum(), m), m)[k // 2:k // 2 + len(v)]


def over_mask(a: np.ndarray, b: np.ndarray, level_s: float = LEVEL_S) -> np.ndarray:
    """For each frame, how far (dB) the loudest band of what `b` adds to `a`
    stands over what the music masks. Both (channels, samples), in step."""
    n = min(a.shape[1], b.shape[1])
    a, b = a[:, :n].astype(np.float64), b[:, :n].astype(np.float64)
    if n < N:
        return np.zeros(0)
    level = _smooth((a * b).sum(axis=0), level_s) / np.maximum(_smooth((a * a).sum(axis=0), level_s), 1e-9)
    clean = a * level
    mask = _energy(clean) @ _spread.T * 10 ** (-MASK_DB / 10) + FLOOR
    return (10 * np.log10(np.maximum(_energy(b - clean), 1e-14) / mask)).max(axis=1)


def added(a: np.ndarray, b: np.ndarray) -> dict:
    """What a stage from `a` to `b` adds: the share of frames with noise
    `over` the mask and 6 dB `far` over it, the worst (dB, and when), and
    whether it can be `heard`."""
    q = over_mask(a, b)
    if not len(q):
        return {"over": 0.0, "far": 0.0, "worst": 0.0, "at": 0.0, "heard": False}
    over, far = float((q > 0).mean()), float((q > 6).mean())
    return {"over": round(over, 4), "far": round(far, 4), "worst": round(float(q.max()), 1),
            "at": round(int(q.argmax()) * HOP / SR, 2), "heard": over > OVER_MOST or far > FAR_OVER_MOST}


def pile(x: np.ndarray) -> float:
    """Crests within half a dB of the loudest (4x oversampled, (channels,
    samples)) for every one in the half dB under that."""
    tops = []
    for c in x:
        for a in range(0, len(c), 10 * SR):
            seg = c[a:a + 10 * SR]
            if len(seg) < 8:
                continue
            m = np.abs(np.fft.irfft(np.fft.rfft(seg), 4 * len(seg)) * 4)
            tops.append(m[1:-1][(m[1:-1] > m[:-2]) & (m[1:-1] >= m[2:])])
    d = 20 * np.log10(np.concatenate(tops) + 1e-12) if tops else np.zeros(0)
    if not len(d):
        return 0.0
    top = d.max()
    return round(float((d > top - 0.5).sum()) / max(1, int(((d <= top - 0.5) & (d > top - 1.0)).sum())), 2)
