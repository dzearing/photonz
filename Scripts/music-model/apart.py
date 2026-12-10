"""The takes of one request steered apart, so each is a real option
(the user, 2026-12-10: "There are numerous redundant tracks").

Until then every take of a request was the same words at the same tempo,
told apart only by its seed, and Stable Audio 3 given long, exact words
plays them much the same way each time: in the app's ten latest requests
41 of 100 pairs of takes sounded as alike as two neighbouring genres
(queue/audits/2026-12-10-music-take-variety.md).

Nothing here is a list of words for any kind of music. A later take borrows
from the genre data (styles.json, the Genre menu): the request is read as
the genre it is nearest (produce.style_of), and each later take takes a
phrase or two from another genre of that family that plays at about its
tempo and is the same kind (music, or a bed with no beat). The first take is
always the request as asked. A tempo that is the genre's own (what the
Genre menu fills in) is a default, not a choice, so later takes play up to
TEMPO_SPREAD faster or slower; a tempo of the person's own is kept.

A take that still comes out a near copy of one kept before it (its
`fingerprint` within NEAR_COPY of theirs) is made again on the next variant
(compose.compose).
"""
from __future__ import annotations

import math
import re
from dataclasses import dataclass

import numpy as np

import coherence
import produce

# A genre's own tempo is a default: later takes play up to this much faster
# or slower (a 122 BPM house track at 115 to 129 is still house).
TEMPO_SPREAD = 0.06
# The tempo steps, in turn, for takes 1, 2, 3 ... (take 0 plays as asked).
TEMPO_STEPS = (-1.0, 1.0, -0.5, 0.5, -0.75, 0.75)
# A family genre is borrowed from only when it plays within this much of the
# asked tempo: electronic at 122 borrows from dance and fun, never from
# drum and bass at 172 (epic at 110 borrows from emotional epic at 90).
NEAR_TEMPO = 0.20
# Phrases never borrowed: the request's own mode and "instrumental" stand,
# and a phrase naming what a genre is for ("for a product launch") says
# nothing about how it sounds.
NOT_BORROWED = r"\b(instrumental|key|production|recording|for an? )\b"
# How many phrases a later take swaps in.
BORROWED = 3


@dataclass(frozen=True)
class Variant:
    words: str
    bpm: float | None


def phrases(words: str) -> list[str]:
    return [p.strip() for p in (words or "").split(",") if p.strip()]


def _style(words: str) -> str | None:
    sid = produce.style_of(words)
    return sid if sid in produce.STYLES else None


def _donors(sid: str, bpm: float | None, words: str = "") -> list[dict]:
    """The other genres of `sid`'s family of the same kind, near its tempo,
    and, when the words ask a mode, asking the same one: a major request
    never borrows dubstep's growl or dark ambient's drones."""
    me = produce.STYLES[sid]
    want = bpm or me.get("bpm")
    mode = coherence.asked_mode(words)
    out = []
    for other, s in sorted(produce.STYLES.items()):
        if other == sid or s.get("family") != me.get("family") or s.get("kind") != me.get("kind"):
            continue
        if mode and coherence.asked_mode(s["words"]) != mode:
            continue
        theirs = s.get("bpm")
        if want and theirs and abs(theirs / want - 1) > NEAR_TEMPO:
            continue
        out.append(s)
    return out


def _borrowable(donor: dict, asked: list[str]) -> list[str]:
    have = {p.lower() for p in asked}
    return [p for p in phrases(donor["words"])
            if p.lower() not in have and not re.search(NOT_BORROWED, p.lower())]


def variant(words: str, bpm: float | None, i: int, seed: int = 1) -> Variant:
    """Take `i`'s words and tempo (take 0: the request as asked)."""
    if i <= 0:
        return Variant(words, bpm)
    sid = _style(words)
    # A soundscape is its own subject (a beach is not rain): seeds only.
    if sid is None or produce.STYLES[sid].get("kind") == "soundscape":
        return Variant(words, bpm)
    donors = [d for d in _donors(sid, bpm, words) if _borrowable(d, phrases(words))]
    told = words
    if donors:
        # Each later take a different donor, starting where the seed says, so
        # two requests for the same genre do not borrow in the same order.
        k = (seed + i - 1) % len(donors)
        lap = (i - 1) // len(donors)
        offer = _borrowable(donors[k], phrases(words))
        start = (lap * BORROWED) % max(1, len(offer))
        taken = (offer[start:] + offer[:start])[:BORROWED]
        # Swapped in, not added on: the request's head (what it is) first,
        # the borrowed phrases right after it, BORROWED of its other sound
        # phrases left out in turn, its mode and "instrumental" kept at the
        # end. Measured 2026-12-10 on raw takes of four genres: adding two
        # phrases at the end moved the takes' mean likeness from 0.935 to
        # 0.922, swapping three in to 0.856.
        own = phrases(words)
        kept_last = [p for p in own[1:] if re.search(NOT_BORROWED, p.lower())]
        middle = [p for p in own[1:] if p not in kept_last]
        drop = {(i * 7 + j) % len(middle) for j in range(min(BORROWED, len(middle) - 1))} if middle else set()
        told = ", ".join(own[:1] + taken + [p for j, p in enumerate(middle) if j not in drop] + kept_last)
    return Variant(told, spread_tempo(words, bpm, i, sid))


def spread_tempo(words: str, bpm: float | None, i: int, sid: str | None = None) -> float | None:
    """Take `i`'s tempo: the genre's own tempo spread by TEMPO_STEPS, any
    other tempo (or none) as asked."""
    if not bpm or i <= 0:
        return bpm
    sid = sid or _style(words)
    if sid is None or produce.STYLES[sid].get("bpm") != bpm:
        return bpm
    step = TEMPO_STEPS[(i - 1) % len(TEMPO_STEPS)]
    return float(round(bpm * (1 + step * TEMPO_SPREAD)))


# ---------------------------------------------------------------- near copies

# Two takes whose fingerprints are this alike or more are heard as the same
# track. Calibrated 2026-12-10 against the LAION CLAP music embedding on 297
# pairs of takes (queue/audits/2026-12-10-music-take-variety.md): above
# 0.75 it caught 40 of the 153 pairs CLAP put above 0.93 and only 4 of the
# 144 it put under. It is a cheap check that misses many, so it only catches
# the plainest copies: steering the words is what makes the takes differ.
NEAR_COPY = 0.75
BANDS = 24


def fingerprint(y: np.ndarray, sr: int = 44_100) -> dict:
    """What a take sounds like, in numpy alone: its tonal balance (mean level
    in BANDS log spaced bands, level removed), how much each band moves
    (its swing), and its groove (the autocorrelation of its onsets over a
    quarter to two seconds)."""
    x = np.asarray(y, dtype=np.float64)
    if x.ndim == 2:
        x = x.mean(axis=1)
    n = 2048
    hop = 1024
    if len(x) < n * 4:
        x = np.pad(x, (0, n * 4 - len(x)))
    frames = np.lib.stride_tricks.sliding_window_view(x, n)[::hop] * np.hanning(n)
    P = np.abs(np.fft.rfft(frames, axis=1)) ** 2
    f = np.fft.rfftfreq(n, 1 / sr)
    edges = np.geomspace(60, min(16_000, sr / 2 - 1), BANDS + 1)
    bands = np.stack([P[:, (f >= lo) & (f < hi)].sum(axis=1) for lo, hi in zip(edges[:-1], edges[1:])], axis=1)
    db = 10 * np.log10(bands + 1e-12)
    loud = db.max(axis=1) > db.max() - 40  # the music, not its silences
    db = db[loud] if loud.sum() > 8 else db
    balance = db.mean(axis=0)
    balance -= balance.mean()
    swing = db.std(axis=0)
    flux = np.maximum(np.diff(db, axis=0), 0).sum(axis=1)
    flux = flux - flux.mean()
    rate = sr / hop
    lags = np.arange(int(0.25 * rate), int(2.0 * rate))
    ac = np.array([float(np.dot(flux[:-k], flux[k:])) for k in lags]) if len(flux) > lags[-1] + 1 else np.zeros(len(lags))
    ac = ac / (float(np.dot(flux, flux)) + 1e-12)
    return {"balance": balance, "swing": swing, "groove": ac}


def _cos(a: np.ndarray, b: np.ndarray) -> float:
    na, nb = float(np.linalg.norm(a)), float(np.linalg.norm(b))
    return float(a @ b / (na * nb)) if na > 0 and nb > 0 else 0.0


def likeness(a: dict, b: dict) -> float:
    """0 to 1, how much two fingerprints sound like the same track: tonal
    balance within a few dB, the same swing, the same groove."""
    tone = math.exp(-float(np.sqrt(np.mean((a["balance"] - b["balance"]) ** 2))) / 6.0)
    swing = math.exp(-float(np.sqrt(np.mean((a["swing"] - b["swing"]) ** 2))) / 3.0)
    groove = 0.5 + 0.5 * _cos(a["groove"], b["groove"])
    return float((tone * swing * groove) ** (1 / 3))
