# Reel lab batch 1: shared brief for each reel builder

You make ONE sizzle reel through the Photonz MCP tools (`mcp__photonz__*`, load them with ToolSearch,
e.g. `select:mcp__photonz__new_video,mcp__photonz__add_clip,...`). These tools drive the loop's probe app
(Photonz Probe, 0.25.0, today's main). Four other builders are working in the SAME app at the same time,
each in their own document, so:

- Create your document with `new_video` (width 1920, height 1080, seconds = your length) and note its id.
  ALWAYS pass `document: "<your id>"` on every call. Never touch another document, never undo in one.
- Never open, build, kill or relaunch "Photonz Dev". Never run Scripts/build-app.sh. If the probe app dies
  (tools error with no app), say so in your report and stop; do not relaunch anything.
- The reel must be built ONLY through the MCP tools. ffmpeg/ffprobe are allowed ONLY to look: thumbnails of
  source recordings, reading a loop's tempo/key (`ffprobe -show_format` on a .caf, or `mdls`), and measuring
  your own export. Never edit or re-encode the reel outside Photonz. Every place you wanted to do something
  and the tools could not (or only by a workaround) is a GAP: write it down with the second of the reel it
  affects as you go.
- Do not write code in the repo. Work files go in /tmp/reellab/<your reel number>/.

## The rules to build to

Read `/Users/dzearing/git/photonz/docs/design/sizzle-reel-guidance.md` first (measured rules from 16 launch
films: hook about 8%, build about 55%, peak, optional dip (not silence) before the reveal at about 74%,
end card 4 to 5 s with the music falling, at most 4 words a card, small type, nothing dead still).
The board is `queue/audits/2026-11-28-sizzle-board/README.md` (read only your two references' sections).
Reference contact sheets: `~/Library/Caches/photonz-sizzle-refs/sheets/<id>_sheet1.png` (look at your two).

## Recipe that is known to work (learned 2026-11-28)

- Backdrop: `add_shape` rectangle 0,0,1920,1080 lands on a NEW track ABOVE everything. To put it under the
  footage: `run_command add_track_below {track: <V1 id>}`, then `move_clip` the shape onto that new track.
  A shape's length follows what is on the timeline when it is made; `trim` with toSeconds sets how long it
  lasts (on a shape, times count from its own start). A soft glow = an ellipse with `set_keys blur`.
- Framing a recording: `add_clip path:<abs path> seconds:<start> track:<id>`; `trim` fromSeconds/toSeconds
  are on the recording's own clock. `set_layer cornerRadius 24, shadow {opacity .5, radius 40, y 20}`.
  `set_keys scale` (percent) with `curve: "Ease in out sine"` for a slow push; crop with cropLeft/Top/Right/
  Bottom keys (percent of the recording). Scale pivots about the uncropped clip, so a push-in on a cropped
  window drifts: compensate with position keys or avoid it.
- Words: `add_title` (styles from `list_titles`) for title pages and cards, or `add_text` + `set_keys`
  opacity/position/blur/scale for type you animate yourself. `run_command animate_in {kind, layers}` exists.
- Transitions: `set_transition` on a cut (`read_document` lists cuts). Clips on different tracks do not make
  a cut; fades on pictures/titles: `run_command set_fade {end, milliseconds, layers}`.
- Music: Apple Loops under `/Library/Audio/Apple Loops/Apple/<genre>/`. `run_command add_media_at_playhead
  {path, seconds}` puts each loop on a new audio track. Read tempo/key first so loops agree. A sound has NO
  level or fade an agent can set (known gap); `run_command section {operation: lowerVolume...}` needs an
  In/Out (`set_in`/`set_out`) and picked clips; try it if you need a dip.
- Known bugs, avoid: trimming a clip after a speed change drops its speed; Delete of a piece takes time out
  of every track (use trim, not delete); `export` answers the document length, not In to Out.
- Look often: `video_frame` (maxSize 640) and `contact_sheet`. Keep image calls few, they are costly.

## When the reel is done

1. `export` format mp4, size 1080p, quality high, path `/tmp/reellab/<n>/reel.mp4`. Set In/Out first only if
   the document runs longer than the reel.
2. Measure with ffmpeg/ffprobe: duration; a 24-frame contact sheet (`/tmp/reellab/<n>/sheet.png`, one frame
   every length/24 s, scale 320 wide, tile 6x4); hard-cut times
   (`ffmpeg -i reel.mp4 -vf "select='gt(scene,0.3)',showinfo" -f null -` and read pts_time); half-second RMS
   loudness (`ffmpeg -i reel.mp4 -af astats=metadata=1:reset=22050...` or `ebur128`, any method, say which);
   silences (`silencedetect=n=-40dB:d=0.2`). Save the numbers in `/tmp/reellab/<n>/measures.json`.
   Look at your sheet with the Read tool and fix what is plainly wrong before you finish (one pass).
3. Report back, in this shape, short:
   - Document id, export path, duration, frame rate.
   - The brief as built: plan by second (hook, build, peak, gap, reveal, end card), footage used per shot,
     loops used with tempo and key, title styles used.
   - GAPS: a numbered list, each "second X: wanted ..., the tools ..., worked round by ... / gave up". Include
     bugs (wrong frames, clipped text, sound gaps, crashes) with how to reproduce on a clean document.
   - Number of MCP calls made, roughly, and which steps took the most of them.
   - Your own honest 1 to 5 on each rubric line (hook, footage presentation, motion quality, type,
     transitions, music fit and build, sound design, pacing against the music, colour and finish, ending)
     with the second it is seen at. A separate judge will also grade; be honest, not generous.
