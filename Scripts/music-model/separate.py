"""Splits a finished take into stems with Demucs (MIT, Meta: htdemucs is
drums, bass, other and vocals; htdemucs_6s adds guitar and piano), on the
Mac's GPU, and writes one WAV per stem beside a stems.json that says what
was done and how long it took.

    Scripts/music-model/stems.sh separate <take.wav> <out folder> [--model htdemucs] [--exact]

The stems Demucs answers never add back to the take exactly (they are each
a separate guess). With --exact whatever is left over (take minus the sum)
goes into the "other" stem, so the stems sum back to the take to the
sample; the size of that remainder is written either way (`residualDb`, the
remainder's level under the take's).

Torch and Demucs are not in the app's music tools: stems.sh runs this in its
own pinned environment, the way Scripts/music-score/score.sh runs the score.
"""
from __future__ import annotations

import argparse
import json
import os
import resource
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import stems as ST  # noqa: E402


def separate(y: np.ndarray, model_name: str = "htdemucs", device: str | None = None) -> tuple[dict, dict]:
    """`y` (samples, 2) float at 44.1 kHz. Answers {stem: (samples, 2)} and
    what it took (seconds, device, model)."""
    import torch
    from demucs.apply import apply_model
    from demucs.pretrained import get_model

    dev = device or ("mps" if torch.backends.mps.is_available() else "cpu")
    t0 = time.time()
    model = get_model(model_name)
    model.eval()
    loaded = time.time() - t0
    wav = torch.tensor(np.ascontiguousarray(y.T), dtype=torch.float32)
    ref = wav.mean(0)
    mean, std = ref.mean(), ref.std() + 1e-8
    t1 = time.time()
    with torch.no_grad():
        out = apply_model(model, ((wav - mean) / std)[None], device=dev, split=True, overlap=0.25, shifts=1, progress=False)[0]
    out = out * std + mean
    ran = time.time() - t1
    parts = {name: out[i].cpu().numpy().T.astype(np.float64) for i, name in enumerate(model.sources)}
    # Demucs adds the take's mean back to every stem; the stems should carry
    # it once, not once each.
    for name in list(parts)[1:]:
        parts[name] = parts[name] - float(mean)
    return parts, {"model": model_name, "device": dev, "loadS": round(loaded, 2), "runS": round(ran, 2)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("take")
    ap.add_argument("out")
    ap.add_argument("--model", default="htdemucs")
    ap.add_argument("--exact", action="store_true")
    ap.add_argument("--device")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    y = ST.read_wav(a.take)
    parts, did = separate(y, a.model, a.device)
    did["residualDb"] = ST.residual_db(y, parts)
    if a.exact:
        parts = ST.exact(y, parts)
    for name, s in parts.items():
        ST.write_wav(os.path.join(a.out, f"{name}.wav"), s)
    did.update(take=os.path.abspath(a.take), seconds=round(len(y) / ST.SR, 2), stems=list(parts),
               exact=a.exact, peakRssMb=round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e6, 1))
    json.dump(did, open(os.path.join(a.out, "stems.json"), "w"), indent=1)
    print(json.dumps(did))


if __name__ == "__main__":
    main()
