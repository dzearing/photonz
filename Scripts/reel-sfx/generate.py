"""Sound effects asked of Photonz's own music model, in the song's genre and key.

    <music-tools python> -I Scripts/reel-sfx/generate.py <out dir> --genre "<the song's own genre words>" \
        --key "B major" --bpm 128 [--kinds tap,whoosh,riser,impact] [--seeds 3]

Writes <out dir>/gen-<kind>-<seed>.wav, each trimmed to the sound: from its
first onset, the kind's length, a short fade at the end. The words name only
the kind of effect and the song's own genre, key and tempo, never a subject:
the model (Stable Audio, trained on Freesound's Creative Commons audio) is
strong at effects, so it is asked for one the way a person would ask a sound
library.

Runs with the music model's own Python (Settings > Music installs it), one
model load for every effect, and lets the model go when it ends.
"""
from __future__ import annotations

import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import compose  # noqa: E402

MODEL = os.path.expanduser("~/Library/Application Support/Photonz/Models/stable-audio-3-medium")
SR = compose.SAMPLE_RATE

# What each kind is asked as, and how long a kept sound is (s).
ASK = {
    "tap": ("one single short soft synth pluck note, a gentle interface tap, {genre}, {key}, dry, one hit only, "
            "no drums, no melody", 0.25),
    "whoosh": ("one fast airy whoosh transition sweep, filtered synth swoosh, {genre}, sound effect, one sweep only",
               0.7),
    "riser": ("a rising synth riser build up sweep into a drop, white noise and synth swelling upward, {genre}, "
              "{key}, {bpm} BPM", 2.0),
    "impact": ("one big impact hit, a deep boom with a bright synth chord stab ringing out, {genre}, {key}, "
               "sound effect", 2.5),
}


def trim(y: np.ndarray, length: float, kind: str) -> np.ndarray:
    """From the first onset (the first 10 ms block within 30 dB of the
    loudest), `length` s, a 30 ms fade in front of nothing and a fade out
    over the last fifth. A riser keeps its END instead: the loudest moment
    is where it lands."""
    m = np.abs(y).mean(axis=1)
    blk = int(0.01 * SR)
    e = np.sqrt(np.add.reduceat(m ** 2, np.arange(0, len(m), blk)) / blk)
    top = e.max() if len(e) else 0.0
    n = int(length * SR)
    if top <= 0:
        return np.zeros((n, 2), dtype=np.float32)
    if kind == "riser":
        end = int((np.argmax(e) + 1) * blk)
        a = max(0, end - n)
        out = y[a:end]
    else:
        a = int(np.argmax(e > top * 10 ** (-30 / 20)) * blk)
        out = y[a:a + n]
    out = np.array(out, dtype=np.float32)
    if len(out) < n:
        out = np.pad(out, ((0, n - len(out)), (0, 0)))
    f = max(1, len(out) // 5)
    if kind != "riser":
        out[-f:] *= np.linspace(1, 0, f)[:, None]
    else:
        out[:f] *= np.linspace(0, 1, f)[:, None]
    return out


def main(argv: list[str]) -> None:
    def opt(k, d=None):
        return argv[argv.index(k) + 1] if k in argv else d
    out = argv[0]
    os.makedirs(out, exist_ok=True)
    words = {"genre": opt("--genre", "electronic pop"), "key": opt("--key", ""), "bpm": opt("--bpm", "120")}
    kinds = opt("--kinds", "tap,whoosh,riser,impact").split(",")
    seeds = int(opt("--seeds", "3"))
    import mlx.core as mx
    from mlx_audio.music import load as load_music
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_music(opt("--model", MODEL))
    for kind in kinds:
        ask, length = ASK[kind]
        prompt = ask.format(**words)
        told = max(3.0, length + 1.5)
        for s in range(seeds):
            seed = 101 + 13 * s
            lat = compose._sample(model, prompt, told, 8, seed)
            y = compose._decode(model, lat, told)
            y = y if y.ndim == 2 else np.stack([y, y], axis=1)
            path = os.path.join(out, f"gen-{kind}-{s + 1}.wav")
            compose.write_wav(path, trim(y, length, kind))
            print(path, prompt, flush=True)
    del model
    mx.clear_cache()


if __name__ == "__main__":
    main(sys.argv[1:])
