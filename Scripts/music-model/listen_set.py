"""The Listen round for music-sounds-crisp-and-open-our-processing-stops
(2026-12-10): the same takes, before and after, as a finished video would
carry them.

    $PY Scripts/music-model/listen_set.py <out dir> <head master.py> genre[,genre...]

Each genre (its words, tempo and build read from MusicGenre.swift) is made
once by the app's own pipeline up to the master (compose.compose with
master=False: tells again, stretches and arranges as the app does), then
mastered three ways:

  before/   the master as it was (the file given, git HEAD's master.py),
            through AAC at 128 kbps, the rate the export used to write
  after/    today's master (the range keep), through AAC at 256 kbps
  open/     today's master with the open top (master.TOP_CUT_MOST = -4),
            through AAC at 256 kbps

and measured with stage_study.metrics into <out dir>/listen.json.
"""
from __future__ import annotations

import importlib.util
import json
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compose  # noqa: E402
import master as mastering  # noqa: E402
import split  # noqa: E402
import stage_study  # noqa: E402

SWIFT = os.path.join(HERE, "..", "..", "Sources", "PhotonzCore", "MusicGenre.swift")


def genre(gid: str) -> tuple[str, float | None, bool]:
    """A genre's words, tempo and whether it builds, as MusicGenre.swift says."""
    src = open(SWIFT).read()
    m = re.search(r'MusicGenre\(id: "' + re.escape(gid) + r'".*?words: (.*?),\s*bpm: (nil|[0-9.]+)(.*?)\)', src, re.S)
    if m is None:
        raise SystemExit(f"no genre {gid}")
    words = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(1)))
    bpm = None if m.group(2) == "nil" else float(m.group(2))
    builds = "builds: false" not in m.group(3)
    return words, bpm, builds


def load_head(path: str):
    spec = importlib.util.spec_from_file_location("master_head", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


if __name__ == "__main__":
    out, head_path, genres = sys.argv[1], sys.argv[2], sys.argv[3].split(",")
    head = load_head(head_path)
    for d in ("before", "after", "open"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    found = json.load(open(os.path.join(out, "listen.json"))) if os.path.exists(os.path.join(out, "listen.json")) else {}
    from mlx_audio.music import load as load_music
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_music(os.environ["PHOTONZ_MUSIC_MODEL"])
    stems = os.environ.get("PHOTONZ_STEMS_MODEL", "")
    for gid in genres:
        words, bpm, builds = genre(gid)
        seconds = 30.0
        peak = 20.0 if builds else None
        splitter = split.Splitter(stems) if split.available(stems) else None
        takes = compose.compose(model, words, seconds, bpm, peak, seed=11, takes=1, master=False, split=splitter)
        t = takes[0]
        plan = t.get("plan") or []
        kw = dict(plan=plan or None, steady=peak is None and not plan, words=words,
                  parts=(lambda y: compose.parts_of(y, splitter)) if splitter is not None else None)
        at = None if plan else t["peak"]
        row = {"words": words, "bpm": bpm, "builds": builds}
        for name, mod, rate, top in (("before", head, 128_000, None), ("after", mastering, 256_000, None),
                                     ("open", mastering, 256_000, -4.0)):
            mastering.TOP_CUT_MOST = top
            y, done = mod.master(t["audio"], at, **kw)
            mastering.TOP_CUT_MOST = None
            path = os.path.join(out, name, f"{gid}.wav")
            stage_study.write(path, stage_study.two(y))
            heard = stage_study.aac(path, rate)
            # What the export carries, back as WAV: the side the page plays.
            stage_study.write(path, heard)
            row[name] = {**stage_study.metrics(heard), "short": done.get("short"), "lufsMaster": done.get("lufs")}
        if splitter is not None:
            splitter.close()
        row["raw"] = stage_study.metrics(stage_study.two(t["audio"]))
        found[gid] = row
        print(gid, json.dumps({k: row[k] for k in ("raw", "before", "after", "open")}), flush=True)
        with open(os.path.join(out, "listen.json"), "w") as fh:
            json.dump(found, fh, indent=1)
