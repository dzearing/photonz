# Sizzle reel skill: fourth held-out eval, 2026-12-09

Task `a-sizzle-reel-skill-how-an-agent-plans-paces-and`, claim 4. Run after its seven prerequisite
tasks had landed, and after the user's note of 2026-12-08 on a fresh agent's `make_reel` film: "the
transitions are completely abrupt, there are weird glitches, the motion is way too slow and
slideshowish. sizzle reels move in space, they don't just go slide to slide".

## How it was run

* Seven briefs, five products no reel or skill edit had seen: GeoGebra Graphing Calculator 30 s
  (opens a teachers' training afternoon), Hoppscotch 15 s muted feed loop, BeepBox 30 s (a game
  jam stream), Haikei 60 s YouTube pre-roll, Google Fonts 15 s (opens a typography talk); Photonz
  60 s for its App Store page; and GeoGebra again (run 7, given take 1's storyboard to differ from).
  Brief text in `run-round.sh`.
* Captures: stills at 2x from headless Chrome (`capture.mjs`; GeoGebra driven through its own
  scripting API). Photonz from the six window captures eval 3 used.
* Each reel by a NEW `claude -p` session with only a copy of the skill, the screenshots and one
  prompt (`Scripts/sizzle-cost-eval.sh asis`), on Photonz Probe built from main 1f11f7a46 plus this
  task's whip fix; seven at once.
* Two blind judge sessions per round (`judge.sh`, unchanged from eval 3 apart from the briefs).
  Variety by `node queue/bin/reel-variety.mjs`; motion by `node Scripts/reel-motion.mjs` (new, below).
* Three rounds; the recipe changed between them.

## What changed in the recipe

| Round | Recipe (`recipes/reel-from-screenshots.md`) |
|---|---|
| eval 3 D | as shipped on 2026-12-08: two to six beats, most handovers a plain cut |
| E | a beat every 2.5 to 4 s (7 to 9 in 30 s, 12 to 16 in 60 s), each screenshot taken apart into two or three beats (panel, the control the line is about, its result), words only on the beat that opens a thought; every turn of the story moves in space with a `make_reel` handover named for what the screens do, plain cuts only inside one thought |
| F | E, and a detail of the same screen is a plain cut, never `zoomThrough` |
| G | F, and one handover kind is the film's signature, at two or three of its biggest turns; the rest once each |

## Results

| Round | Judge mean (range) | Lowest lines (of 5) | Moving share (median, range) | Longest still | Handover pairs over 0.5 | Worst opening / end card | Remake vs take 1 (handovers / opening / end) | Calls |
|---|---|---|---|---:|---:|---|---|---|
| eval 3 D | 2.15 (1.74-2.84) | press 1.1-1.5, light, materials, DoF | 0.16 (0.08-0.45) | 9.9 s | 7 (worst 1.00; 1 to 4 handovers a film) | 0.44 / 0.70 | 0.33 / 0.17 / 0.04 | 25-43 |
| E | 2.78 (2.42-3.12) | materials 2.00, press 2.29, light 2.50, set 2.50 | 0.22 (0.13-0.26) | 7.1 s | 8 (worst 1.00) | 0.40 / 0.43 | 0.33 / 0.00 / 0.00 | 19-37 |
| F | 2.77 (2.21-3.16) | materials 2.00, press 2.21, light 2.36, DoF 2.43 | 0.23 (0.13-0.28) | 7.0 s | 6 (worst 1.00) | 0.75 / 0.34 | 0.00 / 0.01 / 0.02 | 17-32 |
| **G** | **2.84 (2.66-3.12)** | materials 2.00, light 2.14, set 2.43 | 0.26 (0.13-0.37) | 5.5 s | **4** (worst 1.00) | 0.63 / 0.73 | 0.00 / 0.08 / 0.00 | 15-50 |

Bars (unchanged): craft a mean of 3.5 and no quality under 3; variety no pair over 0.5 on
handovers in order, no opening or end card over 0.9; a remake must differ. The launch films the
judge uses as references read 0.17 to 0.90 moving (median 0.45) on the same motion measure.

## What moved and what did not

* **Craft moved up a step and stopped at what `make_reel` draws.** Eval 3's four rounds sat at
  2.15 to 2.63; all three rounds here sit at 2.77 to 2.84, and G has no film under 2.66. "Not a
  slideshow" rose from 2.57 to 2.93 and Pointer to 4.0. The lines under the bar are the same as
  every eval: materials 2.0, light 2.1 to 2.5, set 2.4 to 2.6, button press 2.2 to 2.7. Those are
  how `make_reel` stands a screen on a backdrop and what a still can show, not choices the plan
  makes. The craft bar of 3.5 is not reached.
* **Pace was followed, motion barely moved.** Every agent laid 7 or 8 beats in 30 s and 14 in 60 s
  with three to six handover kinds, yet the moving share only went from 0.16 to 0.22-0.26. A hand
  test on the same six Photonz screenshots (12 beats of 4.7 s over Light Rays) read 0.41 to 0.47,
  mostly from its longer dives. Inside a `make_reel` beat a screen flies in for about a second and
  then creeps, so a beat is mostly still whatever the plan says. Filed as
  `a-reel-made-from-screenshots-keeps-moving-in-spa` with the user's note.
* **Handovers vary inside a film but films still share an order.** In E six of seven films opened
  on `zoomThrough` (panel to its own detail); in F films 1 and 6 ran the same four kinds in the same
  order (a story habit: detail, elsewhere, deeper, light on the reveal). The signature rule in G
  cut the pairs over the bar from 8 (7 in eval 3, whose films had one to four handovers) to 4, and each film now has a move of its own (whip in three,
  push in depth in two), but two films sharing a signature still match: the worst pair is 1.00 in
  every round. Openings, end cards and the remake pass every round.
* **A whip on a make_reel cut was broken twice over.** Tested on the probe before teaching it: the
  whip came back to the camera before the cut, so the next beat sat 235 px off with a black strip
  for a second (fixed here, `CameraMoves.swift`, test in `CameraMovesTests`), and during the whip
  itself the frame-sized backdrop leaves half the frame black for 2 to 3 frames (filed
  `a-camera-whip-across-a-reel-cut-sweeps-on-throug`; the recipe sends agents to the `handover`
  kinds, which do not show it, until it lands).
* **Two layout faults the judges saw, reproduced on the frames:** the outgoing screen covers the
  incoming headline for about three frames during a handover (films E2 at 9 s and E6 at 44.3 s;
  filed `during-a-handover-between-two-reel-beats-the-nex`), and a 9:16 `make_reel` leaves the
  bottom 40% of the frame empty (folded into `one-reel-every-shape-16-9-1-1-4-5-and-9-16-versi`).

## The motion measure

`node Scripts/reel-motion.mjs <name>=<reel.mp4> ... [--skip-end S]` reads the picture at 10 frames
a second, 96x54 grey. **Moving** is the share of the film (hard cuts left out) where a pixel changes
2 grey levels or more a tenth of a second: a push, slide, turn or whip is over it, a still screen on
a moving backdrop is under it. **Longest still** is the longest run under it. **Abrupt cuts** are
hard cuts with no movement in the 0.3 s on either side. Reference films: 0.17 to 0.90, median 0.45.

## Where the reels are

On the Reels page: the Photonz reel from round G (public) beside eval 3's plan-first Photonz reel,
and the BeepBox reel from round G (private). `../2026-12-09-sizzle-eval-4-photonz-G-sheet.jpg` is
the Photonz reel's 16-frame sheet. Working folders with every reel, transcript and judge frame are
under `/tmp/sizzle-eval-4/round{E,F,G}/` on this Mac.
