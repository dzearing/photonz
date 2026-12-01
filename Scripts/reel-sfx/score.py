"""A reel's music and its sound effects finished together, as one sound file.

    python3 -I Scripts/reel-sfx/score.py <plan.json> <out dir>

The plan:

    {"length": 30, "style": "energetic", "loudness": -15.4, "bpm": 128, "beat0": 0.015,
     "reveal": [20.6, 24.4],
     "music": {"file": "...wav", "volumeDB": 6, "level": [{"seconds": 0, "dB": 0}, ...],
               "fadeInSeconds": 0.2, "fadeOutSeconds": 1.2},
     "effects": [{"name": "send", "kind": "tap", "at": 14.96, "file": "...wav", "from": "...",
                  "over": -5, "land": 0.0}]}

`land` is where in the effect its moment is (s from its start, or "peak" for
its loudest 10 ms): a whoosh is placed so its peak lands on the cut, a riser
so its end lands on the hit.

Each effect, in order:

1. Tone: its six bands (master.BANDS) moved half way toward the music's own
   balance in the two seconds round it (at most 6 dB down, 3 dB up, never
   lifting a band it does not play), so it is voiced like the song.
2. Room: the music chain's own room for this kind of music (produce.py); the
   club family has none, so a short one (0.6 s, 20 dB under), the same for
   every effect, so they sit in one space.
3. Level: set so its loudest 400 ms is `over` dB against the music in the
   same 400 ms (K-weighted), and cut further above 4 kHz until it is no more
   than 3 dB brighter than the music there.

Then the music (with its own fades and level line, as the editor plays it)
and every effect are summed and go through the master's limiter together
(master.limit, the same true peak ceiling the music was mastered to), at
`loudness` (the integrated level to match, so a before and after compare at
the same loudness). Writes score.wav (the finished sound), music.wav and
effects.wav (each as it plays inside score.wav, for measure.py) and
events.json.
"""
from __future__ import annotations

import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
sys.path.insert(0, HERE)
import master  # noqa: E402
import measure as M  # noqa: E402
import produce  # noqa: E402

SR = 44_100
SHORT_ROOM = (-20.0, 0.6)
# The most an effect may be brighter above 4 kHz than the music round it
# (dB). The bar is 6; this leaves room for an AAC export, whose own coding
# error (about 20 dB under the music, and bright) reads as brightness when
# an effect is measured back out of the exported file.
BRIGHT_MOST = 3.0


def music_track(spec: dict, n: int) -> np.ndarray:
    y = M.load(spec["file"])[:, :n]
    y = np.pad(y, ((0, 0), (0, n - y.shape[1])))
    t = np.arange(n) / SR
    g = np.full(n, 10 ** (spec.get("volumeDB", 0) / 20))
    L = spec.get("level")
    if L:
        g *= 10 ** (np.interp(t, [p["seconds"] for p in L], [p["dB"] for p in L]) / 20)
    fi, fo = spec.get("fadeInSeconds", 0), spec.get("fadeOutSeconds", 0)
    if fi:
        g *= np.clip(t / fi, 0, 1)
    if fo:
        g *= np.clip((n / SR - t) / fo, 0, 1)
    return y * g[None, :]


def band_db(x: np.ndarray) -> dict:
    m = x.mean(axis=0)
    p = np.abs(np.fft.rfft(m * np.hanning(len(m)))) ** 2
    f = np.fft.rfftfreq(len(m), 1 / SR)
    tot = p.sum() + 1e-20
    return {b: 10 * math.log10(p[(f >= lo) & (f < hi)].sum() / tot + 1e-12) for b, lo, hi in master.BANDS}


def eq(x: np.ndarray, gains: dict) -> np.ndarray:
    """Band gains (dB), joined smoothly on a log frequency axis."""
    n = x.shape[1]
    nfft = master.fast_len(n)
    f = np.fft.rfftfreq(nfft, 1 / SR)
    centres = [math.sqrt(lo * hi) for _, lo, hi in master.BANDS]
    g = np.interp(np.log(np.maximum(f, 1.0)), np.log(centres), [gains[b] for b, _, _ in master.BANDS])
    return np.fft.irfft(np.fft.rfft(x, nfft, axis=1) * (10 ** (g / 20))[None, :], nfft, axis=1)[:, :n]


def shelf(x: np.ndarray, db: float, at: float = 4000.0) -> np.ndarray:
    n = x.shape[1]
    nfft = master.fast_len(n)
    f = np.fft.rfftfreq(nfft, 1 / SR)
    g = 10 ** (db * np.clip(np.log2(np.maximum(f, 1) / (at / 2)), 0, 1) / 20)
    return np.fft.irfft(np.fft.rfft(x, nfft, axis=1) * g[None, :], nfft, axis=1)[:, :n]


def voiced(fx: np.ndarray, around: np.ndarray) -> tuple[np.ndarray, dict]:
    e, m = band_db(fx), band_db(around)
    gains = {}
    for b in e:
        want = 0.5 * (m[b] - e[b])
        gains[b] = 0.0 if e[b] < -40 else float(np.clip(want, -6.0, 3.0))
    return eq(fx, gains), {b: round(v, 1) for b, v in gains.items()}


def place(n: int, clip: np.ndarray, at: float) -> np.ndarray:
    out = np.zeros((2, n))
    i = int(round(at * SR))
    a = max(0, -i)
    m = min(clip.shape[1] - a, n - max(i, 0))
    if m > 0:
        out[:, max(i, 0):max(i, 0) + m] = clip[:, a:a + m]
    return out


def landing(clip: np.ndarray, land) -> float:
    if land == "peak":
        m = np.abs(clip).mean(axis=0)
        blk = int(0.01 * SR)
        e = np.add.reduceat(m ** 2, np.arange(0, len(m), blk))
        return float(np.argmax(e) * blk / SR)
    if land == "end":
        return clip.shape[1] / SR
    return float(land or 0.0)


def build(plan: dict) -> dict:
    n = int(plan["length"] * SR)
    music = music_track(plan["music"], n)
    style = plan.get("style", "general")
    st = produce.settings(produce.style_of(style))
    room_db, decay = (st["room"], st["decay"]) if st.get("room") is not None else SHORT_ROOM
    km = master._k(music)
    w = int(M.WINDOW * SR)
    fx_total = np.zeros((2, n))
    events = []
    for e in plan["effects"]:
        clip = M.load(e["file"])
        start = e["at"] - landing(clip, e.get("land", 0.0))
        a, b = int(max(0, e["at"] - 1.0) * SR), int(min(n / SR, e["at"] + 1.0) * SR)
        clip, gains = voiced(clip, music[:, a:b])
        tail = np.zeros((2, int(decay * SR) + int(0.05 * SR)))
        clip = produce.room(np.concatenate([clip, tail], axis=1), room_db, decay)
        y = place(n, clip, start)
        # Brightness first (it changes the level), then the level.
        span = (start, start + clip.shape[1] / SR)
        ev = {"name": e["name"], "kind": e["kind"], "at": round(max(0.0, span[0]), 3),
              "length": round(min(n / SR, span[1]) - max(0.0, span[0]) - decay, 3), "from": e.get("from", "")}
        cut = 0.0
        for _ in range(4):
            r = M.measure(music, y, [ev])["effects"][0]
            if r["bright"] <= BRIGHT_MOST:
                break
            y = shelf(y, -(r["bright"] - BRIGHT_MOST + 0.5))
            cut += r["bright"] - BRIGHT_MOST + 0.5
        r = M.measure(music, y, [ev])["effects"][0]
        y *= 10 ** ((e.get("over", -4.0) - r["over"]) / 20)
        fx_total += y
        events.append({**ev, "toneDb": gains, "brightCutDb": round(cut, 1), "room": [room_db, decay],
                       "landsAt": e["at"]})
    mix = music + fx_total
    # The master's limiter over the sum, at the loudness asked.
    target = plan.get("loudness")
    g = 1.0
    for _ in range(4):
        lim = master.limit(mix * g)
        if target is None:
            break
        miss = target - master.integrated(lim)
        if abs(miss) < 0.05:
            break
        g *= 10 ** (miss / 20)
    out = master.limit(mix * g)
    gain = np.divide(out, mix * g, out=np.ones_like(out), where=np.abs(mix * g) > 1e-6).mean(axis=0)
    gain = np.clip(gain, 0, 1)
    return {"score": out, "music": music * g * gain[None, :], "effects": fx_total * g * gain[None, :],
            "events": events, "lufs": round(master.integrated(out), 1), "truePeak": round(master.true_peak(out), 1),
            "limiterMostDb": round(float(20 * np.log10(max(gain.min(), 1e-6))), 1)}


def main(argv: list[str]) -> None:
    plan = json.load(open(argv[0]))
    out = argv[1]
    os.makedirs(out, exist_ok=True)
    r = build(plan)
    for k in ("score", "music", "effects"):
        M.save(os.path.join(out, f"{k}.wav"), r[k])
    json.dump(r["events"], open(os.path.join(out, "events.json"), "w"), indent=1)
    m = M.measure(r["music"], r["effects"], r["events"], plan.get("bpm"), tuple(plan["reveal"]) if plan.get("reveal") else None,
                  plan.get("beat0", 0.0))
    m.update(lufs=r["lufs"], truePeak=r["truePeak"], limiterMostDb=r["limiterMostDb"])
    json.dump(m, open(os.path.join(out, "measures.json"), "w"), indent=1)
    print(M.table(m))
    print(f"score {r['lufs']} LUFS, true peak {r['truePeak']} dBTP, limiter took at most {-r['limiterMostDb']} dB")


if __name__ == "__main__":
    main(sys.argv[1:])
