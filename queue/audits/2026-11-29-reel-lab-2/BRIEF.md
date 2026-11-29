# Reel lab batch 2: shared brief for each Microsoft ad builder

You make ONE spec ad for a Microsoft product through the Photonz MCP tools, as close to Microsoft's own ad
quality as Photonz can get. It is a SPEC AD, not made by or for Microsoft, and it must never be published or
committed: the repo is public. Everything you make stays under `/tmp/reellab2/<n>/` and, at the end,
`~/Movies/Photonz Sizzle Masters/reel-lab-2/`. Never write into the repo, never `git` anything.

## The app and the tools

Call the tools through `node /Users/dzearing/git/photonz/Scripts/mcp-call.mjs <tool> '<json>' [--save x.png]`
(run from `/Users/dzearing/git/photonz`). It drives the loop's probe app ("Photonz Probe", today's main, 0.25.0+).
`node Scripts/mcp-call.mjs --list` prints every tool and its arguments; `run_command list_commands` style
commands go through `run_command {"command": "<name>", "arguments": {...}}` (the list is in
`/tmp/reellab2/tools/commands.json`). Four other builders work in the SAME app at the same time:

- Create your document with `new_video` (width 1920, height 1080, seconds = your length) and note its id. ALWAYS
  pass `"document": "<your id>"`. Never touch another document, never undo in one. Ignore `d1` (a test doc).
- Never open, build, kill or relaunch "Photonz Dev" or the probe. Never run Scripts/build-app.sh or
  Scripts/probe-app.sh. If the probe dies (tools answer that nothing is listening), wait 30 s and try once; if it
  is still gone, say so in your report and stop.
- The ad is built ONLY through the tools. ffmpeg/ffprobe and the scripts below may capture source material and
  LOOK/measure, never edit or re-encode the ad. Every place you wanted something and the tools could not (or only
  by a workaround) is a GAP: note it with the second of the ad it affects, as you go.

## Footage: the real product, captured clean

No Microsoft account exists on this Mac and every web app asks to sign in, so the footage is the product's own UI
imagery on its signed-out product pages (Microsoft's own staged sample content and fictional people), captured at
2x with no browser chrome, plus the product's icon.

- `node /tmp/reellab2/tools/capture.mjs <url> /tmp/reellab2/<n>/cap/<name> [--min 700]` writes element shots of
  every large image (at 2x) and full-viewport shots down the page, with `manifest.json`. Use `--min 60` on a page
  to catch icons (they come out small; prefer the largest copy you can find). Look at captures with the Read tool
  (a few at a time; they are large). Pick only real product UI (app windows, panes, chats, documents, inboxes),
  never stock lifestyle photos of people.
- Photonz cannot put a still on a video through the tools (known gap), so hold each chosen still as a clip:
  `/tmp/reellab2/tools/still2clip.sh <in.png> /tmp/reellab2/<n>/clips/<name>.mp4 [seconds]` then `add_clip`.
- Frame tight: one panel, one control, one message per shot, the UI filling most of the frame. Crop with the
  crop keys, push with scale/position keys (`set_keys`, curve "Ease in out sine"). Microsoft's own language:
  Fluent design, soft light and depth, the product's real colours, rounded cards with soft shadows on a soft
  gradient backdrop, UI clean and large, short benefit lines (at most 4 words a card).
- Nothing may claim a feature the product does not have: only say what the product page itself says it does.
  No real people's names or mail beyond the fictional sample people already in Microsoft's imagery.

## Music: ONE song, cut the picture to it (a hard gate)

Every ad is scored with music Photonz generates (`make_music`), never loops or stock. The user keeps hearing
"song A, then song B" where a timing cue joins two generations, so:

1. Make the music FIRST, in your document, before ANY title or text exists and with no marker named Drop: with
   neither, `make_music` makes each take as ONE generation (no peak). NEVER pass `peakSeconds`. Pass `seconds`
   = your ad length, `takes` 6, `place` false. Your prompt names your genre and its sound, plus "one piece of music
   throughout, one key, steady tempo, quiet open, builds steadily to a big moment around <reveal> s, then a lift
   into the ending, real ending". Make at least two batches (12 takes or more). If you need more takes after a
   title exists, make them in a scratch `new_video` of the same length with no titles and `add_clip` the chosen wav.
2. Rank every take: `~/Library/Caches/photonz-sizzle-refs/venv/bin/python -I /tmp/reellab2/tools/music_rank.py
   --reveal <planned reveal s> <take wavs...> > /tmp/reellab2/<n>/music/rank.jsonl` (table on stderr). The gate:
   main key share >= 0.8 (relative major/minor counted the same) and steady tempo (every 10 s window within 2%).
   If no take of your genre passes, change the genre words or the tempo, make more, and log it.
3. Pick the passing take whose OWN hit (its biggest rise) lands nearest your planned reveal. `place_music` it.
4. Cut the picture to the music: move the reveal onto the take's hit (within one beat: read the take's beat times
   from `list_music_takes`), cut on beats, trim or hold whole bars, never mid bar. The end card falls with the
   music; leave about 1 s tail. A riser or impact may be layered over the same take only if you can make one with
   `make_music` (a short separate generation), otherwise note it as a gap.
5. Shape the level with `set_sound` (fade in, a fall under the end card) if it helps.

## When the ad is done

1. Export three versions, each with a different take under the SAME cut: `export` mp4 to
   `/tmp/reellab2/<n>/ad-takeA.mp4` (the chosen take), then `place_music` the second-best passing take and export
   `ad-takeB.mp4`, then a third take `ad-takeC.mp4`, then put take A back. If `export` has no size option, it
   exports at the document size (1080p).
2. Measure ad-takeA.mp4: duration; 24-frame contact sheet (`ffmpeg -i ad-takeA.mp4 -vf
   "fps=24/<len>,scale=320:-2,tile=6x4" -frames:v 1 sheet.png`); hard-cut times (`select='gt(scene,0.3)',showinfo`,
   read pts_time); short-term loudness every second (`ebur128` or the rank tool's loudness1s on the extracted
   audio); silences (`silencedetect=n=-40dB:d=0.2`). Run music_rank.py on the audio of all three exports
   (`ffmpeg -i ad-takeX.mp4 -vn -ac 2 -ar 44100 takeX.wav`) with `--reveal <your reveal s>`. Save
   `/tmp/reellab2/<n>/measures.json` with: length, cuts, reveal second, end card start, the chosen take's file,
   bpm, beat times near the reveal, keys per 5 s window, key share, tempo windows, hit second, hit minus reveal,
   loudness per second for each of the three takes. Look at your sheet with Read and fix what is plainly wrong
   (one pass).
3. `mkdir -p ~/Movies/Photonz\ Sizzle\ Masters/reel-lab-2/<n>` and copy the three exports, the sheet and
   measures.json there.
4. Report back, short:
   - Document id, export paths, duration, frame rate.
   - The brief as built: plan by second (hook, build, peak, reveal, end card), footage per shot (the capture
     file and its page URL), title styles and fonts used.
   - Music: every take made (count), the rank table (gate, bpm, key share, hit), which three you exported and
     why, the chosen take's hit against the reveal, whether ANY take turned into another song (say which, where).
   - GAPS: numbered, each "second X: wanted ..., the tools ..., worked round by ... / gave up". Include bugs
     with how to reproduce on a clean document.
   - Number of tool calls, and which steps took most of them.
   - Your own honest 1 to 5 on each rubric line (`queue/audits/2026-11-29-reel-lab-2/RUBRIC.md`) with the second.
     A separate judge will grade against Microsoft's own ads; be honest, not generous.

## Rules to build to

`docs/design/sizzle-reel-guidance.md` (measured from 16 launch films: hook about 8%, build about 55%, reveal at
about 74%, end card 4 to 5 s with the music falling, at most 4 words a card, nothing dead still). Batch 1's lessons
(`queue/audits/2026-11-28-reel-lab-1/README.md`): its weakest lines were the hook (open on something big and
moving, never blank) and footage (the UI must fill the frame, one thing per shot); type was small; the reveal
repeated a shot already seen. The recipe notes from batch 1 (`queue/audits/2026-11-28-reel-lab-1/BRIEF.md`,
"Recipe that is known to work") still apply: backdrop under footage via `add_track_below` + `move_clip`, crop and
scale keys, `add_title` / `add_text`, `set_transition`, `set_fade`; and its known bugs (trimming after a speed
change drops the speed; Delete takes time out of every track, so trim instead).
