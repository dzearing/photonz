"""Makes the fixed set of 12 prompts (prompts.json) the way the app does, so
the score can judge a change to the generator on the same requests.

    <music tools python> Scripts/music-score/make-set.py <out folder> [--raw] [--only id,id]

Run it with the Python the app's Settings installed
(~/Library/Application Support/Photonz/Models/music-tools/env/bin/python);
PHOTONZ_MUSIC_MODEL names the weights folder (the medium model by default).
--raw skips the mix and master stage, which is how the set sounded before it.
"""
import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import compose  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--raw", action="store_true")
ap.add_argument("--only")
ap.add_argument("--takes", type=int, default=3)
ap.add_argument("--bpm", type=float, default=120)
ap.add_argument("--form", type=float, help="draw the drop from the build's last phrase from this noise level (off by default; compose.FORM_START is 0.891)")
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)
from mlx_audio.music import load  # noqa: E402
import mlx.core as mx  # noqa: E402
mx.set_cache_limit(512 * 1024 * 1024)
model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
    "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
prompts = json.load(open(os.path.join(HERE, "prompts.json")))
only = set(a.only.split(",")) if a.only else None
results = []
for i, p in enumerate(prompts):
    if only and p["id"] not in only:
        continue
    t0 = time.time()
    kw = {} if not a.raw else {"master": False}
    if a.form is not None:
        kw["form"] = a.form or None
    takes = compose.compose(model, p["prompt"], p["seconds"], a.bpm, p["peak"], seed=100 + 31 * i, takes=a.takes, **kw)
    t = takes[0]
    compose.write_wav(os.path.join(a.out, f"{p['id']}.wav"), t.pop("audio"))
    t.pop("beats", None)
    t.update(id=p["id"], made=round(time.time() - t0, 1))
    results.append(t)
    print(json.dumps(t), flush=True)
json.dump(results, open(os.path.join(a.out, "made.json"), "w"), indent=1)
