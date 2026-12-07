# Shadow play (Ztabby, 28 s)

## The idea

Ztabby switches windows at a glance. The film tells it first only in shadows:
a low sun rakes across a plaster wall, and between the sun and the wall,
unseen, windows of glass and paper turn on a carousel. We see only their
shadows and the coloured light they bend onto the wall, stepping round with a
key click each time. Then the camera turns round and we see the windows
themselves, and the one picked lifts into the sun.

## Why it fits

A switcher is about seeing every window at once without looking for it.
Shadows let the film show the cycling before showing the thing, so the reveal
lands as the moment you find the window you wanted.

## The set

* A plaster wall, warm white, with texture that rakes in low light.
* A turntable of six thin window cards, some clear glass, some tinted glass,
  some opaque, each carrying a small app picture, in a ring.
* A polished stone floor.
* Light haze.

## The light plan

| Light | Where | What it reveals |
| --- | --- | --- |
| Sun: directional, warm, low (altitude 12 degrees) | Behind the carousel, aimed at the wall | Long shadows of the cards on the wall, coloured caustics through tinted glass, sun shafts in the haze |
| Bounce: soft fill | Off the wall back toward the cards | The cards' faces after the camera turns round |

## Shot list

| # | Time | Shot | Camera | VFX it carries |
| --- | --- | --- | --- | --- |
| 1 | 0 to 6 s | The wall in low sun. Card shadows step across it, one step per key click | Slow drift left along the wall | Moving shadows |
| 2 | 6 to 11 s | Coloured caustic patches slide over the plaster as tinted glass passes the sun | Focus pulls from a dust mote close to the lens to the wall | Focus pull, caustics, haze |
| 3 | 11 to 16 s | The camera swings round the carousel to look into the sun: the cards are rimmed with light, bevels gleaming | Orbit 180 degrees, fast in the middle | Motion blur on the orbit, travelling gleam |
| 4 | 16 to 22 s | One card lifts and turns to face us; the sun's gleam runs across its edge; the others go soft. The music's big moment at 17 s | Push in on the picked card | Reflection in the stone floor, extruded solid lit by the sun |
| 5 | 22 to 28 s | End card: the Ztabby wordmark extruded, its shadow on the wall. Line: `Every window, one glance.` | Hold with a slow drift | Shadow from the sun |

## Materials

Plaster wall, clear and tinted glass cards with bevelled edges, polished stone
floor.

## Music

A key click per step of the carousel, a warm pad, a lift as the camera turns
round, a bright chord when the picked card faces us. Mastered to -14 LUFS, no
rise over 6 LU in half a second.

## What it must not look like

No grid of screenshots, no app window opening, no title cards between features.

## What Photonz needs for it

* A sun with a keyed angle: `set_light kind sun`, keyed.
* Cards on a turntable: a group turned in the room. Under real light a group
  is one card today, open on the real-light task.
* Caustics through tinted glass: glass with transmission is built (glass slice
  of the real-light task); tinted transmission to check at build time.
* A focus pull and motion blur under real light: missing today (filed).
