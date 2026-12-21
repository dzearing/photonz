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
   in). `material`, `color`; one part: `set_model` `surface` `Top` (a modelled solid's: `Face<id>`, `Sweep<id>`). On a
   video: `lengthSeconds` (5 s unsaid). Your own shape: model it first with
   `model_solid` (`recipes/modeling.md`), then stage it here like any piece.
3. **Placing.** A bottom near the top of what holds it (its `frame`) or
   the floor rests there, centred, as does a picture, device or model;
   one its keys move does not. Turn with `swing` only;
   `set_camera` `tip` 10, `focalLength` 85. On video `fly_camera`
   stops' `tip`, never a piece's: it leans off the floor.
4. `render_picture`: one plinth, few props.
5. **A long take of one big thing.** The set never ends: swing to 45
   or look over the wall freely, but stay above the floor (`tip` 0 up).
   `set_camera` `focalLength` before `fly_camera`. Turn it one way all through
   (`rotationY`); close on what is shown, back out between. A lamp is keyed
   dark plastic to `light` as it comes on, with a `beam` the turn crosses.
   Light at `altitude` 28, `angle` 100: near 90 it stands at the lens and
   washes sides out. Glass mirrors only what is there: hang a long, narrow
   `light` box (`add_solid`) over the piece, out of shot.
