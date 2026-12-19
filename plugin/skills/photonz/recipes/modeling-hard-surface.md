# Flat faces and straight edges

Push-pull modelling: draw a flat shape, pull it into a solid, draw on its
faces, push and pull those. Every step below goes in `model_solid` `steps`;
read `recipes/modeling.md` first.

## Shapes

- `{"draw": "rectangle", "on": "ground", "center": [x, 0, z], "width": w, "height": d}`:
  on the ground or a level face `width` runs along x and `height` along z; on
  a standing face `width` runs level across it and `height` straight up it.
  The answer's new face is `"last"`.
- `{"draw": "circle", "on": ..., "center": ..., "radius": r}`: a true circle.
- `{"draw": "polygon", "on": ..., "points": [[x, y, z], ...]}`: any outline.
  `"on": "air"` stands it where its points are, off every face (an end wall's
  peaked outline, an overhang). It faces the side from which its points turn
  anticlockwise: read the answer's `facing` before pulling it.
- `{"line": face or "ground", "points": [...]}` draws edges on that plane, in
  the face or past it: an area they close (the solid's edges count) becomes a
  face, a face they cross splits, lone lines stay. A `drawPath` ending on
  edges closes one too. `{"split": face, "from", "to"}`
  is one straight cut. `{"erase": [x, y, z]}` joins the two flat
  faces either side of the edge within 5 cm of the point. `{"delete": id or [ids]}`
  takes faces and leaves their edges (a solid opens into a bare shell);
  `"edges": [[x, y, z], ...]` with it, or with `"delete": []`, takes edges: a
  dividing one joins its faces, a bounding one takes them, a round goes sharp.
  `{"divide": [x, y, z],
  "into": n}` cuts an edge into n equal pieces whose points shapes snap to.

## Push and pull

- `{"pushPull": face, "distance": d}`: positive pulls the face out the way it
  faces, negative pushes it in. A lone face (on the ground or on air) becomes
  a solid either way: negative pulls it against its facing. `"newFace": true`
  leaves the old outline as a seam.
- To make a face wider or taller, push or pull the face beside it.
- Pushing a shape drawn on a face in by EXACTLY the solid's thickness there
  cuts a hole right through; less leaves a pocket.
- `{"offset": face, "distance": -t}` copies the face's outline t inside it (a
  new inset face, `"last"`), positive outside; `"round": true` rounds its
  corners; `"hole": n` copies the face's nth hole outward instead (a frame
  round an opening).

## Soft edges: round or bevel

`{"soften": [[x, y, z], ...], "size": r}` rounds the edge passing within 5 cm
of each point (a radius r); `"shape": "bevel"` cuts it flat instead, `size`
then how far the cut runs back along each face, `"segments": n` its flat
steps. `{"soften": {"face": id}}` takes every edge of a face, `{"solid": id}`
every edge of its solid, `"all"` the body's. Soften an edge again to change
it; `"shape": "sharp"` takes it off. Corners where softened edges meet blend
on their own. Faces stay sharp underneath (ids read as drawn). Split and
pushPull keep rounds; a shape or offset crossing a round is refused. `softened` lists each
edge with `size` and `largest` (a size past it was clamped): a full half
circle (a pill) wants `largest` read first. A radius that
changes along the edge: `"radii": [[0, r], [0.5, r2], [1, r]]` in place of
`size`, 0 and 1 its ends; `"meet": "curvature"` leaves each face with no kink
in a reflection. Straight edges between flat faces only:
a circle's rim and a sweep's edges are refused, in words.

## Hollow shells

Build the outside solid, then `{"shell": [top face id], "thickness": t}`:
one even wall all over, open where the named flat faces were (two opposite
ends make a tube). Below 0 it grows outward and the outside you drew becomes
the inside. Shell before drawing openings and rounding. Walls of different
thickness: `offset` a face inward and `pushPull` what is inside it.

## Openings

- An opening wholly inside a wall: `draw` it on the wall's face, then
  `pushPull` `"last"` by minus the wall's thickness. Both sides of the wall
  then show one more in `holes`.
- An opening that reaches a face's edge (one down to the floor) cannot be
  pushed through from that face yet. Draw it on the face it reaches: a
  rectangle across the wall's bottom (or top) face, as wide as the opening,
  then `pushPull` it by minus the opening's height (up into the wall).

## Moving, turning, copying

`{"move": face, "by": [x, y, z]}`, `{"rotate": face, "center": [...],
"angle": deg, "axis": [0, 1, 0]}`, `{"scale": face, "center": [...],
"factor": n or [x, y, z]}`: what the face joins stretches to follow and the
solid stays closed. `"edges"` and `"corners"` (ids) move those too; `"whole":
true` moves the whole solid joined to the face. `"copies": n` leaves the
original and makes n more, each one motion further on (a row of openings:
draw and cut one, then `move` its faces with `copies`); `"between": n`
divides the motion into n copies, the last at its end. `{"reverse": face}`
turns an open surface over (a closed solid's faces already face out).

## Roofs and pieces standing off the body

Stand the outline with a `polygon` on `air` where it belongs and pull it the
length it runs. A piece that would only touch the body along an edge (a roof
on the top of thin walls) is refused for now: start it 1 mm clear of the
walls. Keep it in the same `layer`.

## Check it

- `bounds` on each axis against the brief; a part's own size from its faces'
  `size`.
- Every opening meant to go through: a `holes` count on the face behind it,
  or new faces facing sideways inside the opening.
- Roof or slope faces: `facing` with a y part between 0 and 1.
- `volume` above 0; a shell's far below the full block's (rounded edges take
  a little off it too).
- Four views (`recipes/modeling.md`): openings dark through to the other side
  from the front, nothing floating, the roof meeting the walls.
