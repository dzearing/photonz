# Materials that lie right

`set_model` dresses a model, or one surface (`Face<id>`), in a `material`, then
lays a `pattern` made by code on it. Sizes are the model's metres.

- **Kinds:** `noise` (plaster, stone), `cells` (tiles, flagstones), `stripes`
  (boards about `stretch` widths long), `rings` (grain).
- **Real size:** a bare `kind` is true size (boards 14 cm, tiles 30 cm).
- **Look:** `color` with `contrast` (0 to 1), `sharpness`, `warp`,
  `roughness`, `relief` (metres deep: a tile joint 0.002), `grain` (metres
  between growth lines); `seed` lays it afresh.
- **Lie:** `turn` degrees about the face (level, along x, at 0); `shift`
  [along, across] metres places a joint.

**A wood:** `"pattern": {"species": "white-oak", "cut": "quarter"}` lays
boards of it (`"kind": "rings"`: one log down a beam) with its own colour,
rings, rays, pores, knots; `color`/`contrast`/`grain` said after it win. `cut`
plain (arches), quarter (oak flecks), rift, end; `figure` curly or burl;
`knots` 0-1.

Patterns wrap corners and curves seamlessly. A call changes only what it
says; `"pattern": "none"` takes it off. Relief is cut in by `render_picture`
(low sun); the canvas only shades.

**A photo of a real surface** looks realest:
`"pattern": {"photo": "/full/path/oak.jpg", "size": 1}` (metres a copy
spans), laid in random patches, relief and polish read from its tones.
