# Measured in light (Photonz, 32 s)

## The idea

Photonz is mostly used to measure screenshots: gaps, sizes, alignment. The film
makes the measuring itself beautiful. One narrow blade of light is the ruler.
It sweeps across a dark slab, and every edge it touches catches, gleams and is
measured. Nothing flies, nothing floats: one room, one light, one sweep, and a
reveal of what the sweep has drawn.

## Why it fits

Precision is the product. A hard, narrow beam is the most precise thing light
can do, and a gleam running along a bevel is a line being measured. The film
never shows a feature list; it shows the feeling of a measurement landing.

## The set

* A wide floor of black glass (gloss high, a little roughness so reflections
  soften with distance).
* The hero: a slab of dark smoked glass, 16 by 10, lying low on the floor. On
  it, raised dimension marks extruded in brushed aluminium: a `|<- 24 ->|`
  bracket, an `8` gap mark, a corner radius arc, each with a real bevel.
* Haze over the whole room, thin, with slow dust.

## The light plan

| Light | Where | What it reveals |
| --- | --- | --- |
| Key: a narrow spot (cone 5 degrees, hard edge) | High left, on a slow track that pans it across the slab | The beam in the haze, the gleam on each bevel it crosses, the shadow each rib throws across the slab |
| Fill: none until the reveal | | The dark is the point |
| Reveal: a large soft window light | Straight above, fades up at 20 s | The whole slab as a Photonz canvas, the marks as one redline |

## Shot list

| # | Time | Shot | Camera | VFX it carries |
| --- | --- | --- | --- | --- |
| 1 | 0 to 4 s | Black. The beam slides in from the left through the dust and lands on the floor; its reflection runs toward us in the glass | Low push along the floor, 1 m above it | Volumetric beam (haze 3x surroundings), reflection |
| 2 | 4 to 9 s | The beam reaches the first aluminium bracket; a gleam runs the length of its bevel as the beam crosses it | Macro, slow slide parallel to the bracket; focus pulls from the gleam to the `24` behind it | Travelling gleam, focus pull |
| 3 | 9 to 14 s | The beam keeps sweeping; the `8` mark's shadow swings across the slab as the light moves; a quick whip follows the beam to the corner arc | Locked off, then a whip right | Moving shadow, motion blur on the whip |
| 4 | 14 to 20 s | The beam passes behind a raised glass rib: the rib bends a bright caustic line on the slab and leaves a dark gap in the haze behind it | Slow orbit 15 degrees round the rib | Beam cut by a piece (shadow gap), glass caustic |
| 5 | 20 to 27 s | The reveal: the window light fades up, the camera cranes up and back; the slab reads as a Photonz canvas, every mark a redline, all of it reflected in the floor. The music's big moment lands at 21 s | Crane up and pull out, ending three quarters top down | Reflection, extruded solids lit by the scene |
| 6 | 27 to 32 s | End card: the Photonz wordmark extruded in brushed aluminium on the slab; one last sweep of the blade leaves a gleam running along its bevel. Line: `Measure anything.` Holds 2 s | Slow push in | Travelling gleam |

## Materials

Black glass floor, smoked glass slab (transmission low), brushed aluminium
marks (metal, roughness 0.3), one clear glass rib (transmission high).

## Music

Minimal and exact: a soft tick on each mark the beam crosses (shots 2 to 4), a
low sustained pad under it, the pad opening into a wide chord on the reveal at
21 s. Mastered to -14 LUFS integrated, no rise over 6 LU in half a second: the
reveal lifts on the chord, not on a level jump.

## What it must not look like

No floating screenshots, no pieces flying in, no dive into a screen, no
headline beside a panel. It does not reuse the opening of
`the-photonz-reel-the-app-builds-itself-out-of-fl` (the user's storyboard).

## What Photonz needs for it

* Real light spot with a narrow cone and a keyed pan: `set_light kind spot`,
  keyed at seconds.
* Extruded dimension marks with bevels: `extrude` on shapes and words.
* A focus pull and motion blur under real light: missing today (measured
  2026-12-07, filed as its own task).
* A light that fades up at a moment (key the window light's strength).

## Shot, 2026-12-08

Built by `Scripts/measured-in-light-reel.mjs`; two passes, blind judge 3 out
of 10 overall both times against films at 7 to 8 (audit
`queue/audits/2026-12-08-measured-in-light-reel.json`). Lighting scored best
(6). Both judges' first note was the idea, not the craft: "show the actual
app", 32 s of grey fragments with no context. What could not be built: the
black glass floor, a rim light and the 5 degree blade (one light and a wall
only, filed as `a-lit-set-in-a-document-gets-a-key-and-a-rim-lig`).
