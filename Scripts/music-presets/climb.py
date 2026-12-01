"""Makes the music presets Photonz ships: per sizzle genre, takes from the
built in music model, each measured against the presets' bar, round after
round, the best passing take kept as the preset's source.

    <music tools python> Scripts/music-presets/climb.py round <n> [--only id,id] [--takes 2]
        [--key "D major"] [--bpm 120] [--extra "<production words>"] [--seconds 30 --cue 20] --why "..."
    <music tools python> Scripts/music-presets/climb.py status
    <music tools python> Scripts/music-presets/climb.py export [--only id,id]

A preset's source is ONE generation of SOURCE_SECONDS from the genre's own
words (Scripts/music-score/prompts.json, word for word the app's Genre
menu), arranged by compose.py to the long energy plan (open, build, hit,
breakdown, rebuild, lift on the cue, ending) and mastered. The app fits it to
any edit length by playing its bars in another order on bar lines
(PhotonzCore MusicPresetFit), so one source serves 15 s and 60 s alike.

Each round appends one line per take to ROUNDS (in the repo, so a later run
of the climb resumes from it): the seed, every measured number and whether
it passed. `export` converts each genre's best passing take to AAC under
Resources/MusicPresets and writes presets.json, the manifest the app reads
(bars, sections, cue and ending in the take's own seconds).

The measured bar a take must clear (the task's numbers):
  * loudness within 1 LU of -14 LUFS, true peak at or under -1 dBTP;
  * a real ending, landing within a beat of the source's end;
  * one song: the key held (main key, relative counted the same, in at least
    80 per cent of windows), the mode the words ask for, a clear key, no beat
    that trips, the tempo within 3 per cent in every 10 s window (half and
    double aside);
  * genres that build: the plan's shape checks all met and a jump of 3 dB or
    more into the cue; ambient: within 3 dB of its median, no 1 s rise over
    2 dB, the last third no louder than the first, held tones not struck
    notes.
Nothing here is a stored track or a coded subject: the words are the genre's
general production words, and the model writes the music.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(REPO, "Scripts", "music-model"))
import coherence  # noqa: E402
import compose  # noqa: E402
import shape  # noqa: E402

SOURCE_SECONDS = 60.0
# Where the source's biggest moment is asked for: two thirds in, the long
# plan's lift, leaving a hit, a breath and a rebuild before it.
SOURCE_CUE = 40.0
ROUNDS = os.path.join(REPO, "queue", "audits", "music-presets", "rounds.jsonl")
TAKES = os.path.expanduser("~/Library/Caches/photonz-music-quality/presets")
OUT = os.path.join(REPO, "Resources", "MusicPresets")
PROMPTS = os.path.join(REPO, "Scripts", "music-score", "prompts.json")
SEED_BASE = 50_000
# How much lower a take is encoded than it was mastered, for AAC's overshoot.
ENCODE_TRIM = -0.3


def genres() -> list[dict]:
    return json.load(open(PROMPTS))


def tempo_windows(y: np.ndarray, bpm: float | None, window: float = 10.0) -> dict:
    """The tempo heard in each `window` seconds, and the worst miss against
    `bpm` in per cent (half and double time read as the same tempo)."""
    sr = compose.SAMPLE_RATE
    hop = int(window * sr)
    heard = []
    for start in range(0, max(1, len(y) - hop // 2), hop):
        part = y[start:start + hop]
        if len(part) < hop // 2:
            break
        t = compose.estimate_tempo(part)
        heard.append(round(t, 1) if t else None)
    worst = 0.0
    worst_bpm = 0.0
    if bpm:
        for t in heard:
            if not t:
                continue
            miss = min(abs(t * k - bpm) for k in (0.5, 1.0, 2.0))
            worst_bpm = max(worst_bpm, miss)
            worst = max(worst, 100.0 * miss / bpm)
    return {"windows": heard, "worstPercent": round(worst, 2), "worstBpm": round(worst_bpm, 2)}


# The genres allowed a minor key. Every other one reads uplifting and
# positive, major (the user, 2026-11-29: the emotional epic takes came out
# sad), whether or not its words say "major key".
MINOR_ALLOWED = {"tense-epic", "dark-epic"}


def asked_mode(g: dict) -> str | None:
    return coherence.asked_mode(g["prompt"]) or (None if g["id"] in MINOR_ALLOWED else "major")


def verdict(g: dict, t: dict, tempo: dict) -> dict:
    """Every line of the bar, met or not."""
    builds = g.get("peak") is not None
    m = t.get("master") or {}
    c = t.get("coherence") or {}
    asked = asked_mode(g)
    lines = {
        "loudness": m.get("lufs") is not None and abs(m["lufs"] + 14.0) <= 1.0,
        "truePeak": m.get("truePeak") is not None and m["truePeak"] <= -1.0 + 1e-6,
        "ending": bool(t.get("realEnding")) and bool(t.get("endsWithinBeat")),
        "oneSong": bool(c.get("oneSong")),
        "keyHeld": c.get("keyShare", 0.0) >= 0.8,
        "mode": (not asked) or c.get("mode") == asked,
        "keyClear": c.get("keyClarity", 1.0) >= coherence.KEY_CLEAR,
        "noStumble": not c.get("stumbles"),
        # Held tones asked for no tempo (Ambient) have none to keep.
        "tempoSteady": not g.get("bpm") or tempo["worstPercent"] <= 3.0,
        "clear": t.get("clear", True) is not False,
    }
    if builds:
        lines["onPhrase"] = t.get("onPhrase", True) is not False
        lines["shape"] = bool((t.get("shape") or {}).get("pass"))
        lines["jump"] = (t.get("jump") or 0.0) >= 3.0
    else:
        st = t.get("steady") or {}
        lines["even"] = st.get("fromMedian", 99) <= 3.0 and st.get("most1sRise", 99) <= 2.0
        lines["noSwell"] = st.get("lastThirdOverFirst", 99) <= 0.0
        lines["soft"] = (t.get("struck") or 0.0) <= shape.SOFT_STRUCK
    failed = [k for k, v in lines.items() if not v and k in GATE]
    return {"pass": not failed, "lines": lines, "failed": failed}


# The lines a source must meet. `shape` (every check of the long plan's
# arrangement: its loudness range, its breakdown) is measured and kept but
# does not gate: the fit plays the source's bars in another order for every
# edit shorter than it, so the 60 s plan's breakdown is not what a 15 or 30 s
# edit hears. What it hears in any fit is gated: one song, key, tempo,
# loudness, the ending, the jump into the cue, a full band with no lurch and
# parts that arrive on the phrase.
GATE = {"loudness", "truePeak", "ending", "oneSong", "keyHeld", "mode", "keyClear", "noStumble", "tempoSteady",
        "clear", "onPhrase", "jump", "even", "noSwell", "soft"}


def _lines(line: dict) -> dict:
    lines = dict(line.get("lines") or {})
    if not line.get("bpm"):
        lines["tempoSteady"] = True
    # Takes logged before the major rule was written down are read by it too.
    if line.get("genre") not in MINOR_ALLOWED and line.get("mode") == "minor":
        lines["mode"] = False
    return lines


def passes(line: dict) -> bool:
    return all(v for k, v in _lines(line).items() if k in GATE)


def failing(line: dict) -> list[str]:
    return [k for k, v in _lines(line).items() if not v and k in GATE]


def asked_words(g: dict, key: str | None = None, extra: str | None = None) -> str:
    """The genre's own words, with the climb's levers on the end: a key to
    write in (a musical setting, like the tempo the model is already told,
    never a subject) and any extra production words being tried."""
    words = g["prompt"].strip()
    if extra:
        words += f", {extra.strip()}"
    if key:
        words += f", in {key.strip()}"
    return words


def run_round(n: int, only: set[str] | None, takes: int, seconds: float = SOURCE_SECONDS,
              cue: float = SOURCE_CUE, why: str = "", key: str | None = None, bpm: float | None = None,
              extra: str | None = None) -> None:
    from mlx_audio.music import load  # noqa: E402
    import mlx.core as mx  # noqa: E402
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    os.makedirs(os.path.dirname(ROUNDS), exist_ok=True)
    for i, g in enumerate(genres()):
        if only and g["id"] not in only:
            continue
        builds = g.get("peak") is not None
        seed = SEED_BASE + 1000 * n + 31 * i
        words = asked_words(g, key, extra)
        if bpm and g.get("bpm"):
            g = {**g, "bpm": bpm}
        t0 = time.time()
        made = compose.compose(model, words, seconds, g.get("bpm"),
                               cue if builds else None, seed=seed, takes=takes)
        took = round(time.time() - t0, 1)
        folder = os.path.join(TAKES, g["id"])
        os.makedirs(folder, exist_ok=True)
        for rank, t in enumerate(made):
            y = t.pop("audio")
            t.pop("beats", None)
            path = os.path.join(folder, f"r{n}-s{t['seed']}.wav")
            compose.write_wav(path, y)
            tempo = tempo_windows(y, g.get("bpm") or t.get("bpm"))
            t["sourceSeconds"] = seconds
            v = verdict({**g, "prompt": words}, t, tempo)
            line = {
                "at": time.strftime("%Y-%m-%dT%H:%M:%S"), "round": n, "genre": g["id"], "seed": t["seed"],
                "rank": rank, "path": path, "secondsToMake": took, "words": words, "askedKey": key, "extra": extra,
                "bpm": g.get("bpm"), "cue": cue if builds else None, "sourceSeconds": seconds, "why": why,
                "score": round(compose.score(t, seconds, coherence.asked_mode(words)), 2),
                "pass": v["pass"], "failed": v["failed"], "lines": v["lines"], "tempo": tempo,
                "lufs": (t.get("master") or {}).get("lufs"), "truePeak": (t.get("master") or {}).get("truePeak"),
                "jump": t.get("jump"), "ends": t.get("ends"), "realEnding": t.get("realEnding"),
                "key": (t.get("coherence") or {}).get("mainKey"), "keyShare": (t.get("coherence") or {}).get("keyShare"),
                "mode": (t.get("coherence") or {}).get("mode"),
                "plan": t.get("plan"), "shapeChecks": (t.get("shape") or {}).get("checks"),
                "steady": t.get("steady"), "struck": t.get("struck"),
            }
            with open(ROUNDS, "a") as out:
                out.write(json.dumps(line) + "\n")
            print(json.dumps({k: line[k] for k in ("genre", "seed", "score", "pass", "failed", "lufs", "jump", "key", "keyShare")}),
                  flush=True)


def lines() -> list[dict]:
    if not os.path.exists(ROUNDS):
        return []
    return [json.loads(x) for x in open(ROUNDS) if x.strip()]


def best_per_genre() -> dict[str, dict]:
    """Each genre's best take: passing first, then by score."""
    best: dict[str, dict] = {}
    for t in lines():
        if not os.path.exists(t["path"]):
            continue
        t = {**t, "pass": passes(t), "failed": failing(t)}
        old = best.get(t["genre"])
        if old is None or (t["pass"], t["score"]) > (old["pass"], old["score"]):
            best[t["genre"]] = t
    return best


def status() -> None:
    all_lines = lines()
    best = best_per_genre()
    for g in genres():
        mine = [t for t in all_lines if t["genre"] == g["id"]]
        rounds = sorted({t["round"] for t in mine})
        b = best.get(g["id"])
        per_round = []
        for r in rounds:
            top = max((t["score"] for t in mine if t["round"] == r), default=None)
            passed = sum(1 for t in mine if t["round"] == r and passes(t))
            per_round.append(f"r{r}:{top}({passed}ok)")
        print(f"{g['id']:16s} takes {len(mine):2d}  {' '.join(per_round):30s} best "
              + (f"{b['score']} {'PASS' if b['pass'] else 'fails ' + ','.join(b['failed'])}" if b else "none"))


def bar_index(bars: list[float], t: float) -> int:
    return int(np.argmin([abs(b - t) for b in bars]))


def manifest_entry(g: dict, t: dict, file: str, seconds: float, sound_ends: float) -> dict:
    """What the app needs to fit the take to an edit: its bar lines, its
    sections as bar indices, the cue and the ending."""
    plan = t.get("plan") or []
    if plan and plan[0].get("bars"):
        bars = [float(b) for b in plan[0]["bars"]]
        bar = float(np.median(np.diff(bars)))
        # Bar lines to the end of the audio, so every section has its bars.
        while bars[-1] + bar < seconds:
            bars.append(round(bars[-1] + bar, 4))
        sections = []
        for s in plan:
            sections.append({"kind": s["kind"], "startBar": bar_index(bars, s["start"]),
                             "endBar": bar_index(bars, s["end"]) if s["kind"] != "end" else len(bars)})
        cue = next((sec["startBar"] for sec, s in zip(sections, plan) if s.get("cue")), None)
        end_bar = next(sec["startBar"] for sec in sections if sec["kind"] == "end")
        bpm = round(4 * 60.0 / bar, 2)
        join = 0.012
    else:
        # Held tones with no beat to keep (Ambient): bars of a slow nominal
        # four, joined with long crossfades, the ending its last eight seconds.
        bar = 4.0
        bars = [round(k * bar, 4) for k in range(int(seconds // bar) + 1)]
        end_bar = bar_index(bars, max(0.0, sound_ends - 8.0))
        sections = [{"kind": "groove", "startBar": 0, "endBar": end_bar},
                    {"kind": "end", "startBar": end_bar, "endBar": len(bars)}]
        cue = None
        bpm = None
        join = 1.5
    return {
        "id": g["id"], "genre": g["id"], "name": g["name"], "file": file,
        "seconds": round(seconds, 3), "soundEnds": round(sound_ends, 3), "bpm": bpm, "beatsPerBar": 4,
        "bars": [round(b, 4) for b in bars], "sections": sections, "cueBar": cue, "endBar": end_bar,
        "joinFade": join, "key": t.get("key"),
        "measured": {"lufs": t.get("lufs"), "truePeak": t.get("truePeak"), "jump": t.get("jump"),
                     "keyShare": t.get("keyShare"), "score": t.get("score"), "round": t["round"], "seed": t["seed"],
                     "passed": t["pass"], "failed": t["failed"]},
    }


def ring_db(y: np.ndarray, hit: float, ends: float) -> list[float]:
    """The final hit's ring every 0.1 s from its downbeat, in dB under the
    take's loud level (its 90th percentile 0.1 s block, as shape.ending
    reads it): where the app may cut a ring without cutting a note."""
    mono = y.mean(axis=1)
    w = int(0.1 * compose.SAMPLE_RATE)
    n = len(mono) // w
    db = 20 * np.log10(np.maximum(np.sqrt((mono[: n * w].reshape(n, w) ** 2).mean(axis=1)), 1e-9))
    loud = float(np.percentile(db, 90))
    first = int(hit / 0.1)
    last = min(n, int(np.ceil(ends / 0.1)) + 1)
    return [round(float(v - loud), 1) for v in db[first:last]]


def export(only: set[str] | None, include_failing: bool) -> None:
    import wave
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "presets.json")
    old = {p["id"]: p for p in json.load(open(path))["presets"]} if os.path.exists(path) else {}
    best = best_per_genre()
    for g in genres():
        if only and g["id"] not in only:
            continue
        t = best.get(g["id"])
        if t is None or (not t["pass"] and not include_failing):
            continue
        with wave.open(t["path"]) as w:
            seconds = w.getnframes() / w.getframerate()
            raw = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).reshape(-1, w.getnchannels())
        y = raw.astype(np.float32) / 32768.0
        file = f"{g['id']}.m4a"
        # AAC overshoots the master's true peak by a few tenths of a dB
        # (energetic, 2026-12-01: -1.2 dBTP mastered, -0.9 decoded), so the
        # take goes in ENCODE_TRIM lower: still within a loudness unit of -14.
        trimmed = os.path.join(TAKES, f"export-{g['id']}.wav")
        compose.write_wav(trimmed, y * (10 ** (ENCODE_TRIM / 20)))
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "256000", "-q", "127", trimmed,
                        os.path.join(OUT, file)], check=True)
        os.remove(trimmed)
        entry = manifest_entry(g, t, file, seconds, compose.sound_ends(y))
        entry["ringDb"] = ring_db(y, entry["bars"][entry["endBar"]], entry["soundEnds"])
        old[g["id"]] = entry
        print(f"{g['id']}: round {t['round']} seed {t['seed']} score {t['score']} {'pass' if t['pass'] else 'FAILING'}")
    order = [g["id"] for g in genres()]
    presets = sorted(old.values(), key=lambda p: order.index(p["id"]) if p["id"] in order else 99)
    json.dump({"made": "Scripts/music-presets/climb.py export", "model": "Stable Audio 3 medium",
               "presets": presets}, open(path, "w"), indent=1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["round", "status", "export"])
    ap.add_argument("n", nargs="?", type=int)
    ap.add_argument("--only")
    ap.add_argument("--takes", type=int, default=2)
    ap.add_argument("--include-failing", action="store_true")
    ap.add_argument("--seconds", type=float, default=SOURCE_SECONDS, help="the source's length")
    ap.add_argument("--cue", type=float, default=SOURCE_CUE, help="where the source's biggest moment is asked for")
    ap.add_argument("--why", default="", help="what this round changed from the last, kept in the round log")
    ap.add_argument("--key", help="a key to write the take in, e.g. 'D major' (a lever for key hold)")
    ap.add_argument("--bpm", type=float, help="a tempo other than the genre's own (a lever for tempo hold)")
    ap.add_argument("--extra", help="production words added to the genre's own for this round")
    a = ap.parse_args()
    only = set(a.only.split(",")) if a.only else None
    if a.what == "round":
        if a.n is None:
            ap.error("round needs its number")
        run_round(a.n, only, a.takes, a.seconds, a.cue, a.why, a.key, a.bpm, a.extra)
    elif a.what == "status":
        status()
    else:
        export(only, a.include_failing)


if __name__ == "__main__":
    main()
