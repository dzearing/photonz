"""How planned takes end, before and after a change to the ending, on the SAME
generations (the model's output is cached on disk by request and seed, so
only the arrangement and the master differ between the two).

    <music tools python> Scripts/music-model/ending_study.py <out> [--only epic,dance] \
        [--before <an older shape.py>] [--seeds 1]

Per take and variant, the mastered take is read where its plan put the final
hit (shape.ring_pitch: the downbeat chord's strongest three notes followed
every 0.1 s until the ring is 40 dB down, the ring's brightness, its tail),
with the ending kind the music chose (shape.ending_kind) and the ending check
(shape.ending). Writes <out>/<variant>/<id>-<seed>.wav (the whole take),
<out>/<variant>/<id>-<seed>-end.wav (its last 8 s) and <out>/study.jsonl.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compose  # noqa: E402
import shape  # noqa: E402
import split  # noqa: E402

FIVE = "epic,dance,electronic,energetic,tense-epic"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--only", default=FIVE)
    ap.add_argument("--before", default="")
    ap.add_argument("--seeds", type=int, default=1)
    a = ap.parse_args()
    os.makedirs(os.path.join(a.out, "cache"), exist_ok=True)
    prompts = json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))
    only = [s for s in a.only.split(",") if s]
    asks = [next(p for p in prompts if p["id"] == i) for i in only]

    from mlx_audio.music import load  # noqa: E402
    import mlx.core as mx  # noqa: E402
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    stems = os.environ.get("PHOTONZ_STEMS_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/music-stems"))
    splitter = split.Splitter(stems) if split.available(stems) else None

    sample = compose._sample

    def cached(model_, text, told, steps, seed, **kw):
        if any(v is not None for v in kw.values()):
            return sample(model_, text, told, steps, seed, **kw)
        key = f"{hashlib.sha1(text.encode()).hexdigest()[:12]}-{round(told, 3)}-{steps}-{seed}.npy"
        path = os.path.join(a.out, "cache", key)
        if os.path.exists(path):
            return mx.array(np.load(path)).astype(model_.dtype)
        x = sample(model_, text, told, steps, seed)
        np.save(path, np.asarray(x.astype(mx.float32)))
        return x

    compose._sample = cached
    variants = [("after", shape._finish)]
    if a.before:
        spec = importlib.util.spec_from_file_location("shape_before", a.before)
        before = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(before)
        variants.append(("before", before._finish))
    # The chord's notes, read off the music with its drums out as the ring
    # is made (a drum's ring reads as a note in the whole mix); the same
    # notes are read in every variant of a take.
    chord: dict = {}
    ring_out = shape.ring_out

    def noted(out, specs, G, pm, at, beat, *rest, **kw):
        music = np.stack([shape._istft(S * G * (1 - pm), out.shape[1]) for S in specs])
        chord["notes"] = shape.ring_pitch(music.T, at, beat, gone=200.0)["partials"]
        return ring_out(out, specs, G, pm, at, beat, *rest, **kw)

    shape.ring_out = noted
    log = open(os.path.join(a.out, "study.jsonl"), "a")
    for p in asks:
        for s in range(a.seeds):
            seed = 100 + 31 * prompts.index(p) + 7 * s
            chord.clear()
            for name, finish in variants:
                t0 = time.time()
                shape._finish = finish
                t = compose.take(model, p["prompt"], p["seconds"], p.get("bpm"), p["peak"], seed, split=splitter)
                m = compose.mastered(t, p["seconds"], p.get("bpm"), words=p["prompt"], split=splitter)
                y = m.pop("audio")
                plan = t.get("plan") or []
                end = next((x for x in plan if x["kind"] == "end"), None)
                tempo = plan[0].get("tempo") if plan else None
                row = {"id": p["id"], "seed": seed, "variant": name, "made": round(time.time() - t0, 1)}
                if end is not None and tempo:
                    beat = 60.0 / tempo
                    row.update({"at": end["start"], "beat": round(beat, 3), "kind": end.get("ring", "held, random phase"),
                                **shape.ring_pitch(y, end["start"], beat, notes=chord.get("notes")),
                                "ending": {k: v for k, v in shape.ending(y).items() if k != "tail"}})
                d = os.path.join(a.out, name)
                os.makedirs(d, exist_ok=True)
                compose.write_wav(os.path.join(d, f"{p['id']}-{seed}.wav"), y)
                compose.write_wav(os.path.join(d, f"{p['id']}-{seed}-end.wav"), y[-8 * compose.SAMPLE_RATE:])
                print(json.dumps(row), flush=True)
                log.write(json.dumps(row) + "\n")
                log.flush()
    shape._finish = variants[0][1]
    shape.ring_out = ring_out
    if splitter is not None:
        splitter.close()


if __name__ == "__main__":
    main()
