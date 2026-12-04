"""The reel plan played two ways on the same takes, to be measured and heard:
from one stream (the harmonic and percussive median split: the kick, bass
and drums' top held back by mask) and with the drums as their own stem
(split.py; shape._arrange_stems: the drum stem's kick and top held back, the
music as written, its bass held by its low band). Both go through the same
four stage master.

    <music tools python> Scripts/music-model/stems_arrange.py <set> [--round "<name>"]

<set>/raw holds takes made with Scripts/music-score/make-set.py --raw
--no-arrange (aligned, planned, not yet arranged). Writes <set>/mask and
<set>/stems (the mastered takes), <set>/study.json and <set>/round.json for
queue/bin/listen.mjs round. PHOTONZ_STEMS_MODEL names the split's weights.

What each version leaves in each section is read by splitting the MASTERED
result again: each stem's level in the open, the build and the breakdown
against the same stem in the hit (dB, the hit's first 2 bars), so "no drums
in the open" and "every stem in the hit" are numbers.
"""
import argparse
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compose  # noqa: E402
import master  # noqa: E402
import shape  # noqa: E402
import split  # noqa: E402
import stems as ST  # noqa: E402

SR = shape.SR


def level_db(x: np.ndarray, a: float, b: float) -> float:
    i, j = max(0, int(a * SR)), min(len(x), int(b * SR))
    if j <= i:
        return -120.0
    return round(float(10 * np.log10(np.mean(np.square(x[i:j])) + 1e-12)), 1)


def section_levels(parts: dict, plan: list[dict], bar: float) -> dict:
    """Each stem's level in each section kind, against its level in the
    first hit's first 2 bars (dB)."""
    hit = next((s for s in plan if s["kind"] in ("hit", "lift")), None)
    if hit is None:
        return {}
    out = {}
    for name, x in parts.items():
        ref = level_db(x, hit["start"], min(hit["end"], hit["start"] + 2 * bar))
        row = {"hitDb": ref}
        for s in plan:
            if s["kind"] in ("open", "build", "breakdown") and s["kind"] not in row:
                # A build is read over its first half, where it is held back.
                end = s["end"] if s["kind"] != "build" else (s["start"] + s["end"]) / 2
                row[s["kind"]] = round(level_db(x, s["start"], end) - ref, 1)
        out[name] = row
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("set")
    ap.add_argument("--round", default="The reel plan played on stems")
    ap.add_argument("--only")
    a = ap.parse_args()
    weights = os.environ.get("PHOTONZ_STEMS_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/music-stems"))
    prompts = {p["id"]: p for p in json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))}
    made = {m["id"]: m for m in json.load(open(os.path.join(a.set, "raw", "made.json")))}
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)  # as the server holds it (server.load)
    sp = split.Splitter(weights)
    study, pairs = {}, []
    for g in sorted(made):
        if a.only and g not in a.only.split(","):
            continue
        m = made[g]
        plan = m["plan"]
        tempo = plan[0].get("tempo") or m.get("bpm")
        bar = 4 * 60.0 / tempo
        y = ST.read_wav(os.path.join(a.set, "raw", g + ".wav")).astype(np.float32)
        t0 = time.time()
        stems = sp(y)
        split_s = time.time() - t0
        row = {"seconds": round(len(y) / SR, 1), "tempo": tempo, "splitS": round(split_s, 2),
               "plan": [s["kind"] for s in plan]}
        stems_name = "stems"
        for how in ("mask", stems_name):
            p = json.loads(json.dumps(plan))
            p[0].pop("holds", None)
            t0 = time.time()
            out = compose.played(y, p, tempo, m["seed"], stems if how != "mask" else None)
            arr_s = time.time() - t0
            mastered, done = master.master(out, None, plan=p, words=prompts[g]["prompt"])
            os.makedirs(os.path.join(a.set, how), exist_ok=True)
            compose.write_wav(os.path.join(a.set, how, g + ".wav"), mastered)
            r = shape.report(mastered, tempo, sections=p, bars=p[0].get("bars"))
            c = shape.clarity(mastered, p, bars=p[0].get("bars"))
            heard = sp(mastered)
            row[how] = {"fullBand": c["checks"].get("fullBand"), "arrangeS": round(arr_s, 2), "lufs": done.get("lufs"), "short": done.get("short"),
                        "hitOverBefore": r["hit"]["overBefore"], "checks": r["checks"], "pass": r["pass"],
                        "clear": c["pass"], "holds": len(p[0].get("holds") or []),
                        "levels": section_levels(heard, p, bar)}
        study[g] = row
        hows = ("mask", stems_name)
        print(g, json.dumps({k: {kk: row[k][kk] for kk in ("lufs", "hitOverBefore", "pass", "clear", "fullBand")}
                             for k in hows}), flush=True)
        print("   failed", {how: [k for k, v in row[how]["checks"].items() if not v] for how in hows}, flush=True)
        print("   open", {how: {n: v.get("open") for n, v in row[how]["levels"].items()} for how in hows},
              flush=True)
        label = prompts[g]["name"]
        pairs.append({"id": f"{g}-plan-on-stems", "kind": "compare", "made": "two ways",
                      "label": f"{label}: the build and hit", "sides": {
                          "mask": os.path.join(a.set, "mask", g + ".wav"),
                          "stems": os.path.join(a.set, "stems", g + ".wav")}})
    sp.close()
    study["_splitter"] = {"runs": sp.runs, "seconds": round(sp.seconds, 1)}
    json.dump(study, open(os.path.join(a.set, "study.json"), "w"), indent=1)
    json.dump({"round": a.round,
               "says": "The same take arranged to a reel's build and hit two ways: parts held back and let in "
                       "by filtering the one stream, or by bringing its separated parts in and out.",
               "pairs": pairs}, open(os.path.join(a.set, "round.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
