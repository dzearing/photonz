# A profile carried along a path

`followPath` sweeps a flat cross-section (the profile) along a path into a
solid. Every step goes in `model_solid` `steps`; read `recipes/modeling.md`
first.

## The one call

```json
{"followPath": {
  "profile": [[0, 0], [0.05, 0], {"arc": [[0.04, 0.02], [0, 0.025]]}],
  "path": [[-1, 0, 0], [1, 0, 0], {"curve": [[1.5, 0, 0], [1.5, 0, 0.5], [1, 0, 1]]}],
  "closed": false, "hold": "follow"}}
```

- **`profile`**: [across, up] points in metres. Its (0, 0) rides the path.
  Straight runs are points; `{"curve": [handle, handle, end]}` and
  `{"arc": [through, end]}` are true curves; `{"circle": {"radius": r}}` is a
  round section. `holes`: more profiles cut out of it (a tube's bore).
- **Which way is which**: `up` starts as world up (square to the path's first
  run); positive `across` is to your RIGHT as you walk the path. So on a loop
  lying flat, walked clockwise seen from above, right is the inside: a
  profile with positive across grows inward. Walk it the other way (or
  negate across) to grow outward.
- **`path`**: [x, y, z] points, `curve` and `arc` runs, or
  `{"helix": {"center": [x, y, z], "radius": r, "rise": h, "turns": n,
  "left": true}}` (a coil round an upright axis through `center`, starting
  on its +x side at the centre's height and rising h in all, negative going
  down). `closed`: true joins its ends.
- **`hold`**: `follow` turns the profile with the path and never twists;
  `level` keeps it upright, for anything a hand slides along on a slope.
- `open`: true leaves the ends uncapped. Corners mitre; a bend tighter than
  the profile is trimmed and listed in the answer's `trimmedAt`.
- `reshape`: a sweep's id, with a new `profile` or `path`, changes it in place.

## From a face or a drawn path

- `"profile"`: a flat face's id, or a closed flat `drawPath`'s id (a shape,
  its curves kept). A face not square to the path is stood square at its start.
- `"path"`: a `drawPath` step's id, or `{"loop": face id}` to go round that
  face's outline (a trim round an opening). `{"drawPath": [...], "closed":
  true}` draws one on its own; the answer lists `paths`. `erasePath` drops one.
- A round body turned on a lathe: a closed profile swept round a closed
  circle path, or `add_solid` `turned` with a `profile` of [radius, height].

## One shape turning into another (blends)

Stand each shape where it goes (a `polygon` on `air`, or a closed flat
`drawPath`), then `drawPath` from the first shape's face to the last: the
path must leave each face, not lie in it. `followPath` with `profile` the
first shape's id and `path` that path's id blends from shape to shape with no
twist, every shape kept as drawn. `into`: `none`
keeps one profile all the way. `ease` `even`, `easeIn`, `easeOut`,
`easeInOut`, or a drawn curve `[x1, y1, x2, y2]` as in cubic-bezier
says where the change happens. The named eases start changing at once; to
hold a shape, draw it: `[0.9, 0, 1, 0]` changes only in about the last sixth,
`[0, 0, 0.1, 1]` in the first. A later
`{"blend": sweep id, "ease": ..., "turn": 0.0625}` re-eases it, or turns an
end shape's seam round when the match twists. A hollow one, open at both ends: say `open` true, then
`{"thicken": "last", "thickness": t}`, inward, or below 0 outward, so decide
whether your shapes are the outside or the inside; `open` alone is a bare
skin with `volume` 0. A path within 5 degrees of lying in one face
but not the other is refused, naming that end; two flat shapes and a path all
in one plane join into one flat shape (the answer gives its path id).

A long curved body: 5 to 12 sections, each with the same number of points in
the same order. Three or more points in a row each turning under 30 degrees
read as one smooth curve; sharper ones stay crisp edges.

## A wedge or a panel from a line or a curve

An end can be a line or a curve (an open `drawPath`), met anywhere along it:
`followPath` with `profile` its id and `path` a path from it to the other
end. A line to a shape is a closed wedge, the line its sharp edge: the
shape's corners on each side of its middle (along the line) run to that end
of the line, the edges between them shrink to it, and the rest runs along the
line (a smooth shape from its two points furthest along it, spread evenly).
So a square standing over a line parallel to it is 5 flat faces; check the
`sweeps` entry's `flatFaces` (nil when a side curves or twists, as it does
for a square turned on the path). A line or
curve to another is an open panel (`capped` false, `volume` 0): a curved
sheet, a twisted quad, a straight edge flowing into an arch. Both lines and
the path in one plane make one flat shape instead (four sided between two
lines). Refused when the path runs within 5 degrees along the line. Check:
the line's ends are corners in the four views, and a panel's `sweeps` entry
shows `capped` false. In a new model, draw the ends, the path and the
`followPath` in one call: lines alone have nothing to draw and are refused.

## Check it

- `sweeps`: one per sweep, with `length` (the path's), `volume`, and
  `blendsInto` on a blend. The volume against profile area times length.
- `bounds`: a ring's outside size is its path plus the profile's width on
  the side it grows; came out smaller than planned means the profile grew
  inward (walk the path the other way).
- Four views (`recipes/modeling.md`): no twist along the run, corners mitred
  clean, ends capped.
