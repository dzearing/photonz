# Materials that lie right

`set_model` (`model_solid`: whole solid) dresses a model, or as `surface` a
part, group or `Face<id>`, in a `material`, then lays a coded `pattern`
on it, in metres.

**Tuned:** `finish` sets what a material is picked for: `car-paint`
{`color`, `flake` 0-1, `flakeSize` metres, `gloss` 0-1}, `carbon-fiber`
{`weave` metres}, `tinted-glass` {`tint` 0-1: past 0.5 hides what is
inside}, `light` {`color`, `brightness`: 10 is a lamp on, `gloss`: 0 for a paper or frosted shade, `beam` 0-1: the
lens flares as it crosses, clear glass or not}, `water` {`wind` 0-1, `color`:
`recipes/modeling-nature.md`}. Dress the whole
model, then each `Face<id>` that differs (`chrome`, `rubber`). Judge it under
`set_light` `setup` `studio`. Black rubber: `#262729`,
no darker.

- **Kinds:** `noise` (plaster, stone), `cells` (tiles, flagstones), `stripes`
  (boards about `stretch` widths long), `rings` (grain).
- **Real size:** a bare `kind` is true size (boards 14 cm, tiles 30 cm).
- **Look:** `color` with `contrast` (0 to 1), `sharpness`, `warp`,
  `roughness`, `relief` (metres deep: a tile joint 0.002), `grain` (metres
  between growth lines); `seed` lays it afresh.
- **Lie:** `turn` degrees about the face (level at 0); `shift` [along, across]
  metres places a joint. Boards on sides stay level till that `Face<id>` turns.

**A wood:** `"pattern": {"species": "white-oak"}` lays boards of it; floors
laid herringbone, finishes, stains, beams and frames: `recipes/modeling-wood.md`.
**A real wall, stone, tile, brick, concrete or carpet** is one `surface`:
`recipes/modeling-architecture.md`.

A call changes only what it says; `"none"` takes it off.

**A photo of a real surface** looks realest:
`"pattern": {"photo": "/full/path/oak.jpg", "size": 1}` (metres a copy
spans; whole on a part that size), relief and polish read from
its tones.
