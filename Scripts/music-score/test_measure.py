"""Checks of the measuring script's own rules, on made-up beats and audio
whose answer is known (no reference music needed).

    Scripts/music-score/score.sh test
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import coherence as C  # noqa: E402
import score as S  # noqa: E402


def beats_at(bpm: float, n: int, start: float = 0.0) -> np.ndarray:
    return start + np.arange(n) * 60.0 / bpm


def test_window_tempo_keeps_a_beat_pulled_onto_a_sixteenth() -> None:
    # 90 BPM, and from the 9th beat on the tracker sits a quarter beat early
    # (onto syncopated sixteenths), then slips again on the last one: the
    # emotional epic of 2026-12-01, whose plain line read 95.2.
    b = beats_at(90.0, 15)
    b[8:] -= 0.25 * 60 / 90
    b[-1] -= 0.25 * 60 / 90
    assert abs(C.fit_bpm(b) - 90.0) > 2.0, C.fit_bpm(b)  # the old reading tilts
    assert abs(C.window_bpm(b) - 90.0) < 0.5, C.window_bpm(b)


def test_window_tempo_still_reads_a_real_tempo() -> None:
    for bpm in (86.0, 120.0, 138.0, 172.0):
        assert abs(C.window_bpm(beats_at(bpm, 20)) - bpm) < 0.2
    # A missed beat keeps its place.
    b = np.delete(beats_at(124.0, 20), 7)
    assert abs(C.window_bpm(b) - 124.0) < 0.2


def test_take_tempo_follows_its_clear_windows() -> None:
    # Tense epic, 2026-12-01: both clear windows at 119.9, the line through
    # every beat (loose ones too) at 123.8.
    t = C.take_tempo(123.8, [119.9, 119.9])
    assert not any(not C.same_tempo(w, t) for w in [119.9, 119.9])
    # One window clearly elsewhere still fails against the rest.
    t = C.take_tempo(130.0, [136.0, 92.0, 136.0])
    assert not C.same_tempo(92.0, t) and C.same_tempo(136.0, t)
    # No clear window: the whole line stands.
    assert C.take_tempo(123.8, []) == 123.8


def tone(seconds: float, gains: np.ndarray) -> np.ndarray:
    t = np.arange(int(seconds * S.SR)) / S.SR
    y = 0.2 * np.sin(2 * np.pi * 220 * t) * np.interp(t, np.linspace(0, seconds, len(gains)), gains)
    return np.stack([y, y])


def test_evenness_leaves_out_a_closing_fade_but_not_a_swell() -> None:
    import pyloudnorm as pyln
    meter = pyln.Meter(S.SR)
    steady = np.ones(41)
    fade = steady.copy()
    fade[-10:] = np.linspace(1.0, 0.02, 10)   # the last 5 s fall away
    swell = steady.copy()
    swell[-10:] = np.linspace(1.0, 3.0, 10)   # the last 5 s grow
    assert not C.evenness(meter, tone(20, steady), 20.0)["fails"]
    assert not C.evenness(meter, tone(20, fade), 20.0)["fails"], C.evenness(meter, tone(20, fade), 20.0)
    assert C.evenness(meter, tone(20, swell), 20.0)["fails"]


def test_evenness_reads_a_1s_rise_on_the_3s_loudness() -> None:
    import pyloudnorm as pyln
    meter = pyln.Meter(S.SR)
    # 0.5 s steps: a lone half second 3 dB up (a bell strike) is no swell...
    strike = np.ones(41)
    strike[20] = 10 ** (3 / 20)
    r = C.evenness(meter, tone(20, strike), 20.0)
    assert r["riseIn1s"] <= 2.0 and "inside 1 s" not in " ".join(r["fails"]), r
    # ...a step up of 6 dB that stays is.
    step = np.ones(41)
    step[20:] = 10 ** (6 / 20)
    r = C.evenness(meter, tone(20, step), 20.0)
    assert r["riseIn1s"] > 2.0 and any("inside 1 s" in f for f in r["fails"]), r


def test_a_planned_take_is_not_judged_on_its_shaped_level() -> None:
    ref = {"curve": {}, "ranges": {
        "loudness.range": {"min": 1.0, "max": 10.0},
        "structure.wander": {"min": 0.0, "max": 2.2},
        "loudness.truePeak": {"min": -9.0, "max": -1.0},
    }}
    m = {"loudness": {"range": 14.8, "truePeak": -1.2}, "structure": {"wander": 3.1, "pulse": True}}
    lines = {l["line"]: l for l in S.judge(m, ref)}
    assert lines["loudness.range"]["inside"] is False and lines["structure.wander"]["inside"] is False
    m["planned"] = True
    lines = {l["line"]: l for l in S.judge(m, ref)}
    assert lines["loudness.range"]["inside"] is None and lines["loudness.range"]["planned"]
    assert lines["structure.wander"]["inside"] is None
    assert lines["loudness.truePeak"]["inside"] is True  # every other line still judged


if __name__ == "__main__":
    n = 0
    for name, f in sorted(globals().items()):
        if name.startswith("test_") and callable(f):
            f()
            n += 1
            print("ok", name)
    print(f"{n} checks passed")
