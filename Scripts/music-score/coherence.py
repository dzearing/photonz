"""One song from start to finish: whether a take holds together the way the
user hears it (2026-11-29: the epic take they liked holds D minor in 10 of
12 windows at 108 BPM throughout; the trance take they disliked "changes
everything at 45 s in ... totally different song").

    Scripts/music-score/score.sh coherence <file.wav|folder> [...] [--prompts prompts.json] [--json out.json]

Per take, the one song gate (`gate`) a take must pass before it is shipped
or played on the Listen page, then its genre's own bars (`moodFails`;
`ship` is both):

* key (and a change of key, see MOVE_RUN): the take's main key is the key (Krumhansl profiles on CQT chroma, a
  relative major and minor counted as one: same notes) its whole chroma fits
  best, and every 5 s window is scored by how well it fits THAT key. At
  least KEY_FIT_SHARE of the windows must fit it at KEY_FIT or better, and
  the last two windows may not both fit it under END_FIT (endings are where
  takes drift: a half step up under an end card).
  Until 2026-11-30 this asked that 80% of windows READ as the main key, and
  that measured chord movement, not wander: a window on the IV chord reads
  as the IV's key. 40 of 52 cuts of real production cues failed it, about
  as many as our takes; the fit measure fails 5 of 52 real cuts (the bar is
  their 10th percentile), passes the take the user liked (0.67) and fails
  the trance they heard wander (0.11). The window keys are still reported
  (`keys`, `keyShare`).
* tempo: a line fitted through the beats of each 10 s window; no window off
  the take's tempo by more than 3 per cent, half and double time aside.
* seam: the biggest jump of timbre and harmony between neighbouring 5 s
  windows against the median jump. A seam is only a failure when the music
  after it is in another key (a planned section change keeps the key).
* holes: no lone tenth of a second 12 dB under the 2 s round it (no other
  dip within 3 s), the mark of a join: the user, 2026-11-29, heard a take
  "fade out at 29.3 s and a new song pop in at 30.0 s" (0.1 s at -31.5 dB in
  music at -14, where the drop was joined on). Same rule as the shipped
  check, Scripts/music-model/coherence.py `holes`.
* opening and dropouts: no more than 1 s under -40 LUFS (1 s short term) at
  the start, and no second under -40 LUFS between there and the last 2 s.
* stumble: no fill off the beat grid with nothing keeping time under it
  and the drums back on the grid they left (the user, 2026-11-30, an
  extra beat in a trance take at 13 s). Scripts/music-model/coherence.py
  `stumbles`, calibrated on 26 real cues (none trips) and that take.
* mode (--prompts): every genre but tense epic and dark epic is uplifting
  (the user, 2026-11-29: the emotional epic takes came out sad), so its main
  key must read major.
* even (--prompts, a genre with no peak, which is ambient): 3 s short term
  loudness stays within 3 dB of its median after a fade in of at most 2 s,
  no rise of over 2 dB inside any 1 s, and the last third no louder than
  the first.

Ported from the reel lab's ranking tool (queue/audits/2026-11-29-reel-lab-2/
tools/music_rank.py), whose key share ranked the 13 sizzle takes the way the
user heard them where the full score did not.

Libraries (measuring only): numpy (BSD), librosa (ISC), pyloudnorm (MIT).
"""
from __future__ import annotations

import argparse
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "music-model"))
import score  # noqa: E402
import coherence as shipped  # noqa: E402  (Scripts/music-model, numpy only)

# A window fits the main key at KEY_FIT or better; at least KEY_FIT_SHARE of
# them must (the 10th percentile of 52 cuts of 26 real cues, 2026-11-30).
KEY_FIT = 0.5
KEY_FIT_SHARE = 0.25
END_FIT = 0.3
# A change of key: MOVE_RUN windows in a row that one other key fits better
# than the main key by MOVE_MARGIN (none of the 52 real cuts does; a lone
# window on another chord never can).
MOVE_MARGIN = 0.3
MOVE_RUN = 3
TEMPO_OFF = 0.03
SEAM_RATIO = 2.5
# A window whose chroma fits no key well (a riser, a drum fill, a held
# cluster) says nothing about the key and is not counted either way.
UNCLEAR_FIT = 0.35
# A window whose beats stray from a straight line by more than this share of
# a beat has no clear pulse (a sparse intro), so its tempo is not judged.
LOOSE_BEATS = 0.08
SILENT_LUFS = -40.0
# An even take may close on a fade this long, which the evenness bar leaves out.
CLOSING_FADE = 5.0
OPENING_SILENCE = 1.0
# Genres that may sit in a minor key (prompts.json ids); every other genre
# is asked for uplifting music and fails a minor main key.
MAY_BE_MINOR = {"tense-epic", "dark-epic"}


def family(k: int, mode: str) -> int:
    """The relative major's tonic: one number for a key and its relative."""
    return k if mode == "major" else (k + 3) % 12


def family_fit(c: np.ndarray, fam: int) -> float:
    """How well a chroma fits a key family: the better of its major (tonic
    `fam`) and its relative minor."""
    cc = c - c.mean()
    if cc.std() == 0:
        return 0.0
    pm, pn = score.MAJOR - score.MAJOR.mean(), score.MINOR - score.MINOR.mean()
    return max(float(np.corrcoef(cc, np.roll(pm, fam))[0, 1]), float(np.corrcoef(cc, np.roll(pn, (fam + 9) % 12))[0, 1]))


def same_tempo(a: float, b: float) -> bool:
    return any(abs(a * m - b) / b <= TEMPO_OFF for m in (1.0, 2.0, 0.5))


def fit_bpm(beats: np.ndarray) -> float:
    slope = np.polyfit(np.arange(len(beats)), beats, 1)[0]
    return 60.0 / slope


# A tracked beat further than this share of a beat off the window's line is
# the tracker caught on an accent between beats, not the tempo.
STRAY_BEAT = 0.15


def window_bpm(beats: np.ndarray) -> float:
    """A window's tempo from a line through its beats, each placed at the
    nearest sixteenth of the window's typical beat gap from the first, so a
    beat the tracker pulled onto a syncopated sixteenth keeps its place
    (then fitted again without any beat still STRAY_BEAT off the line). A
    plain line through the beats in order tilted when the tracker slipped a
    quarter beat onto sixteenths: every hit of a 89.9 BPM take sat on its
    sixteenth grid, and its last window read 95.2 (emotional epic,
    2026-12-01)."""
    gap = float(np.median(np.diff(beats)))
    idx = np.round((beats - beats[0]) / gap * 4) / 4
    slope, icpt = np.polyfit(idx, beats, 1)
    keep = np.abs(beats - (slope * idx + icpt)) <= STRAY_BEAT * slope
    if keep.sum() >= 6 and not keep.all():
        slope = np.polyfit(idx[keep], beats[keep], 1)[0]
    return 60.0 / slope


def take_tempo(whole: float, windows: list[float]) -> float:
    """The take's tempo: what its clear windows agree on (their median), or
    the line through every beat when no window has a clear pulse."""
    return float(np.median(windows)) if windows else whole


def looseness(beats: np.ndarray) -> float:
    """How far the beats stray from a straight line, in beats."""
    idx = np.arange(len(beats))
    slope, icpt = np.polyfit(idx, beats, 1)
    return float(np.std(beats - (slope * idx + icpt)) / slope)


def analyse(path: str, may_be_minor: bool = True, even: bool = False) -> dict:
    import librosa
    import pyloudnorm as pyln
    y2 = score.load(path)
    mono = librosa.resample(y2.mean(axis=0).astype(np.float32), orig_sr=score.SR, target_sr=22050)
    sr = 22050
    dur = len(mono) / sr
    # Tempo from a straight line through the beats (a median of beat gaps
    # reads in 4 per cent steps at 120 BPM: one hop either way).
    tempo, beats = librosa.beat.beat_track(y=mono, sr=sr, hop_length=128, units="time")
    beats = np.asarray(beats)
    tempo = fit_bpm(beats) if len(beats) >= 8 else float(np.atleast_1d(tempo)[0])
    windows_bpm = []
    for s in np.arange(0, max(dur - 4.99, 0.01), 10.0):
        b = beats[(beats >= s) & (beats < s + 10)]
        if len(b) >= 6 and looseness(b) <= LOOSE_BEATS:
            windows_bpm.append(round(window_bpm(b), 1))
    # The take's tempo is the one its clear windows agree on: a line through
    # every beat leans on the loose ones (a sparse open, a breakdown) and
    # read a steady 119.9 BPM take at 123.8 (tense epic, 2026-12-01), and a
    # 20 s take whose one clear window ran at its asked 118 at 113.6, failing
    # its windows against a tempo nothing in it plays.
    tempo = take_tempo(tempo, windows_bpm)
    off = [w for w in windows_bpm if not same_tempo(w, tempo)]
    # Key per 5 s window, and the seam.
    chroma = librosa.feature.chroma_cqt(y=mono, sr=sr, hop_length=512)
    mfcc = librosa.feature.mfcc(y=mono, sr=sr, hop_length=512, n_mfcc=13)
    fps = sr / 512
    keys, fams, feats = [], [], []
    for s in np.arange(0, dur - 2.5, 5.0):
        a, b = int(s * fps), int(min(s + 5, dur) * fps)
        if b - a < fps * 2.5:
            continue
        k, mode, r = score.key_of(chroma[:, a:b].sum(axis=1))
        keys.append({"t": round(float(s), 1), "key": f"{score.NOTES[k]} {mode}", "fit": round(r, 2)})
        fams.append(family(k, mode) if r >= UNCLEAR_FIT else None)
        cm = chroma[:, a:b].mean(axis=1)
        mm = mfcc[1:, a:b].mean(axis=1)
        feats.append(np.concatenate([cm / (np.linalg.norm(cm) + 1e-9) * 3, mm / 20.0]))
    clear = [f for f in fams if f is not None]
    # The main key: the one the whole take fits best.
    total = chroma.sum(axis=1)
    main = max(range(12), key=lambda f: family_fit(total, f))
    share = clear.count(main) / len(clear) if clear else 1.0
    wins = [chroma[:, int(k["t"] * fps):int(min(k["t"] + 5, dur) * fps)].sum(axis=1) for k in keys]
    fits = [family_fit(w, main) for w in wins]
    for k, f in zip(keys, fits):
        k["mainFit"] = round(f, 2)
    key_fit = sum(f >= KEY_FIT for f in fits) / len(fits) if fits else 1.0
    # The last window may close away from home (a cadence on the dominant);
    # both of the last two far from the main key is a drift (a half step up
    # at the end).
    end_in_key = len(fits) < 2 or max(fits[-2:]) >= END_FIT
    moved_at, run, prev = None, 0, None
    for k, w, fm in zip(keys, wins, fits):
        best = max((f for f in range(12) if f != main), key=lambda f: family_fit(w, f))
        other = best if family_fit(w, best) - fm >= MOVE_MARGIN else None
        run = run + 1 if other is not None and other == prev else (1 if other is not None else 0)
        if run == 1:
            start = k["t"]
        prev = other
        if run >= MOVE_RUN and moved_at is None:
            moved_at = start
    # The main key's mode: the major or the relative minor, whichever the
    # windows that fit the main key (else the whole take) fit better.
    inside = [w for w, f in zip(wins, fits) if f >= KEY_FIT]
    c = sum(inside) if inside else total
    pm, pn = score.MAJOR - score.MAJOR.mean(), score.MINOR - score.MINOR.mean()
    cc = c - c.mean()
    r_major = float(np.corrcoef(cc, np.roll(pm, main))[0, 1])
    r_minor = float(np.corrcoef(cc, np.roll(pn, (main + 9) % 12))[0, 1])
    mode = "major" if r_major >= r_minor else "minor"
    main_name = f"{score.NOTES[main]} major" if mode == "major" else f"{score.NOTES[(main + 9) % 12]} minor"
    jumps = [float(np.linalg.norm(feats[i + 1] - feats[i])) for i in range(len(feats) - 1)]
    seam_ratio, seam_at, seam_keeps_key = 0.0, None, True
    if len(jumps) >= 3:
        j = int(np.argmax(jumps))
        seam_ratio = jumps[j] / (float(np.median(jumps)) + 1e-6)
        seam_at = keys[j + 1]["t"]
        after = fits[j + 1:j + 3]
        seam_keeps_key = not after or sum(f >= KEY_FIT for f in after) * 2 >= len(after)
    seam_breaks = seam_ratio > SEAM_RATIO and not seam_keeps_key
    # Opening silence and dropouts, from 1 s short-term loudness every 0.25 s.
    meter = pyln.Meter(score.SR)
    t1, st1 = score.short_term(meter, y2, window=1.0, hop=0.25)
    quiet = st1 < SILENT_LUFS
    lead = 0
    while lead < len(quiet) and quiet[lead]:
        lead += 1
    opening = lead * 0.25
    body = (t1 > opening + 0.5) & (t1 < dur - 2.0)
    dropout = float((quiet & body).sum() * 0.25)
    out = {
        "file": os.path.basename(path), "seconds": round(dur, 2), "bpm": round(tempo, 1),
        "bpmWindows": windows_bpm, "tempoOff": off, "mainKey": main_name, "mode": mode,
        "keyFit": round(key_fit, 2), "movedAt": moved_at, "keyShare": round(share, 2), "windows": len(clear),
        "endInKey": bool(end_in_key), "keys": keys,
        "seamRatio": round(seam_ratio, 2), "seamAt": seam_at, "seamKeepsKey": bool(seam_keeps_key),
        "openingSilence": round(opening, 2), "dropout": round(dropout, 2),
    }
    fails = []
    if key_fit < KEY_FIT_SHARE:
        fails.append(f"{sum(f >= KEY_FIT for f in fits)} of {len(fits)} windows fit the main key")
    if moved_at is not None:
        fails.append(f"changes key at {moved_at} s")
    if not end_in_key:
        fails.append("ends out of key")
    if off:
        fails.append(f"tempo off in {len(off)} of {len(windows_bpm)} windows")
    if seam_breaks:
        fails.append(f"seam at {seam_at} s into another key")
    if opening > OPENING_SILENCE:
        fails.append(f"opens with {opening:.1f} s of near silence")
    if dropout > 0.5:
        fails.append(f"drops out for {dropout:.1f} s")
    gaps = shipped.holes(y2.mean(axis=0))
    out["holes"] = gaps
    if gaps:
        fails.append("a hole at " + ", ".join(f"{t} s" for t in gaps) + " (a join)")
    # A beat that trips: a fill off the grid with nothing keeping time
    # under it, the drums back on the grid they left (shipped.stumbles, the
    # check Make Music ranks by, read at this take's tempo).
    trips = shipped.stumbles(y2, tempo)
    out["stumbles"] = trips
    if trips:
        fails.append("the beat trips at " + ", ".join(f"{t} s" for t in trips))
    # The genre's own bars, apart from whether it is one song.
    mood = []
    if not may_be_minor and mode == "minor":
        mood.append(f"minor ({main_name}) where the genre is uplifting")
    if even:
        out["even"] = evenness(meter, y2, dur)
        mood += out["even"]["fails"]
    out["fails"] = fails
    out["gate"] = not fails
    out["moodFails"] = mood
    out["ship"] = not fails and not mood
    return out


def evenness(meter, y2: np.ndarray, dur: float) -> dict:
    """The ambient bar: held level, no swell, no crescendo into the end."""
    t3, st3 = score.short_term(meter, y2, window=3.0, hop=0.5)
    live = t3 >= 2.0 + 1.5  # after a fade in of at most 2 s (3 s windows centred)
    # ...and before its closing fade of at most CLOSING_FADE seconds: the
    # level falling from there to the end and never coming back is how a
    # bed ends, not a swell (a 20 s take read "strays 21 dB" from its last
    # 4.5 s alone, 2026-12-01).
    live &= t3 < dur - CLOSING_FADE - 1.5
    s = st3[live] if live.any() else st3
    med = float(np.median(s))
    spread = float(np.max(np.abs(s - med))) if len(s) else 0.0
    # The closing fade may only fall: anything in it above the median counts.
    tail = st3[(t3 >= dur - CLOSING_FADE - 1.5)]
    if len(tail):
        spread = max(spread, float(np.max(tail - med)))
    # A rise over 1 s of the same 3 s short-term loudness, after the fade
    # in: the acceptance's words ("short term loudness (3 s) ... no 1 s rise
    # over 2 dB"). Until 2026-12-01 this read 1 s windows from the first
    # sample, which counted the fade in and a single bell strike as a swell
    # (fixed set ambient: 3.3 dB at 15.25 s on 1 s windows, 1.2 on 3 s).
    rise = float(np.max(s[2:] - s[:-2])) if len(s) > 2 else 0.0
    third = dur / 3
    first = score.window_loudness(t3, st3, 0, third)
    last = score.window_loudness(t3, st3, 2 * third, dur)
    fails = []
    if spread > 3.0:
        fails.append(f"level strays {spread:.1f} dB from its median")
    if rise > 2.0:
        fails.append(f"rises {rise:.1f} dB inside 1 s")
    if last > first + 0.5:
        fails.append(f"last third {last - first:.1f} dB louder than the first")
    return {"spread": round(spread, 1), "riseIn1s": round(rise, 1), "lastOverFirst": round(last - first, 1), "fails": fails}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--prompts", help="a prompts.json: a file named for a prompt id gets its genre's mode and evenness checks")
    ap.add_argument("--json")
    a = ap.parse_args()
    asked = {}
    if a.prompts:
        asked = {p["id"]: p for p in json.load(open(a.prompts))}
    rows = []
    for f in score.files_from(a.files):
        p = asked.get(os.path.basename(f)[:-4])
        r = analyse(f, may_be_minor=p is None or p["id"] in MAY_BE_MINOR, even=bool(p) and p.get("peak") is None)
        rows.append(r)
        mark = "ok  " if r["gate"] else "FAIL"
        mood = "" if not r["moodFails"] else f"  | genre: {'; '.join(r['moodFails'])}"
        print(f"{mark} {r['file']:<34} {r['mainKey']:<9} fit {r['keyFit']:<4} "
              f"{r['bpm']:>6} BPM  seam {r['seamRatio']:>4}" + (f"  {'; '.join(r['fails'])}" if r["fails"] else "") + mood, flush=True)
    passed = sum(1 for r in rows if r["gate"])
    print(f"\n{passed} of {len(rows)} hold together as one song; {sum(1 for r in rows if r['ship'])} also meet their genre's bar")
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
