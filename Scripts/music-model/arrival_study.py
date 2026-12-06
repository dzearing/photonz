"""How a planned take arrives at its hit, with the riser at different levels,
on the SAME generations (the model's output is cached by request and seed,
so only the arrangement and the master differ between variants).

    <music tools python> Scripts/music-model/arrival_study.py <out> --only energetic,dark-epic \
        [--riser -10,-16] [--seeds 1] [--reel]

Writes <out>/<variant>/<id>-<seed>.wav and <out>/study.jsonl: per take the
arrival numbers (arrival.py) at the take's own hit, the hit's loudest 400 ms
over the build's loudest (`stand`), and whether shape.report's checks pass.
`--reel` adds the Photonz reel's own request (40 s, its hit at 14.5 s).
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import arrival  # noqa: E402
import compose  # noqa: E402
import shape  # noqa: E402
import split  # noqa: E402

REEL = {"id": "photonz-reel", "seconds": 40, "bpm": 120.0, "peak": 14.5,
        "prompt": "modern upbeat electronic product launch, bright synths, punchy drums, confident build, instrumental"}


def stand(y: np.ndarray, hit: float) -> float:
    """The hit's loudest 400 ms (in the 1.5 s from it) over the build's (in
    the 1.5 s before): how far the hit stands over what led into it."""
    t = arrival.Track(y)
    return round(float(t.momentary(hit + 0.1, hit + 1.5).max() - t.momentary(hit - 1.5, hit).max()), 1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--only", default="")
    ap.add_argument("--riser", default="-10")
    ap.add_argument("--seeds", type=int, default=1)
    ap.add_argument("--reel", action="store_true")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    prompts = json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))
    only = set(filter(None, a.only.split(",")))
    asks = [p for p in prompts if p.get("peak") and (not only or p["id"] in only)] + ([REEL] if a.reel else [])

    from mlx_audio.music import load  # noqa: E402
    import mlx.core as mx  # noqa: E402
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    stems = os.environ.get("PHOTONZ_STEMS_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/music-stems"))
    splitter = split.Splitter(stems) if split.available(stems) else None

    cache: dict = {}
    sample = compose._sample

    def cached(model_, text, told, steps, seed, **kw):
        key = (text, round(told, 3), steps, seed)
        if kw or key not in cache:
            out = sample(model_, text, told, steps, seed, **kw)
            if kw:
                return out
            cache[key] = out
        return cache[key]

    compose._sample = cached
    risers = [float(v) for v in a.riser.split(",")]
    log = open(os.path.join(a.out, "study.jsonl"), "a")
    for p in asks:
        for s in range(a.seeds):
            seed = 100 + 31 * prompts.index(p) + 7 * s if p in prompts else 500 + 7 * s
            for r in risers:
                t0 = time.time()
                shape.RISER_DB = r
                t = compose.take(model, p["prompt"], p["seconds"], p.get("bpm"), p["peak"], seed, split=splitter)
                m = compose.mastered(t, p["seconds"], p.get("bpm"), words=p["prompt"], split=splitter)
                y = m.pop("audio")
                hit = t["peak"] if t["peak"] is not None else p["peak"]
                x = np.ascontiguousarray(y.T, dtype=np.float64)
                row = {"id": p["id"], "seed": seed, "riser": r, "hit": hit, **arrival.measure(x, hit),
                       "stand": stand(x, hit),
                       "standArranged": stand(np.ascontiguousarray(np.asarray(t["audio"]).T, dtype=np.float64), hit),
                       "pass": (m.get("shape") or {}).get("pass"),
                       "failed": [k for k, v in ((m.get("shape") or {}).get("checks") or {}).items() if v is False],
                       "lufs": (m.get("master") or {}).get("lufs"), "made": round(time.time() - t0, 1)}
                d = os.path.join(a.out, f"riser{int(r)}")
                os.makedirs(d, exist_ok=True)
                compose.write_wav(os.path.join(d, f"{p['id']}-{seed}.wav"), y)
                print(json.dumps(row), flush=True)
                log.write(json.dumps(row) + "\n")
                log.flush()
    if splitter is not None:
        splitter.close()


if __name__ == "__main__":
    main()
