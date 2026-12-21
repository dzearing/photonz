# Water (and, as they come, living things)

**Water** is a `material` like glass: `"material": "water"` on the solid that
holds it (a pool's, a pond's, a glass's). It bends what is under it, mirrors
the sky at a graze and takes its colour over metres.

```json
{"layer": "L", "surface": "Water", "material": "water",
 "finish": {"wind": 0.3, "color": "#7FC8C8"}}
```

- **Build the water as its own solid** filling the basin, its top a few
  centimetres under the rim, its bottom on the floor. The basin is separate
  parts round it (floor, sides, deck).
- **`wind`** 0 to 1: 0 still, a mirror; 0.25 (the default) a breeze, short
  ripples; 1 rough, waves a metre long. Under `set_light` `kind` `sun` the
  waves gather the sun into a moving net of light on the floor under them;
  keyed `seconds` play them.
- **`color`** tints it over its depth: shallow water stays clear, deep water
  takes the colour. A pool's blue comes mostly from its floor: dress the floor
  pale (`surface` `square-tile`, `tint` a pale blue).
- **Check it from two heights:** low across it (the sky mirrored) and from
  above (the floor and its net of light).
