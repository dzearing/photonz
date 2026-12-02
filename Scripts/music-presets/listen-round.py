"""Puts the shipped music presets in front of the ear: writes the Listen
page rounds for `node queue/bin/listen.mjs round <file> --append`.

    <music tools python> Scripts/music-presets/listen-round.py <fits dir> <out dir> [--only id,id] [--title "..."] [--says "..."]

<fits dir> is what MusicPresetFitStudyTests wrote (PHOTONZ_PRESET_FITS), with
the ad fits asked for through PHOTONZ_PRESET_FIT_ASKS. Two rounds:

  * "Presets beside real cues": each preset fitted to 30 s against the last
    30 s of a real production cue of its genre (Scripts/music-score's sizzle
    references), both at -14 LUFS. Anchor pairs: a grade of 4 or 5 on the
    preset means close to the real thing; never a preference win.
  * "Presets under the reel lab 2 ads": each ad's own picture with the song
    it was cut to (take A) against the matching preset fitted to the ad's
    length with its moment on the bar nearest the ad's reveal.

The real cues and the ads are private (they stay on this Mac).
"""
from __future__ import annotations

import json
import os
import sys
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "music-model"))
import compose  # noqa: E402
import master  # noqa: E402

REFS = os.path.expanduser("~/Library/Caches/photonz-music-quality/refs-sizzle")
ADS = os.path.expanduser("~/Movies/Photonz Sizzle Masters/reel-lab-2")
# Ad, its length, its reveal, the preset of its mood (reel lab 2 README).
AD_FITS = [("1", "epic", 45, 34.0, "Copilot, 45 s, epic"), ("2", "fun", 30, 16.28, "Teams, 30 s, fun"),
           ("4", "drum-and-bass", 15, 9.14, "Office, 15 s, drum and bass"),
           ("5", "electronic", 30, 19.19, "Outlook, 30 s, electronic")]
NAMES = {"energetic": "Energetic", "epic": "Epic", "dance": "Dance", "fun": "Fun", "tense-epic": "Tense epic",
         "dubstep": "Dubstep", "trance": "Trance", "drum-and-bass": "Drum and bass", "electronic": "Electronic", "ambient": "Ambient"}


def read(path: str) -> np.ndarray:
    with wave.open(path) as w:
        raw = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).reshape(-1, w.getnchannels())
        rate = w.getframerate()
    y = raw.astype(np.float32) / 32768.0
    if rate != compose.SAMPLE_RATE:
        raise SystemExit(f"{path}: {rate} Hz, expected {compose.SAMPLE_RATE}")
    return y


def to_lufs(y: np.ndarray, target: float = -14.0) -> np.ndarray:
    now = master.integrated(np.ascontiguousarray(y.T))
    out = y * (10 ** ((target - now) / 20))
    peak = float(np.abs(out).max())
    return out * (0.89 / peak) if peak > 0.89 else out


def last_seconds(y: np.ndarray, seconds: float) -> np.ndarray:
    """The cue's own last `seconds`, from where its sound has died away back."""
    ends = compose.sound_ends(y)
    stop = min(len(y), int((ends + 0.5) * compose.SAMPLE_RATE))
    start = max(0, stop - int(seconds * compose.SAMPLE_RATE))
    part = y[start:stop].copy()
    fade = int(0.05 * compose.SAMPLE_RATE)
    part[:fade] *= np.linspace(0, 1, fade)[:, None]
    return part


def main() -> None:
    fits, out = sys.argv[1], sys.argv[2]
    opt = lambda name: sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None
    # A preset added since the last round goes up on its own (--only), so
    # the presets already on the page are not posted twice.
    only = set(opt("--only").split(",")) if opt("--only") else None
    os.makedirs(out, exist_ok=True)
    refs = {}
    for line in open(os.path.join(REFS, "list.tsv")):
        genre, vid, title = line.rstrip("\n").split("\t")
        refs.setdefault(genre, (vid, title))
    anchors = []
    for pid, name in NAMES.items():
        if only and pid not in only:
            continue
        ours = os.path.join(fits, f"{pid}-30.wav")
        if not os.path.exists(ours) or pid not in refs:
            continue
        vid, title = refs[pid]
        real = to_lufs(last_seconds(read(os.path.join(REFS, f"{vid}.wav")), 30.0))
        real_path = os.path.join(out, f"{pid}-real.wav")
        compose.write_wav(real_path, real)
        anchors.append({"id": f"{pid}-beside-real", "label": f"{name}, beside a real cue", "kind": "anchor",
                        "private": True, "sides": {"preset": ours, "real": real_path},
                        "realCue": title})
    json.dump({"round": opt("--title") or "Presets beside real cues",
               "says": opt("--says") or "Each shipped music preset at 30 s beside the last 30 s of a real production "
                       "cue of the same genre, same loudness. Grade both: how close is each to music you would put "
                       "under an ad?",
               "pairs": anchors}, open(os.path.join(out, "anchors.json"), "w"), indent=1)
    under = []
    for ad, pid, seconds, reveal, label in AD_FITS:
        if only and pid not in only:
            continue
        fit = os.path.join(fits, f"{pid}-{seconds}-cue{reveal:.2f}.wav")
        picture = os.path.join(ADS, ad, "ad-takeA.mp4")
        if not (os.path.exists(fit) and os.path.exists(picture)):
            continue
        before = os.path.join(out, f"ad{ad}-takeA.wav")
        os.system(f"ffmpeg -v error -y -i '{picture}' -vn -ac 2 -ar {compose.SAMPLE_RATE} -c:a pcm_s16le '{before}'")
        # The same loudness on both sides, so the louder one does not win.
        compose.write_wav(before, to_lufs(read(before)))
        under.append({"id": f"ad-{ad}-preset", "label": f"Ad 2.{ad}: {label}", "kind": "compare", "private": True,
                      "picture": picture, "says": f"Same cut; one side has the {NAMES[pid]} preset fitted to it.",
                      "sides": {"batch2": before, "preset": fit}})
    json.dump({"round": "Presets under the reel lab 2 ads",
               "says": "Each ad twice under the same picture: the song it was cut to on 29 November, or a ready made "
                       "preset fitted to its length with its big moment on the bar nearest the reveal.",
               "pairs": under}, open(os.path.join(out, "under-ads.json"), "w"), indent=1)
    print(f"{len(anchors)} anchor pairs, {len(under)} pairs under ads, in {out}")


if __name__ == "__main__":
    main()
