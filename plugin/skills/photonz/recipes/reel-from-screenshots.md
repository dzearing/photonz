# A reel of an app from its screenshots

About ten calls: a written plan, `make_reel` built from it, a touch or two that
make it this film's own, a look, the export. For a recording, pieces that move
on their own or a device, read `recipes/reels.md`.

**make_reel's defaults are the reel every agent makes**: the same backdrop,
the same turn of screens, the same handovers and end card, and a second take
that is the same film. Every choice comes from your plan instead.

**1. Plan in writing, before any call.** Read every screenshot, then write
`reel.storyboard.json` beside where the export will go:
- `who`: who sees it, where, sound on or off, whether it ends or repeats.
- `oneThing`: what they should believe or do afterwards, in a sentence.
- `idea`: the one thread the film follows (a task carried through, a doubt
  answered, the familiar turning new), and two you turned down and why.
- `beats`, two to six, each needing the one before: `shows` (one panel,
  dialog, list or region FULL of real content; a whole desktop reads as
  nothing, an empty pane as a slab, one screen under two headlines as a
  slideshow), `side`, `seconds` (the beats that matter get the time, leaving
  3 to 5 s for an end card), `words` (a headline of about four words in the
  product's own language, a line under it), `handover` (the way in: the
  device first, "cut on the action", "match", "word holds", "camera
  continues" or a make_reel kind, then its reason) and `why`.
- `opening`, `ending` and `look` (backdrop, music, text colour, and why).

No reel habits in the words: imperative pairs ("Open a tab. Draw."), "Your
next idea", "in one click", "Your turn." A line that names an action has its
click on that control.

**2. Choose every knob from the plan.**
- `side`: `left` or `right` for a panel beside its words, `center` for a wide
  strip or a before and after, `close` (big, off the frame) for at most one
  beat: a screenshot pushed past its size goes soft and loses its edges.
- `backdrop`, quiet, since the product is the subject: `none` with the lit set
  (a studio), Liquid Gradient or Light Rays (calm), Light Leaks (warm), Color
  Bubbles (playful), Architectural Sketch (paper), Aurora (dreamy), Particles
  or Energy Streams (a burst). Grid Horizon is a retro synthwave floor and
  sun, only for that era. `textColor` dark on a light one.
- `music` from `list_music_presets` by mood; `"none"` for a muted film.
- **Handovers come from the screens, most with no transition**: find what the
  last frame of one beat and the first of the next share. The press and its
  result: a before and an after capture as two beats running with the same
  `focus` and `side`, `dive: false` and the click on the control in the
  first, a plain cut onto the result. A match: one shape put in the same spot
  by the two `focus` boxes. A line held across both (step 4). The camera
  carrying across the cut (step 4). A make_reel `handover` kind only for a
  turn a device suits, one in 30 s, two in longer, named for what it does:
  `circleReveal` (grows out of a round thing), `doorway` or `pushInDepth`
  (a deeper level), `slide` (along a row), `flash` (a hit), `dissolve` (time
  passing), `lightSweep` (the light turns), `zoomThrough` (into the very
  control the next beat is inside), `whipPan` (sideways to another place).
  Every reel reaches for `zoomThrough` then `whipPan`; use them only when
  that is literally what the screens do.
- `end`: the name and a line in the film's words, a `style` from
  `list_titles` that fits (not the first), for a film that introduces the
  product; the action to take for people who have it; none for a film that
  repeats, whose last beat leads back into its first.
- `dive: false` on a beat that should hold for reading; `units: "fraction"`
  for every box and click as fractions of the screenshot (0 to 1).

**3. `make_reel`** in ONE call: `shots` in story order (`path`, `focus`,
`headline`, `line`, `clicks`, `side`, `lengthSeconds`, `handover`),
`seconds`, `music`, `backdrop`, `end`.

**4. Make it this film's own** with one or two of these where the idea lives,
not on every beat (`recipes/reels.md` has the detail): a `set_camera` `move`
(`pushIn` on the moment that matters, `whipLeft` centred on a cut, `orbit`);
one line held across two beats (`add_text` spanning both, `headline` left out
of each); the peak's headline set apart ("Type that hits"); `set_light` swung
across the reveal; a `spotlight` `add_lens` on the control a muted viewer must
find.

**5. Look, as the viewer.** `watch_video` and fix each of its `problems` with
the one tool that changes that part (`set_layer` on a beat's words or picture
by the ids make_reel answered, `trim`, `set_transition`, `restyle_title`).
Then `contact_sheet` the film and write in a sentence what it told you, as the
viewer in `who` knowing nothing; if that is not `oneThing`, fix the beat that
misleads.

**6. `export`** the MP4, and `run_command save_as` the `.photonz` beside it.

**Another take** reads the earlier storyboard first and changes the idea, the
opening, the ending, the order, the backdrop and most handovers.

`add_shot` is one beat on its own, for adding or replacing one later.
