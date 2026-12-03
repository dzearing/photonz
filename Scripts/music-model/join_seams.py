"""Every join in an exported edit's music, measured for a click against the
music it was cut from, with the study's own seam measure (`stems.seam_db`):
0 dB or under is a join the ear cannot find.

    <music tools python> Scripts/music-model/join_seams.py <export.mp4> <source audio> \\
        --joins 1.875,3.75 --sources 1.875:0,1.875:0

`--joins` are where the joins land in the export (seconds); `--sources` say,
for each, where the music before it ends and where the music after it starts
in the source (seconds). Beside the export's reading it prints the same joins
butted together (the source's stretches laid end to end with no crossing),
which is what every join played as before `MusicJoinSeam`.

Needs ffmpeg to read the export and the source (any format it reads).
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stems  # noqa: E402

SR = stems.SR


def decode(path: str, seconds: float | None = None) -> np.ndarray:
    """(samples, 2) float64 at 44.1 kHz."""
    cmd = ["ffmpeg", "-v", "error", "-i", path, "-vn", "-ac", "2", "-ar", str(SR), "-f", "f32le"]
    if seconds:
        cmd += ["-t", str(seconds)]
    raw = subprocess.run(cmd + ["-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype="<f4").reshape(-1, 2).astype(np.float64)


def butted(source: np.ndarray, joins: list[float], sources: list[tuple[float, float]], length: float) -> np.ndarray:
    """The source's stretches laid end to end with nothing at the joins: from
    0 to the first join, then from each join's source start to the next."""
    spans = []
    at = 0.0
    start = 0.0
    for j, (_, s) in zip(joins, sources):
        spans.append((int(start * SR), int((start + j - at) * SR)))
        at, start = j, s
    spans.append((int(start * SR), int((start + length - at) * SR)))
    return np.concatenate([source[a:b] for a, b in spans])


def aligned(out: np.ndarray, like: np.ndarray, most: int = 4410) -> tuple[np.ndarray, int]:
    """`out` moved to line up with `like`: an AAC export reads 2112 samples
    late (the encoder's priming) wherever the reader does not trim it."""
    n = min(len(out), len(like)) - 2 * most
    a, b = out[:, 0], like[most:most + n, 0]
    lag = max(range(-most, most + 1), key=lambda k: float(np.dot(a[most + k:most + k + n], b)))
    return (out[lag:] if lag >= 0 else np.concatenate([np.zeros((-lag, 2)), out])), lag


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("export")
    ap.add_argument("source")
    ap.add_argument("--joins", required=True)
    ap.add_argument("--sources", required=True)
    a = ap.parse_args()
    joins = [float(v) for v in a.joins.split(",")]
    sources = [tuple(float(x) for x in v.split(":")) for v in a.sources.split(",")]
    take = decode(a.source)
    out = decode(a.export)
    length = joins[-1] + 1.0
    hard = butted(take, joins, sources, length)
    out, lag = aligned(out, hard)
    at = [int(j * SR) for j in joins]
    src = [(int(e * SR), int(s * SR)) for e, s in sources]
    result = {"exported": stems.seam_db(out, at, take, src), "butted": stems.seam_db(hard, at, take, src),
              "joins": joins, "exportLagSamples": lag}
    print(json.dumps(result))


if __name__ == "__main__":
    main()
