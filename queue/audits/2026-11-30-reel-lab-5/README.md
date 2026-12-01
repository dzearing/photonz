# Reel lab, batch 5 (2026-11-30): Google, YouTube and Nike

## In one minute

Three new spec ads built one at a time on today's probe (0.26.0, main at 63b69f43d), one per brand, each with music
Photonz generated for that edit. One judge graded each against two of that brand's own films, then graded again
after one round of its fixes. **They are spec ads, not made by or for Google, YouTube or Nike, and they stay on this
Mac**: the Reels page (this Mac only), `~/Movies/Photonz Reels`, and the masters, sheets, scripts and measures in
`~/Movies/Photonz Sizzle Masters/reel-lab-5/<n>/` (the judged first versions in `first-version/`). Nothing in this
folder is a frame of an ad or of a brand's film; the charts beside it are loudness lines only.

| Ad | Story, length, music | Judged | After fixes | Its two brand films | Lines still at 3 |
| --- | --- | --- | --- | --- | --- |
| 5.1 Google Pixel 11 | Ask more of your phone, 30 s, fun, D major 118 | 5.5 | **6** | 8, 7 | transitions |
| 5.2 YouTube | From zero views, 30 s, energetic, G major 128 | 5 | **5** | 8, 7 | motion, type, transitions, sound |
| 5.3 Nike | Let your fire run, 30 s, tense, D minor 120 | 6 | **6.5** | 9, 8 | none (pacing 5) |

Batch average **5.83 of 10** after fixes (5.5 as first judged). Batch 4 was 5.6, batch 3 4.5, batch 2 3.8. The
brands' films sit at 7 to 9, so each ad is now 1.5 to 3 points from its references. Nike, at 6.5, is the best ad the
lab has made.

**Distance from the references, by line.** On the rubric, 5 means indistinguishable from the references, so the
distance is 5 minus the score.

| Line | Batch 4 after fixes | Batch 5 judged | Batch 5 after fixes | Still short of the references by |
| --- | --- | --- | --- | --- |
| Hook | 3.6 | 4.0 | 4.0 | 1.0 |
| Footage | 4.0 | 4.0 | 4.0 | 1.0 |
| Motion | 3.8 | 3.33 | 3.67 | 1.33 |
| Type | 3.8 | 4.0 | 3.67 | 1.33 |
| Transitions | 3.0 | 3.33 | **3.33** | **1.67** |
| Music | 3.8 | 3.33 | 4.0 | 1.0 |
| Sound | 3.2 | 3.0 | 3.67 | 1.33 |
| Pacing | 4.0 | 4.0 | 4.33 | 0.67 |
| Colour | 3.4 | 3.67 | 4.0 | 1.0 |
| Ending | 4.2 | 4.0 | 4.0 | 1.0 |
| Overall /10 | 5.6 | 5.5 | 5.83 | |

**What moved since batch 4**
- **Sound (+0.47).** Every effect is now made the `Scripts/reel-sfx` way: 7 or 8 per ad, each cut from the chosen
  take (its plucks, drum hits, pads and its own hit), no two alike (worst likeness 0.45, 0.79, 0.29), never more
  than one a bar, levelled and limited with the music into one score. The hit is 2.3 to 2.4 dB over the music on
  every reveal. No synthesised click is left.
- **Music (+0.2) and the breath before the hit.** Every take was asked for one key by naming its chords, which batch
  4 never did. Each reveal now comes out of a short clean stop: Google half a beat before 6.1 s and 22.37 s, Nike one
  bar of near silence before 22.0 s, as Nike's own film does. Nothing was turned down or muffled for a stretch.
- **Colour (+0.6) and hook (+0.4).** The brands' own footage is gorgeous to start with (Pixel macros on coral, Nike
  night fog into fire), and every ad has something moving or a word on frame 0.
- **Type.** Each brand has its own open face: Google Sans Flex (Google's own, SIL OFL), Roboto Condensed (YouTube's
  UI face, OFL) and Barlow Condensed (OFL, in the spirit of Nike's condensed headlines), installed on this Mac. No
  brand's name or slogan is set as type; each ad ends on the brand's own lockup cut from its film.
- **Loudness.** All nine exports read -15.4 LUFS integrated.

**What did not move, or got worse**
1. **Transitions, 3.33.** Every cut is still a hard cut on a beat or bar grid
   (`a-push-between-enlarged-or-cropped-clips-slides`). Only Nike's red wash into the lockup is a designed move.
2. **YouTube's type got worse after the fixes (4 to 3).** Starting each line 0.25 s before its cut removed the empty
   frames, but for 0.2 s at four cuts the words now write on over the outgoing shot (3.55, 12.88, 16.40 and 25.07 s).
3. **Nike's faster build repeats three shots three times each** (13.5 to 19 s), and its half-speed lockup ghosts
   the runner from 28.5 to 30 s.
4. **Google**: a magenta shot at 19.3 s spoils the new colour of the magenta reveal; one empty black frame at
   10.70 s.
5. As in batch 4, the best frames are the brands' own footage. What Photonz adds is the cut, the type, the music
   and the effects.

## Music: one song per ad

| Ad | Takes made (single / arranged) | Passing | Chosen take | Key and tempo | Hit against the reveal |
| --- | --- | --- | --- | --- | --- |
| 5.1 Google | 55 (12 / 43) | 11 | 40, arranged to 22.37 s | D major 6 of 6, keyfit 1.0, 118 steady, seam 1.44 | 22.36 on 22.37, +8.1 dB |
| 5.2 YouTube | 99 (33 / 66) | 4 | 85, arranged to 22.5 s | G major 6 of 6, keyfit 1.0, 128 steady, seam 1.11 | 22.51 on 22.5, +7.4 dB after the fixes |
| 5.3 Nike | 108 (18 / 90) | 9 raw | 83, arranged to 22 s | D minor, keyfit 1.0, 120 steady, seam 1.59 | 22.05 on 22.0, out of one bar near silent |

Naming the chords fixed the key: "sunny D major" alone gave F and C major (Google, 13 takes); A and D major wording
gave F# minor nearly every time until "G major, only the bright major chords G, C and D, ends on G" (YouTube);
"D minor, only Dm, Bb, F and C" still gave about half major takes (Nike). The app's arranger pulls kick and bass out
about 15 s into a 22.5 s cue; YouTube's fix lifted the level there, and take A still dips 1.8 dB. Each ad's Listen
round puts its two best takes under the finished picture.

## Sound effects (take A, after the fixes; `measure.py`)

Over = level against the music in its loudest 400 ms (bar: at most +3, at least -12; taps about -5, whooshes -4,
hit +2). Bright = dB above 4 kHz against the music round it (bar: at most +6). Like = the highest likeness to
another effect in the ad (bar: under 0.9). No bar holds more than one effect outside the riser and hit.

| Ad | Effect, second: over / bright / like |
| --- | --- |
| 5.1 Google | glow tap 6.10: -5.0 / -28.7 / 0.45 · book a table tap 8.17: -5.0 / +2.5 / 0.17 · whoosh into the party 11.29: -2.0 / -0.3 / 0.29 · picks tap 13.90: -6.0 / +2.6 / 0.45 · riser 20.06: -1.0 / +3.0 / 0.05 · hit 22.37: +2.3 / -9.8 / 0.14 · whoosh into the lockup 25.94: -2.0 / -4.6 / 0.29 |
| 5.2 YouTube | Create tap 2.15: -5.0 / +2.8 / 0.79 · one view tap 6.53: -5.0 / +2.6 / 0.12 · whoosh 8.85: -3.9 / +2.6 / 0.12 · whoosh 16.28: -3.6 / +1.4 / 0.17 · riser 20.7: +1.6 / +0.9 / 0.01 · hit 22.5: +2.4 / +1.7 / 0.06 · whoosh into the end 24.86: -5.0 / +0.9 / 0.17 · lockup tap 27.2: -6.0 / +2.5 / 0.79 |
| 5.3 Nike | whoosh into the track 0.95: -4.0 / +2.7 / 0.16 · whoosh into day 7.61: -4.0 / +2.6 / 0.29 · splash tap 12.0: -6.1 / -0.8 / 0.09 · riser 19.3: 0.0 / +2.6 / 0.04 · hit 22.0: +2.3 / +0.2 / 0.06 · whoosh into the red 25.03: -4.3 / -2.5 / 0.29 · lockup tap 26.6: -5.0 / +1.4 / 0.09 |

Every effect in every take passes all five checks (not identical, sparse, level, bright, heard). The judge, reading
the exports rather than the stems, hears the whooshes 6.5 to 10.9 dB under the music; Google's were raised to -2.

## Other bars

- **Blink**: worst ratio 0 on every cut of every ad; no one-frame gap or flash at any re-trimmed cut.
- **Type**: capitals 8.4 to 14.3% of the frame (Google), 13 to 19.4% (YouTube), 16 to 18% (Nike); no plates; at
  most two lines in one place. The shipped type bar scripts misread white type on photographs, so Nike's was measured
  with the builder's own `typebar_white.py` (in its masters folder).
- **Brand footage filling the frame**: Google 10 of 13 shots before the end card, YouTube 14 of 22, Nike every shot
  (bodies, feet and the shoe; the shoe itself on 5 of 15).

## Found on the way

- Moving a clip onto another track sometimes moved it only in time, with no error (YouTube builder; the Edge builder
  saw it in batch 4). It did not reproduce on a clean document: filed as
  `find-out-why-moving-a-clip-onto-another-track-so` (p2, the attempt in its notes).
- Gaps folded into the tasks that own them: no gradient fill on a shape and no blend mode or duotone
  (`screen-recordings-sit-on-a-designed-backdrop-no`); set_layer cannot change alignment and add_text's shadow is
  only on or off (`an-agent-can-change-what-it-made-fonts-captions`); speed only in fixed steps and make_music
  making 7 to 9 takes when asked for 6 (`every-reel-feature-photonz-already-has-is-reacha`).
- Left rough, not filed: a reveal cannot start before 0 s, so a first word on frame 0 needs reveal "none"; a text
  added after the first shape shares that shape's track (as add_text says it does).

## Where everything is

- Briefs: `ADS.md` (the three briefs and genres), `BRIEF.md` (the builder brief), `RESEARCH-PROMPT.md` (the research
  brief), `REFS-<brand>.md` (two brand films each, facts and claims to avoid, footage, lockups, the type face, three
  conceits).
- Grades: `grades.json` (one judge, the first pass and a `revised` object per film).
- Measures: `energy.json`, `ref-measures/` (numbers only), `tools/` (energy5.py for the charts, cut.sh for clips).
- Masters, sheets, build scripts and the first versions: `~/Movies/Photonz Sizzle Masters/reel-lab-5/<n>/`. The
  brands' films: `~/Movies/Photonz Sizzle Masters/brand-refs/<brand>/`. Fonts: `~/Library/Fonts`.

## For batch 6 (lessons)

- Name the chords in the first music prompt; it cut the key hunt from 234 to 334 takes to 55 to 108.
- A short clean stop before the hit (half a beat to one bar) lifted music and sound without turning the song down.
- Start a line early only when the outgoing shot can carry it; otherwise put the first word on the cut with no
  reveal.
- A faster build needs new shots, not the same three again: research 16 to 20 clips for a 30 s ad.
- Transitions are the widest gap two batches running: try one designed move per ad (a match cut, a wash, a whip on
  the beat) and keep it if the blink bar passes.
