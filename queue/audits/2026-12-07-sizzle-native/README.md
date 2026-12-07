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
