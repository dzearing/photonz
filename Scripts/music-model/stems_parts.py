"""The study's second way to get stems: generate each part on its own, from
the take's own words with the part named ("drums and percussion only",
"bass line only") and the take's own seed and length, and measure whether
the parts stay with the full take: the same tempo, beats at the same
moments, and the same key.

    <music tools python> Scripts/music-model/stems_parts.py <out folder> [--only id,id] [--seconds 30]

Stable Audio 3 as the app runs it (mlx_audio) has a decoder and no encoder,
so audio to audio (the full take in, one part out) cannot be asked of it;
words and seed are the only steer it has. Writes <id>-full.wav,
<id>-drums.wav, <id>-bass.wav and parts.json.
"""
import argparse
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import coherence  # noqa: E402
import compose  # noqa: E402

PARTS = {
    "full": "",
    "drums": ", drums and percussion only, no bass, no chords, no melody",
    "bass": ", bass line only, solo bass, no drums, no chords, no melody",
}


def onset_lag_ms(a: np.ndarray, b: np.ndarray, beat: float) -> float:
    """How far b's onsets sit from a's (ms), from the cross-correlation of
    their onset flux within half a beat either way."""
    fa, fb = compose.onset_flux(a), compose.onset_flux(b)
    n = min(len(fa), len(fb))
    fa, fb = fa[:n] - fa[:n].mean(), fb[:n] - fb[:n].mean()
    rate = compose.SAMPLE_RATE / 512
    most = max(1, int(beat / 2 * rate))
    best, lag = -1e30, 0
    for k in range(-most, most + 1):
        v = float(np.dot(fa[max(0, -k):n - max(0, k)], fb[max(0, k):n - max(0, -k)]))
        if v > best:
            best, lag = v, k
    return round(lag / rate * 1000, 1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--only")
    ap.add_argument("--seconds", type=float, default=30.0)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    from mlx_audio.music import load
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    prompts = json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))
    only = set(a.only.split(",")) if a.only else None
    path = os.path.join(a.out, "parts.json")
    rows = json.load(open(path)) if os.path.exists(path) else []
    for i, p in enumerate(prompts):
        if only and p["id"] not in only:
            continue
        seed = 100 + 31 * i
        bpm = p.get("bpm")
        words = p["prompt"] + (f", {round(bpm)} BPM" if bpm else "")
        told = a.seconds + compose.RING_OUT
        ys, made = {}, {}
        for part, extra in PARTS.items():
            t0 = time.time()
            lat = compose._sample(model, words + extra, told, 8, seed)
            y = np.asarray(compose._decode(model, lat, told))[: int(a.seconds * compose.SAMPLE_RATE)]
            made[part] = round(time.time() - t0, 1)
            compose.write_wav(os.path.join(a.out, f"{p['id']}-{part}.wav"), y)
            ys[part] = y
        full = ys["full"]
        tempo = compose.played_tempo(full, bpm) or bpm or 120.0
        row = {"id": p["id"], "seed": seed, "tempo": tempo, "made": made,
               "fullKey": coherence.measure(full)["mainKey"]}
        for part in ("drums", "bass"):
            y = ys[part]
            row[part] = {"tempo": compose.estimate_tempo(y),
                         "lagMs": onset_lag_ms(full, y, 60.0 / tempo),
                         "key": coherence.measure(y)["mainKey"] if part == "bass" else None}
        rows = [r for r in rows if r["id"] != p["id"]] + [row]
        json.dump(rows, open(path, "w"), indent=1)
        print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
