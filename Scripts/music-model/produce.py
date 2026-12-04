"""The production chain every generated track passes through before its
master: what a mix engineer and a mastering engineer do to a cue, done the
same way on any music, with settings per kind of music chosen by measuring
production music of that kind (Scripts/music-score/production.py).

Per part (`parts`). The take is split into drums, bass and everything else
(the harmonic and percussive median split shape.py already arranges by):

* the rest is cleaned: generated music's top octave is hiss more than music
  (2026-11-30, 13 takes of the sizzle set read 0.38 to 0.51 in spectral
  flatness above 8 kHz, above every one of 26 production cues), so the flat
  floor under its partials is lowered there and the partials and the drums'
  own top are kept. Where its top falls away in a quiet passage (the epic
  family's dark opens) it is lifted back toward the top it has in the loud
  passages, on that part only, never a filter over the mix;
* drums get snap (a transient shaper: the first few milliseconds of each hit
  raised) and density (parallel compression: a hard compressed copy mixed
  under the dry drums);
* bass is given harmonics (gentle saturation, high passed so the
  fundamental stays clean), so it reads on laptop and phone speakers;
* the rest gets sheen (an exciter: its 2 to 6 kHz driven softly and only
  the overtones above 6 kHz kept) and, where the kind of music wants it,
  space from a short room.

Then the mastering settings for the kind of music (`style`): the tonal
balance of its references, a multiband compressor, saturation for density,
and width per band (`master.master` applies them, with its own low end,
loudness and limiter).

Pure numpy (BSD), like master.py. Nothing here knows a particular song:
a style is a set of measured numbers and amounts, chosen by the request's
own words.
"""
from __future__ import annotations

import math
import re

import numpy as np

import shape

SR = 44_100

# Each kind of music's tonal balance: each band's share of the whole (dB),
# the median of its production references (two library cues, whole and cut
# to 15, 30 and 60 s), Scripts/music-score/production.py refs, 2026-11-30.
CURVES = {
    "ambient": {"sub": -13.5, "bass": -5.2, "lowMid": -5.0, "mid": -14.0, "presence": -29.6, "air": -42.6},
    "dance": {"sub": -5.3, "bass": -4.0, "lowMid": -7.8, "mid": -12.4, "presence": -18.4, "air": -22.1},
    "dark-epic": {"sub": -2.7, "bass": -6.1, "lowMid": -7.2, "mid": -15.8, "presence": -29.4, "air": -34.8},
    "drum-and-bass": {"sub": -7.8, "bass": -3.4, "lowMid": -6.9, "mid": -12.4, "presence": -18.9, "air": -20.9},
    "dubstep": {"sub": -3.6, "bass": -4.4, "lowMid": -7.8, "mid": -14.9, "presence": -20.0, "air": -20.9},
    "electronic": {"sub": -5.8, "bass": -4.2, "lowMid": -7.0, "mid": -10.8, "presence": -18.4, "air": -22.4},
    "emotional-epic": {"sub": -5.5, "bass": -5.1, "lowMid": -5.9, "mid": -9.1, "presence": -21.6, "air": -28.8},
    "energetic": {"sub": -6.3, "bass": -4.1, "lowMid": -7.6, "mid": -10.2, "presence": -15.8, "air": -19.9},
    "epic": {"sub": -4.5, "bass": -3.7, "lowMid": -8.7, "mid": -13.8, "presence": -25.1, "air": -32.8},
    "fun": {"sub": -6.8, "bass": -3.8, "lowMid": -6.3, "mid": -11.7, "presence": -17.1, "air": -18.6},
    "heroic-epic": {"sub": -8.8, "bass": -4.7, "lowMid": -4.5, "mid": -8.4, "presence": -20.2, "air": -29.0},
    "tense-epic": {"sub": -4.7, "bass": -4.2, "lowMid": -7.7, "mid": -11.8, "presence": -22.1, "air": -30.8},
    "trance": {"sub": -8.6, "bass": -2.5, "lowMid": -9.8, "mid": -11.7, "presence": -13.4, "air": -16.7},
    # Anything else: the median of all 26 (master.CURVE).
    "general": {"sub": -5.5, "bass": -4.3, "lowMid": -7.3, "mid": -12.3, "presence": -20.1, "air": -24.8},
}

# What each kind of music's references measure on the other three numbers a
# master is matched on (Scripts/music-score/production.py refs4, 2026-12-02,
# the mean of its two library cues): integrated loudness (LUFS), crest (sample
# peak over the RMS of both channels, dB), punch (the loudest 10 ms of a second
# over that second's mean, dB), the 3 s loudness range at a take's length (the
# median over the cues' 30 and 60 s stretches, LU) and each band's width (side
# against mid, dB; the lows are made mono whatever the references do).
MATCH = {
    "ambient": dict(lufs=-12.6, crest=14.6, micro=4.0, lra30=2.4, lra60=5.7,
                width={"low": -5.7, "lowMid": -4.2, "mid": -3.0, "high": -2.7, "air": -2.4}),
    "dance": dict(lufs=-14.1, crest=14.6, micro=6.8, lra30=2.9, lra60=5.4,
                width={"low": -30.4, "lowMid": -10.9, "mid": -4.1, "high": -5.0, "air": -7.0}),
    "dark-epic": dict(lufs=-12.1, crest=14.2, micro=5.3, lra30=3.8, lra60=6.7,
                width={"low": -7.4, "lowMid": -1.2, "mid": -1.8, "high": -1.6, "air": -0.9}),
    "drum-and-bass": dict(lufs=-13.2, crest=15.2, micro=5.7, lra30=3.0, lra60=3.5,
                width={"low": -18.8, "lowMid": -3.6, "mid": -3.4, "high": -2.4, "air": -6.0}),
    "dubstep": dict(lufs=-12.4, crest=13.9, micro=5.3, lra30=3.5, lra60=4.8,
                width={"low": -18.9, "lowMid": -4.3, "mid": -2.8, "high": -4.2, "air": -8.6}),
    "electronic": dict(lufs=-10.3, crest=12.3, micro=5.2, lra30=1.9, lra60=3.7,
                width={"low": -27.7, "lowMid": -9.3, "mid": -5.7, "high": -5.9, "air": -14.1}),
    "emotional-epic": dict(lufs=-10.4, crest=13.5, micro=4.0, lra30=5.3, lra60=7.9,
                width={"low": -6.2, "lowMid": -1.4, "mid": -2.0, "high": -1.4, "air": -1.4}),
    "energetic": dict(lufs=-10.1, crest=12.4, micro=5.7, lra30=2.6, lra60=4.9,
                width={"low": -22.1, "lowMid": -6.7, "mid": -4.2, "high": -4.8, "air": -3.8}),
    "epic": dict(lufs=-7.9, crest=10.1, micro=4.2, lra30=5.3, lra60=5.2,
                width={"low": -7.5, "lowMid": -2.6, "mid": -2.5, "high": -1.8, "air": -2.0}),
    "fun": dict(lufs=-9.8, crest=12.5, micro=6.3, lra30=3.2, lra60=3.4,
                width={"low": -27.9, "lowMid": -9.6, "mid": -4.9, "high": -5.1, "air": -6.7}),
    "heroic-epic": dict(lufs=-9.8, crest=13.3, micro=4.0, lra30=4.2, lra60=6.7,
                width={"low": -5.6, "lowMid": -1.8, "mid": -1.7, "high": -1.6, "air": -1.4}),
    "tense-epic": dict(lufs=-13.2, crest=14.6, micro=5.0, lra30=5.3, lra60=6.6,
                width={"low": -8.7, "lowMid": -1.1, "mid": -0.8, "high": -0.8, "air": 0.8}),
    "trance": dict(lufs=-12.2, crest=14.4, micro=5.9, lra30=2.9, lra60=4.5,
                width={"low": -21.0, "lowMid": -8.6, "mid": -4.3, "high": -9.3, "air": -13.7}),
    # Anything else: the median of the 13.
    "general": dict(lufs=-12.1, crest=13.9, micro=5.3, lra30=3.2, lra60=5.2,
                width={"low": -18.8, "lowMid": -4.2, "mid": -3.0, "high": -2.7, "air": -3.8}),
}

# How each family of music is finished. clean: most the hiss floor above
# 5 kHz is lowered (dB). snap: most a drum hit's attack is raised (dB).
# punch: the parallel compressed drums' share. drive: bass saturation's
# amount. sheen: the exciter's overtones against the rest's 2 to 6 kHz
# (dB). room: the short room's level against the rest (dB, None for none)
# and its decay (s). brighten: most the rest's top is lifted in a passage
# that has lost it (dB). eq: how far toward the curve (share); settle: how
# far a second EQ after the other stages takes it the rest of the way; most:
# the most the first EQ moves any band (dB), the second half that. squeeze: the multiband compressor's ratio. warmth:
# the mix saturation's share. air: side above 4 kHz (dB).
FAMILY = {
    "club": dict(clean=9.0, snap=3.0, punch=0.30, drive=0.5, sheen=-20.0, room=None, decay=0.0, brighten=0.0,
                 eq=0.9, settle=1.0, most=10.0, squeeze=1.6, warmth=0.25, air=1.5),
    "bass": dict(clean=9.0, snap=4.0, punch=0.40, drive=0.7, sheen=-20.0, room=None, decay=0.0, brighten=0.0,
                 eq=0.9, settle=1.0, most=8.0, squeeze=1.8, warmth=0.30, air=1.0),
    "epic": dict(clean=9.0, snap=2.5, punch=0.35, drive=0.4, sheen=-22.0, room=-22.0, decay=1.2, brighten=6.0,
                 eq=0.9, settle=1.0, most=11.0, squeeze=1.5, warmth=0.20, air=2.0),
    "ambient": dict(clean=6.0, snap=0.0, punch=0.0, drive=0.2, sheen=-24.0, room=-14.0, decay=2.4, brighten=4.0,
                    eq=0.8, settle=0.8, most=8.0, squeeze=1.0, warmth=0.0, air=2.0),
    "general": dict(clean=7.0, snap=2.0, punch=0.25, drive=0.4, sheen=-22.0, room=None, decay=0.0, brighten=3.0,
                    eq=0.7, settle=0.7, most=6.0, squeeze=1.4, warmth=0.15, air=1.0),
}
FAMILY_OF = {"energetic": "club", "dance": "club", "fun": "club", "electronic": "club", "trance": "club",
             "dubstep": "bass", "drum-and-bass": "bass", "epic": "epic", "dark-epic": "epic",
             "tense-epic": "epic", "emotional-epic": "epic", "heroic-epic": "epic", "ambient": "ambient",
             "general": "general"}
# The emotional cue and trance take a little room of their own.
OWN = {"emotional-epic": dict(room=-18.0, decay=1.6), "trance": dict(room=-24.0, decay=1.0)}

# Which kind of music the words ask for: the first rule whose words appear
# wins, the narrower kinds first (the Genre menu's own words name them).
WORDS = [
    ("ambient", r"\bambient\b|\bspa\b|\bmeditat"),
    ("drum-and-bass", r"drum (and|&|n) bass|\bdnb\b|\bjungle\b"),
    ("dubstep", r"\bdubstep\b|\bwobble\b|\bbrostep\b"),
    ("trance", r"\btrance\b"),
    ("dark-epic", r"\bdark\b.*\b(epic|trailer|cinematic)\b|\b(epic|trailer)\b.*\bdark\b"),
    ("tense-epic", r"\b(tense|anticipation|suspense)\b"),
    ("emotional-epic", r"\bemotional\b|\bheartfelt\b"),
    ("heroic-epic", r"\b(heroic|triumphant)\b"),
    ("epic", r"\bepic\b|\btrailer\b|\bcinematic\b|\borchestra"),
    ("dance", r"\bdance\b|\bhouse\b|\bedm\b|\bdisco\b"),
    ("fun", r"\bfun\b|\bplayful\b|\bquirky\b"),
    ("energetic", r"\benergetic\b|\bupbeat\b|\bdriving\b"),
    ("electronic", r"\belectronic\b|\bsynth"),
]


# The Genre menu in depth (the user, 2026-12-03: "piano abstract, quiet low
# tones, soft wind and relaxing beach sounds"): every entry of the app's
# catalog (MusicGenre.catalog), with its words, its kind (music, a bed with
# no beat to keep, or a soundscape with no music at all) and the mastering
# numbers its own reference cues measure (Scripts/music-score/depth.py refs).
STYLES_FILE = __import__("os").path.join(__import__("os").path.dirname(__import__("os").path.abspath(__file__)),
                                         "styles.json")


def _load_styles() -> dict:
    import json
    import os
    if not os.path.exists(STYLES_FILE):
        return {"styles": {}}
    with open(STYLES_FILE) as f:
        return json.load(f)


_STYLES_DOC = _load_styles()
STYLES: dict = _STYLES_DOC.get("styles", {})

# Each entry's own numbers; one with too few references to measure takes the
# mean of its family's, else (quiet) the calm target, else the general one.
# The sizzle set keeps the numbers above.
if "calm" in _STYLES_DOC:
    CURVES["calm"] = _STYLES_DOC["calm"]["curve"]
    MATCH["calm"] = _STYLES_DOC["calm"]["match"]


def _family_mean(family: str, key: str):
    mine = [s[key] for s in STYLES.values() if s.get("family") == family and key in s]
    if not mine:
        return None
    if key == "curve":
        return {b: round(float(np.mean([m[b] for m in mine])), 1) for b in mine[0]}
    out = {k: round(float(np.mean([m[k] for m in mine])), 1) for k in mine[0] if k != "width"}
    out["width"] = {b: round(float(np.mean([m["width"][b] for m in mine])), 1) for b in mine[0]["width"]}
    return out


for _sid, _s in STYLES.items():
    _quiet = "calm" if _s.get("energy") == "low" and "calm" in MATCH else "general"
    if _sid not in CURVES:
        CURVES[_sid] = _s.get("curve") or _family_mean(_s.get("family", ""), "curve") or CURVES[_quiet]
    if _sid not in MATCH:
        MATCH[_sid] = _s.get("match") or _family_mean(_s.get("family", ""), "match") or MATCH[_quiet]
    if _sid not in FAMILY_OF:
        FAMILY_OF[_sid] = "ambient" if _s.get("energy") == "low" else "general"

WORDS_SIZZLE = {name for name, _ in WORDS}

# Words of a person's own: the narrow entries before the sizzle set's rules
# (a soundscape only when the words name no music: "relaxing beach sounds
# with soft piano" is piano, "an epic trailer for a city launch" is epic),
# the broad ones after.
SOUNDSCAPE_WORDS = [
    ("room-tone", r"\broom tone\b"),
    ("wind", r"\bwind\b|\bbreeze\b|\bgusts?\b"),
    ("beach", r"\bbeach\b|\bwaves?\b|\bsurf\b|\bocean\b|\bseaside\b|\bshore\b"),
    ("rain", r"\brain(fall|drops?|y|ing)?\b|\bdrizzle\b"),
    ("stream", r"\bstream\b|\briver\b|\bbrook\b|\bcreek\b|\bwaterfall\b"),
    ("night", r"\bcrickets?\b|\binsects?\b|\bnight sounds?\b"),
    ("forest", r"\bforest\b|\bbirds?\b|\bbirdsong\b|\bwoods\b"),
    ("city", r"\bcity\b|\btraffic\b|\bstreet\b|\burban\b"),
    ("cafe", r"\bcaf[eé]\b|\bcoffee shop\b|\brestaurant\b"),
]
NAMES_MUSIC = (r"\b(piano|guitar|ukulele|synths?|drums?|beats?|strings|bass|music|song|melod\w*|chords?|epic|trailer|"
               r"edm|pop|rock|jazz|hip hop|lo.?fi|instrumental|orchestra\w*|ambient|pads?|drones?|bpm|dance|house|"
               r"trance|dubstep|cello|violin|harp)\b")
DEPTH_FIRST = [
    ("abstract-piano", r"\babstract\b.*\bpiano\b|\bpiano\b.*\babstract\b"),
    ("felt-piano", r"\bfelt piano\b"),
    ("neo-classical-piano", r"\bneo.?classical\b"),
    ("piano-and-strings", r"\bpiano (and|&|with) (a )?(soft )?strings\b"),
    ("dark-ambient", r"\bdark ambient\b"),
    ("space-ambient", r"\b(space|cosmic)\b.*\bambient\b|\bambient\b.*\b(space|cosmic)\b"),
    ("low-drones", r"\bdrones?\b|\blow tones?\b|\blow hum\b"),
    ("warm-pads", r"\bwarm (synth )?pads\b|\bpad bed\b"),
    ("lofi", r"\blo.?fi\b"),
    ("chillhop", r"\bchill ?hop\b|\bjazzy hip hop\b"),
    ("chillwave", r"\bchillwave\b|\bsynthwave\b|\bretro ?wave\b"),
    ("downtempo", r"\bdowntempo\b|\btrip.?hop\b"),
    ("indie-folk", r"\bfolk\b"),
    ("ukulele", r"\bukulele\b"),
    ("solo-guitar", r"\bfingerstyle\b|\bsolo guitar\b|\bclassical guitar\b"),
    ("documentary", r"\bdocumentary\b"),
    ("tension-underscore", r"\btension underscore\b|\bsuspense\w* underscore\b|\bsubtle tension\b"),
    ("underscore", r"\bunderscore\b"),
    ("emotional-strings", r"\bstring (ensemble|quartet)\b|\bemotional strings\b|\bcellos?\b"),
    ("wonder", r"\bwonder\b|\bmagical\b|\bwhimsical\b|\bcelesta\b"),
    ("tech", r"\bminimal tech\b|\btech minimal\b|\bsoftware demo\b"),
    ("motivational", r"\bmotivational\b|\bpop rock\b"),
    ("corporate", r"\bcorporate\b"),
    ("inspiring", r"\binspiring\b|\binspirational\b"),
]
DEPTH_AFTER = [
    ("acoustic", r"\bacoustic\b|\bguitar\b"),
    ("minimal-piano", r"\bpiano\b"),
    ("emotional-strings", r"\bstrings\b"),
]
CALM_WORDS = (r"\b(calm|quiet|soft|gentle|relax\w*|peaceful|soothing|subtle|minimal|sleep\w*|meditat\w*|serene|"
              r"tranquil|still)\b")


def style_of(words: str) -> str:
    """The kind of music (or sound) the words ask for: a catalog entry's own
    words word for word, else the first rule that names one, else calm for
    quiet words, else general."""
    exact = (words or "").strip()
    for sid, s in STYLES.items():
        if s.get("words") == exact:
            return sid
    w = exact.lower()
    # "no music, no instruments" says what it is not.
    music = re.search(NAMES_MUSIC, re.sub(r"\bno \w+", " ", w))
    if not music:
        for name, rule in SOUNDSCAPE_WORDS:
            if re.search(rule, w):
                return name
    for rules in (DEPTH_FIRST, WORDS, DEPTH_AFTER):
        for name, rule in rules:
            if re.search(rule, w):
                return name
    return "calm" if re.search(CALM_WORDS, w) else "general"


def kind_of(words: str) -> str:
    """music, bed (held music with no beat to keep) or soundscape (no music)."""
    return STYLES.get(style_of(words), {}).get("kind", "music")


def target(style: str) -> dict:
    """The four numbers a master of `style` is matched on."""
    return MATCH.get(style, MATCH["general"])


def settings(style: str) -> dict:
    s = dict(FAMILY[FAMILY_OF.get(style, "general")])
    s.update(OWN.get(style, {}))
    s["curve"] = CURVES.get(style, CURVES["general"])
    return s


# ---------------------------------------------------------------- small tools

def master_fast_len(n: int) -> int:
    import master
    return master.fast_len(n)


def _fft_filter(x: np.ndarray, mag_of) -> np.ndarray:
    """Zero phase filter along the last axis; `mag_of(freqs)` gives the gain."""
    n = x.shape[-1]
    nfft = master_fast_len(n + SR)
    f = np.fft.rfftfreq(nfft, 1.0 / SR)
    pad = SR // 2
    xp = np.pad(x, [(0, 0)] * (x.ndim - 1) + [(pad, nfft - n - pad)])
    out = np.fft.irfft(np.fft.rfft(xp, axis=-1) * mag_of(f), n=nfft, axis=-1)
    return out[..., pad:pad + n]


def _fft_split(x: np.ndarray, mags: list) -> list[np.ndarray]:
    """`_fft_filter` for several gains at once, sharing one forward FFT."""
    n = x.shape[-1]
    nfft = master_fast_len(n + SR)
    f = np.fft.rfftfreq(nfft, 1.0 / SR)
    pad = SR // 2
    X = np.fft.rfft(np.pad(x, [(0, 0)] * (x.ndim - 1) + [(pad, nfft - n - pad)]), axis=-1)
    return [np.fft.irfft(X * m(f), n=nfft, axis=-1)[..., pad:pad + n] for m in mags]


def _hp(f: np.ndarray, fc: float, order: int = 4) -> np.ndarray:
    return 1.0 / np.sqrt(1.0 + (fc / np.maximum(f, 1e-3)) ** (2 * order))


def _lp(f: np.ndarray, fc: float, order: int = 4) -> np.ndarray:
    return 1.0 / np.sqrt(1.0 + (f / fc) ** (2 * order))


def _block_power(x: np.ndarray, block: int) -> np.ndarray:
    nb = int(math.ceil(len(x) / block))
    p = np.pad(x, (0, nb * block - len(x)))
    return (p.reshape(nb, block) ** 2).mean(axis=1)


def _follow(p: np.ndarray, attack: float, release: float, block_s: float) -> np.ndarray:
    a, r = math.exp(-block_s / attack), math.exp(-block_s / release)
    out = np.empty_like(p)
    g = float(p[0]) if len(p) else 0.0
    for i, v in enumerate(p.tolist()):
        g = a * g + (1 - a) * v if v > g else r * g + (1 - r) * v
        out[i] = g
    return out


def _per_sample(gain: np.ndarray, block: int, n: int) -> np.ndarray:
    centres = (np.arange(len(gain)) + 0.5) * block
    return np.interp(np.arange(n), centres, gain)


def _smooth(a: np.ndarray, width: int, axis: int) -> np.ndarray:
    """A moving mean of `width` along `axis`, edges held."""
    half = width // 2
    pad = [(0, 0)] * a.ndim
    pad[axis] = (half + 1, half)
    c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis)
    n = a.shape[axis]
    hi = np.take(c, np.arange(width, width + n), axis=axis)
    lo = np.take(c, np.arange(0, n), axis=axis)
    return (hi - lo) / width


def _rms(x: np.ndarray) -> float:
    return math.sqrt(float(np.mean(x ** 2))) if x.size else 0.0


# ---------------------------------------------------------------- the parts

def snap(drums: np.ndarray, most_db: float) -> np.ndarray:
    """A transient shaper: where a fast envelope runs over a slow one (a
    hit's first milliseconds) the drums are raised, by at most `most_db`."""
    if most_db <= 0:
        return drums
    block = 32
    p = _block_power(drums.mean(axis=0), block) + 1e-12
    bs = block / SR
    fast = _follow(p, 0.0007, 0.03, bs)
    slow = _follow(p, 0.025, 0.12, bs)
    over = 10 * np.log10(fast / slow)
    gain_db = most_db * np.clip(over / 6.0, 0.0, 1.0)
    return drums * (10 ** (_per_sample(gain_db, block, drums.shape[1]) / 20))[None, :]


def parallel(drums: np.ndarray, share: float) -> np.ndarray:
    """New York compression: a copy squeezed 6:1, fast, mixed under the dry
    drums at `share`, then back to the drums' own level."""
    if share <= 0:
        return drums
    block = 64
    p = _block_power(drums.mean(axis=0), block) + 1e-12
    env = 10 * np.log10(_follow(p, 0.003, 0.08, block / SR))
    thr = float(np.percentile(env, 60))
    gr = np.maximum(0.0, env - thr) * (1 - 1 / 6.0)
    wet = drums * (10 ** (-_per_sample(gr, block, drums.shape[1]) / 20))[None, :]
    wet *= _rms(drums) / max(_rms(wet), 1e-9)
    out = drums + share * wet
    return out * (_rms(drums) / max(_rms(out), 1e-9))


def harmonics(bass: np.ndarray, drive: float) -> np.ndarray:
    """Overtones for a mono bass line (soft saturation, high passed at
    150 Hz so its own fundamental is untouched), mixed about 10 dB under it at
    full `drive`."""
    if drive <= 0 or _rms(bass) < 1e-6:
        return bass
    peak = float(np.percentile(np.abs(bass), 99.5)) or 1e-6
    k = 2.5
    x = bass / peak
    # A little asymmetry gives the even overtone (an octave up) too.
    sat = (np.tanh(k * (x + 0.15)) - math.tanh(k * 0.15)) / k
    over = _fft_filter(sat[None, :], lambda f: _hp(f, 150.0) * _lp(f, 2500.0, 2))[0] * peak
    over *= _rms(bass) / max(_rms(over), 1e-9) * 10 ** (-10.0 / 20) * drive
    return bass + over


def sheen(rest: np.ndarray, level_db: float) -> np.ndarray:
    """An exciter: the rest's 2 to 6 kHz driven softly; only the overtones
    above 6 kHz are kept, `level_db` under that band."""
    band = _fft_filter(rest, lambda f: _hp(f, 2000.0, 2) * _lp(f, 6000.0, 2))
    r = _rms(band)
    if r < 1e-6:
        return rest
    k = 3.0
    sat = np.tanh(k * band / (4 * r)) * (4 * r) / k
    over = _fft_filter(sat, lambda f: _hp(f, 6500.0, 4) * _lp(f, 16000.0, 2))
    over *= r / max(_rms(over), 1e-9) * 10 ** (level_db / 20)
    return rest + over


def room(rest: np.ndarray, level_db: float | None, decay: float, seed: int = 7) -> np.ndarray:
    """A short room: decorrelated noise decaying by 60 dB over `decay`, 20 ms
    late, its lows and highest highs taken off so it never muddies."""
    if level_db is None or decay <= 0:
        return rest
    rng = np.random.default_rng(seed)
    m = int(decay * SR)
    t = np.arange(m) / SR
    env = np.exp(-6.9 * t / decay)
    ir = rng.standard_normal((2, m)) * env[None, :]
    ir = np.pad(ir, ((0, 0), (int(0.02 * SR), 0)))
    n = rest.shape[1]
    nfft = master_fast_len(n + ir.shape[1])
    f = np.fft.rfftfreq(nfft, 1.0 / SR)
    shape_ = _hp(f, 300.0, 2) * _lp(f, 7000.0, 2)
    wet = np.fft.irfft(np.fft.rfft(rest, nfft, axis=1) * np.fft.rfft(ir, nfft, axis=1) * shape_[None, :],
                       n=nfft, axis=1)[:, :n]
    wet *= _rms(rest) / max(_rms(wet), 1e-9) * 10 ** (level_db / 20)
    return rest + wet


def clean_gain(f: np.ndarray, M: np.ndarray, s: dict, loud: np.ndarray) -> tuple[np.ndarray, float]:
    """The spectral gain that lowers the hiss floor above 5 kHz, for every
    part: generated music's top is about half drums and half the rest by the
    median split, and both halves are hiss-flat (2026-11-30), so it is
    cleaned whole. A frame where the top jumps over the frames round it (a
    hat or a snare landing) keeps its top, so hits stay crisp. `M` is the mid
    magnitude (frames x bins). Answers the gain and how much the top's loud
    frames lost (dB)."""
    G = np.ones_like(M)
    hi = f >= 4000.0
    R = M
    if s["clean"] > 0 and hi.any():
        # The floor: the 30th percentile inside each third of an octave, per
        # frame, joined across the bins.
        edges = 4000.0 * 2 ** (np.arange(0, 20) / 3)
        edges = edges[edges < SR / 2]
        centres, floors = [], []
        for lo, up in zip(edges[:-1], edges[1:]):
            m = (f >= lo) & (f < up)
            if m.sum() < 4:
                continue
            centres.append(math.sqrt(lo * up))
            floors.append(np.percentile(R[:, m], 30, axis=1))
        if floors:
            F = np.stack(floors, axis=1)
            # Joined across the bins on a log axis (linear between centres).
            lf = np.log(f[hi])
            lc = np.log(np.array(centres))
            j = np.clip(np.searchsorted(lc, lf) - 1, 0, len(lc) - 2)
            w = np.clip((lf - lc[j]) / (lc[j + 1] - lc[j]), 0.0, 1.0) if len(lc) > 1 else np.zeros(len(lf))
            fl = (F[:, j] * (1 - w)[None, :] + F[:, np.minimum(j + 1, len(lc) - 1)] * w[None, :]).astype(np.float32)
            gmin = 10 ** (-s["clean"] / 20)
            g = 1.0 - (1.5 * fl / np.maximum(R[:, hi], 1e-9)) ** 2
            g = np.clip(g, gmin, 1.0)
            # Smoothed over three frames and five bins, so it never warbles.
            g = _smooth(_smooth(g, 3, 0), 5, 1)
            # A hit: the top's energy over twice its median over the
            # nine frames round it (about a tenth of a second).
            e = (R[:, hi] ** 2).sum(axis=1)
            med = np.median(np.lib.stride_tricks.sliding_window_view(np.pad(e, 4, mode="edge"), 9), axis=1)
            hit = np.clip((e / np.maximum(med, 1e-12) - 2.0) / 2.0, 0.0, 1.0)
            hit = np.maximum(hit, np.r_[0.0, hit[:-1]])  # and the frame after it
            # (Most of the way: a hat is noise too, and keeps a little cleaning.)
            g = g + (1.0 - g) * 0.8 * hit[:, None]
            ramp = np.clip((f[hi] - 4000.0) / 2000.0, 0.0, 1.0)[None, :]
            G[:, hi] = 1.0 - ramp * (1.0 - g)
    before = float((R[loud][:, hi] ** 2).sum())
    after = float(((R * G)[loud][:, hi] ** 2).sum())
    return G.astype(np.float32), round(10 * math.log10(max(after, 1e-20) / max(before, 1e-20)), 1)


def brighten_gain(f: np.ndarray, R: np.ndarray, s: dict, loud: np.ndarray) -> tuple[np.ndarray, dict]:
    """The rest's top lifted where a passage has lost it (the epic family's
    dark opens: strings and pads with almost nothing over 4 kHz while the
    hits have plenty), toward six tenths of the top it has in the loud
    passages, by at most s["brighten"] dB, smoothed over a second. `R` is
    the rest's magnitude (frames x bins)."""
    G = np.ones_like(R)
    did = {"brightenedS": 0.0, "brightenMostDb": 0.0}
    if s["brighten"] > 0:
        top = f >= 4000.0
        Rg = R
        e_top = (Rg[:, top] ** 2).sum(axis=1)
        e_all = (Rg ** 2).sum(axis=1) + 1e-12
        # A second's worth of frames.
        w = max(1, int(round(SR / shape.HOP)))
        kern = np.ones(w) / w
        share = np.convolve(e_top, kern, mode="same") / np.convolve(e_all, kern, mode="same")
        ref = float(np.median(share[loud])) if loud.any() else float(np.median(share))
        want = 0.6 * ref
        lift = np.where(share < want, 10 * np.log10(want / np.maximum(share, 1e-9)), 0.0)
        lift = np.clip(lift, 0.0, s["brighten"])
        lift[(e_all < np.percentile(e_all, 95) * 1e-4)] = 0.0  # silence stays silent
        lift = np.convolve(np.pad(lift, w // 2, mode="edge"), kern, mode="same")[w // 2:w // 2 + len(lift)]
        shelf = np.clip((np.log2(np.maximum(f, 1.0)) - np.log2(1500.0)) / (np.log2(3500.0) - np.log2(1500.0)), 0, 1)
        G *= 10 ** (lift[:, None] * shelf[None, :] / 20)
        did["brightenedS"] = round(float((lift > 1.0).sum() * shape.HOP / SR), 1)
        did["brightenMostDb"] = round(float(lift.max()), 1)
    return G.astype(np.float32), did


POOL_FROM = 2000.0
POOL = 4


def percussive_mask(mid: np.ndarray, f: np.ndarray) -> np.ndarray:
    """shape.percussive_mask, with the bins above 2 kHz pooled in fours
    first (a hit is still a click across frequency at 86 Hz a bin), which
    makes it about three times quicker. Same shape as `mid`."""
    cut = int(np.searchsorted(f, POOL_FROM))
    top = mid[:, cut:]
    m = (top.shape[1] // POOL) * POOL
    pooled = np.concatenate([mid[:, :cut], top[:, :m].reshape(len(mid), -1, POOL).mean(axis=2), top[:, m:]], axis=1)
    pm = shape.percussive_mask(pooled)
    return np.concatenate([pm[:, :cut], np.repeat(pm[:, cut:cut + m // POOL], POOL, axis=1),
                           pm[:, cut + m // POOL:]], axis=1)


def parts(x: np.ndarray, style: str) -> tuple[np.ndarray, dict]:
    """`x` (2, samples) float64 through the part chain of `style`; answers
    the same shape and what was done."""
    s = settings(style)
    n = x.shape[1]
    specs = [shape._stft(c) for c in x]
    mid = np.abs((specs[0] + specs[1]) / 2)
    f = np.fft.rfftfreq(shape.N_FFT, 1.0 / SR).astype(np.float32)
    pm = percussive_mask(mid, f)
    times = np.arange(len(mid)) * shape.HOP / SR
    energy = (mid ** 2).sum(axis=1)
    loud = energy >= np.percentile(energy, 70)
    # The bass is the sustained sound under about 150 Hz; the kick stays
    # with the drums.
    low = np.clip((np.log(180.0) - np.log(np.maximum(f, 1.0))) / (np.log(180.0) - np.log(110.0)), 0, 1)[None, :]
    rest_share = (1 - pm) * (1 - low)
    C, cleaned = clean_gain(f, mid, s, loud)
    B, did = brighten_gain(f, mid * rest_share * C, s, loud)
    did["cleanDb"] = cleaned
    drums = np.stack([shape._istft(S * pm * C, n) for S in specs])
    bass = np.stack([shape._istft(S * (1 - pm) * low, n) for S in specs]).mean(axis=0)
    rest = np.stack([shape._istft(S * rest_share * C * B, n) for S in specs])
    drums = parallel(snap(drums, s["snap"]), s["punch"])
    bass = harmonics(bass, s["drive"])
    rest = room(sheen(rest, s["sheen"]), s["room"], s["decay"])
    out = drums + rest + bass[None, :]
    did.update(style=style)
    return out, did


# ---------------------------------------------------------------- mastering helpers

def multiband(x: np.ndarray, ratio: float) -> np.ndarray:
    """Three bands (under 150 Hz, to 4 kHz, over it), each squeezed at
    `ratio` over its own loudest few per cent, slow enough that drums keep
    their snap: a level that holds without a band jumping out."""
    if ratio <= 1.0:
        return x
    lowb, highb = _fft_split(x, [lambda f: _lp(f, 150.0, 2), lambda f: _hp(f, 4000.0, 2)])
    midb = x - lowb - highb
    out = np.zeros_like(x)
    block = 441
    for b, att, rel in ((lowb, 0.03, 0.25), (midb, 0.02, 0.2), (highb, 0.005, 0.1)):
        p = _block_power(b.mean(axis=0), block) + 1e-12
        env = 10 * np.log10(_follow(p, att, rel, block / SR))
        thr = float(np.percentile(env, 92))
        gr = np.maximum(0.0, env - thr) * (1 - 1 / ratio)
        out += b * (10 ** (-_per_sample(gr, block, x.shape[1]) / 20))[None, :]
    return out


def warmth(x: np.ndarray, share: float) -> np.ndarray:
    """Gentle saturation for density: a soft clipped copy (its loud peaks
    rounded, about 2 dB) mixed in at `share`, level kept."""
    if share <= 0:
        return x
    r = _rms(x)
    if r < 1e-6:
        return x
    top = 4 * r
    sat = np.tanh(x / top) * top
    out = (1 - share) * x + share * sat
    return out * (r / max(_rms(out), 1e-9))


def widths(x: np.ndarray, air_db: float) -> np.ndarray:
    """Side above 4 kHz raised by `air_db` (the lows are made mono by the
    master's low end)."""
    if air_db == 0:
        return x
    mid, side = (x[0] + x[1]) / 2, (x[0] - x[1]) / 2
    top = _fft_filter(side[None, :], lambda f: _hp(f, 4000.0, 2))[0]
    side = side + top * (10 ** (air_db / 20) - 1)
    return np.stack([mid + side, mid - side])
