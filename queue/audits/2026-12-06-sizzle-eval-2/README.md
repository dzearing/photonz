# Sizzle reel skill: second held-out eval, 2026-12-06

Task `a-sizzle-reel-skill-how-an-agent-plans-paces-and`. Run after the four tool tasks the first
eval waited on had landed (rebuilt pieces, the contrast judge, the whole-edit camera, the lit
slab). The recipe is "A sizzle reel" in `plugin/skills/photonz/SKILL.md` as of 1ecf33bfe (which
added "What bites on a built set" from the Photonz reel takes of 12-04 to 12-06).

## How it was run

* Six briefs (`BRIEFS.md`). Five products no earlier reel or skill edit had seen: Desmos (30 s,
  sound, a conference talk), Coolors (15 s, a muted feed loop), OpenStreetMap (30 s, muted, behind
  a donation heading), Monkeytype (15 s, sound), Windy (60 s, a pre-roll). Plus Photonz (60 s,
  homepage hero). Coolors was made a second time (3b) by a new agent that read take 1's storyboard.
  Lichess was planned and dropped: its bot check blocked the headless capture.
* Captures: ours, headless Chrome (`capture.mjs`), stills at 2x and a recording of use; Photonz
  from earlier audits' window captures.
* Each reel by a fresh agent with only the skill and `BUILDER.md`, six at once on Photonz Probe
  (0.28.0, main 1ecf33bfe), each in its own document.
* A blind judge (letters, `judge-key.json`) that saw only each film's brief, the measured board
  (`docs/design/sizzle-reel-guidance.md`), the ingredients study and reference contact sheets.
* Variety: `node queue/bin/reel-variety.mjs` (now reads a handover's kind from its prose; the
  first eval's storyboards read the same as before, worst pair 0.80).

## Scores (0 to 5; the bar is no quality under 3 and an average of 3.5)

| Reel | Product, form | Builder first | Builder final | Judge (blind) | Judge's lowest |
|---|---|---|---|---|---|
| 1 | Photonz, 60 s | 2.50 | 3.06 | 2.62 | Clean UI 2, Sound 2 |
| 2 | Desmos, 30 s | 3.00 | 3.33 | 2.08 | Pointer, Depth, Light 1 |
| 3 | Coolors, 15 s muted loop | 3.00 | 3.50 | 2.08 | Camera 0.5, Depth 0.5 |
| 3b | Coolors again | 3.33 | 3.67 | 2.63 | Depth, Light, Press 1 |
| 4 | OpenStreetMap, 30 s muted loop | 2.00 | 3.25 | 2.61 | Light 1 |
| 5 | Monkeytype, 15 s | 3.08 | 3.42 | 2.88 | Light, Materials 1.5 |
| 6 | Windy, 60 s | 2.60 | 3.40 | 1.85 | Depth, Press 1 |

First eval (12-03) for comparison: judge 1.85 to 2.85. This one: 1.85 to 2.88. **No reel reaches
the bar, and the craft did not move.** Builders' own finals ran 0.4 to 1.4 above the judge
(mean 0.9), as the skill now warns. Judge's per-quality means, lowest first: Light 1.36, Depth of
field 1.43, Pointer 1.83, Materials 1.86, Button press 2.0, Camera 2.43; highest Type 3.17,
Clean UI 2.93, Pacing 2.86.

Two things in that table are about the rubric as much as the reels. Monkeytype, OpenStreetMap and
the Coolors loops chose a flat look on purpose (the skill tells them to use as little of the
lit-glass look as the message needs), and the judge, scoring against lit launch films, marks
Light, Depth and Materials low on all of them. And four of six builders never had a reason to
rebuild pieces: web captures of maps, graphs and palettes are pictures, not panels.

## Not cookie cutter

| | Most alike pair | Bar | Met |
|---|---|---|---|
| Designed handovers in order | 0.50 (1 and 2, 1 and 5, 2 and 5) | 0.5 | yes (first eval 0.80) |
| Opening frames (tone) | 0.40 | 0.9 | yes |
| End cards (tone) | 0.65 | 0.9 | yes |
| Remake against take 1 (3, 3b) | handovers 0.17, opening 0.35, end card 0.00 | | yes by measure |

By eye the judge still found the template: films 1, 2 and 5 end on the same centred wordmark
with one small grey line under it on near black (3b the same on white), four colour the last word
of a line in an accent, three use imperative pairs ("Type it. See it.", "Measure it."), two close
on "Your turn.". It judged 3 and 3b two different films from one kit (different idea, opening,
order, handovers and ending; same palettes and caption face). The skill's end card median and its
"key word leads" line produced most of that; both are reworded in this pass, with the
action-in-words and held-frame rules the judge's worst moments asked for.

## Message (the judge as each film's viewer)

Every film told its viewer roughly what it was for. Where it fell short, the words claimed what
the picture did not show: Desmos says "Tap any point." with no tap; Coolors take 2 is about
pressing space and never shows a press; OpenStreetMap never says people made it; Windy says
nothing to sailors or pilots; Photonz shows a settings panel and never a screen recording.

## Tool gaps the builders hit (reproduced ones first)

* Two `new_video` calls at once answer the same id: one agent's clips landed in another's film
  (reproduced, filed `two-agents-making-a-video-at-the-same-moment-eac`, p1).
* `trim` on a sped-up clip, and `trim` both ends after `add_clip lengthSeconds`: four of six
  builders (folded into `trimming-a-slowed-or-sped-up-clip-keeps-its-spee`).
* `remove_keys` leaves the value at the playhead (reproduced: opacity 0 after a fade in). As After
  Effects does; now a line in the skill.
* Not reproduced, left in the task log: `make_music` beat grid differs from `read_document`'s;
  `watch_video` on an exported file calls every cut a jump (now in the skill); crop keys not drawn
  in `video_frame` until `remove_keys`; `set_keys cameraX` refused though listed; no seamless
  musical loop for a repeating film; `set_speed` steps (no 75 or 85 percent).

## Where the reels are

All seven on the Reels page (http://127.0.0.1:8791/#reels) and in `~/Movies/Photonz Reels`; the
six that show other companies' products are private (this Mac only). Working folders with each
`reel.photonz` are under `/tmp/sizzle-eval-2/<n>/` on this Mac.
`../2026-12-06-sizzle-eval-2-photonz-sheet.png` is eight frames of the Photonz reel.
