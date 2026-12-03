"""A reel scored two ways from ONE generation: as one stream arranged the way
the app does it today (shape.arrange: kick and bass held back and let in by
filtering the mix), and as stems brought in and out on the bar lines
nearest the reel's cuts. The take is lined up so one of its own phrase
lines lands on the reel's reveal, so the hit is on the picture.

    <music tools python> Scripts/music-model/stems_reel.py make <out> --seconds 60 --reveal 45 [--genre epic] [--seed 7]
        one generation, written twice: <out>/stream.wav (arranged, today)
        and <out>/take.wav (the same take unarranged, for stems), and made.json.
    Scripts/music-model/stems.sh reel <out> --cuts 5,10,20,37.5,42.5,45,54 --reveal 45 [--video reel.mp4]
        separates take.wav, plays the energy plan with stems (plan.json says
        every move), writes stems.wav, measures where the hit lands against
        the reveal and each section's stem levels (reel.json), and with
        --video lays both scores under the picture (stream.mp4, stems.mp4).

Both scores are brought to -14 LUFS; neither goes through the mastering
chain, so they are judged on the arrangement alone.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import stems as ST  # noqa: E402


def make(a) -> None:
    import compose
    from mlx_audio.music import load
    import mlx.core as mx
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    p = [x for x in json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json"))) if x["id"] == a.genre][0]
    os.makedirs(a.out, exist_ok=True)
    made = {"genre": a.genre, "prompt": p["prompt"], "bpm": p.get("bpm"), "seconds": a.seconds, "reveal": a.reveal, "seed": a.seed}
    for name, arrange in (("stream", True), ("take", False)):
        t = compose.take(model, p["prompt"], a.seconds, p.get("bpm"), a.reveal, a.seed, arrange=arrange)
        compose.write_wav(os.path.join(a.out, name + ".wav"), t.pop("audio"))
        made[name] = {k: t.get(k) for k in ("peak", "jump", "ends", "bpm", "told")}
        made[name]["plan"] = t.get("plan")
    json.dump(made, open(os.path.join(a.out, "made.json"), "w"), indent=1)
    print(json.dumps({k: v for k, v in made.items() if k not in ("stream", "take")}))


def nearest_bar(bars: list[float], bar: float, t: float) -> int:
    return int(round((t - bars[0]) / bar))


def energy_plan(bars: list[float], bar: float, cuts: list[float], reveal: float, seconds: float) -> tuple[dict, list[dict]]:
    """The reel plan (open, build, hit, breakdown, lift) played by stems, each
    move on the bar line nearest a cut: the open is chords and pads and the
    lead alone; the bass comes in, with the drums held well back, on the cut
    nearest a phrase (8 bars) before the reveal; the drums come up on the
    last cut that leaves two bars of build; drums and bass drop out for the
    bar before the reveal; everything plays from the reveal; the drums step
    out on the first cut after it (two bars, or one when two would leave
    less than two bars of lift) and come back for the lift."""
    hit = nearest_bar(bars, bar, reveal)
    before = sorted({nearest_bar(bars, bar, c) for c in cuts if c < reveal - 1e-3})
    after = [c for c in cuts if c > reveal + 1e-3]
    bass_in = min([b for b in before if b <= hit - 4] or [hit - 8], key=lambda b: abs(b - (hit - 8)))
    drums_up = max([b for b in before if bass_in < b <= hit - 3] or [hit - 3])
    moves = {
        "drums": [{"from": None, "to": bass_in, "db": None}, {"from": bass_in, "to": drums_up, "db": -12.0},
                  {"from": drums_up, "to": hit - 1, "db": -6.0}, {"from": hit - 1, "to": hit, "db": None}],
        "bass": [{"from": None, "to": bass_in, "db": None}, {"from": hit - 1, "to": hit, "db": None}],
    }
    at = lambda i: ST.bar_at(bars, bar, i)
    sections = [{"name": "open", "from": 0.0, "to": at(bass_in)},
                {"name": "build", "from": at(bass_in), "to": at(hit - 1)},
                {"name": "gap", "from": at(hit - 1), "to": at(hit)},
                {"name": "hit", "from": at(hit), "to": None}]
    if after:
        b = nearest_bar(bars, bar, after[0])
        n = 2 if at(b + 2) <= seconds - 2 * bar else 1
        if at(b + n) < seconds - bar:
            moves["drums"].append({"from": b, "to": b + n, "db": None})
            sections[-1]["to"] = at(b)
            sections += [{"name": "breakdown", "from": at(b), "to": at(b + n)},
                         {"name": "lift", "from": at(b + n), "to": None}]
    for s in sections:
        s["to"] = seconds if s["to"] is None else s["to"]
        s["from"], s["to"] = round(s["from"], 3), round(s["to"], 3)
    return moves, sections


def drums_hit_ms(drums: np.ndarray, moves: list[dict], bars: list[float], bar: float, reveal: float) -> float:
    """Where the drums as played (through their moves) start their hit at
    the reveal, against it (ms; negative is early)."""
    g = ST.levels(len(drums), moves, bars, bar) if moves else 1.0
    at, _ = ST.onset_near(drums * (g[:, None] if np.ndim(g) else g), reveal, within=0.05)
    return round((at - reveal) * 1000, 1)


def shifted(x: np.ndarray, by: float) -> np.ndarray:
    """`x` played `by` seconds later (earlier when negative), same length."""
    k = int(round(by * ST.SR))
    if k == 0:
        return x
    out = np.zeros_like(x)
    if k > 0:
        out[k:] = x[:-k]
    else:
        out[:k] = x[-k:]
    return out


def score(a) -> None:
    import master
    import separate
    made = json.load(open(os.path.join(a.out, "made.json")))
    take = ST.read_wav(os.path.join(a.out, "take.wav"))
    seconds = len(take) / ST.SR
    folder = os.path.join(a.out, "stems")
    if not os.path.exists(os.path.join(folder, "stems.json")):
        parts, did = separate.separate(take)
        os.makedirs(folder, exist_ok=True)
        for k, x in parts.items():
            ST.write_wav(os.path.join(folder, k + ".wav"), x)
        json.dump(did, open(os.path.join(folder, "stems.json"), "w"), indent=1)
    parts = ST.exact(take, ST.read_stems(folder))
    grid, bar, _ = ST.bars_of(take, made.get("bpm"))
    # The bar lines where the drums really play them, and the music moved so
    # the downbeat it plays at the reveal lands on the reveal to the sample.
    bars = ST.snap_bars(parts["drums"], grid)
    line = ST.bar_at(bars, bar, nearest_bar(grid, bar, a.reveal))
    by = a.reveal - line
    parts = {k: shifted(x, by) for k, x in parts.items()}
    take = shifted(take, by)
    bars = [round(b + by, 4) for b in bars]
    cuts = [float(c) for c in a.cuts.split(",")]
    moves, sections = energy_plan(bars, bar, cuts, a.reveal, seconds)
    y = ST.mix(parts, moves, bars, bar)
    stream = ST.read_wav(os.path.join(a.out, "stream.wav"))
    # The take has no ending of its own (it was not arranged): the last bar rings down.
    n = len(y)
    fade = int(min(bar, 2.0) * ST.SR)
    y[n - fade:] *= np.linspace(1.0, 0.0, fade)[:, None] ** 2
    out = {}
    for name, x in (("stems", y), ("stream", stream)):
        g = 10 ** ((-14.0 - master.integrated(x.T)) / 20.0)  # master reads (channels, samples)
        ST.write_wav(os.path.join(a.out, f"{name}-14.wav"), x * g, bits=16)
        out[name] = os.path.join(a.out, f"{name}-14.wav")
    # Each section's stem levels as played (dB under the take's whole level).
    ref = ST.db(ST._rms(take))
    levels = []
    for s in sections:
        i, j = int(s["from"] * ST.SR), int(s["to"] * ST.SR)
        row = {"section": s["name"], "from": s["from"], "to": s["to"]}
        for k, x in parts.items():
            g = ST.levels(len(x), moves.get(k, []), bars, bar)[i:j] if moves.get(k) else 1.0
            seg = x[i:j] * (g[:, None] if np.ndim(g) else g)
            row[k] = round(ST.db(ST._rms(seg)) - ref, 1)
        levels.append(row)
    report = {"reveal": a.reveal, "gridOffMs": round((ST.bar_at(grid, bar, nearest_bar(grid, bar, a.reveal)) - line) * 1000, 1),
              "shiftedMs": round(by * 1000, 1),
              # Where the drums' downbeat at the reveal really starts, against
              # the reveal (ms): in the stems score, read on the drums as
              # played; in the one stream score, the same downbeat sits where
              # the grid lined the take up, before this shift.
              "hitOffMs": {"stems": drums_hit_ms(parts["drums"], moves.get("drums", []), bars, bar, a.reveal),
                           "stream": round(-by * 1000, 1)},
              "bar": round(bar, 4),
              "cuts": cuts, "moves": moves, "sections": levels}
    json.dump(report, open(os.path.join(a.out, "reel.json"), "w"), indent=1)
    print(json.dumps(report, indent=1))
    if a.video:
        for name, wav in out.items():
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", a.video, "-i", wav, "-map", "0:v:0", "-map", "1:a:0",
                            "-c:v", "copy", "-c:a", "aac", "-b:a", "256k", "-shortest", "-movflags", "+faststart",
                            os.path.join(a.out, f"{name}.mp4")], check=True)
        print("wrote", os.path.join(a.out, "stems.mp4"), os.path.join(a.out, "stream.mp4"))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("step", choices=("make", "reel"))
    ap.add_argument("out")
    ap.add_argument("--seconds", type=float, default=60.0)
    ap.add_argument("--reveal", type=float, required=True)
    ap.add_argument("--genre", default="epic")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--cuts", default="")
    ap.add_argument("--video")
    a = ap.parse_args()
    make(a) if a.step == "make" else score(a)


if __name__ == "__main__":
    main()
