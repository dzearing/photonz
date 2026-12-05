"""Climbs on a Listen note's measure: makes requests from the fixed set
(prompts.json) the way the app does, with seeds no earlier set used, and
records for every take tried its top line between notes (coherence.off_pitch)
and how major its chords are (coherence.major_chords), plus which take the
ranking keeps now and which it kept before those two measures counted.

    <music tools python> Scripts/music-score/notes_climb.py <out folder> --only electronic,dubstep \
        [--requests 4] [--takes 3] [--seed-base 9000]

Writes <out>/<id>-<n>.wav (the take kept, mastered as the app masters it) and
<out>/climb.json. Asked for by the Listen notes of 2026-12-04 on the stems
task: an electronic lead that "dips a couple steps" off key, and dubstep
chords that read as "happy hardcore".
"""
import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import coherence  # noqa: E402
import compose  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--only", required=True)
ap.add_argument("--requests", type=int, default=4)
ap.add_argument("--takes", type=int, default=3)
ap.add_argument("--seed-base", type=int, default=9000)
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)
from mlx_audio.music import load  # noqa: E402
import mlx.core as mx  # noqa: E402
mx.set_cache_limit(512 * 1024 * 1024)
model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
    "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
prompts = {p["id"]: p for p in json.load(open(os.path.join(HERE, "prompts.json")))}


def before(t: dict, seconds: float, asked: str | None) -> float:
    """The score as it ranked before the two measures counted."""
    c = t.get("coherence") or {}
    s = compose.score(t, seconds, asked)
    s += min(coherence.OFF_PITCH_MOST, coherence.OFF_PITCH_COST * max(0.0, c.get("offPitch", 0.0) - coherence.OFF_PITCH))
    if asked == "minor":
        s += coherence.DARK_COST * max(0.0, c.get("majorChords", 0.0) - coherence.DARK_MAJOR)
    return s


out = []
for gid in a.only.split(","):
    p = prompts[gid]
    asked = coherence.asked_mode(p["prompt"])
    for r in range(a.requests):
        seed = a.seed_base + 101 * r + 7919 * list(prompts).index(gid)
        t0 = time.time()
        takes = compose.compose(model, p["prompt"], p["seconds"], p.get("bpm"), p["peak"], seed=seed, takes=a.takes)
        kept_before = max(range(len(takes)), key=lambda i: before(takes[i], p["seconds"], asked))
        rows = []
        for i, t in enumerate(takes):
            c = t.get("coherence") or {}
            rows.append({"seed": t["seed"], "offPitch": c.get("offPitch"), "majorChords": c.get("majorChords"),
                         "key": c.get("mainKey"), "mode": c.get("mode"),
                         "score": round(compose.score(t, p["seconds"], asked), 2),
                         "scoreBefore": round(before(t, p["seconds"], asked), 2)})
        name = f"{gid}-{r + 1}.wav"
        compose.write_wav(os.path.join(a.out, name), takes[0]["audio"])
        if kept_before != 0:
            compose.write_wav(os.path.join(a.out, f"{gid}-{r + 1}-before.wav"), takes[kept_before]["audio"])
        rec = {"id": gid, "request": r + 1, "seed": seed, "file": name, "kept": rows[0], "keptBefore": rows[kept_before],
               "takes": rows, "made": round(time.time() - t0, 1)}
        out.append(rec)
        print(json.dumps(rec), flush=True)
        json.dump(out, open(os.path.join(a.out, "climb.json"), "w"), indent=1)
