# Reels: footage, sound and the watch

The timeline half of a reel: recordings and stills, pointing the eye, time,
the finish, music, and watching it. What the film says and its form come
first (`recipes/reels.md`); each technique here works on any footage.

## The frame and the footage

`new_video` 1920 by 1080 (or the shape where it plays) with the length you
planned. A backdrop chosen for this film, never left on a habit: a dark or
flat fill, the product's own colour, a real room, or a moving `background`
with `add_clip` (Light Leaks, Liquid Gradient, Architectural Sketch, Aurora
and the rest) with `behind: true` and `lengthSeconds` the whole reel lays it
under every picture track in one call. For a flat or gradient fill,
`add_shape` a rectangle over the whole frame (`set_layer` `gradient` with two
or three brand colours and `gradientAngle` makes it a ramp), then
`run_command add_track_below` V1 (its answer's `addedTracks` gives the id) and
`move_clip` it there. Put each recording on with `add_clip` `seconds` and
`lengthSeconds` (it keeps that much of its start and covers nothing after),
then `trim` `fromSeconds` to its best moment; `set_layer` `cornerRadius` and
`shadow` float it above the backdrop. Check each answer's `replaced`: an
`add_clip` over a clip cuts it.
**Stills are pictures, never movies.** An art card, a dialog, a logo or an end
lockup as a PNG, JPEG or SVG goes on with `add_clip` `path` (a screenshot in
History by `historyIndex`), `seconds` and `lengthSeconds`: it lands over the
footage, fitted to the frame, and cards one after another share one row. Name
a picture `track` to cut it in between two recordings instead. Keep it alive:
`set_keys` a slow push on its scale, never a still held dead. A screen
recording never sits between black bars: `set_framing` once frames every
recording as a card on a moving backdrop (floating for a tilted, drifting
card), when a card is this film's form.

## Point the eye

`add_lens` `does: spotlight` round the one control that matters
(`shape: ellipse`, `dim` 60 to 75, `feather` 30 or more), for just the seconds it
matters. `run_command punch_in` or `add_zoom` push in on it; `apply_zooms`
follows the recorded clicks; `set_clip` `clicks: true` marks each click a
recording kept, in the brand's accent (`clickColor`, `clickSize`),
`clickStyle` ripple for a tap, pulse for a press that matters, spotlight to
dim the rest round it. A recording made with Keep Shortcuts shows each
shortcut as keycaps with `set_clip` `keycaps: true` (`keycapLook` dark or
light; `keycapPlace` auto keeps them off the clicks). To name a control while
the camera moves, pin a callout to it: `set_clip` `callout` (two or three
words), `calloutX`/`calloutY` (the spot as fractions of the recording),
`calloutSeconds`, `calloutDuration`, in the brand's accent with
`calloutColor` and one arrow-label style as `calloutChip`. Its tip stays on
the spot through zooms, moves and a lift. To lift a card, a field or a
control OUT of a recording (it floats forward with a soft shadow and a rim of
light while the rest dims, then settles back), draw a `spotlight` exactly
round it with `add_lens` (`radius` its own corner radius,
`seconds`/`lengthSeconds` the stretch it stays up, 2 to 4 s), then
`run_command lift_out` with that lens in `layers`. Two to five spotlights in
`layers` lift together as an exploded view, each at its own depth. Lift from
a recording filling the frame flat (no `set_framing`, zoom or keys on it).
**A pointer only where a person's action is the point.** `add_pointer` puts a
big glass pointer over a product shot that flies in turning, presses each
spot and sends a ring out: give `clicks` (`seconds`, `x`, `y`, the spot its
tip presses on the canvas, at least 0.45 s apart), or `fromClip` to make the
clicks a recording kept (`ripple` false for a quiet press). Each press lands
on a real control and the frames after it show the control answer; on a
turned window, aim where the button lands on screen. On a screen rebuilt as
pieces, `run_command click_it` instead (`recipes/reel-sets.md`).

## Time and the finish

`run_command set_speed` and `add_speed_stop` ramp a dull stretch (`set_clip`
`rampBlend` ramp glides between the speeds, hold jumps; `piece` names which
ramp); `freeze_frame` holds the reveal. A fade from `run_command set_fade`
lands softer on `set_clip` `fadeCurve` `Ease out`. Add, then `trim`, then
`set_speed`, and never trim a clip whose speed you changed: the trim reads the
wrong clock; to re-cut one, delete it and lay it again. A clip that fades in
from nothing at a cut, or a card faded to black before one, leaves blank
frames in the file: cut in at full. `add_clip` over a clip brings the new
clip's own sound back at full: silence it again. `set_layer` `opacity` runs 0
to 1, `set_keys` `opacity` 0 to 100. `remove_keys` leaves the layer at the
value it had at the playhead: `set_layer` the value you want right after.
`run_command add_color_grade` (then `set_keys` gradeContrast,
gradeSaturation, gradeTemperature on it; `read_document` gives its values
back in the same names) gives one look across every shot, and holds the
light steady from shot to shot unless the story changes it;
`run_command add_effect` grain then `set_effect` `amount` 10 to 20 takes the digital edge
off; glow on the end card's words; motion blur on anything that moves fast.

## Music and sound

Music sets the energy and the big moments follow it. `make_music` writes the
score to the reel's length: describe the mood, instruments and energy in
words ("bright, confident synths and claps that build"; for a product,
cinematic words such as strings, piano, brass swells and a quiet opening read
better than dance or trance words), and give `peakSeconds` where the reveal
or the end card starts, so its biggest moment lands there and it ends on the
reel's last frame. It opens held back, builds with a riser, hits on the bar
line nearest `peakSeconds`, and when there is room drops back to let a
feature breathe; put the quiet shots in its open and the reveal on the hit. A
calm reel with no big moment passes `steady: true`. Takes do not always hit
where asked: `list_music_takes` and `place_music` another take, or move the
moment to the take's hit. Never fake a hit by dipping the level and turning
it back up; bring a stem in on the beat. Any music on the timeline is heard:
`read_document` gives its `bars`, `beats` and `sections` on the video's clock,
every tool that takes seconds also takes `"bar 9 beat 1"`, and `run_command`
`cut_on_every_bar` (or `cut_on_every_beat`) cuts the picked clips, else every
clip but the music, on the music, inside the In and Out when both are set;
use it when this film's rhythm is cuts. Only when the music model is not set
up (its answer says so; Settings > Music downloads it once), `add_clip` a loop
with `seconds` 0 and `untilSeconds` the reel's end. **The ending is the
music's last word.** Once the person likes a take, never swap it to fix the
ending; ask first. Its final hit rings out where it lands; where not, it fades
down over two bars (answered as `fadeOutSeconds`). Then `set_sound`
`fadeInSeconds`, and a `level` that dips 10 to 14 dB under a voice, each
point's `curve` `Ease in out`. A voice over sounds finished with `set_sound`
`eq` (`lowCutHz` 80 to 100), `compressor` (`ratio` 3) and `noiseReduction`
light. Silence a recording's own sound with `set_sound` `volumeDB` -96. With
captions, `run_command duck_under_speech` lowers the music under the voice,
and `set_captions` dresses them for a reel: `style` boldPop or karaoke,
`show` oneWord or twoWords, a `wordColor` in the brand's accent, `size` 60 or
more on a 1080 frame. A muted film's time comes from the picture and words.
**Sound effects belong to the music.** Use few: the reveal, a send, a press
that matters, a change of scene, never every tap. `add_sound_effect` cuts each
from the music under the video, in its key, never the same twice, at its level
against the song: `kind` tap (a press, a send), whoosh (a cut: it peaks on
`seconds`), riser (it ends on `seconds`) or hit (the reveal). Lay the music
first. Never `make_music` an effect or synthesise a beep or noise burst; a
title's `sounds: true` cuts its whoosh and taps from the music too.

## Watch it, every time

After every meaningful change (a cut moved, music placed, titles retimed, a
transition or a camera move), `watch_video` the whole reel or the stretch you
changed (at most 120 s a call), and fix each line of its `problems` before you
export. Stills cannot show what it measures: a frame that stutters or jumps,
letters that jitter, blank or flashing frames, a transition that blinks, cuts
and lines of type off the beat, a line gone before it can be read or too faint
over what is behind it (3:1 at its worst tenth for display type), and the
sound: silent stretches, clipping, loudness against -14 LUFS, whether the
music rings out or is cut off, and whether the sound lifts on the reveal
(`revealSeconds`, else a marker named Drop or Reveal). Its sheet shows the
frames that matter, so look at it. A finding that is the design (a dark beat
between two lines) may stay; say why in your notes. Never leave Photonz for
ffmpeg to judge a reel: if `watch_video` cannot measure something, say so.
Then `contact_sheet` the whole reel, `video_frame` the hook, the peak and the
end card, and `read_document` for each clip's `sound`, `fade`, `speeds`,
titles and the `camera`; run the floors in `recipes/reels.md`; fix, then
`export` mp4 and `run_command save_as` a `.photonz`. Check the exported file
too: `watch_video` on the export (`open_document` it) catches a held or black
frame the edit does not show; judge hard cuts on the document.
