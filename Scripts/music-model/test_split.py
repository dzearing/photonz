"""Checks of split.py's tidying on made-up parts whose answer is known: the
stems written to disk add back to the written take to the sample, a part too
quiet to be worth a lane goes into the chords and pads, and the names are the
app's.

    <music tools python> Scripts/music-model/test_split.py   (numpy only)

Plain asserts and numpy only: the separation itself needs the model and is
measured in the audit, not here.
"""
import os
import sys
import tempfile
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import split as SP  # noqa: E402

SR = 44_100


def parts_of(seconds=4.0, seed=0, lead=0.05):
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    st = lambda x: np.stack([x, x * 0.9], axis=1)
    return {
        "drums": st(0.4 * (rng.random(n) - 0.5) * (np.sin(2 * np.pi * 2 * t) > 0.9)),
        "bass": st(0.3 * np.sin(2 * np.pi * 55 * t)),
        "other": st(0.1 * np.sin(2 * np.pi * 330 * t)),
        "vocals": st(lead * np.sin(2 * np.pi * 660 * t)),
    }


def read_pcm(path):
    with wave.open(path, "rb") as f:
        raw = np.frombuffer(f.readframes(f.getnframes()), dtype="<i2")
        return raw.reshape(-1, f.getnchannels()).astype(np.int64)


def test_written_stems_add_to_the_written_take_to_the_sample():
    parts = parts_of()
    take = sum(parts.values()) + 0.002  # what separation left out, and a DC step
    with tempfile.TemporaryDirectory() as folder:
        take_path = os.path.join(folder, "take.wav")
        SP.write_pcm16(take_path, take)
        written = SP.write_stems(take, SP.tidy(take, parts), os.path.join(folder, "take"))
        whole = read_pcm(take_path)
        added = sum(read_pcm(p) for p in written.values())
        assert np.array_equal(whole, added), int(np.abs(whole - added).max())


def test_named_as_the_app_names_them():
    out = SP.tidy(sum(parts_of(lead=0.2).values()), parts_of(lead=0.2))
    assert list(out) == ["drums", "bass", "chords", "lead"], list(out)


def test_a_part_too_quiet_for_a_lane_goes_into_the_chords():
    parts = parts_of(lead=0.0005)  # about 50 dB under the take
    take = sum(parts.values())
    out = SP.tidy(take, parts)
    assert "lead" not in out, list(out)
    assert np.allclose(sum(out.values()), take)


def test_a_part_of_a_take_that_is_silent_is_not_divided_by_nothing():
    parts = {k: np.zeros_like(v) for k, v in parts_of().items()}
    out = SP.tidy(sum(parts.values()), parts)
    assert list(out) == ["chords"], list(out)


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("ok", name)
