"""The stems study: today's median filter split against each separation
model, on the same takes, measured for what each stem holds (its level
under the take), its bleed (stems.bleed: lower is cleaner), whether the
stems add back to the take (residualDb), and what separating cost (seconds,
peak memory, from each folder's stems.json).

    Scripts/music-model/stems.sh study <set folder> [--models htdemucs,htdemucs_6s] [--json out.json]

The set folder holds gen/<genre>.wav (the takes) and <model>/<genre>/ (the
stems separate.py wrote).
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import stems as ST  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("set")
    ap.add_argument("--models", default="htdemucs,htdemucs_6s")
    ap.add_argument("--json")
    a = ap.parse_args()
    takes = sorted(n[:-4] for n in os.listdir(os.path.join(a.set, "gen")) if n.endswith(".wav"))
    rows = []
    for g in takes:
        take = ST.read_wav(os.path.join(a.set, "gen", g + ".wav"))
        ways = {"median": (ST.median_split(take), {})}
        for m in a.models.split(","):
            folder = os.path.join(a.set, m, g)
            if os.path.isdir(folder):
                ways[m] = (ST.read_stems(folder), json.load(open(os.path.join(folder, "stems.json"))))
        for way, (parts, did) in ways.items():
            row = {"take": g, "way": way, "levels": ST.stem_levels(take, parts), "bleed": ST.bleed(parts),
                   "residualDb": did.get("residualDb", ST.residual_db(take, parts)),
                   "runS": did.get("runS"), "peakRssMb": did.get("peakRssMb")}
            rows.append(row)
            print(f"{g:<15} {way:<12} sum {row['residualDb']:>6} dB  "
                  + "  ".join(f"{k} {v:>5}" for k, v in row["levels"].items()) + "   bleed "
                  + "  ".join(f"{k}:" + ",".join(f"{x}={y}" for x, y in b.items()) for k, b in row["bleed"].items()))
    # The comparison the study reads: per way, the median over takes of
    # each like-for-like bleed (drums' pitched share, bass's top and hits,
    # the rest's hits; for a model, the rest is every stem not drums or bass,
    # weighted by level).
    print()
    summary = {}
    for way in dict.fromkeys(r["way"] for r in rows):
        rs = [r for r in rows if r["way"] == way]
        def med(f):
            v = [f(r) for r in rs]
            v = [x for x in v if x is not None]
            return round(float(np.median(v)), 1) if v else None

        def rest_hits(r):
            others = [(k, b) for k, b in r["bleed"].items() if k not in ("drums", "bass") and r["levels"][k] > ST.SILENT_DB]
            if not others:
                return None
            w = np.array([10 ** (r["levels"][k] / 10) for k, _ in others])
            e = np.array([10 ** (b["hitsDb"] / 10) for _, b in others])
            return float(10 * np.log10((w * e).sum() / w.sum()))
        s = {"drumsPitchedDb": med(lambda r: r["bleed"]["drums"]["pitchedDb"]),
             "bassTopDb": med(lambda r: r["bleed"]["bass"]["topDb"]),
             "bassHitsDb": med(lambda r: r["bleed"]["bass"]["hitsDb"]),
             "restHitsDb": med(rest_hits),
             "sumDb": med(lambda r: r["residualDb"]),
             "runS": med(lambda r: r["runS"]), "peakRssMb": med(lambda r: r["peakRssMb"])}
        summary[way] = s
        print(f"{way:<12} " + "  ".join(f"{k} {v}" for k, v in s.items()))
    if a.json:
        json.dump({"rows": rows, "summary": summary}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
