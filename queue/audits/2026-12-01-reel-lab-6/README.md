# Reel lab, batch 6 (2026-12-01): Spotify, Airbnb and Duolingo, out of our own captures

## In one minute

Three new spec ads, and the first the lab has made **out of its own material**: every second of picture is our
recording of the real product (its web app, captured by us in a background browser tab), Photonz type and
backdrops, and our lockup set from the brand's own logo file. Nothing is cut from any brand film. **They are spec
ads, not made by or for Spotify, Airbnb or Duolingo, and they stay on this Mac**: the Reels page (this Mac only, each
with its References section), `~/Movies/Photonz Reels`, and `~/Movies/Photonz Sizzle Masters/reel-lab-6/<n>/`
(masters, sheets, scripts, measures; the judged first versions in `first-version/`). Nothing in this folder is a frame
of an ad; the charts beside it are loudness lines only.

| Ad | Story, length, music | Judged | After fixes | Its two brand films | Ours / theirs | Lines still at 2 or 3 |
| --- | --- | --- | --- | --- | --- | --- |
| 6.1 Spotify | Tonight: one night through the player's colours, 30 s, dance, G major 124 | 6 | **6.5** | 8, 7 | 100% / 0% | motion |
| 6.2 Airbnb | From one word to a view, 30 s, epic, G major 110 | 4.5 | **5** | 8, 7 | 100% / 0% | motion 2; hook, footage, music, pacing, colour |
| 6.3 Duolingo | The legend of Gato: one lesson as a quest, 30 s, heroic epic, F major 120 | 5 | **6** | 7, 7 | 100% / 0% | motion, transitions, music |

Batch average **5.83 of 10** after fixes (5.17 as first judged), level with batch 5's 5.83, which was 49 to 58% the
brands' own films. **Originality 5 on all three** (batch 5's ads would have failed the gate, 0 of 16 earlier ads
pass it). The brands' films sit at 7 to 8, so each ad is 1 to 3 points from its references.

**Distance from the references, by line** (5 means indistinguishable; the distance is 5 minus the score):

| Line | Batch 5 after fixes | Batch 6 judged | Batch 6 after fixes | Short of the references by |
| --- | --- | --- | --- | --- |
| Hook | 4.0 | 3.33 | 3.67 | 1.33 |
| Footage | 4.0 | 3.0 | 3.67 | 1.33 |
| Motion | 3.67 | 2.33 | **2.67** | **2.33** |
| Type | 3.67 | 3.67 | 4.0 | 1.0 |
| Transitions | 3.33 | 3.67 | **3.67** | 1.33 |
| Music | 4.0 | 3.33 | 3.33 | 1.67 |
| Sound | 3.67 | 3.33 | 4.0 | 1.0 |
| Pacing | 4.33 | 3.67 | 3.67 | 1.33 |
| Colour | 4.0 | 3.67 | 4.0 | 1.0 |
| Ending | 4.0 | 4.0 | 4.0 | 1.0 |
| Originality (new) | fails the gate | 5.0 | 5.0 | 0 |
| Overall /10 | 5.83 | 5.17 | 5.83 | |

**What moved since batch 5**
- **Originality, the whole point.** 100% ours in all three, 0% from the reference films, 0% from any other brand film,
  every line ours, story and beat order our own (`reel-refs.mjs`; each ad's References section on the Reels page).
- **Transitions 3.33 to 3.67.** Every ad has designed moves, not only hard cuts: Spotify a pink sweep (3 s) and a
  cover that flies into its own page (14 s); Airbnb our search pill landing on the real Where field (2 s), Lake Como
  dissolving into Santorini (15 s), a push-through onto the hit and a white wash into the end; Duolingo the title
  rising into Duo's card (2 s), the question card opening into the lesson (8 s), slides on the beat and the campfire
  card shrinking into the lockup.
- **Type 3.67 to 4.0 and sound 3.67 to 4.0.** Each brand's nearest open face, checked weight by weight in the probe;
  no line writes on over the shot before its cut (batch 5's YouTube fault); every whoosh now sits within 2.5 dB of the
  music.
- **Duolingo's colour scored 5**, the first 5 on a finish line in the lab: every product shot a card on Feather
  green or Macaw blue.

**What did not move, or got worse**
1. **Motion, 2.67, the widest gap.** Our captures are still pages: pushes of 100 to 108 are too slow to read, and
   Airbnb's build still holds about 7 s nearly still. The brands' films (and batch 5, which borrowed them) move
   2 to 5 times as much per half second. A push needs about 100 to 115 over 2 s to show.
2. **Footage 4.0 to 3.67.** The lab's best frames used to be the brands' cinematography; ours are UI. Airbnb's first
   ten seconds are white form screens (search, dates, guests), pushed in but still forms; its photo tour keeps
   about 140 px of white page each side.
3. **Music 3.33.** Naming the key with its chords held for dance (Spotify: G major 6 of 6) but not for epic and heroic
   epic arranged to a reveal: Airbnb 53 takes and Duolingo 44, both wandering (folded into
   `music-for-a-product-reel-builds-a-quiet-open-a-r`).
4. **Duolingo's slides** (10, 14, 18 s) first left one frame of bare ground and its 24 s dip one empty frame; fixed
   in one more pass and checked frame by frame (below). Its product is a card at about 70% of the frame on every beat
   after the fixes, never full frame: the product is the hero of every beat, but strictly fills the frame on none.
5. Spotify's last Browse rows still show Netflix and Disney tiles for 0.2 s (25.2 to 25.4 s); its lockup holds 3.4 s
   against the 2 to 3 s rule.

## The originality gate, per ad (`node queue/bin/reel-refs.mjs --measure`)

| Ad | Ours | Reference films | Other brand films | Page | Story own | Order own | Lines own | Gate |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 6.1 Spotify | 100% | 0% | 0% | 0% | yes | yes | 5 of 5 ("8 PM" ... "Still going.") | pass |
| 6.2 Airbnb | 100% | 0% | 0% | 0% | yes | yes | 4 of 4 ("Where to?" ... "Now it's yours.") | pass |
| 6.3 Duolingo | 100% | 0% | 0% | 0% | yes | yes | 9 of 9 ("A hero awakens." ... "Rest well, hero.") | pass |

The look follows the brand partly in all three, as it should (the brand's colours, a small logo on the brand's
ground at the end). The logo (a photo layer of the brand's logo file) is not a clip, so the measure counts its few
cells as ours: page reads 0% where it is about 1 to 2% of the end card.

## How the captures were made

In a background Chrome tab through the agent's Chrome tools, signed out, at a 1920x1080 viewport at 2x: stills at
3840x2160, screencasts of real interactions (typing a search, scrolling shelves, picking dates, answering a lesson)
at about 30 frames a second while the page changes. 19 Spotify, 18 Airbnb, 26 Duolingo keepers. Sign-up nags and
cookie banners hidden; no product content altered; no account; no real person as the hero of a shot.

**A capture bug, caught:** some screencasts record a non 16:9 area (1200x841), and scaling those into 1920x1080
non-uniformly leaves a pixel-shape tag Photonz honours. Photonz drew them correctly at 1540x1080; the Airbnb builder's
first workaround (re-tagging them square) stretched the shots 25% wide (round buttons became ovals). All Airbnb and
Duolingo screencasts were re-made at their true shape (1540x1080, square pixels) and the Airbnb shots rebuilt before
it was posted. Lesson for batch 7: convert with `scale=trunc(iw*sar/2)*2:ih,setsar=1`, never `scale=1920:1080`.

## Type

| Brand | Its own face | Our stand-in (SIL OFL) | Why |
| --- | --- | --- | --- |
| Spotify | Spotify Mix (closed) | Figtree 400/600/800 and a Figtree Black static ("Figtree Heavy") | closest to the player's own headline type of five tried |
| Airbnb | Airbnb Cereal (closed) | DM Sans 400/700 with Medium and SemiBold statics | closest in weight and shape to the films' lines of five tried |
| Duolingo | Feather Bold and DIN Next Rounded (closed) | Fredoka (headlines) and Nunito (UI lines), with Medium, Bold and Black statics | rounded like Feather; Quicksand has its shapes but is too light |

The variable faces drew weights between their named instances as the lower one (DM Sans 500 as 400, Fredoka 700 as
600, Figtree 900 as 800), the same fault batch 5 met in Google Sans Flex. Static instances cut with fontTools under
their own family names draw true. All installed in `~/Library/Fonts`.

## Music: one song per ad

| Ad | Takes | Chosen | Key | Hit against the reveal |
| --- | --- | --- | --- | --- |
| 6.1 Spotify | 36 (12 single / 24 arranged) | t22, arranged to 21.29 s | G major 6 of 6, keyfit 1.0, 124 steady, seam 2.4 | 21.27 on 21.29, +7.9 dB, one beat clean stop |
| 6.2 Airbnb | 53 (17 / 36) | A4-5, arranged to 21.82 s | asked G major (G, C, D): keyShare 0.33, keyfit 0.33, every window on G major chords by the builder's count | 21.79 on 21.82, +7.6 dB, half beat stop |
| 6.3 Duolingo | 44 (14 / 30) | A3-2, arranged to 22.0 s | asked G then F major: keyfit 0.67, 5 of 6 windows major | 22.01 on 22.0, +6.0 dB, one beat stop after the fix |

All nine exports read **-15.0 LUFS** integrated. Each ad's two best takes are on the Listen page under its finished
picture (rounds "Reel lab 6, Spotify / Airbnb / Duolingo"). Nobody listened yet; music is judged from the numbers.

## Sound effects

Made the `Scripts/reel-sfx` way: cut from each chosen take, voiced, levelled and limited with the music into one
score. Every effect in every take passes all five checks (not identical, sparse, level, bright, heard). Take A after
the fixes (`measure.py`; over = dB against the music's loudest 400 ms, bar +3 to -12; bright = dB above 4 kHz against
the music round it, bar at most +6; like = highest likeness to another effect in the ad, bar under 0.9):

| Ad | Effect, second: over / bright / like |
| --- | --- |
| 6.1 Spotify | whoosh into Mood 3.43: +1.0 / -0.1 / 0.11 · 10 PM tap 7.74: -5.0 / -3.8 / 0.29 · cover lands whoosh 14.52: +1.0 / -4.4 / 0.11 · riser to 20.81: -1.0 / +2.8 / 0.04 · hit 21.27: +2.3 / -6.6 / 0.07 · lockup tap 25.6: -2.4 / +2.3 / 0.29 |
| 6.2 Airbnb | pill becomes the field 2.18: +1.0 / +2.7 / 0.05 · end date tap 6.74: -5.0 / +1.1 / 0.51 · over to Santorini 14.73: +1.0 / +2.5 / 0.08 · riser to 21.52: -1.0 / +2.9 / 0.04 · hit 21.79: +2.0 / +0.8 / 0.09 · lockup tap 26.18: -4.4 / +3.6 / 0.51 |
| 6.3 Duolingo | hero's card rises 2.0: 0.0 / -4.7 / 0.14 · lands roll by 5.0: 0.0 / -1.9 / 0.14 · cat right answer tap 8.27: -5.0 / +2.6 / 0.41 · bar turns gold tap 17.8: -5.1 / +3.0 / 0.41 · riser to 21.5: -1.0 / 0.0 / 0.02 · hit 22.01: +1.8 / -2.6 / 0.05 · into the lockup 27.0: 0.0 / +2.5 / 0.14 |

The judge, reading the exports, heard the whooshes 3 to 8 dB under the music on the first versions; after the fixes
every whoosh sits within 2.5 dB of it. Full measures in each ad's `measures.json` in the masters folder.

## Blink and the designed moves (after every fix)

Worst blink ratio per ad (bar 3.0): Spotify 2.64, Airbnb 2.33, Duolingo 2.64. Duolingo's first keyed slides passed
the ratio but left one frame of bare ground at 10, 14 and 18 s and an empty green frame at 24.017 s (the judge's
second pass caught it); a third, gap-only fix overlapped each slide by 15 frames and made 24 s a crossfade. Frame
stepped by the coordinator: no frame mostly bare ground (worst 53 to 67% ground, the same as mid-shot) and no empty
frame. The 24 s crossfade overlaps two cards for about 0.3 s, clean but busy.

## Where everything is

- Briefs: `ADS.md`, `RESEARCH-PROMPT.md`, `BRIEF.md`; references `REFS-spotify.md`, `REFS-airbnb.md`,
  `REFS-duolingo.md` (two brand films each, measured for finish only; our captures; logo; type; three conceits).
- Grades: `grades.json` (one judge, first pass, `revised` per film and each ad's fix list). Loudness charts:
  `../2026-12-01-reel-lab-6-ad-<n>-energy.png`, numbers in `energy.json`. Film measures: `ref-measures/`.
- Masters, scripts, source files: `~/Movies/Photonz Sizzle Masters/reel-lab-6/<n>/`. Captures and logos:
  `~/Movies/Photonz Sizzle Masters/reel-lab-6/captures/<brand>/`. Brand films:
  `~/Movies/Photonz Sizzle Masters/brand-refs/<brand>/`.

## For batch 7 (lessons)

- Motion is now the widest gap: every capture shot needs a camera that reads (100 to 115 over 2 s, or a pan that
  travels a third of the frame), and no stretch of the build over 1 s with motion under 0.3.
- Capture moving things, not only pages: screencasts of the product's own animations (Duolingo's lesson complete and
  chest were its best shots), and capture at 1280x720 at 3x for bigger UI in the frame.
- Card every product shot on the brand's ground (Duolingo's 5 on colour) rather than showing a page full frame.
- Convert screencasts with the true shape (above); trim the first 0.3 s, where a screencast's first frame can start late.
- Check every designed move frame by frame, not only by the blink ratio: a slide can pass the ratio and still leave
  one frame of bare ground.
- For epic and heroic epic, expect the key to wander when arranged to a reveal; try a single pass take cut to the
  reveal, or pick dance or energetic for a brand whose ear matters most.
