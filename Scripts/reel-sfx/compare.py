"""Which source of sound effects sits best in a song, measured.

    python3 -I Scripts/reel-sfx/compare.py <music.wav> <source name>=<glob> [...] [--json out.json]

Each glob is one source's effects, named <anything>-<kind>-<n>.wav (or with
--kind <kind> given per glob as name:kind=glob). Per effect, against the
music as a whole:

* key: how well the effect's pitch classes match the music's (cosine of the
  two chroma, 0 to 1; a noise or a click reads low whatever it is);
* tone: how far the effect's spectral shape (third octave bands, 100 Hz to
  12 kHz, each against the effect's own mean) is from the music's (dB RMS;
  lower is nearer the song's sound);
* bright: the effect's share above 4 kHz against the music's (dB; the reel
  bar is 6 or under);
* alike: the highest likeness to another effect of the same kind and source
  (normalised cross-correlation; 1.0 is the same sound twice).

Per source and kind, the means, so the three sources can be put side by side.
"""
from __future__ import annotations

import glob
import json
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure as M  # noqa: E402

SR = 44_100


def chroma(x: np.ndarray) -> np.ndarray:
    m = x.mean(axis=0)
    p = np.abs(np.fft.rfft(m * np.hanning(len(m)))) ** 2
    f = np.fft.rfftfreq(len(m), 1 / SR)
    keep = (f > 80) & (f < 5000)
    pc = np.round(12 * np.log2(f[keep] / 440.0)).astype(int) % 12
    c = np.bincount(pc, weights=p[keep], minlength=12)
    return c / max(np.linalg.norm(c), 1e-12)


def bands(x: np.ndarray) -> np.ndarray:
    m = x.mean(axis=0)
    p = np.abs(np.fft.rfft(m * np.hanning(len(m)))) ** 2
    f = np.fft.rfftfreq(len(m), 1 / SR)
    edges = 100 * 2 ** (np.arange(0, 21) / 3)  # 100 Hz to about 10 kHz in thirds
    out = []
    for a, b in zip(edges[:-1], edges[1:]):
        sel = (f >= a) & (f < b)
        out.append(10 * np.log10(p[sel].mean() + 1e-20) if sel.any() else -200)
    v = np.array(out)
    return v - v.mean()


def main(argv: list[str]) -> None:
    out_json = argv[argv.index("--json") + 1] if "--json" in argv else None
    argv = [a for i, a in enumerate(argv) if a != "--json" and (i == 0 or argv[i - 1] != "--json")]
    music = M.load(argv[0])
    mc, mb = chroma(music), bands(music)
    mt = M.top_share(music)
    rows = []
    for spec in argv[1:]:
        name, pattern = spec.split("=", 1)
        forced = None
        if ":" in name:
            name, forced = name.split(":", 1)
        files = sorted(glob.glob(pattern))
        clips = {}
        for f in files:
            kind = forced or (re.search(r"-(tap|whoosh|riser|impact)-\d+\.wav$", f) or [None, "other"])[1]
            x = M.load(f)
            clips.setdefault(kind, []).append((f, x))
        for kind, items in clips.items():
            for i, (f, x) in enumerate(items):
                others = [M.likeness(x, y) for j, (_, y) in enumerate(items) if j != i]
                rows.append({"source": name, "kind": kind, "file": os.path.basename(f),
                             "key": round(float(np.dot(chroma(x), mc)), 2),
                             "tone": round(float(np.sqrt(np.mean((bands(x) - mb) ** 2))), 1),
                             "bright": round(M.top_share(x) - mt, 1),
                             "alike": round(max(others), 2) if others else 0.0})
    summary = {}
    for r in rows:
        summary.setdefault((r["source"], r["kind"]), []).append(r)
    print(f"{'source':10s} {'kind':7s} {'n':>2s} {'key':>5s} {'tone':>5s} {'bright':>6s} {'alike':>5s}")
    table = []
    for (s, k), rs in sorted(summary.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        mean = lambda key: round(float(np.mean([r[key] for r in rs])), 2)  # noqa: E731
        line = {"source": s, "kind": k, "n": len(rs), "key": mean("key"), "tone": mean("tone"),
                "bright": mean("bright"), "worstBright": max(r["bright"] for r in rs), "alike": mean("alike")}
        table.append(line)
        print(f"{s:10s} {k:7s} {len(rs):2d} {line['key']:5.2f} {line['tone']:5.1f} {line['bright']:6.1f} {line['alike']:5.2f}")
    if out_json:
        json.dump({"effects": rows, "summary": table}, open(out_json, "w"), indent=1)


if __name__ == "__main__":
    main(sys.argv[1:])
