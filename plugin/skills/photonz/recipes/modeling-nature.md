# Plants and water

## Plants

A plant is a **part** grown by rules: `model_solid` `plant`, no `steps`, in
the garden's or room's layer. Its body is the box it fills.

```json
{"layer": "L", "part": "Oak", "plant": {"kind": "broadleaf", "at": [-3, 0, -4], "height": 8, "seed": 3, "season": "autumn"}}
```

- **`kind`**: `broadleaf`, `conifer`, `palm`, `birch`, `shrub`, `hedge`,
  `lawn`, `tall-grass`; in a pot `indoor-plant`, `fern`, `succulent`.
- **`at`**: the middle of its foot (y the ground, a deck, a sill).
  **`height`** grows the kind's shape that tall; **`size`** `[w, h, d]` sets
  the box: a hedge's run, a lawn's spread (`h` its blades, 0.04 to 0.1).
- **`seed`**: another plant of the kind. A row of trees is one plant and
  `arrange` `copy` with `copies`: each copy grows its own.
- **`season`**: `summer` unsaid; `autumn` turns each tree its own warm
  shade; `winter` bares broadleaf, birch and shrub. **`clip`** (hedge,
  shrub): `box`, `rounded`, `ball`, `cone`.
- **Change one**: its `part` and only what changes, `{"part": "Oak",
  "plant": {"season": "winter"}}`; `at` or `height` regrow its box.
- The answer's `parts` give each plant's `kind`, `season`, `seed` and box
  `bounds`. Leaves glow with the sun behind them. They wear the box's top
  face, bark its bottom, pot and soil its sides (`set_model` `surface`
  recolours). The modelling view shows the box.

## Water

`"material": "water"` on the solid that fills the basin (its own part, top a
few centimetres under the rim, bottom on the floor; floor, sides and deck
are other parts). It bends what is under it and mirrors the sky at a graze.

```json
{"layer": "L", "surface": "Water", "material": "water", "finish": {"wind": 0.3, "color": "#7FC8C8"}}
```

- **`wind`** 0 still (a mirror) to 1 rough; 0.25 unsaid. Under a
  `set_light` `sun` the waves lay a moving net of light on the floor; keyed
  `seconds` play them.
- **`color`** tints it over its depth. A pool's blue is mostly its floor:
  a pale `square-tile` with a pale blue `tint`.
- Look low across it (sky) and from above (the floor's light).
