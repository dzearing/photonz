# Sizzle reel skill: third held-out eval, 2026-12-07

Task `a-sizzle-reel-skill-how-an-agent-plans-paces-and`. Run after the six tasks it waited on
had landed (rebuilt screens, the contrast judge, the whole-edit camera, the lit slab, two agents at
once, trim on a sped clip). Since the second eval the skill had gained `make_reel` (a whole reel
from screenshots in one call) and its map sends every screenshot reel to the short recipe
`recipes/reel-from-screenshots.md`.

## How it was run

* Seven briefs, five products no reel or skill edit had seen (tldraw 30 s homepage hero, regex101
  15 s muted feed loop, Song Maker 30 s teachers' workshop, Photopea 60 s pre-roll, Mermaid Live
  15 s lightning talk), Photonz 60 s for its App Store page, and tldraw a second time (run 7).
  Brief text in `run-round.sh`.
* Captures: stills at 2x from headless Chrome (`capture.mjs`); Photonz from earlier window captures.
* Each reel by a NEW `claude -p` session with only a copy of the skill, the screenshots and one
  prompt, through `Scripts/sizzle-cost-eval.sh asis` on Photonz Probe (main 259e9213a), seven at once.
* Two blind judge sessions per round (`judge.sh`: shuffled letters, the measured board, the nine
  ingredients, five reference frames, a 16-frame sheet and four full frames per film), 0 to 5 per
  quality, averaged. Variety by `node queue/bin/reel-variety.mjs`.
* Four rounds, the recipe changed between them (round A is the skill as it shipped).

## What the skill as shipped did (round A)

Every one of the seven agents read only the short recipe and went straight to `make_reel`. None
wrote a brief or a storyboard (round A's `storyboards/A*.json` were read off their `make_reel`
calls, not written by them). Six of seven took the Aurora backdrop, all seven left the screens on
the default right, left, close turn, all seven ended on the name and a line on the first title
style, every designed handover was one of the three the recipe printed as examples, the muted
loop got music and an end card, and the second tldraw take repeated the first almost word for word
("Open a tab. Draw."). That is the cookie cutter the user named on 2026-12-02, come back through
the one-call path.

## The rounds

| Round | Recipe | Calls | Input tokens | Storyboards written | Judge mean (range) | Worst handover pair | Worst opening | Worst end card | Remake vs take 1 (handovers / opening / end) |
|---|---|---:|---:|---:|---|---:|---:|---:|---|
| A | as shipped: "the whole build is make_reel" | 20-29 | 0.83-1.41M | 0 of 7 | 2.29 (2.04-2.58) | 1.00 | 0.98 | 1.00 | 0.50 / 0.98 / 1.00 |
| B | plan first, every knob chosen, backdrops and ends by tone | 23-39 | 1.19-1.87M | 7 of 7 | **2.63** (2.34-2.84) | 1.00 | 0.91 | 0.67 | (same brief, unseen take) |
| C | handovers from the screens (press and result, match, held line) | 22-36 | 0.98-2.17M | 7 of 7 | 2.22 (1.62-2.77) | 1.00 | 0.79 | 0.95 | (same brief, unseen take) |
| D | C with at most one close beat; run 7 reads take 1 | 25-43 | 1.25-2.56M | 7 of 7 | 2.15 (1.74-2.84) | 1.00 | 0.44 | 0.70 | **0.33 / 0.17 / 0.04** |

Bars: craft no quality under 3 and a mean of 3.5; variety no pair over 0.5 on handovers in order
and no opening or end card over 0.9; a remake must differ.

## What moved and what did not

* **Form and variety moved.** From round B every agent writes the plan before building, picks the
  backdrop, music and end from the audience (Architectural Sketch for tldraw, a plain studio and
  no music for the muted regex loop, Light Rays for Photonz, no end card on a loop), and openings
  and end cards stop looking alike (end card 1.00 to 0.70, opening 0.98 to 0.44). A second take
  that reads the first one's storyboard is a different film (0.33 / 0.17 / 0.04).
* **The handover measure still reads 1.00**, for a different reason each round. In A and B it was
  the recipe's own examples copied in order (`zoomThrough` then `whipPan` in four of seven). In C
  and D it is "cut on the action", the press in one beat and its result in the next, which most
  reels now use once or more: a `make_reel` film has one to four handovers, so two films sharing
  one such cut count as sharing all of the shorter list. The tool is left as it was; the number
  is reported as measured.
* **The craft score did not move.** 2.15 to 2.63 across four recipes, against 1.85 to 2.88 in the
  first two evals; the two judges differ by up to 0.4 on the same film, so the rounds are inside
  each other's noise. The lowest lines every round are the same: button press 1.1 to 1.5, light
  1.5 to 2.1, materials 1.5 to 2.0, depth of field 1.4 to 2.1. The judges' worst moments are
  mostly claims a still cannot show ("Restyle the lot" while nothing changes colour; a photo
  editor that never edits a photo; "drawn as you type" over a finished diagram) and settings
  panels standing in for the result they control. Those are what `make_reel` lays from a still,
  not choices the recipe makes, so they are folded into the `make_reel` task
  (`a-sizzle-reel-made-in-photonz-itself-not-as-an-h`).
* **Cost rose.** The plan and the touches add calls: 20-29 calls in A, 25-43 in D. Round B,
  which scored best, sat at 23-39.

## Where the reels are

On the Reels page (http://127.0.0.1:8791/#reels) and in `~/Movies/Photonz Reels`: the Photonz
reel from rounds A and D (public), and tldraw and regex101 before (A) and after (D), private since
they show other companies' products. Working folders with every reel, sheet and transcript are
under `/tmp/sizzle-eval-3/round<A-D>/` on this Mac. `../2026-12-07-sizzle-eval-3-photonz-A-sheet.jpg`
and `-D-sheet.jpg` are the 16-frame sheets of the Photonz reel before and after.
