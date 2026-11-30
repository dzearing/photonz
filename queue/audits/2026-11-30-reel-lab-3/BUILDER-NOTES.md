# Builder notes, 2026-11-30 afternoon (read AFTER BRIEF.md; these override it where they differ)

The coordinator built the three Copilot Cowork ads this afternoon; this is what worked and what broke.
Working example of a whole ad: /tmp/reellab3/6/ (lib.py, music.py, build_shots.py, build_type.py, measures.json,
look/) and /tmp/reellab3/8/. Copy their shape.

App: the probe is today's main, 0.26.0 at 33617a2ad (BRIEF.md's 0.25.0 is stale). Tool list:
/tmp/reellab3/tools/toollist-now.txt. Your own document only (new_video); never touch d1 to d7 or any other.

## Music
- The muffled/lurching arrangement is fixed (it landed this morning); peakSeconds arranged takes are allowed and
  were the best takes on every ad today. Make 2 arranged batches (peakSeconds = your reveal) and 1 to 2 single pass
  batches, takes 6 each, place false. make_music answers with ALL the takes in the document so far.
- Rank with /tmp/reellab3/tools/music_rank.py AND /tmp/reellab3/tools/keyfit.py (a second key reading: how many
  5 s windows fit the take's own main key; the 5 s best-key read splits a I-V progression into two keys). Report
  both. Reject a take whose windows mostly read minor (the user grades minor takes 1 of 5). Find the exact hit with
  librosa RMS around the reveal and the beat phase by folding onset strength (see the coordinator's numbers in
  /tmp/reellab3/6/measures.json); cut on that grid.
- Sound design: a riser /tmp/reellab3/sfx/riser.wav (2 s swell) ending on the reveal and an impact
  /tmp/reellab3/sfx/impact.wav (boom, 3 s) on it: add_clip each with seconds (they go on their own sound tracks),
  set_sound volumeDB -9 and -5 (softer for a calm ad), riser fadeIn 0.3, impact fadeOut 1.0.

## Picture: things that broke today and the workaround
- add_clip of a recording lands at its FULL length and cuts every later clip it covers BEFORE you can trim it.
  Always: run_command add_video_track once for a scratch track; add_clip onto the scratch track, trim, then
  move_clip onto V1 at its time. Round every time to 3 decimals and trim a clip 0.001 s short if move_clip says it
  would land over its neighbour. delete_empty_tracks at the end.
- The first add_shape (backdrop) makes a track ABOVE V1: run_command add_track_below V1, then move_clip the backdrop
  onto that new V2.
- Size a clip with set_layer x, y, width, height (no "frame" argument); crop with set_keys cropLeft/Right/Top/Bottom
  (percent of the layer) at the clip's start; shadow is {color, opacity, radius, x, y}.
- Push, wipe and other transitions BLINK on clips that are enlarged past the frame or cropped (filed as
  a-push-between-enlarged-or-cropped-clips-slides; ratio 5 to 59 on the blink bar). Use hard cuts on the beat.
- A still held as a clip (tools/still2clip.sh) or a near-still recording reads as dead: give EVERY shot a Linear
  scale push of 104 to 116 across its whole length (not an ease-out that stops), and keep set_keys inside the clip
  (a key past the clip's end is refused).
- Check every shot's first and last frames for loading spinners, blank pages, stray pointers, half-scrolled pages
  and a source's edge or seam showing; trim or reframe. The judge caught all of these today.
- Never open on an empty frame: the first word must be visible by 0.25 s (maskReveal or riseAndFade per word,
  stagger 0.2 to 0.35; slamIn words collide mid-flight).
- Text on light UI: dark ink; on a dark band: light. Where a line would sit on busy UI, crop the UI (cropTop or
  cropBottom) so the line sits on the backdrop band, or put the UI to one side (cropLeft/Right) and the line beside
  it. Vary the layout every beat; the product fills the frame on at least a third of the beats.
- The end: the user, 2026-11-30, on the OneDrive re-cut: "the onedrive logo at the end shows twice, and it's the
  wrong font (should be Segoe Sans) and the very end should have a microsoft logo like the m365 one does". There is
  no Segoe on this Mac, so do NOT set the product's wordmark in SF Pro: cut the product's own lockup out of its
  Microsoft reference film in ~/Movies/Photonz Sizzle Masters/brand-refs/<product>/ (ffmpeg a frame or a short
  clip of its end card; still2clip.sh for a frame), show it ONCE, then the Microsoft logo
  (/tmp/reellab3/6/clips/mslogo.mp4 is Microsoft's own four squares writing on, white on black, 2.5 s; or cut one
  from the product's own film). Avoid a white-to-black flip in the last seconds if you can (pick lockups whose
  backgrounds match, or put the logo on the same ground).
- No claim the product does not make on its own pages; read the product's page if unsure.

## Measuring
- python3 /tmp/reellab3/tools/export_measure.py <your folder> <reveal> <cuts comma list> exports takes A/B/C
  (needs <folder>/docid and <folder>/music/picked.json {"A":take,"B":take,"C":take} and
  <folder>/typebar_lines.json in the type bar's shape), runs blink, rank and the light type bar
  (/tmp/reellab3/tools/kinetic-type-bar-light.py, the right one for light grounds) and draws sheet.png.
- Then look: Read sheet.png and full frames of the hook, every cut you are unsure of, the reveal and the end; fix
  what is plainly wrong; re-run.

## Added after the judge (2026-11-30, batch 3 graded 4.5 average)
- Sound was the weakest line (2.1): the riser and impact laid at -9 and -5 dB sat 10 to 18 dB under the music
  and could not be heard. Lay them at 0 to +3 dB and check the level against the music in the export; add a click
  or pop on every on-screen tap, send, reaction and card entrance.
- Hook (2.75): four ads opened on an empty frame. Put something on frame 0: the product moving, or the first word
  already on screen. Never let slamIn words overlap mid-flight ("Oneask.").
- Motion (2.9): the long holds were the end cards (5 to 11 s of still lockup). End card 4 to 5 s, every card moving,
  the music falling under it, the Microsoft logo given 2 s.
- Keep every word and header inside the frame after its push: a push of 104 to 116 percent moves edges by up to
  150 px; check the LAST frame of each shot, not only the first.
- Read the source's own captions and dates (a demo's step labels, a summary dated before the story) and crop them out.
