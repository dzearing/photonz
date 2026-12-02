# Reel lab batch 6: the builder brief

> **Measuring, from 2026-12-02:** run the agent tool `watch_video` on the reel instead of the scripts under
> `/tmp` (`blink.py`, `kinetic-type-bar-light.py`, `typebar_white.py`) and instead of ffmpeg for silences and
> loudness. It answers, from the edit itself: each cut's `blinkRatio` (bar 3), every line of type's time on screen
> against the time to read it and its contrast over what is behind it (light grounds and photographs included),
> letters that jitter, held or jumping frames, blank or flashing frames, cuts and lines against the beat, and the
> sound (silences, clipping, LUFS against -14, how it ends, the hit and lift on the reveal). Its `problems` list is
> what to fix before export. `node Scripts/mcp-call.mjs watch_video '{"document":"d1"}'` calls it from a script.

You build ONE private spec ad (Spotify, Airbnb or Duolingo) through the Photonz agent tools, to batch 5's finish or
better, and for the first time out of OUR OWN material. It is a SPEC AD, not made by or for the brand; it must never
be published or committed (the repo is public). Read, in this order; later files override earlier ones:

1. `queue/audits/2026-11-30-reel-lab-3/BRIEF.md` and `BUILDER-NOTES.md` (tools, music gate, measuring, pitfalls).
2. `queue/audits/2026-11-30-reel-lab-4/BRIEF.md` and `queue/audits/2026-11-30-reel-lab-5/BRIEF.md`, and the lessons
   at the end of `queue/audits/2026-11-30-reel-lab-5/README.md`.
3. `Scripts/reel-sfx/README.md` (sound effects, exactly as batch 5 made them).
4. `queue/audits/2026-12-01-reel-lab-6/ADS.md` (your row and THE ORIGINALITY GATE), `REFS-<brand>.md` (two brand
   films measured for finish, our captures, the logo, the face, three conceits), `queue/reels/README.md` (the source
   file shape) and the "Originality" section of `queue/audits/2026-11-29-reel-lab-2/RUBRIC.md`.
5. This file.

Where older briefs say `/tmp/reellab5`, read `/tmp/reellab6`. Batch 5's whole scripts are worked examples:
`~/Movies/Photonz Sizzle Masters/reel-lab-5/<n>/` (build_shots.py, build_type.py, music.py, score_plan.py, fix*.py).

## What is different in batch 6

- **Folders.** Working folder `/tmp/reellab6/<n>/` (n = 1 Spotify, 2 Airbnb, 3 Duolingo). Our captures:
  `/tmp/reellab6/refs/<brand>/captures/` (stills 3840x2160 PNG `s*.png`, screencasts 1920x1080 30 fps `v*.mp4`,
  `sheet.png`). Logo files: `/tmp/reellab6/refs/<brand>/logo/`. Masters at the end:
  `~/Movies/Photonz Sizzle Masters/reel-lab-6/<n>/`.
- **The app.** The probe is main at 0.27.0. You are the only builder. Documents d1 and d2 are font tests; leave
  them. Make your own with `new_video` (`{"width":1920,"height":1080,"seconds":30}`) and pass `"document"` on every
  call. Call tools with `node Scripts/mcp-call.mjs <tool> '<json>'` from `/Users/dzearing/git/photonz`, each call
  bounded (`perl -e 'alarm 300; exec @ARGV' node Scripts/mcp-call.mjs ...`). `--list` gives every tool. Never
  build, launch, kill or relaunch any Photonz app.
- **Originality, first.** Build the recommended conceit in your REFS file (or another of the three, saying why).
  Every picture second is OUR captures, Photonz titles, backdrops and shapes, and the logo for the end card. Nothing
  from the brand's films, ever. Write `/tmp/reellab6/<n>/source.json` in the shape of `queue/reels/README.md` (save
  `read_document`'s answer as `/tmp/reellab6/<n>/doc.json`; every clip layer named in it, kind `ours` for our
  captures and Photonz-made material, `page` for the logo; the two references from REFS with their local files) and
  run `node queue/bin/reel-refs.mjs --measure /tmp/reellab6/<n>/source.json` before you report. Bar: ours at least
  50% (aim 85% or more), reference 0%, lines none of theirs, `differs` written honestly for story, order, lines,
  music and look.
- **Present our captures like a product film.** The raw captures are whole browser pages. Never show the browser
  page flat and whole for long: crop into the beautiful part, push and pan the 4K stills (keyed position and scale,
  eased), frame a crop on a designed backdrop with corner radius and shadow, layer two crops at different depths.
  The product fills the frame (or a framed crop of it is the hero) on at least a third of the beats. Hide anything
  bland (sidebars of grey text, empty white, footers). The user rejected "gross and bland" product content twice.
- **A designed move in the ad.** At least one transition that is not a hard cut (a match cut on shape or colour, a
  colour wash, a whip on the beat, a push between clips, a scale-through) and it must pass the blink bar (no
  one-frame gap or flash; `watch_video`'s `blinkRatio` per cut). Aim for two. Transitions were the widest gap two batches running.
- **Type.** Every line in the brand's stand-in face, tested in the probe today. Use exactly these `fontName`s
  (each listed weight is checked to draw distinctly; other weights snap to these):
  - Spotify: `Figtree` weights 400, 600, 800, and `Figtree Heavy` (weight 400) for the black hero word.
  - Airbnb: `DM Sans` 400 and 700, `DM Sans Medium` (400) and `DM Sans SemiBold` (400) for those weights.
  - Duolingo: `Fredoka` 400 and 600, `Fredoka Medium` (400), `Fredoka Bold` (400) for the hero word; `Nunito`
    400, 700, 800 and `Nunito Black` (400) for small UI-like lines.
  At most four words a card, no plates, legible on what is behind it in every frame. **No line ever writes on over
  the shot before its cut**: a line that belongs to a shot starts on or after that shot's first frame (put the first
  word on the cut with no reveal if it must be early). Check every line's first and last frame.
- **End card.** Our lockup, set in Photonz from the brand's own logo file (convert an SVG to a large transparent PNG
  if the app needs it: `qlmanage -t -s 2400 -o <dir> <file.svg>` or `sips`; check the edges), once, 2 to 3 s, on a
  ground the brand's rules allow, inside a 4 to 5 s end with the music falling, about 1 s tail. The brand's name is
  never set as type.
- **Music.** As batch 5: `make_music` only, one song, at least 18 takes, an arranged batch to your reveal
  (`peakSeconds`) and a single pass batch, ranked with `music_rank.py` and `keyfit.py`, the key named WITH its chords
  in the first prompt (batch 5 YouTube: "G major, only the bright major chords G, C and D, ends on G"), a half beat to
  one bar clean stop before the hit made in `score.py`'s music level line (never a lowered stretch, never muffled),
  no take whose brightness or level jumps between sections. Exports -14 to -16 LUFS. Two best takes for the Listen
  page.
- **Sound effects.** `Scripts/reel-sfx/` exactly as batch 5; every measure inside its bar, in your report.
- **Private.** Nothing you make goes in git. Never run `reel-add.mjs` or `listen.mjs`, never `git`. The coordinator
  posts.

## Report (under 600 words)

As batch 5's brief says (conceit and why, document id, the three exports `/tmp/reellab6/<n>/ad-takeA.mp4`, B, C and
the masters copies, `measures.json`, LUFS, effect measures, the two takes for the Listen page, gaps and bugs with a
reproduction, your honest 1 to 5 per rubric line), plus: the `reel-refs.mjs --measure` output (shares and lines),
the designed move(s) with their seconds and blink ratio, and the `source.json` path.
