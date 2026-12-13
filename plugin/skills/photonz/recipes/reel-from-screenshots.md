# A reel of screens beside their words, with make_reel

Read `recipes/reels.md` first: this page is one form, chosen there for a
reason, never the default because the materials are screenshots. About ten calls: a written plan, `make_reel` built from it, one touch that
makes it this film's own, a look, the export. For a recording, pieces that
move on their own or a device, read `recipes/reels.md`. Load tools in ONE
search: `make_reel`, `set_layer`, `set_camera`, `restyle_title`,
`watch_video`, `contact_sheet`, `video_frame`, `undo`, `export`, `run_command`
(make_reel names the card styles itself).

**make_reel's defaults are the reel every agent makes**, and a second take
that is the same film. Every choice comes from your plan instead. Its layout (a
screen on a card beside a headline, a moving backdrop, beat after beat) is the
film agents have made for every app so far, so it is a form to argue for, not
to fall back on: `form` says what this film would lose in any other form.

**1. Plan in writing, before any call.** Read every screenshot, then write
`reel.storyboard.json` beside where the export will go:
- `who`: who sees it, where, sound on or off, whether it ends or repeats.
- `oneThing`: what they should believe or do afterwards.
- `idea`: the one thread the film follows (a task carried through, a doubt
  answered, the familiar turning new), and two you turned down and why.
- `form`: why this film is a make_reel film, and the forms you weighed.
- `beats`, as many as the story has turns, each long enough to read its words.
  Take a screenshot apart into two or three beats where it carries more than
  one thought: the panel, the one control or value the line is about, its
  result. Each: `shows` (a panel, dialog, list or region
  FULL of real content; a whole desktop reads as nothing, an empty pane as a
  slab), `side`, `seconds` (the card keeps 2 to 4 s), `words` only on a beat
  that opens a thought, about every other one (a headline of about four words
  in the product's own language, a line under it), `handover`, `why`.
- `opening`, `ending` and `look` (backdrop, music, text colour, and why).

No reel habits in the words: imperative pairs ("Open a tab. Draw."), "Your
next idea", "in one click", "Your turn."

**2. Choose every knob from the plan.**
- `focus`: just the part the line is about (a panel, a few rows), a third to
  half the width (a whole page is narrowed about its click).
- `side`: `left` or `right` for a panel beside its words, `center` for a
  wide strip or a before and after, `close` (big) for a detail, at most one
  beat in four, never a small dialog.
- `backdrop`, chosen for this film and different from the last one you
  made: Architectural Sketch (paper), Light Leaks (warm), Color Bubbles
  (playful), Aurora (calm, and the one every reel reached for, so only when
  calm is the point); Liquid Gradient, Light Rays, Particles or Energy
  Streams read busy behind a page; `none` is a black void, which needs light
  of its own. `textColor` dark on a light one.
- `music` by mood: `energetic`, `epic`, `tense-epic`, `dance`, `fun`,
  `electronic`, `trance`, `dubstep`, `drum-and-bass`, `ambient`
  or `"none"` for a muted film.
- **Every turn of the story moves in space, never slide to slide.** Inside
  one thought (a panel to its detail, a press to its result) a plain cut, the
  two `focus` boxes sharing a shape or a `side`. Where the thought turns, a
  `handover` named for what the screens do: `whipPan` (sideways to another
  place), `pushInDepth` or `doorway` (a level deeper), `zoomThrough` (into
  another screen the control opens; a detail of the same screen is a plain cut), `slide` (along a row), `circleReveal` (out
  of a round thing), `lightSweep` (the light turns), `flash` (a hit),
  `dissolve` (time passing). Three to six a film: ONE kind is this film's
  signature, chosen from its idea, at two or three of the biggest turns; the
  rest once each, never one kind twice running. A `set_camera` whip across a make_reel
  cut shows the backdrop's edge; use these.
- `end`: the name and a line in the film's words, a `style` that fits (not
  the first), and its `theme` and `background` in the same call if the card
  needs its own look (never restyled after), for an introduction; the action
  to take for people who have it; none for a film that loops.
- `dive: false` on a beat that should hold for reading; `units: "fraction"`
  for every box and click as fractions of the screenshot.

**3. `make_reel`** in ONE call: `shots` in story order (`path`, `focus`,
`headline`, `line`, `clicks`, `side`, `lengthSeconds`, `handover`),
`seconds`, `music`, `backdrop`, `end`. `clicks` only on a beat where a
person's action is the point, on a real control that answers; a beat with
none dives on its `focus` once the words are read. It answers the `problems`
`watch_video` finds in it.

**4. Make it this film's own** with ONE of these where the idea lives, not
on every beat (`recipes/reel-sets.md` and `recipes/reel-type.md` have the detail). Beats already dive, so
a `set_camera` move only on a `dive: false` beat or the end card. One line
held across two beats (`add_text` spanning both); the peak's headline set apart ("Type that hits" in `recipes/reel-type.md`); `set_light` swung
across the reveal; a `spotlight` `add_lens` on the control a muted viewer must
find.

**5. Look, as the viewer.** Fix the `problems` a viewer would notice (words
hard to read or gone too soon, a blank or flashing frame, the sound) with the
one tool for that part (`set_layer` by the ids make_reel answered, `trim`,
`set_transition`, `restyle_title`); a line a tenth of a second off the beat
is not worth a call. Then `contact_sheet` the film and write in a sentence
what it told you, as the viewer in `who`; if that is not `oneThing`, fix the
beat that misleads. Then the floors in `recipes/reels.md`.

**6. `export`** the MP4, and `run_command save_as` the `.photonz` beside it.

**Another take** reads the earlier storyboard and changes the idea, opening,
ending, order, backdrop, form and handovers.

`add_shot` adds or replaces one beat later.
