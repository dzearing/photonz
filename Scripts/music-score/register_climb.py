"""Climbs on the register Listen notes of 2026-12-04 (register.py): makes
requests of a Genre menu entry the way the app does (compose.compose, its
words from styles.json or given, no peak, 30 s), with seeds no earlier set
used, and records every kept take's register (hz, bright) beside the take.

    <music tools python> Scripts/music-score/register_climb.py <out folder> --only abstract-piano \
        [--words "..."] [--requests 4] [--takes 2] [--seed-base 21000] [--tag new]

Writes <out>/<id>-<tag>-<n>.wav and appends to <out>/climb.json.
"""
import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import compose  # noqa: E402
import register  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--only", required=True)
ap.add_argument("--words")
ap.add_argument("--requests", type=int, default=4)
ap.add_argument("--takes", type=int, default=2)
ap.add_argument("--seconds", type=float, default=30.0)
ap.add_argument("--seed-base", type=int, default=21000)
ap.add_argument("--tag", default="now")
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)
from mlx_audio.music import load  # noqa: E402
import mlx.core as mx  # noqa: E402
mx.set_cache_limit(512 * 1024 * 1024)
model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
    "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
styles = json.load(open(os.path.join(HERE, "..", "music-model", "styles.json")))["styles"]
log_path = os.path.join(a.out, "climb.json")
rows = json.load(open(log_path)) if os.path.exists(log_path) else []
for sid in a.only.split(","):
    s = styles[sid]
    words = a.words or s["words"]
    for r in range(a.requests):
        seed = a.seed_base + 101 * r
        t0 = time.time()
        found = compose.compose(model, words, a.seconds, s.get("bpm"), None, seed=seed, takes=a.takes)
        t = found[0]
        y = t.pop("audio")
        reg = register.register(y)
        path = os.path.join(a.out, f"{sid}-{a.tag}-{r}.wav")
        compose.write_wav(path, y)
        row = {"id": sid, "tag": a.tag, "seed": seed, "words": words, "register": reg,
               "all": [f.get("register") for f in found], "struck": t.get("struck"),
               "lufs": (t.get("master") or {}).get("lufs"), "made": round(time.time() - t0, 1), "file": path}
        rows.append(row)
        json.dump(rows, open(log_path, "w"), indent=1)
        print(f"{sid} {a.tag} {r}: hz {reg['hz']} bright {reg['bright']} lufs {row['lufs']} "
              f"({row['made']} s)", flush=True)
        mx.clear_cache()
