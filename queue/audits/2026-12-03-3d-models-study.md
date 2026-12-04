# 3D models as layers: which files, which engine, what it costs

Task `3d-models-as-layers-a-real-object-in-the-scene-l`, first pass, 2026-12-03.
Every number here was measured on this Mac.

## Which files a person brings

| Kind | Where it comes from | Read by the Mac? | What Photonz does |
|---|---|---|---|
| USDZ | Apple's own format; Reality Composer, Sketchfab and most stores offer it | Yes | Kept as it came, textures inside |
| USD, USDA, USDC | Pixar's format, Blender exports it | Yes | Rewritten as USDZ, so its textures travel inside the document |
| OBJ (+ .mtl, textures) | The oldest common format; every tool exports it | Yes | Rewritten as USDZ |
| PLY, STL | Scans and 3D printing | Yes | Rewritten as USDZ |
| Alembic | Film pipelines | Yes | Rewritten as USDZ |
| glTF, GLB | The web's format; Sketchfab and Poly Pizza hand it out | **No** | Refused by name: "turn it into USDZ first" (Reality Converter does it in one drop) |
| FBX | Autodesk tools | **No** | Same |

Measured: `MDLAsset.canImportFileExtension` on macOS 26 says yes to usdz, usd,
usda, obj, abc, ply, stl and no to glb, gltf, fbx, dae.

## Which way to draw them

**Chosen: SceneKit drawing offscreen, one model at a time, into our own Metal
texture, composited as the layer's picture.**

* It reads USD and OBJ with their physically based materials (base colour,
  normal, roughness, metal maps) exactly as the file made them.
* It takes a projection matrix as given, so the camera is ours: the model is
  drawn from an off-axis view of the document's one camera
  (`ModelView` in `ModelLayer.swift`), which lands every point of the model
  where the camera would put it (unit tested to 1e-6 of a point).
* Nothing in the document mirrors its scene. Each draw sets the one node's
  turn, the camera and the key light from the document and asks for one
  picture. There is no second scene model and no second camera.

**RealityKit (RealityRenderer)** was not chosen: it lights beautifully, but
it has no way to hand it our off-axis projection on macOS 26, so the model
would be seen through a camera of its own and drift from the cards around it.

**A Metal renderer of our own** was not chosen for this pass: it would have to
read USD materials itself. SceneKit already does, and costs a third of a
millisecond.

## What it costs (measured)

* **A model alone**, 100,000 triangles at 1920 x 1080 (a spike in /tmp):
  0.23 to 0.31 ms median GPU time, 1.1 to 1.2 ms at the 95th percentile, the
  first frame 15 to 50 ms (shaders compiling once).
* **On the composite path** (`ModelPerfTests`, PERF): the lit 1080p frame of
  twelve pieces at four depths plus a 100k-triangle textured model turning,
  camera moving: **24.0 ms median against 19.2 ms for the same frames without
  the model**. Playback at 30 fps has 33 ms. The 4.8 ms is the model's region
  drawn four samples a pixel, the wait for the GPU to finish it before Core
  Image reads it, and its shadow cast onto the set.
* **Reading a file**: an OBJ of 100k triangles takes about 290 ms to read
  (once, when it lands, and again only if its read copy was let go).
* **Memory**: the spike's whole process peaked at 98 to 121 MB, Metal and
  all. A model's picture is its region's size, four bytes a pixel (about
  2 MB for a 400 x 260 box with its room), let go when the frame is done; the
  four-sample target is memoryless on Apple silicon. At most six models stay
  read between frames; a model nobody is drawing is let go after that
  (`ModelRenderer.keptModels`, tested).

## A model's own lights and materials

* **Lights and cameras in the file are dropped.** One light and one camera
  decide every frame; a model brought in with a green light inside it is not
  green (`ModelRenderTests.drawsTheModel`).
* **Materials are kept** as the file made them, PBR maps and all.
* **The scene light is the key light**: it shines from the Light section's
  angle and altitude; its strength sets how much the key outshines the room,
  its softness how soft the model's shadows on itself are. A document with no
  light is lit by the standard one, and the light is switched on when a model
  lands (as New Prop does), so the model casts its shadow on what is behind.
* **The room**: a soft studio (bright above, mid grey horizon, dark floor)
  gives metal and gloss something to reflect. It is a tool, the same for
  every model, not content.
* **A screen**: a surface showing a picture or a clip glows with it (emission)
  with a little gloss over it, the way a laptop screen catches the room.

## Gotcha worth keeping

SceneKit applies changes to its nodes when a transaction commits, which
happens when a run loop turns. A render thread has none, so the first draw was
empty and later ones drew the last frame's pose. Every frame's pose, light and
screens are set inside `SCNTransaction.begin()` / `commit()` and `flush()`.

## Pass 2: words and shapes extruded into solids

**How.** The layer keeps its content (words stay retypable, a shape stays a
shape) and carries `Layer.extrusion` (depth, bevel, finish: matte, gloss or
metal). The renderer draws the layer flat at about 1600 px across, traces its
outline from its own coverage (`PictureEdge`, the same tracer a Border uses),
smooths the pixel steps out of the trace while pinning corners, and hands the
outline to SceneKit's `SCNShape` with a quarter-round bevel. The block is
drawn by the same model renderer: one camera, one light, the same tip and
swing handles. The front face wears the layer's own picture, so multicolour
words or a logo keep their colours; sides and bevel take the average ink
colour. Nothing knows what it is extruding: any font, a stroked ellipse, a
rounded rectangle, a PNG logo on a clear background.

**Room.** A solid's picture covers its box plus just the room its turned block
needs (every corner of the block projected through the camera,
`Extrusion.room`), not the half-box a model file gets.

**Cost (measured, `SolidPerfTests`, debug build, PERF).** 1080p, twelve lit
pieces plus a 1000 point headline extruded 70 points turning, camera moving:
**31.0 ms median against 22.6 ms without it**, the same as the 100k-triangle
model measured beside it in the same run (31.1 ms). The first frame traces and
builds the block and compiles shaders: 231 ms, once. Retyping the words
rebuilds it (a few ms to trace, the rest in SceneKit's triangulation).

**The product shot, scored on the nine ingredients.** `Scripts/product-shot-reel.mjs
--solid` builds the lit Designer beat with every prop a plain shape extruded
(a pebble from an ellipse with a full bevel, a pill, a stroked-ellipse ring, a
tube), against `--lit`'s flat-lit props, same build, same frame
(`2026-12-03-3d-models-pass2-product-shot-lit.png`, `...-solid.png`):

| Ingredient | --lit | --solid | Why |
|---|---|---|---|
| Pointer | 4 | 4 | Unchanged |
| Tilt and camera | 3 | 3 | Unchanged |
| Depth of field | 3 | 3 | Unchanged |
| Light | 3 | 3 | The solids take the same light |
| Materials | 2 | 2 | The window is still a flat card |
| Button press | 0 | 0 | Unchanged |
| Spring timing | 3 | 3 | Unchanged |
| Props and set | 3 | 3 | The tube and pill now show real ends and sides turned with the camera, but the shaded pebble reads no rounder than the old sphere and the metal ring reads flatter |
| Type | 3 | 3 | No headline in this beat |
| **Total** | **24** | **24** | |

Extruding pays off for words and logos (the reel), not for simple rounded
props, which the old shading already sells. What would move Props and
Materials is a textured model on the set (a device with the capture on its
screen), which pass 1 makes possible and the product shot does not use yet.

## Still open in this task

* Models in the light shafts (that task is not built yet).
* The product shot with a textured model on the set, scored again.
