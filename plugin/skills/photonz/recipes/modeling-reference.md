# Tracing a real object from its drawings

When you have side, top, front or back drawings (or straight-on photos) of
the real thing, stand them in the modelling view's flat views at their real
size and build over them. Read `recipes/modeling.md` first; the building
itself is in the file for its kind of shape.

Something soft or carved (a face, an animal, a vase, a shoe) from photos:
`match_pictures` gives you the clay in one call
(`recipes/modeling-sculpt.md`, Clay from pictures).

## Stand the drawings

`set_blueprint` once per drawing, each one undo; the answer lists every
blueprint with its id (`blueprint`) and where it stands.

- `path` a picture file and `view` `right`, `top`, `front`, `back`, `left`
  or `bottom`: the flat view it stands in, behind the model. Blueprints are
  never rendered or exported.
- Real size: `measure` `{"from": [px, py], "to": [px, py], "distance": m}`,
  two of its pixels (from its top left) and the metres between them (a
  wheelbase, an overall length); or `width` in metres.
- `turn` quarter turns clockwise and `flipped` true stand a drawing the way
  the others run (a plan drawn across the sheet turned to lie along the side
  view; a drawing of the other side mirrored).
- `center` [x, y, z] or `move` [x, y, z] line the views up: the same
  point on the object at the same x in the side and top views, the ground
  at y 0.
- `locked` true once placed (clicks go through it); `opacity` 0.05 to 1;
  `perspective` true shows it standing in its place in the iso view;
  `remove` true takes it away.

## Build over them

Read the object's key sizes off the drawings in metres (overall length,
width, height, where the big changes of outline happen) and write them down
first. Then build the main mass to that box, and shape it at those
stations: points of a smooth cage (`recipes/modeling-smooth.md`), or
outlines stood with `polygon` on `air` and swept or pulled
(`recipes/modeling-sweeps.md`, `recipes/modeling-hard-surface.md`).

## Check it

- `bounds` against the drawings' overall length, width and height.
- Four views (`recipes/modeling.md`): the front, top and right renders each
  laid against the matching drawing: the outline should follow it, the
  stations should line up.
