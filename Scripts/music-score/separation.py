"""How well the score tells reference music from generated music: for the
reference measurements (judged against ranges built without them, leave one
track out) and for each set's score.json, the share of tracks inside on every
line, the mean lines inside, and each line's pass rate.

    Scripts/music-score/score.sh-env: uv run ... python separation.py <set.score.json> [...]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import score as S  # noqa: E402

ref = json.load(open(S.REFERENCE))
ms = ref["measured"]
tracks = sorted({m["file"].split("-")[0].replace(".wav", "") for m in ms})


def ranges_without(track):
    keep = [m for m in ms if not m["file"].startswith(track)]
    curve = {b: float(np.median([m["bands"][b] for m in keep])) for b, _, _ in S.BANDS}
    out = {}
    for g, k, label, unit, side in S.LINES:
        vals = [v for v in (S.value(m, g, k, curve) for m in keep) if v is not None]
        lo, hi = float(np.percentile(vals, S.SPREAD[0])), float(np.percentile(vals, S.SPREAD[1]))
        if (g, k) in S.STANDARDS:
            lo, hi = S.STANDARDS[(g, k)]
        out[f"{g}.{k}"] = {"min": lo, "max": hi, "side": side}
    return {"curve": curve, "ranges": out}


def summarise(name, judged_sets, skip=()):
    every = sum(1 for js in judged_sets if all(l["inside"] is not False for l in js if l["line"] not in skip))
    inside = [sum(1 for l in js if l["inside"] and l["line"] not in skip) for js in judged_sets]
    counted = [sum(1 for l in js if l["inside"] is not None and l["line"] not in skip) for js in judged_sets]
    print(f"{name:<28} every line {every:>2}/{len(judged_sets):<3} mean lines inside {np.mean(inside):.1f} of {np.mean(counted):.1f}")
    return {l["line"]: np.mean([1.0 if [x for x in js if x["line"] == l["line"]][0]["inside"] else 0.0 for js in judged_sets]) for l in judged_sets[0]}


delivery = ("loudness.truePeak", "artefacts.clipped")
loo = []
for m in ms:
    t = m["file"].split("-")[0].replace(".wav", "")
    loo.append(S.judge(m, ranges_without(t)))
rows = {"references (left out)": summarise("references (left out)", loo, skip=delivery)}
for f in sys.argv[1:]:
    js = [m["judged"] for m in json.load(open(f))]
    rows[os.path.basename(f)] = summarise(os.path.basename(f) + " (no delivery)", js, skip=delivery)
    summarise(os.path.basename(f) + " (all lines)", js)
print("\nline pass rate:", "  ".join(n[:22] for n in rows))
for line in rows["references (left out)"]:
    print(f"  {line:<24} " + "  ".join(f"{rows[n].get(line, float('nan')):>5.2f}" for n in rows))
