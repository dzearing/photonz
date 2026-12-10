"""Candidate: SpanSynth-Edit (arXiv 2609.25546; code and weights Apache 2.0,
huggingface.co/mimbres/spansynth-edit) playing each riff's MIDI.

It renders a region of a recording from MIDI (the instrument is the MIDI
program; channel 10 is drums), taking its timbre from the audio around the
region. Two ways per riff:
  ctx    5.12 s of a real recording of the instrument (the page's reference;
         the plain synth for the synth lead) then the riff's region.
  noctx  the same, with the audio context dropped: the MIDI program alone.
At most 20.48 s per run. Output is 48 kHz mono, written as stereo.

Run: venv-spansynth/bin/python Scripts/music-lab/run_spansynth.py <riffs dir> <real dir> <plain dir> <out dir>
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))
from riffs import RIFFS  # noqa: E402

CTX = 5.12
CONTEXT = {
    "piano": "Piano.mf.C4.aiff",
    "strings": "Cello.arco.mf.sulG.B2A3.aiff",
    "guitar": "Guitar.mf.sulD.C4Ab4.stereo.aif",
    "bass": "Bass.pizz.mf.sulA.C2B2.aiff",
    "drums": "Rock_beat.wav",
    "lead": None,  # the plain synth itself
}


def context_audio(name: str, real: Path, plain: Path, seconds: float, sr: int = 48000) -> np.ndarray:
    import librosa
    f = CONTEXT[name]
    src = plain / f"{name}-plain.wav" if f is None else real / f
    y, s = sf.read(str(src), always_2d=True)
    y = y.mean(1)
    if s != sr:
        y = librosa.resample(y, orig_sr=s, target_sr=sr)
    # The loudest 5.12 s, so the context is the instrument playing.
    n = int(CTX * sr)
    if len(y) > n:
        hop = sr // 10
        e = np.array([np.mean(y[i:i + n] ** 2) for i in range(0, len(y) - n, hop)])
        a = int(np.argmax(e)) * hop
        y = y[a:a + n]
    y = np.pad(y, (0, n - len(y)))
    y = y / (np.abs(y).max() + 1e-9) * 0.5
    return np.concatenate([y, np.zeros(int(seconds * sr))])


def main(riffs: Path, real: Path, plain: Path, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    tmp = out / "tmp"
    tmp.mkdir(exist_ok=True)
    exe = Path(sys.executable).parent / "spansynth-edit"
    log = {}
    for r in RIFFS:
        secs = min(r.seconds + 1.5, 20.48 - CTX)
        audio = context_audio(r.name, real, plain, secs)
        ctx_wav = tmp / f"{r.name}-ctx.wav"
        sf.write(str(ctx_wav), audio, 48000)
        for kind in ("ctx", "noctx"):
            res = tmp / f"{r.name}-{kind}"
            shutil.rmtree(res, ignore_errors=True)
            cmd = [str(exe), "synthesize", "--audio", str(ctx_wav), "--midi", str(riffs / f"{r.name}.mid"),
                   "--midi-offset", f"{CTX}", "--duration", f"{min(20.48, CTX + secs):.2f}",
                   "--edit-start", f"{CTX}", "--edit-end", f"{CTX + secs:.2f}", "--device", "mps",
                   "--output", str(res)]
            if kind == "noctx":
                cmd.append("--drop-context-audio")
            t0 = time.time()
            p = subprocess.run(cmd, capture_output=True, text=True)
            took = time.time() - t0
            if p.returncode != 0:
                print(p.stdout[-3000:], p.stderr[-3000:])
                raise SystemExit(p.returncode)
            # output.wav is the whole crop (context then the generated
            # region); generated.wav is the region alone.
            gen = res / "generated.wav"
            if not gen.exists():
                print(p.stdout[-2000:])
                raise SystemExit("no output")
            wavs = [gen]
            y, s = sf.read(str(gen), always_2d=True)
            y = y.mean(1)
            y = (y / (np.abs(y).max() + 1e-9) * 0.7).astype(np.float32)
            dst = out / f"{r.name}-spansynth-{kind}.wav"
            sf.write(str(dst), np.stack([y, y], 1), s, subtype="PCM_24")
            log[dst.name] = {"process_s": round(took, 1), "context": CONTEXT[r.name] or "plain synth",
                             "model_out": wavs[0].name}
            print(dst.name, log[dst.name], flush=True)
    (out / "spansynth-log.json").write_text(json.dumps(log, indent=1))


if __name__ == "__main__":
    main(*(Path(a) for a in sys.argv[1:5]))
