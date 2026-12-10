"""Where the music loses its top and its life, stage by stage
(music-sounds-crisp-and-open-our-processing-stops, 2026-12-10).

The same seeds, through the app's own pipeline, measured after every stage:
the model, the arrangement (aligned to the asked moment and played to the
plan), the stems (split and added back), the stretch that lands an ending,
the master's own stages (EQ, compressor, width, limiter), the 16 bit file and
the AAC the video carries. Each stage is written as a WAV beside the table so
any row can be heard.

    PY=~/Library/Application\\ Support/Photonz/Models/music-tools/env/bin/python
    $PY Scripts/music-model/stage_study.py <out dir> [genre ...]

Needs PHOTONZ_MUSIC_MODEL (and PHOTONZ_STEMS_MODEL for the stems) set the
way the app sets them. Prints one table per genre and writes stages.json.
"""
from __future__ import annotations

import json
import math
import os
import subprocess
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose  # noqa: E402
import master as mastering  # noqa: E402
import split  # noqa: E402

SR = 44_100

# The app's own words for each genre (MusicGenre.swift), its tempo, and
# whether it builds to a moment (a peak two thirds in, as a 30 s reel asks).
GENRES = {
    "electronic": ("modern electronic, one catchy synth hook, warm punchy synth bass, crisp drums, sidechained pads, "
                   "sleek and exciting, major key, instrumental", 122, True),
    "epic": ("epic modern hybrid trailer for a tech launch, pulsing synth ostinato, big punchy hybrid drums, "
             "deep sub bass, wide modern synths, a few cinematic strings, risers and impacts, "
             "builds layer by layer to a powerful climax, proud and uplifting, major key, "
             "crisp ticking hi-hats and a bright shimmering synth arpeggio from the first bar, instrumental", 110, True),
    "piano": ("minimal solo piano, one simple repeating broken chord pattern, soft and clear, calm and hopeful, "
              "major key, gentle and steady, intimate close recording, instrumental", 72, False),
    "ambient": ("calm soothing spa-like ambient background, soft warm sustained synth pads and airy textures, "
                "smooth long legato tones with gentle slow attacks, over a warm deep low pad, clean modern production, "
                "slow and minimal, steady and even, hopeful, major key, no drums, instrumental", None, False),
    "dance": ("uplifting modern dance pop with a house groove, happy and euphoric, bright major key synth and "
              "piano chords, four on the floor kick, sidechained, bouncy bass, claps, catchy bright lead, "
              "polished production, instrumental", 124, True),
}


def metrics(x: np.ndarray) -> dict:
    """(2, n) float: the intake's numbers (queue/audits/2026-12-10-music-
    fidelity-metrics.py) plus integrated loudness and the EBU loudness range."""
    m = x.mean(axis=0)
    rms = 20 * math.log10(math.sqrt(float(np.mean(m ** 2))) + 1e-12)
    b = int(0.05 * SR)
    seg = m[: len(m) // b * b].reshape(-1, b)
    crest = float(np.median(20 * np.log10(np.abs(seg).max(1) / (np.sqrt((seg ** 2).mean(1)) + 1e-12) + 1e-12)))
    n = 8192
    frames = m[: len(m) // n * n].reshape(-1, n) * np.hanning(n)
    P = (np.abs(np.fft.rfft(frames, axis=1)) ** 2).mean(0)
    f = np.fft.rfftfreq(n, 1 / SR)
    tot = P[f > 40].sum()
    share = {k: round(10 * math.log10(P[f > k * 1000].sum() / tot + 1e-15), 1) for k in (8, 12, 16)}
    ref = 10 * math.log10(P[(f > 200) & (f < 2000)].mean())
    db = 10 * np.log10(P + 1e-20)
    above = np.where((db > ref - 40) & (f > 2000))[0]
    steps = mastering._steps(x)
    return {"lufs": round(mastering.integrated(x, steps), 1), "lra": round(mastering.lra_of(steps), 1),
            "rms": round(rms, 1), "crest": round(crest, 1), "peak": round(20 * math.log10(np.abs(x).max() + 1e-12), 1),
            "over8k": share[8], "over12k": share[12], "over16k": share[16],
            "cut40": round(float(f[above[-1]]) / 1000, 1) if len(above) else 0.0}


def write(path: str, x: np.ndarray) -> None:
    pcm = (np.clip(x.T, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(SR)
        out.writeframes(pcm.tobytes())


def read(path: str) -> np.ndarray:
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype="<f4").astype(np.float64).reshape(-1, 2).T


def aac(path: str, rate: int) -> np.ndarray:
    """`path` through Apple's AAC encoder at `rate` (the encoder the app's
    export uses), read back."""
    out = path[:-4] + f"-aac{rate // 1000}.m4a"
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", str(rate), "-s", "0", path, out], check=True)
    return read(out)


def two(y: np.ndarray) -> np.ndarray:
    x = y.T if y.ndim == 2 else np.stack([y, y])
    return x.astype(np.float64)


def study(model, genre: str, folder: str, seed: int, seconds: float = 30.0) -> list[dict]:
    words, bpm, builds = GENRES[genre]
    peak = round(seconds * 2 / 3, 2) if builds else None
    stems_model = os.environ.get("PHOTONZ_STEMS_MODEL", "")
    splitter = split.Splitter(stems_model) if split.available(stems_model) else None
    rows: list[dict] = []
    os.makedirs(folder, exist_ok=True)

    def stage(name: str, x: np.ndarray, note: str = "") -> np.ndarray:
        write(os.path.join(folder, f"{genre}-{len(rows):02d}-{name}.wav"), x)
        rows.append({"stage": name, "note": note, **metrics(x)})
        return x

    prompt = words.strip() + (f", {round(bpm)} BPM" if bpm else "")
    planned = peak is not None
    lead = compose.lead_for(seconds, planned, bpm, peak)
    told = seconds + (compose.TAIL if planned else compose.RING_OUT) + lead
    latents = compose._sample(model, prompt, told, 8, seed)
    raw = compose._decode(model, latents, told if planned else seconds)
    stage("model", two(raw), f"told {told:.1f} s")

    captured: dict = {}
    if splitter is not None:
        def capturing(y):
            parts = splitter(y)
            captured["sum"] = sum(np.asarray(v, dtype=np.float64) for v in parts.values())
            captured["take"] = np.asarray(y, dtype=np.float64)
            return parts
        split_with = capturing
    else:
        split_with = None
    if planned:
        y, plan, at = compose.shaped(raw, seconds, bpm, peak, seed, True, lead=compose.intro_skip(seconds, True),
                                     most=max(0.0, told - seconds - compose.TAIL), split=split_with)
    else:
        plan, at = [], None
        y = compose.finished(raw, seconds, bpm, seed, split=split_with)
    if "take" in captured:
        stage("aligned", two(captured["take"].astype(np.float32)), "cut to land the moment, before arranging")
        stage("stems added back", two(captured["sum"].astype(np.float32)), "the four stems summed")
    stage("arranged", two(y), f"{len(plan)} sections" if plan else "ending only")
    # The stretch that lands an early ending (MOST_STRETCH at most), forced
    # at 3 percent so its effect on the top can be read whether or not this
    # take needed it.
    n = len(y)
    at_ = np.arange(n, dtype=np.float64) / 1.03
    have = np.arange(n, dtype=np.float64)
    st = np.stack([np.interp(at_, have, y[:, c], right=0.0) for c in range(y.shape[1])], axis=1) if y.ndim == 2 \
        else np.interp(at_, have, y, right=0.0)
    stage("stretched 3% (linear)", two(st.astype(np.float32)), "compose.stretched, forced, not used below")
    if hasattr(compose, "slower"):
        stage("stretched 3% (band limited)", two(compose.slower(y, 1.03, n)), "compose.slower, since 2026-12-10")

    # The master, stage by stage, exactly as master_four runs them.
    x = two(y)
    nfft = mastering._nfft(x.shape[1])
    f = mastering._freqs(nfft)
    style = mastering.produce.style_of(words)
    steady = peak is None and not plan
    t = mastering.target_of(style)
    curve = mastering.produce.CURVES.get(style, mastering.produce.CURVES["general"])
    limits = mastering.SCAPE_EQ_MOST if mastering.produce.STYLES.get(style, {}).get("kind") == "soundscape" \
        else mastering.FOUR_EQ_MOST
    mag, gains = mastering.eq_curve(x, f, curve, 1.0, limits=limits)
    e = stage("master: EQ", mastering._filter(x, mag, nfft), f"style {style}, gains {gains}")
    staged, done = mastering._four(x, f, nfft, style, steady, plan or None)
    c = done["compressor"]
    cg = mastering.compress_gain(e, c)
    comp = e if cg is None else mastering._apply_block_gain(e, cg, c["block"])
    stage("master: compressor", comp, f"ratio {c['ratio']}, threshold {c.get('threshold')}")
    stage("master: width", staged, f"side {done['side']}")
    out, info = mastering.master(y, None if plan else peak, plan=plan or None, steady=steady, words=words,
                                 parts=split_with)
    o = stage("master: limiter (whole master)", two(out),
              f"target {info.get('target')} LUFS, short {info.get('short')}, clip {info.get('clip')}, "
              f"rung {info.get('rung', '')}")
    path = os.path.join(folder, f"{genre}-file.wav")
    write(path, o)
    stage("16 bit file", read(path))
    stage("AAC 128k (old export)", aac(path, 128_000))
    stage("AAC 256k (new export)", aac(path, 256_000))
    if splitter is not None:
        splitter.close()
    return rows


def table(genre: str, rows: list[dict]) -> str:
    head = f"| {genre} stage | LUFS | LRA | crest | >8k | >12k | >16k | cut-40 |\n|---|---|---|---|---|---|---|---|\n"
    return head + "".join(f"| {r['stage']} | {r['lufs']} | {r['lra']} | {r['crest']} | {r['over8k']} | {r['over12k']} "
                          f"| {r['over16k']} | {r['cut40']}k |\n" for r in rows)


if __name__ == "__main__":
    out = sys.argv[1]
    genres = sys.argv[2:] or list(GENRES)
    from mlx_audio.music import load as load_music
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load_music(os.environ["PHOTONZ_MUSIC_MODEL"])
    found = {}
    for g in genres:
        found[g] = study(model, g, out, seed=int(os.environ.get("SEED", "11")))
        print(table(g, found[g]), flush=True)
    with open(os.path.join(out, "stages.json"), "w") as fh:
        json.dump(found, fh, indent=1)
