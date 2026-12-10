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
import produce as P  # noqa: E402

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


def planned_hit(seconds=30.0, cue=16.0, bpm=120.0, seed=5, parts=False):
    """A build and a hit on a plan's line: noise and a kick, the hit 5 dB
    over the 4 bars before it, its kicks peaky (generated music's hits)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    body = rng.standard_normal((2, n)) * 0.05
    kick = np.zeros(n)
    for b in np.arange(0, seconds, 60.0 / bpm):
        i = int(b * SR)
        k = min(n - i, int(0.12 * SR))
        kick[i:i + k] += np.sin(2 * np.pi * 55 * np.arange(k) / SR) * np.exp(-np.arange(k) / (0.03 * SR))
    level = np.where(t < cue, 10 ** (-5 / 20), 1.0)
    y = (body + 0.5 * kick[None, :]) * level[None, :]
    plan = [{"kind": "build", "start": 0.0, "end": cue, "tempo": bpm},
            {"kind": "hit", "start": cue, "end": seconds - 3.0},
            {"kind": "end", "start": seconds - 3.0, "end": seconds}]
    scale = 0.9 / np.abs(y).max()
    out = (y * scale).T.astype(np.float32)
    if not parts:
        return out, plan
    # Its parts as the separation answers them (samples, channels), adding
    # back to the take: the kick on the drums, the rest on the chords.
    drums = np.stack([0.5 * kick * level * scale] * 2).T
    return out, plan, {"drums": drums, "chords": out.astype(np.float64) - drums}


def main():
    results = []
    general = M.target_of("general")
    # The four stage master (every take since 2026-12-02).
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
    results.append(check("four stages by default", done.get("chain") == "four" and done["style"] == "general", ""))
    # On the genre's loudness, or short of it only where going further
    # would take the range under its keep (RANGE_KEEP): this made-up take's
    # build sits 16 dB under its drop.
    # Without the keep it lands, and squeezes the range under it.
    keep_was = M.RANGE_KEEP
    M.RANGE_KEEP = 0.0
    loose, ld = M.master(y, peak=40.0)
    M.RANGE_KEEP = keep_was
    lra_loose = M.lra_of(M._steps(loose.T.astype(np.float64)))
    kept_range = (done["rangeBound"] and done["lra"] >= done["rangeFloor"] - 0.1
                  and abs(ld["lufs"] - general["lufs"]) <= 0.2 and lra_loose < done["rangeFloor"])
    results.append(check("loudness lands on the genre's, or stops short only to keep the range",
                         abs(lufs - general["lufs"]) <= 0.2 or (lufs < general["lufs"] and kept_range),
                         f"{lufs:.2f} LUFS, wanted {general['lufs']}, range {done.get('lra')} (keep {done.get('rangeFloor')}); "
                         f"without the keep {ld['lufs']} LUFS at {lra_loose:.1f} LU"))
    results.append(check("true peak at or under -1 dBTP", tp <= M.CEILING_DBTP, f"{tp:.2f} dBTP"))
    results.append(check("the drop still rises 3 dB or more", r >= 3.0, f"{r:.1f} dB"))
    results.append(check("a dull track gets air back", bands_out["air"] - bands_in["air"] >= 3.0,
                         f"air {bands_in['air']:.1f} -> {bands_out['air']:.1f} dB"))
    results.append(check("a minute of music masters in under 4 s", took < 4.0, f"{took:.2f} s"))
    results.append(check("same shape out as in", out.shape == y.shape and out.dtype == np.float32, str(out.shape)))
    again, _ = M.master(y, peak=40.0)
    results.append(check("deterministic", np.array_equal(again, out), "two runs identical"))
    w = M.width_levels(x)
    results.append(check("the lows are mono", w["low"] <= -20.0, f"side/mid under 120 Hz {w['low']:.1f} dB"))
    # Different levels in, one level out.
    levels = []
    for k, gain in enumerate((0.1, 1.0, 0.3)):
        z = made_up(30.0, 20.0, later_louder=False, dull=bool(k % 2), seed=k) * gain
        o, _ = M.master(z, peak=20.0)
        levels.append(M.integrated(o.T.astype(np.float64)))
    results.append(check("tracks at any level land within 1 LU of each other", max(levels) - min(levels) <= 1.0,
                         " ".join(f"{v:.2f}" for v in levels)))
    # Each genre's own loudness: a loud one and a quiet one land on theirs.
    flat = made_up(30.0, 20.0, later_louder=False, seed=7)
    for words, style in (("energetic upbeat", "energetic"), ("dance house", "dance")):
        o, d = M.master(flat, peak=None, words=words)
        got = M.integrated(o.T.astype(np.float64))
        want = M.target_of(style)["lufs"]
        kept_range = d["rangeBound"] and d["lra"] >= d["rangeFloor"] - 0.1
        results.append(check(f"{style} lands on its references' loudness, or short only to keep the range",
                             abs(got - want) <= 0.2 or (got < want and kept_range),
                             f"{d['lufs']} wanted {want}, range {d.get('lra')} (keep {d.get('rangeFloor')})"))
    # EQ: all the way to the genre's balance on the bands it plays.
    # A take a few dB off the genre's balance in every band, either way.
    rng = np.random.default_rng(11)
    n = 30 * SR
    X = np.fft.rfft(rng.standard_normal((2, n)), axis=1)
    fr = np.fft.rfftfreq(n, 1 / SR)
    off = dict(zip(P.CURVES["drum-and-bass"], (4.0, -3.0, 5.0, -4.0, 6.0, -5.0)))
    g = np.zeros_like(fr)
    for name, lo, hi in M.BANDS:
        m = (fr >= lo) & (fr < hi)
        share = 10 ** ((P.CURVES["drum-and-bass"][name] + off[name]) / 10)
        g[m] = math.sqrt(share / max(m.sum(), 1))
    tilted = np.fft.irfft(X * g[None, :], n=n, axis=1)
    tilted = (tilted / np.abs(tilted).max() * 0.5).T.astype(np.float32)
    o, d = M.master(tilted, peak=None, words="drum and bass")
    got = M.band_levels(o.T.astype(np.float64))
    curve = P.CURVES["drum-and-bass"]
    played = [b for b in curve if got[b] > curve[b] - M.ABSENT_DB]
    scale = 10 * math.log10(sum(10 ** (got[b] / 10) for b in played) / sum(10 ** (curve[b] / 10) for b in played))
    worst = max(abs(got[b] - curve[b] - scale) for b in played)
    results.append(check("the EQ lands every band it plays within 2 dB of the genre's", worst <= 2.0, f"{worst:.1f} dB"))
    # Width per band: the side brought to the asked width.
    rng = np.random.default_rng(3)
    wide = np.stack([rng.standard_normal(30 * SR), rng.standard_normal(30 * SR)]) * 0.1
    nfft = M._nfft(wide.shape[1])
    want = {"lowMid": -8.0, "mid": -4.0, "high": -2.0, "air": -6.0}
    wo, _ = M.width_to(wide, M._freqs(nfft), nfft, want)
    wl = M.width_levels(wo)
    off = max(abs(wl[b] - want[b]) for b in want)
    results.append(check("width lands each band within 0.5 dB of the asked", off <= 0.5 and wl["low"] <= -20.0,
                         " ".join(f"{b} {wl[b]:.1f}" for b in wl)))
    # The compressor: set from the gap, never past what the balance allows.
    loud = made_up(30.0, 20.0, later_louder=False, seed=9).T.astype(np.float64)
    c = M.compressor_for(loud, -8.0)
    cq = M.compressor_for(loud, -20.0)
    results.append(check("a loud genre asks the compressor for more than a quiet one",
                         c["ratio"] > 1.0 and cq["ratio"] == 1.0, f"{c} / {cq}"))
    _, ld = M.master(loud.T.astype(np.float32), peak=None, words="epic trailer")
    results.append(check("the compressor moves the EQ's balance no more than 0.9 dB",
                         ld["compressor"]["ratio"] > 1.0 and ld["compressor"]["eqMoved"] <= M.TONE_MOST + 0.1,
                         str(ld["compressor"])))
    # A planned hit is never flattened: the limiter stops short instead.
    hy, plan = planned_hit()
    o, d = M.master(hy, plan=plan, words="energetic upbeat")
    print("planned:", d.get("rises"), d.get("short"), d.get("shortUnshaped"))
    before, into, after = d["rises"]["hit"]
    results.append(check("a planned hit keeps its rise within 1 LU over the limiter", after >= into - M.RISE_KEEP - 0.1,
                         f"{d['rises']}, {d['short']} LU short"))
    # The four stages and the limiter alone, as the rungs below start from.
    _, d = M.master_four(hy.T.astype(np.float64), M._freqs(M._nfft(hy.shape[0])), M._nfft(hy.shape[0]),
                         "energetic", None, plan)
    # Short of the genre's loudness, the limiter's clipper is tried first,
    # then the stems' peaks are shaped before the sum (stems are asked for
    # only then), as far as its punch allows: nearer the genre's level, the
    # planned rise still kept within 1 LU.
    hy, plan, parts = planned_hit(parts=True)
    asked = []

    def split_once(take):
        asked.append(take.shape)
        return parts

    o2, d2 = M.master(hy, plan=plan, words="energetic upbeat", parts=split_once)
    print("shaped:", d2.get("rises"), d2.get("short"), d2.get("peaksShaped"), d2.get("shapeTried"))
    tried = d2.get("shapeTried") or []
    results.append(check("a short take comes nearer its genre's loudness, the stems asked for at most once",
                         d["short"] > M.SHAPE_SHORT and d2["short"] <= d["short"] - 0.5 and d2.get("peaksShaped")
                         and len(asked) <= 1 and all(a == hy.shape for a in asked),
                         f"{d['short']} -> {d2['short']} LU short, {d2.get('peaksShaped')}"))
    # The gentlest rung first: the clipper alone, on the master, before any
    # stem is shaped; the stems are asked for only once the clipper alone
    # has fallen short.
    first_stems = next((i for i, r in enumerate(tried) if r["caps"]), len(tried))
    results.append(check("the clipper alone is tried before any stem is shaped, the stems split only after",
                         all(not r["caps"] for r in tried[:first_stems]) and first_stems >= 1
                         and (bool(asked) == (first_stems < len(tried))),
                         str([(r["caps"], r["clip"], r["short"]) for r in tried])))
    # The stem rungs on their own still bring it nearer, the stems split once.
    ladder = M.SHAPE_RUNGS
    M.SHAPE_RUNGS = tuple(r for r in ladder if r[0])
    asked.clear()
    try:
        _, d5 = M.master(hy, plan=plan, words="energetic upbeat", parts=split_once)
    finally:
        M.SHAPE_RUNGS = ladder
    results.append(check("stems shaped before the sum bring it nearer too, split once",
                         d5["short"] <= d["short"] - 0.5 and (d5.get("peaksShaped") or {}).get("caps")
                         and len(asked) == 1 and asked[0] == hy.shape
                         and d5["rises"]["hit"][2] >= d["rises"]["hit"][1] - M.RISE_KEEP - 0.1,
                         f"{d['short']} -> {d5['short']} LU short, {d5.get('peaksShaped')}"))
    # A rung never brings a lurch the take's own master did not have.
    kept = [r for r in tried if r["kept"]]
    results.append(check("the kept rung lurches no more than the take's own master",
                         len(kept) == 1 and "lurches" in kept[0]
                         and kept[0]["lurches"] <= d2.get("lurchesUnshaped", -1),
                         str([(r["clip"], r.get("lurches")) for r in tried]) + f" own {d2.get('lurchesUnshaped')}"))
    # A rung never takes a hit that met the shape's bar under it.
    import shape as S
    results.append(check("the rungs keep a hit at the shape's bar (the same number)", M.HIT_KEEP == S.HIT_DB,
                         f"{M.HIT_KEEP} / {S.HIT_DB}"))
    # Without stems at all (a mono take, a preview asked for none), the
    # clipper still brings a short take nearer.
    o4, d4 = M.master(hy, plan=plan, words="energetic upbeat", parts=None)
    results.append(check("a short take with no stems is still brought nearer by the clipper",
                         d4["short"] < d["short"] - 0.3 and d4.get("peaksShaped", {}).get("caps") == {}
                         and d4["rises"]["hit"][2] >= d["rises"]["hit"][1] - M.RISE_KEEP - 0.1,
                         f"{d['short']} -> {d4['short']} LU short, {d4.get('peaksShaped')}"))
    results.append(check("and the planned hit keeps its rise within 1 LU of the take's",
                         d2["rises"]["hit"][2] >= d["rises"]["hit"][1] - M.RISE_KEEP - 0.1, str(d2["rises"])))
    results.append(check("and its punch stays inside its references' bar",
                         d2["punch"] >= min(d["punch"], M.target_of("energetic")["micro"] - M.PUNCH_KEEP) - 0.05,
                         f"{d['punch']} -> {d2['punch']} dB"))
    # A take already at its loudness is never split.
    asked.clear()
    _, d3 = M.master(flat, peak=None, words="dance house", parts=split_once)
    results.append(check("a take at its genre's loudness is mastered without asking for its stems",
                         not asked and not d3.get("peaksShaped"), str(d3.get("short"))))
    # The shaping itself: a held note under its knee is left as it was, a
    # drum hit's spike over it comes down.
    tt = np.arange(4 * SR) / SR
    held_note = np.stack([np.sin(2 * np.pi * 220 * tt)] * 2) * 0.3
    clicks = held_note * 0.1
    for b in np.arange(0.25, 4.0, 0.5):
        i = int(b * SR)
        clicks[:, i:i + 40] += 0.9
    # The clipper: the peaks come down by what is asked, 4x oversampled,
    # and what sits under its knee does not move at all.
    clipped = M.clip_peaks(clicks, 4.5)
    tp_in, tp_out = M.true_peak(clicks), M.true_peak(clipped)
    between = np.ones(clicks.shape[1], dtype=bool)
    for b in np.arange(0.25, 4.0, 0.5):
        i = int(b * SR)
        between[max(0, i - 2048):i + 2048] = False
    results.append(check("the clipper takes the true peak down by what is asked and leaves the rest alone",
                         4.5 - 1.2 <= tp_in - tp_out <= 4.5 + 0.1 and np.abs(clipped - clicks)[:, between].max() < 1e-3
                         and clipped.shape == clicks.shape,
                         f"{tp_in:.1f} -> {tp_out:.1f} dBTP, between moved {np.abs(clipped - clicks)[:, between].max():.5f}"))
    kept_note = M.shape_peaks(held_note, 6.5)
    tamed = M.shape_peaks(clicks, 6.5)
    results.append(check("shaping leaves a held note alone and takes a drum spike down",
                         np.abs(kept_note - held_note).max() < 1e-3
                         and np.abs(tamed).max() < 0.5 * np.abs(clicks).max() and tamed.shape == clicks.shape,
                         f"note moved {np.abs(kept_note - held_note).max():.5f}, spike {np.abs(clicks).max():.2f} -> {np.abs(tamed).max():.2f}"))
    # A steady request (no build, the Ambient genre) with a swell of the
    # model's own: levelled toward its references' range.
    calm = made_up(20.0, 30.0, later_louder=False, seed=4).astype(np.float64)
    tt = np.arange(calm.shape[0]) / SR
    calm *= np.where((tt > 7.0) & (tt < 10.0), 10 ** (-6 / 20), 1.0)[:, None]
    calm = calm.astype(np.float32)

    def spread(audio):
        st = M.short_term(audio.T.astype(np.float64), 3.0)
        body = st[50:len(st) - 20]
        return float(np.abs(body - np.median(body)).max())

    plain, _ = M.master(calm, peak=None, words="ambient")
    held, hd = M.master(calm, peak=None, steady=True, words="ambient")
    results.append(check("a steady request is levelled (and only it)",
                         spread(held) < spread(plain) and hd["compressor"]["block"] == M.STEADY_BLOCK,
                         f"{spread(plain):.1f} -> {spread(held):.1f} dB, {hd['compressor']}"))
    # The range keep (2026-12-10, music-sounds-crisp-and-open-our-processing-
    # stops): a quiet, dynamic take asked for a loud genre keeps at least
    # RANGE_KEEP of the loudness range it came in with, the limiter stopping
    # short of the genre's loudness rather than flattening it (a minimal
    # piano take went from 7.8 to 5.1 LU on seed 11), and it is never made
    # louder than its genre's references.
    dyn = made_up(30.0, 30.0, later_louder=False, dull=False, seed=9).astype(np.float64)
    tt = np.arange(dyn.shape[0]) / SR
    # Phrases that swell and fall 12 dB every 6 s, with sharp attacks.
    dyn *= (10 ** ((-12 * (0.5 + 0.5 * np.cos(2 * np.pi * tt / 6.0))) / 20))[:, None]
    dyn = (dyn / np.abs(dyn).max() * 0.3).astype(np.float32)
    lra_in = M.lra_of(M._steps(dyn.T.astype(np.float64)))
    for words, kw in (("minimal solo piano, calm", {"steady": True}), ("epic modern hybrid trailer", {})):
        got, gd = M.master(dyn, peak=None, words=words, **kw)
        lra_out = M.lra_of(M._steps(got.T.astype(np.float64)))
        results.append(check(f"{words.split(',')[0]}: the master keeps {M.RANGE_KEEP:.0%} of the take's loudness range",
                             lra_out >= M.RANGE_KEEP * lra_in - 0.1,
                             f"{lra_in:.1f} -> {lra_out:.1f} LU, {gd['lufs']} LUFS against {gd['target']}"))
        results.append(check(f"{words.split(',')[0]}: and is never louder than its genre's references",
                             gd["lufs"] <= gd["target"] + 0.2, f"{gd['lufs']} against {gd['target']}"))
    # The masters before it stay reachable, for the Listen page's pairs.
    _, od = M.master(y, peak=40.0, chain=False)
    results.append(check("the master before the chain still lands on -14 LUFS", abs(od["lufs"] - M.TARGET_LUFS) <= 0.2,
                         str(od["lufs"])))
    if not all(results):
        sys.exit(1)
    print("all", len(results), "checks pass")


if __name__ == "__main__":
    main()
