# Sizzle reel skill: held-out eval, 2026-12-03

Task `a-sizzle-reel-skill-how-an-agent-plans-paces-and`. The recipe is the section
"A sizzle reel: the brief, the storyboard, the build, the review" in
`plugin/skills/photonz/SKILL.md` (commits a9c2b386f, 3604531d0 and the one carrying this folder).

## How it was run

* Six briefs on six products the skill was never written against, at 15, 30 and 60 s with
  six kinds of music, plus the Photonz brief made a second time to test that a remake differs
  (`BRIEFS.md`). Captures were ours: Photonz window captures from earlier audits, our own
  web captures of Airbnb, Spotify and Duolingo (reel lab 6), and Excalidraw and Squoosh
  captured headless for this eval.
* Each reel was made by a fresh agent given only the skill and `BUILDER.md` (how to reach the
  probe, where to write), driving Photonz Probe (main 634fe9f0f) through its agent tools.
  Wave 1 (reels 1, 2, 3) ran on the first version of the recipe; three of its lessons were
  written into the skill before wave 2 (reels 4, 5, 6, 1b). Wave 1 is therefore a slightly
  older recipe; say so when comparing.
* A judge agent that knew nothing about the briefs or the skill scored the seven exports
  blind (letters, `judge-key.json`) against the measured board
  (`docs/design/sizzle-reel-guidance.md`), the nine ingredients of
  `queue/audits/2026-12-01-product-shots-study.md` and reference contact sheets, with
  `watch_video` measures and its own loudness readings.
* Variety was measured by `node queue/bin/reel-variety.mjs <dirs>` from the storyboards and exports.

## Scores (0 to 5; the skill's bar is no line under 3 and an average of 3.5)

| Reel | Product, length | Builder first | Builder final | Judge (blind) |
|---|---|---|---|---|
| 1 | Photonz, 60 s | 2.09 | 2.18 | 2.08 |
| 1b | Photonz again, 60 s | 2.36 | 3.32 | 2.77 |
| 2 | Airbnb, 15 s | 2.45 | 3.36 | 2.85 |
| 3 | Excalidraw, 30 s | 2.64 | 3.18 | 2.81 |
| 4 | Spotify, 30 s | 1.82 | 2.27 | 1.85 |
| 5 | Squoosh, 15 s | 2.09 | 2.82 | 2.85 |
| 6 | Duolingo, 60 s | 2.09 | 2.82 | 2.31 |

No reel reaches the bar. Every builder's review raised its own score after one rework
(mean 2.22 to 2.85). The judge's lowest lines across all seven: Light (mean 1.7),
Materials (1.6), Props and set (2.1), Depth of field (2.1). Its highest: Pacing (3.1),
Sound (3.1), Type (3.0). The judge's per-line table is `judge-scores.json`.

## Not cookie cutter (the bar: no two reels share more than half their handovers in order)

| | Most alike pair | Bar | Met |
|---|---|---|---|
| Designed handovers in order | 0.80 (2 and 4; 5 and 1b) | 0.5 | no, 6 of 21 pairs over |
| Opening frames (tone) | 0.12 | 0.9 | yes |
| End cards (tone) | 0.33 | 0.9 | yes |
| Remake against the first take (1 and 1b) | handovers 0.33, opening 0.12, end card 0.10 | | yes by measure |

The measure under-reads what a viewer sees. By eye the judge found all seven end on the same
layout (a centred wordmark, one line under it), all seven colour one word of a headline,
four put the same glossy sphere or capsule on the set, three open on a cursor typing into a
field, and 1b tells the same Photonz features in the same order as 1 under a new idea. Most
of that came from the recipe itself (its props line, its end card rule, "Type that hits"),
so the skill now says to treat each device as a once-in-a-while choice, build props from the
product's own shapes, grow the end card out of the last beat, and change the order and the
hero on a remake. The repeated handover order is named in the skill as "the habit to break".

## What held the reels down (tool gaps, each on a task)

* Rebuilt pieces: Simplify overprints words, Pull Apart cuts words short and takes labels off
  their buttons, web captures rebuild as words only:
  `a-rebuilt-screen-stays-whole-and-readable-when-i` (new, reproduced).
* `watch_video` calls every rebuilt word 1.0:1, so the review loop is noise on a pieces reel:
  `watching-a-reel-judges-a-rebuilt-word-against-th` (new, reproduced).
* Depth of field cannot be keyed, camera keys a frame apart merge, the pointer aims in
  canvas points under a moving camera: folded into `a-camera-for-the-whole-edit-drift-push-in-whip-p`.
* No visible thickness on a turned card (Materials): `a-window-turned-in-space-reads-as-a-lit-glass-sl`.
* make_music's hit missing `peakSeconds`, bar 1 off 0, a late take landing mid-undo:
  folded into `music-for-a-product-reel-builds-a-quiet-open-a-r`.
* `trim` after `add_clip lengthSeconds` keeps the wrong stretch (reproduced): folded into
  `trimming-a-slowed-or-sped-up-clip-keeps-its-spee` with a checklist line.

## Where the reels are

All seven are on the Reels page (http://127.0.0.1:8791/#reels) and in `~/Movies/Photonz Reels`;
the five that show other companies' products are private (this Mac only). The working folders,
with each builder's `reel.photonz`, are under `/tmp/sizzle-eval/<n>/` on this Mac.
`../2026-12-03-sizzle-eval-photonz-sheets.png` is eight frames of each Photonz reel (1 above 1b).
