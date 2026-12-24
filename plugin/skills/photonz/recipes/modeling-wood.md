# Wood: floors, beams, frames

Lay a wood with `set_model`'s `pattern` (or `model_solid`'s) on `raw-wood`:

```json
{"layer": "L", "surface": "Floor", "material": "raw-wood",
 "pattern": {"species": "white-oak", "layout": "herringbone", "finish": "oiled", "start": "left"}}
```

- **`species`:** its own colour, rings, rays, pores, knots.
- **`cut`:** `plain` (arches), `quarter` (straight; oak flecks), `rift`
  (straight, plain), `end`. `figure`: `curly` or `burl`. `knots` 0-1.
- **`finish`:** `raw`, `oiled`, `satin`, `gloss` (a clear coat that mirrors),
  `painted` and `stained` (colour in `tint`), `whitewashed`, `weathered`. A
  `tint` alone stains. Rooms: `oiled` or `satin` floors; `gloss` is a piano.
- **`layout`** lays a floor in one step, every board its own grain and shade:
  `plank`, `wide-plank`, `herringbone`, `chevron`, `basketweave`,
  `versailles`, `block` (end grain). It brings its usual board size; `size`
  after it (metres wide) resizes, `stretch` is lengths to a width.
- **Where it runs:** `turn` 90 (beside `pattern`, not in it) runs boards away from the camera, the look of
  most rooms. `start` (`left`, `right`, `back`, `front`, `none`) puts the
  first full board on that wall.
- **Timbers run themselves.** On a beam, post, rail, leg or frame part a
  species with no `layout` is one length of wood: grain down its longest side,
  rings on its cut ends, whichever way the part is turned. Model each member
  as its own `part` so each is its own log.
- **A mitred frame** (a picture, a door casing) made as one flat body with an
  opening turns its grain at each corner by itself.

Same wood, another board: `seed`. Judge wood under low side light
(`set_light`), close enough that a board is over 60 pixels wide.
