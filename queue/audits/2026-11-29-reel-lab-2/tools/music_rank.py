"""Rank music takes for continuity and for where their own hit lands.

usage: music_rank.py [--reveal SECONDS] take1.wav take2.wav ...   (prints JSON lines + a table)

Per take:
  tempo      whole-take tempo and tempo in 10 s windows (steady = every window within 2%,
             half/double counted the same)
  keys       key per 5 s window (Krumhansl on chroma); relative major/minor counted the same;
             mainShare = share of windows in the main key (gate: >= 0.8)
  seam       biggest timbre+harmony jump between neighbouring 5 s windows, against the median
             jump (a ratio over ~2.5 is a seam where the music turns into something else)
  loudness   RMS dB every 1 s (short term)
  hit        the second where the level rises most (mean of the next 2 s minus mean of the
             previous 4 s), searched after the first 20% of the take
  gate       true when one key (>= 0.8), steady tempo, and no seam
"""
import json, sys
import numpy as np
import librosa

MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]


def key_of(chroma_sum):
    best = (-9, 0, "major")
    c = chroma_sum - chroma_sum.mean()
    for i in range(12):
        for prof, mode in ((MAJOR, "major"), (MINOR, "minor")):
            p = np.roll(prof, i)
            p = p - p.mean()
            r = float(np.dot(c, p) / (np.linalg.norm(c) * np.linalg.norm(p) + 1e-9))
            if r > best[0]:
                best = (r, i, mode)
    r, i, mode = best
    family = i if mode == "major" else (i + 3) % 12  # relative major
    return f"{NAMES[i]} {mode}", family, r


def same_tempo(a, b):
    for m in (1, 2, 0.5):
        if abs(a * m - b) / b <= 0.02:
            return True
    return False


def analyse(path, reveal=None):
    y, sr = librosa.load(path, sr=22050, mono=True)
    dur = len(y) / sr
    # loudness per second
    hop = sr
    n = len(y) // hop
    rms = [float(20) * np.log10(max(np.sqrt(np.mean(y[i * hop:(i + 1) * hop] ** 2)), 1e-6)) for i in range(n)]
    # tempo
    # Beat times at a fine hop, and tempo per 10 s window from a straight line through that
    # window's beats (a median of beat gaps reads in steps of ~4% at 120 BPM: one hop either way).
    tempo, beats = librosa.beat.beat_track(y=y, sr=sr, hop_length=128, units="time")
    tempo = float(np.atleast_1d(tempo)[0])
    beats = np.asarray(beats)

    def fit_bpm(b):
        idx = np.arange(len(b))
        slope = np.polyfit(idx, b, 1)[0]
        return 60.0 / slope

    if len(beats) >= 8:
        tempo = fit_bpm(beats)
    win_t = []
    for s in np.arange(0, max(dur - 4.99, 0.01), 10.0):
        b = beats[(beats >= s) & (beats < s + 10)]
        if len(b) < 6:
            continue
        win_t.append(round(fit_bpm(b), 1))
    steady = all(same_tempo(w, tempo) for w in win_t) if win_t else True
    # key per 5 s window + seam
    chroma = librosa.feature.chroma_cqt(y=y, sr=sr, hop_length=512)
    mfcc = librosa.feature.mfcc(y=y, sr=sr, hop_length=512, n_mfcc=13)
    fps = sr / 512
    keys, fams, feats = [], [], []
    for s in np.arange(0, dur - 2.5, 5.0):
        a, b = int(s * fps), int(min(s + 5, dur) * fps)
        if b - a < fps * 2.5:
            continue
        k, fam, r = key_of(chroma[:, a:b].sum(axis=1))
        keys.append({"t": round(float(s), 1), "key": k, "fit": round(r, 2)})
        fams.append(fam)
        cm = chroma[:, a:b].mean(axis=1)
        mm = mfcc[1:, a:b].mean(axis=1)
        feats.append(np.concatenate([cm / (np.linalg.norm(cm) + 1e-9) * 3, mm / 20.0]))
    main = max(set(fams), key=fams.count) if fams else 0
    share = fams.count(main) / len(fams) if fams else 1.0
    jumps = [float(np.linalg.norm(feats[i + 1] - feats[i])) for i in range(len(feats) - 1)]
    seam_ratio, seam_at = 0.0, None
    if len(jumps) >= 3:
        med = float(np.median(jumps)) + 1e-6
        j = int(np.argmax(jumps))
        seam_ratio = jumps[j] / med
        seam_at = keys[j + 1]["t"]
    # hit
    hit, rise = None, -99.0
    r = np.array(rms)
    for t in range(max(4, int(dur * 0.2)), len(r) - 2):
        d = r[t:t + 2].mean() - r[t - 4:t].mean()
        if d > rise:
            rise, hit = float(d), t
    mainname = NAMES[main] + " major family"
    out = {
        "file": path, "seconds": round(dur, 2), "bpm": round(tempo, 1), "bpmWindows": win_t,
        "steadyTempo": steady, "mainKey": mainname, "mainShare": round(share, 2), "keys": keys,
        "seamRatio": round(seam_ratio, 2), "seamAt": seam_at, "hit": hit, "hitRiseDb": round(rise, 1),
        "loudness1s": [round(float(v), 1) for v in rms],
    }
    # The ending is where a take most often drifts (2.1 Copilot's take 9 rose a half step, D to Eb, in its
    # last 5 s): the last two windows must be in the main key too.
    out["endInKey"] = bool(len(fams) < 2 or (fams[-1] == main and fams[-2] == main))
    out["gate"] = bool(share >= 0.8 and steady and out["endInKey"])
    if reveal is not None and hit is not None:
        out["hitMinusReveal"] = round(hit - reveal, 2)
    return out


def main():
    args = sys.argv[1:]
    reveal = None
    if args and args[0] == "--reveal":
        reveal = float(args[1])
        args = args[2:]
    rows = []
    for p in args:
        a = analyse(p, reveal)
        rows.append(a)
        print(json.dumps(a))
    rows.sort(key=lambda a: (not a["gate"], abs(a.get("hitMinusReveal", 0) or 0), -a["hitRiseDb"]))
    print("\nrank  gate  bpm   steady keyShare seam  hit  rise  file", file=sys.stderr)
    for i, a in enumerate(rows):
        print(f"{i+1:>4}  {str(a['gate']):5} {a['bpm']:5.1f} {str(a['steadyTempo']):6} {a['mainShare']:.2f}     {a['seamRatio']:4.1f}  {a['hit']}  {a['hitRiseDb']:4.1f}  {a['file'].split('/')[-1]}", file=sys.stderr)


if __name__ == "__main__":
    main()
