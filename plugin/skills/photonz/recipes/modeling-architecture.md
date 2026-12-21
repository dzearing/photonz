# What rooms and buildings are made of

Name a `surface` in `set_model`'s `pattern` (or `model_solid`'s). It brings
its own colour, true size, joints and polish, on any material:

```json
{"layer": "L", "surface": "Wall",
 "pattern": {"surface": "subway-tile", "layout": "herringbone", "tint": "#2F5D57",
             "grout": "#E8E4DA", "joint": 0.002}}
```

- **Painted walls:** `smooth`, `orange-peel`, `knockdown`, `skip-trowel`,
  `sand-swirl`, `skim-coat`, `venetian-plaster`, `limewash`, `stucco`. Paint
  colour in `tint`; `finish` is its sheen: `flat` (rooms), `eggshell`,
  `satin`, `semi-gloss` (trim).
- **Stone:** `carrara`, `calacatta`, `black-marble`, `grey-granite`,
  `black-granite`, `gold-granite`, `red-granite`, `quartz`, `travertine`,
  `slate`, `soapstone`. `finish`: `polished`, `honed`, `leathered`. Veins run
  over a slab's edges and corners by themselves: make the slab ONE solid.
- **Tile:** `square-tile`, `subway-tile`, `hexagon-tile`, `penny-tile`,
  `large-tile`. `layout`: `stack`, `running`, `herringbone`. `finish`:
  `glossy`, `matte`. `cutFrom` a stone or `terrazzo` instead of glaze.
- **`brick`:** `layout` `running`, `stack`, `flemish`, `herringbone`;
  `finish` `natural`, `weathered`, `painted`.
- **Concrete:** `concrete`, `board-formed-concrete`, `polished-concrete`,
  `terrazzo`.
- **Carpet:** `cut-pile`, `loop-pile` (berber), `shag`, `flat-weave`. A rug is
  its own part, 8 to 30 mm thick, lying on the floor so its edge shows.
- **`grout`** is the joint's colour, **`joint`** its width in metres. `size` is
  one tile's or brick's length; leave it out for the real one.

**Rails and fittings** are a `followPath` sweep, its profile a circle (round)
or a square, one part, dressed in `material`: `brushed-stainless`,
`polished-steel`, `powder-coat` (black, or any `color`), `wrought-iron`, `brass`, `bronze`.
Pattern `{"surface": "patina"}` on brass, bronze or copper ages it.

Dress each part, or `Face<id>`, for what it is. Relief shows
under low side light (`set_light`); from straight on, a textured wall is flat.
