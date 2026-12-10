"""Candidate: LiveSynth (arXiv 2610.13054; code and weights MIT,
huggingface.co/KyungsuKim/LiveSynth) playing each riff's MIDI.

It takes the MIDI notes directly (no pitch bends, drums are dropped) plus a
timbre: a text description, or a reference recording of the instrument to
clone. Each tonal riff is played twice: timbre from text, and timbre cloned
from the real recording on the page (University of Iowa samples, free for any
use) where there is one. Output is 48 kHz mono; written as 48 kHz stereo WAV.

Run: venv-livesynth/bin/python Scripts/music-lab/run_livesynth.py <riffs dir> <real dir> <out dir>
"""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))

TEXT = {
    "piano": "grand piano",
    "lead": "analog mono synth lead",
    "bass": "electric bass guitar, fingered",
    "strings": "solo cello, legato bowing",
    "guitar": "steel string acoustic guitar",
}
CLONE = {
    "piano": "Piano.mf.C4.aiff",
    "strings": "Cello.arco.mf.sulG.B2A3.aiff",
    "guitar": "Guitar.mf.sulD.C4Ab4.stereo.aif",
    "bass": "Bass.pizz.mf.sulA.C2B2.aiff",
}


def main(riffs: Path, real: Path, out: Path) -> None:
    from livesynth import LiveSynth
    out.mkdir(parents=True, exist_ok=True)
    t0 = time.time()
    synth = LiveSynth.from_pretrained()
    log = {"load_s": round(time.time() - t0, 1), "device": str(synth.device), "sr": synth.sample_rate,
           "presets": synth.presets}
    print("loaded", log["load_s"], "s on", log["device"], "sr", synth.sample_rate)
    for name, words in TEXT.items():
        mid = riffs / f"{name}.mid"
        timbres = {"text": synth.embed_text(words)}
        if name in CLONE:
            timbres["clone"] = synth.embed_audio(str(real / CLONE[name]))
        for kind, emb in timbres.items():
            t1 = time.time()
            y = synth.render(str(mid), emb, tail=1.5, seed=1)
            took = time.time() - t1
            y = np.asarray(y, dtype=np.float32).reshape(-1)
            peak = float(np.abs(y).max()) or 1.0
            y = y / peak * 0.7
            dst = out / f"{name}-livesynth-{kind}.wav"
            sf.write(str(dst), np.stack([y, y], 1), synth.sample_rate, subtype="PCM_24")
            log[dst.name] = {"timbre": words if kind == "text" else CLONE[name], "render_s": round(took, 2),
                             "seconds": round(len(y) / synth.sample_rate, 2)}
            print(dst.name, log[dst.name])
    (out / "livesynth-log.json").write_text(json.dumps(log, indent=1))


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
