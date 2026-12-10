"""Checks of apart.py: the takes of one request steered apart.

    <music tools python> Scripts/music-model/test_apart.py

Plain asserts and numpy only, so it runs in the app's own music tools.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import apart  # noqa: E402
import produce  # noqa: E402

ELECTRONIC = produce.STYLES["electronic"]["words"]


def test_the_first_take_is_the_request_as_asked():
    v = apart.variant(ELECTRONIC, 122.0, 0, seed=5)
    assert v.words == ELECTRONIC and v.bpm == 122.0, v


def test_later_takes_borrow_from_their_family_not_from_a_hand_list():
    # Every phrase a later take adds is a phrase of another entry of the
    # same family in the genre data, never words of its own.
    family = produce.STYLES["electronic"]["family"]
    theirs = {p for s in produce.STYLES.values() if s["family"] == family for p in apart.phrases(s["words"])}
    asked = set(apart.phrases(ELECTRONIC))
    for i in range(1, 6):
        v = apart.variant(ELECTRONIC, 122.0, i, seed=5)
        added = [p for p in apart.phrases(v.words) if p not in asked]
        assert added, (i, v.words)
        assert all(p in theirs for p in added), (i, added)
        # Nothing about a key or the word instrumental is borrowed: the
        # request's own mode and its "instrumental" stand.
        assert not any("key" in p or "instrumental" in p for p in added), added
        assert v.words.endswith("instrumental"), v.words


def test_takes_of_one_request_all_differ_in_their_words():
    words = [apart.variant(ELECTRONIC, 122.0, i, seed=9).words for i in range(4)]
    assert len(set(words)) == 4, words


def test_borrowing_stays_near_the_asked_tempo():
    # Electronic at 122 never borrows from drum and bass at 172: every phrase
    # added belongs to a family genre within NEAR_TEMPO of the asked tempo.
    family = produce.STYLES["electronic"]["family"]
    near = {p for s in produce.STYLES.values() if s["family"] == family and s["bpm"]
            and abs(s["bpm"] / 122.0 - 1) <= apart.NEAR_TEMPO for p in apart.phrases(s["words"])}
    asked = set(apart.phrases(ELECTRONIC))
    for seed in range(1, 12):
        for i in range(1, 6):
            added = set(apart.phrases(apart.variant(ELECTRONIC, 122.0, i, seed=seed).words)) - asked
            assert added <= near, (seed, i, added - near)


def test_a_genre_tempo_is_spread_and_a_tempo_of_ones_own_is_kept():
    # The genre's own tempo (what the Genre menu fills in) is a default, so
    # later takes play a little faster or slower, within TEMPO_SPREAD.
    tempos = [apart.variant(ELECTRONIC, 122.0, i, seed=3).bpm for i in range(4)]
    assert tempos[0] == 122.0
    assert len(set(tempos)) >= 3, tempos
    assert all(abs(t / 122.0 - 1) <= apart.TEMPO_SPREAD + 1e-9 for t in tempos), tempos
    # A tempo the person typed (not the genre's) is theirs: every take keeps it.
    assert {apart.variant(ELECTRONIC, 100.0, i, seed=3).bpm for i in range(4)} == {100.0}
    # No tempo at all: the model's choice, every take.
    assert {apart.variant(ELECTRONIC, None, i, seed=3).bpm for i in range(4)} == {None}


def test_beds_borrow_only_from_beds():
    ambient = produce.STYLES["ambient"]["words"]
    beds = {p for s in produce.STYLES.values() if s["kind"] == "bed" for p in apart.phrases(s["words"])}
    for i in range(1, 5):
        v = apart.variant(ambient, None, i, seed=2)
        added = [p for p in apart.phrases(v.words) if p not in apart.phrases(ambient)]
        assert all(p in beds for p in added), added


def test_words_of_ones_own_still_get_different_takes():
    # Words that name no genre in the data borrow from the nearest one the
    # words read as (produce.style_of); words that read as none still differ
    # in their seeds, and are left as asked.
    own = "a bright pop song with a catchy synth hook, instrumental"
    assert apart.variant(own, None, 0, seed=1).words == own
    asked = set(apart.phrases(own))
    later = [apart.variant(own, None, i, seed=1).words for i in range(1, 4)]
    assert all(w != own for w in later) or produce.style_of(own) not in produce.STYLES, later
    nothing = "zzz qqq"
    assert apart.variant(nothing, None, 2, seed=1).words == nothing
    assert asked


def test_a_request_that_asks_a_mode_borrows_only_from_that_mode():
    # Electronic asks for a major key: dubstep (minor) and trance (no mode)
    # are never borrowed from.
    for name in ("dubstep", "trance"):
        theirs = set(apart.phrases(produce.STYLES[name]["words"]))
        others = {p for k, s in produce.STYLES.items() if k not in (name, "electronic") for p in apart.phrases(s["words"])}
        for i in range(1, 6):
            added = set(apart.phrases(apart.variant(ELECTRONIC, 122.0, i, seed=4).words)) - set(apart.phrases(ELECTRONIC))
            assert not (added & theirs - others), (name, i, added)


def test_near_copy_reads_two_takes_that_sound_the_same():
    sr = 22_050
    t = np.arange(sr * 8) / sr
    # A pulse on 120 BPM in a bright tone, and the same a touch quieter, are
    # the same track; a dull drone with no pulse is not.
    pulse = (np.sin(2 * np.pi * 880 * t) * (np.sin(2 * np.pi * 2 * t) > 0.6)).astype(np.float32)
    drone = (0.5 * np.sin(2 * np.pi * 110 * t)).astype(np.float32)
    a, b, c = (apart.fingerprint(x, sr) for x in (pulse, pulse * 0.7, drone))
    assert apart.likeness(a, b) > apart.NEAR_COPY, apart.likeness(a, b)
    assert apart.likeness(a, c) < apart.NEAR_COPY, apart.likeness(a, c)


def _tone(hz: float, pulse: float | None, seconds: float = 8.0) -> np.ndarray:
    sr = 44_100
    t = np.arange(int(sr * seconds)) / sr
    y = 0.3 * np.sin(2 * np.pi * hz * t)
    if pulse:
        y = y * (np.sin(2 * np.pi * pulse * t) > 0.5)
    return np.stack([y, y], axis=1).astype(np.float32)


def test_compose_tells_each_take_its_own_words_and_remakes_a_near_copy():
    import compose
    real = compose.take
    heard = []
    # The first two takes come out the same whatever they were told (a near
    # copy); every later one sounds its own.
    sounds = iter([_tone(440, 2), _tone(440, 2), _tone(110, None), _tone(1760, 4), _tone(220, 1)])

    def fake(model, prompt, seconds, bpm, peak, seed, steps, stop, arrange=True, told=None, split=None, words=None):
        heard.append((words, bpm))
        return {"seed": seed, "told": seconds, "ends": seconds, "realEnding": True, "endsWithinBeat": True,
                "jump": None, "peak": None, "plan": [], "audio": next(sounds), "bpm": bpm,
                "coherence": {"mode": "major", "keyFit": 0.9, "keyClarity": 1.0, "openingSilence": 0.0,
                              "dropout": 0.0, "holes": [], "endInKey": True, "oneSong": True}}
    try:
        compose.take = fake
        out = compose.compose(None, ELECTRONIC, 8.0, bpm=122.0, takes=3, master=False)
    finally:
        compose.take = real
    # Four made, three kept: the copy was made again on the next variant.
    assert len(heard) == 4, heard
    assert len(out) == 3, [t.get("likeness") for t in out]
    assert len({w for w, _ in heard}) == 4, heard
    assert heard[0] == (ELECTRONIC, 122.0), heard[0]
    assert all(t["likeness"] <= apart.NEAR_COPY for t in out), [t["likeness"] for t in out]
    # Each kept take says what it was told.
    assert {t["words"] for t in out} <= {w for w, _ in heard}


if __name__ == "__main__":
    import time
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        started = time.time()
        t()
        print(f"ok  {t.__name__}  {time.time() - started:.1f}s")
    print(f"{len(tests)} passed")
