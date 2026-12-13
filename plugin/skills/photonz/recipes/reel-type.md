# Reels: words that hit, and the end card

A reel's message is its type. Type that reads as captions (one small line,
bottom centre, the same size, place and entrance every time) loses the
viewer. These are techniques for any words and any brand, not designs to
copy. Everything meant to be read is on screen, still and sharp, for its
reading time, and strong against what is behind it.

## Words in time

Words come from the product's own language and only claim what the film
shows: never an imperative pair ("Click it. Hear it."), "Your turn.", or a
feature the materials do not have. `add_text` with `seconds` and
`lengthSeconds` for every card, four words at most; cards one after another share one track by themselves. Set them as a
commercial does, never as captions: big, heavy, the key word set apart, a
different place and entrance each beat. `add_title` with a style from
`list_titles` for title pages and the end card, then make it the reel's own
with `restyle_title`: a `theme` in the brand's colours (`recording` takes them
from the footage under it), a `fonts` pair, `energy` punchy for a fast reel
and calm for a quiet one, and, when this film wants one, a moving
`background` (lightRays, liquidGradient, aurora and the rest) with
`backgroundSpeed` slowed to 40 to 70 under a still end card so it breathes.
Every title of one reel wears the same theme and fonts. For footage inside big
words, put the words on the track under the footage and `set_mask` the
footage `maskedBy` shape; a talking head on a green screen loses its wall with
`set_mask` `key` `color` (the wall's colour, read off a `video_frame`). Give
each part its own beat with `restyle_title` `part` (a name or number from the
title's `parts` in `read_document`): the headline `partIn` `kind` maskReveal
`by` word, the line under it a `delaySeconds` later, and `partHold` `kind`
push `amount` 3 on the end card so it keeps moving while it holds; `partOut`
is how it leaves. `intensity` sets how big the moves are,
`backgroundStrength`, `backgroundScale` and `backgroundShape` tune a moving
background (`showBackground: false` leaves the words over the picture), and
`sounds: true` lays the title's own whoosh and ticks under it. After
`add_title`, `read_document` names its words' layers; `set_layer` on one
gives it a weight, a key word, tracking or a reveal, and the title keeps them
when it lays itself out again.

## Type that hits

- **Size is the message.** On a 1080 frame the headline's capitals are at
  least 75 px (`fontSize` about 110 for SF Pro) and the hero line's at least
  130 px (`fontSize` about 190). Cap height is roughly 0.7 of `fontSize`.
- **Weight.** `weight: "black"` or `"heavy"` (or a number, 100 to 900) for the
  headline; `"light"` for a quiet second line beside it. Two weights a frame.
- **Tight and stacked.** Big type is set tighter: `tracking` -0.02 to -0.04;
  stacked lines `lineHeight` 0.9 to 1.0. Small labels go the other way.
- **The key word leads, when there is one.** `emphasis: [{"text": "<the
  word>", "color": "<accent>", "weight": "black", "scale": 1.3}]` sets one
  word apart: colour, weight, size or `fontName` (`New York` is the system
  serif). The last word in the accent colour is the move every reel reaches
  for, so it reads as a template: prefer weight, size or the serif, and colour
  a word at most once in a film.
- **Hollow for the loud word.** `hollow: true` (or a thickness, 0.02 to 0.06
  of the size) draws letters as outlines only, never a whole paragraph.
- **A ramp, sparingly.** `gradient: ["#...", "#..."]` runs colour through the
  letters, for a hero line, and `colorFlow` moves it (`settle` runs once,
  `flow` keeps going). Never on 3D type or the end card's name.
- **The message before the UI.** On a benefit beat, the line stands alone for
  half a second or more before (or after) the screenshot, never small under
  it. Move the type round the frame between beats, never the same place three
  lines running. On a light backdrop, land the line big on one side, then
  `set_keys` the product's `position` in from the far side on the next beat
  at about half `scale`, never under the words.
- **Words on an object stay on it.** Text on a pane, a box's face or a device
  rides with it through every move and the lens: check the most turned frame.
- **Every line comes in by its pieces.** `reveal` on `add_text` or `set_layer`:
  - `{"style": "maskReveal", "unit": "line"}` rises out of its own baseline,
    the premium headline entrance; `"unit": "word"` for a punchier one.
  - `{"style": "riseAndFade", "unit": "word", "curve": "Ease out back"}`
    words that pop and settle on a hit.
  - `{"style": "trackIn", "unit": "letter"}` closes up from wide spacing.
  - `{"style": "blurIn", "unit": "letter", "order": "random"}` sharpens out
    of a haze.
  - `{"style": "typewriter", "unit": "letter", "staggerSeconds": 0.04}`
    types a prompt.
  - `{"style": "slamIn", "unit": "word", "landSeconds": <downbeat>}` comes
    down onto the line from big, fast: the word that hits the drop.
  - `{"style": "popIn", "unit": "letter"}` grows each letter past its size
    and back; `{"style": "spinIn", "unit": "letter"}` turns each into place.
  - `{"style": "weightIn", "unit": "letter"}` brings each letter in thin and
    thickens it to its own weight; set the line heavy or black.
  - `"fromWeight"` on any style starts every piece at that weight and moves
    it to its own on the way in (`{"style": "slamIn", "unit": "word",
    "fromWeight": "thin"}`); `"fromWeight": "none"` takes it off.
  - `swingIn`, `flipUp`, `flyInFromDepth`, `tiltSettle` turn in depth; one
    per reel.
  `staggerSeconds` spaces the pieces (0.03 a letter, 0.07 a word), `order` is
  `forward`, `reverse`, `centerOut` or `random` (with `seed`).
- **On the beat.** `"landSeconds": <a beat from make_music's beats>` makes the
  last piece arrive on that beat; `"seconds"` starts it there instead. A
  different style for the hero line than the lines before it.
- **Alive after it lands.** `set_keys` scale 100 to 104 (or a small drift)
  over the hold. `set_keys` `tracking` (thousandths of the type size) from 0
  to 150 over the hold spreads a line as it breathes; 0 to 400 with opacity
  going out tracks it out as it fades.
- **Weight and width are dials.** The system face draws every weight from 100
  to 900 and every width from 50 to 150 percent: `stretch: 70` on `add_text`
  or `set_layer` sets a condensed headline, 125 an expanded one. `set_keys`
  `weight` from 300 to 900 thickens a word as it lands; `set_keys` `stretch`
  from 100 to 140 opens it out; `set_keys` `lineHeight` (percent of the size)
  from 90 to 140 opens a stacked headline. One dial per line.

Check each beat with `video_frame` on it and a quarter second before: the
words are in, whole and readable on the beat.

## The end card, and 3D type, rarely

Of ninety six launch film end cards studied, not one ends on extruded 3D
letters. They share a shape:
- **A small, crisp wordmark** (or the icon beside it), about a quarter of the
  frame across, on a plain or softly lit backdrop, with at most one short line
  or address under it. Never a word filling the frame.
- **One colour.** White, black or the brand's one colour; colourful logos keep
  their own flat colours. No gradient across the letters, no gloss.
- **Light and motion do the work.** A slow push in, a light that travels
  across, a few degrees of turn, the music falling away. It holds four or five
  seconds and keeps barely moving.
- **The link, when there is one, is read.** Strong against its backdrop (4.5
  to 1) and on screen for 2 s or more.

So the end card is flat by default: `add_text` (or the brand's logo) at about
a quarter of the width, `reveal` `maskReveal`, a slow `scale` key of 100 to 104
over the hold. Make it this film's own: the last beat's subject settles into
the mark's place or hands it its colour, the mark sits where the film has
been living, and the line under it is in the film's words. Reach for 3D only
when the name should read as an object, and keep it restrained:
- `extrude` `look` satin, brushed, glass or graphite on ONE solid colour.
  Never gloss, a gradient, or a round bevel on a heavy weight: puffy plastic.
- A regular to bold weight, not black: the chamfer needs room for its light.
- Barely turned: `set_layer` `swing` -14 to -6 and `tip` 4 to 8, settling
  over the hold rather than flying in from 70 degrees.
- Let the light sweep: two `set_light` keys over the hold (angle 50 to 140,
  altitude about 55) run a line of light along the chamfers.
