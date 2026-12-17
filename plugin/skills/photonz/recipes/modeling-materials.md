# Materials that lie right

`set_model` dresses a model, or one surface (`Face<id>`), in a `material`, then
lays a `pattern` made by code on it. Sizes are the model's metres.

- **Kinds:** `noise` (plaster, stone), `cells` (tiles, flagstones), `stripes`
  (boards: `stretch` 8 is a board 8 times longer than wide), `rings` (grain).
- **One pattern a material:** wood finishes have grain, so boards are
  `stripes` on one; `relief` grooves the joints, no cutting.
- **Size is real:** `size` 0.15 is a 15 cm plank, 0.3 a tile, 0.006 a ring gap.
- **Look:** `color` with `contrast` (0 to 1), `sharpness`, `warp`,
  `roughness`, `relief` (metres deep: a tile joint 0.002); `seed` for another.
- **Lie:** `turn` degrees about the face (level, along x, at 0); `shift`
  [along, across] metres puts a joint where you want it.

Patterns fill space: they wrap corners and curves with no seam. A call
changes only what it says; `"pattern": "none"` takes it off. Check relief with
`render_picture` under a low `set_light` sun: a finished render cuts it in
(joints sink and cast shadows, tops keep the measured size); the canvas shades.

**A photo of a real surface** looks realest:
`"pattern": {"photo": "/full/path/oak.jpg", "size": 0.6}` (metres one copy
spans). The file stays put; it is made to tile, relief and polish read from
its light and dark. Shoot it square and evenly lit.
