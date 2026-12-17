# Materials that lie right

`set_model` dresses a model, or one surface (`Face<id>`), in a `material`, then
lays a `pattern` made by code on it. Sizes are the model's metres.

- **Kinds:** `noise` (plaster, stone), `cells` (tiles, flagstones), `stripes`
  (boards: `stretch` 8 is a board 8 times longer than wide), `rings` (grain).
- **Size is real:** `size` 0.15 is a 15 cm plank, 0.3 a tile, 0.006 a ring gap.
- **Look:** `color` with `contrast` (0 to 1), `sharpness`, `warp`,
  `roughness`, `relief` (metres deep: a tile joint 0.002); `seed` for another.
- **Lie:** `turn` degrees about the face (level, along x, at 0); `shift`
  [along, across] metres puts a joint where you want it.

Each pattern fills space, so it wraps corners and round faces with no seam. A
call changes only what it says; `"pattern": "none"` takes it off. Check with
`render_picture` under a low `set_light` sun: relief shows in raking light.
