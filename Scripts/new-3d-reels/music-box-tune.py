# The music box's sound, made from the same notes as its pins
# (music-box-tune.mjs): steel teeth (a bar held at one end rings at 1, 6.27 and
# 17.5 times its note), the wooden box they stand in, a small room, and the
# box's own workings. While the lid is shut everything comes through wood.
#
#   node Scripts/new-3d-reels/music-box-tune.mjs | uv run --with numpy --with scipy python Scripts/new-3d-reels/music-box-tune.py out.wav
import json, sys
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt, fftconvolve, iirpeak, lfilter

tune = json.load(sys.stdin); SR = 48000; N = int(tune["length"] * SR); rng = np.random.default_rng(4)
t = lambda s: np.arange(int(s * SR)) / SR
NAMES = {"C": 0, "C#": 1, "D": 2, "E": 4, "F#": 6, "G": 7, "A": 9, "B": 11}
hz = lambda n: 440 * 2 ** ((NAMES[n[:-1]] + 12 * (int(n[-1]) + 1) - 69) / 12)
band = lambda x, lo, hi: sosfilt(butter(2, [lo, hi], "band", fs=SR, output="sos"), x)

def tooth(note, loud):
    f = hz(note); x = t(4.2); ring = 2.3 * (440 / f) ** 0.55
    out = np.zeros(len(x))
    # each note is two teeth a hair apart, which is what makes it shimmer
    for d, a in ((-0.35, .6), (0.35, .4)):
        out += a * np.sin(2 * np.pi * (f + d) * x + rng.uniform(0, 1)) * np.exp(-x / (ring * .55))
    out += .16 * loud * np.sin(2 * np.pi * f * 6.267 * x) * np.exp(-x / (.11 * (440 / f) ** .3))
    if f * 17.55 < 15000: out += .05 * loud * np.sin(2 * np.pi * f * 17.55 * x) * np.exp(-x / .03)
    out += .05 * np.sin(2 * np.pi * 2 * f * x) * np.exp(-x / (ring * .25))
    out *= 1 - np.exp(-x / .0007)
    click = rng.normal(size=int(.006 * SR)) * np.exp(-t(.006) / .0012)
    out[:len(click)] += .09 * band(click, 2500, 9000)
    return out * loud * (440 / f) ** 0.18

dry = np.zeros((N + 6 * SR, 2))
def lay(at, x, pan=0.0, gain=1.0):
    i = int(at * SR); a = (pan + 1) * np.pi / 4
    dry[i:i + len(x), 0] += gain * np.cos(a) * x * 1.414; dry[i:i + len(x), 1] += gain * np.sin(a) * x * 1.414
pan = lambda n: .5 * np.clip(np.log2(hz(n) / 900) / 1.4, -1, 1)
for at, n, v in tune["notes"]: lay(at, tooth(n, v), pan(n), .20)

def tick(f, d, g):  # a ratchet's pawl: a short knock on brass and wood
    x = t(.09); k = rng.normal(size=len(x)) * np.exp(-x / .0015)
    return g * (band(k, 1800, 7000) * .7 + .25 * np.sin(2 * np.pi * f * x) * np.exp(-x / d) + .12 * np.sin(2 * np.pi * f * 2.71 * x) * np.exp(-x / (d / 2)))
for w in tune["wind"]:
    for i in range(7): lay(w + .03 + i * .058 + rng.uniform(-.004, .004), tick(2100 + rng.uniform(-90, 90), .010, .11 * (1 - .05 * i)), .35)
def knock(f, g, d=.06):  # wood
    x = t(.5); return g * sum(a * np.sin(2 * np.pi * f * m * x) * np.exp(-x / (d / m ** .6)) for m, a in ((1, 1), (1.83, .5), (2.9, .25), (4.3, .1))) * (1 - np.exp(-x / .001))
lay(tune["lid"]["opens"][0], knock(310, .05, .03), 0); lay(tune["lid"]["shuts"][1] - .02, knock(128, .34, .07), 0); lay(tune["lid"]["shuts"][1] + .06, knock(150, .10, .05), 0)
# the fan that keeps it even, as loud as the cylinder is quick
T = np.arange(N + 6 * SR) / SR; a, b = tune["notes"][0][0] - .8, tune["stopped"]
go = np.clip((T - a) / .5, 0, 1) * np.clip((b - T) / (b - 11.6), 0, 1)
whirr = band(rng.normal(size=len(T)), 900, 4200) * (1 + .5 * np.sin(2 * np.pi * np.cumsum(26 * go) / SR)) * go * .003
dry += whirr[:, None]

# wood: the box's own notes, and what it lets out when shut
wood = dry.copy()
for f, q, g in ((232, 5, .5), (415, 6, .45), (830, 7, .25)):
    B, A = iirpeak(f, q, fs=SR); wood += g * lfilter(B, A, dry, axis=0)
shut = sosfilt(butter(2, 950, "low", fs=SR, output="sos"), wood, axis=0) * .5
o, s = tune["lid"]["opens"], tune["lid"]["shuts"]
up = np.clip((T - o[0]) / (o[1] - o[0]), 0, 1); dn = np.clip((T - s[0]) / (s[1] - s[0]), 0, 1)
ease = lambda u: u * u * (3 - 2 * u); lid = (ease(up) * (1 - ease(dn))) ** .5
outside = (T < o[0])[:, None]  # the key is wound on the outside
mix = wood * lid[:, None] + shut * (1 - lid[:, None]) * ~outside + dry * .8 * outside
last = np.zeros_like(mix); at, n, v = tune["last"]; x = tooth(n, v); i = int(at * SR)
low = sosfilt(butter(2, 2100, "low", fs=SR, output="sos"), x)
last[i:i + len(x)] += low[:, None] * .17; mix += last
# a small room
x = t(1.6); ir = rng.normal(size=(len(x), 2)) * np.exp(-x / .27)[:, None]; ir = sosfilt(butter(1, [250, 5200], "band", fs=SR, output="sos"), ir, axis=0); ir[:int(.012 * SR)] = 0
wet = np.stack([fftconvolve(mix[:, c], ir[:, c])[:len(mix)] for c in (0, 1)], 1) / np.sqrt((ir ** 2).sum(0))
mix = (mix + .20 * wet)[:N]; mix[-int(.5 * SR):] *= np.linspace(1, 0, int(.5 * SR))[:, None]
mix *= 10 ** (-3 / 20) / np.abs(mix).max()
wavfile.write(sys.argv[1], SR, (mix * 8388607).astype(np.int32) * 256)
