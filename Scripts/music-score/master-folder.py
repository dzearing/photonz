"""Runs every WAV in a folder through the app's mix and master stage.

    <music tools python> Scripts/music-score/master-folder.py <in> <out> [--peaks prompts.json]

The peak of each file comes from prompts.json by its name (epic-1.wav ->
the "epic-1" prompt's peak), so a set made by make-set.py --raw is mastered
the way the app would have mastered it.
"""
import json
import os
import sys
import time
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import compose  # noqa: E402
import master  # noqa: E402

src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
peaks = {p["id"]: p.get("peak") for p in json.load(open(os.path.join(HERE, "prompts.json")))}
for name in sorted(os.listdir(src)):
    if not name.endswith(".wav"):
        continue
    with wave.open(os.path.join(src, name)) as w:
        y = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").reshape(-1, w.getnchannels()).astype(np.float32) / 32768
    t0 = time.time()
    out, done = master.master(y, peaks.get(name[:-4]))
    compose.write_wav(os.path.join(dst, name), out)
    print(name, f"{time.time() - t0:.2f}s", json.dumps(done), flush=True)
