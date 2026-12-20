# The watch's score, played here from nothing: its own tick, a sonar ping on
# each cut, the weight of the water rising under it, and a chord when the dark
# comes and the dial lights. 120 beats a minute; cuts as in watch-film.mjs.
#   uv run -q --with numpy --with scipy python watch-tune.py out.wav
import json, os, sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile
SR, LENGTH = 48000, 37.0
CUTS = [0, 4, 8, 12, 15, 20]
N = int(SR * LENGTH); t = np.arange(N) / SR; rng = np.random.default_rng(5)
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def filt(x, f, kind="lowpass", order=2): return sosfilt(butter(order, f, kind, fs=SR, output="sos"), x)
dry, wet = np.zeros((2, N)), np.zeros((2, N))
def put(bus, at, x, gain, pan=0.0):
    i = int(round(at * SR)); x = x[: max(0, N - i)]; a = (pan + 1) * np.pi / 4
    bus[0, i:i + len(x)] += x * gain * np.cos(a); bus[1, i:i + len(x)] += x * gain * np.sin(a)
def ring(parts, long):
    q = np.arange(int(long * SR)) / SR
    return sum(a * np.sin(2 * np.pi * f * q + i) * np.exp(-q / d) for i, (f, a, d) in enumerate(parts)) * (1 - np.exp(-q / .0004))
# ---- the watch: tick and tock, small and hard, nearest in the dark
def tick(hi):
    q = np.arange(int(.09 * SR)) / SR
    click = filt(rng.standard_normal(len(q)), [2600, 9000], "bandpass") * np.exp(-q / .0022)
    return click * 1.1 + np.pad(ring([(3150 * hi, .5, .010), (4870 * hi, .34, .007), (1420 * hi, .4, .014)], .09), (0, 0))
for i in range(int(LENGTH * 2)):
    at = i * .5; near = .15 if at < 12 else .20 if at < 15 else .34 if at < 20 else .17
    if at > 36.2: break
    x = tick(1.0 if i % 2 == 0 else .86); put(dry, at, x, near, -.12 if i % 2 else .12); put(wet, at, x, near * .22)
# ---- a ping at each cut, lower and longer as it goes down
for i, at in enumerate(CUTS):
    f = hz(86 - i * 1.0) if i < 5 else hz(81)
    q = np.arange(int(3.2 * SR)) / SR
    x = np.sin(2 * np.pi * f * q) * np.exp(-q / (.34 + .07 * i)) * (1 - np.exp(-q / .003)) + .22 * np.sin(2 * np.pi * f * 2.003 * q) * np.exp(-q / .16)
    put(dry, at, x, .085); put(wet, at, x, .22, .2 * (-1) ** i)
    # and the weight of it
    b = np.sin(2 * np.pi * np.cumsum(38 + 46 * np.exp(-q / .05)) / SR) * np.exp(-q / .62) * (1 - np.exp(-q / .004))
    put(dry, at, b, .40 if i else .26); put(wet, at, filt(rng.standard_normal(len(q)), 260) * np.exp(-q / .2), .22)
    if i: # the breath before it
        n = int(1.1 * SR); e = np.linspace(0, 1, n); put(wet, at - 1.1, filt(rng.standard_normal(n), [300, 2400], "bandpass") * e ** 4, .13)
# ---- the crown going home: a ratchet that slows
T0 = np.linspace(0, 1, 27)[:-1]
for u in T0:
    at = .12 + 2.9 * (u ** 1.35); x = tick(.55); put(dry, at, x, .085, .3); put(wet, at, x, .03)
put(dry, 3.1, ring([(210, .8, .05), (640, .4, .03), (1900, .25, .012)], .4), .20, .2)
# ---- the bezel: a notch on every beat
for k in range(8):
    at = 4 + k * .5; x = ring([(930, .6, .012), (2250, .5, .008), (3600, .35, .005), (310, .5, .02)], .12); put(dry, at + .035, x, .20, -.25); put(wet, at + .035, x, .06, -.25)
# ---- the water: a drone that sinks, and low pulses on the eighths that gather
q = t; f = np.interp(t, [0, 15, 20, 37], [hz(38), hz(34.5), hz(33), hz(33)]); ph = np.cumsum(f) / SR
drone = sum(np.sin(2 * np.pi * k * ph * (1 + .0012 * (k % 3))) / k ** 1.25 for k in range(1, 12)); drone = filt(drone, 420)
put(dry, 0, drone * np.interp(t, [0, 2, 12, 14.9, 15.25, 20, 21, 34, 37], [0, .35, .8, 1, .12, .18, .42, .3, 0]), .10)
for i in range(62):
    at = i * .25
    if at >= 15: break
    m = [38, 38, 50, 38, 41, 38, 50, 45][i % 8] - (0 if at < 8 else 1 if at < 12 else 3)
    e = np.arange(int(.24 * SR)) / SR; x = sum(np.sin(2 * np.pi * hz(m) * k * e) / k for k in range(1, 9)); x = filt(x, 300 + 75 * at) * np.exp(-e / .075) * (1 - np.exp(-e / .003))
    put(dry, at, x, .075 + .006 * at, .35 * (-1) ** i); put(wet, at, x, .02)
# ---- the dark, and the dial's own light: a high soft chord that opens
def pad(notes, long, rise, fall, bright):
    n = int(SR * long); e = np.arange(n) / SR; out = np.zeros((2, n))
    for m in notes:
        for v in range(5):
            p = np.cumsum(hz(m) * 2 ** (rng.normal(0, 5) / 1200) * (1 + .001 * np.sin(2 * np.pi * rng.uniform(.1, .3) * e + rng.uniform(0, 6)))) / SR + rng.random()
            x = sum(np.sin(2 * np.pi * k * p) / k * np.exp(-(hz(m) * k / bright) ** 1.2) for k in range(1, 18) if hz(m) * k < 9000); a = rng.uniform(.1, 1.47)
            out += x * np.array([[np.cos(a)], [np.sin(a)]])
    return out * np.minimum(1, e / rise) ** 1.5 * np.clip((long - e) / fall, 0, 1) ** 1.3 / (5 * len(notes)) ** .5
def put2(at, x, gain): i = int(at * SR); x = x[:, :N - i]; wet[:, i:i + x.shape[1]] += x * gain
put2(15.3, pad([57, 64, 69, 76], 5.2, 1.5, 1.0, 1500), .085)
put2(19.9, pad([45, 57, 61, 64, 69, 73], 5.8, .35, 1.6, 2100), .115)
put2(25.0, pad([42, 54, 61, 64, 69, 73], 6.2, 1.0, 1.4, 1700), .090)
put2(30.3, pad([38, 50, 57, 62, 66, 69], 4.6, .9, 1.2, 1900), .095)
put2(34.0, pad([45, 57, 61, 64, 69, 76], 3.0, .6, 2.0, 2100), .105)
for at, m in ((20, 81), (21.5, 76), (22.5, 73), (24, 76)):
    x = ring([(hz(m), 1, .9), (hz(m) * 2.001, .3, .5), (hz(m) * 3.01, .12, .25)], 2.6); put(dry, at, x, .03, .15); put(wet, at, x, .065, -.15)
# ---- the lantern fish: a bubble that rises into its note, half a second behind the tick
friend = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "watch-friend.json")))
def blip(m, long=.9):
    q = np.arange(int(long * SR)) / SR; f = hz(m) * (1 - .42 * np.exp(-q / .016)); p = 2 * np.pi * np.cumsum(f) / SR
    return (np.sin(p) * np.exp(-q / .16) + .30 * np.sin(2 * p) * np.exp(-q / .07) + .16 * np.sin(p * 1.004) * np.exp(-q / .4)) * (1 - np.exp(-q / .0025))
for at, m in friend["notes"]:
    put(dry, 20 + at, blip(m), .17, -.45); put(wet, 20 + at, blip(m), .10, -.2)
for at in friend["answers"]: # the dial, glass and steel, saying it back
    x = ring([(hz(88), 1, .5), (hz(88) * 2.756, .3, .16), (hz(76), .5, .7)], 1.8); put(dry, 20 + at, x, .05, .3); put(wet, 20 + at, x, .06, .2)
q = np.arange(int(3.4 * SR)) / SR; swish = filt(rng.standard_normal(len(q)), [180, 900], "bandpass") * (.55 + .45 * np.sin(2 * np.pi * np.cumsum(3.4 - 1.9 * np.clip((q - 2) / 1.4, 0, 1)) / SR)) * np.interp(q, [0, 1.2, 2.2, 3.4], [0, .8, 1, 0])
put(dry, 23, swish, .10, -.5); put(wet, 23, swish, .06, -.5)
for i in range(30): # a slow pulse under the last shot
    at = 20 + i * .5; e = np.arange(int(.5 * SR)) / SR; m = 33 if at < 25 else 30 if at < 30.5 else 26 if at < 34 else 33
    put(dry, at, filt(sum(np.sin(2 * np.pi * hz(m) * k * e) / k for k in range(1, 8)), 520) * np.exp(-e / .16) * (1 - np.exp(-e / .004)), .15)
# ---- a deep room
n = int(3.4 * SR); e = np.arange(n) / SR
room = np.stack([filt(np.random.default_rng(c).standard_normal(n), 4300) * np.exp(-e / .8) * (1 - np.exp(-e / .012)) for c in range(2)]); room /= np.sqrt((room ** 2).sum(1, keepdims=True))
mix = dry + wet * .5 + np.stack([fftconvolve(wet[c], room[c])[:N] for c in range(2)]) * .9
mix = np.stack([filt(c, 27, "highpass") for c in mix]) * np.clip((LENGTH - t) / .5, 0, 1)
mix = np.tanh(mix / np.abs(mix).max() * 1.5) / np.tanh(1.5) * .68
wavfile.write(sys.argv[1], SR, (mix.T * 32767).astype(np.int16))
