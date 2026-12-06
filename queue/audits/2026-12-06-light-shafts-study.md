# Which per-pixel light and lens effects launch films use

Task `light-shafts-and-lens-effects-drawn-per-pixel-go`, 2026-12-06.

## What was measured

`Scripts/lens-effects-study.py` (run with the numpy in
`~/Library/Caches/photonz-sizzle-refs/venv`) over every third film of the
cached reference set: 41 films (the sizzle reference cache and the brand
references under `~/Movies/Photonz Sizzle Masters/brand-refs/`), one frame
every 3 seconds at 480 x 270, 990 frames. The films stay private; only the
numbers are here (`2026-12-06-light-shafts-study-numbers.json`, one row per
film, named by its video id).

| Effect | How it was read | What the films show |
| --- | --- | --- |
| Bloom on highlights | round each blown highlight on a darker surround, how much brighter the ring 2 to 4 px out is than the ring 10 to 14 px out, as a share of the highlight's lift | 33 of 41 films have such highlights; in 21 of them a quarter or more of those frames glow past 0.15. Glow across films: median 0.085, p75 0.17, p90 0.23 |
| Colour fringing toward the edge | red against blue split at neutral edges, outer fifth of the frame less the middle | rare: median 0.00 across films, p90 0.002; 8 of 41 films have any frame past 0.02, the strongest at 0.014 median |
| Grain | fine noise in flat mid tones | 1.8 levels median (p10 1.1, p90 2.8): the compression floor, so no film shows grain a viewer would read |
| Light shafts, light through glass, caustics | not machine readable in a compressed frame | not read by eye again this run. The earlier set study (`2026-12-04-set-dressed-with-light-study.md`) read the contact sheets and listed window light and glassware highlights (Copilot, Windows) and no god rays; a count of shafts by eye across all 41 films is still owed |

## Ranked, and the order to build

1. **Bloom on what is brightest** is the effect launch films actually carry
   most: half the films glow round their highlights. It is the next item.
   Its bar, from these numbers: a white piece on a dark set must glow at 0.15
   or more on the same measure (the films' p75), where Photonz today draws a
   sharp edge (about nought).
2. **Light shafts** are rare in the references but the user asked for them by
   name (2026-12-03, "god rays") and for real models with "god rays through
   them". Built first for that reason: this run.
3. **Light through glass, caustics**: present as highlights on glassware; the
   set's Shimmer already covers caustics on surfaces. Refraction through a
   glass layer is the third item.
4. **Colour fringing** and **grain**: barely present (8 of 41 films, and at the
   compression floor). Not worth building ahead of the others; a finish look
   (`a-finish-pass-for-the-whole-edit-one-look-with-g`) can take fringing if
   it wants it.

## The before

* Light Rays backdrop: rays drawn behind everything, so nothing blocks them.
  On the shafts' own bar (the share of the rays a card takes out of the strip
  behind it) it measures **0.00** (`SceneLightShaftsRenderTests`).
* Glow effect: per layer, a bright core and wide bloom on that layer only; it
  does not read the frame's highlights.

## Halation, read on a second pass (same day)

The script gained a halation reading (`Scripts/lens-effects-study.py`): in
the same rings round each blown highlight, how much redder (red less blue)
the near ring is than the far one. Same 41 films, every third second
(`2026-12-06-lens-glow-study-numbers.json`).

* Halation is faint where it appears at all: median across films 0.004,
  p75 0.011, p90 0.031, the strongest film 0.10. 15 of 41 films have a
  quarter or more of their highlight frames past 0.03.
* So the camera's Halation is tuned to read past the films' p90 at 40 (0.08)
  and stay inside their strongest, a warm edge and never an orange outline.
* Bloom, re-read: median 0.085, p75 0.17, unchanged. The camera's Bloom 40
  reads 0.23 on the same measure.
