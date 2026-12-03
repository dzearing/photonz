"""How finished a track sounds, beside the production music of its genre: the
measures the production chain (Scripts/music-model/produce.py) is judged by.

    <music tools python> Scripts/music-score/production.py refs
        measures the 26 sizzle reference cues (kept in
        ~/Library/Caches/photonz-music-quality/refs-sizzle, never in git) and
        writes production-refs.json beside this file: each genre's median
        tonal balance and the references' range of every other measure.
    <music tools python> Scripts/music-score/production.py master <raw set> <out>
        masters a set made by make-set.py --raw four ways, the way the app
        would (plan, peak, steady from its made.json): <out>/raw (as made,
        only brought to -14 LUFS so it can be heard beside the others),
        <out>/today (master.py without the chain), <out>/chain (the produced
        chain, 2026-11-30 to 12-02) and <out>/four (the four stage master
        matched to the genre's references), and times each.
    <music tools python> Scripts/music-score/production.py bars <raw set> <folder> [<folder> ...] [--json out.json]
        reads the bars every take already meets (one song, a real ending,
        never muffled, never lurching, the plan's shape, on the phrase) on
        each folder's version of the raw set's takes.
    <music tools python> Scripts/music-score/production.py compare <folder> [<folder> ...] [--json out.json]
        measures every take in each folder (named by genre, as make-set.py
        names them) against its genre's references and prints, per genre,
        every measure and whether it is inside the bar.

Pure numpy, so it runs in the music tools' own Python.

The measures, per track:
* bands: each band's share of the whole (dB), as master.py and score.py read
  it; the bar is every band within 2 dB of the genre's reference median.
* crest: peak over RMS (dB), as score.py reads it.
* micro: the punch inside a second, the median over 1 s windows of the
  loudest 10 ms against that second's mean (dB): squashed music reads low.
* lra: the quiet to loud range over the whole track (EBU Tech 3342, LU).
* air: the share above 8 kHz (the air band, dB).
* topFlat: how noise-like the top octave (8 to 16 kHz) is, frame by frame
  (spectral flatness, the median over the track's loud frames). A metallic
  top, a few whistling partials instead of a spread of energy, reads low.
* topCorr: how much left and right agree above 8 kHz (correlation). A
  phasey, swirling top reads low or negative.
* monoLoss: how much quieter the mono sum is (LU).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import sys
import time
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import master  # noqa: E402

SR = 44_100
REFS = os.path.expanduser("~/Library/Caches/photonz-music-quality/refs-sizzle")
REF_JSON = os.path.join(HERE, "production-refs.json")
BAND_BAR = 2.0
MONO_BAR = -1.5


def load(path: str) -> np.ndarray:
    """(2, samples) float32."""
    with wave.open(path) as w:
        raw = w.readframes(w.getnframes())
        ch, width = w.getnchannels(), w.getsampwidth()
    if width == 2:
        y = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768
    elif width == 4:
        y = np.frombuffer(raw, dtype="<i4").astype(np.float32) / 2 ** 31
    else:
        raise ValueError(f"{path}: {width * 8} bit audio")
    y = y.reshape(-1, ch).T
    return np.stack([y[0], y[0]]) if ch == 1 else y[:2]


def _db(x: float) -> float:
    return 10 * math.log10(max(x, 1e-20))


def _top_stats(y: np.ndarray) -> tuple[float, float]:
    """Top octave flatness and left-right correlation, over the loud frames,
    in chunks so a four minute cue stays small."""
    nfft, hop = 2048, 1024
    f = np.fft.rfftfreq(nfft, 1.0 / SR)
    top = (f >= 8000) & (f < 16000)
    win = np.hanning(nfft).astype(np.float32)
    n = y.shape[1]
    starts = np.arange(0, max(1, n - nfft), hop)
    flat, energy, cross, el, er = [], [], [], [], []
    for a in range(0, len(starts), 2048):
        idx = starts[a:a + 2048]
        L = np.fft.rfft(np.stack([y[0, s:s + nfft] for s in idx]) * win, axis=1)[:, top]
        R = np.fft.rfft(np.stack([y[1, s:s + nfft] for s in idx]) * win, axis=1)[:, top]
        M = np.abs((L + R) / 2) ** 2 + 1e-14
        flat.append(np.exp(np.log(M).mean(axis=1)) / M.mean(axis=1))
        energy.append(M.sum(axis=1))
        cross.append((L * np.conj(R)).real.sum(axis=1))
        el.append((np.abs(L) ** 2).sum(axis=1))
        er.append((np.abs(R) ** 2).sum(axis=1))
    flat, energy = np.concatenate(flat), np.concatenate(energy)
    cross, el, er = np.concatenate(cross), np.concatenate(el), np.concatenate(er)
    loud = energy >= np.percentile(energy, 50)
    corr = float(cross[loud].sum() / math.sqrt(max(el[loud].sum() * er[loud].sum(), 1e-20)))
    return float(np.median(flat[loud])), corr


def _micro(y: np.ndarray) -> float:
    mono = y.mean(axis=0).astype(np.float64)
    b = int(0.01 * SR)
    nb = len(mono) // b
    p = (mono[: nb * b].reshape(nb, b) ** 2).mean(axis=1)
    per = 100
    ns = nb // per
    if ns == 0:
        return 0.0
    p = p[: ns * per].reshape(ns, per)
    mean = p.mean(axis=1)
    keep = mean > mean.max() * 10 ** (-30 / 10)
    v = 10 * np.log10(np.maximum(p.max(axis=1), 1e-20) / np.maximum(mean, 1e-20))
    return float(np.median(v[keep])) if keep.any() else 0.0


def _lra(y: np.ndarray) -> float:
    st = master.short_term(y.astype(np.float64), 3.0)
    s = st[st > -70]
    if len(s) < 2:
        return 0.0
    rel = 10 * np.log10(np.mean(10 ** (s / 10))) - 20
    s = s[s > rel]
    return float(np.percentile(s, 95) - np.percentile(s, 10)) if len(s) > 1 else 0.0


def measure(y: np.ndarray) -> dict:
    y = y.astype(np.float32)
    x = y.astype(np.float64)
    mono = x.mean(axis=0)
    rms = math.sqrt(float((mono ** 2).mean()))
    crest = 20 * math.log10(max(float(np.abs(x).max()), 1e-9) / max(rms, 1e-9))
    bands = {k: round(v, 1) for k, v in master.band_levels(x).items()}
    flat, corr = _top_stats(y)
    full = master.integrated(x)
    mid = (x[0] + x[1]) / 2
    mono_l = master.integrated(np.stack([mid, mid]))
    return {"bands": bands, "crest": round(crest, 1), "micro": round(_micro(x), 1), "lra": round(_lra(x), 1),
            "air": bands["air"], "topFlat": round(flat, 3), "topCorr": round(corr, 2),
            "monoLoss": round(mono_l - full, 1), "lufs": round(full, 1),
            "seconds": round(y.shape[1] / SR, 1)}


# ---------------------------------------------------------------- the references

def refs() -> dict:
    ref = json.load(open(os.path.join(HERE, "reference.json")))
    genre_of = {s["youtube"]: s["genre"] for s in ref["sources"]}
    # Tonal balance per genre from score.py's own measures (each cue whole
    # and cut to 15, 30 and 60 s: eight per genre).
    bands: dict[str, list[dict]] = {}
    for m in ref["measured"]:
        g = genre_of.get(re.sub(r"-(15|30|60)s$", "", m["file"][:-4]))
        if g:
            bands.setdefault(g, []).append(m["bands"])
    per = {}
    for name in sorted(os.listdir(REFS)):
        if not name.endswith(".wav"):
            continue
        g = genre_of.get(name[:-4])
        if g is None:
            continue
        t0 = time.time()
        m = measure(load(os.path.join(REFS, name)))
        m["genre"] = g
        per[name] = m
        print(f"{name} {g:15s} {time.time() - t0:5.1f}s {json.dumps({k: v for k, v in m.items() if k != 'bands'})}", flush=True)
    keys = ("crest", "micro", "lra", "air", "topFlat", "topCorr", "monoLoss")
    out = {"made": "Scripts/music-score/production.py refs, " + time.strftime("%Y-%m-%d"),
           "range": {k: [min(m[k] for m in per.values()), max(m[k] for m in per.values())] for k in keys},
           "median": {k: float(np.median([m[k] for m in per.values()])) for k in keys},
           "genres": {}, "tracks": per}
    for g in sorted(set(genre_of.values())):
        mine = [m for m in per.values() if m["genre"] == g]
        out["genres"][g] = {
            "bands": {b: round(float(np.median([x[b] for x in bands.get(g, [])])), 1) for b in master.CURVE},
            **{k: [min(m[k] for m in mine), max(m[k] for m in mine)] for k in keys}}
    json.dump(out, open(REF_JSON, "w"), indent=1)
    return out


# ---------------------------------------------------------------- judging

def genre_of(name: str, ref: dict) -> str | None:
    base = name[:-4] if name.endswith(".wav") else name
    for g in sorted(ref["genres"], key=len, reverse=True):
        if base == g or base.startswith(g + "-"):
            return g
    return None


def judge(m: dict, g: str, ref: dict) -> dict:
    """Each bar, met or not, with the number it is read from."""
    rg = ref["genres"][g]
    # Each band's median share over a genre's cues does not add up to the
    # whole (ambient's come to 70 per cent), so the reference is read as the
    # balance it describes: shares scaled to add up over the bands the take
    # plays at all (the same target the chain's EQ works to).
    curve = rg["bands"]
    played = [b for b in master.CURVE if m["bands"][b] >= curve[b] - master.ABSENT_DB]
    rest = sum(10 ** (m["bands"][b] / 10) for b in master.CURVE if b not in played)
    scale = 10 * math.log10(max(1.0 - rest, 1e-9) / sum(10 ** (curve[b] / 10) for b in played)) if played else 0.0
    off = {b: round(m["bands"][b] - curve[b] - (scale if b in played else 0.0), 1) for b in master.CURVE}
    rng = ref["range"]
    return {
        "bandsOff": off,
        "tonal": max(abs(v) for v in off.values()) <= BAND_BAR,
        # The bands it plays at all (no more than 25 dB under the reference):
        # an EQ can only lift what is there.
        "tonalPlayed": max(abs(v) for v in off.values() if v > -master.ABSENT_DB) <= BAND_BAR,
        "crest": rng["crest"][0] <= m["crest"] <= rng["crest"][1],
        "micro": rng["micro"][0] <= m["micro"] <= rng["micro"][1],
        "air": rng["air"][0] <= m["air"] <= rng["air"][1],
        "topFlat": rng["topFlat"][0] <= m["topFlat"] <= rng["topFlat"][1],
        "topCorr": m["topCorr"] >= rng["topCorr"][0],
        "mono": m["monoLoss"] >= MONO_BAR,
    }


def compare(folders: list[str], out: str | None) -> dict:
    ref = json.load(open(REF_JSON))
    res: dict = {}
    for folder in folders:
        tag = os.path.basename(os.path.normpath(folder))
        for name in sorted(os.listdir(folder)):
            g = genre_of(name, ref) if name.endswith(".wav") else None
            if g is None:
                continue
            m = measure(load(os.path.join(folder, name)))
            m["judge"] = judge(m, g, ref)
            res.setdefault(name[:-4], {})[tag] = m
    rng = ref["range"]
    print(f"references: crest {rng['crest']} micro {rng['micro']} air {rng['air']} topFlat >= {rng['topFlat'][0]} "
          f"topFlat <= {rng['topFlat'][1]} topCorr >= {rng['topCorr'][0]} mono >= {MONO_BAR}")
    for take, by in res.items():
        g = genre_of(take + ".wav", ref)
        rb = ref["genres"][g]["bands"]
        print(f"\n{take}  (ref bands {' '.join(f'{b} {v:+.1f}' for b, v in rb.items())})")
        for tag, m in by.items():
            j = m["judge"]
            off = " ".join(f"{v:+.1f}" for v in j["bandsOff"].values())
            bars = [k for k in ("tonal", "crest", "micro", "air", "topFlat", "topCorr", "mono") if not j[k]]
            print(f"  {tag:10s} off [{off}] crest {m['crest']:5.1f} micro {m['micro']:4.1f} lra {m['lra']:4.1f} "
                  f"air {m['air']:6.1f} flat {m['topFlat']:.3f} corr {m['topCorr']:5.2f} mono {m['monoLoss']:5.1f}"
                  f"  {'all bars' if not bars else 'misses ' + ','.join(bars)}")
    tags = sorted({t for by in res.values() for t in by})
    print()
    for tag in tags:
        ms = [by[tag] for by in res.values() if tag in by]
        n = len(ms)
        counts = {k: sum(1 for m in ms if m["judge"][k]) for k in ("tonal", "tonalPlayed", "crest", "micro", "air", "topFlat", "topCorr", "mono")}
        worst = np.median([max(abs(v) for v in m["judge"]["bandsOff"].values()) for m in ms])
        print(f"{tag:10s} {n} takes, median worst band off {worst:.1f} dB, inside the bar: "
              + ", ".join(f"{k} {v}/{n}" for k, v in counts.items()))
    if out:
        json.dump(res, open(out, "w"), indent=1)
    return res


# ---------------------------------------------------------------- mastering a raw set three ways

def master_set(src: str, dst: str) -> None:
    import compose
    import produce
    made = {t["id"]: t for t in json.load(open(os.path.join(src, "made.json")))}
    prompts = {p["id"]: p for p in json.load(open(os.path.join(HERE, "prompts.json")))}
    for tag in ("raw", "today", "chain", "four"):
        os.makedirs(os.path.join(dst, tag), exist_ok=True)
    timing = {}
    for take_id, t in made.items():
        path = os.path.join(src, f"{take_id}.wav")
        if not os.path.exists(path):
            continue
        y = load(path).T.copy()
        plan = t.get("plan") or []
        arranged = bool(plan) and t.get("arranged", True)
        p = prompts.get(take_id, {})
        kw = dict(peak=None if arranged else t.get("peak"), plan=plan if arranged else None,
                  steady=p.get("peak") is None and not plan)
        x = y.T.astype(np.float64)
        raw = x * 10 ** ((master.TARGET_LUFS - master.integrated(x)) / 20)
        raw = master.limit(raw)
        compose.write_wav(os.path.join(dst, "raw", f"{take_id}.wav"), raw.T.astype(np.float32))
        t0 = time.time()
        a, da = master.master(y, chain=False, **kw)
        t1 = time.time()
        b, db = master.master(y, words=p.get("prompt", ""), chain="produced", **kw)
        t2 = time.time()
        c, dc = master.master(y, words=p.get("prompt", ""), chain="four", **kw)
        t3 = time.time()
        compose.write_wav(os.path.join(dst, "today", f"{take_id}.wav"), a)
        compose.write_wav(os.path.join(dst, "chain", f"{take_id}.wav"), b)
        compose.write_wav(os.path.join(dst, "four", f"{take_id}.wav"), c)
        secs = y.shape[0] / SR
        timing[take_id] = {"seconds": round(secs, 1), "today": round(t1 - t0, 2), "chain": round(t2 - t1, 2),
                           "four": round(t3 - t2, 2), "style": produce.style_of(p.get("prompt", "")),
                           "todayDone": da, "chainDone": db, "fourDone": dc}
        print(take_id, json.dumps(timing[take_id]), flush=True)
    json.dump(timing, open(os.path.join(dst, "timing.json"), "w"), indent=1)


# ---------------------------------------------------------------- the bars that already hold

def bars(src: str, folders: list[str], out: str | None) -> dict:
    """The bars every take already meets, read again on each mastered
    version: one song (coherence), a real ending, full band in every second
    and no lurch (shape.clarity), the plan's shape checks (shape.report),
    and nothing arriving or leaving part way through a phrase."""
    import compose
    import shape
    made = {t["id"]: t for t in json.load(open(os.path.join(src, "made.json")))}
    prompts = {p["id"]: p for p in json.load(open(os.path.join(HERE, "prompts.json")))}
    res: dict = {}
    for take_id, t in made.items():
        p = prompts.get(take_id, {})
        plan = t.get("plan") or []
        for folder in folders:
            path = os.path.join(folder, f"{take_id}.wav")
            if not os.path.exists(path):
                continue
            tag = os.path.basename(os.path.normpath(folder))
            y = load(path).T.copy()
            m = compose.measure(y, p["seconds"], p.get("bpm"), t.get("peak"), t["seed"], t["told"], t.get("stretch", 1.0))
            row = {"oneSong": bool(m["coherence"].get("oneSong")), "ending": bool(m["ending"].get("pass"))}
            if plan:
                c = shape.clarity(y, plan, bars=plan[0].get("bars"))
                r = shape.report(y, plan[0].get("tempo") or m["bpm"], sections=plan, bars=plan[0].get("bars"))
                row.update(fullBand=bool(c["checks"].get("fullBand")), noLurch=bool(c["checks"].get("noLurch")),
                           onPhrase=not compose.phrase_strays(y, plan),
                           shape={k: bool(v) for k, v in r["checks"].items()})
            else:
                c = shape.clarity(y, steady=True)
                st = shape.report(y, steady=True)["steady"]
                row.update(fullBand=bool(c["checks"].get("fullBand")), noLurch=bool(c["checks"].get("noLurch")),
                           steady={"fromMedian": st["fromMedian"], "most1sRise": st["most1sRise"]})
            res.setdefault(take_id, {})[tag] = row
        line = "  ".join(f"{tag}: " + " ".join(
            k for k in ("oneSong", "ending", "fullBand", "noLurch", "onPhrase") if row.get(k) is False)
            + (" shape misses " + ",".join(k for k, v in row.get("shape", {}).items() if not v) if row.get("shape") else "")
            for tag, row in res.get(take_id, {}).items())
        print(f"{take_id:15s} {line}", flush=True)
    tags = sorted({tag for by in res.values() for tag in by})
    for tag in tags:
        rows = [by[tag] for by in res.values() if tag in by]
        n = len(rows)
        keys = ("oneSong", "ending", "fullBand", "noLurch", "onPhrase")
        shape_ok = sum(1 for r in rows if r.get("shape") is not None and all(r["shape"].values()))
        shape_n = sum(1 for r in rows if r.get("shape") is not None)
        checks = sum(sum(r["shape"].values()) for r in rows if r.get("shape"))
        print(f"{tag:10s} " + ", ".join(f"{k} {sum(1 for r in rows if r.get(k, True))}/{n}" for k in keys)
              + f", every shape check {shape_ok}/{shape_n}, shape checks met {checks}")
    if out:
        json.dump(res, open(out, "w"), indent=1)
    return res


# ---------------------------------------------------------------- the four numbers a master is matched on

# How near a take must land to its genre's references on each of the four
# numbers the master matches (the mastering-matched-to-the-genre's-references
# task, 2026-12-02): every band it plays within BAND_BAR of the balance; crest
# (at the same ceiling) within CREST_BAR of the references' mean, punch within
# MICRO_BAR and the 3 s loudness range at the take's length within LRA_BAR of
# theirs; every band's width within WIDTH_BAR of theirs (the lows
# mono: side at least LOW_MONO under mid); integrated loudness within LUFS_BAR
# and the true peak within PEAK_BAR under their ceiling, never over it.
CREST_BAR = 1.5
MICRO_BAR = 1.5
LRA_BAR = 2.0
WIDTH_BAR = 2.0
LOW_MONO = -20.0
LUFS_BAR = 0.5
PEAK_BAR = 0.5


def four(y: np.ndarray) -> dict:
    """The four numbers: tonal balance, dynamics, width and loudness."""
    x = y.astype(np.float64)
    # Crest per channel (the peak over both channels' RMS), not of the mono
    # sum as `measure` reads it: summed to mono, a cue with wide lows (the
    # epic references) loses level that a mono low end keeps, and reads up
    # to 2 dB punchier for its width alone.
    rms = math.sqrt(float((x ** 2).mean()))
    crest = 20 * math.log10(max(float(np.abs(x).max()), 1e-9) / max(rms, 1e-9))
    return {"bands": {k: round(v, 1) for k, v in master.band_levels(x).items()},
            "crest": round(crest, 1), "peak": round(20 * math.log10(max(float(np.abs(x).max()), 1e-9)), 1),
            "lra": round(_lra(x), 1), "lraBody": round(_lra(x[:, SR:max(SR + 1, x.shape[1] - 4 * SR)]), 1),
            "micro": round(_micro(x), 1),
            "width": {k: round(v, 1) for k, v in master.width_levels(x).items()},
            "lufs": round(master.integrated(x), 1), "truePeak": round(master.true_peak(x), 1),
            "seconds": round(x.shape[1] / SR, 1)}


def lra_at(x: np.ndarray) -> dict:
    """A cue's loudness range the way a take of 30 or 60 s could have it:
    the median over every 30 (60) s stretch of the cue, 5 s apart. A whole
    four minute cue's range (a long quiet intro, the full arc) is no number
    a 30 s take could or should land on."""
    st = master.short_term(x, 3.0)
    out = {}
    for L in (30, 60):
        vals = []
        for a in range(0, max(1, len(st) - L * 10), 50):
            s = st[a:a + L * 10]
            s = s[s > -70]
            if len(s) < 2:
                continue
            rel = 10 * np.log10(np.mean(10 ** (s / 10))) - 20
            s = s[s > rel]
            if len(s) > 1:
                vals.append(float(np.percentile(s, 95) - np.percentile(s, 10)))
        out[f"lra{L}"] = round(float(np.median(vals)), 1) if vals else 0.0
    return out


def lra_for(t: dict, seconds: float) -> float:
    """The references' range at a take's own length (30 s and 60 s read,
    joined between)."""
    return float(np.interp(seconds, [30.0, 60.0], [t["lra30"], t["lra60"]]))


def refs4() -> dict:
    """The four numbers of every reference cue, and each genre's target: the
    mean of its two cues (the balance is the median production-refs.json
    already holds). Written into production-refs.json under "match"."""
    ref = json.load(open(REF_JSON))
    per = {}
    known = ref.get("match", {}).get("tracks", {})
    for name, m0 in sorted(ref["tracks"].items()):
        t0 = time.time()
        # Measured already (the cue files do not change): read again only
        # with --again.
        m = dict(known[name]) if name in known and "--again" not in sys.argv else four(load(os.path.join(REFS, name)))
        if "lra30" not in m:
            m.update(lra_at(load(os.path.join(REFS, name)).astype(np.float64)))
        m["genre"] = m0["genre"]
        per[name] = m
        print(f"{name} {m['genre']:15s} {time.time() - t0:5.1f}s crest {m['crest']} lra {m['lra']} "
              f"lufs {m['lufs']} tp {m['truePeak']} width {m['width']}", flush=True)
    out = {"made": "Scripts/music-score/production.py refs4, " + time.strftime("%Y-%m-%d"), "genres": {}}
    for g in sorted(ref["genres"]):
        mine = [m for m in per.values() if m["genre"] == g]
        mean = lambda k: round(float(np.mean([m[k] for m in mine])), 1)  # noqa: E731
        out["genres"][g] = {
            "crest": mean("crest"), "peak": mean("peak"), "lra": mean("lra"), "lra30": mean("lra30"), "lra60": mean("lra60"),
            "micro": mean("micro"),
            # Loudness in LU, like every other level here: two cues 9 LU
            # apart (dance) land between them, not at the louder.
            "lufs": mean("lufs"),
            "truePeak": mean("truePeak"),
            "width": {b: round(float(np.mean([m["width"][b] for m in mine])), 1) for b, _, _ in master.WIDTH_BANDS},
            "tracks": sorted(n for n, m in per.items() if m["genre"] == g)}
    out["tracks"] = per
    ref["match"] = out
    json.dump(ref, open(REF_JSON, "w"), indent=1)
    return out


def gap(m: dict, g: str, ref: dict, steady: bool = False) -> dict:
    """How far a take's four numbers are from its genre's references, and
    whether each is inside its bar."""
    t = ref["match"]["genres"][g]
    j = judge({**m, "air": m["bands"]["air"], "micro": m["micro"], "topFlat": 0.1, "topCorr": 1.0, "monoLoss": 0.0},
              g, ref)
    played = {b: v for b, v in j["bandsOff"].items() if v > -master.ABSENT_DB}
    width = {b: round(m["width"][b] - t["width"][b], 1) for b in t["width"] if b != "low"}
    out = {
        "tonal": round(max(abs(v) for v in played.values()), 1),
        # Crest at the same ceiling: the references peak at about 0 dBFS
        # and a master here at -1 dBTP (master.FOUR_CEILING), so at the same
        # loudness every take would read a dB under them for the ceiling
        # alone; that dB is the ceiling's, not the compressor's.
        "crest": round((m["crest"] - m["peak"]) - (t["crest"] - t["peak"]), 1),
        "micro": round(m["micro"] - t["micro"], 1), "lra": round(m["lraBody"] - lra_for(t, m["seconds"]), 1),
        "width": width, "widthWorst": round(max(abs(v) for v in width.values()), 1),
        "low": m["width"]["low"],
        "lufs": round(m["lufs"] - t["lufs"], 1),
        # The references' own true peaks read over 0 dBTP as decoded from a
        # stream; the ceiling a master is held to is theirs or -1 dBTP,
        # whichever is lower (master.FOUR_CEILING).
        "truePeak": round(m["truePeak"] - min(t["truePeak"], master.CEILING_DBTP), 1)}
    out["inside"] = {
        "eq": out["tonal"] <= BAND_BAR,
        # The range (on the take's body: its first second and its ring-out
        # left out, as a stretch from inside a cue has neither): never
        # flatter than the references over the same length.
        # More is the take's own plan (an open, a build and a hit in 30 s,
        # where a 30 s stretch of a four minute cue rarely holds all three);
        # a take with no plan and no peak (asked to stay even) is held to
        # theirs both ways.
        "dynamics": abs(out["crest"]) <= CREST_BAR and abs(out["micro"]) <= MICRO_BAR and (-LRA_BAR <= out["lra"] <= (LRA_BAR if steady else 99.0)),
        "width": out["widthWorst"] <= WIDTH_BAR and m["width"]["low"] <= LOW_MONO,
        "loudness": abs(out["lufs"]) <= LUFS_BAR and -PEAK_BAR <= out["truePeak"] <= 0.05}
    return out


def match(folders: list[str], out: str | None, made: str | None = None) -> dict:
    ref = json.load(open(REF_JSON))
    res: dict = {}
    # Which takes were asked to stay even (no plan, no peak), from the set's
    # made.json when there is one.
    steady = set()
    if made and os.path.exists(made):
        steady = {t["id"] for t in json.load(open(made)) if not t.get("plan") and t.get("peak") is None}
    for folder in folders:
        tag = os.path.basename(os.path.normpath(folder))
        for name in sorted(os.listdir(folder)):
            g = genre_of(name, ref) if name.endswith(".wav") else None
            if g is None:
                continue
            m = four(load(os.path.join(folder, name)))
            m["gap"] = gap(m, g, ref, steady=name[:-4] in steady)
            res.setdefault(name[:-4], {})[tag] = m
    for take, by in res.items():
        g = genre_of(take + ".wav", ref)
        t = ref["match"]["genres"][g]
        print(f"\n{take}  (refs crest {t['crest']} lra {lra_for(t, next(iter(by.values()))['seconds']):.1f} lufs {t['lufs']} tp {t['truePeak']} "
              f"width {' '.join(f'{b} {v:+.1f}' for b, v in t['width'].items())})")
        for tag, m in by.items():
            d = m["gap"]
            miss = [k for k, v in d["inside"].items() if not v]
            print(f"  {tag:10s} eq {d['tonal']:4.1f}  crest {d['crest']:+5.1f} punch {d['micro']:+5.1f} lra {d['lra']:+5.1f}  width "
                  f"{' '.join(f'{v:+.1f}' for v in d['width'].values())} low {d['low']:6.1f}  lufs {d['lufs']:+5.1f} "
                  f"tp {d['truePeak']:+5.1f}  {'all four' if not miss else 'misses ' + ','.join(miss)}")
    tags = sorted({t for by in res.values() for t in by})
    print()
    for tag in tags:
        ms = [by[tag] for by in res.values() if tag in by]
        n = len(ms)
        print(f"{tag:10s} {n} takes, inside: " + ", ".join(
            f"{k} {sum(1 for m in ms if m['gap']['inside'][k])}/{n}" for k in ("eq", "dynamics", "width", "loudness"))
            + f", all four {sum(1 for m in ms if all(m['gap']['inside'].values()))}/{n}")
    if out:
        json.dump(res, open(out, "w"), indent=1)
    return res


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["refs", "refs4", "compare", "match", "master", "bars"])
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--json")
    ap.add_argument("--again", action="store_true", help="refs4: measure the cues again")
    ap.add_argument("--made", help="match: the set's made.json (which takes are steady)")
    a = ap.parse_args()
    if a.what == "refs":
        refs()
    elif a.what == "refs4":
        refs4()
    elif a.what == "compare":
        compare(a.paths, a.json)
    elif a.what == "match":
        match(a.paths, a.json, a.made)
    elif a.what == "bars":
        bars(a.paths[0], a.paths[1:], a.json)
    else:
        master_set(a.paths[0], a.paths[1])


if __name__ == "__main__":
    main()
