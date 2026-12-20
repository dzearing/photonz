# Keeper's sound, played here from nothing: the sea, a felt piano note for each
# window that lights, and from the strike a chord on every pass of the lamp.
# 60 beats a minute, four to a bar, as lighthouse-film.mjs has it.
#   uv run -q --with numpy --with scipy python lighthouse-tune.py out.wav
import sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile
SR, LENGTH = 48000, 34.0
N = int(SR * LENGTH); t = np.arange(N) / SR; rng = np.random.default_rng(3)
def hz(m): return 440 * 2 ** ((m - 69) / 12)
def band(x, lo, hi, order=2):
    return sosfilt(butter(order, [lo, hi], "bandpass", fs=SR, output="sos"), x)
def low(x, f, order=2): return sosfilt(butter(order, f, "lowpass", fs=SR, output="sos"), x)
dry, wet = np.zeros((2, N)), np.zeros((2, N))
def put(bus, at, x, gain, pan=0.0):
    i = int(at * SR); x = x[: max(0, N - i)]
    a = (pan + 1) * np.pi / 4
    bus[0, i:i + len(x)] += x * gain * np.cos(a); bus[1, i:i + len(x)] += x * gain * np.sin(a)

def felt(m, hold=5.0, hard=.5):
    """A piano with felt over its hammers: few partials, a soft thump."""
    f, n = hz(m), int(SR * hold); q = np.arange(n) / SR; out = np.zeros(n)
    for k in range(1, 12):
        fk = f * k * np.sqrt(1 + .00035 * k * k)
        if fk > 9000: break
        a = np.exp(-(k - 1) * (1.05 - .55 * hard)) * (1 if k % 7 else .3)
        for d in (-.35, .4): out += a * .5 * np.sin(2 * np.pi * (fk + d * .4) * q + rng.uniform(0, 6)) * np.exp(-q * (.55 + .28 * k * (f / 260) ** .5))
    out *= 1 - np.exp(-q / .004)
    thump = band(rng.standard_normal(n), 90, 420) * np.exp(-q / .028) * .22
    return (out + thump) * np.minimum(1, (hold - q) / .4)

def pad(notes, long, rise, fall, bright):
    """Slow strings: detuned saws, closed down, opening as they swell."""
    n = int(SR * long); q = np.arange(n) / SR; l, r = np.zeros(n), np.zeros(n)
    for m in notes:
        for v in range(6):
            f = hz(m) * 2 ** (rng.normal(0, 5.5) / 1200) * (1 + .0011 * np.sin(2 * np.pi * rng.uniform(.12, .3) * q + rng.uniform(0, 6)))
            ph = np.cumsum(f) / SR + rng.random(); s = sum(np.sin(2 * np.pi * k * ph) / k * np.exp(-(hz(m) * k / bright) ** 1.2) for k in range(1, 22) if hz(m) * k < 9000)
            a = rng.uniform(.15, 1.4); l += s * np.cos(a); r += s * np.sin(a)
    env = np.minimum(1, q / rise) ** 1.6 * np.minimum(1, (long - q) / fall) ** 1.3
    return np.stack([l, r]) * env / (6 * len(notes)) ** .5
def put2(bus, at, x, gain):
    i = int(at * SR); x = x[:, : max(0, N - i)]; bus[:, i:i + x.shape[1]] += x * gain

# ---- the sea: three swells of different lengths, never in step
for pan, s in ((-.7, 1), (.7, 2), (0, 3)):
    g = np.random.default_rng(s).standard_normal(N)
    swell = .45 + .55 * (.5 - .5 * np.cos(2 * np.pi * t / (6.3 + s * 1.15) + s * 1.9)) ** 2
    put(dry, 0, (low(g, 420) * .9 + band(g, 500, 3200) * .22 * swell) * swell, .085, pan)
    put(wet, 0, band(g, 300, 2600) * swell ** 2, .012, pan)
# ---- the dark: a low fifth, barely there
put2(wet, 0, pad([38, 45], 13.2, 3.5, 2.2, 340), .032)
# ---- the windows, and the lamp room
for at, m, p in ((4, 57, -.25), (6, 62, .1), (8, 66, -.05)):
    x = felt(m, 5, .42); put(dry, at, x, .10, p); put(wet, at, x, .13, p)
x = felt(69, 5, .35); put(dry, 10, x, .10, .2); put(wet, 10, x, .17, .2)
rise = band(rng.standard_normal(int(2 * SR)), 900, 5200) * np.linspace(0, 1, int(2 * SR)) ** 3; put(wet, 10, rise, .035)
# ---- each pass of the lamp: a chord on the bar, and the air moving with it
CHORDS = [(12, 26, [50, 57, 62, 66, 69], 78), (16, 23, [47, 54, 62, 66, 69], 74), (20, 31, [43, 55, 59, 62, 69], 71),
          (24, 33, [45, 57, 62, 64, 69], 76), (28, 26, [50, 57, 62, 66, 74], 78), (32, 26, [50, 57, 62, 69, 74], 81)]
for i, (at, bass, chord, top) in enumerate(CHORDS):
    long = 4.9 if i < 5 else 2.0
    swell = (1.12, .78, .86, .98, 1.1, 1.0)[i]
    put2(wet, at - .28, pad(chord, long + .28, .55 if i else .30, 1.3, 1150 + 170 * i), .066 * swell)
    b = felt(bass + 12, 4.5, .25); put(dry, at, b, .17); put(wet, at, b, .05)
    q = np.arange(int(4 * SR)) / SR; put(dry, at, np.sin(2 * np.pi * hz(bass + 12) * q) * (1 - np.exp(-q / .03)) * np.exp(-q / 1.5), .085)
    x = felt(top, 5, .6); put(dry, at, x, .115, .1); put(wet, at, x, .16, .1)
    air = band(rng.standard_normal(int(1.5 * SR)), 260, 1500); e = np.arange(len(air)) / SR
    put(wet, at - .65, air * np.exp(-((e - .65) / .24) ** 2), .075)
for at, m, p in ((14, 74, -.3), (15, 73, -.2), (18, 71, -.3), (19, 69, -.15), (22, 71, .3), (23, 74, .2), (26, 73, -.25), (27, 76, 0)):
    x = felt(m, 4, .45); put(dry, at, x, .065, p); put(wet, at, x, .11, p)
# ---- the hand goes up: three small notes back
for at, m in ((29.0, 81), (29.5, 78), (30.0, 86)):
    x = felt(m, 3.5, .5); put(dry, at, x, .062, .35); put(wet, at, x, .11, .35)
# ---- the room over the water
n = int(4.2 * SR); e = np.arange(n) / SR
room = np.stack([low(np.random.default_rng(20 + c).standard_normal(n), 5200) * np.exp(-e / .95) * (1 - np.exp(-e / .02)) for c in range(2)]); room /= np.sqrt((room ** 2).sum(1, keepdims=True))
back = np.stack([fftconvolve(wet[c], room[c])[:N] for c in range(2)])
mix = dry + wet * .55 + back * .95
sos = butter(2, 28, "highpass", fs=SR, output="sos"); mix = np.stack([sosfilt(sos, c) for c in mix])
mix *= np.minimum(1, t / 1.2) * np.clip((LENGTH - t) / 1.6, 0, 1) ** 1.4
mix *= .66 / np.abs(mix).max()
wavfile.write(sys.argv[1], SR, (mix.T * 32767).astype(np.int16))
