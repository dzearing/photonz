"""Checks of the production chain (produce.py), on made-up music whose faults
are known: a hissy top, soft drums, a bass with nothing over 100 Hz, a wide
top that a mono sum loses.

    <music tools python> Scripts/music-model/test_produce.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import json
import math
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import master as M  # noqa: E402
import produce as P  # noqa: E402

SR = M.SR


def made_up(seconds=20.0, bpm=120.0, hiss=0.05, wide=False, seed=0):
    """A chord, a 55 Hz bass, a soft kick and a hat on the beats, and hiss
    over all of it above 5 kHz (generated music's top, 2026-11-30)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    beat = 60.0 / bpm
    chord = 0.05 * sum(np.sin(2 * np.pi * f * t) for f in (220.0, 277.2, 329.6, 440.0, 880.0))
    bass = 0.25 * np.sin(2 * np.pi * 55.0 * t)
    drums = np.zeros(n)
    for b in np.arange(0, seconds, beat):
        i = int(b * SR)
        k = min(n - i, int(0.2 * SR))
        env = np.exp(-np.arange(k) / (0.05 * SR))
        drums[i:i + k] += 0.3 * np.sin(2 * np.pi * 60 * np.arange(k) / SR) * env
        h = min(n - i, int(0.03 * SR))
        drums[i:i + h] += 0.15 * rng.standard_normal(h) * np.exp(-np.arange(h) / (0.008 * SR))
    noise = rng.standard_normal((2, n))
    X = np.fft.rfft(noise, axis=1)
    f = np.fft.rfftfreq(n, 1 / SR)
    X *= 1 / np.sqrt(1 + (5000 / np.maximum(f, 1e-3)) ** 8)
    top = np.fft.irfft(X, n=n, axis=1)
    top *= hiss / np.sqrt((top ** 2).mean())
    if not wide:
        top = np.stack([top[0], top[0]])
    y = (chord + bass + drums)[None, :] + top
    if wide:
        # A wide pad, its two sides nearly opposite: a mono sum loses it.
        pad = 0.06 * np.sin(2 * np.pi * 523.3 * t + 0.3 * np.sin(2 * np.pi * 0.2 * t))
        y = y + np.stack([pad, -0.9 * pad])
    return (y / np.abs(y).max() * 0.9).astype(np.float64)


def top_flatness(y):
    nfft, hop = 2048, 1024
    f = np.fft.rfftfreq(nfft, 1 / SR)
    m = (f >= 8000) & (f < 16000)
    mono = y.mean(axis=0)
    frames = np.lib.stride_tricks.sliding_window_view(mono, nfft)[::hop] * np.hanning(nfft)
    p = np.abs(np.fft.rfft(frames, axis=1))[:, m] ** 2 + 1e-14
    flat = np.exp(np.log(p).mean(axis=1)) / p.mean(axis=1)
    e = p.sum(axis=1)
    return float(np.median(flat[e >= np.percentile(e, 50)]))


def band_db(x, lo, hi):
    p = np.abs(np.fft.rfft(x)) ** 2
    f = np.fft.rfftfreq(len(x), 1 / SR)
    return 10 * math.log10(max(p[(f >= lo) & (f < hi)].sum(), 1e-20) / max(p[(f >= 20)].sum(), 1e-20))


def check(name, ok, detail):
    print(("ok   " if ok else "FAIL ") + name + "  " + detail)
    return ok


def main():
    results = []
    # Every genre in the app's Genre menu (prompts.json is its words word for
    # word) is finished as its own kind; other words as music in general.
    prompts = json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))
    wrong = [(p["id"], P.style_of(p["prompt"])) for p in prompts if P.style_of(p["prompt"]) != p["id"]]
    results.append(check("each genre's words pick its own settings", not wrong, str(wrong) or f"{len(prompts)} of {len(prompts)}"))
    # Every entry of the catalog (styles.json, the app's MusicGenre.catalog)
    # is finished as its own kind from its own words.
    wrong = [(sid, P.style_of(s["words"])) for sid, s in P.STYLES.items() if P.style_of(s["words"]) != sid]
    results.append(check("each catalog entry's words pick its own settings", not wrong,
                         str(wrong) or f"{len(P.STYLES)} of {len(P.STYLES)}"))
    # Words of a person's own find the entry they name (the user, 2026-12-03).
    asks = {"abstract piano": "abstract-piano", "quiet low tones": "low-drones", "soft wind": "wind",
            "relaxing beach sounds": "beach", "rain on a window": "rain", "lofi beat to study to": "lofi",
            "a gentle acoustic guitar for a cooking video": "acoustic", "calm piano": "minimal-piano",
            "dark ambient drones": "dark-ambient", "documentary underscore": "documentary",
            # Music named over a place stays music.
            "relaxing beach sounds with soft piano": "minimal-piano", "epic trailer for a city launch": "epic"}
    wrong = [(w, P.style_of(w), want) for w, want in asks.items() if P.style_of(w) != want]
    results.append(check("words of a person's own find the entry they name", not wrong, str(wrong) or f"{len(asks)} of {len(asks)}"))
    results.append(check("quiet words of no entry get the calm target, others the general one",
                         P.style_of("something peaceful and quiet") == "calm"
                         and P.style_of("music for my video") == "general", ""))
    # Every entry is mastered to its own references' numbers (depth.py refs),
    # never the sizzle set's general ones (what "abstract piano" got before,
    # 2026-12-03: -12.1 LUFS and +8 dB of presence on a wind bed), and a
    # soundscape sits well under the sizzle set's level.
    shared = [sid for sid in P.STYLES if sid not in P.WORDS_SIZZLE and (
        P.target(sid) is P.MATCH["general"] or P.CURVES[sid] is P.CURVES["general"])]
    results.append(check("every entry is mastered to its own references", not shared, str(shared) or ""))
    loud = [(sid, P.target(sid)["lufs"]) for sid, s in P.STYLES.items()
            if s.get("kind") == "soundscape" and P.target(sid)["lufs"] > P.MATCH["general"]["lufs"] - 8.0]
    results.append(check("every soundscape sits 8 LU or more under the sizzle set", not loud, str(loud) or ""))
    results.append(check("soundscapes and beds are known by their words",
                         P.kind_of(P.STYLES["wind"]["words"]) == "soundscape" and P.kind_of("soft wind") == "soundscape"
                         and P.kind_of("abstract piano") == "bed" and P.kind_of("epic trailer") == "music", ""))
    results.append(check("every style has every setting", all(
        set(P.settings(s)) >= {"clean", "snap", "punch", "drive", "sheen", "room", "decay", "brighten", "eq",
                               "settle", "most", "squeeze", "warmth", "air", "curve"} for s in P.CURVES), ""))

    y = made_up()
    x, did = P.parts(y, "energetic")
    # The hiss under the top is lowered, so the top reads less like noise;
    # the hats keep their crack.
    fl_in, fl_out = top_flatness(y), top_flatness(x)
    results.append(check("the hiss floor in the top is lowered", fl_out < fl_in - 0.05,
                         f"top flatness {fl_in:.3f} -> {fl_out:.3f}, {did}"))
    beat = int(0.5 * SR)
    hat_in = np.mean([np.abs(y[0, i:i + 400]).max() for i in range(beat, y.shape[1] - beat, beat)])
    hat_out = np.mean([np.abs(x[0, i:i + 400]).max() for i in range(beat, x.shape[1] - beat, beat)])
    results.append(check("the hits keep their peaks", hat_out >= 0.9 * hat_in, f"{hat_in:.3f} -> {hat_out:.3f}"))
    # Bass overtones: a 55 Hz sine gets content an octave and more up, so
    # it reads on a laptop's speakers.
    line = 0.3 * np.sin(2 * np.pi * 55.0 * np.arange(10 * SR) / SR)
    sat = P.harmonics(line, 0.5)
    h_in, h_out = band_db(line, 100, 400) - band_db(line, 40, 70), band_db(sat, 100, 400) - band_db(sat, 40, 70)
    results.append(check("the bass gets overtones about 16 dB under it", -20.0 < h_out < -12.0 and h_out > h_in + 20,
                         f"100-400 Hz against 55 Hz {h_in:.1f} -> {h_out:.1f} dB"))
    results.append(check("the bass's own note is kept", abs(band_db(sat, 40, 70) - band_db(line, 40, 70)) < 0.5, ""))
    # Snap: a hit's first milliseconds rise over its body.
    d = np.zeros((2, y.shape[1]))
    for b in range(0, y.shape[1] - 9000, beat):
        k = np.arange(8000)
        d[:, b:b + 8000] += 0.3 * np.sin(2 * np.pi * 180 * k / SR) * np.exp(-k / (0.06 * SR))
    s = P.snap(d, 4.0)

    def attack_over_body(z):
        return 20 * math.log10(np.abs(z[0, beat:beat + 220]).max() / np.abs(z[0, beat + 2000:beat + 4000]).max())
    results.append(check("snap raises the attack over the body", attack_over_body(s) > attack_over_body(d) + 1.0,
                         f"{attack_over_body(d):.1f} -> {attack_over_body(s):.1f} dB"))
    # Parallel compression keeps the drums' level and fills under the hits.
    pc = P.parallel(d, 0.4)
    results.append(check("parallel compression keeps the drums' level",
                         abs(P._rms(pc) - P._rms(d)) / P._rms(d) < 0.02, f"{P._rms(d):.4f} -> {P._rms(pc):.4f}"))
    # The room adds a tail and only where it is asked for.
    r = P.room(d, -14.0, 1.5)
    results.append(check("the room adds a tail", P._rms(r[:, beat + 6000:beat + 8000] - d[:, beat + 6000:beat + 8000]) > 0,
                         "") and check("no room where none is asked", np.array_equal(P.room(d, None, 0.0), d), ""))

    # The whole chain (kept beside the four stage master for the Listen
    # page's pairs), mastered: on the level, under the ceiling, the same
    # shape out, deterministic, and a mono sum losing no more than 1.5 LU.
    wide = made_up(30.0, wide=True, seed=2).T.astype(np.float32)
    started = time.time()
    out, done = M.master(wide, peak=None, words="energetic upbeat electronic pop, instrumental", chain="produced")
    took = time.time() - started
    o = out.T.astype(np.float64)
    results.append(check("mastered with the chain lands on -14 LUFS", abs(M.integrated(o) - M.TARGET_LUFS) <= 0.2,
                         f"{M.integrated(o):.2f} LUFS, {done.get('style')}"))
    results.append(check("true peak at or under -1 dBTP", M.true_peak(o) <= M.CEILING_DBTP, f"{M.true_peak(o):.2f}"))
    loss = M.integrated(np.stack([o.mean(axis=0)] * 2)) - M.integrated(o)
    results.append(check("a mono sum loses no more than 1.5 LU", loss >= -1.5, f"{loss:.2f} LU"))
    results.append(check("same shape out as in", out.shape == wide.shape and out.dtype == np.float32, str(out.shape)))
    again, _ = M.master(wide, peak=None, words="energetic upbeat electronic pop, instrumental", chain="produced")
    results.append(check("deterministic", np.array_equal(again, out), "two runs identical"))
    results.append(check("30 s of music finishes in under 3 s", took < 3.0, f"{took:.2f} s"))
    plain, pd = M.master(wide, peak=None, chain=False)
    results.append(check("the chain can be left out (today's master alone)", "style" not in pd and "style" in done, ""))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
