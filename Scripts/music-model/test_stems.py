"""Checks of stems.py on made-up music whose answer is known: stems that sum
back, a part dropped and brought back on the bar, bars played again with no
click at the joins, and a click the seam measure has to find.

    Scripts/music-model/stems.sh test     (or the music tools' python: numpy only)

Plain asserts and numpy only.
"""
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import stems as ST  # noqa: E402

SR = ST.SR


def made_up(seconds=16.0, bpm=120.0, seed=0):
    """A kick on every beat, a 110 Hz bass note and a chord, each its own
    stem, so the true stems are known."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    beat = 60.0 / bpm
    kick = np.zeros(n)
    for b in np.arange(0, seconds, beat):
        i = int(b * SR)
        k = np.arange(min(int(0.15 * SR), n - i)) / SR
        kick[i:i + len(k)] += 0.6 * np.sin(2 * np.pi * (50 + 80 * np.exp(-k * 30)) * k) * np.exp(-k * 18)
    bass = 0.3 * np.sin(2 * np.pi * 110.0 * t)
    chord = 0.1 * sum(np.sin(2 * np.pi * f * t + rng.uniform(0, 6)) for f in (261.6, 329.6, 392.0))
    st = lambda x: np.stack([x, x], axis=1)
    return {"drums": st(kick), "bass": st(bass), "other": st(chord)}


def test_exact_sums_back():
    parts = made_up()
    take = ST.total(parts)
    guess = {k: v * 0.9 for k, v in parts.items()}
    assert ST.residual_db(take, guess) > -25.0
    fixed = ST.exact(take, guess)
    assert np.max(np.abs(ST.total(fixed) - take)) < 1e-12
    assert ST.residual_db(take, fixed) < -100.0


def test_median_split_sums_back():
    parts = made_up(seconds=6.0)
    take = ST.total(parts)
    split = ST.median_split(take)
    assert set(split) == {"drums", "bass", "rest"}
    assert ST.residual_db(take, split) < -60.0, ST.residual_db(take, split)


def test_levels_drop_and_return_on_the_bar():
    bars, bar = [0.0], 2.0  # 120 bpm
    n = int(16 * SR)
    g = ST.levels(n, [{"from": 2, "to": 4, "db": None}], bars, bar)
    guard, ramp = int(ST.GUARD_S * SR), int(ST.RAMP_S * SR)
    out_at, back_at = int(4.0 * SR) - guard, int(8.0 * SR) - guard
    assert g[out_at - ramp - 1] == 1.0, "full until the ramp starts"
    assert g[out_at] == 0.0 and g[int(6 * SR)] == 0.0, "silent through the dropped bars"
    assert g[back_at] == 1.0, "back in full before the downbeat"
    assert abs(g[int(8.0 * SR)] - 1.0) < 1e-12, "the downbeat that brings it back plays whole"
    assert np.all(np.diff(g[out_at - ramp:out_at + 1]) <= 1e-12), "the ramp only falls"
    # A level, not just silence.
    g2 = ST.levels(n, [{"from": 1, "to": None, "db": -6.0}], bars, bar)
    assert abs(g2[int(10 * SR)] - 10 ** (-6 / 20)) < 1e-9


def test_mix_moves_one_stem_only():
    parts = made_up()
    bars, bar = [0.0], 2.0
    y = ST.mix(parts, {"drums": [{"from": 2, "to": 4, "db": None}]}, bars, bar)
    mid = slice(int(5 * SR), int(7 * SR))
    assert np.allclose(y[mid], parts["bass"][mid] + parts["other"][mid]), "drums gone, the rest untouched"
    assert np.allclose(y[: int(3 * SR)], ST.total(parts)[: int(3 * SR)])


def test_repeat_bars_keeps_stems_together_and_lengths():
    parts = made_up(seconds=16.0)
    bars, bar = [0.0], 2.0
    plan = [(None, 6), (2, 6), (6, None)]
    out, joins, sources = ST.repeat_bars(parts, bars, bar, plan)
    n = len(parts["drums"])
    assert all(len(v) == n + 4 * int(round(bar * SR)) for v in out.values())
    assert len(joins) == 2 and len(sources) == 2
    together, _, _ = ST.repeat_bars({"all": ST.total(parts)}, bars, bar, plan)
    assert np.allclose(ST.total(out), together["all"]), "the stems cut at the same samples as the mix"


def test_seam_finds_a_click_and_not_a_crossfade():
    # A sine whose period does not divide the bar: a hard splice back four
    # bars lands mid cycle, a step the ear hears as a click.
    t = np.arange(int(16 * SR)) / SR
    x = 0.5 * np.sin(2 * np.pi * 217.3 * t)
    take = np.stack([x, x], axis=1)
    bars, bar = [0.0], 2.0
    plan = [(None, 6), (2, 6), (6, None)]
    keep = ST.XFADE_S
    try:
        ST.XFADE_S = 1.0 / SR
        hard, joins, sources = ST.repeat_bars({"a": take}, bars, bar, plan)
    finally:
        ST.XFADE_S = keep
    soft, joins2, sources2 = ST.repeat_bars({"a": take}, bars, bar, plan)
    h = ST.seam_db(hard["a"], joins, take, sources)
    s = ST.seam_db(soft["a"], joins2, take, sources2)
    assert h[0] > 6.0, h
    assert s[0] < 1.5, s
    # The join back into the take's own continuation is the take itself.
    assert abs(s[1]) < 0.5, s


def test_stretch_plan_lands_near_the_ask_and_keeps_the_ending():
    bar = 60.0 / 128 * 4
    bars = [round(0.1 + i * bar, 3) for i in range(16) if 0.1 + i * bar < 30.0]
    plan = ST.stretch_plan(bars, bar, 30.0, 45.0, phrase0=0)
    assert plan[0][0] is None and plan[-1][1] is None, "starts at the start, ends on the take's own ending"
    added = sum((b - a) for a, b in plan[1:-1]) * bar
    assert abs(30.0 + added - 45.0) <= bar, added
    # Every repeated stretch starts on a bar of the phrase that ends where the ending starts.
    end = plan[-1][0]
    assert end % 4 == 0 and all(b == end for _, b in plan[1:-1])
    assert ST.stretch_plan(bars, bar, 30.0, 30.0, phrase0=0) == [(None, None)]


def test_seam_on_bar_lines_of_a_made_up_track():
    parts = made_up(seconds=16.0)
    take = ST.total(parts)
    bars, bar = [0.0], 2.0
    out, joins, sources = ST.repeat_bars(parts, bars, bar, [(None, 6), (2, 6), (6, None)])
    seams = ST.seam_db(ST.total(out), joins, take, sources)
    assert max(seams) < 1.5, seams


def test_snap_finds_the_downbeat_the_music_plays():
    # Kicks 33 ms before a grid that says 0, 2, 4 ...: the lines move onto them.
    parts = made_up(seconds=12.0)
    drums = np.roll(parts["drums"], -int(0.033 * SR), axis=0)
    snapped = ST.snap_bars(drums, [2.0, 4.0, 6.0, 8.0])
    assert all(abs(s - (g - 0.033)) <= 0.002 for s, g in zip(snapped, [2.0, 4.0, 6.0, 8.0])), snapped
    # No hit near a line: it stays where the grid put it.
    quiet = parts["other"]
    assert ST.snap_bars(quiet, [2.0, 4.0]) == [2.0, 4.0]
    # Lines past the take's own are counted on by whole bars.
    assert ST.bar_at([1.0, 3.1, 5.0], 2.0, 4) == 9.0 and ST.bar_at([1.0, 3.1, 5.0], 2.0, 1) == 3.1


if __name__ == "__main__":
    ran = 0
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            ran += 1
            print("ok", name)
    print(f"{ran} checks passed")
