# Product shots that look rendered: what makes the look, measured

Task `product-shots-that-look-rendered-ui-as-physical`. The reference is
Microsoft Designer's 30 s film `10-RZZyQ05w` (1920 x 1080, 24 fps), the Image
Creator beat from 1.96 s to 8.58 s: an app window on a pastel set, a pointer
clicking into the prompt and then Generate. Checked against `LPBC-lP-LQM`
(the 2022 launch film) and the Copilot and Microsoft 365 refs, which use the same
kit. Frames were read from the cached films under
`~/Movies/Photonz Sizzle Masters/brand-refs/designer/` (this Mac only; no
reference frame is in the repo, the repo is public).

## How they are made

Studio 3D, not screen recordings. The 2022 film was made by Microsoft's own
design team with the studio NotReal, and its frames carry "Screens simulated".
The UI is rebuilt from design files as clean layers, set in a 3D scene with
physical lights, materials and a real lens, then finished in a motion tool.
Most of what the eye reads as "rendered", though, is 2.5D: flat cards turned
under one camera, blur by distance, light and shadow as layer effects, and a
pointer that behaves like an object. That is Core Image work, so nothing here
needs a 3D engine.

## The ingredients, measured

Numbers are from the 5.6 s frame (window settled) and a 12 fps crop of the
Generate press (5.0 s to 6.0 s).

| # | Ingredient | In the reference | In Photonz before this task | Gap |
|---|---|---|---|---|
| 1 | **The pointer** | A glass arrow about 90 px across and 110 px tall in a 1080 frame: 6% of the 1500 px window's width, 10% of the frame's height, about 60% of the button it presses. A blue to violet gradient body, lit edge, soft violet shadow down and right. It turns in space as it flies (its outline changes from a dart side-on to a full arrow over about 4 frames), carries motion blur, and leans flat into the surface as it presses. No ring in this film. | Nothing. A recording's own cursor is about 1.2% of the window. A person can draw an arrow with the Pen and slide it with position keys: flat, white, no press. | **Largest the user named. Built in this task (slice 1).** |
| 2 | **Tilt and camera** | The window swung about 15 degrees (right edge away), rolled about 5 degrees in its plane, tipped a little; the camera never stops: across the 6.6 s beat the window turns from about 20 degrees one way to 10 the other, with a slow push in. | Layers turn about X and Y and move in depth under one camera, all keyable; the camera itself is keyable. | Covered. |
| 3 | **Depth of field** | The foreground prop (a glass tube, lower left) is very soft: its edges spread about 30 px. Background props are lightly soft (4 to 6 px). The window is sharp. | The model and renderer already blur a layer by its distance from a focus depth (`CameraFocus`), but nothing reaches it: no panel row, no agent tool. | Small. Filed as its own task. |
| 4 | **Light** | One soft key from the top left: shadows fall down and right. A wide soft diagonal sheen crosses the window's glass. A bright rim runs along the slab's top and right edges. | Shadows (several per layer, coloured), inner and outer glow, border. No sheen across a layer, no rim that follows a turned edge. | Medium. Part of the slab task. |
| 5 | **Materials** | The window is a thick frosted slab: 15 to 25 px of visible thickness along its bottom and right edges, a translucent pink tint with a fine grid in it. The inner card is raised white with a pink rim light. Props are frosted acrylic, glass and pale wood. | Blur behind (frosted glass), tint by colour and opacity, border, grain. No thickness on a turned card. | Large. Filed as its own task (a turned card can have a lit edge and depth). |
| 6 | **Button press** | Generate does not visibly sink; it brightens a little under the pointer. | No region of a capture can sink or light. | Small value, last. Not filed (left in the log). |
| 7 | **Spring timing** | The pointer decelerates into each spot over about 300 to 400 ms; the camera eases continuously; cuts land on the 103 BPM beat. | Ease out back, quint and expo curves; music beats on the timeline. | Covered. |
| 8 | **Props and set** | A pastel lavender sweep, floating props (tubes, rings, blocks, spheres) in the same space, out of focus. | Shapes with fills and blur can stand in as flat cards; no rounded solid props. | Large. Filed at p2 behind the slab. |
| 9 | **UI rebuilt as clean layers** | Simplified UI, bigger type, perfectly sharp at any angle. | Our captures are Retina screenshots, sharp at 1400 px drawn width; Separate into Layers splits a picture. | Content, not a feature: a person chooses what to capture. |

## Order to close the gap

1. **The pointer** (this task): the user's own words ("arrows clicking large
   buttons"), and the one ingredient that today has nothing at all.
2. **Depth of field reachable**: the renderer already does it; one panel row
   and one agent argument away.
3. **A turned card that reads as a slab**: thickness on its lower and right
   edges, an edge light that follows the turn, a soft sheen across it.
4. **Props**: rounded solids on the set, in the same space and focus.
5. **A button that gives under the pointer**: a region of a capture that
   sinks or brightens at a click.

## The before and after, scored

The same beat made from our own capture of Photonz (its editor with the agent's
prompt and send button), on a pastel set, by `Scripts/product-shot-reel.mjs`:
`--before` with what anyone could do today (a pointer drawn with the Pen and
slid between the two clicks with position keys), `--after` with `add_pointer`.
Everything else in the two shots is identical. Scored 0 to 5 per ingredient,
the reference being 5 on each.

| # | Ingredient | Before | After | What moved it |
|---|---|---|---|---|
| 1 | Pointer | 1 | 4 | Glass body, turn in flight, motion blur, squash and lean, shadow closing, ring. Short of 5: the body reads paler than the reference's deep blue to violet, and the arrow is broader. |
| 2 | Tilt and camera | 3 | 3 | Same window swing and drift in both. |
| 3 | Depth of field | 0 | 0 | Not reachable yet (folded into the camera task). |
| 4 | Light | 2 | 2 | The pointer's shadow now falls with the light, but nothing lights the window. |
| 5 | Materials | 1 | 1 | A flat card with a shadow (slab task filed). |
| 6 | Button press | 0 | 0 | Not built. |
| 7 | Spring timing | 2 | 4 | Settles with a small overshoot before each press, springs back after. |
| 8 | Props and set | 1 | 1 | Two blurred colour lights stand in for a set. |
| 9 | Clean UI | 2 | 2 | Same capture; a dark editor with a large empty canvas is a weaker hero than a simplified, bright UI. |
| | **Total of 45** | **12** | **17** | |

The pointer bar (`Scripts/product-pointer-bar.py`, the shot measured against
the same shot with no pointer), at each of the two clicks:

| | press (bar 6) | ring (bar 3) | colour (bar 0.25) |
|---|---|---|---|
| Before | 1.58, 0.96 | 2.21, 1.48 | 0.003, 0.027 |
| After | 7.32, 6.35 | 5.42, 4.91 | 0.348, 0.359 |

`queue/audits/2026-12-01-product-shot-pointer.json` is the audit. The side by
side with the reference (reference, before, after; whole frames over close-ups)
is on the Reels page, private.

## 2026-12-04: props are out

The user rejected row 8 as read: "these weird clip art 3D shapes, the sphere and the weird ring in the corner, and the pills. There's nothing in the professional ads [like that] ... You can create light effects that shimmer, maybe like a subtle sun shining through a window, kind of light bouncing around, ambient effects." The set now takes its atmosphere from the scene light (window, shimmer, bounce, haze) and nothing adds props by default: task `the-set-is-dressed-with-light-not-clip-art-shape`, study in `queue/audits/2026-12-04-set-dressed-with-light-study.md`.
