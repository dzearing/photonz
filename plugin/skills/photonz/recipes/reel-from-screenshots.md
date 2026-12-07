# A reel of an app from its screenshots

About six calls. For what this leaves out (a recording, pieces that move on
their own, a device) read `recipes/reels.md`.

**Plan first, in a few lines of writing, before any call:** who sees it and
where; the one thing they should come away with; the three to five features
that prove it, in an order that builds. Read every screenshot. For each
feature pick the part of a screenshot that shows it: one panel, dialog, list or
sidebar FULL of real content. A whole desktop reads as nothing; an empty pane
reads as a dark slab. Words: a headline of four words or so, a line under it.

1. `list_music_presets` and pick the one whose mood fits the message.
2. `make_reel` in ONE call: `shots` in story order, each with its `path`, a
   `focus` box, `headline`, `line`, and `clicks` on the control the feature is
   about. Say `units: "fraction"` and give every box and click as fractions of
   the screenshot's width and height (0 to 1, read off what you see), so its
   real size never matters. `seconds` for the whole reel (a 30 s reel holds
   five or six beats and the end card), `music` (the preset's id), `backdrop`
   (a moving one: Aurora, Light Rays, Liquid Gradient, Energy Streams...),
   `end` (`text` the product's name, `subtitle` its one line), and `handover`
   on the one or two beats where the story turns (`whipPan`, `zoomThrough`,
   `lightSweep`); every other cut stays plain. Beats take turns right and
   left; give the widest feature `side: "center"` (words above it) so the
   rhythm breaks once, and let the last feature be the biggest. It makes the video, lays the
   beats end to end and cuts them on the music's beats, stands each part on a
   lit set, moving through its beat, sets the words, aims the pointer, and
   adds the end card.
3. `watch_video` the reel it answers with, and fix each line of its
   `problems` with the one tool that changes that part (`set_layer` on a
   beat's words or picture by the ids in the answer, `trim`, `set_transition`,
   `restyle_title`). Do not rebuild a beat that only needs one change.
4. `export` the MP4 where the person asked, and `run_command save_as` the
   `.photonz` beside it so it can be reopened and changed.

`add_shot` is the same beat on its own, for adding or replacing one later.
