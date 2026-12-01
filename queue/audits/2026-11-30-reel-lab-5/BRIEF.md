# Reel lab batch 5: the builder brief

You build ONE private spec ad (Google, YouTube or Nike) through the Photonz agent tools, to batch 4's finish or
better. It is a SPEC AD, not made by or for the brand, and it must never be published or committed: the repo is
public. Read, in this order, and treat later files as overriding earlier ones:

1. `queue/audits/2026-11-30-reel-lab-3/BRIEF.md` (batch 3's builder brief: tools, music gate, measuring, report).
2. `queue/audits/2026-11-30-reel-lab-3/BUILDER-NOTES.md` (every pitfall batch 3 found and the judge's lessons).
3. `queue/audits/2026-11-30-reel-lab-4/BRIEF.md` (batch 4's changes) and the "For batch 5 (lessons)" list at the
   end of `queue/audits/2026-11-30-reel-lab-4/README.md`.
4. `Scripts/reel-sfx/README.md` (how sound effects are made now) and its worked example
   `queue/audits/2026-11-30-reel-sound-effects-that-belong-to-the-music-vari.json`.
5. `queue/audits/2026-11-30-reel-lab-5/ADS.md` (your ad's row) and `REFS-<brand>.md` (two of the brand's own
   films, facts, footage, lockups, the type face, three conceits).
6. This file.

Where the older briefs say Microsoft, read your brand; where they say `/tmp/reellab3` or `/tmp/reellab4`, read
`/tmp/reellab5` (the tools are copied to `/tmp/reellab5/tools/`; a whole worked ad is still `/tmp/reellab3/6/`, and
batch 4's scripts are in `~/Movies/Photonz Sizzle Masters/reel-lab-4/<n>/`).

## What is different in batch 5

- **Folders.** Your working folder is `/tmp/reellab5/<n>/` (n = 1 Google, 2 YouTube, 3 Nike). Footage and lockups
  are in `/tmp/reellab5/refs/<brand>/clips/`. Masters at the end: `~/Movies/Photonz Sizzle Masters/reel-lab-5/<n>/`.
- **The app.** The probe is today's main, 0.26.0 at 63b69f43d. You are the only builder in the app. Make your own
  document with `new_video` and pass `"document"` on every call. Call the tools with
  `node /Users/dzearing/git/photonz/Scripts/mcp-call.mjs <tool> '<json>'` from `/Users/dzearing/git/photonz`.
  Never build, launch, kill or relaunch any Photonz app; if the tools say nothing is listening, wait 30 s, try once,
  then stop and say so.
- **Type face.** Your brand's open face, installed on this Mac for this batch (REFS and the coordinator's note in
  your prompt name the exact `fontName` and weights). Never set the brand's name or slogan lockup as type: the
  lockup is cut from the brand's own film, shown ONCE, at the end.
- **The end.** No parent logo this batch: the end card is the brand's own lockup (moving, or pushed 104 to 110 if
  the film's lockup is still), 2 to 3 s, after a last line or the last product shot, the whole end 4 to 5 s with
  the music falling under it, about 1 s tail. No hard cut to a different ground in the last seconds: pick the
  lockup variant whose ground matches the shot before it.
- **Make it gorgeous.** The user on batch 3: "so gross and bland that it would turn customers away from the
  product." Pick footage whose content is beautiful, crop away bland or empty parts, never hold a dull frame.
- **Sound effects that belong to the music.** Follow `Scripts/reel-sfx/README.md` exactly: few (the reveal, a send,
  a press that matters, a scene change; at most one per bar outside the riser and hit), never the same sound twice,
  cut from the chosen take with `derive.py`, voiced, levelled and limited with the music by `score.py` into one
  `score.wav` that you `add_clip` in place of the music; measure the export with `measure.py`. Every measure inside
  its bar, in your report. Batch 4's ffmpeg clicks, pops and `/tmp/reellab4/sfx` riser and impact are retired;
  never a synthesised sine, click or noise burst.
- **Music.** Photonz's own `make_music` only, one song per ad. Your genre is fixed by ADS.md. Word the very first
  prompt for ONE key ("sunny D major throughout, no minor chords" for a major genre; for Nike's tense "one minor key
  throughout, D minor, steady pulse, no horror strings, no dissonant stabs") because heroic epic took 334 takes and
  epic 234 when the key was left to chance. At least 18 takes, at least one batch arranged to your reveal
  (`peakSeconds`) and one single pass batch. Rank with `music_rank.py` AND `keyfit.py`. Clarity: the user hated
  every take whose sound went "muffled" then "full blast" ("you add elements, you don't reduce volume and muffle
  it"): reject a take whose brightness or level jumps between sections. Your two best takes go on the Listen page.
- **Loudness before the judge.** Each export reads -14 to -16 LUFS integrated (`ffmpeg -i ad.mp4 -af ebur128 -f
  null -`), the hit still 2 to 3 dB over the music round it.
- **ffmpeg reads exported sound 0.044 s late.** Subtract 0.044 s from any ffmpeg reading of an export's audio;
  never shift sound in the edit to match ffmpeg.
- **Check every cut** for a one-frame gap or flash after any re-trim, and every line's last frame for a word pushed
  out of frame or sliding over an edge.
- **Hard cuts by default** (pushes between enlarged or cropped clips still blink); you may try one other transition
  and keep it only if the blink bar passes.
- **Private.** Nothing you make goes in the git repo. Never run `reel-add.mjs` or `listen.mjs`, never `git`
  anything; the coordinator posts the reels and the Listen round.

## Report (under 600 words)

As batch 3's brief says, plus: which conceit you built and why; document id; the three exports' paths
(`/tmp/reellab5/<n>/ad-takeA.mp4`, B, C) and the same copied to the masters folder; `measures.json` path; the
LUFS of each export; the effect measures from `measure.py`; the two takes for the Listen page (their wav paths and
one line on how they differ to the ear); gaps (numbered, with the second) and bugs with a reproduction on a clean
document; your honest 1 to 5 per rubric line.
