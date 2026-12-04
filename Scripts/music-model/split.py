"""Splits a finished take into its parts inside the app's own music tools:
drums, bass, chords and pads, lead and voices, each written beside the take
as a WAV that adds back to it to the sample (`docs/design/music-model.md`,
"Stems").

The separation is Demucs (htdemucs, MIT, Meta) as ported to MLX by
demucs-mlx (MIT), so it needs no Torch: measured 2026-12-03 against Demucs on
Torch on four genres, the same leak of other parts into each stem within
0.8 dB, about half a second a 30 s take once warm, 1.5 GB at its peak. Its
weights are downloaded by Settings beside the music model's and found through
PHOTONZ_STEMS_MODEL; it never downloads anything itself.

It is loaded only while splitting and let go straight after, because the
music model is still held and Photonz is light on memory.
"""
from __future__ import annotations

import os
import time
import wave

import numpy as np

SR = 44_100
# Demucs's names for its stems, against the app's (`SoundStemPart`).
NAMES = {"drums": "drums", "bass": "bass", "other": "chords", "vocals": "lead"}
ORDER = ["drums", "bass", "chords", "lead"]
# A part this far under the take gets no lane of its own: it goes into the
# chords and pads. Measured 2026-12-03: the lead and voices stem of three of
# four instrumental takes sat 30 to 44 dB under, one at 27.
QUIET_DB = -30.0
# The stem whatever separation left out goes into, so the stems add back.
REST = "chords"
STEMS_MODEL = "htdemucs"


def _rms(x: np.ndarray) -> float:
    return float(np.sqrt(np.mean(np.square(x)) + 1e-30))


def tidy(take: np.ndarray, parts: dict[str, np.ndarray]) -> dict[str, np.ndarray]:
    """Demucs's stems under the app's names, in the app's order, a part too
    quiet for a lane folded into the chords and pads, and the remainder too,
    so they add up to `take` (samples, channels)."""
    named = {NAMES.get(k, k): np.asarray(v, dtype=np.float64) for k, v in parts.items()}
    loud = _rms(take)
    rest = np.zeros_like(take, dtype=np.float64)
    kept: dict[str, np.ndarray] = {}
    for name in ORDER:
        x = named.get(name)
        if x is None:
            continue
        if name != REST and 20 * np.log10(_rms(x) / loud) < QUIET_DB:
            rest += x
            continue
        kept[name] = x
    kept[REST] = kept.get(REST, np.zeros_like(take, dtype=np.float64)) + rest
    left = take - sum(kept.values())
    kept[REST] = kept[REST] + left
    if loud < 1e-6:  # nothing in the take at all: one stem, the silence
        return {REST: np.zeros_like(take, dtype=np.float64)}
    return {name: kept[name] for name in ORDER if name in kept}


def _pcm16(y: np.ndarray) -> np.ndarray:
    # Exactly as compose.write_wav makes the take's samples (it truncates),
    # so the stems add back to the file it wrote.
    return (np.clip(y, -1, 1) * 32767).astype("<i2").astype(np.int64)


def write_pcm16(path: str, y: np.ndarray) -> None:
    """The take as compose writes it."""
    _write(path, _pcm16(y))


def _write(path: str, pcm: np.ndarray) -> None:
    pcm = np.clip(pcm, -32768, 32767).astype("<i2")
    with wave.open(path, "wb") as out:
        out.setnchannels(pcm.shape[1] if pcm.ndim == 2 else 1)
        out.setsampwidth(2)
        out.setframerate(SR)
        out.writeframes(pcm.tobytes())


def write_stems(take: np.ndarray, stems: dict[str, np.ndarray], stem_path: str) -> dict[str, str]:
    """Writes each stem as `<stem_path>-<name>.wav`, 16 bit like the take.
    Every stem but the chords and pads is rounded on its own; the chords and
    pads are the written take minus the rest in whole samples, so the files
    add back to the take's file exactly."""
    whole = _pcm16(take)
    pcm = {name: _pcm16(x) for name, x in stems.items() if name != REST}
    pcm[REST] = whole - sum(pcm.values()) if pcm else whole
    paths = {}
    for name in ORDER:
        if name not in pcm and name not in stems:
            continue
        path = f"{stem_path}-{name}.wav"
        _write(path, pcm[name])
        paths[name] = path
    return paths


def _separator(weights: str):
    os.environ["DEMUCS_MLX_CACHE_DIR"] = weights
    os.environ["DEMUCS_MLX_NO_DOWNLOAD"] = "1"
    from demucs_mlx.api import Separator

    # The same seed every time, so one take always splits the same way.
    return Separator(STEMS_MODEL, seed=1)


def _run(separator, take: np.ndarray) -> dict[str, np.ndarray]:
    import mlx.core as mx

    _, parts = separator.separate_tensor(mx.array(np.ascontiguousarray(np.asarray(take).T).astype(np.float32)))
    parts = {k: np.asarray(v).T.astype(np.float64) for k, v in parts.items()}
    return tidy(np.asarray(take, dtype=np.float64), parts)


def separate(take: np.ndarray, weights: str) -> tuple[dict[str, np.ndarray], dict]:
    """The take (samples, 2) at 44.1 kHz split by htdemucs on the GPU, then
    let go. Answers the tidied stems and what it took."""
    import mlx.core as mx

    started = time.time()
    separator = _separator(weights)
    loaded = time.time() - started
    stems = _run(separator, take)
    del separator
    mx.clear_cache()
    return stems, {"loadS": round(loaded, 2), "runS": round(time.time() - started - loaded, 2)}


class Splitter:
    """The separation held for one request: loaded on the first take it
    splits, used for every take after (the arrangement plays each take's
    plan on its stems, compose.shaped, and the finished takes are split for
    the timeline), and let go by `close`. Calling it answers the tidied
    stems of a take (samples, channels), each shaped as the take."""

    def __init__(self, weights: str):
        self.weights = weights
        self._sep = None
        self.runs = 0
        self.seconds = 0.0

    def __call__(self, take: np.ndarray) -> dict[str, np.ndarray]:
        take = np.asarray(take)
        if take.ndim == 1:
            take = np.stack([take, take], axis=1)
        started = time.time()
        if self._sep is None:
            self._sep = _separator(self.weights)
        stems = _run(self._sep, take)
        self.runs += 1
        self.seconds += time.time() - started
        return stems

    def close(self) -> None:
        if self._sep is not None:
            import mlx.core as mx

            self._sep = None
            mx.clear_cache()


def available(weights: str | None) -> bool:
    """Whether this Mac can split: the package is installed and its weights
    were downloaded."""
    if not weights or not os.path.isfile(os.path.join(weights, f"{STEMS_MODEL}.safetensors")):
        return False
    try:
        import demucs_mlx  # noqa: F401
    except ImportError:
        return False
    return True
