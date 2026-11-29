# Sizzle reel benchmark, 2026-11-28: two agent-made reels and what held them back

Made by a go loop runner through the Photonz MCP tools alone, on the loop's probe app
(main `0cd452d1c`, 0.25.0). No hand edits in the app and no code written for either reel. The
agent used ffmpeg only to look (contact sheets of source recordings and of its own exports,
loudness, silence and cut detection) and a small calculator for crop and zoom numbers
(`framing-calculator.py`, arithmetic only). Every place it had to leave the tools is a gap below.

The reference board this is judged against is `queue/audits/2026-11-28-sizzle-board/` (20 official
launch films measured by script, 16 music-led), and the rules drawn from it are
`docs/design/sizzle-reel-guidance.md`.

## The reels

| Reel | Where to watch | Built at | Length |
| --- | --- | --- | --- |
| Photonz | Reels page: "Agent sizzle reel benchmark: Photonz" (`queue/reels/2026-11-29-agent-sizzle-reel-benchmark-photonz.mp4`) | 1920x1080, 30 fps | 45.85 s |
| Ghoztty | Reels page: "Agent sizzle reel benchmark: Ghoztty (1080p of a 4K edit)"; the 4K master is `~/Movies/Photonz Sizzle Masters/2026-11-28-ghoztty-reel-4k30.mp4` (141 MB, kept out of git) | 3840x2160, 30 fps | 45.8 s |
| Side by sides | `~/Movies/Photonz Sizzle Masters/2026-11-28-side-by-side-photonz-reel-vs-screen-studio-4.mp4` and `...-ghoztty-reel-vs-linear-agent.mp4` (our reel left, the reference right, our sound). Kept out of git because they contain the reference films | 1920x1080 | 45.8 s |

Frame rate is 30 because export is 30 today (the 60 fps work is p2). The Photonz reel has no 4K
version: see gap 5.

Both reels use one plan on a 128 BPM grid (one bar = 1.875 s): a title hook (2 bars), five framed
shots with eased push-ins on a dark backdrop with a drifting blurred glow (build), a kinetic line
("Now it moves." / "One glance."), a riser shot that pushes in hard, a 0.94 s gap, a montage drop
(half-bar cuts in the Photonz reel, whole-bar in the Ghoztty one), and an end card with a hit.
Music is Apple Loops from Electro House, all in C at 128 BPM: a pad intro, drums from bar 4, bass
and synth layers from bar 8, a snare roll and sweep into the gap, the anthem layer on the drop.

Measured on the exports (`photonz-reel-measures.json`, `ghoztty-reel-measures.json`):
silence 29.11 to 30.04 s in both (the gap, and the only one: loop seams no longer drop out); RMS
steps from about -35 dB (pad) to -31 dB (drums) to -19 dB (drop) in the Photonz reel.

## Blind score

A separate judge saw four films as F1 to F4 with no names: a 24-frame sheet, the hard-cut times and
the half-second loudness curve of each. Scores out of 10:

| Film | Hook | Product | Build | Crescendo | Type | Motion | Sound | End card | Overall |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Screen Studio 4.0 (reference) | 9 | 8 | 9 | 9 | 7 | 9 | 9 | 4 | 8 |
| Linear Agent (reference) | 4 | 7 | 3 | 3 | 9 | 8 | 3 | 8 | 6 |
| Photonz reel (agent) | 3 | 6 | 5 | 5 | 5 | 5 | 5 | 5 | 5 |
| Ghoztty reel (agent) | 3 | 3 | 4 | 3 | 5 | 3 | 4 | 7 | 3 |

The judge's one change for each agent reel: Photonz, "at the gap swap the empty frame for a hero
shot of the app and make the drop clearly louder (+4 to 6 dB, not +1.5)"; Ghoztty, "replace the raw
desktop and terminal captures with staged, legible close-ups of the one feature". It also read the
pixel-level zoom (a deliberate measurement shot) as a glitch, and the Photonz end card as fading
to "a washed-out ghost" (the backdrop and glow outlast the end card by 0.85 s: an editing slip).

Against the board's rules: reveal at 65% of the length (films: 74%), a silent gap (films dip about
13 dB, never silence), end card 3.75 s with no fall in the music (films: 4.5 s while the music
falls about 14 dB), the build slower than the drop (films: the build is the busiest section).

## Gaps, ranked by what they cost the reel

1. **No credible footage.** Every Photonz and Ghoztty recording in History is a bug-report clip of
   a full busy desktop. Readable panels need about 3x zoom of a 3456 px recording, which is soft,
   and the Ghoztty drop is mostly empty panes. The agent cannot record or drive the app it is
   showing. Covered by `an-agent-can-record-the-most-credible-moments-of` (finding logged there).
2. **Music is assembled by hand and cannot shape itself.** About 20 loop placements and 6 trims per
   reel, keys found by reading CAF metadata outside the tools, every sound on a new track (22 audio
   tracks), no fade or level on a sound, so no dip before the drop and no fall under the end card.
   Covered by `music-presets-that-build-a-library-of-scored-tra`,
   `music-drives-the-cut-photonz-finds-the-beats-bar`, `photonz-hears-the-beats-bars-and-build-of-any-mu`
   and `every-reel-feature-photonz-already-has-is-reacha` (findings logged).
3. **Framing a recording on a backdrop is about 8 calls and hand geometry per shot.** Crop keys are
   percent but undocumented; scale pivots about the uncropped clip, so a push-in on a cropped
   window drifts off it; the backdrop is a flat shape plus a blurred ellipse on extra tracks.
   Covered by `screen-recordings-sit-on-a-designed-backdrop-no` (logged).
4. **The agent cannot judge its reel, or see inside a source recording, with the tools.** It used
   ffmpeg for loudness, silence, cuts and contact sheets of the export, and still held a frame of a
   recording that had turned into macOS Mission Control (`ghoztty-source-turns-into-mission-control.png`).
   Covered by `an-agent-can-watch-its-own-video-and-tell-whethe` (logged).
5. **No 4K from a built edit.** Resize Image on a video changes only the canvas: the backdrop stays
   1920x1080 in the corner and keyed positions do not follow (`resize-image-on-a-video.png`); export
   can only shrink. Filed: `a-finished-edit-goes-out-at-4k-changing-a-video` (p1, this epic).
6. **Trim and Speed fight.** Trimming a 50% clip gives normal length, and Speed 50% then refuses with
   "needs a clip picked". Reproduced on a clean document. Filed:
   `trimming-a-slowed-or-sped-up-clip-keeps-its-spee` (p1, video-cutting).
7. **Delete takes time out of every track.** Deleting a 0.05 s piece of one clip shortened the
   backdrop on another track and pulled 20 music clips off the bar grid. Reproduced on a clean
   document. Folded into `option-delete-ripple-deletes-on-the-timeline-as`.
8. **Moves look digital.** No motion blur on keyed clip moves (only title pages have it), no spring
   curve. Covered by `motion-that-feels-like-apple-springs-speed-ramps` and
   `a-camera-for-the-whole-edit-drift-push-in-whip-p` (logged).
9. **Smaller reach gaps.** add_clip refuses sound files; export answers the document length, not the
   In to Out length it wrote; list_commands says Speed is ready when it refuses; PNG export of a
   video draws every layer at once. Logged on `every-reel-feature-photonz-already-has-is-reacha`.

Not a gap: lengthening a title page carries its exit animation with it; moving a clip carries its
keys; In and Out bound the export; Gradient Word and End Card read well at both sizes.

## Pictures

- `photonz-reel-contact-sheet.png`, `ghoztty-reel-contact-sheet.png`: one frame every 1.5 s of each export.
- `photonz-framed-colour-panel-5s.png`, `photonz-framed-blending-panel-9s.png`: the framed-shot look.
- `resize-image-on-a-video.png`: gap 5.
- `ghoztty-source-turns-into-mission-control.png`: gap 4, the source recording at 1.5 to 3.0 s.
