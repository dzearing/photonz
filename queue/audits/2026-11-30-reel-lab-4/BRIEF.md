# Reel lab batch 4: the builder brief

You build ONE private spec ad for a Microsoft product through the Photonz agent tools, to batch 3's finish or
better. Read, in this order, and treat later files as overriding earlier ones:

1. `queue/audits/2026-11-30-reel-lab-3/BRIEF.md` (batch 3's builder brief: tools, music gate, measuring, report).
2. `queue/audits/2026-11-30-reel-lab-3/BUILDER-NOTES.md` (every pitfall batch 3 found and the judge's lessons).
3. `queue/audits/2026-11-30-reel-lab-4/ADS.md` (your ad's row) and `REFS-<product>.md` (two Microsoft films,
   facts, footage, three conceits).
4. This file.

## What is different in batch 4

- **Folders.** Your working folder is `/tmp/reellab4/<n>/` (n = 1 to 5 from the ad number 4.n). Footage, lockups and
  Microsoft logo clips are in `/tmp/reellab4/refs/<product>/clips/`. Tools are copied to `/tmp/reellab4/tools/`
  (the batch 3 copies in `/tmp/reellab3/tools/` still work; `export_measure.py` uses them). Sound effects:
  `/tmp/reellab4/sfx/` (riser.wav, impact.wav). The working example of a whole ad is still `/tmp/reellab3/6/`.
  Masters at the end: `~/Movies/Photonz Sizzle Masters/reel-lab-4/<n>/`.
- **The app.** The probe is today's main, 0.26.0 at 83a154a0f (the flowing Gradient Word title landed today: a
  title whose colours keep flowing, with Colors, Speed and Direction knobs; `list_titles` names it). You are the
  only builder in the app; document d1 is a scratch font test, leave it alone. Make your own with `new_video`.
- **Type face: Selawik.** Every line you set uses `"fontName": "Selawik"`, Microsoft's own open source stand-in
  for Segoe UI, installed on this Mac today. Weights 300, 400, 600 and 700 exist (900 draws as 700). The user on
  batch 3, 2026-11-30: "The display text isn't Segoe Sans so it feels foreign." Microsoft's films set headlines in
  semibold, not black: use 600 for headlines, 700 for the one hero word, 300 or 400 for a quiet line. Never set
  the product's name as type: its lockup is cut from Microsoft's film (`lockup*.mp4` in your clips folder), shown
  ONCE, then the Microsoft logo.
- **Make the product look gorgeous.** The user on batch 3's Cowork C: "The powerpoint shown is so gross and bland
  that it would turn customers away from the product." Pick footage whose content looks beautiful; crop away bland
  or empty parts; never hold a dull screen.
- **Sound design you can hear.** Lay the riser and impact at 0 to +3 dB (batch 3's -9 and -5 were inaudible), then
  check in the export that the impact peaks above the music at the reveal. Add a short click or pop under every
  on-screen tap, send, card or sticker landing: Photonz has no sound effects library, so you may make short source
  sounds as wav files (ffmpeg `aevalsrc` or `sine` with a fast envelope, 20 to 80 ms; or a whoosh from filtered
  noise, 0.3 to 0.6 s) under `/tmp/reellab4/<n>/sfx/` and `add_clip` them on their own sound tracks; note it as a
  gap ("no sound effects in Photonz") once in your report. Keep effects in the song's register; a click must never
  be louder than the impact.
- **Never open on an empty frame; never hold a still lockup more than 2.5 s.** End card 4 to 5 s in all:
  the product's lockup (moving, 2 to 2.5 s), then the Microsoft logo (2 s), the music falling under both.
- **No hard cut to a different ground in the last seconds** if you can avoid it: pick the lockup and Microsoft logo
  variants whose grounds match (the research cut several).
- **Every shot moves.** Linear scale push of 104 to 116 across the whole shot, or real UI motion; check the last
  frame of each shot for words pushed out of frame.
- **Cuts on the music.** Reveal on the take's hit, cuts on beats and whole bars. Hard cuts are the default (pushes
  between enlarged or cropped clips still blink, `a-push-between-enlarged-or-cropped-clips-slides`); you may try
  one other transition where it fits, and keep it only if the blink bar passes.
- **Music genre is fixed by ADS.md.** Major key only (no tense genre in this batch). At least 18 takes, at least one
  batch arranged to your reveal (`peakSeconds`) and one single pass batch. Rank with `music_rank.py` AND `keyfit.py`
  and report both.
- **Private.** Nothing you make goes in the git repo. Never run `reel-add.mjs`, never `git` anything; the
  coordinator posts the reels.

Report as batch 3's brief says (under 600 words), and add: which conceit you built and why, the three exports'
paths, `measures.json` path, and the two takes you would put on the Listen page.
