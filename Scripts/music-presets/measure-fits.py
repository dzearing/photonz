"""Measures the music presets as a person hears them under an edit: each
preset fitted to 15, 30, 45 and 60 s by the app's own fit and render
(MusicPresetFitStudyTests writes them), read against the presets' bar.

    PHOTONZ_PRESET_FITS=<dir> PHOTONZ_TEST_ONE_RUN=1 Scripts/test.sh --filter MusicPresetFitStudy
    <music tools python> Scripts/music-presets/measure-fits.py <dir> [--json out.json]

Per fit: integrated loudness and true peak, the rise into the moment (the 2 s
after it over the 4 s before, as the master measures a drop), how far the
sound ends from the edit's end in beats, whether the ending rings out (no cut
off note), the key held across it (coherence), and the worst click at a join
(the biggest sample step within 5 ms of a join, over the same at that moment
of the source: 1 means the join adds nothing the music does not have).
"""
from __future__ import annotations

import json
import os
import sys
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import coherence  # noqa: E402
import compose  # noqa: E402
import master  # noqa: E402
import shape  # noqa: E402


def read(path: str) -> np.ndarray:
    """Samples first: (n, channels)."""
    with wave.open(path) as w:
        raw = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).reshape(-1, w.getnchannels())
    return raw.astype(np.float32) / 32768.0


_SOURCES: dict[str, np.ndarray] = {}


def source_steps(folder: str, name: str) -> np.ndarray:
    """The sample steps of a preset's own audio, decoded from the app's
    resources the way the app reads it."""
    if name not in _SOURCES:
        import subprocess
        repo = os.path.abspath(os.path.join(HERE, "..", ".."))
        wav = os.path.join(folder, "source-" + os.path.splitext(name)[0] + ".wav")
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", os.path.join(repo, "Resources", "MusicPresets", name), wav],
                       check=True)
        _SOURCES[name] = np.abs(np.diff(read(wav).mean(axis=1)))
    return _SOURCES[name]


def measure(folder: str) -> list[dict]:
    fits = json.load(open(os.path.join(folder, "fits.json")))
    out = []
    for f in fits:
        y = read(os.path.join(folder, f["file"]))
        sr = compose.SAMPLE_RATE
        beat = 60.0 / f["bpm"] if f.get("bpm") else 1.0
        ends = compose.sound_ends(y)
        mono = y.mean(axis=1)
        steps = np.abs(np.diff(mono))

        def step_near(t: float) -> float:
            i = int(t * sr)
            w = steps[max(0, i - 220):i + 220]
            return float(w.max()) if len(w) else 0.0
        # A join against the fit's ordinary bar lines: a downbeat is the
        # biggest step in a bar anyway, so a join that reads like the
        # downbeats round it did not click.
        # Each join against the same moment in the source: a join onto a
        # final hit with its impact is a big step there too, and is no click.
        src = source_steps(folder, f["source"])

        def step_in_source(t: float) -> float:
            i = int(t * sr)
            w = src[max(0, i - 220):i + 220]
            return float(w.max()) if len(w) else 0.0
        joins = f["joins"]
        clicks = [round(step_near(j) / max(step_in_source(s), 1e-6), 2) for j, s in zip(joins, f["joinSources"])]
        # The master's measures take channels first (2, n), compose's and
        # shape's take samples first (n, 2): passing (n, 2) to the master
        # reads 661,500 channels and runs the Mac out of memory.
        ych = np.ascontiguousarray(y.T)
        rise = master.rise(ych, f["cueAt"])[0] if f.get("cueAt") else None
        jump = compose.jump_at(y, f["cueAt"]) if f.get("cueAt") else None
        c = coherence.measure(y)
        e = shape.ending(y)
        m = {
            "preset": f["preset"], "seconds": f["seconds"],
            "lufs": round(master.integrated(ych), 1), "truePeak": round(master.true_peak(ych), 1),
            "riseIntoCue": round(rise, 1) if rise is not None else None,
            "jumpAtCue": round(jump, 1) if jump is not None else None,
            "endMissBeats": round((f["seconds"] - ends) / beat, 2),
            "endingRings": bool(e.get("pass")),
            "keyShare": c.get("keyShare"), "key": c.get("mainKey"),
            "joins": len(f["joins"]), "worstClick": max(clicks) if clicks else 0.0,
            "sections": f["sections"],
        }
        m["pass"] = (abs(m["lufs"] + 14) <= 1.5 and m["truePeak"] <= -0.9 and m["endMissBeats"] <= 1.0
                     and m["endingRings"] and (m["jumpAtCue"] is None or m["jumpAtCue"] >= 3.0)
                     and m["worstClick"] <= 2.0)
        out.append(m)
    return out


def main() -> None:
    folder = sys.argv[1]
    rows = measure(folder)
    for m in rows:
        print(f"{m['preset']:16s} {m['seconds']:4.0f}s  {m['lufs']:6.1f} LUFS  tp {m['truePeak']:5.1f}  "
              f"jump {m['jumpAtCue'] if m['jumpAtCue'] is not None else '-':>5} (rise {m['riseIntoCue']})  end {m['endMissBeats']:5.2f} beats  "
              f"rings {'y' if m['endingRings'] else 'N'}  key {m['key']} {m['keyShare']}  joins {m['joins']} "
              f"click {m['worstClick']:4.2f}  {'PASS' if m['pass'] else 'fail'}")
    if "--json" in sys.argv:
        json.dump(rows, open(sys.argv[sys.argv.index("--json") + 1], "w"), indent=1)


if __name__ == "__main__":
    main()
