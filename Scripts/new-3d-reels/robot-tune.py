# The robot's night, in sounds made here from nothing: a shop clock, relays,
# servos, a hinge, a tune hummed on a beeper, and something at the door.
# Times as in robot-film.mjs.  uv run -q --with numpy --with scipy python robot-tune.py out.wav
import sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile
SR, LENGTH = 48000, 34.0
N = int(SR * LENGTH); t = np.arange(N) / SR; rng = np.random.default_rng(11)
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def filt(x, f, kind="lowpass", order=2): return sosfilt(butter(order, f, kind, fs=SR, output="sos"), x)
dry, wet = np.zeros((2, N)), np.zeros((2, N))
def put(at, x, gain, pan=0.0, room=.5, far=False):
    i = int(round(at * SR)); x = x[: max(0, N - i)] * gain; a = (pan + 1) * np.pi / 4; v = np.array([[np.cos(a)], [np.sin(a)]])
    if not far: dry[:, i:i + len(x)] += x * v
    wet[:, i:i + len(x)] += x * v * room
def T(d): return np.arange(int(d * SR)) / SR
def noise(d): return rng.standard_normal(int(d * SR))
def ring(parts, d): q = T(d); return sum(a * np.sin(2 * np.pi * f * q + i) * np.exp(-q / k) for i, (f, a, k) in enumerate(parts)) * (1 - np.exp(-q / .0003))
def edge(x, a=.01, b=.03): q = T(len(x) / SR + 1)[:len(x)]; return x * np.minimum(1, q / a) * np.minimum(1, (len(x) / SR - q) / b)
# ---- the shop: a hush, and a wall clock that never stops
hush = filt(rng.standard_normal(N), 260) * .5 + filt(rng.standard_normal(N), [400, 1800], "bandpass") * .05; put(0, hush, .018, 0, 0)
for i in range(34):
    b = i % 2; x = ring([(1180 - 170 * b, .6, .018), (2730 - 300 * b, .35, .010), (410 - 50 * b, .5, .03)], .2); put(i + .35, x, .085, .55, 1.1)
# ---- pieces
def relay(p=1.0): return ring([(1900 * p, .6, .006), (3400 * p, .4, .004), (620 * p, .6, .012)], .08) + np.pad(filt(noise(.01), 3000, "highpass") * np.exp(-T(.01) / .002), (0, int(.08 * SR) - int(.01 * SR)))
def servo(d, f0=170, f1=250):
    q = T(d); u = q / d; env = np.sin(np.pi * np.clip(u, 0, 1)) ** .5; f = f0 + (f1 - f0) * np.sin(np.pi * u); ph = np.cumsum(f) / SR
    x = sum(np.sin(2 * np.pi * k * ph) / k ** .8 for k in (1, 2, 3, 5, 8)) + .5 * np.sign(np.sin(2 * np.pi * ph * .25)) * filt(noise(d), [1500, 5000], "bandpass")
    return edge(filt(x, [220, 3600], "bandpass") * env * .4)
def clack(p=1.0): return ring([(240 * p, .9, .05), (530 * p, .7, .035), (1270 * p, .5, .02), (2900 * p, .35, .008), (4300 * p, .2, .005)], .4)
def hum(m, d, vib=1.0): # a small speaker in a tin chest
    q = T(d); f = hz(m) * (1 + .006 * vib * np.sin(2 * np.pi * 5.6 * q) * np.minimum(1, q / .25)); f *= 1 - .05 * np.exp(-q / .018); ph = np.cumsum(f) / SR
    x = sum(np.sin(2 * np.pi * k * ph) * a for k, a in ((1, 1), (2, .28), (3, .42), (4, .1), (5, .2), (7, .08)))
    x = filt(x, [330, 3100], "bandpass") + .25 * filt(x, [900, 1300], "bandpass"); return edge(x, .012, min(.09, d * .4))
# ---- waking
for at in (3.0, 3.22): put(at, relay(1.1), .16, -.08)
for at in (3.5, 3.6): put(at, relay(.95), .20, .08)
buzz = filt(np.sign(np.sin(2 * np.pi * 120 * T(1.0))), [300, 2600], "bandpass") * np.exp(-T(1.0) / .22); put(3.5, buzz, .035)
put(3.3, ring([(3100, .3, .03)], .1), .05); put(3.6, servo(.5, 120, 190), .06)
put(4.6, servo(.8), .13, -.1); put(5.4, clack(1.6), .05, -.1)
put(6.4, servo(1.5, 160, 235), .13, .1); put(7.9, clack(1.6), .05, .1); put(8.8, servo(.7), .12)
for n, m in ((1, 79), (2, 83), (3, 86)): put(9.8 + .25 * n, hum(m, .13, 0), .11)
# ---- its key turns: a soft ratchet all the while it is up
k = 3.6
while k < 22.6: put(k, ring([(2500, .5, .004), (5200, .3, .003)], .03), .016, -.35); k += .105
# ---- the door: a latch, then a hinge that wants oil
put(11.15, relay(.7), .16)
d = 1.4; q = T(d); f = 520 + 190 * np.sin(q * 3.1) + 120 * np.sin(q * 9.7) + 60 * np.sin(q * 23); ph = np.cumsum(f) / SR
creak = sum(np.sin(2 * np.pi * j * ph) / j for j in range(1, 9)) * (.35 + .65 * (np.sin(2 * np.pi * np.cumsum(26 + 14 * np.sin(q * 4)) / SR) > .1)) * np.sin(np.pi * q / d) ** .6
put(11.2, edge(filt(creak, [480, 4200], "bandpass")), .034, -.1); put(12.6, clack(1.35), .07, -.2); put(12.5, servo(.8, 110, 160), .08)
put(14.55, edge(filt(noise(.3), [700, 2400], "bandpass")), .0)
# ---- the tune (an old one, anybody's)
B = .42; G = 67
for at, notes in ((14.6, [0, 0, 2, 0, 5, 4]), (17.7, [0, 0, 2, 0, 7, 5])):
    for (b, dur), n in zip([(0, .75), (.75, .25), (1, 1), (2, 1), (3, 1), (4, 2)], notes): put(at + b * B, hum(G + n, dur * B * (.9 if dur < 2 else 1)), .135, 0, .55)
# ---- a breath, and the candle is out
d = .55; q = T(d); puff = filt(noise(d), [350, 3800], "bandpass") * np.minimum(1, q / .12) ** 2 * np.exp(-np.clip(q - .14, 0, 9) / .07); put(21.18, puff, .16)
put(20.9, servo(.45, 110, 150), .06)
# ---- somebody: a door downstairs, a board on the stair
put(22.25, filt(noise(.5), 300) * np.exp(-T(.5) / .06) * 2 + clack(.42)[: int(.5 * SR)] if False else clack(.42), .42, .85, 1.5, True)
put(22.25, filt(noise(.5), 240) * np.exp(-T(.5) / .07), .5, .85, 1.2, True)
# ---- everything shuts
put(22.6, servo(.22, 300, 520), .15); put(22.8, clack(1.0), .40, -.05); put(22.8, filt(noise(.12), [900, 6000], "bandpass") * np.exp(-T(.12) / .014), .2); put(22.94, clack(1.25), .09, -.05)
q = T(.7); down = filt(np.sin(2 * np.pi * np.cumsum(620 * np.exp(-q / .16) + 50) / SR) * np.exp(-q / .22), 2500); put(22.95, down, .13)
put(23.55, clack(1.5), .09, -.3); put(23.57, clack(1.43), .09, .3); put(23.65 + .1, clack(1.7), .03)
for i, at in enumerate((24.1, 24.75, 25.4)): put(at, filt(noise(.4), [60, 260], "bandpass") * np.exp(-T(.4) / .05) * 2.4 + 0, .34 - .09 * i, .85, 1.4, True) # steps, going away
# ---- one eye
put(26.2, relay(1.0), .17, .1); put(26.5, buzz, .02); put(26.9, servo(.7, 120, 170), .08, .1)
put(28.3, relay(1.12), .17, -.1); put(28.5, servo(.7, 120, 170), .08)
put(29.6, hum(G + 5, .30), .12, 0, .6); put(29.95, hum(G + 12, .62), .13, 0, .6)
put(30.6, relay(1.25), .13, -.1); put(30.95, relay(1.1), .13, -.1)
put(32.2, servo(.8, 130, 90), .07); q = T(1.0); put(32.2, filt(np.sin(2 * np.pi * np.cumsum(420 * np.exp(-q / .4) + 40) / SR) * np.sin(np.pi * np.clip(q / 1.0, 0, 1)), 1800), .06)
# ---- a small wooden shop
n = int(1.1 * SR); e = np.arange(n) / SR
room = np.stack([filt(np.random.default_rng(c + 1).standard_normal(n), [180, 5200], "bandpass") * np.exp(-e / .21) for c in range(2)]); room /= np.sqrt((room ** 2).sum(1, keepdims=True))
mix = dry + np.stack([fftconvolve(wet[c], room[c])[:N] for c in range(2)]) * .55
mix *= np.clip(t / .6, 0, 1) * np.clip((LENGTH - t) / .7, 0, 1)
mix = np.tanh(mix / np.abs(mix).max() * 2.2) / np.tanh(2.2) * .72
wavfile.write(sys.argv[1], SR, (mix.T * 32767).astype(np.int16))
