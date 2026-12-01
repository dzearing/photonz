"""How a reel's sound effects sit in its music, measured per effect.

    python3 -I Scripts/reel-sfx/measure.py <music.wav> <effects.wav> <events.json> [--bpm 128 --reveal 20.5:24.4] [--json out.json]

`music.wav` is the music alone and `effects.wav` the effects alone, both as
they play in the finished mix (same gain, same limiter), same length.
`events.json` lists the effects: [{"name": "tap-book", "kind": "tap",
"at": 5.45, "length": 0.09, "from": "..."}, ...].

Per effect (the reel sound effects task, 2026-11-30):

* over: the effect's loudness against the music's, both BS.1770 K-weighted,
  in the loudest 400 ms window of the effect (dB; the bar is 3 or under,
  and an effect 12 or more under the music is not heard at all, batch 3's
  fault);
* bright: how much more of the effect's energy sits above 4 kHz than the
  music's does in the same window (dB of share; the bar is 6 or under);
* like: the highest normalised cross-correlation of this effect against any
  other (any lag within 50 ms; 1.0 is the same sample again; the bar is
  0.9 or under);
* bar: which bar of the music it falls in (with --bpm), and whether more
  than one effect shares a bar outside the reveal (--reveal start:end).

Pure numpy; the loudness is master.py's own K-weighting.
"""
from __future__ import annotations

import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "music-model"))
import master  # noqa: E402

SR = 44_100
WINDOW = 0.4


def load(path: str) -> np.ndarray:
    """(2, n) float64 at 44.1 kHz, read by ffmpeg so any file works."""
    import subprocess
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "2", "-ar", str(SR), "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).T.astype(np.float64)


def save(path: str, y: np.ndarray) -> None:
    import wave
    pcm = (np.clip(y.T, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(SR)
        out.writeframes(pcm.tobytes())


def _ms(k: np.ndarray, a: int, b: int) -> float:
    return float((k[:, a:b] ** 2).mean(axis=1).sum()) if b > a else 0.0


def _db(v: float) -> float:
    return 10 * math.log10(max(v, 1e-12))


def top_share(x: np.ndarray, cut: float = 4000.0) -> float:
    """Share of the energy above `cut` (dB of the whole)."""
    m = x.mean(axis=0)
    if not np.any(m):
        return -60.0
    p = np.abs(np.fft.rfft(m * np.hanning(len(m)))) ** 2
    f = np.fft.rfftfreq(len(m), 1 / SR)
    return _db(p[f >= cut].sum() / max(p.sum(), 1e-20))


def likeness(a: np.ndarray, b: np.ndarray, lag: float = 0.05) -> float:
    """Highest normalised cross-correlation of two clips within `lag` s."""
    a, b = a.mean(axis=0), b.mean(axis=0)
    ea, eb = float(np.dot(a, a)), float(np.dot(b, b))
    if ea <= 0 or eb <= 0:
        return 0.0
    n = master.fast_len(len(a) + len(b))
    c = np.fft.irfft(np.fft.rfft(a, n) * np.conj(np.fft.rfft(b, n)), n)
    L = int(lag * SR)
    c = np.r_[c[-L:], c[:L + 1]]
    return float(np.abs(c).max() / math.sqrt(ea * eb))


def measure(music: np.ndarray, fx: np.ndarray, events: list[dict], bpm: float | None = None,
            reveal: tuple[float, float] | None = None, beat0: float = 0.0) -> dict:
    n = min(music.shape[1], fx.shape[1])
    music, fx = music[:, :n], fx[:, :n]
    km, kf = master._k(music), master._k(fx)
    w = int(WINDOW * SR)
    hop = SR // 20
    rows = []
    clips = []
    for e in events:
        a = int(e["at"] * SR)
        b = min(n, a + int(max(e.get("length", WINDOW), 0.05) * SR))
        # The loudest 400 ms of the effect (a window that starts inside it).
        best, bs = -1.0, a
        for s in range(a - w // 2, max(a - w // 2 + 1, b - w // 2), hop):
            s = max(0, min(s, n - w))
            v = _ms(kf, s, s + w)
            if v > best:
                best, bs = v, s
        fl, ml = -0.691 + _db(best), -0.691 + _db(_ms(km, bs, bs + w))
        bright = top_share(fx[:, bs:bs + w]) - top_share(music[:, bs:bs + w])
        clip = fx[:, a:b]
        clips.append(clip)
        row = {"name": e["name"], "kind": e.get("kind", ""), "at": round(e["at"], 3),
               "length": round((b - a) / SR, 3), "effectLUFS": round(fl, 1), "musicLUFS": round(ml, 1),
               "over": round(fl - ml, 1), "bright": round(bright, 1), "from": e.get("from", "")}
        if bpm:
            bar = 4 * 60.0 / bpm
            row["bar"] = int(math.floor((e["at"] - beat0) / bar + 1e-6)) + 1
        rows.append(row)
    for i, r in enumerate(rows):
        others = [(likeness(clips[i], clips[j]), rows[j]["name"]) for j in range(len(rows)) if j != i]
        best = max(others) if others else (0.0, "")
        r["like"], r["likeWith"] = round(best[0], 2), best[1]
    crowded = []
    if bpm:
        inside = (lambda t: reveal[0] <= t <= reveal[1]) if reveal else (lambda t: False)
        per: dict[int, list[str]] = {}
        for r in rows:
            if not inside(r["at"]):
                per.setdefault(r["bar"], []).append(r["name"])
        crowded = [{"bar": k, "effects": v} for k, v in sorted(per.items()) if len(v) > 1]
    worst = lambda k: max((r[k] for r in rows), default=0.0)  # noqa: E731
    return {
        "effects": rows,
        "count": len(rows),
        "worstOver": worst("over"), "worstBright": worst("bright"), "worstLike": worst("like"),
        "quietest": min((r["over"] for r in rows), default=0.0),
        "crowdedBars": crowded,
        "passes": {
            "notIdentical": worst("like") <= 0.9,
            "sparse": not crowded,
            "level": worst("over") <= 3.0,
            "bright": worst("bright") <= 6.0,
            "heard": min((r["over"] for r in rows), default=0.0) > -12.0,
        },
    }


def table(m: dict) -> str:
    out = [f"{'effect':16s} {'kind':7s} {'at':>6s} {'bar':>3s} {'over':>5s} {'bright':>6s} {'like':>5s}  from"]
    for r in m["effects"]:
        out.append(f"{r['name'][:16]:16s} {r['kind'][:7]:7s} {r['at']:6.2f} {r.get('bar', ''):>3} {r['over']:5.1f} "
                   f"{r['bright']:6.1f} {r['like']:5.2f}  {r['from'][:60]}")
    out.append(f"worst over {m['worstOver']} dB, quietest {m['quietest']} dB, worst bright {m['worstBright']} dB, "
               f"worst like {m['worstLike']}, crowded bars {m['crowdedBars'] or 'none'}")
    out.append("passes " + ", ".join(f"{k} {'yes' if v else 'NO'}" for k, v in m["passes"].items()))
    return "\n".join(out)


def main(argv: list[str]) -> None:
    def opt(k, d=None):
        return argv[argv.index(k) + 1] if k in argv else d
    music, fx = load(argv[0]), load(argv[1])
    events = json.load(open(argv[2]))
    bpm = float(opt("--bpm")) if opt("--bpm") else None
    rv = opt("--reveal")
    reveal = tuple(float(v) for v in rv.split(":")) if rv else None
    m = measure(music, fx, events, bpm, reveal, float(opt("--beat0", "0")))
    print(table(m))
    if opt("--json"):
        json.dump(m, open(opt("--json"), "w"), indent=1)


if __name__ == "__main__":
    main(sys.argv[1:])
