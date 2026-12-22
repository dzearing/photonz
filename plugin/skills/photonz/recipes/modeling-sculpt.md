# Sculpting organic forms

Creatures, hands, gourds: anything soft and grown rather than built. Rough it out as a **skeleton of balls**, then sculpt
detail into the skin with **brushes**. A sculpt is one more thing in the body,
so it sits in a `part` beside hard parts and takes `material` like any other.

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
  then each limb as two or three balls getting thinner: shoulder, elbow or
  knee, paw. A joint is a ball, a long bone two balls far apart. Feet at
  y equal to their radius stand on the ground.
- **`detail`**: triangle size in metres, a quarter of the smallest ball
  unsaid. Finer is smoother and heavier: about 4x the triangles per halving.
- **Change it**: the whole list again with `"sculpt": id` (or `last`): the
  balls are replaced and the skin made again; `mirror` and `detail` stay
  unless said.

## Check

The answer's `sculpts` give each one's `skeleton` (the balls as given),
`triangles`, `closed`, `smallestAngle` (degrees; above 15 is even), `volume`
and `bounds` [min, max]. Read `bounds` against the size asked for, then
`render_picture` from the front and the side: a limb too thin, a neck too
long or a head too small is a ball to move or resize, not a new sculpt.

## Brushes

Then stroke brushes along the skin, one step each:

```json
{"stroke": "draw", "path": [[0, 0.55, 0.12], [0, 0.57, 0.2], [0, 0.54, 0.27]],
 "radius": 0.02, "strength": 0.6}
```

- **`path`**: points ON the surface (read them off `bounds`, or a ball's
  middle plus its radius toward you), metres; dabs fill between them.
  **`radius`** the brush, `strength` 0 to 1 (0.5 unsaid; one pass of draw
  at 1 raises about half the radius), `"invert": true` the opposite.
- **Which brush**: `draw` a ridge or bump (inverted a groove), `clay` flat
  built-up layers, `inflate` swell (a cheek, a belly), `smooth` even out,
  `flatten` level a patch, `pinch` sharpen a ridge, `crease` a sharp groove
  (eyelids, lips, toes; inverted a sharp ridge), `grab` carry the surface
  at the first point to the last, `snakeHook` pull a horn, ear or limb
  out along the path (its width is about the radius).
- **Mirrored across x = 0** unless `"symmetry"` says `none` (or `y`, `z`,
  a list); stroke one side.
- The surface adds triangles under the brush as it stretches (`detail`,
  the sculpt's or a quarter of the radius unsaid): pull as far as you like.
- `falloff` `smooth` (unsaid), `sharp` or `flat`; `pressure` one 0 to 1 a
  path point, to taper a stroke.
- After a stroke the skeleton cannot be reskinned (it would throw the
  strokes away): get the balls right first.

The answer's sculpts add `strokes` and `edges` [shortest, middle, longest].

## Remesh

`{"remesh": true, "detail": 0.005}` makes EVERYTHING in the part one
closed, evenly meshed sculpt, as a voxel remesh does:

- **Any part becomes a sculpt** (a pushed box, a smooth object); sharp
  edges round to about the detail. Then stroke it.
- **Pieces join**: overlapping sculpts, or a hard box pushed into a soft
  body in the same part, become one surface; buried parts go.
- **Evens a worn sculpt** after many strokes (the skeleton goes).
- `detail` unsaid: the finest sculpt's. Closed solids only.

## In the person's view

Leave a tool in their hand (modelling view open): `modeler_brush` `brush`
`balls`, or a brush above (`pull` is `snakeHook`). `modeler_make_skin`
skins their balls, `modeler_remesh` `detail` remeshes.
