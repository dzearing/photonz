"""Candidate: Magenta RealTime 2 (google/magenta-realtime-2; Apache 2.0 code,
CC BY 4.0 weights; MLX build from the magenta-rt package) playing each riff.

MRT2 takes notes as a 128 slot vector per 40 ms frame (0 off, 1 held, 2 new
note) plus one drum hit flag per frame, and a style prompt that sets the
sound. It streams one frame per call, so the riff is fed frame by frame with
the model's state carried along. A second of silence goes first so the model
settles, and is cut off. Pitch bends cannot be expressed, so the lead's slides
are lost. Output is 48 kHz stereo.

Run (MAGENTA_HOME pointing at the downloaded models):
  venv-mrt/bin/python Scripts/music-lab/run_mrt.py <out dir> [model] [cfg_notes] [temperature]
"""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))
from riffs import RIFFS, Riff  # noqa: E402

FPS = 25
LEAD_IN = 25  # frames of silence before the riff


def frames_for(r: Riff) -> tuple[np.ndarray, np.ndarray]:
    n = int(np.ceil((r.seconds + 1.5) * FPS))
    notes = np.zeros((n, 128), dtype=np.int32)
    drums = np.zeros(n, dtype=np.int32)
    for nt in r.notes:
        a = int(round(r.beat_s(nt.start) * FPS))
        b = max(a + 1, int(round(r.beat_s(nt.start + nt.length) * FPS)))
        if r.drums:
            if a < n:
                drums[a] = 1
            continue
        notes[a:b, nt.pitch] = np.maximum(notes[a:b, nt.pitch], 1)
        if a < n:
            notes[a, nt.pitch] = 2
    return notes, drums


def main(out: Path, model: str = "mrt2_base", cfg_notes: float = 1.0, temperature: float = 1.1) -> None:
    from magenta_rt import MagentaRTStdMlxfn
    from magenta_rt.config import DRUM_PIANOROLL, MUSICCOCA, PIANOROLL_WITH_ONSETS
    out.mkdir(parents=True, exist_ok=True)
    t0 = time.time()
    mrt = MagentaRTStdMlxfn(size=model, temperature=temperature, top_k=40,
                            cfg_scales={"musiccoca": 3.0, "notes": cfg_notes, "drums": 1.0})
    log = {"model": model, "cfg_notes": cfg_notes, "temperature": temperature, "load_s": round(time.time() - t0, 1)}
    tag = f"mrt-{model.split('_')[-1]}"
    for r in RIFFS:
        style = mrt.embed_style(f"solo {r.instrument}" if not r.instrument.startswith("solo") else r.instrument,
                                use_mapper=True)
        notes, drums = frames_for(r)
        state = None
        chunks = []
        t1 = time.time()
        silent = np.zeros(128, dtype=np.int32)
        for i in range(LEAD_IN + len(notes)):
            j = i - LEAD_IN
            nv = silent if j < 0 else notes[j]
            dv = 0 if j < 0 else int(drums[j])
            cond = {MUSICCOCA.key: style, PIANOROLL_WITH_ONSETS.key: nv.tolist(), DRUM_PIANOROLL.key: [dv]}
            wav, state = mrt.generate(conditioning=cond, frames=1, state=state)
            chunks.append(np.asarray(wav.samples))
        took = time.time() - t1
        y = np.concatenate(chunks, 0)
        sr = 48000
        y = y[LEAD_IN * sr // FPS:]
        peak = float(np.abs(y).max()) or 1.0
        y = (y / peak * 0.7).astype(np.float32)
        dst = out / f"{r.name}-{tag}.wav"
        sf.write(str(dst), y, sr, subtype="PCM_24")
        log[dst.name] = {"render_s": round(took, 1), "seconds": round(len(y) / sr, 2),
                         "realtime_x": round(len(y) / sr / took, 2)}
        print(dst.name, log[dst.name], flush=True)
    (out / f"{tag}-log.json").write_text(json.dumps(log, indent=1))


if __name__ == "__main__":
    a = sys.argv
    main(Path(a[1]), a[2] if len(a) > 2 else "mrt2_base", float(a[3]) if len(a) > 3 else 1.0,
         float(a[4]) if len(a) > 4 else 1.1)
