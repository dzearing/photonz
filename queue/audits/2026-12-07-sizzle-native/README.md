# A sizzle reel made in Photonz itself: the cost and look, before and after `add_shot`

Each row is a fresh agent session given one prompt and no follow-up
("make a 30 second sizzle reel of <product>'s features", four screenshots), on
the loop's probe app. Measured with `Scripts/sizzle-cost-eval.sh`, judged blind
with `Scripts/sizzle-judge.sh` (all six films in one session, shuffled labels,
three sessions averaged). Raw numbers: `costs.json`.

| Run | Calls | Input tokens | Output tokens | Minutes | Cost | Follow-ups | Judge overall (3 runs) | Lighting | Materials | Camera | Pacing | Type | Polish |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ghoztty, HTML kit (before) | 40 | 3.89M | 32k | 9.1 | $2.52 | 0 | 5.0 (5,5,5) | 4.3 | 4.3 | 5.7 | 5.7 | 6.0 | 4.3 |
| Ghoztty, native tools (before) | 101 | 7.12M | 31k | 7.5 | $3.31 | 0 | 5.0 (5,5,5) | 4.3 | 4.0 | 5.3 | 5.7 | 6.7 | 5.0 |
| Ghoztty, the skill installed on this Mac (Oct 27 copy) | 68 | 2.88M | 22k | 4.1 | $1.65 | 0 | 3.0 (3,3,3) | 3.0 | 3.0 | 3.7 | 3.7 | 3.3 | 2.3 |
| **Ghoztty, native with `add_shot` (after)** | **70** | **5.19M** | 22k | 4.5 | $2.69 | 0 | 4.7 (5,5,4) | 5.0 | 4.3 | 5.0 | 4.7 | 5.0 | 3.3 |
| Photonz, HTML kit | 57 | 5.74M | 44k | 12.9 | $3.16 | 0 | 4.3 (4,5,4) | 6.0 | 4.7 | 5.0 | 5.0 | 5.0 | 3.7 |
| **Photonz, native with `add_shot` (after)** | **67** | **4.25M** | 20k | 4.2 | $2.32 | 0 | 4.3 (4,4,5) | 4.3 | 4.3 | 4.3 | 4.0 | 5.7 | 4.0 |

An earlier single judge session on just the three Ghoztty "before" films scored
them HTML 6, native 4, installed skill 3; one session is noisy, so the table is
the three-session average over all six.

## What the baseline showed

- The native agent never reached for pieces, light or the camera: 101 calls of
  `add_clip`, `trim`, `move_clip`, `set_layer`, `set_keys`, `add_lens` per shot
  to make flat crops with push-ins. The look a launch film has took about
  fifteen calls a beat plus a hand projection to aim the pointer at a turned
  window, so it was not attempted.
- The HTML kit got tilted panels and a pointer by copying a whole working reel:
  fewer, bigger calls (40), but 9 to 13 minutes of rendering and a result that
  cannot be reopened and changed in Photonz.
- The skill installed on this Mac is the October copy (no recipes, no kit):
  caption pills on flat screenshots, the lowest score. It is replaced by the
  current skill the next time a build of the app launches (`AgentSkillKeeper`).

## What changed

`add_shot`: one feature from a screenshot in one call. The `focus` box of the
screenshot stands on a lit set, turned toward the frame's middle, arriving and
settling as the beat plays, the `headline` and `line` set big beside it, the
pointer pressing each of the `clicks` (given in the screenshot's own pixels,
aimed where the spot lands on the turned screen at that moment). Shots take
turns right and left. Every part is an ordinary layer with ordinary keys, as
one undo step. The reel recipe now opens with a quick path built on it.

## Where it stands against the bar

- Calls: 101 to 70 (Ghoztty) and 67 (Photonz), 30 per cent fewer than native
  before; the bar is 50 per cent under the baseline's best (40, the HTML kit),
  so not met.
- Input tokens: 7.12M to 5.19M (27 per cent less); the bar (under 1.95M) is not met.
  Most input is the context re-read every turn: the 700-line reel recipe and
  four full-size screenshots, about 70k tokens, times 70 turns.
- Look: level with the HTML kit (4.7 to 5.0, 4.3 to 4.3); the bar is a point
  over it, not met.

## Run 2: `make_reel`, the whole storyboard in one call

Same harness, same two briefs, fresh agents, probe built from this commit's
source. Round 3 is `make_reel` with words on the cut, legibility shadows and
the line set under the headline's real height; round 4 adds the end card's
theme (its words were grey and a part's fill could not override it), a shorter
end card and the centre-beat hint. Each round was judged blind with all six
films (both HTML kit reels, both `add_shot` reels, both `make_reel` reels),
three sessions averaged.

| Run | Calls | Input tokens | Minutes | Cost | Follow-ups | Judge overall (3 runs) | HTML kit in the same sessions |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| Ghoztty, `make_reel` (round 3) | 32 | 1.55M | 2.3 | $1.04 | 0 | 5.0 (5,6,4) | 4.3 |
| Photonz, `make_reel` (round 3) | 21 | 0.92M | 1.7 | $0.92 | 0 | 5.3 (5,6,5) | 4.0 |
| **Ghoztty, `make_reel` (round 4)** | **19** | **0.95M** | 2.0 | $0.92 | 0 | **5.3 (5,5,6)** | 4.3 |
| **Photonz, `make_reel` (round 4)** | **28** | **1.38M** | 2.1 | $1.05 | 0 | **5.0 (5,5,5)** | 4.7 |

Against the bar (50 per cent under the baseline's best: 20 calls, 1.95M
tokens; a point over the kit on the judge):

- Tokens: met in all four runs (0.92M to 1.55M, from 5.2M with `add_shot`
  alone and 7.1M before).
- Calls: met once (Ghoztty round 4, 19); 21, 28 and 32 otherwise. Of the 28,
  five were Bash calls the harness refused (the person's own terminal banner
  hook, which every `claude -p` session on this Mac loads, and `ffprobe`) and
  four were handover swaps chasing `watch_video`'s blink reading.
- Judge: a point over the kit in two of four runs (Photonz round 3 +1.3,
  Ghoztty round 4 +1.0); +0.7 and +0.3 in the others. Averaged over both
  rounds, about +0.85 for each product. The judges' remaining notes: every
  beat has the same words-left, screen-right layout; holds read calm, not
  eventful; placeholder rows and selection boxes the screenshots themselves
  carry.

Contact sheets: `ghoztty-make-reel-sheet.png`, `photonz-make-reel-sheet.png`.
