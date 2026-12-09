"""How planned takes end at edit lengths whose final hit does not land, before
and after the fade down (shape.lands, shape.fade_down), on the SAME
generations (the model's output is cached on disk by request and seed, so
only the arrangement and the master differ between the two).

    <music tools python> Scripts/music-model/fade_study.py <out> --before <an older shape.py> \
        [--cues energetic:17,dance:23,fun:16.9:11] [--batch 0/2]

Each cue is a genre from Scripts/music-score/prompts.json at a length of its
own (its peak at 0.65 of it), chosen so no bar line after the hit lands
(at the asked tempo, with a phrase line on the peak). Per take and variant
it reads, on the mastered take: where the plan put the final downbeat, how
far before the end that is, whether it lands, how it ends (stop, play, hold
or fade), and its level over the last 5 s, a beat at a time every 100 ms
(a window of one beat holds one kick, so the music's own beat is not read
as a rise): the most any 100 ms step rises, and for a fade its level at the
fade's start, half way and end against the music before it. Writes
<out>/<variant>/<id>-<seconds>.wav (the whole take),
<out>/<variant>/<id>-<seconds>-end.wav (its last 10 s) and
<out>/study.jsonl.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compose  # noqa: E402
import shape  # noqa: E402
import split  # noqa: E402

SR = shape.SR
CUES = ("energetic:17,dance:23,fun:19,tense-epic:37,dubstep:26,trance:31,drum-and-bass:23,"
        "emotional-epic:37,dark-epic:29,electronic:17")


def beat_db(y: np.ndarray, beat: float, step: float = 0.1) -> np.ndarray:
    """Mono power (dB) over one beat, every `step` s, at the end of each."""
    m = shape._mono(np.asarray(y, dtype=np.float64))
    w, h = int(beat * SR), int(step * SR)
    return np.array([10 * np.log10(np.mean(m[e - w:e] ** 2) + 1e-20) for e in range(w, len(m) + 1, h)])


def missing(seconds: float, peak: float, bpm: float) -> float:
    """`seconds` moved by up to a bar so that no bar line on the peak's
    grid lands (shape.lands) in the window the plan picks its hit from,
    nor comes within MISS_BY of landing."""
    beat = 60.0 / bpm
    bar = 4 * beat
    for nudge in np.arange(0.0, bar, 0.05):
        s = round(seconds + nudge, 2)
        bars = [peak + k * bar for k in range(1, 100) if peak + k * bar < s]
        window = [b for b in bars if shape.ring_least(bar) - 1e-6 <= s - b <= shape.RING_MOST + 1e-6]
        if window and not any(shape.lands(s, b + d, beat) for b in window for d in (-MISS_BY, 0.0, MISS_BY)):
            return s
    return seconds


# How far from landing a chosen length keeps every bar line (s), so a take
# whose heard tempo is a little off the asked one still misses.
MISS_BY = 0.25


def pulse(y: np.ndarray, a: float, b: float, beat: float) -> float | None:
    """How hard the beat still hits between `a` and `b` s: the low end (30
    to 150 Hz) every 12 ms against its own median over the beat around it,
    the 95th percentile, in dB. A kick stands 3 to 9 dB out of the music
    around it whatever the level (a fade moves the median with it); a held
    chord or a room ringing is smooth, under about 2 dB. (A measure of how
    much each frame's spectrum changes read the room's noise as motion.)"""
    m = shape._mono(np.asarray(y, dtype=np.float64))
    S = np.abs(shape._stft(m))
    f = np.arange(S.shape[1]) * SR / shape.N_FFT
    low = 10 * np.log10((S[:, (f >= 30) & (f <= 150)] ** 2).sum(axis=1) + 1e-20)
    t = np.arange(len(S)) * shape.HOP / SR
    k = max(3, int(beat * SR / shape.HOP))
    padded = np.pad(low, (k // 2, k - k // 2 - 1), mode="edge")
    trend = np.median(np.lib.stride_tricks.sliding_window_view(padded, k), axis=1)
    rows = (t >= a) & (t < b)
    return float(np.percentile((low - trend)[rows], 95)) if rows.sum() > 8 else None


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--cues", default=CUES)
    ap.add_argument("--before", default="")
    ap.add_argument("--batch", default="0/1")
    a = ap.parse_args()
    os.makedirs(os.path.join(a.out, "cache"), exist_ok=True)
    prompts = json.load(open(os.path.join(HERE, "..", "music-score", "prompts.json")))
    # id:seconds, or id:seconds:peak to take the length as given (a cue
    # chosen to land, say).
    cues = [c.split(":") for c in a.cues.split(",") if c]
    k, n = (int(v) for v in a.batch.split("/"))
    cues = cues[k::n]

    from mlx_audio.music import load  # noqa: E402
    import mlx.core as mx  # noqa: E402
    mx.set_cache_limit(512 * 1024 * 1024)
    model = load(os.environ.get("PHOTONZ_MUSIC_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/stable-audio-3-medium")))
    stems = os.environ.get("PHOTONZ_STEMS_MODEL", os.path.expanduser(
        "~/Library/Application Support/Photonz/Models/music-stems"))
    splitter = split.Splitter(stems) if split.available(stems) else None

    sample = compose._sample

    def cached(model_, text, told, steps, seed, **kw):
        if any(v is not None for v in kw.values()):
            return sample(model_, text, told, steps, seed, **kw)
        key = f"{hashlib.sha1(text.encode()).hexdigest()[:12]}-{round(told, 3)}-{steps}-{seed}.npy"
        path = os.path.join(a.out, "cache", key)
        if os.path.exists(path):
            return mx.array(np.load(path)).astype(model_.dtype)
        x = sample(model_, text, told, steps, seed)
        np.save(path, np.asarray(x.astype(mx.float32)))
        return x

    compose._sample = cached
    variants = [("after", shape)]
    if a.before:
        spec = importlib.util.spec_from_file_location("shape_before", a.before)
        before = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(before)
        variants.append(("before", before))
    log = open(os.path.join(a.out, "study.jsonl"), "a")
    for cue in cues:
        gid, near = cue[0], float(cue[1])
        p = next(q for q in prompts if q["id"] == gid)
        bpm = p.get("bpm") or 120.0
        peak = float(cue[2]) if len(cue) > 2 else round(0.65 * near, 2)
        seconds = near if len(cue) > 2 else missing(near, peak, bpm)
        seed = 300 + 31 * prompts.index(p)
        for name, module in variants:
            t0 = time.time()
            compose.shape = module
            t = compose.take(model, p["prompt"], seconds, bpm, peak, seed, split=splitter)
            m = compose.mastered(t, seconds, bpm, words=p["prompt"], split=splitter)
            y = m.pop("audio")
            plan = t.get("plan") or []
            end = next((x for x in plan if x["kind"] == "end"), None)
            tempo = plan[0].get("tempo") if plan else None
            beat = 60.0 / (tempo or bpm)
            row = {"id": gid, "seconds": seconds, "peak": peak, "seed": seed, "variant": name,
                   "made": round(time.time() - t0, 1), "bpm": round(60.0 / beat, 1)}
            db = beat_db(y, beat)
            last = db[-int(5.0 / 0.1):]
            row["last5MostRise"] = round(float(np.diff(last).max()), 2)
            row["ending"] = {k2: v for k2, v in shape.ending(y).items() if k2 != "tail"}
            if end is not None:
                at = end["start"]
                row.update({"at": at, "gap": round(seconds - at, 2), "beat": round(beat, 3),
                            "lands": shape.lands(seconds, at, beat), "kind": end.get("ring")})
                # The beat after the final downbeat's beat against the 5 s
                # before it: about the same where the music plays on, far
                # under where a chord is held or a room rings.
                row["pulseBeforeHitDb"] = round(pulse(y, max(0.0, at - 5.0), at, beat) or 0.0, 1)
                row["pulseAfterHitDb"] = round(pulse(y, at + beat, seconds - 0.3, beat) or 0.0, 1)
                if end.get("fade"):
                    f = end["fade"]
                    ref = float(np.median(db[: int((seconds - f) / 0.1) - int(beat / 0.1)][-30:]))
                    at_t = lambda t: float(db[min(len(db) - 1, max(0, int(round((t - beat) / 0.1))))]) - ref
                    # Read with the window's end at the moment, so each reads
                    # the beat before it.
                    row["fade"] = {"seconds": f, "atStartDb": round(at_t(seconds - f + beat / 2), 1),
                                   "halfDb": round(at_t(seconds - f / 2), 1),
                                   "endDb": round(at_t(seconds - 0.05), 1),
                                   "mostRiseInFade": round(float(np.diff(db[int((seconds - f) / 0.1):]).max()), 2)}
            d = os.path.join(a.out, name)
            os.makedirs(d, exist_ok=True)
            compose.write_wav(os.path.join(d, f"{gid}-{seconds}.wav"), y)
            compose.write_wav(os.path.join(d, f"{gid}-{seconds}-end.wav"), y[-10 * SR:])
            print(json.dumps(row), flush=True)
            log.write(json.dumps(row) + "\n")
            log.flush()
    compose.shape = shape
    if splitter is not None:
        splitter.close()


if __name__ == "__main__":
    main()
