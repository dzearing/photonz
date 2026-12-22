# Sculpting organic forms

Creatures, hands, gourds, a vase with a belly: anything soft and grown
rather than built. Rough it out as a **skeleton of balls**, then (as brushes
arrive) sculpt detail into the skin. A sculpt is one more thing in the body,
so it sits in a `part` beside hard parts and takes `material` like any other.

## Skeleton to skin

One step makes the skin, closed and evenly meshed, at once:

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
