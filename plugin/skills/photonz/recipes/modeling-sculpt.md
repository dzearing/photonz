# Sculpting organic forms

Anything soft and grown rather than built. Rough it out as a **skeleton of
balls**, then sculpt the skin with **brushes**. A sculpt sits in a `part`
beside hard parts and takes `material` like any other.

## Skeleton to skin

One step makes the skin:

```json
{"layer": "L", "part": "Creature", "steps": [{"skeleton": [
  {"at": [0, 0.30, 0], "radius": 0.11},
  {"at": [0, 0.30, -0.18], "radius": 0.10, "from": 0},
  {"at": [0, 0.48, 0.16], "radius": 0.08, "from": 0},
  {"at": [0.07, 0.17, 0.04], "radius": 0.035, "from": 0},
  {"at": [0.08, 0.03, 0.06], "radius": 0.028, "from": 3}],
  "detail": 0.01}]}
```

- **Balls in a tree.** Each grows `from` an earlier ball (0 the first); the
  skin runs between them as a tube tapering from one radius to the other,
  blended where tubes meet. A ball with no `from` starts a new trunk.
- **Mirrored across x = 0** unless `"mirror": false`: give the middle line
  (x 0) and ONE side (x above 0). A limb's root grows from a middle ball.
- **Proportions first.** Lay the spine (hips, shoulders, neck, head) at x 0,
  then each limb as two or three balls getting thinner, one a joint. Feet at
  y equal to their radius stand on the ground.
- **`detail`**: triangle size in metres, a quarter of the smallest ball
  unsaid. Halving it is about 4x the triangles.
- **Change it**: the whole list again with `"sculpt": id` (or `last`): the
  balls are replaced and the skin made again; `mirror` and `detail` stay
  unless said.

## Check

The answer's `sculpts` give each one's `skeleton` (the balls as given),
`triangles`, `closed`, `smallestAngle` (above 15 is even), `volume`, `bounds`
[min, max], `strokes` and `edges` [shortest, middle, longest]. Read `bounds` against the size asked for, then
`render_picture` from the front and the side: a limb too thin is a ball to
resize, not a new sculpt.

## Brushes

Then stroke brushes along the skin, one step each:

```json
{"stroke": "draw", "path": [[0, 0.55, 0.12], [0, 0.57, 0.2], [0, 0.54, 0.27]],
 "radius": 0.02, "strength": 0.6}
```

- **`path`**: points ON the surface (a ball's middle plus its radius
  toward you), metres; dabs fill between them.
  **`radius`** the brush, `strength` 0 to 1 (0.5 unsaid; draw at 1 raises
  half the radius a pass), `"invert": true` the opposite.
- **Build**: `draw` a ridge or bump, `clay` soft low layers, `clayLayers`
  thick flat slabs that stack each pass (muscle, bulk), `clayStrips` thin
  square strips, `inflate` swell (a cheek).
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
- **In order**: bulk (`clayLayers`, `grab`), `smooth`, then fine lines.
- **Mirrored across x = 0** unless `"symmetry"` says `none` (or `y`, `z`,
  a list); stroke one side.
- The surface adds triangles under the brush as it stretches (`detail`, by
  the radius unsaid): pull as far as you like.
- `falloff` `smooth`, `sharp` or `flat` (the brush's own unsaid);
  `pressure` one 0 to 1 a path point.
- After a stroke the skeleton cannot be reskinned: get the balls right first.

## Mask, extract, slice

- **`stroke` `mask`** covers what every later brush, `grab` too, leaves
  alone; inverted it uncovers. Then `{"mask": "invert"}`, `blur` (a soft
  edge) or `clear`, when done with it.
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

Leave a tool in their hand (modelling view open): `modeler_brush` `brush`
`balls`, or a brush above (`pull` is `snakeHook`). `modeler_make_skin`
skins their balls, `modeler_remesh` `detail` remeshes, `modeler_mask`
`change` works their mask, `modeler_extract` `thickness` lifts it off.
