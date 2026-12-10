"""Today's takes against takes steered apart (apart.py), on the same
requests and seeds (the-takes-one-request-returns-are-really-differe,
2026-12-10).

    PY=~/Library/Application\\ Support/Photonz/Models/music-tools/env/bin/python
    PHOTONZ_MUSIC_MODEL=... $PY Scripts/music-model/variety_study.py <out> today|steered|apart [genre ...]

Each request is a Genre menu entry as the menu sends it (its words, its
tempo, a peak two thirds in for one that builds, none for one that does
not), 30 s, three takes asked, through compose.compose and the master,
without the stems (they change how a planned take is played, not what it
is). Writes <out>/<arm>/<genre>/take-<n>.wav, best first, and takes.json;
Scripts/music-score/variety.sh <out>/<arm>/* measures them.
"""
from __future__ import annotations

import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose  # noqa: E402
import produce  # noqa: E402

GENRES = ["electronic", "dance", "epic", "corporate", "lofi", "chillhop", "acoustic", "minimal-piano",
          "documentary", "ambient"]
SECONDS = 30.0

if __name__ == "__main__":
    out, arm = sys.argv[1], sys.argv[2]
    genres = sys.argv[3:] or GENRES
    from mlx_audio.music import load as load_music
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_music(os.environ["PHOTONZ_MUSIC_MODEL"])
    if arm == "steered":
        # Steered with no near copy made again: what the words alone do.
        import apart
        apart.NEAR_COPY = 2.0
    for n, g in enumerate(genres):
        s = produce.STYLES[g]
        peak = round(SECONDS * 2 / 3, 1) if s.get("builds") else None
        seed = 101 + 13 * GENRES.index(g) if g in GENRES else 101 + n
        started = time.time()
        takes = compose.compose(model, s["words"], SECONDS, s.get("bpm"), peak, seed=seed, takes=3,
                                steer=arm != "today")
        folder = os.path.join(out, arm, g)
        os.makedirs(folder, exist_ok=True)
        rows = []
        for k, t in enumerate(takes):
            compose.write_wav(os.path.join(folder, f"take-{k + 1}.wav"), t.pop("audio"))
            rows.append({"take": k + 1, "seed": t["seed"], "words": t.get("words", s["words"]),
                         "bpm": t.get("askedBpm", s.get("bpm")), "likeness": t.get("likeness"),
                         "score": round(compose.score(t, SECONDS), 2), "clear": t.get("clear")})
        with open(os.path.join(folder, "takes.json"), "w") as fh:
            json.dump({"genre": g, "peak": peak, "seed": seed, "seconds": round(time.time() - started, 1),
                       "takes": rows}, fh, indent=1)
        print(f"{arm} {g}: {len(takes)} takes in {time.time() - started:.0f}s", flush=True)
        mx.clear_cache()
