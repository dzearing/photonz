"""Today's genre words against the same words in Stability's tag format
(TrackType, VocalType, Genre, Instruments, Moods, BPM), measured on what the
model makes from each on the same seeds (music-sounds-crisp-and-open-our-
processing-stops, 2026-12-10).

    $PY Scripts/music-model/prompt_study.py <out dir> [seeds]

The tag prompts below are the genre's own words (MusicGenre.swift) sorted
into Stability's fields, nothing added: the question is the format, not new
words. Prints the mean of each measure per genre and format and writes the
raw takes (30 s, 8 steps, nothing after the model) for listening.
"""
from __future__ import annotations

import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose  # noqa: E402
import stage_study  # noqa: E402

TAGS = {
    "electronic": "TrackType: Music, VocalType: Instrumental, Genre: Modern Electronic, "
                  "Instruments: catchy synth hook, warm punchy synth bass, crisp drums, sidechained pads, "
                  "Moods: sleek, exciting, Key: major, BPM: 122",
    "epic": "TrackType: Music, VocalType: Instrumental, Genre: Epic Hybrid Trailer, "
            "Instruments: pulsing synth ostinato, big punchy hybrid drums, deep sub bass, wide modern synths, "
            "cinematic strings, risers, impacts, crisp ticking hi-hats, bright shimmering synth arpeggio, "
            "Moods: proud, uplifting, builds to a powerful climax, Key: major, BPM: 110",
    "piano": "TrackType: Music, VocalType: Instrumental, Genre: Minimal Solo Piano, "
             "Instruments: solo piano, repeating broken chord pattern, intimate close recording, "
             "Moods: calm, hopeful, gentle, steady, soft and clear, Key: major, BPM: 72",
    "ambient": "TrackType: Music, VocalType: Instrumental, Genre: Ambient, "
               "Instruments: soft warm sustained synth pads, airy textures, warm deep low pad, no drums, "
               "Moods: calm, soothing, spa-like, hopeful, slow, minimal, steady, Key: major",
    "dance": "TrackType: Music, VocalType: Instrumental, Genre: Dance Pop, House, "
             "Instruments: bright synth and piano chords, four on the floor kick, sidechained bouncy bass, "
             "claps, catchy bright lead, Moods: happy, euphoric, uplifting, polished production, "
             "Key: major, BPM: 124",
}


def today(genre: str) -> str:
    words, bpm, _ = stage_study.GENRES[genre]
    return words.strip() + (f", {round(bpm)} BPM" if bpm else "")


if __name__ == "__main__":
    out = sys.argv[1]
    seeds = [int(s) for s in (sys.argv[2].split(",") if len(sys.argv) > 2 else ["11", "18", "25"])]
    os.makedirs(out, exist_ok=True)
    from mlx_audio.music import load as load_music
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_music(os.environ["PHOTONZ_MUSIC_MODEL"])
    found: dict = {}
    keys = ["lufs", "lra", "crest", "over8k", "over12k", "over16k", "cut40"]
    print("| genre | format | " + " | ".join(keys) + " |\n|" + "---|" * (len(keys) + 2))
    for genre in TAGS:
        for fmt, prompt in (("today", today(genre)), ("tags", TAGS[genre])):
            rows = []
            for seed in seeds:
                y = compose._decode(model, compose._sample(model, prompt, 30.0, 8, seed), 30.0)
                stage_study.write(os.path.join(out, f"{genre}-{fmt}-{seed}.wav"), stage_study.two(y))
                rows.append(stage_study.metrics(stage_study.two(y)))
            mean = {k: round(float(np.mean([r[k] for r in rows])), 1) for k in keys}
            found.setdefault(genre, {})[fmt] = {"mean": mean, "takes": rows, "prompt": prompt}
            print(f"| {genre} | {fmt} | " + " | ".join(str(mean[k]) for k in keys) + " |", flush=True)
    with open(os.path.join(out, "prompts.json"), "w") as fh:
        json.dump(found, fh, indent=1)
