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

## Still open in this task

* Words and shapes extruded into solids (depth, bevel, material).
* The Designer beat and the lit product shot rebuilt with a model and scored
  on the nine ingredients, before and after.
* Models in the light shafts (that task is not built yet).
