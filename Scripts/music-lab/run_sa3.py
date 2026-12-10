"""Candidate: Stable Audio 3 medium re-performing the plain render (audio to audio).

Uses Stability's own MLX pipeline (github.com/Stability-AI/stable-audio-3,
optimized/mlx, MIT code; weights from stabilityai/stable-audio-3-optimized,
ungated, Stability AI Community License), which has the SAME-L encoder the
app's mlx-audio copy lacks. The plain render is encoded, mixed with noise at
level sigma, and denoised under a prompt naming the real instrument. Nothing
holds the notes in place except how much of the plain render survives the noise.

Run: venv/bin/python Scripts/music-lab/run_sa3.py <sa3 repo dir> <plain dir> <out dir> [sigmas...]
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
import time
from pathlib import Path

import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))
from riffs import RIFFS  # noqa: E402


def prompt(r) -> str:
    # The cello takes on the page were made before this guard, with "solo solo cello".
    lead = "" if r.instrument.startswith("solo") else "solo "
    return f"{lead}{r.instrument}, {r.bpm:g} BPM, studio recording, close mic, dry, high fidelity"


def main(repo: Path, plain: Path, out: Path, sigmas: list[float]) -> None:
    out.mkdir(parents=True, exist_ok=True)
    mlx = repo / "optimized" / "mlx"
    log = {}
    for r in RIFFS:
        src = plain / f"{r.name}-plain.wav"
        secs = sf.info(str(src)).duration
        for s in sigmas:
            dst = out / f"{r.name}-sa3-s{int(s * 100):02d}.wav"
            t0 = time.time()
            p = subprocess.run([sys.executable, "scripts/sa3_mlx.py", "--prompt", prompt(r), "--dit", "medium",
                                "--decoder", "same-l", "--init-audio", str(src), "--init-noise-level", str(s),
                                "--seconds", f"{secs:.2f}", "--seed", "1", "--out", str(dst)],
                               cwd=mlx, capture_output=True, text=True)
            took = time.time() - t0
            m = re.search(r"done\s+([\d.]+)s wall", p.stdout)
            if p.returncode != 0:
                print(p.stdout[-2000:], p.stderr[-2000:])
                raise SystemExit(p.returncode)
            log[dst.name] = {"prompt": prompt(r), "sigma": s, "wall_s": float(m.group(1)) if m else None,
                             "process_s": round(took, 1)}
            print(dst.name, log[dst.name])
    (out / "sa3-log.json").write_text(json.dumps(log, indent=1))


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), [float(x) for x in sys.argv[4:]] or [0.4, 0.6, 0.8])
