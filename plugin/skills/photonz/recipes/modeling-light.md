# Daylight, lamps and the camera in a model

`set_daylight` puts a modelled solid under the real sun and sky. Its layer
becomes a photograph taken standing in it, ground and sky all round, the
camera metering itself: a room is never just dark. Build first, dress it
(`recipes/modeling-architecture.md`), then light it.

```json
{"place": "Copenhagen", "date": "2026-09-21", "time": "16:30", "weather": "clear", "north": 90,
 "view": {"eye": [1.8, 1.5, 2.1], "target": [-0.6, 1.1, -1.5], "fieldOfView": 60}}
```

- **`time`**: by the clock there, or that day's own `sunrise`, `noon`,
  `goldenHour`, `sunset`, `blueHour`, `night`. **`weather`** `clear`, `hazy`,
  `overcast`. The answer gives `sunDirection` and `sunHeight`.
- **Sun through a window**: `north` says where north lies on the model
  (degrees clockwise from its back, -z). Sun comes in where the window faces
  `sunDirection`; turn `north` until it does. Low sun reaches deep.
- **`view`**: stand it inside, back in a corner, eye 1.4 to 1.6 m, target a
  little lower. Outside, 35 to 45 degrees.
- **Openings** must be holes. Glaze with `tinted-glass` or `clear-glass`, or
  leave open. A room needs its ceiling and all four walls, the one behind the
  camera too, or light leaks in.
- **Exposure** is the camera's own. `stops` nudges it, `ev` holds it (15 full
  sun, 9 a bright room, 5 a lamplit one), `white` in kelvins, `look`
  `filmic` or `neutral`.

## Lamps

`model_solid` `lamp`, no `steps`: a working fixture as a part.

```json
{"layer": "L", "part": "Side lamp", "group": "Lights", "lamp": {"kind": "table-lamp", "at": [1.9, 0.5, -1.8], "lumens": 500, "kelvin": 2700}}
```

- **`kind`**: `pendant` and `downlight` (`at` is on the ceiling), `sconce`
  (`at` on the wall, `facing` degrees from +z out of it), `strip` (under a
  shelf; `up` in a cove; `size` its run), `table-lamp`, `floor-lamp`.
- **`lumens`** as on the bulb's box: 400 to 800 a lamp, 1000 a main light.
  **`kelvin`** 2700 warm, 4000 cool. **`light`** its dimmer, 0 off.
- Three small warm lamps read better at night than one bright one.
- Say the `part` again with what changes. `arrange` copies them.

## A day passing

On a video, key two times: `{"time": "6:00", "seconds": 0}`, then
`{"time": "22:00", "seconds": 10}`. Lamps come on with `key_part` `property`
`light` on their group: 0, then 100 around `sunset`. Look at `sunrise`,
`noon`, dusk and night before you export; a still takes seconds, an export
several seconds a frame.
