"""Checks of the reel sound effects measures and score, on made-up sound.

    python3 -I Scripts/reel-sfx/test_reel_sfx.py

Plain asserts and numpy only.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure as M  # noqa: E402
import score as S  # noqa: E402

SR = M.SR
rng = np.random.default_rng(3)


def music(seconds=8.0):
    t = np.arange(int(seconds * SR)) / SR
    y = 0.2 * np.sin(2 * np.pi * 220 * t) + 0.05 * rng.standard_normal(len(t))
    return np.stack([y, y])


def blip(f=1500.0, length=0.08):
    t = np.arange(int(length * SR)) / SR
    y = np.sin(2 * np.pi * f * t) * np.exp(-t * 40)
    return np.stack([y, y])


def lay(n, clip, at, gain=1.0):
    out = np.zeros((2, n))
    i = int(at * SR)
    out[:, i:i + clip.shape[1]] = gain * clip
    return out


def test_the_same_sound_twice_reads_as_the_same():
    m = music()
    n = m.shape[1]
    c = blip()
    fx = lay(n, c, 1.0) + lay(n, c, 4.0)
    r = M.measure(m, fx, [{"name": "a", "at": 1.0, "length": 0.08}, {"name": "b", "at": 4.0, "length": 0.08}])
    assert r["worstLike"] > 0.99, r["worstLike"]
    assert not r["passes"]["notIdentical"]


def test_different_sounds_read_apart():
    m = music()
    n = m.shape[1]
    fx = lay(n, blip(1500), 1.0) + lay(n, np.stack([rng.standard_normal(3500)] * 2) * 0.1, 4.0)
    r = M.measure(m, fx, [{"name": "a", "at": 1.0, "length": 0.08}, {"name": "b", "at": 4.0, "length": 0.08}])
    assert r["worstLike"] < 0.5, r["worstLike"]


def test_level_against_the_music():
    m = music()
    n = m.shape[1]
    quiet = M.measure(m, lay(n, blip(), 2.0, 0.01), [{"name": "a", "at": 2.0, "length": 0.08}])
    loud = M.measure(m, lay(n, blip(), 2.0, 3.0), [{"name": "a", "at": 2.0, "length": 0.08}])
    assert quiet["effects"][0]["over"] < -12 and not quiet["passes"]["heard"]
    assert loud["effects"][0]["over"] > 3 and not loud["passes"]["level"]
    # 20 dB more gain reads as 20 dB louder.
    a = M.measure(m, lay(n, blip(), 2.0, 0.1), [{"name": "a", "at": 2.0, "length": 0.08}])["effects"][0]["over"]
    b = M.measure(m, lay(n, blip(), 2.0, 1.0), [{"name": "a", "at": 2.0, "length": 0.08}])["effects"][0]["over"]
    assert abs((b - a) - 20.0) < 0.3, (a, b)


def test_two_effects_in_one_bar_are_crowded_unless_in_the_reveal():
    m = music()
    n = m.shape[1]
    fx = lay(n, blip(1500), 0.5) + lay(n, blip(900), 1.2)
    ev = [{"name": "a", "at": 0.5, "length": 0.08}, {"name": "b", "at": 1.2, "length": 0.08}]
    assert M.measure(m, fx, ev, bpm=120)["crowdedBars"] == [{"bar": 1, "effects": ["a", "b"]}]
    assert M.measure(m, fx, ev, bpm=120, reveal=(0.0, 1.5))["crowdedBars"] == []


def test_the_score_lands_each_effect_at_its_level_and_under_the_ceiling():
    import json
    import tempfile
    d = tempfile.mkdtemp()
    mp, fp = os.path.join(d, "m.wav"), os.path.join(d, "f.wav")
    M.save(mp, music(8.0) * 2)
    M.save(fp, blip(2000, 0.1))
    plan = {"length": 8, "style": "energetic", "loudness": -16, "bpm": 120,
            "music": {"file": mp},
            "effects": [{"name": "t", "kind": "tap", "at": 3.0, "file": fp, "over": -5}]}
    r = S.build(plan)
    m = M.measure(r["music"], r["effects"], r["events"])
    assert abs(m["effects"][0]["over"] + 5) < 1.0, m["effects"][0]
    assert m["effects"][0]["bright"] <= S.BRIGHT_MOST + 1.0, m["effects"][0]
    assert r["truePeak"] <= -1.0 and abs(r["lufs"] + 16) < 0.3, (r["truePeak"], r["lufs"])
    json.dumps(r["events"])


if __name__ == "__main__":
    for name, f in list(globals().items()):
        if name.startswith("test_"):
            f()
            print("ok", name)
