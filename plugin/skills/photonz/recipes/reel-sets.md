# Reels: a built set in 3D

For a film whose form (`recipes/reels.md`) wants a set: screens taken apart
into pieces, a camera moving through depth, real light, glass and solids.
Use as much of it as the message needs and no more.

## Pieces, shots and clicks

`run_command rebuild_as_pieces` (`layers` [a still's clip]) turns a screen
into panels, cards, controls and real text lined up with the capture
(`read_document` names them). Only a picture is rebuilt, never a recording,
and a whole-window capture brings its chrome as pieces too: crop first or
`simplify_pieces` it away, and look at a frame. `pull_apart` parts every
level in depth (a panel's rows leave it), so lift one card whole by keying
its own `depth` and `scale`; `put_back_together` flattens the set.
`run_command compose_shot` (`layers` [the piece], `composition`, `lasting`
[the shot's length, always]) frames what the shot needs and moves the camera
up to the cut: `hero` (one control), `spotlight` (one panel), `macro` (a
detail, or words passed as `layers`), `stack` (steps), `fan` (choices),
`line_up` (a flow, a before and after), `flat_lay` (an overview),
`title_room` (the words carry it), `turntable` (an object, an end); pick the
piece yourself, never repeat a composition twice running, and give a tall
narrow panel `macro` or `spotlight`. When a person's action is the point, a
click on a rebuilt screen is `run_command click_it` (`layers` [the piece or
its words]): pointer, press, pop and camera in one step, landing 1.5 s after
the playhead; leave 2 s between clicks on one set, and click only what a
person could click. The camera sees words and backdrop too: place words where
it will show them, and scale a moving backdrop to 130 to 150 percent.

**What bites on a built set.** Each of these cost a reel a take:
- `rebuild_as_pieces` gives small parts (buttons, labels, rows) and a tool bar
  as one picture, never a whole panel. For a panel or a single tool that must
  move on its own, `duplicate_layer` the capture and key its `cropLeft`,
  `cropTop`, `cropRight`, `cropBottom` (percent of the picture; pictures
  only, not shapes). A wide thin strip (a timeline, a tab bar) reads better as
  one cropped still tipped back and skimmed than as pieces.
- Draw order is track order, not depth: a piece behind a window goes on a
  track under it. Perspective pushes a piece brought forward out from the
  middle: place it by where it lands on screen.
- Camera keys on `Ease in out` stop at every key: `ease` `autoBezier` glides.
- `click_it` wants about a second of the set on screen before it, and
  `compose_shot` straight before a `click_it` on another piece leaves the
  pressed one out of focus: one or the other per moment.
- Start `set_light` `shafts` only after any piece that fills the frame has
  settled, or the rays jump.
- Solids at one depth pass through each other: to gather a row into a grid,
  lift the ones changing rows up, then slide all on one curve, every piece
  moving one way (a piece that runs back toward where it began reads as a
  jump).
- Key a travelling `set_light` after the camera: a `set_camera` `curve` also
  lands on the light's stretch it falls in.
- A spotlight `add_lens` over the hero of a dense capture (ellipse, `dim`
  about 30, soft and feathered) reads as a pool of light and quietens the
  rest; put it on a track under the words or it softens them too.
- A shot held over about three seconds needs something new in it (a press, a
  change, a reveal), not only a slow push.

## Camera, moves and light

`set_keys` scale, position, opacity, blur or `rotationY` with curves that
settle: `Ease out expo` for a quick arrival, `Ease out back` for a small
overshoot, `cubic-bezier(...)` for your own. Never leave a frame dead still:
a 100 to 104 percent push keeps a held shot alive. A named move is one call: `set_camera` `seconds` 2 `move` `pushIn` (or
`pullOut`, `drift` for a slow creep under a held shot, `orbit` round the set,
`shake` for a hit, and `whipLeft`, `whipRight`, `whipUp`, `whipDown` centred
on a cut so it hides the join), with `duration` to stretch or shorten it;
fast moves smear by themselves (`shutter`). Keys are a path of your own:
`set_camera` `seconds` with `depth`, `roll`, `tip`, `swing`, `curve`; `reset`
clears. A key's `curve` is the move into it: a cut is the next shot's first
key with `curve` `Hold`, to a framing that looks different. Pushing in and
pulling out are emphasis: spend them where the story leans in; in, out, in,
out by habit is the yo-yo the floors forbid.

**One take**, when the film is a journey. Lay the set out along a route, build
the stage first, then `fly_camera` `stops` (`seconds`, `hold` 1 to 2 s,
`layer`, `layers` or `x` `y` `z`, `fill` 0.9 close to 0.3 roomy, `swing` and
`tip` varied so it arcs, `roll`). It eases, banks (`bank`), rises (`arc`),
dodges pieces; `ease`, `creep` tune it; `stop` ends it. Keep it flowing past
the pieces, and let things wake as the camera reaches them. The lens stays `set_camera`'s.
Read back `roughness` (under 0.2 is smooth), `travel`, `depth` and `turn`;
let each piece come up as the camera heads for it, never read in flight.
Layers with `depth` part around it.
Lit (`set_light` `on` true, a deep `shadowColor` of the set's tone), each
piece shadows what is behind it, softer further forward: leave drop shadows
off.

**Real light.** `kind` `spot`, `bulb`, `sun` (hard) or `window` (soft); each
piece stands off the wall by its depth with a real shadow; `dust` 0.2 to 0.4
sets motes. `global` is the painted
light. `cone` 5 to 10 is a blade (34 standard); `rim` true adds a cool light
from the other side (`rimAngle`, `rimAltitude` 90 is a top light,
`rimStrength`, `rimColor`). `rimSoftness` 0.4 is a glint on glass, 1 a broad
disc (by any face that meets the lens, `rimAltitude` 40 or lower); `floor`
`glossy` or `mirror` is black glass under the lowest piece where it rests (a
pane keyed up from below rises out of it) (`matte`, `satin`, `off`,
`floorColor`, `floorGloss`; a cyc and plinths: `recipes/product-shots.md`).

**Glass that reads.** Keep the set dark. A pane lit from within: `add_solid`
`material` `frosted-glass` (glossy, blurs what is behind, so shadows there do
not show sharp through it), `glow` #RRGGBB, `glowStrength` (about 40: a muted
tint, so the material reads before the colour), `glowReach` (20 pools),
`glowCycle` every `glowCycleSeconds`; key `glowOpacity` from first letter to
last, so the colour comes in as the words do. It only adds light. Clear glass
on a busy wall reads as nothing: give the face light or frost. Metal or gloss
looks photographed with `environment` (`studio`, `overcast`, `sunset`,
`window room`, an `.hdr`/`.exr`) lighting all round, in reflections;
`environmentTurn`, `environmentStrength` 1. The light keys too: `seconds` 0
`angle` 150, `seconds` 4 `angle` 60 sweeps the shadows (`ease`). Depth 0 stands off the wall: words lie on it at depth -68 (1080p),
solids -44 to -52; a flat headline wants a key at 60+. Solids ignore opacity
keys; to dip to dark, key a huge dark box at `depth` 500.

**The lens.** `set_camera` `focalLength` 14 to 24 for space, 35 to 50
natural, 85 to 135 for a product; the camera stands back for it (a flight's
`fill` frames it at any lens). `focusOn` a layer points the eye: it stays
sharp and the `aperture` opens till half a metre off is soft (`blades` 7,
`catsEye` 0.3). A pull is one call: `seconds`, `duration`, `pullFrom` A,
`focusOn` B (near the wall they barely part: rack in from `focusDistance`
1.5); `follow` tracks; `aperture` 0 is no lens. Focus softens what the eye
should leave, never words being read: while a line is on, the camera pulls
focus to it, stops down for two lines at different depths and shortens its
smear, so key the look you want and leave the words to it. A screenshot whose
words matter gets `set_layer` `read` true; words kept as texture `read` false.
`move` `dollyZoom` once, at a reveal. A flat backdrop goes soft once it has a depth (`set_layer` `depth`
-40). The same light dresses the set: `set_light` `window` 0.5 to 0.7 throws
a window's panes across it, bent over pieces standing forward, `shimmer` 0.25
to 0.4 a caustic off glass or water, `bounce` 0.3 to 0.5 the colours of what
is near, `haze` 0.2 to 0.4 lit air at the edges, and `shafts` 0.5 to 0.7 god
rays every piece cuts a gap in (best on a dark set; `shaftLength` their
reach, `shaftColor` their tint). They key with `seconds` (key `angle` to
sweep the rays); keep the words over them legible.

**The finish** is a Look, the one home of Bloom a person also tunes:
`run_command` `add_look` with `look` (`cinematicDark`, `neonNight`,
`warmFilm`, `cleanBright`, `editorialPaper`, `monoAccent`) lays a grade, a
bloom and grain over the whole edit; `set_effect` on that track's Bloom sets
`amount` 25 to 40 (a soft glow), `halation` 20 to 30 (a warm red fringe) and
`fringe`, and `set_keys` swells it on a beat. On a light set keep the bloom
low: white on white cannot glow. Add no props. A painted solid is
`add_effect` `kind` `material` (`set_effect` `finish`, `roundness` -1 a
sphere, `thickness`); a real one is `add_solid`. `set_effect` takes the
`effect` by its place in `read_document`'s list; `set_keys` and
`remove_keys` with the same `effect` key one of its values (a bloom's
`fringe`, a glow's size).

## Objects, devices and solid words

A real object (a laptop, a product) is `add_model` (the `path` of a USDZ,
USD, OBJ, PLY or STL), lit and shadowed. Key `rotationY` and it turns on the
floor as on a turntable, one size, planted (`set_model` `floor` true stands
it there from anywhere). Look from higher, lower or round it with
`fly_camera` stops on its `layer` (`tip`, `swing`): its own `tip` leans it
off the floor. `set_model` `surface`
(read_document's `model.surfaces`) with `show` (a clip's id) plays a
recording on it, `material` dresses it; a box's `model.faces` (`Front`) carry
words or a screenshot (`add_clip`, fitted on, and kept on the face through
every move). `add_solid` `floor` true stands it on the floor, any turn. Stage
the app's shot: its window drawn in a `new_picture` (big type, short lines)
as a PNG. Key low. Only models the person has the right to.
A device: `set_device` on the clip: `device` `macbook-pro`, `display`,
`iphone` or `ipad`, `finish` light (aluminium; dark reads as a slab under a
real light). The clip plays on its screen (`fit` auto, fill or fit); feed it
1920 px wide or more. Lit: aim the key at it, key and rim near white, close
screen shots keyed from the side, `blur` 0.5 at most. Key a turn with
`set_keys` `rotationY` over 3 to 4 s; look down with the camera's `tip`.
Words, a shape or a logo become a real block with `extrude`: `look` satin,
brushed, glass or graphite sizes the depth and a thin chamfer in one call
(`depth`, `bevel`, `edge`, `finish` adjust it; `look` flat or `depth` 0 undoes
it; words stay editable). Read "3D type, rarely" in `recipes/reel-type.md`
first. `material` makes it real under a real light, one or two a film; fur,
plush or felt grow strands that glow lit from behind (a rim light; `fibres`
tunes them).

## A demo of an app's features, taken apart

The app's REAL interface taken apart and moved in 3D: the part in question
lifts off the screen and reacts as a real thing would. Pieces come from
`rebuild_as_pieces` (above), lit by `set_light` under `set_camera`; each moves
by `move_piece`, a part of a recording floats out with `lift_out`, the app
sits in a device with `set_device`, and a beat from a screenshot is
`add_shot`.
1. **Screens first.** One screenshot per feature, in its most telling state
   (the menu open, the picker showing, the dialog up), all at one size.
   **Remaking someone's video?** Take its frames apart first
   (`contact_sheet`, then key frames close up), list every element and what
   it says, and rebuild each as a real piece; keep their words and order,
   change only how it moves. A video in a series keeps the series' opening
   and closing lines word for word, each on its own slide, and each logo gets
   a slide of its own after them.
2. **A motion per feature, never the same twice**, from how things move in
   the world and fit to what the feature does: cards dealt from a deck, a
   drawer sliding out, a door swinging on its hinge, tiles flipping down, a
   key pressed, bars rising out of a chart, a menu springing up from its
   button. Each is one `move_piece` call on the piece (`layer`, one piece a
   call): `move` `deal`, `drawer`, `hinge`, `flip`, `press`, `extrude`,
   `fly-to` (with `toDepth`), `spring-open` or `lift` (with `hold`, the
   seconds it stays up). Where a person's press is what the feature is about,
   `click: true` has the `pointer` press it at its start, and the piece
   answers; elsewhere the piece moves on its own.
3. **A lifted piece never leaves a copy of itself behind**: the spot it leaves
   is empty until it comes back, and the piece keeps the real control's
   corner radius, or its square crop shows when it lifts.
4. **Land softly, never through the page.** Overshoot (back, spring) is only
   for things moving UP off the surface. Anything landing ON a surface
   decelerates into it (ease out) and never goes below it: a piece that dips
   under the page plane is drawn behind it and blinks out. Rotate a landing
   piece about the edge that keeps the rest in front (a pane swings on its
   left edge toward the camera, tiles flip down toward it, a dialog tips on
   its top edge), keep every plate a hair behind its pieces, and never
   animate the depth of words that have landed (they re-rasterise and hop).
5. **Brand marks and typed lines.** Draw a logo from the brand's own artwork
   in its current colours (never redraw it, never a one-colour version of a
   colour mark) and bring it in the way the brand's own films do. A line that
   types in has every letter laid out unseen from the start, so a centred
   line never shifts as it grows; its I-beam cursor stays solid while typing,
   blinks when idle, and waits a beat or two before a second line.
6. **Check the beats before the whole.** `video_frame` each scene's key beats
   and a `contact_sheet` across them before you `watch_video` the whole reel.
   Only the beats you highlight move: of a dozen shortcuts, play three.

## Pieces that fly, with lamps that lead them

- **A travelling lamp:** a small flattened frosted glass ball on its own layer,
  glow `brightness` about 24, `size` 40: it blooms, lights what it passes and
  melts behind frosted glass. Start dark (key strength 0.07 to 0.2, environment
  0.1). `add_solid` takes `glowStrength` 2400; a modelled solid takes
  `run_command add_effect` glow, then `set_effect`.
- **Depth lanes:** before a piece goes sideways it steps toward the lens (0.3 s)
  to its own depth, and back only over its place. Check every pair of moving
  boxes by arithmetic, 15 times a second, before rendering.
- **A landing, on one beat:** a breath off its place, pulled home, a rebound gone
  in 0.4 s, sparks at the contact.
- `set_playhead` 0 before `model_solid`: a new solid starts there.
