"""A spectrogram PNG for the listening page: 0 to 22 kHz, log frequency,
the same dB scale for every file so darker and brighter takes compare at a
glance. Lines at 8 and 16 kHz.

Run: venv/bin/python Scripts/music-lab/spectrogram.py <in.wav> <out.png>
"""
from __future__ import annotations

import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from measure import load  # noqa: E402


def draw(src: str, dst: str, seconds: float | None = None) -> None:
    import librosa
    y = load(src)
    if seconds:
        y = y[: int(seconds * 44100)]
    S = np.abs(librosa.stft(y.astype(np.float32), n_fft=4096, hop_length=512))
    D = 20 * np.log10(S / (S.max() + 1e-12) + 1e-9)
    f = np.fft.rfftfreq(4096, 1 / 44100)
    t = np.arange(D.shape[1]) * 512 / 44100
    fig, ax = plt.subplots(figsize=(6.4, 2.0), dpi=100)
    ax.pcolormesh(t, f[1:], D[1:], vmin=-90, vmax=0, cmap="magma", shading="auto")
    ax.set_yscale("log")
    ax.set_ylim(40, 22050)
    ax.set_yticks([100, 1000, 8000, 16000])
    ax.set_yticklabels(["100", "1k", "8k", "16k"], fontsize=7)
    ax.tick_params(axis="x", labelsize=7)
    for k in (8000, 16000):
        ax.axhline(k, color="white", lw=0.5, alpha=0.5)
    fig.tight_layout(pad=0.2)
    fig.savefig(dst)
    plt.close(fig)


if __name__ == "__main__":
    draw(sys.argv[1], sys.argv[2])
