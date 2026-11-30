"""Checks of the mix and master stage, on made-up music whose faults are known.

    <music tools python> Scripts/music-model/test_master.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import math
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import master as M  # noqa: E402

SR = M.SR


def made_up(seconds=60.0, drop=40.0, later_louder=True, dull=True, seed=0):
    """A dull, bass heavy track: a quiet build, a drop, and a passage after
    the drop that is louder than the drop (the fault the ride fixes)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    noise = rng.standard_normal((2, n))
    # Dull: everything above 3 kHz falls away steeply.
    X = np.fft.rfft(noise, axis=1)
    f = np.fft.rfftfreq(n, 1 / SR)
    X *= (1 / np.sqrt(1 + (f / 3000) ** 6)) if dull else 1
    X *= 1 / np.sqrt(1 + (80 / np.maximum(f, 1e-3)) ** 4)
    body = np.fft.irfft(X, n=n, axis=1)
    body /= np.abs(body).max()
    bass = np.sin(2 * np.pi * 55 * t) * 0.8
    kick = np.zeros(n)
    for b in np.arange(0, seconds, 0.5):
        i = int(b * SR)
        k = min(n - i, int(0.15 * SR))
        kick[i:i + k] += np.sin(2 * np.pi * 60 * np.arange(k) / SR) * np.exp(-np.arange(k) / (0.04 * SR))
    level = np.where(t < drop, 0.15, 0.6)
    if later_louder:
        level = np.where(t > drop + 8, 0.95, level)
    y = (body * 0.5 + bass[None] * 0.6 + kick[None]) * level[None]
    y = y / np.abs(y).max() * 0.99
    return y.T.astype(np.float32)


def check(name, ok, detail):
    print(("ok   " if ok else "FAIL ") + name + "  " + detail)
    return ok


def main():
    results = []
    y = made_up()
    started = time.time()
    out, done = M.master(y, peak=40.0)
    took = time.time() - started
    x = out.T.astype(np.float64)
    lufs = M.integrated(x)
    tp = M.true_peak(x)
    r, gap = M.rise(x, 40.0)
    bands_in = M.band_levels(y.T.astype(np.float64))
    bands_out = M.band_levels(x)
    print("done:", done)
    results.append(check("loudness lands on -14 LUFS", abs(lufs - M.TARGET_LUFS) <= 0.2, f"{lufs:.2f} LUFS"))
    results.append(check("true peak at or under -1 dBTP", tp <= M.CEILING_DBTP, f"{tp:.2f} dBTP"))
    results.append(check("the drop still rises 3 dB or more", r >= 3.0, f"{r:.1f} dB"))
    results.append(check("the drop is the loudest moment (within half a dB)", gap <= 0.5, f"{gap:.1f} dB"))
    results.append(check("a dull track gets air back", bands_out["air"] - bands_in["air"] >= 3.0,
                         f"air {bands_in['air']:.1f} -> {bands_out['air']:.1f} dB"))
    results.append(check("a minute of music masters in under 4 s", took < 4.0, f"{took:.2f} s"))
    results.append(check("same shape out as in", out.shape == y.shape and out.dtype == np.float32, str(out.shape)))
    again, _ = M.master(y, peak=40.0)
    results.append(check("deterministic", np.array_equal(again, out), "two runs identical"))
    # Low end mono, side kept under mid.
    lo = M._filter(x, 1.0 / np.sqrt(1.0 + (M._freqs(M._nfft(x.shape[1])) / 120.0) ** 8), M._nfft(x.shape[1]))
    side_lo = float(((lo[0] - lo[1]) ** 2).mean()) / max(float(((lo[0] + lo[1]) ** 2).mean()), 1e-12)
    results.append(check("below 120 Hz is mono", side_lo < 0.01, f"side/mid {10 * math.log10(max(side_lo, 1e-12)):.1f} dB"))
    # Different moods at different levels all land within a LU of each other.
    levels = []
    for k, (gain, drop) in enumerate([(0.1, 20.0), (1.0, 20.0), (0.3, 20.0)]):
        z = made_up(30.0, drop, later_louder=False, dull=bool(k % 2), seed=k) * gain
        o, _ = M.master(z, peak=drop)
        levels.append(M.integrated(o.T.astype(np.float64)))
    results.append(check("tracks at any level land within 1 LU of each other", max(levels) - min(levels) <= 1.0,
                         " ".join(f"{v:.2f}" for v in levels)))
    # No peak asked: still mastered, nothing ridden.
    o, d = M.master(made_up(30.0, 20.0, later_louder=False), peak=None)
    results.append(check("no peak asked: mastered, no ride", d["buildCut"] == 0 and abs(d["lufs"] - M.TARGET_LUFS) <= 0.2, str(d)))
    # A steady request (no build, the Ambient genre) with a quiet patch of
    # the model's own: held within 3 dB of its median, and never pushed up
    # at its end (the user, 2026-11-29: "simple background tones").
    calm = made_up(20.0, 30.0, later_louder=False, seed=4).astype(np.float64)
    tt = np.arange(calm.shape[0]) / SR
    calm *= np.where((tt > 7.0) & (tt < 10.0), 10 ** (-6 / 20), 1.0)[:, None]
    calm = calm.astype(np.float32)

    def spread(audio):
        st = M.short_term(audio.T.astype(np.float64), 3.0)
        body = st[50:len(st) - 20]
        return float(np.abs(body - np.median(body)).max())

    plain, _ = M.master(calm, peak=None)
    held, hd = M.master(calm, peak=None, steady=True)
    results.append(check("a steady request is held within 3 dB of its median",
                         spread(held) <= 3.0 < spread(plain),
                         f"{spread(plain):.1f} -> {spread(held):.1f} dB, {hd}"))
    results.append(check("a steady request still lands on -14 LUFS", abs(hd["lufs"] - M.TARGET_LUFS) <= 0.2, str(hd["lufs"])))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
