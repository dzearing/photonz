#!/usr/bin/env python3
"""The sound of "A leaf": a thumb piano note at each turn of the leaf's swing,
each lower than the last, a soft wooden tap as it lands, and one note when the
tortoise gives in and looks at it.   python3 tortoise-tune.py <out.wav>"""
import sys, wave
import numpy as np
SR, LENGTH = 48000, 9.0
out = np.zeros((int(SR * LENGTH), 2))
rng = np.random.default_rng(4)
def put(t, y, pan=0.0):
    i = int(t * SR); n = min(len(y), len(out) - i); a = (pan + 1) * np.pi / 4
    out[i:i + n, 0] += y[:n] * np.cos(a); out[i:i + n, 1] += y[:n] * np.sin(a)
def tine(f, loud, length=2.6):
    t = np.arange(int(SR * length)) / SR
    y = sum(a * np.sin(2 * np.pi * f * r * t) * np.exp(-t * d) for r, a, d in [(1, 1, 2.2), (2.0, .16, 4), (5.4, .10, 16), (8.9, .05, 30)])
    y += rng.normal(0, .05, len(t)) * np.exp(-t * 260)
    return loud * y * np.minimum(1, t / .002) * np.minimum(1, (length - t) / .1)
def tap(loud):
    t = np.arange(int(SR * .5)) / SR
    return loud * (np.sin(2 * np.pi * 190 * t) * np.exp(-t * 34) + .4 * np.sin(2 * np.pi * 410 * t) * np.exp(-t * 60)) * np.minimum(1, t / .001)
turns = [(np.pi / 2 + k * np.pi) / 2.7 for k in range(4)]          # where the swing turns, as the film keys it
for (t, f, pan) in zip(turns, [880.0, 739.99, 659.26, 554.37], [.35, -.3, .22, -.15]): put(t, tine(f, .20), pan)
put(4.6, tap(.30)); put(4.62, tine(440.0, .22))
put(6.95, tine(329.63, .13)); put(7.35, tine(554.37, .11), .1)
# a small wooden room
wet = np.zeros_like(out)
for k, (d, g) in enumerate([(.019, .30), (.031, .24), (.047, .19), (.071, .14), (.103, .10), (.149, .07), (.211, .05)]):
    n = int(d * SR); wet[n:, k % 2] += out[:-n, 0] * g; wet[n:, 1 - k % 2] += out[:-n, 1] * g * .8
mix = out + wet; mix *= .5 / np.abs(mix).max()
mix[-int(SR * .4):] *= np.linspace(1, 0, int(SR * .4))[:, None]
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((mix * 32767).astype('<i2').tobytes())
