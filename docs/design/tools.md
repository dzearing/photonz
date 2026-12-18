# Tools

All tool math lives in `PhotonzCore` (mostly `Geometry`) and is unit-tested. Views only translate gestures into geometry calls.

## Crop

- Marquee drag → `Geometry.clampCrop` (handles negative-size drags and canvas bounds).
- Whole-document crop: `PhotonzDocument.crop(to:)` rebases layer frames, drops layers left fully outside.
- Per-layer crop: `layer.crop` rect, non-destructive, applied at render time.
- UI: rule-of-thirds grid overlay, edge/corner handles, aspect-ratio locks (1:1, 4:3, 16:9, free), ⏎ commits, ⎋ cancels.

### Gestures (Next, `next-crop-draws-a-box`, 2026-11-03)

The box opens over the whole picture, so "a press outside it draws" left
nowhere on the picture to draw. The user: "what I really want to do is select a
box, rather than resize a box". So the tool draws the box you want, the way a
marquee is drawn. What a press does is `Crop.press`; the box a draw makes is
`Crop.drawnRect`; Space while drawing is `Crop.slidDraw` (all PhotonzCore,
`CropDrawingTests`). The canvas side is `CanvasCropGestures.swift`.

| Where | Gesture | Does | Pointer |
| --- | --- | --- | --- |
| Anywhere off a handle, inside the box or outside it | drag | draws a new box from the press to the pointer, replacing the old one; a pill under it says `W × H` | crosshair |
| The same | click (no travel past 3 points) | nothing: the box stays | crosshair |
| One of the eight handles | drag | resizes, keeping the aspect lock | resize arrows |
| While drawing | ⌥ | draws out from the press | |
| While drawing | ⇧ | keeps it square (a locked aspect already decides the shape) | |
| While drawing | hold Space | the box being drawn slides with the pointer; let go and drawing carries on from there | |
| Anywhere, Space held | drag | carries the box (pill says where it sits) | open hand, closed while carrying |
| Box up | ← → ↑ ↓ | nudge by 1, ⇧ by 10 | |
| Inside the box | double-click | crops | |
| | ⏎ / ⎋ | crops / cancels; ⎋ mid-drag puts the box back | |

Crop has no snapping (to edges, guides or layers) while drawing or while
resizing: the box is held inside the picture and pixel-aligned on commit.
Current keeps the old rule (a press inside the box moves it).

## Resize

- `PhotonzDocument.resize(to:)` scales all layer frames via `Geometry.resizeScale`.
- UI: dialog with pixel/percent units, aspect lock, common presets (50%, @1x from @2x screenshot).

## The picked layer's grips and keys (Next, `next-transform-modes`, 2026-11-01)

The selection on a picked layer: white square corners, a white pill just
outside each edge, and a turn knob with a clockwise arrow on a dotted stem off
the top edge. A chip beside the knob picks the mode, in the order the
operations apply: **Size**, **Skew & distort**, **3D**. The grips
look the same in every mode; a mode only adds controls (3D adds a depth grip
below the card). A tag under the frame says the size (in 3D the tip, swing and
depth) and, while the pointer rests on a grip, what it does. Design floor: the
user's approved prototype `docs/design/mocks/pages/selection-transform.html`;
geometry and hit order: `SelectionGrips` (PhotonzCore).

| Where | Gesture | Does |
| --- | --- | --- |
| Size, 3D | drag a corner | Resize keeping proportions, for every layer (pictures and shapes alike). |
| Size, 3D | ⇧ drag a corner | Stretch freely. |
| Size | drag an edge pill | Stretch one way. ⇧ keeps proportions about the middle of that edge. |
| Skew & distort | drag an edge pill | Skew: the edge slides along its own line in the picture's plane. |
| Skew & distort | drag a corner | Distort: that corner moves freely. ⇧ keystones: the corner across the same edge mirrors it. |
| Size | ⌥ drag a corner or pill | Resize from the middle: the opposite side moves by as much. |
| Any mode | drag the knob | Turn flat. ⇧ steps by 15°. |
| Any mode | double-click the knob | Turn back to 0°. |
| 3D | drag any edge pill | Tip (up and down) and swing (sideways) at once, whichever edge. ⇧ steps by 15°. |
| 3D | drag the grip below the card | Up pulls it forward, down pushes it back. |
| 3D | ⌥ drag any edge pill | Changes the camera's perspective (every 3D layer), a degree for every three points, with dashed lines to the vanishing point. |
| 3D | drag the perspective pill beside the chip sideways | The same, a degree for every two points. A click opens None, Subtle, Normal, Strong and a slider (`PerspectivePopover.swift`); the Info popover carries the same under Perspective, All 3D layers. |
| Any mode | ⎋ | Back to Size; the layer keeps its turn and depth. |

Why these keys. The user, 2026-11-01: "I consistently want the aspect ratio
preserved, and almost never want to stretch something." So a corner keeps the
proportions of anything, and Shift is the stretch, which departs on purpose
from Keynote and Pages (shapes free by default) and from Photoshop (Shift as a
toggle). Option from the middle is what Keynote, Pages, Freeform and Preview
all do. Keynote's Command-drag to rotate is not adopted: the knob turns.
Skew, distort and keystone have no Mac convention, so they are not modifiers
at all: they live in the Skew & distort mode (edge pill skews, corner
distorts, ⇧ corner keystones). The old ⌥-corner skew is gone. Two layer kinds
keep free corners because their size is set to something outside them: a
measurement, fitted to the element it measures, and a screen, set to a device
size.

### Skew & distort: the reshape belongs to the picture

`Layer.reshape` (`LayerReshape.swift`) stores each corner's offset as a share
of the width and height in the layer's own unturned plane, so a resize keeps
the shape and the flat turn, the flip and 3D all act on the reshaped picture.
The renderer warps the finished leaf picture onto its four reshaped corners
with one `CIPerspectiveTransform` just before the flat turn, padding the
extent so its middle stays the box's middle (`DocumentRenderer.reshaped`). In
Size and 3D the grips sit on the flat box round the reshaped picture
(`LayerReshape.outerBox`) with a faint dotted line of the reshape inside, and a
resize there is read back to the layer's own box
(`LayerReshape.frame(forOuterBox:)`); only Skew & distort grips the reshaped
corners. A click is read on the reshaped picture (`Layer.unreshaped`). Groups,
magnifiers, lines, arrows and measurements are not offered the mode
(`Layer.canBeReshaped`). Edit ▸ Transform ▸ Skew, Distort and Keystone put the
grips in the mode (Keystone makes a plain corner drag keystone until the mode
changes). Walks: `skew-and-distort-walk`, `keystone-from-the-menu-walk`.

### A 3D model is placed by what you see

A 3D model (`Layer.isModel`) wears the upright box round what is DRAWN, worked
out from its outermost points through its turn, its room, the camera and the
lit floor (`SolidPlacement.swift`, outline read by `SolidOutlineReader.swift`).
A drag hands over the box the person asked for and `solidFrame(of:drawnIn:)`
finds the frame to store. Its drawn box changes size as it crosses the picture,
so lining up, centring and Frame to Fit ask again until it holds still
(`settleMoves`), and a drag snaps with the box it has there (`landedBox`).

The chip says Size, 3D, then two buttons: **Sit on Floor** (the lit floor, or
the bottom of the picture where there is none) and **Frame to Fit** (as big as
goes, 8% clear). Both are in the right click and the Layer menu, and agents have
`sit_on_floor` and `frame_to_fit`. Corners and edges keep real proportions; ⌥
grows from the middle. Skew, Distort, Keystone and Corner Radius are not there:
they bend or cut a flat picture.

Which tool does what: the 3D grips, Tip and Swing turn the OBJECT. The camera
(the panel's Camera section, `set_camera`) looks from somewhere else and leaves it alone.

Nothing cuts a model. Its picture is drawn in a room worked out from the same
outline, its lens is Metal's (depth 0 to 1), and a corner radius on its layer is
not a mask.

### Reset each mode on its own

Right-click a button on the chip, or Edit ▸ Transform, for Reset Size, Reset
Skew & distort, Reset 3D and Reset All, each one undo step and greyed when it
has nothing to put back (`TransformReset.swift`, `EditorState+TransformReset`).
Size is the flat turn plus, for a picture, its size against its own pixels
(`Layer.ownSize`); a shape or text has no size of its own, so only its turn
counts. Reset Size puts a picture back at its own size, upright, about the same
middle. Skew & distort is the reshape and the old flat slant. 3D is tip, swing
and depth; the camera's perspective is every layer's and stays. A flip belongs
to none of them. Keys on a mode's values go with its reset. A mode with
something to reset wears a 5 point dot on its chip button (accent ringed white,
white ringed accent on the picked button), and a reset says its name on the tag
for 1.2 seconds. Edit ▸ Transform also gains Turn in 3D, which puts the grips in
3D; with the chip on, the Layer menu's Reset 3D Rotation folds into Reset 3D.
Walks: `reset-each-transform-mode-walk`, `transform-resets-from-the-menu-walk`.

## Skew / transform

- `Geometry.skewTransform(xAngle:yAngle:around:)` — affine skew about the layer center.
- Layer transforms compose: scale (from frame) → skew → translate. Stored on the layer in Phase 3 as a `LayerTransform` struct.

## Annotations (Phase 3, arrow redesign Phase 10)

`AnnotationContent`: arrow, rectangle, highlight, ellipse, line. Stroke width, color, start/end points in layer-local coords, plus `arrowheadScale` (arrow-only size multiplier), `cornerRadius` (rectangle-only), and `fillColorHex` (rectangle/ellipse interior fill, nil = outline-only; added 2026-07-03 with a Fill toggle + color well in the inspector — toggling on seeds from the stroke color).
- **Tool stickiness (one-shot by default):** drawing tools commit one shape, then revert to `.select` and select the new shape so it can be tweaked immediately (`EditorState.toolLocked == false`). **Double-clicking** a toolbar tool sets `toolLocked` (a white inner ring marks it) so it stays active for repeated drawing until the tool changes. `setTool(_:locked:)` / `lockTool`.
- **Rectangle corner radius:** `cornerRadius` rounds the rectangle's *own stroke* — `AnnotationRasterizer` strokes a `CGPath(roundedRect:)` (clamped to a capsule) — rather than relying on the layer-level `LayerStyle.cornerRadius`, whose rounded mask would clip the sharp stroke corners away (the "rectangle borders disappear when rounded" bug). Edited via the ONE "Corner Radius" slider under Effects (2026-09-03): the panel used to carry two of them, one here in the shape's own section and one under Effects, both labelled Corner Radius, and they fought — pulling the Effects one chopped the rectangle's corners off. Now `CornerRadiusRow` (`AnnotationInspector.swift`) drives `PhotonzDocument.setCornerRadius`, which writes `AnnotationContent.cornerRadius` for a rectangle, `LayerStyle.cornerRadius` for everything else, and clears the old mask off a rectangle it touches. `CornerRadiusSelection` (PhotonzCore) is what the row reads. Rectangles stroke with **MITER joins** (2026-07-03): the old round joins made a thick stroke fake a corner radius the inspector read as 0 — radius 0 must be truly sharp; a real `cornerRadius` curves the path itself.
- **ONE outline, and it is a Border (2026-09-08):** the line round a shape is a single ring, and it lives in ONE place: the Effects list. A layer used to be able to draw two — a shape's own stroke and a ring its styling drew — and at the same width the two land on identical pixels, so with both set the second silently won in a different colour. The Appearance panel then made it worse by offering an Outline row beside a Border you could add, which the user reported on 2026-09-07 as two controls with no way to tell which one you were looking at. So a box and an oval have no stroke of their own at all: their edge is a `BorderEffect`, with its own colour (gradient and all), width and position, and it can be retuned, reordered or taken off with the cross like any other entry. A freshly drawn shape arrives with one already listed (`AnnotationStyles.arrivingStyle`), so nothing you draw looks different. A document saved before this opens with its stroke converted, painting the same pixels (`Layer.retiringItsOutline`, `Sources/PhotonzCore/OutlineRetirement.swift`; proved in `OutlineFoldRenderTests`). A line and an arrow are the exception: their stroke IS the layer, so it stays in the shape's own settings beside the ending and the head size. On a label a Border outlines the LETTERS rather than the box, which is what a layer ring always did there. The one thing that is not pixel-identical is a rounded box: a stroke rode a path half its width inside the frame, so an 8pt corner under a 3pt line used to read 9.5pt at the outer edge; the ring hugs the box, so Corner Radius now means the curve you can see and the number you typed is left alone.
- **Arrows (Phase 10 redesign):** bold proportioned head via `Geometry.arrowhead(…, scale:)`; head size is driven by `arrowheadScale` (a user-facing multiplier). Per Phase 10.4 it must be made **independent of stroke width** so the thickness control doesn't grow the head, and the default scale is **1.0**. `Geometry.arrowShaftEnd` stops the shaft *inside* the head so the round line cap never pokes past the sharp tip (used by both the rasterizer and the live `CanvasView` preview). `Geometry.arrowheadHalfWidth` stays in lockstep with the wing math so frame render-padding can't drift. CURVED-arrow variant + tail flair + arrow style set are **deferred to Phase 14**.
- **Arrow captions (Next-only, `next-arrow-captions`, 2026-08-22):** an arrow can
  carry a `caption` — a label rendered as a **pill at the arrow's tail** with the
  measure chip's legibility treatment (capsule, border in the arrow's ink, white
  text) plus a soft drop shadow, drawn by the shared `PillRasterizer`
  (`PhotonzRender`) that the measure chip also uses. The pill's fill tone is the
  arrow color darkened ×0.55 (`captionChipColor` — the same ratio that pairs the
  measure defaults' #FF3B30 ink with its #8C201A chip), so any arrow color yields
  a legible pill. Geometry (`captionAnchor`, `estimatedCaptionSize`,
  `captionPadding`) lives on `AnnotationContent`; the builder reserves frame room
  (chip + shadow slack) exactly like `MeasureBuilder`'s chip reservation, and the
  chip footprint is hittable. Entry: with the flag on, **drawing an arrow
  immediately opens an inline editor** centered where the pill lands
  (⌘Return or a click away commits, Esc or an empty commit leaves the arrow
  plain);
  **double-click an arrow** adds/edits its caption; the `AnnotationInspector`
  has a Caption field. While a caption edit is open the composite suppresses
  just the pill (`EditorState.editingCaptionLayerID`), the arrow stays. Caption
  is non-destructive (baked at render time into the layer raster, so exports and
  layer effects carry it). Current release: flag absent, no entry points; a
  Next-authored document with captions still renders them (document fidelity).
  **Placement (2026-09-02):** `CaptionPlanner.plan` picks the spot (behind the
  tail when it fits, else beside it, on the picture) and stores it as
  `captionOffset` relative to the tail; `AnnotationBuilder.planningCaption`
  re-picks after every arrow change. **Dragging the pill** on a selected arrow
  (`CanvasView.captionDrag`, same grip-keeping grab as the caliper readout)
  pins it: `captionPinned` is set and `captionOffset` is the hand spot, which
  the planner then leaves alone (`CaptionPlanner.keepingOnCanvas` only pulls it
  back onto the picture). Live drag re-renders per move like the caliper head;
  the drop is one undo step (`EditorState.commitCaptionPlacement`); a press
  that never moved commits nothing. The inspector shows **Reset label
  position** while a pill is pinned (`AnnotationBuilder.releasingCaption`).
  **More than one line (2026-09-06):** plain Return types a newline, ⌘Return
  commits, and `ArrowCaptionEntry.caption` keeps the lines (each trimmed, empty
  first/last lines dropped). The pill is as wide as its longest line and as tall
  as all of them; several lines are CENTRED (`PillRasterizer.content` sets the
  alignment, `TextRasterizer.inkOffset` reports the frame inset so the rows land
  in the middle of the pill), one line keeps its ink-centring untouched.
  `captionPillHeight(forLines:)` reserves per line while `captionMinPillWidth`
  stays a one-line proportion, and `captionCornerRadius` takes a tall pill's
  curve from one line's share so four short words are not an egg on end. A pill
  that would grow off the picture is pulled back on by the same
  `CaptionPlanner.keepingOnCanvas` in the open field and in
  `AnnotationBuilder.captioning`, so what you watch is what lands. The
  inspector's Caption field is multi-line with the same keys.
- **Arrow styles (Next-only, `next-arrow-styles`, 2026-10-01):** `AnnotationContent.arrowStyle` is Clean (the geometric arrow) or one of four hand-made looks modelled on the user's references in `docs/design/references/arrows/`: Hand-drawn (25), Marker (27), Brush (28), Sketch (26). All four are drawn by `PhotonzCore/HandMadeArrow.swift` as a list of `ArrowInk` (strokes and fills, marked shaft or head) laid along an `ArrowSpine`, which is a quadratic so the coming bend only has to supply a control point. Every irregularity comes from `styleSeed`, stored on the arrow, so the canvas, a reopened file and every export draw the same hand; Reshuffle (right-click, Layer menu) picks a new seed and the tool moves to a fresh seed after every arrow. Every length is stated in the arrow's width or length, so a thicker arrow is the same drawing scaled (`ArrowStyleTests.detailScalesWithTheWidth`). The rasterizer, the live drag preview and SVG export all fill `HandMadeArrow.outlines`: stroke outlines and fills combined per part and filled non-zero, so overlapping pieces are one even wash. Fills are wound to match Core Graphics' own stroke outlines (`ArrowInk.strokeWindingIsPositive`), or the overlap of a fill and a stroke would be a hole. A hand-made arrow draws its own head and tail, so it drops the Ending and Ends rows; the frame pad is measured off the ink (`handMadeOverhang`). Picked from `ArrowStyleTiles` (VideoKit tiles drawn by the real rasterizer) in Appearance and in the arrow tool's popover. Walks: `arrow-styles-walk`, `arrow-reshuffle-walk`.
- Rendered by a CoreGraphics rasterizer in `PhotonzRender` (pixel-tested), then composited like any image layer.
- **Styling & per-object editing:** `AnnotationStyles` holds the per-shape defaults new annotations get — color, stroke width, `arrowheadScale`, `cornerRadius`, and `fillColorHex` — and persists to UserDefaults. EVERY inspector commit writes back to the shape's defaults, so "the next rectangle reuses the last-touched rectangle's settings" holds for all of them (corner radius was missing from `ShapeDefaults` entirely until 2026-07-03 — a user-reported bug). Two surfaces edit annotations: the toolbar **style popover** (color swatches + Width/Arrowhead sliders) sets defaults / restyles the selected one, and the Layers-panel **AnnotationInspector** gives per-object Color / Thickness / Head Size. Both preview live via `EditorState.previewAnnotationRestyle` (no history) and commit one undo step on release via `setAnnotationStrokeWidth` / `setAnnotationArrowheadScale`. (`AppState` was split into per-window `EditorState` + resident `AppCoordinator` in Phase 11.1 — see `capture.md`.) Endpoint-drag/resize remap goes through `AnnotationBuilder.restyled`/`updating`/`resized`.

## Text (Phase 3)

`TextContent`: string, font name, size, weight, color. Rasterized via CoreText (`TextRasterizer` also measures `naturalSize` and picks the family face nearest a `TextWeight`). Interaction: text tool click places an inline `NSTextView` editor on the canvas (zoom-scaled to match the final render); click-away commits a layer whose frame hugs the measured text, Esc cancels, double-click re-edits in place (the layer hides under the editor). Style popover gains font/size/weight menus for the text tool; current style persists via `TextStyles` in UserDefaults.

**Phase 13 text fixes (the "very buggy text" round):**
- **Font resolution:** "SF Pro"/"SF Mono" aren't matchable by family name (CoreText silently returns Helvetica), so `TextRasterizer.font(for:)` special-cases them via `CTFontCreateUIFontForLanguage(.system / .userFixedPitch)` + a weight-trait descriptor copy. "New York" was dropped (only reachable via AppKit's design API, which the render layer can't import) → "Baskerville". Resolved faces are memoized per `(family,weight)` to avoid a `fontd` XPC stall under parallel load.
- **Wrap + min width:** the inline editor box **hugs the typed text** (no longer spans to the canvas edge), wrapping at 60% of the canvas with an 80pt floor (`TextRasterizer.minimumTextWidth`, `naturalSize(maxWidth:minWidth:)`). Live editor and commit share `CanvasNSView.textWrapWidth`.
- **Resize = WIDTH-only re-wrap:** text now `allowsFrameResize` (`resizeWidthOnly`) — reverses the old 3.5 "text never frame-resizes" decision. Dragging a handle sets the wrap width and the text **re-wraps** (height auto-follows; no glyph stretch — text is excluded from the drag sprite). Holds under rotation via `Handles.anchoredFrame`, which keeps the corner opposite the dragged handle fixed in *screen* space (a plain resize swings it — the "resize after rotate is broken" bug).
- **Border outlines the GLYPHS, not the box:** a border on a text layer strokes the letter outlines (two-pass: fat border-colored glyphs underneath + normal fill on top → an OUTER outline that grows outward, fill intact). `DocumentRenderer` suppresses the box border for text; the glyph border is threaded into the raster cache key (`variant`).
- **Editing entry/exit:** **Return** on a selected text layer re-edits it (mirrors double-click); **⌘Return** in the editor commits (plain Return is a newline) via the `InlineTextView` subclass.

## Measure / Ruler (Phase 16, redesigned 16.12) — the user's PRIMARY workflow

A designer's redline tool for measuring gaps/sizes on a screenshot. The
**caliper** (a squared-U dimension bracket) is the single, opinionated measuring
interaction — the old free/diagonal mode and the line-vs-bracket form toggle are
gone. `MeasureContent` (`PhotonzCore/Measure.swift`) is its own
`LayerContent.measure` case; `MeasureBuilder` mirrors `AnnotationBuilder`
(layer/updating/resized/restyled). Tool = `.measure` (toolbar "ruler", shortcut
**i**, `createsMeasureByDrag`). Full design:
`docs/superpowers/specs/2026-07-23-caliper-redesign-design.md`.

- **A 3-point caliper.** `MeasureContent` stores `start`/`end` = the two **feet**
  (the measuring line, on the measured space, leveled to one axis) and
  **`headOffset`** = a signed perpendicular distance to the **head** (the closed
  outer bar carrying the chip). Its sign is the direction, so there is no invert
  control. `MeasureMode` is just `{horizontal, vertical}`. `caliperGeometry()`
  returns the feet, the two head corners, the label anchor (head midpoint), and
  the squared-U `path` (`footA → headA → headB → footB`). The legs point from the
  head toward the measured space.
- **Measured value** — `rawDistance` = the feet line's axis span (`|dx|` / `|dy|`).
  `MeasureUnit` **defaults to `pixels`** (raw image px); `points` divides by
  `PhotonzDocument.pixelScale` (≤0→1 guard). `label(pixelScale:)` =
  `%.<decimals>f <suffix>`.
- **Stroke width is in LOGICAL pixels**, rendered ×`pixelScale`, so a "1px" sizer
  line aligns to the image's pixel grid. Default 1; inspector offers 1/2/3px.
  The two head↔leg joins are **lightly rounded** (round line joins + a small
  `addArc` fillet), refined not cartoonish.
- **The label pill is part of the caliper's raster** — one image, every path
  (canvas, move sprite, thumbnail, export). It is centered on the head line,
  which is **cut around the chip** (a gap) so a translucent pill never reveals a
  stroke behind it. `MeasureRasterizer` fills the pill with the chip color at
  `chipOpacity`, borders it in the stroke color at full strength, and blits
  `TextRasterizer` glyphs (upright) in the text color.
  **History (16.15, 2026-08-22)**: the pill used to be a live Liquid-Glass
  `MeasureLabelView` (`NSVisualEffectView`) hosted in `CanvasNSView`, with
  `bakeMeasureLabels: false` on the interactive paths. That put the chip outside
  the render entirely, so nothing that acts on a LAYER could reach it — the
  Effects panel's opacity faded the legs but not the chip, and shadow/blend/
  transform were equally blind. Deleted, along with the `bakeMeasureLabels` flag:
  the caliper is one object, so it is one raster. The cost of that coherence is a
  label that resamples with the canvas when you zoom past 100% (exactly like text
  layers). Perf: baking adds ~0.25ms per caliper raster and ~0.5ms median to a
  12MP/10-caliper interactive drag (1.3ms vs 0.8ms); 12MP/10-layer interactive
  edit unchanged at ~5.4ms.
- **Interaction — placement** (`MeasurePlacement`): while idle a **hover snap dot**
  magnetizes to the nearest detected edge (⌘ bypasses). The measuring line is drawn
  **either** by click/click (click foot A, move, click foot B) **or** by a single
  **press-drag-release** (down at foot A, drag to foot B, release) — a drag past a
  small tolerance on the first press completes the line. Either way you then land
  in head-placement mode; a final **click** (or drag) sets the **head** (depth +
  direction = the cursor's signed perpendicular offset), completing the caliper.
  The axis is the dominant direction, feet snap along-axis to perpendicular edges,
  ⎋ cancels. On completion the tool **auto-reverts to Select** and selects the new
  caliper (the old sticky measure tool felt inconsistent with other apps).
- **Select / edit = 3 handles** (two feet + head; `MeasureHandleDrag`,
  `measureHandles`): a foot drag moves that end (the line stays level; snaps via
  the existing `EdgeSnapping`/`EdgeMap`, ⌘ bypass), the head drag changes only the
  offset/side (free). Values/label update live (`previewMeasureEndpoints`), one
  undo step on release (`commitMeasureEndpoints`), Esc restores. Move works via
  hit-testing (`Layer.contains` walks the caliper path).
- **Migration**: legacy `line`/`bracket`/`free` payloads decode and coerce to a
  valid H/V caliper (explicit `CodingKeys` keep the removed keys decode-only;
  custom `encode` writes only the caliper keys).
- **Inspector** (`MeasureInspector`): Unit (Logical/Actual) · Thickness (1/2/3px) ·
  **Label size** slider (`labelScale`, live preview via `previewMeasureLabelScale`,
  one undo on release) · three swatches: **Stroke** (ink + chip border), **Chip**
  (fill; its picker has `supportsOpacity: true`, so alpha 0 = no chip) and
  **Text**. No separate opacity slider — per-color alpha belongs in that color's
  picker, and whole-object transparency is the Effects panel's opacity, same as
  every other layer. (No Show-label toggle — the label is always on.)
  Defaults + memory live in `MeasureStyles` (PhotonzCore, persisted to
  UserDefaults): red stroke, `#8C201A` chip, white text, 2px, 20px label — plus
  `layerStyle`, so **effects carry too**: a drop shadow (or opacity/blur/border)
  tuned in Effects on one caliper is what the next one starts with
  (`captureStyleDefault` on every style commit; `addMeasure` applies it).
- **The caliper is image content.** Lines are ACTUAL image pixels (a "1px" caliper
  = 1 image px, not ×pixelScale); the label pill is sized in image px, so the
  pill and its head-line gap match at every zoom and the pill border equals the
  line width.
  Selection shows the two feet as handle dots; the head's grab is the readout
  pill itself (drag the number to move it), and the head dot is only drawn
  once the pill has left the head midpoint (label relocated or nudged past its
  own half width), since a dot on the digits made "121 px" read as "12 px"
  (`MeasureContent.labelCoversHeadHandle`).
- **Open follow-ups**: auto-detect `pixelScale` from the capture's DPI (fixed at
  1); tune `defaultHeadOffset`/corner radius to taste. (Label crispness past 100%
  zoom is the known trade of the one-raster model — revisit only if it bites.)

### Edge snapping (16.4–16.5, shipped 2026-07-02) — how the ruler finds UI edges

There is no UI tree in a screenshot; snapping comes from image analysis. The
design went through several user-tested revisions — the final model, and why:

- **The moving line snaps to parallel edges it actually crosses.** `EdgeMap`
  (`PhotonzCore/EdgeMap.swift`) stores block-summed (16px) **directional**
  Sobel fields — |Gy| for horizontal boundaries, |Gx| for vertical (directional
  matters: combined magnitude lets glyph stems smear a text band into noise) —
  and answers **windowed** queries (`horizontalEdges(inXRange:)` /
  `verticalEdges(inYRange:)`) where the window is the dragged ruler line's
  span. Global X/Y projections were tried first and FAILED: a baseline only
  spans its own text run and dilutes to nothing across a full-width image.
- **Acceptance = absolute floor only** (`defaultFloor` 0.12 on windowed mean
  gradient; hard unit edge ≈ 4.0/px). A window-relative threshold was tried
  and REMOVED — it drowned faint hairline borders sharing a window with a
  strong dark→white panel edge (raw ~0.15 vs ~3.4). Noise stays under ~0.08.
- **Luma landings**: `EdgeMap` also stores perceptual (sRGB) luma; each
  `EdgeCandidate` carries `edgeBefore`/`edgeAfter` = the first **visually
  clean background** row/col walking from the gradient peak toward each side
  (residual ≤ 10% of the edge's own contrast). AA glow counts as element;
  sparse descender ink counts as background — the user measures from the
  BASELINE. Hard hairlines land on the peak row itself. Snapping uses the
  pointer-side landing, so a baseline→divider gap reads the number a designer
  expects.
- **Pick is strength-weighted** (`score = strength / (1 + distance/4)`), not
  nearest-wins — a real baseline a few px away beats an antialiasing ghost
  under the pointer; a faint divider still captures when alone.
- **Approach-side filtering**: candidates cluster into "runs" (gap ≤ 40px);
  a run of ≥3 lines only exposes the lines on the pointer's side of its
  midpoint — approaching text from below can snap baseline/box-bottom, never
  the topline.
- **App feel** (`CanvasView` + `EdgeSnapping`): snapping applies to the CREATE
  drag (anchor + growing corner) and corner-resize; **⌘ bypasses**; a decayed
  motion accumulator gates axes (decisive vertical motion suppresses X
  captures — no perpendicular guide bars); tolerance = `max(8pt/zoom, 4px)` so
  high zoom keeps a magnet; captured edges draw a full-span guide via the
  shared `snapGuideLayer`; un-captured axes round to the pixel grid.
- **Analysis cost**: one background pass per image (`EdgeMapAnalyzer`, ~2s
  debug on a 7MP capture), computed off-main in `EditorState` (gated to the
  measure tool / a selected measure), cached per `ImageRef`. Snapping is a
  no-op until the map lands.
- **Gotchas encoded in tests**: `render(toBitmap:)` writes rows TOP-first
  (an added "flip" mirrored every horizontal edge — caught only by an
  asymmetric fixture; symmetric fixtures hid it); calibration fixtures mirror
  measured rows from a real capture.

## Zoom callout (Phase 5) — signature feature

Select a box → magnified copy placed nearby with leader lines back to the source.
- `Geometry.zoomCalloutPlacement` picks the quadrant with the most free space, clamps on-canvas.
- `Geometry.leaderLines` connects the two nearest corner pairs.
- Rendered as a `ZoomCalloutContent` layer: source region re-rendered at `magnification`, styled with border + shadow + corner radius; source box gets a matching outline.
- Stays live: if the underlying pixels change, the callout re-renders (it references the canvas region, not a baked copy).
- **A turned box, an upright picture (2026-09-16):** turning a lens or a magnifier turns the BOX. What shows through it does not tip over with it: a blurred region stays lined up with the picture around it, and a magnified label at a jaunty angle is still readable. The renderer reads the canvas over the area the TURNED box covers, adjusts or magnifies it there, and takes the turn back out before the shared styling path puts it back (`DocumentRenderer.canvasTurn` / `upright`). The corner, the ring, the blur and the shadow all still turn with the frame, and a lens at no turn at all is byte for byte the pixels it always was, because both helpers short-circuit on an identity transform. A turned lens also WATCHES a bigger region (`Layer.backdropSource` applies the turn), so a change in a corner the turn swung into view redraws it.
- **It is the Lens set to Magnify now (2026-09-16, Next only):** the Zoom Callout and the Lens were two tools doing the same kind of thing — both draw the picture underneath, one magnified and one changed — so with `next-lens` on there is one slot on the bar and one **Lens** section in the panel. `LensKind` is the six the Lens tool offers: the five `LensAdjustment`s, plus `magnify`. **Nothing in the model moved.** A magnifier is still a `LayerContent.zoomCallout`, so the renderer, the SVG exporter, the dirty-region logic and every saved document are untouched, and a document opened in Current still has its Zoom Callout tool and its Zoom Callout section. Migrating the content on decode was considered and rejected for exactly that reason: the Lens ships in Next only, so a Current user who picked their migrated callout would have had no Magnification and no Shape at all.
  - The bar: `ToolBarLayout.bar(withLens:)` puts `.lens` in the callout's slot rather than beside it. `.zoomCallout` remains a working `Tool` (the flat bar, the overflow menu and a playtest `tool` step can still reach it), it simply has no slot in Next.
  - The keyboard: K is the Lens as you left it, Z is the Lens set to Magnify (`EditorView.magnifyShortcut`), the same letter-owns-a-member idiom `ToolGroup` uses. Z has meant "magnify a bit of this picture" since the callout existed and its button is gone, so without this it would silently do nothing.
  - Switching a picked layer between the six is `LensConversion`. Magnify to an adjustment keeps the box exactly where it is — you are looking at that box, it must not move out from under you. An adjustment to Magnify takes the lens's box as the SOURCE (the region it was covering, which is the region you meant) and re-places the box the way a freshly drawn callout is placed, and gives the layer the callout's ring if it has none: the source outline and the leader lines are drawn entirely in the ring's colour and weight, so a ringless magnifier is a one-point black hairline.
- **Where a callout is edited (2026-09-04):** its own two settings, Magnification and Shape, are the **Zoom Callout** section in the dock (`CalloutInspector`, `InspectorSectionID.callout`) in Current, and the same two rows (`MagnifierSettingsRows`) inside the Lens section in Next. They used to live in the tool bar's style popover, which a picked callout can never open: that popover belongs to the tool in your hand, and picking up a drawing tool clears the layer selection, so neither control could be reached at all. Everything else about a callout is a layer property with one home already: its ring is the LAYER's border, so the ring's color is the Border row in the Color section and its thickness is the Border slider in Effects, exactly as for any other layer. There is no `setCalloutBorderColor` any more, and the popover has no callout half.
