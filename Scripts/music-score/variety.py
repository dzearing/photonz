"""How alike the takes of one music request are
(the-takes-one-request-returns-are-really-differe, 2026-12-10).

The user, 2026-12-10: "There are numerous redundant tracks". This measures
it, pair by pair inside each request, three ways:

* clap: cosine of the takes' LAION CLAP music embeddings (the
  music_audioset checkpoint), each take the mean of its 10 s windows. What a
  listener hears as the same sound: instruments, groove, production.
* chroma: cosine of the takes' mean chroma (librosa CQT chroma). The same
  key and chords.
* tempo: the takes' beat tempos, apart in per cent.

Two calibrations are printed beside them, so a number has something to be
read against: `self`, the two halves of the same take (a listener's "same
track" by definition), and `across`, takes of two different requests
(plainly different music). A pair is called a near copy when its clap is
above the bar (BAR below), which sits between those two.

    Scripts/music-score/variety.sh <group> [<group> ...] [--json out.json]

A group is one request's takes: a folder of WAVs, or a glob in quotes
("~/Library/Application Support/Photonz/Music/music-20261209-100203-?.wav").
"""
from __future__ import annotations

import functools
import glob
import itertools
import json
import os
import sys

import numpy as np

# A pair of takes above this CLAP cosine is a near copy, as alike as one
# track cut twice: the app's fits of one preset at two lengths scored 0.955
# to 0.99, two neighbouring genres' presets (dance and electronic, fun and
# energetic) 0.90 to 0.935 (queue/audits/2026-12-10-music-take-variety.md).
BAR = 0.94

CHECKPOINT_NAME = "music_audioset_epoch_15_esc_90.14.pt"


def checkpoint() -> str:
    found = glob.glob(os.path.expanduser(
        f"~/.cache/huggingface/hub/models--lukewys--laion_clap/snapshots/*/{CHECKPOINT_NAME}"))
    if found:
        return found[0]
    from huggingface_hub import hf_hub_download
    return hf_hub_download("lukewys/laion_clap", CHECKPOINT_NAME)


@functools.cache
def clap():
    import torch
    # LAION's own checkpoint from its own repo: it pickles numpy scalars, which
    # torch 2.6's weights_only default refuses.
    original = torch.load
    torch.load = functools.partial(original, weights_only=False)
    import laion_clap
    m = laion_clap.CLAP_Module(enable_fusion=False, amodel="HTSAT-base")
    m.load_ckpt(checkpoint(), verbose=False)
    torch.load = original
    return m


def load(path: str, sr: int) -> np.ndarray:
    import librosa
    y, _ = librosa.load(path, sr=sr, mono=True)
    return y.astype(np.float32)


def embed(y48: np.ndarray) -> np.ndarray:
    """The mean of the unit CLAP embeddings of `y48`'s 10 s windows (48 kHz
    mono), a window every 5 s, unit length."""
    w = 10 * 48_000
    if len(y48) < w:
        y48 = np.pad(y48, (0, w - len(y48)))
    starts = list(range(0, len(y48) - w + 1, w // 2)) or [0]
    batch = np.stack([y48[s:s + w] for s in starts])
    e = clap().get_audio_embedding_from_data(x=batch, use_tensor=False)
    e = e / np.linalg.norm(e, axis=1, keepdims=True)
    m = e.mean(axis=0)
    return m / np.linalg.norm(m)


def chroma(y22: np.ndarray) -> np.ndarray:
    import librosa
    c = librosa.feature.chroma_cqt(y=y22, sr=22_050).mean(axis=1)
    return c / (np.linalg.norm(c) + 1e-12)


def tempo(y22: np.ndarray) -> float:
    import librosa
    t, _ = librosa.beat.beat_track(y=y22, sr=22_050)
    return float(np.atleast_1d(t)[0])


def describe(path: str) -> dict:
    y48 = load(path, 48_000)
    y22 = load(path, 22_050)
    half = len(y48) // 2
    return {"file": path, "clap": embed(y48), "chroma": chroma(y22), "tempo": tempo(y22),
            "halves": float(embed(y48[:half]) @ embed(y48[half:])) if half >= 10 * 48_000 else None}


def pair(a: dict, b: dict) -> dict:
    return {"a": os.path.basename(a["file"]), "b": os.path.basename(b["file"]),
            "clap": round(float(a["clap"] @ b["clap"]), 3),
            "chroma": round(float(a["chroma"] @ b["chroma"]), 3),
            "tempoApart": round(abs(a["tempo"] - b["tempo"]) / max(a["tempo"], b["tempo"], 1e-6) * 100, 1)}


def groups_of(args: list[str]) -> list[tuple[str, list[str]]]:
    """Each group's name (its folder, or its glob) and its files."""
    out = []
    for a in args:
        a = os.path.expanduser(a)
        files = sorted(glob.glob(os.path.join(a, "*.wav"))) if os.path.isdir(a) else sorted(glob.glob(a))
        if len(files) >= 2:
            out.append((os.path.basename(a.rstrip("/")).replace("?", "").replace("*", ""), files))
    return out


def report(groups: list[tuple[str, list[str]]]) -> dict:
    described = [[describe(f) for f in g] for _, g in groups]
    rows = []
    for (name, _), g in zip(groups, described):
        pairs = [pair(a, b) for a, b in itertools.combinations(g, 2)]
        rows.append({"request": name, "takes": [os.path.basename(d["file"]) for d in g], "pairs": pairs,
                     "meanClap": round(float(np.mean([p["clap"] for p in pairs])), 3),
                     "meanChroma": round(float(np.mean([p["chroma"] for p in pairs])), 3),
                     "nearCopies": sum(p["clap"] > BAR for p in pairs)})
    selves = [d["halves"] for g in described for d in g if d["halves"] is not None]
    # Across: each request's first take against the next request's first take.
    across = [float(a[0]["clap"] @ b[0]["clap"]) for a, b in zip(described, described[1:] + described[:1])
              if a is not b]
    allpairs = [p for r in rows for p in r["pairs"]]
    return {"bar": BAR, "requests": rows,
            "summary": {"requests": len(rows), "pairs": len(allpairs),
                        "meanClap": round(float(np.mean([p["clap"] for p in allpairs])), 3) if allpairs else None,
                        "medianClap": round(float(np.median([p["clap"] for p in allpairs])), 3) if allpairs else None,
                        "maxClap": round(float(max(p["clap"] for p in allpairs)), 3) if allpairs else None,
                        "meanChroma": round(float(np.mean([p["chroma"] for p in allpairs])), 3) if allpairs else None,
                        "meanTempoApart": round(float(np.mean([p["tempoApart"] for p in allpairs])), 1) if allpairs else None,
                        "nearCopies": sum(r["nearCopies"] for r in rows),
                        "requestsWithANearCopy": sum(1 for r in rows if r["nearCopies"]),
                        "selfMedian": round(float(np.median(selves)), 3) if selves else None,
                        "selfP10": round(float(np.percentile(selves, 10)), 3) if selves else None,
                        "acrossMedian": round(float(np.median(across)), 3) if len(across) > 1 else None,
                        "acrossP90": round(float(np.percentile(across, 90)), 3) if len(across) > 1 else None}}


if __name__ == "__main__":
    args = sys.argv[1:]
    out = None
    if "--json" in args:
        i = args.index("--json")
        out = args[i + 1]
        del args[i:i + 2]
    r = report(groups_of(args))
    for row in r["requests"]:
        print(f"{row['request']:<28} takes {len(row['takes'])}  clap {row['meanClap']:.3f}  "
              f"chroma {row['meanChroma']:.3f}  near copies {row['nearCopies']}/{len(row['pairs'])}", flush=True)
    s = r["summary"]
    print(json.dumps(s, indent=1))
    if out:
        with open(out, "w") as fh:
            json.dump(r, fh, indent=1)
