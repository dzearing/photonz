"""The 'before': each riff played plainly by a basic synth, sample exact to its MIDI.

Deliberately General MIDI plain: every repeat of a note is the same waveform,
no slurs, no player. It is what a model's re-performance is compared against,
and what a model that re-performs audio (rather than MIDI) is fed.

Run: venv/bin/python Scripts/music-lab/render_plain.py <out dir>
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt

sys.path.insert(0, str(Path(__file__).parent))
from riffs import RIFFS, Riff, bend_at  # noqa: E402

SR = 44100


def hz(p: float) -> float:
    return 440.0 * 2 ** ((p - 69) / 12)


def lp(x: np.ndarray, f: float, order: int = 2) -> np.ndarray:
    return sosfilt(butter(order, min(f, SR * 0.45), "low", fs=SR, output="sos"), x)


def hp(x: np.ndarray, f: float, order: int = 2) -> np.ndarray:
    return sosfilt(butter(order, f, "high", fs=SR, output="sos"), x)


def adsr(n: int, a: float, d: float, s: float, r: float, held: int) -> np.ndarray:
    t = np.arange(n) / SR
    env = np.where(t < a, t / max(a, 1e-4), s + (1 - s) * np.exp(-(t - a) / max(d, 1e-4)))
    rel = np.arange(n) >= held
    env[rel] *= np.exp(-(np.arange(n)[rel] - held) / SR / max(r, 1e-4))
    return env


def saw(phase: np.ndarray, f0: np.ndarray) -> np.ndarray:
    # Additive band limited saw up to Nyquist for the highest f0 in the note.
    top = int(max(1, (SR / 2) // max(f0.max(), 1)))
    out = np.zeros_like(phase)
    for k in range(1, min(top, 60) + 1):
        out += np.sin(k * phase) / k
    return out * (2 / np.pi)


def piano_note(p: int, vel: int, held_s: float) -> np.ndarray:
    n = int((held_s + 1.2) * SR)
    t = np.arange(n) / SR
    f0 = hz(p)
    B = 0.0004
    out = np.zeros(n)
    bright = 0.5 + vel / 254
    for k in range(1, 16):
        fk = k * f0 * np.sqrt(1 + B * k * k)
        if fk > SR / 2:
            break
        out += (bright ** (k - 1)) / k * np.sin(2 * np.pi * fk * t) * np.exp(-t * (0.6 + 0.35 * k))
    held = int(held_s * SR)
    out[held:] *= np.exp(-(np.arange(n - held)) / SR / 0.12)
    out[: int(0.004 * SR)] *= np.linspace(0, 1, int(0.004 * SR))
    return out * vel / 127


def pluck_ks(p: int, vel: int, held_s: float) -> np.ndarray:
    """Karplus-Strong with a fractional delay, so it is in tune."""
    n = int((held_s + 0.6) * SR)
    D = SR / hz(p) - 0.5  # the two tap average adds half a sample
    rng = np.random.default_rng(p)  # the same burst every time: plain on purpose
    L = int(np.ceil(D)) + 2
    burst = lp(rng.uniform(-1, 1, L), 2000 + vel * 40)
    out = np.zeros(n + L)
    out[:L] = burst
    frac = D - int(D)
    Di = int(D)
    for i in range(L, n + L):
        x0 = out[i - Di] * (1 - frac) + out[i - Di - 1] * frac
        x1 = out[i - Di - 1] * (1 - frac) + out[i - Di - 2] * frac
        out[i] = 0.996 * 0.5 * (x0 + x1)
    out = out[L:]
    held = int(held_s * SR)
    out[held:] *= np.exp(-(np.arange(n - held)) / SR / 0.08)
    return out * vel / 127


def render(r: Riff) -> np.ndarray:
    total = int((r.seconds + 1.5) * SR)
    y = np.zeros(total)
    if r.drums:
        rng = np.random.default_rng(0)
        hat = hp(rng.uniform(-1, 1, int(0.08 * SR)), 7000) * np.exp(-np.arange(int(0.08 * SR)) / SR / 0.02)
        ohat = hp(rng.uniform(-1, 1, int(0.4 * SR)), 6000) * np.exp(-np.arange(int(0.4 * SR)) / SR / 0.15)
        tt = np.arange(int(0.4 * SR)) / SR
        kick = np.sin(2 * np.pi * (50 * tt + 60 * (1 - np.exp(-tt / 0.03)) * 0.03)) * np.exp(-tt / 0.12)
        st = np.arange(int(0.25 * SR)) / SR
        snare = 0.5 * np.sin(2 * np.pi * 190 * st) * np.exp(-st / 0.05) + 0.6 * hp(rng.uniform(-1, 1, len(st)), 1500) * np.exp(-st / 0.07)
        def tom(f):
            return np.sin(2 * np.pi * f * tt * (1 + 0.3 * np.exp(-tt / 0.05))) * np.exp(-tt / 0.18)
        kit = {36: kick, 38: snare, 42: hat * 0.5, 46: ohat * 0.5, 48: tom(140), 45: tom(100)}
        for nt in r.notes:
            s = int(r.beat_s(nt.start) * SR)
            w = kit[nt.pitch] * nt.velocity / 127
            y[s:s + len(w)] += w[: total - s]
        return y
    if r.name in ("lead", "strings"):
        # One continuous voice so legato and slides glide; the pitch follows the
        # last note on, plus the bend curve.
        t = np.arange(total) / SR
        beat = t * r.bpm / 60
        pitch = np.full(total, np.nan)
        gate = np.zeros(total)
        for nt in sorted(r.notes, key=lambda n: n.start):
            s, e = int(r.beat_s(nt.start) * SR), int(r.beat_s(nt.start + nt.length) * SR)
            pitch[s:e] = nt.pitch
            gate[s:e] = 1
        # Hold the pitch through gaps so the release keeps its note.
        last = r.notes[0].pitch
        for i in range(total):
            if np.isnan(pitch[i]):
                pitch[i] = last
            else:
                last = pitch[i]
        if r.name == "lead":
            pitch = pitch + np.array([bend_at(r, b) for b in beat])
        if r.name == "strings":
            pitch = pitch + 0.08 * np.sin(2 * np.pi * 5.2 * t) * np.clip((t % 4) / 0.5, 0, 1)
        f0 = 440 * 2 ** ((pitch - 69) / 12)
        phase = 2 * np.pi * np.cumsum(f0) / SR
        if r.name == "lead":
            osc = saw(phase, f0)
            a = 0.005
            cut = 3500
        else:
            osc = sum(saw(phase * (1 + d), f0) for d in (-0.003, 0, 0.0035)) / 3
            a = 0.18
            cut = 2500
        # Gate envelope, smoothed; legato keeps the gate open across notes.
        k = int(a * SR)
        env = np.convolve(gate, np.ones(k) / k)[:total]
        y = lp(osc * env, cut, 2)
        return y * 0.5
    for nt in r.notes:
        s = int(r.beat_s(nt.start) * SR)
        held = r.beat_s(nt.length)
        if r.name == "piano":
            w = piano_note(nt.pitch, nt.velocity, held) * 0.35
        elif r.name == "guitar":
            w = pluck_ks(nt.pitch, nt.velocity, held) * 0.5
        elif r.name == "bass":
            n = int((held + 0.1) * SR)
            f0 = np.full(n, hz(nt.pitch))
            ph = 2 * np.pi * np.cumsum(f0) / SR
            w = lp(saw(ph, f0), 900, 2) * adsr(n, 0.004, 0.25, 0.5, 0.04, int(held * SR)) * nt.velocity / 127
        else:
            raise ValueError(r.name)
        y[s:s + len(w)] += w[: total - s]
    return y


def finish(y: np.ndarray) -> np.ndarray:
    peak = np.abs(y).max()
    y = y / peak * 0.7 if peak > 0 else y
    return np.stack([y, y], axis=1).astype(np.float32)


def main(out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for r in RIFFS:
        y = finish(render(r))
        sf.write(out / f"{r.name}-plain.wav", y, SR, subtype="PCM_24")
        print(out / f"{r.name}-plain.wav", f"{len(y) / SR:.1f}s")


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "plain"))
