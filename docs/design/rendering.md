# Rendering

## Pipeline

`DocumentRenderer.render(document, store:)` walks layers bottom-to-top:

1. Resolve content → `CIImage`. Image layers wrap a stored `CGImage`; text/annotation/zoom-callout layers rasterize on demand (`TextRasterizer`, `AnnotationRasterizer`, zoom-callout overlay) into a transparent-background image.
2. Apply layer-local crop (stored rect, never destructive).
3. Scale content into `layer.frame`.
4. Apply `LayerStyle`: gaussian blur (clamped-to-extent to avoid edge fade) → corner-radius clip → border (inner stroke) → geometric transform → center-based positioning → **shadow** → opacity (`CIColorMatrix` alpha vector). **Shadow is derived from the layer image's ALPHA silhouette** (a `CIColorMatrix` that tints the existing alpha, then blur + offset), so a diagonal arrow's shadow hugs the actual stroke pixels, NOT its bounding box. The shadow composites *after* positioning, or its expanded extent breaks centering.
5. Translate onto canvas, flipping top-left model coords → Core Image bottom-left. **This flip exists in exactly one place; never add another.**
6. `composited(over:)` accumulation, final `createCGImage` over the canvas extent. The same composite path backs `render`, `renderSprite` (drag float), scaled export, and thumbnails — so styling/shadow behave identically everywhere.

## Drawing at the zoom (crisp tile)

The canvas normally shows one document-sized composite stretched over however
many screen pixels the zoom asks for, which is why a label you placed used to go
soft past 100% while the one you were still typing stayed sharp — the draft is
drawn live by CoreText at screen resolution, the committed one is a picture of
the document.

`DocumentRenderer.renderTile(document, store:, region:, scale:, magnifyNearest:)`
draws just the part of the document you can see, at `scale` output pixels per
document point. It works by magnifying the DOCUMENT
(`PhotonzDocument.magnified(by:)` in PhotonzCore: every frame, crop, border,
corner, blur and shadow multiplied, content payloads untouched) and telling the
composite path what unit it is now working in:

- **Text** is rasterized straight at the tile's resolution.
  `TextRasterizer.rasterize(…, scale:)` scales the CONTEXT, never the type — the
  point size, the line breaks and the box are identical at every scale, so a
  label never shifts or re-wraps when its sharper copy arrives.
- **Everything else** (photos, annotations, measures, collages) is rasterized in
  document points and magnified, exactly the way the canvas magnifies the whole
  composite today, `magnifyNearest` included. So a screenshot still goes square
  and blocky past 2x, which is what somebody counting pixels wants.
- **Zoom-callout chrome** is drawn in document points and magnified afterwards,
  so its leader lines keep the weight they have at 100%.

The app side lives in `EditorState.refreshCrispTile()` (behind the `next-crisp-zoom`
flag): it redraws the visible rect after a 90ms settle, and `CanvasView` lays the
result over the composite in `crispLayer`, showing it only while it is still a
picture of the current camera and the current document.

The scaled EXPORT path (`render(_:store:scale:)`) still upscales the finished
composite with Lanczos and does not use this yet.

## Coordinate systems

| Space | Origin | Used by |
| --- | --- | --- |
| Model (canvas) | top-left | `PhotonzCore`, all tools, all UI math |
| Core Image | bottom-left | `DocumentRenderer` internals only |
| View | top-left, zoom-scaled | canvas view; converts via `zoom` factor |

## Performance budget

- Re-render after an edit: **< 16 ms** for 12 MP / 10 layers on M1.
- Interactive gestures must not trigger full renders per frame — preview with transforms, render on commit.
- `CIContext` is created once (`cacheIntermediates: true`); never create contexts per frame.
- Future: dirty-rect rendering (only recomposite the union of changed layer frames), `CIRenderDestination` straight into the canvas's Metal drawable.

## Testing approach

Renderer tests build small solid-color `CGImage`s, composite, and assert pixels at known coordinates (see `DocumentRendererTests`). Every new content rasterizer or style effect needs pixel tests with tolerance bands (GPU rounding varies by device — use >240 / <16 style thresholds, not exact equality).

## A shrunk photo in a document that plays is averaged onto the frame's pixels (2026-12-02)

A bitmap drawn smaller than its pixels in a document that plays (a video, a
keyed picture, a recording) is shrunk by an exact area average: each pixel of
the frame is the mean of exactly the part of the picture it covers
(`DocumentRenderer.areaShrunk`, a Metal Core Image kernel built at runtime with
`CIKernel.kernels(withMetalString:)`; whole-picture step and clip-zoom window
step). The plain bilinear resample at about half size moved an edge in stalls
and jumps on a slow zoom; a half-pixel Gaussian before it glided but kept only
0.69 of a still's edge strength on small type (the user: "REALLY blurry").
The area average moves an edge exactly with the picture (0.002 px off the
curve) and keeps 0.91 to 0.99 of the still's sharpness.

It must be drawn straight onto the frame's own pixels: Core Image rasterizes a
kernel's output on whole pixels and bilinearly resamples any fractional move
after it, which cost a fifth of the sharpness back. So where nothing turns,
warps or reshapes the layer, the part of a pixel the placement will land on is
taken into the kernel and the layer's box moves by it, leaving the placement a
whole-pixel move (`shrinkShift`, `partOfAPixel`). Turned or warped layers are
averaged on their own grid and resampled once after.

A device without Metal dynamic libraries cannot build the kernel and falls
back to the softened way (`softenedToShrink`), which glides and is softer;
`DocumentRenderer.shrinksByAveraging = false` forces it (reel, fallback test).
Still pictures are untouched. Core Image's Lanczos and bicubic scalers place
edges exactly but make small type flicker row by row, so they only enlarge.
Measured by `ZoomGlideTests` (jerk judged against an exact CPU area average of
the same zoom, sharpness against the same frame drawn still) and
`ZoomSharpExportTests` (an MP4 written for real: 0.915 of a still's edge
strength); 5 to 8 ms a frame for a 6 MP picture shrunk to 1080p, under the
softened way's 8 to 14.

## Sparks: trails and bursts in a lit room

A Trail and a Burst are entries in a layer's Effects list (`SparksEffect`),
drawn only where the document has a real light. Nothing is simulated step by
step: where every spark is at a moment is worked out from that moment alone, so
scrubbing back, the canvas and an export all agree.

1. `PhotonzDocument.withSparksShown` runs while the document is posed for a
   time. It walks the layer's keys back over the trail's life (and to each
   burst's moment) and leaves the piece's past poses on the drawn copy
   (`shownSparks`). That copy is never saved.
2. `SparkStage` turns those poses into places in the room, from where the piece
   stands now, and `SparksEffect` throws the sparks: random numbers seeded by
   the layer's id and the effect's place in its list, slowed by the air, pulled
   by Gravity, bounced once off the floor, cooling and shrinking to nothing.
3. `LightTransport+Sparks` draws them as soft streaks over the traced frame,
   added together before bloom. They are tested against each pixel's depth, dimmed
   by the glass they are seen through, blurred by the lens, and mirrored in a
   glossy floor.
4. Up to three stand-in lights a trail or burst light what is near. The trace
   samples one of them a hit, so a hundred sparks cost what one does.

A burst's beats are written down when they are picked, as its own times. Moving
the music afterwards does not move them.

Cost at 1280 x 720 with 376 live sparks: 1.18 times a canvas frame, 1.11 times a
finished one (`SparksPerfTests` holds both under 1.5).

## Real light holds still (2026-12-20)

A traced film must not blink where nothing moved. Three rules in
`LightTransportShaders.swift` `trace`, held by `RealLightSteadyTests`:

1. **The seed never changes with time.** Every frame draws the same samples,
   so a locked-off shot is the same picture every frame (Cycles' default).
   Film grain still changes per frame, in `compose`, from `quality.w`.
2. **Samples are spread evenly over the pixel.** `placeInPixel` deals Halton
   (2, 3) points in a per-pixel shuffled order, turned by a per-pixel offset.
   It must stay independent of the R2 sequence the lens (`openingPoint`) and
   the light picks use: sharing it drew the aperture's blades round
   (`CameraLensRenderTests`) and made a still grainier than a video frame.
   `Quality.sampleStart` starts the sequence elsewhere, for an unrelated truth
   in tests.
3. **Bounced light is divided by colour once.** `trace` sums the bounced
   light and `demodulate` divides it by the pixel's average colour before the
   à-trous smoothing. Dividing each sample by its own colour made a dark rail
   beside a bright wall come out brighter than either (bright crawling seams),
   and made tinted glass read milky.

`Scripts/reel-sparkle.mjs` (floor 15 of `Scripts/reel-floors.mjs`) measures
it off a film: pixels that blink on and back off between three frames, bar
0.007 per cent.

## A lit set never ends in view (2026-12-20)

The set's wall is built as big as the canvas and its floor twice as wide, and
all the light in the room is worked out from those. A swung, tipped or
pulled-back camera looks past them. What it meets there is `LitBackdrop`
(PhotonzCore, worked out by `LitStage.scene`): the wall carried on flat, bending
round toward the viewer far off to each side, and the floor with its curve
carried on under it. `setAhead` in `LightTransportShaders.swift` is the same
maths for the chip.

1. **Only the eye meets it.** A ray asks for it when it has met nothing (or only
   the back of the set) on the eye's own way, straight through panes included,
   or in the floor's mirror. Shadows, bounces and the light all round see the
   built room. A bigger wall box would have blocked light from behind the set
   and changed every frame already made.
2. **Straight on is the same frame**, within 1 level a channel. A camera that
   sees no further than the built wall (`isAllThatShows`) keeps its mirror too.
3. **A picture on the wall keeps its place.** Past its edge the edge's own
   colours run on, washing into each other the further out they go.

Held by `LitBackdropTests`, `LitBackdropRenderTests` and `LitBackdropPerfTests`.
A camera under the floor still sees the floor's dark underside.

## Places: a model by daylight and lamplight

With `SceneLight.daylight` set (Sun and Sky), a solid modelled here is a **place**: its layer is a photograph path traced from `ModelContent.placeCamera`, with open ground and sky all round (`DocumentRenderer+Place.swift`). Other layers composite over it as over any picture; a document with no daylight never enters this path.

- **Units.** Light is in thousands of cd/m² (radiance 1 = 1000). `LightTransport.photographed` multiplies every light by the exposure before tracing, so the trace always works near picture brightness.
- **Sun and sky.** `SunPosition` (sun and moon from place, date, time) and `SkyModel` (clear, hazy, overcast, twilight, night) are pure PhotonzCore. The sun is a disc of its real size, so shadows soften with distance.
- **Camera.** `LitPhoto` holds stops, held EV, white and look. Unset, a 72 line picture is traced first and metered (`Meter`): the log mean between the tenth and ninetieth percentiles, and the light's colour divided by the surface's.
- **Lamps.** `ModelerPart.lamp` (`LampSpec`) fills the part's box by rule (`LampFixture`), and `LitMesh.lighting` swaps the box for the fixture and hands back its lights. Over two lights, each look picks one by its share.
- **Clean edges.** Places of up to 2.4 megapixels are traced at twice the size with a quarter of the samples (same rays) and halved in linear light. Bounced light is smoothed apart from the surface's own colour, four times as readily as sharp light (`apart`), and pixels are told apart by the 3 by 3 round each, not one by one: one by one, each pixel's own luck survived and a lamplit wall was cloudy (its error over 8 pixel patches against a long render, 4.3 levels to 1.8; `aLamplitWallIsNotCloudy`).
- **Bounces go where the light is.** Before the samples, `learnLight` walks paths back from the view and `settleLight` turns what they found into odds: patches 0.3 m across by facing, 128 ways each. A matte bounce follows them four times in five (`mattePdf`, `matteBounce`), weighed so the light comes out the same (`bouncesGoWhereTheLightIs`). About 30 ms.
- **Glowing surfaces are lamps.** In a place, `light` on a part glows in real units (brightness 1 is 320 cd/m²), is dimmed by the camera's exposure, and is aimed at triangle by triangle (`LightTransport+Glows`, `sampleGlow`), so a bulb the size of a cherry lights a room cleanly.
- **Hard still:** a bare bulb inside polished metal, whose light leaves by the metal. Taking metal as rougher once light has scattered cleaned it but dimmed the wall by 5 levels, so it was dropped.
- **Lens.** `placeLens(for:)`: Filmic has the lens's falloff and grain and a close glow; Neutral has only the glow.
- **Strips:** a pass is sent in strips of rows, about 100 ms each and two in flight (`LightTransport.stripRows`), so menus and windows draw between them. A whole pass of a window was 950 ms in one piece. The picture is the same to the byte. A cut is not free: 100 ms strips trace about 7 percent slower than whole passes, 24 ms ones 31 percent.
- **Who draws what.** `PlaceMemo` keeps the last six. The canvas traces 40 samples at 1280; `finishesRealLight` stills trace 512 (shared out past 1.25 megapixels, 304 at 1080 lines), film frames 128, an agent's looks 96. While the modelling view is up the canvas rests, and Display ▸ Rendered (`renderedView`) traces rough, clear, then sharp, giving up the moment the view moves.
- **A layer drawn alone** (thumbnail, drag sprite, copy) keeps the document's light when it is a place; without it the picture came out white.
