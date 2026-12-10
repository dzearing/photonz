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
    assert kinds == ["open", "build", "lift", "end"], kinds
    # The build into the hit is a whole phrase, so it is heard coming.
    assert p[1]["end"] - p[1]["start"] == 8.0, p
    assert p[0]["start"] == 0.0 and p[-1]["end"] == 30.0
    for a, b in zip(p, p[1:]):
        assert a["end"] == b["start"], (a, b)
        assert any(abs(b["start"] - x) < 1e-6 for x in bars), b
    hit = [s for s in p if s.get("cue")]
    assert len(hit) == 1 and hit[0]["kind"] == "lift" and hit[0]["start"] == 10.0
    # With room, the hit breathes and lifts again: 45 s, the cue at 10 s.
    p = shape.plan(45.0, 10.0, bars_of(45.0, 120.0, 0.0))
    assert [s["kind"] for s in p] == ["open", "build", "hit", "breakdown", "rebuild", "lift", "end"], p


def test_a_late_cue_is_the_lift_with_a_first_hit_before_it():
    bars = bars_of(45.0, 120.0, 0.0)
    p = shape.plan(45.0, 40.0, bars)
    kinds = [s["kind"] for s in p]
    assert kinds[-2] == "lift" and p[-2].get("cue") and p[-2]["start"] == 40.0, p
    assert kinds[-1] == "end", p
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
    # 50 s with the cue at 14 s: room after the hit for a breakdown and a
    # rebuild a phrase each and a lift, all on phrase lines.
    y = made_up(50.0, bpm)
    bars = bars_of(50.0, bpm, 0.0)
    p = shape.plan(50.0, 14.0, bars)
    assert "breakdown" in [s["kind"] for s in p], p
    out = shape.arrange(y, p, bpm, seed=3)
    assert out.shape == y.shape and np.isfinite(out).all()
    m, done = master.master(out, None, plan=p)
    # On the genre's loudness, or short of it only to keep the hit's rise
    # (master.master_four), and by exactly what it says.
    assert done["lufs"] <= done["target"] + 0.2 and abs(done["target"] - done["short"] - done["lufs"]) <= 0.2, done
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
    y = made_up(50.0, bpm)
    p = shape.plan(50.0, 14.0, bars_of(50.0, bpm, 0.0))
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


def test_a_build_lets_the_drums_top_in_bar_by_bar_and_rises():
    """The open holds the hats and snares back as well as the kick and bass,
    and the build lets them in a bar at a time, so its last bars climb into
    the hit by what plays (the user, 2026-11-30: 'when you want to build up,
    you just have less elements and then you add elements'). On 2026-12-01
    eight of 14 real takes built flat (their last three bars within 0.5 dB)
    with the top at full from the first second, 4 with it held 4.5 dB back."""
    bpm = 120.0
    bar = 2.0
    p = shape.plan(30.0, 20.0, bars_of(30.0, bpm, 0.0))
    build = next(s for s in p if s["kind"] == "build")
    times = np.arange(0.0, 30.0, 0.05)
    tr = shape._tracks(p, times, bar)
    at = lambda t: float(tr["top"][int(round(t / 0.05))])
    assert at(1.0) <= -4.0, at(1.0)
    steps = [at(build["start"] + (k + 0.5) * bar) for k in range(int((build["end"] - build["start"]) / bar))]
    assert all(b >= a for a, b in zip(steps, steps[1:])), steps
    assert steps[0] < steps[-1] <= 0.0, steps
    lift = next(s for s in p if s["kind"] == "lift")
    assert at(lift["start"] + 1.0) == 0.0
    out = shape.arrange(made_up(30.0, bpm), p, bpm, seed=3)
    c = shape.clarity(out, p, bars=bars_of(30.0, bpm, 0.0))
    assert c["checks"]["buildRises"], c["hit"]
    assert c["checks"]["fullBand"], c["dull"]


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

    def fake(model, prompt, seconds, bpm, peak, seed, steps, stop, arrange=True, told=None, split=None, words=None):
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

    def fake(model, prompt, seconds, bpm, peak, seed, steps, stop, arrange=True, told=None, split=None, words=None):
        ok = next(clear)
        made.append(ok)
        return {"seed": seed, "told": seconds, "ends": seconds, "realEnding": True, "endsWithinBeat": True,
                "jump": None, "peak": None, "plan": [], "audio": np.zeros((10, 2), dtype=np.float32) + ok,
                "coherence": {"mode": "major", "keyFit": 0.9, "openingSilence": 0.0, "dropout": 0.0,
                              "holes": [], "endInKey": True, "oneSong": True}}

    def fake_clarity(y, sections=None, steady=False, bars=None):
        ok = bool(y.max() > 0)
        return {"checks": {"fullBand": ok, "noLurch": True}, "pass": ok,
                "dull": [] if ok else [0], "darkSeconds": [] if ok else [0]}
    try:
        compose.take, shape.clarity = fake, fake_clarity
        # A request that builds (a peak): a take asked to stay even is never
        # judged on its dark seconds (heard_clear).
        out = compose.compose(None, "uplifting pop, major key, instrumental", 20.0, peak=10.0, takes=3, master=False)
        assert made == [False, False, False, False, True], made
        assert out[0]["clear"] is True, out[0]
    finally:
        compose.take, shape.clarity = real_take, real_clarity


def test_more_takes_only_while_none_asked_to_stay_even_is_soft():
    # Ambient (no peak) takes that are all struck notes: up to MORE_FOR_MODE
    # more, stopping at the first soft one, and it ranks first. A request
    # with a peak is never held to it.
    real_take, real_struck = compose.take, shape.struck
    for peak, hard, want in ((None, [True, True, True, True, False, True], [True, True, True, True, False]),
                             (10.0, [True, True, True, True, False, True], [True, True, True])):
        soft = iter(hard)
        made = []

        def fake(model, prompt, seconds, bpm, pk, seed, steps, stop, arrange=True, told=None, split=None, words=None):
            h = next(soft)
            made.append(h)
            return {"seed": seed, "told": seconds, "ends": seconds, "realEnding": True, "endsWithinBeat": True,
                    "jump": None, "peak": pk, "plan": [], "audio": np.zeros((10, 2), dtype=np.float32) + h,
                    "coherence": {"mode": "major", "keyFit": 0.9, "openingSilence": 0.0, "dropout": 0.0,
                                  "holes": [], "endInKey": True, "oneSong": True}}
        try:
            compose.take = fake
            shape.struck = lambda y: 0.4 if y.max() > 0 else 0.05
            out = compose.compose(None, "calm soothing ambient, major key, instrumental", 20.0, peak=peak, takes=3, master=False,
                                  steer=False)  # identical made-up takes: no near copy remade here
            assert made == want, (peak, made)
            if peak is None:
                assert out[0]["struck"] == 0.05, out[0]
        finally:
            compose.take, shape.struck = real_take, real_struck


def test_a_short_reel_with_no_room_for_an_open_still_builds():
    # 15 s with its hit at 10 s: the build starts the track and still rises
    # into the hit, full band, with no lurch.
    bpm = 122.0
    y = made_up(15.0, bpm)
    bars = bars_of(15.0, bpm, 0.0)
    p = shape.plan(15.0, 10.0, bars)
    # A one bar pickup, then a whole phrase of build into the hit.
    build = next(s for s in p if s["kind"] == "build")
    assert build["start"] <= 2.0 and build["end"] == next(s for s in p if s.get("cue"))["start"], p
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


def phrased(seconds=40.0, bpm=124.0, origin=0.0, seed=0):
    """Made-up music the way the model writes it: a four on the floor kick
    with every beat alike (so the kick cannot say where the bar starts), the
    hats arriving 4 bars after `origin` and the kick and bass doubling 8
    bars after it, so the parts say where the phrases start."""
    y = made_up(seconds, bpm, offset=origin % (60.0 / bpm), seed=seed)
    rng = np.random.default_rng(seed + 1)
    n = len(y)
    t = np.arange(n) / SR
    bar = 240.0 / bpm
    # Beat one no louder than the others: undo made_up's accent by adding
    # an even kick to every beat on top.
    k = np.arange(int(0.25 * SR)) / SR
    kick = 0.9 * np.sin(2 * np.pi * (50 + 80 * np.exp(-k / 0.03)) * k) * np.exp(-k / 0.08)
    extra = np.zeros(n)
    for b in np.arange(origin % (60.0 / bpm), seconds - 0.3, 60.0 / bpm):
        a = int(b * SR)
        extra[a:a + len(kick)] += kick[: n - a] * (1.0 if b >= origin + 8 * bar else 0.0)
    hats = rng.standard_normal(n) * 0.05
    hats = np.fft.irfft(np.fft.rfft(hats) * (np.fft.rfftfreq(n, 1.0 / SR) > 5000), n=n)
    hats *= (t >= origin + 4 * bar)
    y = y + np.stack([extra + hats, extra + hats], axis=1).astype(np.float32) * 0.5
    return y


def test_phrase_lines_follow_where_the_parts_change():
    # The kick is the same on every beat, so only the parts arriving say
    # where the phrases start: 4 and 8 bars after the music's first
    # downbeat. On 2026-11-30 the kick alone put dance's bar lines half a
    # bar late and every change of the plan landed half a bar early.
    for origin in (0.0, 0.97):
        bpm = 124.0
        y = phrased(40.0, bpm, origin)
        beats = compose.beat_grid(y, bpm, 40.0)
        at = shape.phrase_origin(y, beats, 40.0)
        bar = 240.0 / bpm
        off = (at - origin) / (4 * bar)
        assert abs(off - round(off)) * 4 * bar < bar / 16, (origin, at)


def test_with_no_parts_changing_the_phrase_starts_with_the_music():
    # A loop that never changes: the model starts its music on a downbeat,
    # so the phrase is counted from the beat nearest the start.
    bpm = 120.0
    y = made_up(30.0, bpm, offset=0.0)
    at = shape.phrase_origin(y, compose.beat_grid(y, bpm, 30.0), 30.0)
    assert abs(at) < 0.05 or abs(at - 4 * 2.0) < 0.05 or abs(at - 8 * 2.0) < 0.05, at


def phrase_offsets(p, cue, bar):
    """Every change of the plan (a section starting) in bars from the cue,
    the end aside."""
    return [(s["kind"], (s["start"] - cue) / bar) for s in p if s["start"] > 0 and s["kind"] != "end"]


def test_every_change_of_the_plan_is_on_a_phrase_line():
    # Counted from the hit, every 4 bars: an editor back-times music to its
    # moment, so the phrase lines run from it both ways and the start of
    # the track is the pickup into the first one.
    for seconds, cue, bpm in ((30.0, 20.0, 124.0), (45.0, 30.0, 120.0), (60.0, 40.0, 90.0),
                              (45.0, 30.0, 138.0), (20.0, 13.0, 118.0), (15.0, 10.0, 122.0),
                              (30.0, 20.0, 100.0), (60.0, 40.0, 174.0), (30.0, 20.0, 140.0)):
        bar = 240.0 / bpm
        first = cue % bar
        bars = [round(first + i * bar, 3) for i in range(int((seconds - first) / bar) + 1)]
        p = shape.plan(seconds, cue, bars)
        assert p, (seconds, cue, bpm)
        for kind, k in phrase_offsets(p, cue, bar):
            assert abs(k - 4 * round(k / 4)) < 1e-3, (seconds, cue, bpm, kind, k, p)
        for i, s in enumerate(p):
            if s["kind"] in ("build", "rebuild") and s["start"] > 0:
                n = (s["end"] - s["start"]) / bar
                assert round(n) in (2, 4, 8) and abs(n - round(n)) < 1e-3, (seconds, cue, bpm, s)
                assert p[i + 1]["kind"] in ("hit", "lift", "groove"), p
        for a, b in zip(p, p[1:]):
            assert a["end"] == b["start"], (a, b)
        assert p[0]["start"] == 0.0 and p[-1]["end"] == seconds
        assert sum(1 for s in p if s.get("cue")) == 1 and next(s for s in p if s.get("cue"))["start"] == cue


def test_the_plan_ends_on_a_final_hit_that_rings_out():
    # The last section is the ending: a final downbeat on a bar line, a
    # phrase line when one falls there, at least a beat and 1.4 s and at
    # most 4.5 s before the edit's end, so the hit has room to ring out.
    for seconds, cue, bpm in ((30.0, 20.0, 124.0), (45.0, 30.0, 120.0), (60.0, 40.0, 90.0),
                              (20.0, 13.0, 118.0), (15.0, 10.0, 122.0), (30.0, 16.28, 118.0)):
        bar = 240.0 / bpm
        first = cue % bar
        bars = [round(first + i * bar, 3) for i in range(int((seconds - first) / bar) + 1)]
        p = shape.plan(seconds, cue, bars)
        end = p[-1]
        assert end["kind"] == "end", p
        ring = seconds - end["start"]
        assert bar / 4 + 1.4 - 1e-3 <= ring <= shape.RING_MOST + 1e-3, (seconds, cue, bpm, ring)
        assert any(abs(end["start"] - b) < 1e-3 for b in bars), end


def test_an_arranged_take_ends_with_a_ring_out_not_a_stop():
    # Dance at 124 and the Teams ad's fun at 118 with its reveal at 16.28 s,
    # whose last bar line fell 1.52 s before the end and rang out for 0.8 s
    # until the least ring counted the beat the hit plays first.
    for bpm, cue in ((124.0, 20.0), (118.0, 16.28)):
        seconds = 30.0
        bar = 240.0 / bpm
        first = cue % bar
        y = phrased(seconds, bpm, first)
        bars = [round(first + i * bar, 3) for i in range(int((seconds - first) / bar) + 1)]
        p = shape.plan(seconds, cue, bars)
        out = shape.arrange(y, p, bpm, seed=2)
        e = shape.ending(out)
        assert e["pass"], (bpm, e)
        assert e["decay"] >= 1.0 and e["cutDb"] <= -30.0, e
        m, _ = master.master(out, None, plan=p)
        assert shape.ending(m)["pass"], shape.ending(m)
        assert compose.real_ending(m)


def test_the_ending_check_fails_a_hard_stop():
    # The clear-4 dance take: full beat to 29.7 s, then nothing. The old
    # check read the silence after the cut as a ring out.
    bpm = 124.0
    y = made_up(30.0, bpm)
    cut = y.copy()
    cut[int(29.7 * SR):] = 0.0
    assert not shape.ending(cut)["pass"], shape.ending(cut)
    assert not compose.real_ending(cut)
    # Full to the very end, the 20 ms fade aside.
    full = y.copy()
    full[-int(0.02 * SR):] *= np.linspace(1, 0, int(0.02 * SR))[:, None]
    assert not shape.ending(full)["pass"]
    # A ring out: 2.5 s falling 50 dB.
    rung = y.copy()
    a = int(27.0 * SR)
    rung[a:] *= (10 ** (np.linspace(0, -50, len(rung) - a) / 20))[:, None]
    assert shape.ending(rung)["pass"], shape.ending(rung)
    assert compose.real_ending(rung)


def test_aligned_puts_a_phrase_line_on_the_cue():
    # Told enough more that a phrase line of the model's own can land on
    # the cue, after its intro when there is room.
    bpm = 124.0
    phrase = 16 * 60.0 / bpm
    lead = compose.lead_for(30.0, True, bpm, 20.0)
    assert lead >= compose.INTRO_SKIP
    told = 30.0 + compose.TAIL + lead
    y = made_up(told, bpm)
    lines = [round(i * phrase, 3) for i in range(int(told / phrase) + 1)]
    out, skip = compose.aligned(y, 30.0, lines, 20.0, lead=compose.INTRO_SKIP, most=lead)
    assert out.shape == (30 * SR, 2)
    k = (20.0 + skip) / phrase
    assert abs(k - round(k)) * phrase < 1e-3, skip
    assert compose.INTRO_SKIP - 60.0 / bpm * 2 <= skip <= lead, (skip, lead)


def test_music_with_no_moment_rings_out_without_an_impact():
    # Ambient (no peak) that runs to the edit's end is given an ending: its
    # chord held and rung out, with no boom under it.
    bpm = 120.0
    y = made_up(20.0, bpm)
    out = compose.finished(y, 20.0, bpm, seed=4)
    assert shape.ending(out)["pass"], shape.ending(out)
    # Nothing in the last 4.5 s is louder below 100 Hz than the music was
    # there (an impact is a sub boom).
    def low(x, i):
        seg = shape._mono(x[i:i + int(0.3 * SR)])
        P = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2
        f = np.fft.rfftfreq(len(seg), 1.0 / SR)
        return 10 * np.log10(P[f < 100].sum() + 1e-12)
    starts = range(int((20.0 - shape.RING_MOST) * SR), int(19.6 * SR), int(0.1 * SR))
    assert max(low(out, i) for i in starts) <= max(low(y, i) for i in starts) + 1.0



def hats_at(y, bpm, start, stop, gain=1.2, seed=5):
    """`y` with loud hats on the eighths from `start` to `stop` s: a part
    the model brings in (or takes out) wherever it likes."""
    rng = np.random.default_rng(seed)
    n = len(y)
    m = int(0.03 * SR)
    hat = rng.standard_normal(m) * np.exp(-np.arange(m) / (0.006 * SR))
    hat = np.fft.irfft(np.fft.rfft(hat) * (np.fft.rfftfreq(m, 1.0 / SR) > 4000), n=m) * gain
    out = y.astype(np.float64).copy()
    for b in np.arange(start, stop - 0.05, 30.0 / bpm):
        a = int(b * SR)
        out[a:a + m] += hat[: n - a, None] * 0.5
    return out.astype(np.float32)


def test_a_part_the_model_brings_in_mid_phrase_waits_for_the_line():
    """The model brings the hats in (or takes them out) a bar after a phrase
    line, where an editor would have them change on the line: in a held
    back section the arrangement holds the arriving part back to the next
    phrase line and takes a leaving one out on the line before, so the
    change lands where the phrase does (the user, 2026-11-30: 'you just have
    less elements and then you add elements'). On 2026-12-01 nine of 14 real
    takes changed a part of their own part way through a phrase. A hit or a
    lift plays as written."""
    bpm, seconds, cue = 120.0, 50.0, 24.0
    bars = bars_of(seconds, bpm, 0.0)
    p = shape.plan(seconds, cue, bars)
    assert [s["kind"] for s in p][:3] == ["open", "groove", "build"], p
    end = next(s for s in p if s["kind"] == "end")["start"]
    for start, stop, at, line in ((10.0, seconds, 10.0, 16.0), (0.0, 10.0, 10.0, 8.0)):
        y = hats_at(made_up(seconds, bpm), bpm, start, stop)
        plain = shape.arrange(y, [dict(s) for s in p], bpm, seed=3)
        strays = [c for c in shape.changes(plain, 0.5, cue, end) if c["where"] == "stray" and abs(c["db"]) >= shape.STRAY_DB]
        assert any(c["band"] == "top" and abs(c["t"] - at) <= 0.5 for c in strays), strays
        held = shape.holds(plain, p, bpm)
        assert any("hats" in h["parts"] and h["start"] <= at <= h["end"] for h in held), held
        q = [dict(s) for s in p]
        q[0]["holds"] = held
        out = shape.arrange(y, q, bpm, seed=3)
        ch = shape.changes(out, 0.5, cue, end)
        assert not [c for c in ch if c["where"] == "stray" and abs(c["db"]) >= shape.STRAY_DB and c["t"] < cue], ch
        # The hats step on the line (by the top band a bar either side).
        E = shape._band_steps(out, [line - 2.0, line, line + 2.0])
        assert abs(E[1][3] - E[0][3]) >= 6.0, (line, E)
        # Outside the hold the part plays as written.
        seg = lambda x: x[int(17 * SR):int(19 * SR)]
        assert np.allclose(seg(out), seg(plain), atol=1e-3)
    # In the lift the same late hats are left as the model wrote them.
    y = hats_at(made_up(seconds, bpm), bpm, 34.0, seconds)
    plain = shape.arrange(y, p, bpm, seed=3)
    assert not [h for h in shape.holds(plain, p, bpm) if h["end"] > cue], shape.holds(plain, p, bpm)


def test_a_hold_that_cannot_reach_its_change_is_dropped():
    """A held synth tone up top arriving part way through a phrase reads as
    the hats arriving, but holding the drums cannot take it away: that hold
    is dropped rather than holding the hats back for nothing (dark epic's
    top changes, 2026-12-01). The hats' own late arrival is kept."""
    bpm, seconds, cue = 120.0, 50.0, 24.0
    p = shape.plan(seconds, cue, bars_of(seconds, bpm, 0.0))
    t = np.arange(int(seconds * SR)) / SR
    tone = (0.05 * np.sin(2 * np.pi * 6000 * t) * (t >= 10.0)).astype(np.float32)
    y = made_up(seconds, bpm) + np.stack([tone, tone], axis=1)
    plain = shape.arrange(y, p, bpm, seed=3)
    held = shape.holds(plain, p, bpm)
    assert any(h["for"]["band"] == "top" and abs(h["for"]["t"] - 10.0) <= 0.5 for h in held), held
    q = [dict(s) for s in p]
    q[0]["holds"] = held
    assert shape.kept_holds(shape.arrange(y, q, bpm, seed=3), q, bpm, held) == []
    y = hats_at(made_up(seconds, bpm), bpm, 10.0, seconds)
    held = shape.holds(shape.arrange(y, p, bpm, seed=3), p, bpm)
    q = [dict(s) for s in p]
    q[0]["holds"] = held
    assert shape.kept_holds(shape.arrange(y, q, bpm, seed=3), q, bpm, held) == held

def test_full_band_is_read_against_the_models_own_take():
    """A dark open the model wrote (its strings alone, nothing above 4 kHz)
    is the music, not a muffle: with the take's own high band shares in the
    plan, only a second whose top WE took away is dull. Real cues have
    such openings (26 of 26 library cues have 3 to 27 s under half their
    loud seconds' top, 2026-12-01), so the absolute reading is reported,
    not judged."""
    bpm = 120.0
    y = made_up(30.0, bpm).astype(np.float64)
    X = np.fft.rfft(y[: 10 * SR], axis=0)
    f = np.fft.rfftfreq(10 * SR, 1.0 / SR)
    dark = y.copy()
    dark[: 10 * SR] = np.fft.irfft(X / np.sqrt(1 + (f / 1500.0) ** 4)[:, None], n=10 * SR, axis=0)
    dark = dark.astype(np.float32)
    p = [{"kind": "build", "start": 0.0, "end": 10.0}, {"kind": "lift", "start": 10.0, "end": 30.0}]
    # The model's own dark open: passes, and the reading is still reported.
    q = [dict(s) for s in p]
    q[0]["hfRaw"] = shape.hf_shares(dark).tolist()
    c = shape.clarity(dark, q)
    assert c["checks"]["fullBand"], c["dull"]
    assert set(range(1, 9)) <= set(c["darkSeconds"]), c["darkSeconds"]
    # A take with nothing at all up top there (its share 0) is the model's
    # own dark too, not a second to divide by.
    q[0]["hfRaw"] = [0.0 if i < 10 else v for i, v in enumerate(shape.hf_shares(y.astype(np.float32)).tolist())]
    assert shape.clarity(dark, q)["checks"]["fullBand"]
    # The same open muffled by us, from a full band take: fails.
    q[0]["hfRaw"] = shape.hf_shares(y.astype(np.float32)).tolist()
    c = shape.clarity(dark, q)
    assert not c["checks"]["fullBand"], c
    assert set(range(1, 9)) <= set(c["dull"]), c["dull"]


def pad(seconds=20.0, seed=0):
    """A held pad: three slow voices that fade in over a second and drift."""
    n = int(seconds * SR)
    t = np.arange(n) / SR
    y = np.zeros(n)
    for f, ph in ((220.0, 0.0), (277.2, 1.3), (329.6, 2.1)):
        y += 0.08 * (1 + 0.2 * np.sin(2 * np.pi * 0.11 * t + ph)) * (np.sin(2 * np.pi * f * t) + 0.3 * np.sin(2 * np.pi * 2 * f * t))
    y *= np.minimum(1.0, t / 1.0)
    y += 0.1 * np.sin(2 * np.pi * 55 * t)
    return y


def plucked(seconds=20.0, every=0.667):
    """Struck notes, the way a piano or a bell sounds: a sharp attack and a
    ring that dies, with bright partials, one every `every` seconds."""
    rng = np.random.default_rng(3)
    n = int(seconds * SR)
    y = np.zeros(n)
    k = np.arange(int(0.6 * SR)) / SR
    notes = (523.3, 659.3, 784.0, 1046.5)
    for i, b in enumerate(np.arange(0.2, seconds - 0.6, every)):
        f = notes[i % len(notes)]
        note = sum(np.sin(2 * np.pi * f * m * k) / m for m in (1, 2, 3, 4.2, 5.4)) * np.exp(-k / 0.18)
        # The hammer or mallet: a few ms of bright noise on the attack.
        note += 0.8 * rng.standard_normal(len(k)) * np.exp(-k / 0.004)
        a = int(b * SR)
        y[a:a + len(note)] += 0.12 * note[: n - a]
    return y


def test_struck_notes_read_struck_and_a_held_pad_reads_soft():
    # The user, 2026-12-01, of Ambient: "piano and bells are not ambient",
    # "it needs to be soothing and soft". A soft real ambient cue reads
    # about 0.10; the Ambient takes the user heard read 0.16 to 0.41.
    # Made-up notes, one at a time, read lower than a real piano in a mix
    # (no room, no overlap), so this checks the split, and the bar
    # (SOFT_STRUCK) is set on real music.
    soft = pad()
    held = shape.struck(np.stack([soft, soft], axis=1).astype(np.float32))
    assert held < 0.02, held
    struck = pad() + plucked()
    v = shape.struck(np.stack([struck, struck], axis=1).astype(np.float32))
    assert v > 0.12 and v > 6 * held, (v, held)
    # Too short to judge reads nothing struck.
    assert shape.struck(np.zeros((1000, 2), np.float32)) == 0.0


def test_a_steady_take_with_struck_notes_ranks_under_a_soft_one():
    base = {"ends": 19.9, "realEnding": True, "endsWithinBeat": True, "jump": None,
            "steady": {"fromMedian": 2.0, "most1sRise": 1.0, "lastThirdOverFirst": -1.0}}
    soft = {**base, "struck": 0.08}
    harsh = {**base, "struck": 0.40}
    assert compose.score(soft, 20.0) > compose.score(harsh, 20.0)
    # Under the bar costs nothing: two soft takes rank on everything else.
    assert compose.score({**base, "struck": 0.05}, 20.0) == compose.score({**base, "struck": 0.15}, 20.0)
    # A take with a plan (a build to a drop) is never judged on it.
    planned = {**base, "steady": None, "shape": {"checks": {"hit": True}}}
    assert compose.score({**planned, "struck": 0.40}, 20.0) == compose.score(planned, 20.0)


def made_up_parts(seconds=40.0, bpm=120.0, seed=0):
    """Music whose parts are known, each its own stem: the drums (a kick on
    every beat and a cymbal's steady wash above 8 kHz, which a median split
    reads as sustained music), a 55 Hz bass, and chords plucked on every
    beat at 440 and 660 Hz (struck notes, whose attacks a median split reads
    as drums). Answers the take and its stems, (samples, 2) each."""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    beat = 60.0 / bpm
    bass = 0.15 * np.sin(2 * np.pi * 55 * t)
    chords = np.zeros(n)
    drums = np.zeros(n)
    k = np.arange(int(0.25 * SR)) / SR
    kick = 0.9 * np.sin(2 * np.pi * (50 + 80 * np.exp(-k / 0.03)) * k) * np.exp(-k / 0.08)
    p = np.arange(int(beat * SR)) / SR
    pluck = 0.08 * (np.sin(2 * np.pi * 440 * p) + np.sin(2 * np.pi * 660 * p)) * np.exp(-p / 0.08)
    for b in np.arange(0.0, seconds - 0.6, beat):
        a = int(b * SR)
        drums[a:a + len(kick)] += kick[: n - a]
        chords[a:a + len(pluck)] += pluck[: n - a]
    W = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1.0 / SR)
    drums += 0.02 * np.fft.irfft(W * ((f > 8000) & (f < 12000)), n=n) / 0.3
    stems = {name: (np.stack([v, v], axis=1) * 0.5) for name, v in
             (("drums", drums), ("bass", bass), ("chords", chords))}
    y = sum(stems.values()).astype(np.float32)
    return y, stems


def _tone_db(x, a, b, hz):
    """The level of the tone at `hz` in x[a s:b s] (dB, mono)."""
    seg = shape._mono(x[int(a * SR):int(b * SR)])
    P = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2
    f = np.fft.rfftfreq(len(seg), 1.0 / SR)
    m = (f > hz * 0.98) & (f < hz * 1.02)
    return 10 * np.log10(P[m].sum() + 1e-20)


def _band_db(x, a, b, lo, hi):
    seg = shape._mono(x[int(a * SR):int(b * SR)])
    P = np.abs(np.fft.rfft(seg)) ** 2
    f = np.fft.rfftfreq(len(seg), 1.0 / SR)
    return 10 * np.log10(P[(f > lo) & (f < hi)].sum() / len(seg) + 1e-20)


def test_the_drum_stem_plays_the_plan_and_the_music_stays_as_written():
    """With the take's stems, the drums held back in the open are the drum
    stem: its cymbal wash is held back with it (a median split keeps a
    steady wash as music), the plucked chords play as written (a median
    split holds their attacks back as drums), the bass is held by its low
    band as before, and in the hit every part plays full."""
    bpm = 120.0
    y, stems = made_up_parts(40.0, bpm)
    p = shape.plan(40.0, 14.0, bars_of(40.0, bpm, 0.0))
    assert p[0]["kind"] == "open" and p[0]["end"] >= 4.0, p
    out = shape.arrange(y, p, bpm, seed=3, stems=stems)
    masked = shape.arrange(y, p, bpm, seed=3)
    assert out.shape == y.shape and np.isfinite(out).all()
    a, b = 0.5, p[0]["end"] - 2.5  # inside the open, clear of the bar before the build
    wash = lambda x: _band_db(x, a, b, 8500, 11500)
    # Measured 2026-12-04: the stems hold the wash 4.5 dB back (TOP_HELD),
    # the median split 2.0.
    assert wash(y) - wash(out) > -shape.TOP_HELD - 0.5, (wash(y), wash(out))
    assert wash(y) - wash(masked) < 2.5, (wash(y), wash(masked))

    def attacks(x):
        # The chords' band in the first 12 ms of every beat.
        X = np.fft.rfft(shape._mono(x))
        f = np.fft.rfftfreq(len(x), 1.0 / SR)
        band = np.fft.irfft(X * ((f > 400) & (f < 700)), n=len(x))
        on = [band[int(s * SR):int(s * SR) + int(0.012 * SR)] for s in np.arange(a, b, 60.0 / bpm)]
        return 10 * np.log10(np.mean(np.concatenate(on) ** 2))

    # Measured: the stems leave the attacks within 0.03 dB, the median
    # split takes 1.0 dB off them.
    assert abs(attacks(y) - attacks(out)) < 0.3, (attacks(y), attacks(out))
    assert attacks(y) - attacks(masked) > 0.7, (attacks(y), attacks(masked))
    for hz in (440, 660):
        assert abs(_tone_db(y, a, b, hz) - _tone_db(out, a, b, hz)) < 0.5, hz
    assert _tone_db(y, a, b, 55) - _tone_db(out, a, b, 55) > 12.0
    # In the hit, past its impact, every part at full: the take itself.
    hit = next(s for s in p if s.get("cue"))
    i, j = int((hit["start"] + 2.0) * SR), int((hit["end"] - 0.5) * SR)
    err = out[i:j].astype(np.float64) - y[i:j]
    assert 10 * np.log10(np.mean(err ** 2) / np.mean(y[i:j].astype(np.float64) ** 2)) < -30.0


def test_stems_ring_out_with_no_drums():
    """The final hit played on stems rings out on the music, never the
    drums: the cymbal's band (above 8 kHz, only the drums live there) falls
    far under what it was in the hit."""
    bpm = 120.0
    y, stems = made_up_parts(30.0, bpm)
    # A final hit 2 s before the end, which lands (one 6 s before fades).
    sections = [{"kind": "lift", "start": 0.0, "end": 28.0}, {"kind": "end", "start": 28.0, "end": 30.0}]
    out = shape.arrange(y, sections, bpm, seed=3, stems=stems, end_impact=False).astype(np.float64)

    def top_db(x, a, b):
        seg = shape._mono(x[int(a * SR):int(b * SR)])
        P = np.abs(np.fft.rfft(seg)) ** 2
        f = np.fft.rfftfreq(len(seg), 1.0 / SR)
        return 10 * np.log10(P[f > 8000].sum() / len(seg) + 1e-20)

    assert top_db(out, 24.0, 27.0) - top_db(out, 28.7, 29.5) > 30.0
    # The chord rings on as loud as it does held from one stream (a held
    # spectrum spreads a tone, so both read well under the hit).
    masked = shape.arrange(y, sections, bpm, seed=3, end_impact=False).astype(np.float64)
    assert _tone_db(out, 28.7, 29.5, 440) > _tone_db(masked, 28.7, 29.5, 440) - 1.0



# ---------------------------------------------------------------- the ending's pitch

A_MAJOR = (440.0, 554.37, 659.26)
D_MAJOR = (587.33, 739.99, 880.0)


def _ringing(at=4.0, seconds=8.0, after=A_MAJOR, plucked=False):
    """An in-tune A major chord to the final downbeat at `at` and through
    its first beat (0.5 s), then `after` (the music moving on, or holding)
    to the end; `plucked`, struck on every bar and dying within the beat.
    Answers the take (channels, samples) and its spectra."""
    n = int(seconds * SR)
    t = np.arange(n) / SR
    first = t < at + 0.5
    x = np.zeros(n)
    for f in A_MAJOR:
        x += np.where(first, np.sin(2 * np.pi * f * t), 0.0)
    for f in after:
        x += np.where(first, 0.0, np.sin(2 * np.pi * f * t))
    if plucked:
        since = np.mod(t - at, 2.0)
        x *= np.exp(-since / 0.08)
    x *= 0.2
    out = np.stack([x, x])
    return out, [shape._stft(c) for c in out]


def _rung(out, specs, kind=None, impact=True, at=4.0, beat=0.5):
    G = np.ones(specs[0].shape, np.float32)
    pm = np.zeros(specs[0].shape, np.float32)
    if kind is None:
        kind = shape.ending_kind(specs, G, pm, at, beat)
    y = shape.ring_out(out.copy(), specs, G, pm, at, beat, 0.2, np.random.default_rng(1), impact, kind=kind)
    return y.T, kind


def test_the_music_chooses_how_it_ends():
    # A chord the music holds itself is played out by the music; a chord
    # the music moves on from is held; a chord struck and dying inside the
    # beat stops on the hit and the room rings.
    G = lambda s: np.ones(s[0].shape, np.float32)
    P = lambda s: np.zeros(s[0].shape, np.float32)
    for after, plucked, want in ((A_MAJOR, False, "play"), (D_MAJOR, False, "hold"), (A_MAJOR, True, "stop")):
        out, specs = _ringing(after=after, plucked=plucked)
        assert shape.ending_kind(specs, G(specs), P(specs), 4.0, 0.5) == want, (after, plucked, want)


def test_a_held_chord_rings_out_in_tune():
    # Today's ring held the chord with a fresh random phase every 12 ms,
    # and every note wandered up to 51 cents either way as it rang
    # (the user, 2026-12-08: "the sounds gradually moves down a tone").
    for after in (D_MAJOR, A_MAJOR):
        out, specs = _ringing(after=after)
        for kind in ("hold", "play"):
            if kind == "play" and after is D_MAJOR:
                continue
            y, _ = _rung(out, specs, kind)
            r = shape.ring_pitch(y, 4.0, 0.5)
            assert sorted(round(f) for f in r["partials"]) == [440, 554, 659], r
            assert max(r["worstCents"]) <= 8.0, (kind, r)
            assert r["steps"] >= 20, r


def test_the_old_ring_reads_out_of_tune():
    # The measure catches what the user heard: the random phase freeze.
    out, specs = _ringing(after=D_MAJOR)
    G = np.ones(specs[0].shape, np.float32)
    pm = np.zeros(specs[0].shape, np.float32)
    rng = np.random.default_rng(1)
    take = (np.arange(len(G)) * shape.HOP / SR >= 4.0) & (np.arange(len(G)) * shape.HOP / SR < 4.25)
    mag = np.abs(specs[0][take]).mean(axis=0)
    X = (mag[None, :] * np.exp(2j * np.pi * rng.random((len(G), len(mag))))).astype(np.complex64)
    held = shape._istft(X, out.shape[1])
    t = np.arange(out.shape[1]) / SR
    g = 10 ** (shape.end_curve(t, 4.5, 8.0, 0.5) / 20)
    y = np.where(t < 4.5, out[0], held * g * 0.5)
    r = shape.ring_pitch(np.stack([y, y]).T, 4.0, 0.5)
    assert max(r["worstCents"]) > 20.0, r


def test_the_ring_keeps_its_brightness():
    # The impact's hall died away faster than the chord, and the ring's
    # brightness halved (1062 to 544 Hz) as it fell: heard as falling. Over
    # several halls, since each is its own noise.
    for after, kind in ((D_MAJOR, "hold"), (A_MAJOR, "play")):
        out, specs = _ringing(after=after)
        G = np.ones(specs[0].shape, np.float32)
        pm = np.zeros(specs[0].shape, np.float32)
        for seed in (1, 2, 3):
            y = shape.ring_out(out.copy(), specs, G, pm, 4.0, 0.5, 0.2, np.random.default_rng(seed), kind=kind)
            r = shape.ring_pitch(y.T, 4.0, 0.5)
            assert r["centroidFall"] <= 0.25, (kind, seed, r)


def test_a_stopped_ending_rings_in_the_room():
    # Stopped on the hit: the music is out within the beat after it, and
    # the room it rang in is heard all the way to the end, about as long as
    # a held chord's ring, and is never a cut.
    out, specs = _ringing(after=A_MAJOR, plucked=True)
    y, kind = _rung(out, specs)
    assert kind == "stop"
    e = shape.ending(y)
    assert e["pass"], e
    # Today's ring of this chord fell 40 dB under the hit 3.8 s after it with
    # its impact (0.4 s without one); the room is heard for most of the 4 s
    # from the hit to the end.
    for impact in (True, False):
        y, _ = _rung(out, specs, impact=impact)
        assert shape.ring_pitch(y, 4.0, 0.5)["tail"] >= 0.75 * 4.0, (impact, shape.ring_pitch(y, 4.0, 0.5))
    y, _ = _rung(out, specs)
    # The room is still in tune with the chord it carries.
    assert max(shape.ring_pitch(y, 4.0, 0.5)["worstCents"]) <= 15.0, shape.ring_pitch(y, 4.0, 0.5)


def test_every_kind_of_ending_passes_the_ending_check():
    for after, plucked in ((A_MAJOR, False), (D_MAJOR, False), (A_MAJOR, True)):
        out, specs = _ringing(after=after, plucked=plucked)
        for impact in (True, False):
            y, kind = _rung(out, specs, impact=impact)
            e = shape.ending(y)
            assert e["pass"], (kind, impact, e)

# ---------------------------------------------------------------- landing or fading down

def test_an_ending_lands_only_when_its_ring_fills_the_room():
    # The final downbeat lands when it leaves the edit's end the least ring
    # (its beat and RING_LEAST) to its beat and the room's ring (LAND_RING),
    # give or take a quarter beat; 4 s of ring after it is a trail off.
    beat = 0.5
    for gap, want in ((1.9, True), (2.0, True), (2.6, True), (1.7, False), (2.7, False),
                      (3.2, False), (4.5, False), (1.0, False)):
        assert shape.lands(30.0, 30.0 - gap, beat) is want, (gap, want)


def test_the_plan_ends_on_a_bar_that_lands_when_one_does():
    # At 120 BPM with the cue at 20 s, the bars fall every 2 s: the edit's
    # end at 30.2 s leaves the phrase line at 28 s 2.2 s to ring (it lands).
    bars = [i * 2.0 for i in range(17)]
    assert bars[shape.end_bar(bars, 10, 30.2)] == 28.0
    # The edit's end at 31 s: the phrase line at 28 s leaves 3 s, the bar
    # at 30 s only 1 s; none lands, so the phrase line is kept (and fades).
    assert bars[shape.end_bar(bars, 10, 31.0)] == 28.0
    # Off the 2 s grid by a second (bars at 1, 3, ...): 31.1 s leaves the
    # bar at 29 s 2.1 s, which lands, over the phrase line at 27 s (4.1 s).
    odd = [1.0 + i * 2.0 for i in range(17)]
    e = shape.end_bar(odd, 9, 31.1)
    assert odd[e] == 29.0 and shape.lands(31.1, odd[e], 0.5), odd[e]


def _faded(seconds=20.0, bpm=120.0, end_at=None, stems=False):
    """Steady made up music arranged to a lift and an ending whose final
    downbeat is at `end_at`; answers the arranged take, its plan and the
    music as written (no ending)."""
    if stems:
        y, parts = made_up_parts(seconds, bpm)
    else:
        y, parts = made_up(seconds, bpm), None
    sections = [{"kind": "lift", "start": 0.0, "end": end_at}, {"kind": "end", "start": end_at, "end": seconds}]
    out = shape.arrange(y, sections, bpm, seed=3, stems=parts)
    return out, sections, y


def _short_db(x, step=0.1, window=0.5):
    """Loudness (dB, mono power) over `window` s (a beat, so every window
    holds one kick and the music's own beat does not read as a rise) every
    `step` s, at the end of each window."""
    m = shape._mono(np.asarray(x, dtype=np.float64))
    w, h = int(window * SR), int(step * SR)
    ends = range(w, len(m) + 1, h)
    return np.array([10 * np.log10(np.mean(m[e - w:e] ** 2) + 1e-20) for e in ends])


def test_a_missed_ending_plays_on_and_fades_down():
    # The final downbeat 3.5 s before the end at 120 BPM does not land: the
    # music plays on as written and fades to silence over two bars (4 s),
    # ending at the edit's end, with no impact, no freeze and no room.
    for stems in (False, True):
        out, sections, y = _faded(20.0, 120.0, 16.5, stems=stems)
        end = sections[-1]
        assert end["ring"] == "fade", end
        assert abs(end["fade"] - 4.0) < 1e-6, end
        t0 = 20.0 - 4.0
        a = int(t0 * SR)
        # Before the fade it is the arrangement's music, untouched by any
        # ring (the stop's gate would have taken it out after 17.0 s).
        held = shape.arrange(y if not stems else made_up_parts(20.0, 120.0)[0],
                             [{"kind": "lift", "start": 0.0, "end": 20.0}], 120.0, seed=3,
                             stems=None if not stems else made_up_parts(20.0, 120.0)[1])
        assert np.allclose(out[:a], held[:a], atol=1e-4), stems
        # Through the fade, the music's own sound times a curve linear in dB:
        # the same music half way through, 30 dB down.
        mid = slice(int(17.9 * SR), int(18.1 * SR))
        drop = 10 * np.log10(np.mean(out[mid] ** 2) / np.mean(held[mid] ** 2))
        assert abs(drop - shape.FADE_FLOOR_DB / 2) < 1.5, drop
        assert np.max(np.abs(out[-1])) == 0.0
        db = _short_db(out)
        n0 = int((t0 - 0.5) / 0.1)
        # No 100 ms step rises more than 1 dB anywhere in the fade.
        rises = np.diff(db[n0 + 5:])
        assert rises.max() <= 1.0, rises.max()


def test_the_fade_is_equal_loudness_and_smooth():
    # Linear in dB from 0 to FADE_FLOOR_DB, so it is heard to fall evenly:
    # half way it is half way down in dB, and no 10 ms step is over 1 dB.
    t = np.arange(0, 10.0, 0.001)
    c = shape.fade_curve(t, 10.0, 4.0)
    assert c[t < 6.0].max() == 0.0
    half = c[np.argmin(np.abs(t - 8.0))]
    assert abs(half - shape.FADE_FLOOR_DB / 2) < 0.5, half
    assert c[-2] <= shape.FADE_FLOOR_DB + 0.5
    steps = np.abs(np.diff(c[::10]))
    assert steps.max() <= 1.0, steps.max()
    # Sized to the tempo: two bars, between 2 and 5 s.
    assert abs(shape.fade_seconds(0.5) - 4.0) < 1e-9
    assert abs(shape.fade_seconds(60.0 / 172) - 8 * 60.0 / 172) < 1e-9
    assert shape.fade_seconds(60.0 / 70) == 5.0
    assert shape.fade_seconds(60.0 / 300) == 2.0
    # Never starting inside the bar after the big moment: a moment 5 s from
    # the end at 120 BPM leaves 3 s to fade, one 3 s from it the least, 2 s.
    assert shape.fade_seconds(0.5, 20.0, 15.0) == 3.0
    assert shape.fade_seconds(0.5, 20.0, 17.0) == 2.0
    assert shape.fade_seconds(0.5, 30.0, 15.0) == 4.0


def test_a_landed_ending_keeps_its_ring():
    # The final downbeat 2.2 s before the end lands: the ring it had.
    out, sections, _ = _faded(20.0, 120.0, 17.8)
    assert sections[-1]["ring"] in ("stop", "play", "hold"), sections[-1]
    assert "fade" not in sections[-1]
    assert shape.ending(out)["pass"]


def test_a_faded_take_reads_as_ending_on_the_edit_end():
    # A fade is a real ending on the edit's end, so a planned take that
    # fades is never told again or slowed to land its ending.
    out, sections, _ = _faded(20.0, 120.0, 16.5)
    assert shape.ending(out)["pass"], shape.ending(out)
    m = compose.measure(out, 20.0, 120.0, None, 1, 23.0)
    m = compose.by_plan(m, sections)
    assert m["realEnding"] and m["endsWithinBeat"], m
    master_out, _ = master.master(out, None, plan=sections)
    db = _short_db(master_out)
    # The master keeps the fall: the last second is far under the music.
    assert db[-1] < np.median(db) - 30.0, (db[-1], np.median(db))


if __name__ == "__main__":
    import time
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        started = time.time()
        t()
        print(f"ok  {t.__name__}  {time.time() - started:.1f}s")
    print(f"{len(tests)} passed")
