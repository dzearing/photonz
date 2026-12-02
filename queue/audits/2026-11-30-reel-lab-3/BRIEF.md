# Reel lab batch 3: shared brief for each ad builder

> **Measuring, from 2026-12-02:** run the agent tool `watch_video` on the reel instead of the scripts under
> `/tmp` (`blink.py`, `kinetic-type-bar-light.py`, `typebar_white.py`) and instead of ffmpeg for silences and
> loudness. It answers, from the edit itself: each cut's `blinkRatio` (bar 3), every line of type's time on screen
> against the time to read it and its contrast over what is behind it (light grounds and photographs included),
> letters that jitter, held or jumping frames, blank or flashing frames, cuts and lines against the beat, and the
> sound (silences, clipping, LUFS against -14, how it ends, the hit and lift on the reveal). Its `problems` list is
> what to fix before export. `node Scripts/mcp-call.mjs watch_video '{"document":"d1"}'` calls it from a script.

You make ONE spec ad for a Microsoft product through the Photonz agent tools, as close to Microsoft's own ad
quality as Photonz can get today. It is a SPEC AD, not made by or for Microsoft, and it must never be published or
committed: the repo is public. Everything you make stays under `/tmp/reellab3/<n>/` and, at the end,
`~/Movies/Photonz Sizzle Masters/reel-lab-3/<n>/`. Never write into the repo, never `git` anything, never run
`reel-add.mjs` (the coordinator adds the reels).

Your ad's own brief (product, length, mood, genre, conceit, the user's note, material to start from, references) is
its row in `ADS.md` beside this file. Read that, then this, then the Photonz skill's reel recipes
(`/Users/dzearing/git/photonz/plugin/skills/photonz/SKILL.md`, "Making a reel" and "Type that hits").

## The app and the tools

Call the tools with `node /Users/dzearing/git/photonz/Scripts/mcp-call.mjs <tool> '<json>' [--save x.png]` (run
from `/Users/dzearing/git/photonz`). It drives the loop's probe app ("Photonz Probe", today's main, 0.25.0 at
2fce8f087). `/tmp/reellab3/tools/toollist.txt` has every tool and its arguments; `run_command` takes
`{"command": "<name>", "arguments": {...}}` (`/tmp/reellab2/tools/commands.json` lists the commands). Up to seven
other builders work in the SAME app at the same time:

- Create your document with `new_video` (width 1920, height 1080, seconds = your length) and note its id. ALWAYS
  pass `"document": "<your id>"`. Never touch another document, never undo in one.
- Never open, build, kill or relaunch "Photonz Dev" or the probe. Never run `Scripts/build-app.sh` or
  `Scripts/probe-app.sh`. If the probe dies (tools answer that nothing is listening), wait 30 s and try once; if it
  is still gone, say so in your report and stop.
- The ad is built ONLY through the tools. ffmpeg/ffprobe and the scripts here may capture source material and
  LOOK/measure, never edit or re-encode the ad. Every place you wanted something and the tools could not (or only
  by a workaround) is a GAP: note it with the second of the ad it affects, as you go.
- A new video has no file, so `run_command save` will likely refuse: try it once at the end and report what it
  said. Either way keep your build as a script (`/tmp/reellab3/<n>/build.*`) and a `read_document` dump
  (`doc.json`), so the cut can be rebuilt and re-checked.

## What changed since batch 2 (use it)

- **Kinetic type** (skill "Type that hits"): weights to 900, a key word set apart (`emphasis`), hollow letters,
  gradients, tracking/weight/stretch/lineHeight as keys, and `reveal` styles per line, word or letter (maskReveal,
  riseAndFade, trackIn, blurIn, typewriter, slamIn, popIn, spinIn, weightIn, fromWeight) landing on a beat with
  `landSeconds`. Batch 2's type was a small white pill at the bottom, the same every beat; the user called it
  close captioning and on the Copilot ad "small, bland, can't be read, doesn't convey a message". **The bar**:
  every headline's capitals at least 7% of the frame height (SF Pro `fontSize` about 110 on 1080), the hero line
  12% or more (`fontSize` about 190), at most 4 words a card, no plate or pill behind any line, never more than two
  lines running in the same place, a different entrance on the hero line, each line still arriving a quarter second
  before its beat. Measure it: write `/tmp/reellab3/<n>/typebar/kinetic-type-reel.json`
  (`{"width":1920,"height":1080,"lines":[{"text","fontSize","y" (line middle as a share of height),"land","style",
  "unit","place","keyWord" (true/false)}]}`), copy your take A export there as `kinetic-type-reel.mp4`, run
  `python3 -I /Users/dzearing/git/photonz/Scripts/kinetic-type-bar.py /tmp/reellab3/<n>/typebar`.
- **The product must fill the frame on some beats.** The kinetic type re-cut of OneDrive put the product as a small
  card a third of the frame wide on a plain backdrop in 6 of 8 beats, with 4 of 8 the same headline-left,
  card-right layout. Microsoft's references fill the frame with the product. So: at least a third of your beats show
  the product large (filling most of the frame, or a tight crop on one control pushed in), and vary layouts beyond
  left/right (the line alone big, the product full frame with the line in a clean area of it, a tight crop, a split,
  stacked, the line over a blurred product). Moving UI (Microsoft's product demo videos from the product pages)
  beats stills held as clips wherever you have it.
- **Transitions no longer blink** between framed shots (a-transition-carries-every-layer-out-smoothly-no). The
  bar, measured on your export: inside every transition no frame-to-frame change over 3x that transition's median:
  `python3 -I /tmp/reellab3/tools/blink.py ad-takeA.mp4 <cut s>:<transition length> ...` (hard cuts as `:0`).
  It caught batch 2's Outlook blink at 2.80 s. Fix any failure (a different kind or length, or a hard cut).
- **Music** (below): the timing cue is now ONE generation arranged to an energy plan, and Make Music offers a take
  in the major or minor its words ask for first.

## Music: ONE song, cut the picture to it (a hard gate)

Every ad is scored with music Photonz generates (`make_music`), never loops or stock. The gate, measured: ONE
generation; its main key in at least 80% of 5 s windows (relative major and minor counted the same); every 10 s
tempo window within 2%; no seam (the rank tool's seam ratio under 2.5); the same instruments throughout. The user
grades music by its mode: every take that read minor got 1 of 5 from them. So unless your genre is tense epic,
**reject any take whose 5 s windows mostly read minor** (an `m` in the rank tool's key list), whatever else it does.

Two ways to make takes, and you make at least one batch of each, at least 18 takes in all:

1. **Arranged to your reveal (new since batch 2, commit 7069827f2).** `make_music` with `peakSeconds` = your planned
   reveal makes ONE generation from one prompt and one seed, started up to a bar late so its own bar line lands on
   the cue, then arranged on its bar lines to an energy plan: open, a build of at least 9.5 s, a hit on the cue
   with a made riser and impact, a breakdown and rebuild, a bigger lift. This is no longer two songs joined at the
   cue, but the user has not graded it yet, so the gate still decides: run the rank tool on every take.
2. **Single pass, no cue.** Make these FIRST in the document, before any title, text or marker named Drop exists
   (otherwise `make_music` takes the end card as a cue), with `place` false; or in a scratch `new_video` of the
   same length with nothing on it, then `add_clip` the chosen wav into your ad.

Prompt: start from your genre's words in the app's own Genre menu (quoted in ADS.md), then add your ad's energy
plan with times from your plan, and "one piece of music throughout, one key, steady tempo". `seconds` = your ad
length, `takes` 6.

Rank every take: `~/Library/Caches/photonz-sizzle-refs/venv/bin/python -I /tmp/reellab3/tools/music_rank.py
--reveal <reveal s> <take wavs...> > /tmp/reellab3/<n>/music/rank.jsonl` (table on stderr; takes' wav paths are
in `list_music_takes` or the app's music folder it names). Then LISTEN WITH NUMBERS: the user cannot be in the
loop, so judge the take against the user's note for your ad in ADS.md and say which numbers back it (mode, the
level rise at the hit, how even the level runs, the beat steadiness). Pick the passing take whose hit lands within
one beat of your reveal; cut the picture to the music: reveal on the hit, cuts on beats, whole bars, never mid bar;
end card falls with the music, about 1 s tail. `set_sound` for a fade in or a fall under the end card.

Sound design (batch 2's second weakest line, 2.4 of 5): the arranged takes carry a riser and impact on the hit; for
more (a whoosh on a push, a tick on a UI move) a short `make_music` piece in a scratch document is allowed, but a
generated hit in the wrong key is worse than none. Note every sound you wanted and could not make as a gap.

## When the ad is done

1. Export three versions at 1080p, each with a different passing take under the SAME cut: `export`
   `{"format":"mp4","size":"1080p","path":"/tmp/reellab3/<n>/ad-takeA.mp4"}` with the chosen take; `place_music`
   the second best and export `ad-takeB.mp4`; a third take `ad-takeC.mp4`; then put take A back. Say in one line
   what differs between A and B to the ear (from the numbers).
2. Measure ad-takeA.mp4: duration; a 24 frame contact sheet (`ffmpeg -i ad-takeA.mp4 -vf
   "fps=24/<len>,scale=320:-2,tile=6x4" -frames:v 1 sheet.png`); cut and transition times (from `read_document`);
   short-term loudness every second for all three exports; the rank tool on the audio of all three exports
   (`ffmpeg -i ad-takeX.mp4 -vn -ac 2 -ar 44100 takeX.wav`); the type bar; the blink bar (the coordinator draws the energy
   charts from your measures.json, so keep its field names as below). Save `/tmp/reellab3/<n>/measures.json` with these keys:
   `length`, `cuts` (list of seconds), `transitions` (list of `{t, kind, length}`), `reveal`, `endCard`,
   `chosenTake` (file and take number), `bpm`, `beatsNearReveal`, `keys5s` (list), `keyShare`, `mode`
   (`{major, minor}` window counts), `tempoWindows`, `seam`, `hit`, `hitMinusReveal`, `loudness`
   (`{"A": [dB per second], "B": [...], "C": [...]}`), the type bar summary, the blink bar summary, which beats show the product
   filling the frame. Look at your sheet and at full frames of the hook, the reveal and the end card with Read, and
   fix what is plainly wrong (one pass; re-export all three if you change the cut).
3. `mkdir -p "$HOME/Movies/Photonz Sizzle Masters/reel-lab-3/<n>"` and copy the three exports, sheet.png,
   measures.json, doc.json and your build script there.
4. Report back in under 600 words:
   - Document id, export paths, duration.
   - The plan as built, by second (hook, build, reveal, end card), footage per shot (file and source URL).
   - Music: takes made (count, each way), the rank table's passing rows (gate, mode, bpm, key share, seam, hit),
     which three you exported and why, the hit against the reveal, and how the chosen take answers the user's note.
   - Type bar and blink bar summaries.
   - GAPS: numbered, each "second X: wanted ..., the tools ..., worked round by ... / gave up". Bugs with how to
     reproduce on a clean document.
   - Tool calls used, and which steps took most of them.
   - Your own honest 1 to 5 on each rubric line (`queue/audits/2026-11-29-reel-lab-2/RUBRIC.md`) with the second.
     A separate judge grades against Microsoft's own ads; be honest, not generous.

## Rules to build to

`docs/design/sizzle-reel-guidance.md` (hook about 8%, build about 55%, reveal at about 74%, end card 4 to 5 s with
the music falling, at most 4 words a card, nothing dead still). Batch 2's lessons
(`queue/audits/2026-11-29-reel-lab-2/README.md`): still brand cards filled the back of the film (hold an end card
1 to 3 s beyond the logo and keep it moving, logo once), reveals landed early, blur-through dissolves went to
mush, nothing was ever dead still in Microsoft's films. Nothing may claim a feature the product does not have; no
real people's names or mail beyond the fictional sample people already in Microsoft's imagery. Text is always
legible against what is behind it. No em dashes in on-screen words. Known tool bugs: swapping the take with
`place_music` drops its volume and fades (set them again after each swap); `add_clip` with no track lands on the
backdrop track (always name the track); a bigger one-line text can break mid-word (check with `video_frame`).
