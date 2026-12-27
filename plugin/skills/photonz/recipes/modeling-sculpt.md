# Sculpting organic forms

Anything soft and grown: a **skeleton of balls**, then **brushes** on its
skin. A sculpt sits in a `part` beside hard parts and takes `material`.

## Work from pictures, never from memory

1. **Gather** before the first ball: ask the person for their references, or
   find them. The subject from the side and the front, and a close photo of
   every hard part (eye, teeth, horn, skin). An invented creature: take each
   part's proportions from a real animal, then draw your own side and front
   outline, the same numbers in both.
2. **`match_pictures` first**, with two to four pictures of the SAME thing at
   the same size from known sides (front, right, a corner at `yaw` 45): clay
   takes their shape in half a minute, then you sculpt what it says is wrong.
   See Clay from pictures, below. Steps 3 and 4 are for when it cannot
   (different things, one side only, an invented creature).
3. **Read numbers off it.** Pick one scale (say 1 pixel = 0.5 mm): x 0 at the
   middle, y from the pixel's height, z from its column. Widths come from the front or top
   picture. Balls, `path`s and horns are then the picture's own points.
4. **Stand it up**: `set_blueprint` side and front at that scale
   (`recipes/modeling-reference.md`), so the person sees both line up.
5. **Compare after each stage** (balls; middle shapes; skin; `match_pictures`
   `score` gives numbers): same view and crop, side by side and one outline
   over the other. Fix what differs. Go on only when the outlines
   overlap by nine tenths and the eye, nostril, mouth corner and horn roots sit
   where the picture has them.

## Clay from pictures

```json
{"pictures": [{"path": "front.png", "from": "front"}, {"path": "right.png", "from": "right"},
              {"path": "corner.png", "yaw": 45}],
 "part": "Head", "symmetric": true, "height": 0.25,
 "areas": [{"name": "right ear", "boxes": [{"picture": 2, "x": 0.45, "y": 0.4, "width": 0.14, "height": 0.2}]}]}
```

- **Look at each picture first.** `right` is the side at x above 0, so the
  front is on the LEFT of a right picture; a face looking right is `left`.
  A corner's `yaw` need only be near: with a front and a side the true one is
  worked out (`found`). The whole subject, one pose, plain background or cut
  out. Loops (a handle, a lace) come out filled or thin: model them after.
- `symmetric` true when both sides are alike: one side picture does for two.
- **Name `areas`**, a box on every picture that shows each: ears, eyes, lips, a
  spout, a heel. The answer then says for each what is wrong (`why`: too far
  out, flattened, a ridge missing), where on which picture and by how many mm,
  worst first. `off` over 1 is wrong. `points` are landmarks by eye.
- **A good outline proves nothing**: `outline` 95 with `facing` over 9 is a
  head with melted features. Go by `facing`, `wrong` and the two rows of pictures.
- **Then sculpt** the worst area with the brushes, and call again with
  `"score": true` and the same `pictures` and `areas`; keep a pass only if its
  `off` fell. A match again starts over: strokes are lost.

## Skeleton to skin

```json
{"layer": "L", "part": "Creature", "steps": [{"skeleton": [
  {"at": [0, 0.30, 0], "radius": 0.11},
  {"at": [0, 0.30, -0.18], "radius": 0.10, "from": 0},
  {"at": [0, 0.48, 0.16], "radius": 0.08, "from": 0},
  {"at": [0.07, 0.17, 0.04], "radius": 0.035, "from": 0},
  {"at": [0.08, 0.03, 0.06], "radius": 0.028, "from": 3}],
  "symmetry": "x", "detail": 0.01}]}
```

- **Balls in a tree.** Each grows `from` an earlier ball (0 the first); the
  skin runs between them as a tube tapering from one radius to the other,
  blended where tubes meet. A ball with no `from` starts a new trunk.
- **`"symmetry": "x"`** for the same left and right: give the middle line
  (x 0) and ONE side (x above 0). A limb's root grows from a middle ball.
  Unsaid: none.
- **Proportions first.** The spine (hips, shoulders, neck, head) at x 0,
  then each limb as two or three thinning balls, one a joint. Feet at
  y equal to their radius stand.
- **`detail`**: triangle size in metres, a quarter of the smallest ball
  unsaid. Halving it is about 4x the triangles.
- **Change it**: the whole list again with `"sculpt": id` (or `last`): the
  balls are replaced and the skin made again; `symmetry` and `detail` stay
  unless said.

## Check

The answer's `sculpts` give each one's `skeleton`, `symmetry`,
`triangles`, `closed`, `smallestAngle` (above 15 is even), `volume`, `bounds`
[min, max], `strokes` and `edges` [shortest, middle, longest]. Check `bounds`, then
`render_picture` from the front and the side; resize a ball that is wrong.

**Judge form in clay**: `render_picture` `clay` lights sculpts to show their
shape, not their finish. `umber` for every look while sculpting; `onyx`
before you call skin smooth (dents); `slate` proportions, `bronze` ridges and
folds, `chalk` creases and pores, `dusk` how planes turn. Leave it out to
judge colour and material.

## Brushes

Then stroke brushes along the skin, one step each:

```json
{"stroke": "draw", "path": [[0, 0.55, 0.12], [0, 0.57, 0.2], [0, 0.54, 0.27]],
 "radius": 0.02, "strength": 0.6}
```

- **`path`**: points near the surface, metres, joined as a smooth curve.
  Easier: draw it in a view with **`"through"`**, the way you look
  (`[-1, 0, 0]` from the right, `[0, 0, -1]` from the front): each point
  lands on the nearest surface seen there, so the third number does not
  matter. `"paths"` is several in one stroke.
  **`radius`** the brush, `strength` 0 to 1 (0.5 unsaid; draw at 1 raises
  half the radius a pass), `"invert": true` the opposite.
- **Build**: `clayLayers` stacking flat slabs (muscle, bulk; 0.4 radius a
  pass at 0.6), `clayStrips` square strips, `clay` fills and joins, `draw`
  narrow ridges, `inflate` swell (a cheek).
- **Move**: `grab` carry ALL within the radius of the first point to the
  last (a jaw, both sides of an ear), `grabConnected` only the joined
  surface (one lip), `snakeHook` pull a horn or limb out along the path,
  about the radius wide, to a round tip.
- **Carve**: `crease` a fine line (eyelids, wrinkles, lips; inverted a sharp
  ridge), `groove` a flat floored channel with raised lips (a mouth,
  panels), `chisel` flat chips (rock), `rake` five lines side by side
  (hair, bark).
- **Even**: `smooth`, `flatten` level, `polish` hard flat planes, `trim`
  shave only what sticks up, `pinch` sharpen a ridge.
- **Both sides** at once with symmetry on; `"symmetry"` (`none`, `x`, `y`,
  `z`, a list) is for one stroke. A grab or snakeHook stops at the
  middle; `none` crosses. Step `{"symmetry": "x"}` or `"none"`
  switches it; `{"copySide": "right"}` copies x > 0 over.
- Triangles are added under the brush (`detail`, by the radius unsaid).
- `falloff` `smooth`, `sharp` or `flat`; `pressure` 0 to 1 a path point.
- A stroke fixes the balls: right first.

## Textures and grown pieces

Last.

- **`{"stroke": "texturing", "texture": "scales"}`** covers the brush's whole
  width, turned the way the stroke goes. `texture`:
  `scales`, `pebbles`, `wrinkles`, `pores`, `feathers`, `fur` (free ends that
  way), `bark` (stroke up the trunk), `coral`, `rock`, `mud` (cracked), `grain`,
  `brick` (courses along it), `hammered`, `cloth` or `knit` (up the garment).
  `size` metres is one scale, brick or stitch, or a list from the stroke's
  start to its end; feathers and fur near the radius. `strength` is how deep,
  `vary` 0 to 1 how unlike, `wide` 3 belly plates.
- **Your own picture**: `texture` a layer's id or a picture file. White stands
  up, black not at all; `size` how wide one is. One point stamps it upright, a
  longer `path` rolls it out. Draw it (white shapes on black), then hide that
  layer.
- **Cover an area with `paths`**: guide lines side by side, filled between:

```json
{"stroke": "texturing", "texture": "scales", "through": [-1, 0, 0], "radius": 0.03, "strength": 0.75,
 "size": [0.010, 0.022], "paths": [
  [[0, 0.42, -0.16], [0, 0.22, -0.19]], [[0, 0.42, -0.08], [0, 0.22, -0.09]]]}
```

- **A row of plates** (a lip, a snout, a brow): texture `pebbles` whose `size` is
  about the brush's width (`wide` 1.6: taller beads). One point is one
  round plate. `lean` makes them studs, free at the tip; with `root` 0.6 to 0.8
  the skin swells under a row into one ridge. From a picture, trace each big
  one (place, size, tilt, gap): even rows look false. Soft ribs are
  `draw` rolls parted by `crease`. Lay these before skin.
- **Then fill**: textures go round what is laid, horns too, so sweep small
  pebbles over all. `strength` 0.35, `wide` 1.3,
  a graded `size` list, `detail` a tenth of it: even cells are dried mud.
- **`horn`** grows one piece along `path` through space, its root `radius`
  wide; `ridges` growth rings, `flutes` lines down it. **`spikes`** a row:
  teeth, claws, spines. `length` (a list swells and shrinks the row),
  `spacing`, `lean` the way the tips point, `flat` toward a blade.
  `root` 0 to 1 (0.6) is how far the skin climbs it, 0 a stud on top. Teeth 0.4, a skull's horn 0.8.
  A fat horn is widest just over the skin: `swell` 1, `root` 0.1. After the
  scales, `draw` an arc hugging it, a `crease`, a wider arc: flesh.
- `"over": true` wears fine `wrinkles` or `grain` into scales, never into horn.

## Finished, not lumpy

1. **Big**: the bare skeleton against the picture. If the outline is dull or
   off, no detail saves it: fix balls, not strokes.
2. **Middle**: what sits under the skin. `clayLayers` for muscle and bone,
   `flatten` for planes, inverted `draw` between them, `smooth` at 0.3. Blur
   both: where light and dark still differ, a form is
   missing. Scales on a flat form look stuck on.
3. **An eye**: set the eyeball first, a ball as its own part, and dig the
   socket round it with inverted `draw`. Then `opening`: `path` round the slit,
   `ball` `[x, y, z, radius]` that eyeball, `size` the thickness of the skin
   laid on it. An upper edge straight and heavy, falling to the nose under a
   low brow, glares; an arched one is sleepy, an even ring stares. A slit pupil
   (`groove`) gives it a gaze.
4. **Nothing stuck on**: in plain clay ask of each part, from three sides, "grown
   or attached?" A chin is the jaw's own end, not a ball; a lip runs out into
   the cheek. Fix it before any skin.
5. **Skin**: small where the form is small or bends (round eyes and mouth),
   growing from there; leave some calm.
6. **Grown pieces**: vary `length`, big ones where the eye goes.
7. Render close, a tenth of the head in frame, matte, one
   `window` light (`angle` 140, `altitude` 32), `environment` dim: soft light
   hides faults. A weak form is step 2.

A pass's strokes in one call's `steps`: far quicker.

## Mask, extract, slice

- **`stroke` `mask`** covers what every later brush, `grab` too, leaves
  alone; inverted it uncovers. Then `{"mask": "invert"}`, `blur` (a soft
  edge) or `clear`, when done.
- **`{"extract": 0.006, "name": "Plate"}`** lifts the masked area off as a
  closed shell that thick, standing on the surface, a new `part` of that
  name: armour, a sleeve, a shell. Mask wide strokes with no gaps first, clear
  after; give the part its own `material`.
- **`slice`** cuts one side clean off and closes the face flat:

```json
{"slice": [[-1, 0.02, 0], [1, 0.02, 0]], "away": [0, -1, 0]}
```

  Two points a straight cut, more a curve, `"closed": true` a lasso that
  takes the inside. It goes along `"through"` (`[0, 0, -1]`, from the front,
  unsaid; `[-1, 0, 0]` from the right). `away` a point on the side that goes.
  `"symmetry": "x"` cuts both sides. `masked` in the answer is the share
  covered.

## Hide a region, insert a part

- **Regions** split a sculpt into areas to work one at a time (lips apart, an
  ear off its head). `{"stroke": "region", "path", "radius"}` paints one and
  numbers it (`region` adds to an old one); `sculpts` lists them. Then
  `{"regions": "only", "region": 2}` hides the rest, `hide` hides it, `mask`
  covers it, `fromMask` makes one of the masked area; `showAll` when done. No
  stroke touches what is hidden; pictures still show it.
- **Insert** stands ready parts on the skin: model the eye, claw, stud or
  buckle once as a `part`, base down, then
  `"arrange": [{"do": "insert", "part": "Claw", "at": [[x, y, z]], "width": 0.02,
  "facing": [0, 0, 1], "mirror": true}]`. `width` is its foot, `sink` 0 to 1 how
  much is under the skin. Copies stay parts of their own; `hide` the first one.

## Remesh

`{"remesh": true, "detail": 0.005}` makes EVERYTHING in the part one
closed, even sculpt:

- **Any part becomes a sculpt** (a pushed box, a smooth object); sharp
  edges round to about the detail.
- **Pieces join**: overlapping sculpts, or a hard box in a soft body, become
  one surface; buried parts go.
- **Evens a worn sculpt** (the skeleton goes).
- `detail` unsaid: the finest sculpt's. Closed solids only.

## In the person's view

Put a tool in their hand (view open): `modeler_brush` `brush`
`balls`, `push`, `pull`, `stretch`, `addClay` or one above.
`modeler_make_skin` skins their balls, `modeler_remesh` `detail` remeshes, `modeler_mask`
`change` works their mask, `modeler_region` `change` the region they point
at, `modeler_extract` `thickness` lifts it off, `modeler_symmetry` switches
Symmetry, `modeler_copy_side` `from` a side copies it across.
