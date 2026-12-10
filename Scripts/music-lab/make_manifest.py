"""Writes the listening page's manifest from the takes in the work folder, and
cuts the real reference excerpts (about 10 s each).

Run: venv/bin/python Scripts/music-lab/make_manifest.py <work dir> <manifest.json>
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).parent))
from measure import load  # noqa: E402

REAL = {
    "piano": (["Piano.mf.C3.aiff", "Piano.mf.C4.aiff", "Piano.mf.E5.aiff"], 3.3,
              "Real grand piano, single notes C3, C4, E5 at mf (University of Iowa samples, free for any use)"),
    "strings": (["Cello.arco.mf.sulG.B2A3.aiff"], 10.0, "Real cello, bowed scale at mf (University of Iowa samples)"),
    "guitar": (["Guitar.mf.sulD.C4Ab4.stereo.aif"], 10.0, "Real classical guitar, plucked scale at mf (University of Iowa samples)"),
    "bass": (["Bass.pizz.mf.sulA.C2B2.aiff"], 10.0,
             "Real double bass, plucked (no free electric bass recording found; University of Iowa samples)"),
    "drums": (["Rock_beat.wav"], 10.0, "Real drum kit, rock beat (Krol111, Wikimedia Commons, CC BY-SA 3.0)"),
}


def cut_real(work: Path) -> dict[str, Path]:
    out = work / "real-cut"
    out.mkdir(exist_ok=True)
    made = {}
    for name, (files, each, _) in REAL.items():
        parts = []
        for f in files:
            y = load(work / "real" / f)
            # Start at the first sound.
            a = int(np.argmax(np.abs(y) > np.abs(y).max() * 0.05))
            parts.append(y[max(0, a - 2205): a + int(each * 44100)])
        y = np.concatenate(parts)
        y = (y / (np.abs(y).max() + 1e-9) * 0.7).astype(np.float32)
        p = out / f"{name}-real.wav"
        sf.write(str(p), np.stack([y, y], 1), 44100, subtype="PCM_24")
        made[name] = p
    return made


def took(work: Path, sub: str, logname: str, key: str, field: str):
    p = work / sub / logname
    if not p.exists():
        return None
    d = json.loads(p.read_text())
    return (d.get(key) or {}).get(field)


def main(work: Path, manifest: Path) -> None:
    real = cut_real(work)
    riffs = []
    order = ["piano", "lead", "bass", "strings", "guitar", "drums"]
    for name in order:
        takes = [{"id": "plain", "label": "Plain synth (the MIDI as written)", "kind": "plain",
                  "wav": str(work / "plain" / f"{name}-plain.wav"),
                  "note": "Every repeat of a note is the same waveform. This is what the models were given."}]
        for s in (40, 60):
            takes.append({"id": f"sa3-{s}", "label": f"Stable Audio 3, noise {s / 100:.1f}", "kind": "model",
                          "wav": str(work / "sa3" / f"{name}-sa3-s{s}.wav"),
                          "took_s": took(work, "sa3", "sa3-log.json", f"{name}-sa3-s{s}.wav", "wall_s"),
                          "note": "Re-performs the plain render's audio under a prompt naming the instrument."})
        ls = work / "livesynth" / f"{name}-livesynth-clone.wav"
        kind = "clone" if ls.exists() else "text"
        ls = work / "livesynth" / f"{name}-livesynth-{kind}.wav"
        if ls.exists():
            takes.append({"id": "livesynth", "label": "LiveSynth" + (" (cloned from the real recording)" if kind == "clone" else ""),
                          "kind": "model", "wav": str(ls),
                          "took_s": took(work, "livesynth", "livesynth-log.json", ls.name, "render_s"),
                          "note": "Plays the MIDI notes; no pitch bends, no drums."})
        takes.append({"id": "mrt2", "label": "Magenta RealTime 2", "kind": "model",
                      "wav": str(work / "mrt" / f"{name}-mrt-base.wav"),
                      "took_s": took(work, "mrt", "mrt-base-log.json", f"{name}-mrt-base.wav", "render_s"),
                      "note": "Fed the notes 25 frames a second with a style prompt; no pitch bends."})
        for k, lab in (("ctx", "with a real recording as context"), ("noctx", "MIDI instrument only")):
            ctx_note = "the plain synth as context" if (name == "lead" and k == "ctx") else lab
            takes.append({"id": f"spansynth-{k}", "label": f"SpanSynth-Edit, {ctx_note}", "kind": "model",
                          "wav": str(work / "spansynth" / f"{name}-spansynth-{k}.wav"),
                          "took_s": took(work, "spansynth", "spansynth-log.json", f"{name}-spansynth-{k}.wav", "process_s"),
                          "note": "Renders the MIDI; timbre from the audio around it or from the MIDI program."})
        if name in real:
            takes.append({"id": "real", "label": "Real recording (reference)", "kind": "real",
                          "wav": str(real[name]), "note": REAL[name][2]})
        riffs.append({"name": name, "takes": takes})
    manifest.write_text(json.dumps({
        "title": "Music lab: MIDI riffs re-performed by AI",
        "intro": ("Six short riffs written as MIDI, each played plainly by a basic synth, then re-performed by every "
                  "model that runs on this Mac, with a real recording of a similar instrument for reference. Press "
                  "<b>Blind</b> to hide names and numbers and shuffle the order; <b>Reveal</b> shows them again. "
                  "Numbers under each take: <b>&gt;8k</b> is the share of energy above 8 kHz (higher is brighter), "
                  "<b>cut-40</b> the highest frequency within 40 dB of the mids, <b>on time</b> how many note starts "
                  "land within 10 ms of the MIDI once a constant delay is taken off, <b>in tune</b> how many notes are "
                  "within 10 cents, <b>repeat variation</b> how different two plays of the same note sound (0 means "
                  "identical). Audio here is AAC 256 kbps; every number was measured on the full quality WAV. "
                  "Verdict: <code>queue/audits/2026-12-10-music-lab.md</code>."),
        "riffs": riffs}, indent=1))
    print(manifest)


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
