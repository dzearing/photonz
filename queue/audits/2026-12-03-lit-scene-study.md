# A lit scene: what the look needs, and which engine draws it

Task `photonz-renders-a-lit-scene-one-light-real-shado`, first pass, 2026-12-03.
Reference frames were read from the cached films under
`~/Movies/Photonz Sizzle Masters/brand-refs/` (this Mac only; none are in the
repo, which is public): Microsoft Designer `LPBC-lP-LQM` and `10-RZZyQ05w`,
and the Windows 11 films `u1irwZNKhH0` and `TYjBvl7OX_4`.

## Is it 3D, or 2.5D? Confirmed on the Fluent films

The earlier study (`2026-12-01-product-shots-study.md`) said most of the look
is 2.5D, from one Designer beat. Checked on the others:

* **Windows 11 (Fluent).** The UI is flat glass cards (prompt bars, lists, a
  Copilot pane) laid over live footage: flat planes, frosted, with a soft
  shadow under each and the footage's own depth of field. Nothing in the UI
  has volume. 2.5D throughout.
* **Designer 2022.** The app's screens are flat cards with a little visible
  thickness, standing on a set under one soft key light from the top left,
  each throwing a soft shadow onto the set. The props (cakes, rolling pins,
  ribbons of paint) are full 3D renders; the geometric ones (pills, tubes,
  discs, rounded blocks, a cylinder plinth) are simple solids.
* **Window light.** Several Designer frames lay a soft pattern of window or
  leaf shadow across the whole set (a "gobo"). Not asked for here; noted.

So the UI half of every reference is flat pieces in depth under one light.
The props split: simple rounded solids are in reach; organic modelled props
(food, tools) are a modelling job no editor does, and are out of scope.

## What the scene look needs, scored

0 to 5, the references being 5. "Before" is Photonz before this task;
"now" is after this pass.

| Ingredient | Before | Now | What it takes |
|---|---|---|---|
| One scene light every piece shares (direction, softness, colour) | 0 | 4 | Built: Light on the frame, Photoshop's Global Light angles, softness, strength, shadow colour. Not keyable yet. |
| Shadows cast by depth, landing on the pieces behind, shaped by them | 1 | 4 | Built: each piece throws onto every depth behind it, cut to exactly the part of each that shows; further in front is further off, softer, lighter. A per-layer drop shadow was the 1. |
| Contact darkening where pieces nearly touch | 0 | 3 | Built as a tight dark shadow under 48 pt of gap. No ambient occlusion in corners. |
| Thickness and a lit edge on a turned panel | 0 | 0 | Next slice; the slab task (`a-window-turned-in-space-reads-as-a-lit-glass-sl`) builds it on this light's direction. |
| A sheen across glass | 0 | 0 | Same slab slice. |
| Depth of field | 0 (unreachable) | 3 | The renderer already blurred by distance; now on the Camera section (Focus, Blur Level) and set_camera (focus, blur). Not keyable. |
| Rounded solid props with a material | 0 | 4 | Pass 2: Material (Matte, Glossy, Frosted) on any layer, lit by the scene light from a surface worked out of the layer's own outline; Layer > New Prop makes a pill, tube, ring, sphere or block. |

## The engine, from a measured spike

The bar: a 1080p scene of twelve layers keeps 30 fps in playback on this Mac
(about 33 ms a frame), and the 60 Hz canvas wants 16.

**2.5D in Core Image (built).** Measured in `SceneLightPerfTests`: a 1080p
frame of twelve pieces at four depths with the camera moving, so every frame
is drawn whole. The first version threw one shadow per piece per depth behind
it and cut each one to what it landed on: **30.0 ms lit against 4.7 ms
unlit**, a third of that in the cuts, a third in the blurs. Working the light
at half size, blurring wide shadows a further step down, skipping depths a
shadow cannot reach, and cutting once per depth after every piece is down
(instead of once per shadow) brought it to **16.7 to 17.5 ms lit against 5.0
ms unlit**: inside 30 fps playback with room to spare, about a millisecond
over a 60 Hz canvas in this, the worst case of twelve pieces all in depth.
Memory: one half-size coverage picture per piece, held only for the frame:
at most 4 MB for a piece filling a 1080p frame in Core Image's working
format, far less for a card, and let go when the frame is done.
It fits the existing camera and layer model exactly: depth is the layer's
own 3D depth, the light is a setting of the frame beside the camera.

**A small Metal renderer for rounded solids (distance fields).** Not built in
this pass. It is the right tool for the props: a pill, tube, ring, sphere or
rounded block is a few lines of distance function, lit by the same light, and
runs as one Core Image kernel per prop, so it composites as a layer like any
other and stays under the one camera. It is not the tool for the UI, which is
flat pictures.

**RealityKit offscreen.** Not spiked, on purpose. It would need a second
scene model (entities mirroring layers), a second camera to keep in step with
ours every frame, and a texture upload for every picture layer on every frame
a recording plays; the task's own rule is no second camera and no second
scene model, and nothing in the references needs a mesh renderer for the UI.

**Decision:** 2.5D compositing in Core Image for light and shadow (built),
and a distance-field kernel for props when they land. No RealityKit.

## Measured bars

* A piece moved forward makes its shadow on the card behind it grow and
  soften (`SceneLightRenderTests`, the shadow under a piece down one
  column): at 30 pt in front it reaches 22 px, fades from 90 to 10 percent
  over 17 px and darkens the card by 37 levels at most; at 160 pt in front it
  reaches 108 px, fades over 72 px and darkens by 23. A flat render (no
  light) reaches 0.
* The shadow lands only where something is behind: past the card's edge
  the picture stays clear (alpha 0), and a piece nearer the camera is never
  shaded by one behind it, whatever order the two are listed in.
* Still open: the lit edge and sheen bars (slab slice), the prop blur bar
  (props slice), the jitter bar under a moving camera, and the Designer beat
  rebuilt and scored.

## Pass 2: props and materials (2026-12-03)

The props were planned as an analytic distance-field kernel per prop kind. They
landed as something more general: one Core Image kernel that works out a
rounded surface from ANY layer's coverage (blurred by half the curve, read as
a quarter circle rising from the outline) and lights it with the scene light.
A circle comes out a sphere, a fully rounded box a pill, a ring's border a
bent tube, a box with a small curve a block with a flat top, and a word or a
screenshot a lit slab. No prop is drawn by its own code; New Prop only picks
a shape, a colour and a finish.

* **Measured bars** (`MaterialRenderTests`, a 200 pt mid-grey disc, light at
  120 / 60): flat, both halves read 128 and 128. Glossy: 147 on the lit side
  against 97 away, a highlight reading 255 up and to the left. Matte: 127
  against 92 with nothing over 134. Frosted: a rim reading 249 against 158 in
  the middle. The outline moves by at most 2 levels of coverage. A block's
  flat top reads 128, its lit top edge 127 and its far edge 77.
* **Depth of field on a prop:** a 160 pt glossy sphere in focus has 0 px of
  edge between 10 and 90 percent coverage across its middle; 300 points
  behind focus (Blur 4) it has 38 px.
* **Cost:** the lit 1080p frame of twelve pieces at four depths with ten of
  them wearing a Material, camera moving, 17.5 ms median against 16.6 ms for
  the same lit frame without (`SceneLightPerfTests`): about a tenth of a
  millisecond a solid, the blur worked a step down in size for a wide curve.
* **Still open:** the jitter bar under a moving camera with the light on; the
  slab's thickness and sheen on a TURNED panel (a Frosted material gives a
  flat window a lit rim, but its surface is shaded in the layer's own plane,
  not turned with it); the light keyable; the Designer beat rebuilt and
  rescored.
