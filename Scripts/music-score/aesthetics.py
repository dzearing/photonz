"""A learned second opinion: Meta's Audiobox Aesthetics (CC-BY 4.0, used here
as a measuring tool only, never shipped) rates each file 1 to 10 on content
enjoyment (CE), content usefulness (CU), production complexity (PC) and
production quality (PQ).

    Scripts/music-score/aesthetics.sh <file.wav|folder> [...] [--json out.json]
"""
import glob
import json
import os
import sys

args = [a for a in sys.argv[1:] if not a.startswith("--")]
out = sys.argv[sys.argv.index("--json") + 1] if "--json" in sys.argv else None
if out in args:
    args.remove(out)
files = []
for a in args:
    files += sorted(glob.glob(os.path.join(a, "*.wav"))) if os.path.isdir(a) else [a]
import soundfile as sf  # noqa: E402
import torch  # noqa: E402
from audiobox_aesthetics.infer import initialize_predictor  # noqa: E402

predictor = initialize_predictor()
rows = []
for f in files:
    y, sr = sf.read(f, dtype="float32", always_2d=True)
    r = predictor.forward([{"path": torch.from_numpy(y.T.copy()), "sample_rate": sr}])[0]
    r = {k: round(float(v), 2) for k, v in r.items()}
    r["file"] = os.path.basename(f)
    rows.append(r)
    print(f"{r['file']:<24} CE {r['CE']:>5}  CU {r['CU']:>5}  PC {r['PC']:>5}  PQ {r['PQ']:>5}", flush=True)
if out:
    json.dump(rows, open(out, "w"), indent=1)
