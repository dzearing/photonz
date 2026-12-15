# A product shot on a real set

1. **Wall and light.** `new_picture` (an app's shot: `open_document` it,
   `lock_layer` `on` false, `canvas_size` 1920x1080), a full-canvas
   `rectangle` in the wall's colour, `send_to_back`. `set_light` `kind`
   `window`, `angle` 140, `altitude` 35, `softness` 0.6, `haze` 0, `dust` 0;
   `floor` `matte`, `floorColor` the wall's, `floorSweep` 0.3 a cyc
   (`floorMaterial` `varnished-wood`: a table); `environment` `studio` 0.6.
2. **Pieces.** `add_solid` `kind`, `frame`: `pedestal` (`height` 0.4 low, 1.5
   a column, `square`), `box`, `cylinder`, `cone`, `sphere`, `torus`, `arch`,
   `cloth` (`over` `cylinder`, `box` or `sphere`; `seed` a new fall), `curtain`
   (a backdrop: `set_layer` `depth` -60, no sweep), `turned` (a cup or vase:
   `profile` [radius, height] from the bottom middle, up the outside, back
   in). `material`, `color`; one part: `set_model` `surface` `Top`. On a
   video: `lengthSeconds` (5 s unsaid). Your own shape (a house):
   `model_solid`, metres, y up. `draw` `rectangle` on `ground`,
   `pushPull` `last` up; a shape on a face pushed in exactly the solid's
   thickness cuts a hole right through (a window in a wall). Shapes may
   cross a face's edge (a door); a `line` of `points` splits a face;
   `erase` a point on a line rejoins; `divide` a point on an edge `into`
   n leaves points a person's lines snap to; `offset` a face by a negative
   `distance` insets it (`round` corners) to push in, a frame or recess;
   `hole` 1 with a positive `distance` frames a face's first hole. A
   `polygon` `on` `air` stands where its points are (anticlockwise from the
   side it faces): a roof's end or an overhanging storey, pulled to sit on
   the walls. `move` a face (`by` [x,y,z]), `rotate` (`center`, `angle`)
   or `scale` (`center`, `factor`) it and what it joins stretches; `whole`
   takes its solid; `copies` 5 makes a row (windows along a wall: draw
   one, then `move` it with `copies`), `between` divides the run.
   `followPath` sweeps a flat `profile` ([across, up] from the point that
   rides the path, `curve` and `arc` runs, `holes`, or a `circle`) along a
   `path` of points, `curve`s, `arc`s or a `helix`: a moulding round a room
   (`closed`), a pipe, a handrail down a spiral (`hold` `level`; `follow`
   banks it). Corners mitre, tight bends trim; `reshape` its id with a
   new `profile` or `path`. Or
   `profile` a face's id, or a closed flat `drawPath`'s (a shape, its
   `curve`s kept): `path` a `drawPath` step's id or {`loop`: a face's id}
   to go round its outline; it is stood square to the path, and
   `erasePath` drops a path. A `drawPath` that ends on another lone face or
   shape (a square to a circle, a small circle to a big rectangle for a
   duct) blends: the solid turns smoothly into each shape the path ends on
   or passes through, with no twist, every shape kept exactly where and how
   it was drawn (stand them with `on` `air` polygons or closed `drawPath`s,
   and draw the path out of each face, a U between two upright shapes side
   by side; a path within 5 degrees of lying in one face but not the other
   is refused, naming that end; both shapes and the path in one plane join
   into one flat shape, answered as a path id); `into` `none` keeps one profile,
   `ease` (`easeIn`, `easeOut`, `easeInOut`) says where the change happens,
   and a later {`blend`: its id, `ease`, `turn`: 0.0625} resets it or turns
   the end shape's seam round when the match twists. A face's back shows blue grey in the
   modelling view; `reverse` a face's id turns its open surface over (a
   closed solid already faces out). To trace a real object (a car), first
   `set_blueprint` its drawings: `path` and `view` (`right`, `top`,
   `front`, `back`) each, `measure` two pixels and the metres between them
   (the wheel centres, the wheelbase), `turn` and `flipped` to stand a
   plan the way the side runs, `center` to line the views up, `locked`
   true; they never render. Soft forms (a car body, a mouse, a bottle):
   build a box, then `smooth` `last` makes it a cage drawn as the rounded
   surface it describes. Shape it with `cage` (its id) and `do`: `extrude`
   `faces` a `distance` (a cab, a bonnet), `inset`, `loopCut` an `edge`
   [a, b] with `count` (more rings hold a shape tighter), `slide` a loop,
   `move` / `rotate` / `scale` `points`, `faces` or `edges`, `bridge` two
   `faces`, `merge`, `dissolve`; `crease` `edges` `weight` 1 keeps a crisp
   shoulder line, 0.3 a soft one; `levels` `view` and `render` 0 to 4.
   Read each answer's `cages` (points and faces by number) before the
   next edit: numbers change. Answers
   list faces, each `name`d
   as the panel names it (Top, Front, Front 2; none if slanted): to make
   one wider, `pushPull` the face beside it. `layer` goes on.
3. **Placing.** A bottom near the top of what holds it (its `frame`) or
   the floor rests there, centred, as does a picture, device or model;
   one its keys move does not. Turn with `swing` only;
   `set_camera` `tip` 10, `focalLength` 85.
4. `render_picture`: one plinth, few props.
