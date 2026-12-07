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
   five or six beats and the end card), `music` (the preset's id),
   `backdrop` (a calm one; Aurora when left out: busy ones like Energy
   Streams read as a screensaver), `end` (`text` the product's name,
   `subtitle` its one line), and `handover` on the one or two beats where
   the story turns (`whipPan`, `zoomThrough`, `lightSweep`). Leave `side`
   out: beats take turns right, left and `close` (big, running off the
   bottom), a wide strip goes `center`. A beat of 3.2 s or more fades its
   words and dives the camera in on its FIRST click, so make that click the
   detail worth filling the frame (`dive: false` holds).
3. `watch_video` the reel it answers with, and fix each line of its
   `problems` with the one tool that changes that part (`set_layer` on a
   beat's words or picture by the ids in the answer, `trim`, `set_transition`,
   `restyle_title`). Do not rebuild a beat that only needs one change.
4. `export` the MP4 where the person asked, and `run_command save_as` the
   `.photonz` beside it so it can be reopened and changed.

`add_shot` is the same beat on its own, for adding or replacing one later.
