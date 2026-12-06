"""The Genre menu in depth: every entry's words, kind and mastering numbers,
measured from its own reference cues (the music-and-sound-in-depth task,
2026-12-03).

    <music tools python> Scripts/music-score/depth.py catalog <catalog.json>
        merges the app's catalog (MusicCatalogTests writes it with
        PHOTONZ_WRITE_MUSIC_CATALOG=<file>) into Scripts/music-model/styles.json:
        each entry's name, family, kind, energy, tempo and words.
    <music tools python> Scripts/music-score/depth.py refs [--again]
        measures the reference cues in ~/Library/Caches/photonz-music-quality/refs-depth
        (named <entry id>--<source id>.wav, fetched by a search at measure
        time and never committed; list.tsv beside them names each) and writes
        each entry's tonal balance (the median of each cue whole and cut to 15,
        30 and 60 s) and the four numbers a master is matched on (the mean of its
        cues: loudness, crest, punch, the 3 s loudness range at 30 and 60 s and
        each band's width) into styles.json. The sizzle set keeps the numbers
        produce.py already holds for it (production-refs.json). The quiet
        target ("calm", for words of a person's own that ask for something
        quiet) is the median of every low energy entry's.
    <music tools python> Scripts/music-score/depth.py make <out folder> [--only id,id] [--takes N] [--seconds S]
        makes one take of every entry (the best of N, 2 by default) the way the
        app does from its menu: its words, its tempo, no peak for one that does
        not build and a peak two thirds in for one that does, 30 s by default.
        A folder already holding an entry's take skips it, so it can be run
        again in parts.
    <music tools python> Scripts/music-score/depth.py compare <folder> [--json out.json]
        measures every take in a folder (named <entry id>.wav) against its
        entry's references: loudness, crest, range, width and each band's
        share, and whether it is inside the bar (2 dB a band, 2 LU loudness).

Pure numpy, so it runs in the music tools' own Python.
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import master  # noqa: E402
import production  # noqa: E402
import register  # noqa: E402

SR = production.SR
STYLES = os.path.join(HERE, "..", "music-model", "styles.json")
REFS = os.path.expanduser("~/Library/Caches/photonz-music-quality/refs-depth")
BAND_BAR = 2.0
LUFS_BAR = 2.0
SCAPE_RANGE = 4.0
# A reference for an entry whose words ask for a low register
# (register.asked_low) sits no more than half an octave over register.LOW_BAR:
# the user, 2026-12-04, of a "low drones" cue whose tones sat at 490 Hz, "this
# is not in any way low drones", and of an abstract piano take mastered to a
# 393 Hz reference, "down an octave". Real piano music rarely sits under
# LOW_BAR itself (151 to 247 Hz for the deepest found), hence the half octave.
REF_LOW_MOST = register.LOW_BAR * 2 ** 0.5


def read_styles() -> dict:
    if os.path.exists(STYLES):
        return json.load(open(STYLES))
    return {"made": "", "styles": {}}


def write_styles(d: dict) -> None:
    d["styles"] = dict(sorted(d["styles"].items()))
    with open(STYLES, "w") as f:
        json.dump(d, f, indent=1, ensure_ascii=False)
        f.write("\n")


def catalog(path: str) -> None:
    d = read_styles()
    entries = json.load(open(path))
    keep = {}
    for e in entries:
        s = dict(d["styles"].get(e["id"], {}))
        s.update(name=e["name"], family=e["family"], kind=e["kind"], energy=e["energy"],
                 bpm=e.get("bpm"), builds=e["builds"], words=e["words"], usedUnder=e["usedUnder"])
        keep[e["id"]] = s
    d["styles"] = keep
    write_styles(d)
    print(f"{len(keep)} entries in {os.path.relpath(STYLES)}")


def _cuts(x: np.ndarray) -> list[np.ndarray]:
    """The cue whole and its middle 15, 30 and 60 s, as the sizzle balance
    was read."""
    out = [x]
    n = x.shape[1]
    for s in (15, 30, 60):
        m = s * SR
        if n > m + SR:
            a = (n - m) // 2
            out.append(x[:, a:a + m])
    return out


def refs(again: bool = False) -> None:
    d = read_styles()
    titles = {}
    lst = os.path.join(REFS, "list.tsv")
    if os.path.exists(lst):
        for line in open(lst):
            p = line.rstrip("\n").split("\t")
            if len(p) >= 4:
                titles[f"{p[0]}--{p[1]}"] = {"title": p[2], "channel": p[3], "seconds": p[4] if len(p) > 4 else None}
    measured = d.get("measured", {})
    for path in sorted(glob.glob(os.path.join(REFS, "*--*.wav"))):
        name = os.path.basename(path)[:-4]
        sid = name.split("--")[0]
        if sid not in d["styles"]:
            continue
        if name in measured and not again:
            continue
        t0 = time.time()
        x = production.load(path).astype(np.float64)
        if x.shape[1] < 20 * SR:
            continue
        m = production.four(x)
        m.update(production.lra_at(x))
        m["balance"] = {b: float(np.median([master.band_levels(c)[b] for c in _cuts(x)])) for b in master.CURVE}
        m["register"] = register.register(x)
        m["style"] = sid
        m.update(titles.get(name, {}))
        measured[name] = m
        print(f"{name:40s} {time.time() - t0:4.1f}s lufs {m['lufs']} crest {m['crest']} lra30 {m['lra30']} "
              f"{m.get('title', '')[:50]}", flush=True)
    # Cues measured before register counted: read it now.
    for name, m in measured.items():
        if "register" not in m and os.path.exists(os.path.join(REFS, name + ".wav")):
            m["register"] = register.register(production.load(os.path.join(REFS, name + ".wav")))
    d["measured"] = measured
    for sid, s in d["styles"].items():
        mine = [m for m in measured.values() if m["style"] == sid]
        if register.asked_low(s.get("words", "")):
            off = [m for m in mine if (m.get("register") or {}).get("hz", 0.0) > REF_LOW_MOST]
            for m in off:
                print(f"{sid}: left out {m.get('title', '?')[:60]} (sits at {m['register']['hz']} Hz, "
                      f"over {REF_LOW_MOST:.0f} for words asking low)")
            mine = [m for m in mine if m not in off]
        s["refs"] = sorted(f"{m.get('title', '?')} ({m.get('channel', '?')})" for m in mine)
        if not mine:
            s.pop("curve", None)
            s.pop("match", None)
            continue
        mean = lambda k: round(float(np.mean([m[k] for m in mine])), 1)  # noqa: E731
        s["curve"] = {b: round(float(np.median([m["balance"][b] for m in mine])), 1) for b in master.CURVE}
        s["match"] = {"lufs": mean("lufs"), "crest": mean("crest"), "micro": mean("micro"),
                      "lra30": mean("lra30"), "lra60": mean("lra60"),
                      "width": {b: round(float(np.mean([m["width"][b] for m in mine])), 1)
                                for b in mine[0]["width"]}}
    # Field recordings are uploaded at whatever level their maker liked (city
    # traffic at -7.5 LUFS, crickets at -43 on 2026-12-03), which is no
    # mastering choice: a soundscape is held between its family's median
    # loudness and 4 LU under it, so room tone stays the quietest and no bed
    # of wind or waves is louder than the rest.
    scapes = [s for s in d["styles"].values() if s.get("kind") == "soundscape" and "match" in s]
    if scapes:
        top = float(np.median([s["match"]["lufs"] for s in scapes]))
        for s in scapes:
            s["match"]["ownLufs"] = s["match"].get("ownLufs", s["match"]["lufs"])
            s["match"]["lufs"] = round(min(top, max(top - SCAPE_RANGE, s["match"]["ownLufs"])), 1)
    # The quiet target: the median of every low energy entry measured.
    low = [s for s in d["styles"].values() if s.get("energy") == "low" and "match" in s]
    if low:
        med = lambda k: round(float(np.median([s["match"][k] for s in low])), 1)  # noqa: E731
        d["calm"] = {"curve": {b: round(float(np.median([s["curve"][b] for s in low])), 1) for b in master.CURVE},
                     "match": {"lufs": med("lufs"), "crest": med("crest"), "micro": med("micro"),
                               "lra30": med("lra30"), "lra60": med("lra60"),
                               "width": {b: round(float(np.median([s["match"]["width"][b] for s in low])), 1)
                                         for b in low[0]["match"]["width"]}},
                     "from": len(low)}
    d["made"] = "Scripts/music-score/depth.py refs, " + time.strftime("%Y-%m-%d")
    write_styles(d)
    have = sum(1 for s in d["styles"].values() if "match" in s)
    print(f"{have} of {len(d['styles'])} entries have their own numbers")


def compare(folder: str, out: str | None) -> None:
    sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
    import produce  # noqa: E402
    rows = []
    for path in sorted(glob.glob(os.path.join(folder, "*.wav"))):
        sid = os.path.basename(path)[:-4]
        t = produce.target(sid)
        curve = produce.CURVES.get(sid) or produce.CURVES["general"]
        x = production.load(path).astype(np.float64)
        m = production.four(x)
        bands = {b: round(m["bands"][b] - curve[b], 1) for b in curve}
        row = {"id": sid, "lufs": m["lufs"], "lufsRef": t["lufs"], "crest": m["crest"], "crestRef": t["crest"],
               "lra": m["lra"], "bandsOff": bands, "most": max(abs(v) for v in bands.values()),
               "inside": abs(m["lufs"] - t["lufs"]) <= LUFS_BAR and max(abs(v) for v in bands.values()) <= BAND_BAR}
        rows.append(row)
        print(f"{sid:22s} lufs {m['lufs']:6.1f} (ref {t['lufs']:6.1f})  crest {m['crest']:5.1f} (ref {t['crest']:5.1f})  "
              f"most band off {row['most']:4.1f} dB  {'inside' if row['inside'] else 'OUTSIDE'}", flush=True)
    print(f"{sum(r['inside'] for r in rows)} of {len(rows)} inside the bar")
    if out:
        json.dump(rows, open(out, "w"), indent=1)


def make(out: str, only: set | None, takes: int, seconds: float) -> None:
    import compose  # noqa: E402
    import mlx.core as mx  # noqa: E402
    from mlx_audio.music import load as load_model  # noqa: E402
    os.makedirs(out, exist_ok=True)
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_model(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    made_path = os.path.join(out, "made.json")
    made = json.load(open(made_path)) if os.path.exists(made_path) else {}
    for i, (sid, s) in enumerate(sorted(read_styles()["styles"].items())):
        if (only and sid not in only) or os.path.exists(os.path.join(out, f"{sid}.wav")):
            continue
        t0 = time.time()
        peak = round(seconds * 2 / 3) if s.get("builds") else None
        found = compose.compose(model, s["words"], seconds, s.get("bpm"), peak, seed=900 + 31 * i, takes=takes)
        t = found[0]
        compose.write_wav(os.path.join(out, f"{sid}.wav"), t.pop("audio"))
        t.pop("beats", None)
        made[sid] = {"made": round(time.time() - t0, 1), "tries": len(found), "kind": s.get("kind"),
                     "lufs": (t.get("master") or {}).get("lufs"), "target": (t.get("master") or {}).get("target"),
                     "seamDb": t.get("seamDb"), "struck": t.get("struck"), "clear": t.get("clear"),
                     "steady": t.get("steady"), "bpm": t.get("bpm")}
        json.dump(made, open(made_path, "w"), indent=1)
        print(f"{sid:22s} {made[sid]['made']:5.1f}s tries {len(found)} lufs {made[sid]['lufs']} "
              f"(target {made[sid]['target']}) seam {t.get('seamDb')}", flush=True)
        mx.clear_cache()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["catalog", "refs", "compare", "make"])
    ap.add_argument("path", nargs="?")
    ap.add_argument("--again", action="store_true")
    ap.add_argument("--json")
    ap.add_argument("--only")
    ap.add_argument("--takes", type=int, default=2)
    ap.add_argument("--seconds", type=float, default=30.0)
    a = ap.parse_args()
    if a.what == "catalog":
        catalog(a.path)
    elif a.what == "refs":
        refs(a.again)
    elif a.what == "make":
        make(a.path, set(a.only.split(",")) if a.only else None, a.takes, a.seconds)
    else:
        compare(a.path, a.json)
