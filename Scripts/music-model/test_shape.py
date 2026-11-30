"""Checks of the reel plan and the arrangement that plays it, on made-up
music whose beat and parts are known.

    <music tools python> Scripts/music-model/test_shape.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose  # noqa: E402
import master  # noqa: E402
import shape  # noqa: E402

SR = shape.SR


def made_up(seconds=30.0, bpm=120.0, offset=0.0, seed=0):
    """Steady music at one energy throughout: a kick on every beat, hats on
    the eighths, a held chord and a bass note, the first downbeat at `offset`.
    The chord sits about where real music's mids do against its kick (at
    twice this level the master lifted the kick and bass out of the mix)."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    beat = 60.0 / bpm
    y = 0.06 * (np.sin(2 * np.pi * 220 * t) + np.sin(2 * np.pi * 277.2 * t) + np.sin(2 * np.pi * 329.6 * t))
    y += 0.15 * np.sin(2 * np.pi * 55 * t)
    hat = rng.standard_normal(int(0.03 * SR)) * np.exp(-np.arange(int(0.03 * SR)) / (0.006 * SR))
    hat = hat * 0.3
    k = np.arange(int(0.25 * SR)) / SR
    kick = 0.9 * np.sin(2 * np.pi * (50 + 80 * np.exp(-k / 0.03)) * k) * np.exp(-k / 0.08)
    for i, b in enumerate(np.arange(offset, seconds - 0.3, beat / 2)):
        a = int(b * SR)
        y[a:a + len(hat)] += hat[: n - a]
        if i % 2 == 0:
            # Accented on the bar's first beat so the bar lines can be found.
            y[a:a + len(kick)] += kick[: n - a] * (1.3 if (i // 2) % 4 == 0 else 1.0)
    y = np.stack([y, y], axis=1).astype(np.float32) * 0.5
    return y


def bars_of(seconds, bpm, offset):
    return [round(float(b), 3) for b in np.arange(offset, seconds, 4 * 60.0 / bpm)]


def test_plan_covers_the_track_on_bar_lines():
    bars = bars_of(30.0, 120.0, 0.0)
    p = shape.plan(30.0, 10.0, bars)
    kinds = [s["kind"] for s in p]
    assert kinds == ["build", "hit", "breakdown", "rebuild", "lift"], kinds
    # The build into the hit is at least 9.5 s, so it is heard coming.
    assert p[1]["start"] - p[0]["start"] >= 9.5 or p[0]["start"] == 0.0
    assert p[0]["start"] == 0.0 and p[-1]["end"] == 30.0
    for a, b in zip(p, p[1:]):
        assert a["end"] == b["start"], (a, b)
        assert any(abs(b["start"] - x) < 1e-6 for x in bars), b
    hit = [s for s in p if s.get("cue")]
    assert len(hit) == 1 and hit[0]["kind"] == "hit" and hit[0]["start"] == 10.0


def test_a_late_cue_is_the_lift_with_a_first_hit_before_it():
    bars = bars_of(45.0, 120.0, 0.0)
    p = shape.plan(45.0, 40.0, bars)
    kinds = [s["kind"] for s in p]
    assert kinds[-1] == "lift" and p[-1].get("cue") and p[-1]["start"] == 40.0, p
    assert "hit" in kinds and "breakdown" in kinds, kinds
    hit = next(s for s in p if s["kind"] == "hit")
    assert hit["start"] < 30.0


def test_no_room_no_plan():
    assert shape.plan(30.0, 1.0, bars_of(30.0, 120.0, 0.0)) == []
    assert shape.plan(8.0, 4.0, bars_of(8.0, 120.0, 0.0)) == []
    assert shape.plan(30.0, None, bars_of(30.0, 120.0, 0.0)) == []


def test_downbeats_find_the_accented_beat():
    y = made_up(20.0, 120.0, offset=0.5)
    beats = compose.beat_grid(y, 120.0, 20.0)
    bars = shape.downbeats(y, beats, 20.0)
    assert len(bars) >= 8
    # Bar lines at 0.5 + 2k.
    assert all(abs(((b - 0.5) / 2.0) - round((b - 0.5) / 2.0)) < 0.03 for b in bars), bars[:4]


def test_aligned_puts_a_bar_line_on_the_cue():
    y = made_up(34.0, 120.0, offset=0.7)
    bars = bars_of(34.0, 120.0, 0.7)
    out, skip = compose.aligned(y, 30.0, bars, 10.0)
    assert out.shape == (30 * SR, 2)
    # The bar at 10.7 moves to 10.0.
    assert abs(skip - 0.7) < 1e-6


def test_aligned_can_start_after_the_models_intro():
    # Told 6 s more, the take starts on the first bar line at least 6 s in
    # (less half a bar) that falls on the cue, so the open is the music's
    # own body with its parts held back, not the model's intro.
    y = made_up(40.0, 120.0, offset=0.7)
    bars = bars_of(40.0, 120.0, 0.7)
    out, skip = compose.aligned(y, 30.0, bars, 10.0, lead=6.0)
    assert out.shape == (30 * SR, 2)
    assert abs(skip - 6.7) < 1e-6, skip
    # Cut into the music, it comes in over a few milliseconds, no click.
    assert abs(float(out[0, 0])) < 1e-3
    # Never past the audio there is: too short, it starts as early as it can.
    out, skip = compose.aligned(y[: int(37.5 * SR)], 30.0, bars, 10.0, lead=8.0)
    assert out.shape == (30 * SR, 2) and skip <= 7.5 + 1e-6, skip


def test_only_a_longer_planned_take_leaves_out_the_models_intro():
    # A 15 s request keeps the model's own intro (its hit fell under its
    # build when told 6 s more); 20 s and longer leave it out; a take with
    # no moment never does.
    assert compose.intro_skip(15.0, True) == 0.0
    assert compose.intro_skip(20.0, True) == compose.INTRO_SKIP
    assert compose.intro_skip(60.0, True) == compose.INTRO_SKIP
    assert compose.intro_skip(60.0, False) == 0.0


def test_one_steady_take_arranged_and_mastered_has_the_shape():
    bpm = 120.0
    y = made_up(40.0, bpm)
    bars = bars_of(40.0, bpm, 0.0)
    p = shape.plan(40.0, 14.0, bars)
    out = shape.arrange(y, p, bpm, seed=3)
    assert out.shape == y.shape and np.isfinite(out).all()
    m, done = master.master(out, None, plan=p)
    # Within 0.4 LU here: this made-up kick starts on a full cycle, which the
    # true peak guard catches by lowering the whole track a few tenths (real
    # takes land within 0.1, measured on the 13 request set).
    assert abs(done["lufs"] - master.TARGET_LUFS) <= 0.4, done
    assert done["truePeak"] <= master.CEILING_DBTP, done
    r = shape.report(m, bpm, sections=p)
    assert r["checks"]["hit"], r["hit"]
    assert r["checks"]["lift"], r["lift"]
    assert r["checks"]["densityRises"] and r["checks"]["densityFalls"], r["densityAtHit"]
    c = shape.clarity(m, p, bars=bars)
    assert c["pass"], {k: v for k, v in c.items() if k != "perSecond"}


def test_a_muffled_open_fails_clarity():
    # The 2026-11-30 arrangement: the first 10 s through a 1500 Hz low pass.
    bpm = 120.0
    y = made_up(30.0, bpm).astype(np.float64)
    X = np.fft.rfft(y[: 10 * SR], axis=0)
    f = np.fft.rfftfreq(10 * SR, 1.0 / SR)
    y[: 10 * SR] = np.fft.irfft(X / np.sqrt(1 + (f / 1500.0) ** 4)[:, None], n=10 * SR, axis=0)
    c = shape.clarity(y.astype(np.float32))
    assert not c["checks"]["fullBand"], c["dull"]
    assert set(range(1, 9)) <= set(c["dull"]), c["dull"]
    assert all(i >= 9 for i in range(30) if i in c["dull"] and i > 10), c["dull"]


def test_a_lurch_off_the_plan_is_caught_and_a_planned_hit_is_not():
    bpm = 120.0
    y = made_up(40.0, bpm)
    g = np.ones(len(y), dtype=np.float32)
    g[int(20 * SR):int(26 * SR)] = 10 ** (-10 / 20)
    c = shape.clarity(y * g[:, None])
    assert c["lurches"], c["lurches"]
    assert any(18.0 <= l["t"] <= 21.0 and l["db"] < -4 for l in c["lurches"]), c["lurches"]
    assert any(24.0 <= l["t"] <= 27.0 and l["db"] > 4 for l in c["lurches"]), c["lurches"]
    # The same rise on a planned hit at 26 s is the hit, not a lurch.
    hit = [{"kind": "build", "start": 0.0, "end": 26.0}, {"kind": "hit", "start": 26.0, "end": 40.0}]
    c = shape.clarity(y * g[:, None], hit)
    assert not any(l["db"] > 0 for l in c["lurches"]), c["lurches"]


def test_lra_reads_a_known_range():
    bpm = 120.0
    y = made_up(40.0, bpm)
    assert shape.lra(shape._kpower(y)) < 1.5
    g = np.ones(len(y), dtype=np.float32)
    g[: 20 * SR] = 10 ** (-10 / 20)
    assert 8.5 <= shape.lra(shape._kpower(y * g[:, None])) <= 11.0


def test_the_arrangement_never_filters_or_rides_the_music():
    """What is held back is the kick, the bass and the drums' top, each at
    full bandwidth: the sustained music above the bass is the same sound in
    every section, so every second keeps its high band (the user, 2026-11-30:
    'i do not every want muffled')."""
    bpm = 120.0
    y = made_up(40.0, bpm)
    p = shape.plan(40.0, 14.0, bars_of(40.0, bpm, 0.0))
    out = shape.arrange(y, p, bpm, seed=3)
    a, b = shape.hf_shares(y), shape.hf_shares(out)
    for i in range(len(a) - 1):
        assert b[i] >= 0.6 * a[i], (i, a[i], b[i])


def test_the_shape_is_not_just_a_fader():
    """The kick and bass come back at the hit and the rest of the music is
    the same sound throughout: the low octaves play far louder in the hit
    than in the open and the breakdown, the mids within a dB or two. A
    fader would move them together."""
    bpm = 120.0
    y = made_up(30.0, bpm)
    p = shape.plan(30.0, 10.0, bars_of(30.0, bpm, 0.0))
    out = shape.arrange(y, p, bpm)

    def octave_db(x, a, b, lo, hi):
        seg = shape._mono(x[int(a * SR):int(b * SR)])
        P = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2
        f = np.fft.rfftfreq(len(seg), 1.0 / SR)
        return 10 * np.log10(P[(f >= lo) & (f < hi)].sum() + 1e-12)

    hit = next(s for s in p if s["kind"] == "hit")
    down = next(s for s in p if s["kind"] == "breakdown")
    first = p[0]
    for held in (first, down):
        a, b = held["start"] + 0.5, min(held["end"], held["start"] + 4.0) - 0.5
        low = octave_db(out, hit["start"] + 0.5, hit["start"] + 3.5, 30, 130) - octave_db(out, a, b, 30, 130)
        mid = octave_db(out, hit["start"] + 0.5, hit["start"] + 3.5, 200, 400) - octave_db(out, a, b, 200, 400)
        assert low >= 8.0, (held["kind"], low)
        assert abs(mid) <= 2.0, (held["kind"], mid)
    r = shape.report(out, bpm, sections=p)
    assert r["checks"]["densityFalls"], r["densityAtHit"]


def test_risers_and_impacts_are_made_per_request():
    rng = np.random.default_rng(1)
    a = shape.riser(4.0, rng)
    b = shape.riser(4.0, np.random.default_rng(2))
    assert a.shape[0] == 2 and np.isfinite(a).all()
    # Swells: the last second far louder than the first.
    first = np.sqrt(np.mean(a[:, :SR] ** 2))
    last = np.sqrt(np.mean(a[:, -SR:] ** 2))
    assert 20 * np.log10(last / first) > 15
    assert not np.allclose(a, b)
    hit = shape.impact(rng, 0.5)
    assert hit.shape[0] == 2 and np.isfinite(hit).all()
    # Full band itself: the second it lands carries a share above 4 kHz like
    # real music's hits (1 to 3 per cent), so the hit never reads as muffled
    # under a sub boom (2026-11-30: a crack low passed at 3.5 kHz under a
    # loud sub read 0.1 to 0.4 per cent on four hits).
    share = shape.hf_shares(hit.T)
    assert share[0] >= 0.02, share


def test_a_flat_take_fails_the_report():
    bpm = 120.0
    y = master.master(made_up(30.0, bpm), None)[0]
    r = shape.report(y, bpm, cue=10.0)
    assert r["pass"] is False
    assert not r["checks"]["hit"]


def test_jumps_are_judged_prepared_and_on_the_bar():
    bpm = 120.0
    y = made_up(30.0, bpm)
    n = len(y)
    g = np.ones(n, dtype=np.float32)
    # Unprepared slam off the bar: 15 dB quieter, then full at 13.3 s.
    g[: int(13.3 * SR)] = 10 ** (-15 / 20)
    r = shape.report(y * g[:, None], bpm)
    assert r["jumps"], r["every3s"]
    j = r["jumps"][0]
    assert abs(j["t"] - 13.3) < 0.3, j
    assert not j["prepared"] and not j["onBar"], j
    assert r["unprepared"]


def test_a_slowed_take_keeps_its_plan_on_its_own_bar_lines():
    # A take played a touch slower so its ending lands on the edit's end:
    # its sections, its bar lines and its tempo all move together, so the
    # shape is judged on the bars the music now plays (on 2026-11-30 the
    # sections moved and the bars did not, and a lift on its bar line read
    # as 0.65 s off it).
    bars = [round(0.76 + 2.18 * i, 3) for i in range(28)]
    plan = [{"kind": "open", "start": 0.0, "end": 9.48, "bars": bars, "tempo": 110.0},
            {"kind": "lift", "start": 40.0, "end": 60.0, "cue": True}]
    rate = 1.0164
    out = compose.stretched_plan(plan, rate, 60.0)
    assert out[1]["start"] == round(40.0 * rate, 3), out
    assert out[1]["end"] == 60.0, out
    assert any(abs(b - out[1]["start"]) < 1e-3 for b in out[0]["bars"]), out[0]["bars"]
    assert abs(out[0]["tempo"] - 110.0 / rate) < 1e-3, out[0]
    assert all(b < 60.0 for b in out[0]["bars"])
    assert plan[0]["bars"][18] == 40.0  # the take's own plan is left as it was


def test_more_takes_only_while_none_is_in_the_asked_mode():
    # Words that ask for a major key and three takes that read minor: up to
    # MORE_FOR_MODE more, stopping at the first major one; words that ask
    # for no mode get exactly the takes asked for.
    real = compose.take
    modes = iter(["minor", "minor", "minor", "minor", "major", "minor", "minor"])
    made = []

    def fake(model, prompt, seconds, bpm, peak, seed, steps, stop, arrange=True, told=None):
        mode = next(modes)
        made.append(mode)
        return {"seed": seed, "told": seconds, "ends": seconds, "realEnding": True, "endsWithinBeat": True,
                "jump": None, "peak": None, "plan": [], "audio": None,
                "coherence": {"mode": mode, "keyFit": 0.9, "openingSilence": 0.0, "dropout": 0.0,
                              "holes": [], "endInKey": True, "oneSong": True}}
    try:
        compose.take = fake
        out = compose.compose(None, "uplifting pop, major key, instrumental", 20.0, takes=3, master=False)
        assert made == ["minor", "minor", "minor", "minor", "major"], made
        assert out[0]["coherence"]["mode"] == "major", out[0]
        made.clear()
        modes = iter(["minor"] * 3)
        compose.compose(None, "driving pop, instrumental", 20.0, takes=3, master=False)
        assert len(made) == 3, made
    finally:
        compose.take = real


def test_more_takes_only_while_none_is_full_band_and_steady():
    # Takes whose own playing is dull in places or lurches: up to
    # MORE_FOR_MODE more, stopping at the first that is clear.
    real_take, real_clarity = compose.take, shape.clarity
    clear = iter([False, False, False, False, True, False])
    made = []

    def fake(model, prompt, seconds, bpm, peak, seed, steps, stop, arrange=True, told=None):
        ok = next(clear)
        made.append(ok)
        return {"seed": seed, "told": seconds, "ends": seconds, "realEnding": True, "endsWithinBeat": True,
                "jump": None, "peak": None, "plan": [], "audio": np.zeros((10, 2), dtype=np.float32) + ok,
                "coherence": {"mode": "major", "keyFit": 0.9, "openingSilence": 0.0, "dropout": 0.0,
                              "holes": [], "endInKey": True, "oneSong": True}}

    def fake_clarity(y, sections=None, steady=False, bars=None):
        ok = bool(y.max() > 0)
        return {"checks": {"fullBand": ok, "noLurch": True}, "pass": ok}
    try:
        compose.take, shape.clarity = fake, fake_clarity
        out = compose.compose(None, "uplifting pop, major key, instrumental", 20.0, takes=3, master=False)
        assert made == [False, False, False, False, True], made
        assert out[0]["clear"] is True, out[0]
    finally:
        compose.take, shape.clarity = real_take, real_clarity


def test_a_short_reel_with_no_room_for_an_open_still_builds():
    # 15 s with its hit at 10 s: the build starts the track and still rises
    # into the hit, full band, with no lurch.
    bpm = 122.0
    y = made_up(15.0, bpm)
    bars = bars_of(15.0, bpm, 0.0)
    p = shape.plan(15.0, 10.0, bars)
    assert p[0]["kind"] == "build", p
    a = shape.arrange(y, p, bpm, seed=3)
    m, _ = master.master(a, None, plan=p)
    # The build rises and the hit lands inside clarity's bars as arranged;
    # full band and no lurch as mastered. (The master lifts this made-up
    # music's chord 5 dB toward real music's balance, which leaves its kick
    # and bass worth about a dB: real takes keep 2 to 4, measured on the 13
    # request set on 2026-11-30.)
    c = shape.clarity(a, p, bars=bars)
    for k in ("hitSize", "buildRises"):
        assert c["checks"][k], (k, {k2: v for k2, v in c.items() if k2 != "perSecond"})
    c = shape.clarity(m, p, bars=bars)
    for k in ("fullBand", "noLurch", "lra", "neverUnderHit"):
        assert c["checks"][k], (k, {k2: v for k2, v in c.items() if k2 != "perSecond"})


if __name__ == "__main__":
    import time
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        started = time.time()
        t()
        print(f"ok  {t.__name__}  {time.time() - started:.1f}s")
    print(f"{len(tests)} passed")
