"""One line per track from score.sh --json files: lines inside the reference
range, and the lines outside. Plain Python (no packages).

    python3 Scripts/music-score/summary.py <score.json> [...]
"""
import json
import sys

for f in sys.argv[1:]:
    rows = json.load(open(f))
    every = sum(1 for m in rows if m.get("inside") == m.get("lines"))
    print(f"== {f}: {every} of {len(rows)} tracks inside on every line")
    for m in rows:
        out = [f"{l['line'].split('.')[1]}={l['value']}" for l in m.get("judged", []) if l["inside"] is False]
        print(f"  {m['file']:<18} {m.get('inside')}/{m.get('lines')}  I {m['loudness']['integrated']:>6}  TP {m['loudness']['truePeak']:>5}  "
              f"key {m['harmony']['key']:<9} " + ("  out: " + ", ".join(out) if out else ""))
