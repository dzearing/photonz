# The 3D modeler's kernel

Status: kernel, store, model layer and the model_solid agent tool landed
2026-12-12; the first modelling view (Next, `next-modeler`) landed 2026-12-13
(task `a-3d-modeler-part-1-open-any-solid-and-edit-its`).

## What it is for

Direct modelling in the push-pull style: draw on the ground or on a face, a
closed shape becomes a face, pull a face into a solid or push it in to cut.
It has to be better than the polygon modellers on the user's two named pain
points: faces that refuse to form or turn inside out, and round things (a
circle is a 24-gon; joining or rounding curved faces shreds the geometry).

## The decision: our own exact kernel, in two halves

Logged 2026-12-12 after the spike the task asked for.

| Candidate | Licence | What it would give | Why not |
| --- | --- | --- | --- |
| Manifold | Apache 2.0 (forkable) | Guaranteed-manifold mesh booleans | Faceted: a circle is still a polygon, and it has no fillet of a radius, so the spike's test (round the meeting edge) is out of reach. Worth reading for robust mesh booleans later. |
| OpenCASCADE | LGPL 2.1 + exception | True B-rep, fillets | Millions of lines of C++; LGPL keeps obligations on every file we change and complicates a signed, statically linked app. The user wants code we own outright. Learn from, never vendor. |
| libfive | MPL 2.0 (kernel) | Implicit solids, smooth blends | MPL keeps modified files MPL; sharp edges are its weak point. Learn the method, write our own. |
| **Our own (chosen)** | ours | Exact curves and surfaces, exact blends | Costs us the writing, which is the point: no dependency, every line ours. |

So nothing was vendored. What was taken is methods, not code:

* **Boundary model** (`Sources/PhotonzCore/ModelerBody.swift`): corners,
  edges that are true curves (a line, or an arc of a true circle), faces that
  lie on true surfaces (a plane, a cylinder), loops of oriented edges. Pulling
  a circle makes a true cylinder. Triangles exist only in
  `ModelerTessellate.swift`, at whatever smoothness is asked for when drawing.
* **Distance form** (`ModelerField.swift`): every solid as an exact signed
  distance, a join or cut a min or max, a rounded join the rolling-ball blend
  (the rounded min/max published in Mercury's hg_sdf, MIT; formula only).
  Meshed by surface nets (Gibson 1998), written here. This is where joining
  and rounding round things lives, because two exact distances blend without
  ever reconciling two polygon approximations of one circle.
* **Triangulation** (`ModelerTriangulate.swift`): ear clipping with holes
  bridged in (Eberly's method, from his paper; no code taken).

## The spike's measured result

Two cylinders (radius 0.5) crossing at right angles, joined, the meeting
edge rounded with radius 0.15, meshed at a 0.03 cell
(`ModelerFieldTests`):

* 48,960 triangles, **0 open or tangled edges** (watertight)
* **0 slivers** under 5 degrees anywhere; smallest angle 19.1 degrees
* on the rounding: 5,246 triangles, largest stray from the true surface
  0.0007 (2 per cent of a cell)
* the rounding is a true quarter circle of the radius asked for (checked to
  1e-12 on the field)
* known cost: the sharp rims of the end caps stray up to 0.36 of a cell,
  because surface nets round a sharp edge to cell size. Dual contouring (a
  corner placed by the least-squares fit of the surface's planes) fixes that
  and is the next step for this half.

## Robustness

Every operation checks what it changed (`check(changedSince:)`: loops close,
each edge walked once each way by at most two faces, outlines anticlockwise
about their face, holes the other way, no loop crossing, every closed solid of
positive volume) and either leaves a sound body or throws and leaves it
exactly as it was. A push that would leave an unsound solid is not refused
blindly: it is searched back to the furthest distance that is sound and says
so (`ModelerError.wouldCut(at:)`), so the tool can stop there.

The fuzz (`ModelerFuzzTests`, 8 slices of 1,250 = 10,000 random draws on the
ground, shapes inside faces, splits and push-pulls): 0 faces failed to form, 0
inside out, 0 broken solids, 0 push-pulls whose volume change was not exactly
area times distance.

## Where model data lives (built 2026-12-12)

A body is value-typed and Codable, but it does not go inline in the document:
its bytes (`ModelerBody.stored()`, JSON) sit in the store under a `ModelRef`
of kind `pzsolid`, the way pictures do (`ImageRef`) and model files do. The
layer is a model layer whose `ModelContent.modeled` (`ModeledSolid`) holds
that ref and the colour; `PackageIO` saves and opens it beside the model file.
History holds refs, so undoing a push-pull swaps a ref, never a body, and the
document still compares cheaply (agent tools compare documents on every call).

The renderer draws `ModelerBody.mesh(detail: .standard)` through the same path
as a solid made from numbers (`PrimitiveModel.make(_:colorHex:)`), one named
surface per face (`Face<id>`), so faces are dressed one by one with set_model
and lit by the real-light path with no second renderer.

**The file is `.scn`, not USDZ.** SceneKit's USDZ writer merges surfaces whose
materials are alike and keeps one name for them: 4 or 8 faces of one colour
came back all named after the first, 5 and 6 came back in pairs (measured
2026-12-12, `ModeledSolidRenderTests`). A body's faces are all one colour until
something is worn, so the archive is SceneKit's own, which keeps every name
and the colour as given (sRGB, not the linear-P3 trick a USDZ needs).

As the body grows the layer's box follows it at the same points per metre and
the same place (`ModelerPlacement`): the renderer centres a model in its box
and fits it across and down, so the box's middle stands for the body's middle.

## The agent's way in: model_solid

`model_solid` (`AgentModeler.swift`, app side `EditorState+Modeler.swift`):
steps (draw a rectangle, circle or polygon on the ground or a flat face, split,
push-pull; a face by id or `last`) that land as one undo step or not at all,
answered with every face (id, centre, facing, size, area, holes), the volume
and the bounds. A rectangle on a standing face runs level across it and up it
(`ModelerPlane.drawingAxes`). Checked live on the probe on 2026-12-12: a block
with a door pocket, a round window and a chimney, one undo for the three.

### Drawing in the air (added 2026-12-14)

`{"draw": "polygon", "on": "air", "points": [...]}` draws a face standing in
its own plane (`ModelerFaceChoice.air`, the kernel's `draw(_:on: nil)`, best
fit plane by Newell, facing the way its corners turn anticlockwise). Pulled
out it is a solid of its own. It cannot yet be pulled while it touches
another solid: push-pull's collision rays (`freeTravel`) count a corner of
the other solid grazing the moving face's edge as a hit, so it is drawn a
millimetre clear. Ignoring grazes was tried and let real run-ins through (the
fuzz measured volume misses in 7 of 8 slices), so it was taken back. The
house showcase (`Scripts/playtest/modeler-house-walk.json`) builds its gable
roof (end profile pulled 7.8 along the walls, overhanging every side) and its
cantilevered upper storey this way, because a corner pushed through to the
far side and a pull past the edge below are both still refused (part 1's
task carries both).

## The modelling view (built 2026-12-13)

Layer > New 3D Layer (command `new_3d_layer`, Next only behind
`next-modeler`, on by default there) swaps the canvas for a 3D view: one
area, one purpose. It always begins a new, empty one, whose layer (called 3D
Layer) is made by the first step. Layer > 3D Tools > Edit 3D Layer, or a double
click, opens the picked one. The tool bar's 3D Layer entry does whichever
fits (`ModelerDoor.opens`), and so does the older command `model_a_solid`.

### What to start with (2026-12-26)

The user: "there are way too many layer options ... New 3d shape is what I
expected to build a 3d shape. instead 'model a solid' is." New Prop, New 3D
Shape and Model a Solid are gone from the Layer menu, and an empty 3D view
asks instead (`ModelerStart.swift`, tested; `ModelerStartPanel.swift`):

* **Clay**: a ball two metres across, a brush in hand. **Skeleton**: one ball,
  Balls in hand. **Draw**: Rectangle in hand, as before. **Shape**: eleven
  shapes, in the same place. Every picture is made by the app from the steps
  it stands for.
* They stand over the tool bar, never on the ground. They go once anything is
  in the model or a tool is taken up; an undo back to nothing, or Escape
  before anything is made, brings them back. A second Escape leaves.
* **Where the old shapes went** (`ModelerStartShape`): Box, Rounded Box and
  Cylinder are drawn and pulled, so their faces push and pull. Sphere, Cone,
  Pill and Pedestal are turned on a lathe, Ring and Arch are swept: exact,
  one smooth piece each. Draped Cloth and Curtain are sculpts of the same
  fall, in velvet: their folds are no shape a face can hold. The five props
  are Pill, Cylinder (tube), Ring, Sphere and Rounded Box (block).
* Model > Parts > Add Shape (`modeler_add_shape`) puts one beside a model that
  has begun, never longer than it is.
* `new_prop`, `new_3d_shape` and `add_solid` still work for agents and make
  what they always did; layers already made that way open and draw unchanged.
  Where the 3D view is off (Current), the Layer menu is as it was.
* **Lathes**: a sweep round a closed circle whose profile reaches the circle's
  middle is laid out from the middle rather than mitred, so a ball or a cone
  closes (`ModelerSweep.axle`). It was refused before.

* **Everything it decides is pure and tested** (`ModelerSession.swift`,
  `ModelerSessionTests`): the camera (an orbit about a target, its rays and
  projection), what a ray lands on (nearest face, else the ground), the grid,
  typed sizes ("2.5", "250cm", "3,2", "3x2", "12in", "2'"), the tools and
  their keys, and the session that turns press, drag, release, click-move-click,
  double click and typing into `ModelerStep`s. The app only draws what it says
  and runs the steps through `EditorState.modelSolid`, so each is one undo.
* **The picture** is a SceneKit view (`Sources/Photonz/Modeler/`) drawn
  through the session's camera, so a ray cast from a point lands on what is
  drawn there: the body's faces (`ModelerBody.mesh`), its edges
  (`edgeLines`, the seam of a round face left out), a faint metre grid on the
  ground with red, blue and green axes, the shape being drawn in white on a
  dark edging (`ModelerPreviewMarks.swift`; the line key is in UX-PATTERNS §7),
  and a patch of the fine grid on the plane being drawn on. This is the
  working view; the canvas still renders the layer under real light.
* **What is drawn over the model is in the scene** (2026-12-24): picks, hover,
  corners, cage points, Select's box, sizes, snap hints, the view cube and the
  Rendered picture. Each viewport has a `ModelerMarkLayer`; its shaders find
  every mark's place with the camera of the very frame that draws the model,
  so the two cannot slide apart. As views over the 3D view they reached the
  screen two frames early, 30 to 60 points off in a fast turn. A new overlay
  goes in `ModelerStage.over`, never in a SwiftUI or AppKit view.
* **A camera's move is made off the main thread** (`ModelerSceneHand`):
  SceneKit keeps the scene locked while it waits for the display, and each
  move held the main thread for up to a refresh. Only the newest waiting move
  is made. A change to the model itself is still made on the main thread,
  after the hand has settled, and so is a sculpt's, whose drawing depends on
  the camera.
* **Tools and keys** (live only while the view is up; it takes every plain key
  through `TimelineKeyRouter`, so no picture tool's letter fires under it):
  Select (Space; its drag orbits, Shift pans), Rectangle (R), Circle (C),
  Push Pull (P; Option copies the face out; a double click repeats the last
  distance). Esc drops what is being drawn, or leaves the view. Two fingers
  orbit, Shift pans, a pinch or wheel zooms toward the pointer; the middle
  button orbits.
* **Done leaves the model as you were looking at it** (2026-12-26). Done gives
  the layer the camera's angle (`ModelerSeenAngle`: a tip, a swing and a flat
  turn, since a camera's yaw and pitch cannot be copied onto a layer one for
  one) and the eye it was seen from (`ModelLens`, `ModelContent.seenThrough`),
  and brings the whole model onto the canvas (`PhotonzDocument.standAsSeen`).
  Four-up uses the perspective viewport, whichever is active.
  * **The lens is the model's own.** `ModelView(projection:layer:box:)` draws
    it from an eye held to its middle, in its own metres, so the sides keep
    their proportions wherever it is slid to and however big it is made, and
    one left in Parallel stays parallel. The document's camera, moved, moves
    that eye by the same share of its distance. One partly out of sight
    when Done is pressed, or stepped into, is looked at straight on instead.
  * **Every Done follows the view** until somebody turns the model on the
    canvas or keys its turn (`takesItsAngleFromTheView`: still at `leftAt`).
    An agent's model, never left by Done, keeps the way it was put.
  * With a real light one camera takes the whole picture and the lens is not
    used: the angle is matched along the line of sight. On a lit floor the
    model only swings, so it stays upright. Under Sun and Sky nothing is
    turned, since the picture is a photograph.
  * **Its light.** A modelled solid is read back at the colours it was drawn
    in, under less light than a model file (`modelledKeyScale`,
    `modelledRoomIntensity`), so its top never burns to a white page's white;
    and the light stays put when the layer is turned flat (`Shot.roll`).
  * It is not an undo step: `History.applyOutsideHistory` puts it in every
    snapshot, so Undo takes back the last modelling step and the angle stays.
    That call does not draw, so `closeModeler` calls `rerender()`.
  * `ModelContent.leftAt` remembers the angle Done gave, so the size tag does
    not show a turn nobody made (`chosenFlatTurnDegrees`) and Sun and Sky can
    lay the layer flat and put it back (`layPlacesFlat`).
* **Faces have the same names outside the view** (`ModelSurfaceLabel`): Top,
  Front, Front 2, Round Face, Rounded Edge. Only the label changed; the stored
  names (`Face9`) are what documents and agents use, and they still work.
* **A push that would run into something stops short of it** rather than
  failing (`ModelerSession.settledDistance`): the clean distance the kernel
  reports, less a millimetre when the full clean distance itself touches.

## Drawing across edges, lines and the eraser (built 2026-12-13)

`ModelerImprint.swift`, tests `ModelerImprintTests` and the fuzz.

* **Imprint.** A shape or a run of lines drawn on a flat face is cut into it
  where it lies on it: the face's edges it touches or crosses are split there,
  what runs past the face or along one of its edges is dropped, and a loose end
  that divides nothing goes with whatever it hung from (so the overshoot of a
  line is trimmed by itself, in one step). The face then re-forms as a planar
  arrangement: its own edges walked the way it walks them, the new ones both
  ways, and at each corner the next edge is the first turning clockwise from
  straight back. Anticlockwise loops are outlines, clockwise ones holes (each
  to the smallest outline round it), a loop passing one corner twice is split
  there, a new edge a loop walks both ways (a bridge to a hole) is dropped and
  the loops traced again. The largest piece keeps the face's id. Arcs meet
  lines and arcs exactly (line and circle, circle and circle), so a circle
  centred on an edge cuts a true half disc.
* `draw(_:on: .face)` and `split` try the strict inside-only path first (the
  fuzzed one) and fall back to the imprint when it says `outsideFace`;
  `drawLine(_:on:)` is the imprint for an open run.
* **Erase** (`erase(edge:)`): an edge between two pieces of one flat face
  joins them (traced together the same way; lines left dangling or bridging go
  too; straight edges meeting in line at a corner left with two edges become
  one); the only edge of an open face takes the face; an edge where faces meet
  at an angle is refused (`wouldOpen`), so a solid never opens by accident.
* **A face as seen.** Rounds and bevels are kept beside the sharp body, so a
  face has two outlines: the sharp one the solid is made of, and the one drawn
  with its rounds taken off. Everything a person or an agent reads or aims at
  (offset, snapping, tape, sizes) uses the second, `seenSides` in
  `ModelerSeenFace.swift`, as lines and true arcs. A stroke that ends on it is
  carried on under the round to the sharp edge, when that closes something.
  Follow Path carries that outline too, and a copied face is the face seen.
* **The right answer.** `Combo.problems` says a result is sound;
  `ComboExpected.verdict` (`Tests/PhotonzCoreTests/ModelerExpected.swift`) says
  it is what was asked for, per tool, from the triangles drawn before and
  after (`ComboSeen`) and never from the tool's own code. The combination
  matrix and the random runs ask both after every step.
* **In the view:** Line (L) clicks corners on a face or the ground, snapping to
  the first corner (closing makes a face), to corners and edges lying in the
  plane (within 0.01 rad of the eye), or the grid; a run that divides a face
  lands as one step, otherwise it keeps drawing; a typed length sets the next
  side. Eraser (E) lights a line it can take away in edged red and
  erases it on click. Agents: `model_solid` steps `line` and `erase`.
* **Fuzz** (8 x 1,250): shapes across edges, lines past both sides (some bent
  once) and erases added. Volumes are compared coarsely and, on a miss,
  again at one degree an arc segment: splitting an arc moves a coarse
  polygon's volume by up to 0.3 per cent with nothing wrong in the solid.

## Follow Path: a profile swept along a path (kernel built 2026-12-14)

`ModelerSweep.swift`, tests `ModelerSweepTests`, `ModelerSweepBodyTests`,
`ModelerSweepPerfTests`; task `sweep-a-curved-profile-along-any-curved-path-the`.
SketchUp calls it Follow Me.

* **What is kept.** A `ModelerSweep`: a flat profile (loops of lines, cubic
  Beziers and three-point arcs, outline then holes; its (0, 0) rides the
  path, x across to the right looking along the path, y up), a path (lines,
  cubics, arcs, helices; open or closed), how it is held (`follow` or
  `level`) and whether its ends are capped. The body keeps sweeps beside its
  faces (`ModelerBody.sweeps`, nil when none, so older bodies store the same
  bytes) and draws each as one surface `Sweep<id>`; it counts in the body's
  box, volume and edge lines. Not yet a B-rep face: the push-pull tools,
  picking and Move do not see a sweep.
* **No twist.** Each run between joints carries a frame turned by the
  smallest rotation from the run before (the discrete double-reflection
  frame). `level` sets each run's up to world up made square to the run
  (falling back to the carried frame on a vertical run). A closed path's
  frame is turned back evenly along its length so its ends meet.
* **Mitres.** Every joint's cross-section lies on the plane halving the
  turn; each profile point runs straight between joints. A turn over 170
  degrees is refused. Smooth joins (under 0.5 degree) share normals; sharp
  ones split them.
* **Folds.** Where a profile point's track would step backwards against the
  path (a bend tighter than the profile reaches, two corners closer than its
  depth), the steps are merged into the point where its line in meets its
  line out, the way an offset curve is trimmed; the mesh reports where
  (`trimmedAt`). A path that comes back on itself closer than the profile
  reaches (a U-turn narrower than the moulding) is not a fold but an
  overlap: `validated()` finds it (triangles passing through each other,
  `ModelerMeshSoundness.crossings`, an AABB tree) and refuses it rather than
  leave it tangled. Joining such overlaps needs booleans between solids.
* **Checks.** `ModelerMeshSoundness`: corners welded, every edge walked once
  each way (watertight, nothing inside out), specks and needles counted, the
  volume. The ten-case set passes all of it, plus no self-crossings.
* **Agents.** `model_solid` step `followPath` (`profile`, `holes`, `path` or
  `{"helix": ...}`, `closed`, `hold`, `open`, `reshape`).
* **Speed** (debug build, CPU-ruler ms): the moulding along a 200 stretch
  path 80 ms (129k triangles); a room's moulding re-swept 0.35 ms.

## Blueprints: reference drawings to trace (built 2026-12-14)

`ModelerBlueprint` (PhotonzCore) is a picture stood in one flat standard view
(top, front, right, back, left, bottom). It belongs to the **document**
(`PhotonzDocument.blueprints`), not to a solid, because a car is modelled as
several solids that all trace the same drawings and the drawings go in before
any solid exists. Pixels stay in the image store behind its `ImageRef`; the
package writer saves them (`PackageIO.imageRefs`). It is never part of a
model's triangles, its canvas picture or any export.

- Where it shows (`showing(in:)`): a viewport whose camera looks from its view
  draws it flat behind everything (no depth, drawn first, so the model, its
  edges and the grid draw over it); a perspective viewport draws it standing in
  place, hidden by faces in front, only when `inPerspective`. SceneKit does it
  with one category bit per viewport (`ModelerViewport.Category.blueprint`),
  two nodes per blueprint, and only moves, sizes and fades them after the first
  build (`ModelerViewport.fit`), so a drag costs no texture upload.
- Real size: two pixels and the distance typed between them
  (`sized(from:to:distance:)`), the first pixel staying put; or a width.
- Its own plane is the view's, mirrored when `flipped`, then `quarterTurns`
  clockwise: drawings come in either facing, and a plan is often drawn across
  the sheet while the side view runs along z.
- In the view: drop a picture on a viewport or View > Add Blueprint…; Select
  picks an unlocked one where no part of the model is under the pointer, a drag
  on the picked one slides it; right-click: Set Size…, Rotate 90°, Flip,
  Opacity, Show in Perspective, Lock, Delete (a locked one offers only Unlock);
  View > Show > Blueprints hides them all. Agents: `set_blueprint`.
- Sizing by hand (2026-12-27): a picked one has a mark in each corner
  (`cornerMarks`), and a drag on one sizes it from the corner opposite
  (`sized(corner:to:)`), its proportions kept. Dropped in, it is picked and the
  view says "Drag a corner to size it". All of it works while sculpting too: a
  click beside the clay picks the picture, the first stroke lets go of it, and
  a right-click there is the picture's own menu. The first agent to sculpt a
  head put the reference in after the clay and could then neither size it nor
  move it without leaving the clay.
- ⌥⌘1 and ⌥⌘3 again, once the view has been turned out of a flat one, go back to where
  that one was, not to a fresh fit (`looking(from:turnedFrom:)`), so clay and
  reference still line up. A look at ⌥⌘0 in between keeps the place too
  (`ModelerController.show(_:)`); a pan, zoom or flight of your own starts
  afresh. Front came back at the corner view's size until a sculptor's press
  landed 60 points off the clay because of it. A drag that turns the view out
  of one with a picture behind it says how to get back (`wayBack`).
- A flat view's eye stands 100 metres back, whatever the zoom
  (`ModelerCamera.away`): it draws the same, and zoomed in on a face, Back no
  longer has it inside the head. The camera is faced by its own axes, never by
  `simdLook`, which faces the wrong way for an exact half turn: Back came up
  empty after a zoom.
- Perf: four 4K blueprints, all also standing in Iso, cost within noise of a
  four-up orbit frame (0.5 ms at most measured, `ModelerViewportPerfTests`).

## Smooth objects: a cage and its subdivision surface (built 2026-12-15)

`ModelerCage.swift`, `ModelerCageEdit.swift`, `ModelerBody+Cage.swift`; tests
`ModelerCageTests`, `ModelerCageEditTests` (with the 2,000 edit fuzz),
`ModelerCageBodyTests`, `ModelerCagePerfTests`; task
`smooth-modelling-by-shaping-a-cage-subdivision-s`. Blender's subdivision
modelling, written here (no OpenSubdiv dependency).

* **What is kept.** A `ModelerCage`: points, faces as point lists
  (anticlockwise from outside; quads, triangles and ngons), creases on edges
  and points (weight 0 smooth to 1 fully sharp, sharpness `10 w²` as
  Blender's, 1 is infinite), and two levels, the modelling view's (default 2)
  and the render's (default 3). The body keeps cages beside faces and sweeps
  (`ModelerBody.cages`, nil when none) and draws each as one surface
  `Cage<id>`; it counts in the body's box and volume.
* **Smooth** (`smooth(solidWith:)`, agents `{"smooth": face}`) turns a solid of
  flat faces with straight edges and no holes into a cage; round faces and
  holes are refused in words.
* **Subdivision.** Catmull-Clark with semi-sharp creases (DeRose, Kass and
  Truong; OpenSubdiv's rules: smooth, crease, corner, and a fractional blend
  the level a crease runs out); open edges are sharp and an open border's
  corner stays put. `ModelerSubdivision` is the plan for one cage shape: each
  level a table of weighted sums (cage points in, surface points out), plus
  how surface corners share normals (split along fully sharp and open edges,
  so a crease is a true hard edge in the shading too), and for every
  triangle the cage face it came from. Plans are kept by shape (faces,
  creases, level; `ModelerCageLive.swift`, `ModelerCagePlanCache`) with the
  surface last made from each, level by level; asked again with points
  moved, only what they reach is worked out again (the plan read backwards,
  `ModelerCageReach`), then the normals of the faces round them. A 5k quad
  cage at level 3: 4 ms a drag frame (was 484 ms), plan 1.9 s once (debug).
  Level 0 is not kept (a many-sided face is cut by where its points are).
* **Edits** (each leaves a sound cage or throws and leaves it as it was):
  move / rotate / scale points, extrude faces as one piece per connected
  piece (each along its own facing), extrude open edges, inset face by face,
  loop cut N rings (stops at a non-quad, which gains the points), slide a
  loop, bridge two faces, merge points, dissolve edges or points. A crease
  rides with its edge (split halves keep it).
* **Sound** (`problems()`): every face 3+ distinct points, no edge on three
  faces or walked the same way twice, no stray point, one fan of faces round
  every point.
* **Drawn.** The modelling view draws the surface at the view level and the
  cage as a light blue grey wireframe (`ModelerViewport.Look.cageColour`);
  the canvas, real-light render and export draw the render level.
* **Agents.** `model_solid` steps `smooth` and `cage` (`do` move, rotate,
  scale, extrude, inset, loopCut, slide, bridge, merge, dissolve, crease,
  levels, delete); the answer's `cages` list points and faces by number.
* **By hand** (`ModelerCagePicking.swift`, `ModelerSession+Cage.swift`,
  tests `ModelerCageSessionTests`): Select picks cage points, edges and faces
  (pick modes 1, 2, 3; none: an edge, else the face; a face by clicking the
  surface it describes; nothing behind the surface unless the view sees
  through), Shift adds, Command takes away, a box picks them too. The pick is
  `session.cagePick`, kept apart from `picks` (a cage numbers its own parts).
  A press on a cage part picks it and drags the pick on the plane facing the
  eye (it is Move's draft, so arrows hold an axis and a typed distance lands
  it); Move, Rotate and Scale take the cage pick. Commands, each one step,
  in Model > Smooth and the cage's right-click menu: Make Smooth (a solid's
  face), Extrude ⌥E, Inset I, Loop Cut ⌃R (a count typed, Return or a click
  lands it), Crease ⇧E (sharp, again smooth; agents give a weight), Merge ⌥M,
  Dissolve ⌃X, Bridge, Smoothness (view and render levels). Blender's keys
  where the view leaves them free; E and M are the Eraser's and Move's
  (SketchUp's), so Extrude and Merge take Option. Creases draw pink on the
  cage, wider the sharper.
* **Not yet:** an edge loop picked by double click on the cage; Slide by
  hand (agents have it); typed inset and extrude distances; the view
  updating SceneKit's vertices in place rather than rebuilding the geometry
  each drag frame.

## Surfaces stretched through drawn curves (built 2026-12-18)

A car body's way: draw its lines, then stretch surfaces through them.
`ModelerSkin.swift` and the files beside it (`ModelerSkin*.swift`,
`ModelerBody+Skins.swift`); the word a person and an agent see is "surface".

* **A surface is stored as its recipe**, never as points: the curves it is
  made from (drawn paths by id, or a side of another surface), how, how it
  meets its neighbours, and what trims it. It is solved when asked for and
  kept by recipe, so moving a curve's point moves every surface on it, one
  undo. `body.skins`, joins in `body.skinJoins`, names in `body.names`.
* **Four kinds.** Fill (2 to 24 curves closing a loop, or one closed curve),
  loft (two or more sections, starts and directions matched), rails (sections
  carried along two curves), network (two crossing sets).
* **Meetings.** Touching, tangent, curvature, for each shared edge. The later
  surface bends to the earlier; a ring of them is refused. `skinSeams()`
  measures what came out at 97 places along each shared curve: the angle, the
  difference in bend, and `corner`, how steeply an edge beside the seam leaves
  the neighbour. A smooth meeting cannot hide a corner drawn at an angle, it
  ripples there, so the answer says so.
* **Trim, join, smooth.** A curve cast onto a surface cuts it, and the cut is
  a side like any other (`trim 1`). Joined surfaces share their edge points;
  with no edge open they are a solid with a volume. Make Smooth turns a
  surface or a join into a cage, and the curves let go.
* **Triangles** (`ModelerSkinMesh.swift`). Both sides of a curve are cut at the
  same places, so no seam opens. Inside, a surface is cut by how far its
  FACING turns, doubled, because that is how fast a highlight runs; cut by its
  shape alone, a loft's stripes came out in steps.
* **Measured** (`ModelerSkinTests`, `ModelerSkinStripes.swift`): tangent seams
  0.000 degrees, curvature seams 0.0 percent on the test set. Set
  `PHOTONZ_STRIPES=<folder>` on `--filter ModelerSkinStripes` to write the
  reflection stripe pictures. A dragged point solves, checks and draws again
  in 4 to 14 ms (`ModelerSkinPerfTests`).
* **Agents.** `model_solid` steps `surface`, `trim`, `join`, `unjoin`,
  `eraseSurface`, `movePoint`, and `smooth` on surfaces; answers `surfaces`,
  `seams`, `joins` (`ModelerSkinSteps.swift`, `ModelerSkinAgent.swift`).
* **By hand** (`ModelerSession+Skin.swift`). Select picks curves, their points
  and surfaces, Shift adds. With curves picked ⇧S makes the surface they
  describe, worked out from the curves; ⇧T trims the surface where it was
  clicked to keep; J joins; Meets in the panel sets a shared edge. All in
  Model > Surfaces and the right-click menu.
* **Not yet:** a curve lying exactly on two surfaces' shared trim; a check
  with stripes inside the app (`PHOTONZ_STRIPES` is for tests).

## The Model menu, and where a person finds each thing (built 2026-12-20)

Everything an agent can do to a model has a place in the window.

* **`ModelerMenu.swift` is the one list**: every tool and command by family
  (Draw, Shape, Smooth, Surfaces, Parts), its key, what to pick first and a
  tip. The Model menu draws it (`ModelMenuRows.swift`, only while the view is
  up, when Edit > Tools steps aside), and the right-click menus take their
  rows and greyed reasons from it.
* **`ModelerReach.swift` is the inventory**: each `model_solid` step, each
  value that changes what one makes and each arrange word, with its places.
  `ModelerReachTests` reads the tool's own schema and fails for one with no
  place, and checks every place named against the window's source.
  A NEW AGENT STEP IS NOT DONE UNTIL IT IS THERE.
* **`ModelerCommandParityTests`** runs every Model menu command on a pick and
  the agent's step on the same model: the two must be equal.
* **Commands that show their number first** (`ModelerSession+Ask.swift`): Cut
  Panel asks for a gap, Soften Edge a radius, Thicken a thickness. The result
  shows at once with the number beside it; typing changes both, Return or a
  click lands it, Escape leaves the model. An agent that gives the number
  lands it at once.
* Blend in the menu bar acts on the only blended sweep; with more, right-click
  the one to change.

## Panels, gaps, walls and soft edges (built 2026-12-19)

A door is not drawn beside a body, it is cut from it, so its surface stays the
body's own. `ModelerFinish*.swift`, `ModelerSheet.swift`,
`ModelerCutField.swift`, `ModelerEdgeBlend.swift`, `ModelerShell.swift`.

* **Kept as a recipe, like a surface.** `body.finishes[target]` holds the cuts
  (which curve, gap, roll, depth), the panels, a thickness and the soft edges.
  The target is a surface, a join, a smooth object or a sweep. Moving the curve
  or the body works it all out again (`finished(_:detail:)`, cached).
* **How a cut is made.** The curve is cast onto the mesh, the mesh is made
  finer near it, and everything nearer than gap/2 + roll goes. Each edge then
  rolls in to a wall gap/2 from the curve, so the gap is the typed width
  whatever the body does under it. `gaps()` measures the drawn result across
  its whole length: 3.96 to 4.04 mm for 4 asked over 2.1 m. A cut down a sharp
  crease stands on the line half way between its two sides
  (`alongCreases`); one that crosses a hard crease at a slant is nearer
  straight across the fold there, and the measure says so.
* **Pieces.** The biggest keeps the target's id and surface name, the others
  are `Panel<id>`: their own material, `open` to take one out. A panel is known
  by a place inside it, so it keeps its id as things move.
* **Thickness** gives every piece a back and walls, and makes it a closed
  solid; refused, naming the place, where the body bends tighter than the wall.
  A flat or round solid shells exactly instead (`shell`, real faces).
* **Soft edge between two surfaces** (`Blend<id>`): a round rolled along the
  shared curve, radii typed at places along it (`ModelerRadius`, never past the
  typed ones), tangent (0.0000 degrees) or curvature (bend jump 2 percent,
  against 113 percent for tangent). A solid's round takes `radii` too; where
  one meets a round of another radius and would fold, it is refused. An edge
  cut in two keeps its radii where they were.
* **By hand.** A picked curve in front of a body: ⇧P cuts. The panel then has
  Gap, Roll, Depth, Thickness, and Measures as it came out, in millimetres
  whatever the model's unit. Delete takes a panel out, Put Panels Back undoes
  that. ⇧H shells with the picked flat faces open. Soften on an edge two
  surfaces share; Radius Even or Changing.
* **Agents.** Steps `cutPanel`, `thicken`, `panel`, `shell`, `soften` with
  `curve`, `radii`, `meet`; answers `panels`, `gaps`, `softSeams`, `problems`.

## Car materials and the studio (built 2026-12-19)

`MaterialTuning.swift` (what each finish lets you set), `CarMaterialShader.swift`
(flake, carbon twill and window glass, one Metal source both renderers share),
`TexturedShader.swift`, `ModelerRoom.swift`, `FloorShade.swift` (Textured).

* **A finish has at most four settings**, kept per surface beside its material
  (`MaterialTuning`): `NaturalMaterial.tunes` says which. The panel's rows
  (`ModelerFinishRows`) and `set_model`'s `finish` are both read off it, so a
  new setting shows up in both. Flake, weave and glass thickness are in the
  model's metres.
* **Tinted Glass is a window**, not a lump: each face is a thin pane, so a
  canopy modelled as one solid shows what is inside it (62 percent of the
  contrast, against 4 for Clear Glass, which bends light through its whole
  depth).
* **Glowing Light** is per surface, so one face of a body is a lamp. The
  layer's Glow stays what lights a whole solid from within.
* **Carbon, tinted glass and lights come in their own colour** on a model that
  has another; picking a different finish afterwards gives the model's back.
* **The studio** is `SceneLight.studio`, a setup and not a kind of light: a
  soft window, the built-in soft box environment and a dark satin sweep. A
  bare wall and the sweep are one sheet (`LitStage.scene`, `sheetPolish`), and
  a new picture's untouched white page counts as bare (`BlankPage`).
* **Textured** lights the model from the same environment and floor, measured
  against the traced picture over the bodies (`TexturedStudioTests`, under 5
  percent for every car material). It draws no mirror image in the floor.
* **Wear is drawn only where it is seen big enough** (`wearAt`,
  `spansEnough`). A smudge (14 mm) shows from 30 pixels across and is whole
  at 110; smaller, the surface is its average, a little duller all over
  (`LitMaterial.dulledByWear`, which Textured uses too). Drawn a dozen pixels
  across it tore every highlight's edge, and no number of samples or amount
  of clean-up could mend it. Held by `HighlightEdgeTests`.
* **Gotcha, tracer.** Two choices made by one sample sequence are not
  independent: glass picked reflect or bend, then the floor picked coat or
  paint, off the same golden ratio run, so soft boxes mirrored twice were salt
  however many samples were traced. Each choice past glass has its own run.
* **Gotcha, wear.** Smudges fade by how many pixels they cover; a 14 mm smudge
  seven pixels wide tears every highlight on a thing as big as a car.

## Sculpts: a skeleton of balls skinned into a mesh (slices 1 to 6 built 2026-12-22)

The organic half of the modeler (task `sculpt-organic-forms-sketch-a-creature-from-a-sk`).
A sculpt is a plain closed triangle mesh kept in the body beside faces, sweeps
and cages (`ModelerBody.sculpts`, `ModelerBody+Sculpt.swift`), drawn as one
surface `Sculpt<id>` with smooth normals, so parts, materials, the real-light
renderer and the modelling view take it with no code of their own.

- **Skeleton** (`SculptSkeleton.swift`): balls in a tree, each grown from an
  earlier one; with symmetry on, repeated across the middle (a ball on it is
  shared). The skin is the union of tapered capsules (Quilez's round cone,
  exact) blended with a polynomial smooth minimum whose reach is half the
  thinner end, so a thin limb gets a small fillet and never swells.
- **Symmetry** (`SculptSymmetry.swift`, `SculptMiddle.swift`): off for a new
  sculpt (the user, 2026-12-26: "it seems to be the default which is odd").
  It belongs to the sculpt, is stored with it, and is about the sculpt's own
  middle, which moves and turns with it. On or off changes no point: balls
  that already stand across pair up, any other is marked `alone`. A sculpt
  saved before 2026-12-26 reads its skeleton's `mirror`. Copy Left to Right
  cuts the mesh along the middle and puts one side across, sharing the points
  on it. The line round the model is drawn by the sculpt's own shader
  (`ModelerSculptDrawing.middle`), so it follows a brush at no cost of its own.
  A pull (Grab, Grab Connected, Pull) toward the middle stops there
  (`SculptMeeting`): each side is carried its own way, so without that the two
  passed through each other and left the surface inside out. What lies between
  the brush and the middle is squeezed evenly into the room left, and the
  middle stays where it is. Horns are pieces of their own and may cross.
- **Meshing** (`SculptSkinMesher.swift`): the field sampled on a grid one
  detail apart, only near each capsule; surface nets with one point per
  sheet of skin in a cell (a checkerboard face settled by its mean, the same
  number from both sides), so the mesh is always manifold; then flips, area
  weighted tangential relaxing and projection back onto the field. Measured:
  closed, no corner under 15 degrees (20 to 37 in the tests), edges within
  0.2x to 2x the detail. A skin that will not close is retried finer, then
  refused in a sentence.
- **Storage** (`SculptMesh.swift`): packed float and index bytes in base64
  inside the body's JSON; hashing reads counts and a sample, equality is
  exact.
- **Brushes** (`SculptBrush.swift`, `SculptEditMesh.swift`, slice 2): dabs
  laid evenly along a stroke, triangles split and joined under the brush.
- **Remesh** (`SculptRemesh.swift`, slice 3): rays through a grid say what is
  inside, surface nets skin it, then the points beside a sharp bend are
  smoothed (`roundSharp`), or a box's edges zigzag by a quarter triangle.
  Lines finer than Detail go soft, so by hand it says so when it took some
  (`SculptMesh.hasFiner(than:)`).
- **By hand** (slice 4, `modeler.html` "Sculpting"): the Sculpt tool (K) swaps
  the bar for Balls and the brushes. Core decides, the app draws:
  `SculptDesk` (what is in hand and how each brush is set; a brush's size is
  in screen points and its triangles an eighth of its radius, so zooming in
  works finer), `SculptSketch` (what a press, drag and release do to the
  balls; the mirror's copies are worked by reflecting the ray),
  `SculptWorker` (strokes laid on a queue of its own, moves gathered so it
  never falls behind the hand), `ModelerSculpting` (the view's controller).
  - The mesh is drawn from Metal buffers a dab writes into where they lie
    (`ModelerSculptDrawing`), so a stroke costs what the brush covers.
  - **Millions of triangles** (`SculptClumps`, `SculptSight`). The mesh is
    read and drawn in clumps of 128 near triangles, each with a box and a cone
    of the ways it faces. A ray reads only the clumps it passes through (0.1 ms
    on 2.1 million, where reading every triangle took 3); the view is given
    only those an eye can see, and far off, points under half a pixel apart
    are drawn as one (`SculptLevels`), decided a point at a time so no crack
    opens between levels. Triangles a brush makes join a clump of their own
    patch of space; handed out in the order they are made, every clump would
    span the whole brush and a ray would read them all.
    - The list of what to draw is made a little roomier than the view, so
      orbiting seldom rewrites it. A separate node draws the whole mesh into
      the shadow map only, or a shadow would show what was left out.
    - Lines, glass, the clear skin and a sculpt with a hole in it draw the far
      side too, and so does any sculpt an eye has gone inside
      (`SculptClumps.holds`). Dented until its front pokes out of its back, a
      thin wing seen from behind shows only the edges of that.
    - A clump with nothing left in it may still own points sewn to the foot of
      a horn, so its level is 0 like any a brush touched.
    - Four lists are drawn in turn, since a frame may still be reading the
      last ones. So what the brush says is taken in at most every 6 ms, all of
      it together (`hearSoon`, `isHeld`).
  - **Laying a dab** reads the mesh on every core and writes it on one
    (`SculptReader`, `SculptFans`): which triangles a point has are kept in one
    flat list, not an array a point. The marks are the same bit for bit as
    when it was all done in turn; keep it so, and check with a hash of a
    stroke's mesh before and after.
  - `Scripts/perf/sculpt-bench.sh` lays every brush at its default size on a
    made-up sculpt of 2.1 million triangles and fails when one is slow.
  - A stroke lands as one undo step when the button comes up. The model's
    file is made in the background. The layer's picture, the canvas under the
    view and the panel's thumbnails wait until nobody has brushed, turned the
    view or hovered for 3 s, or until the view closes (`landStroke`,
    `canvasRests`): none is seen meanwhile, and SceneKit has one lock for the
    whole app, so drawing two million triangles anywhere else holds this
    view up.
  - Never read the whole mesh on the main thread as a stroke lands or a drag
    begins. The box is worked out once, on the brush's queue (`SculptBox`),
    and what an orbit turns about is asked of the drawing
    (`ModelerStage.sculpt(along:)`).
  - **Gotcha.** The worker can still be laying a stroke after the button is
    up. Anything that would leave it behind (another tool, another part,
    undo, Done, Remesh) calls `ModelerSculpting.finish()` first, or the
    stroke is on screen and not in the document.
  - **Gotcha.** A SceneKit material that is clear only through its shader
    needs `#pragma transparent`, or it is drawn solid.
- **Clay you can push and pull** (2026-12-26, `modeler.html` `#mdClay`): the
  bar names what is done to clay every day (`SculptTool.bar`: Push, Pull,
  Stretch, Add Clay, Smooth), then Symmetry, **Brushes** and Done, and Pull is
  in hand first. While balls are drawn it is Select, Balls, Symmetry and Turn
  into Clay instead, and **Back to Balls** stands over it until the first
  stroke (`canGoBackToBalls`).
  - **Push and Pull are brushes carried differently** (`SculptCarry`,
    `SculptHand.swift`). A drag has no depth, so Pull keeps the clay under the
    pointer and also brings it toward the eye, and Push goes straight in,
    easing to a stop at 80% of the way through (`SculptMesh.room`). The worker
    is told the way (`begin(way:)`); every other brush goes across the view.
    At the settings they start with a 100 point drag on the starting ball
    comes out by 24% of its width and in by about a fifth (`SculptHandTests`, floor 10).
  - **Add Clay joins without a Remesh** (`SculptMesh.joined`,
    `SculptJoin.swift`): each surface loses what is inside the other, the
    rings left are sewn, and the strip between is drawn onto the smooth union
    of the two, so nothing away from the join moves. 0.1 to 0.3 s, off the
    main thread. Rings that do not pair up fall back to a remesh. Softness is
    the tool's strength; changing it straight after joins that lump again.
  - A click in the air puts down a lump that stands by itself
    (`ModelerSculpt.isLoose`); Add Clay drags it, and it joins the first
    sculpt it is let go of touching (`.joined(_, on:, taking:)`). A drag there
    turns the view, as with every tool.
  - **A press just inside the outline takes the outline** (`SculptOutline`), for
    Pull, Push and Add Clay: ten points inside the edge of a side view the clay
    is already 60 points round toward the eye, and a nose pulled off it stood
    to one side of the face. The first fresh try did exactly that.
  - **Symmetry on clay is a setting, not a step** (`restateModel`): the body
    changes places with the one it was in every state Undo can go to, and an
    undo or a redo leaves the switch where the person has it
    (`keepSymmetry`). On balls it adds and takes away balls, so there it is a
    step. With it off, a tool that puts a feature on the clay shows a fainter
    middle line while it is near (`middleNearby`).
  - Pull or Push begun within a third of the ring of the middle with symmetry
    on is one lump kept to the middle (`SculptWorker.onMiddle`), not two side
    by side.
  - **A Grab from the side, across the outline, takes the sculpt right through**
    (`SculptThrough`, 2026-12-27). Looking along the mirror's normal, each
    side's ring lies round clay well off the middle, and two of them drew a jaw
    down into two tusks. One hold round the middle takes all there is between,
    less of it further off the middle: held alike all the way across, the
    sides of a ball hung lower than its middle, in an arch. A ring with clay
    all round it still moves each side's own, as an ear is moved.
    Add Clay asks the same question more widely and as the lump grows
    (`SculptLump.place`), or a neck or a nose put on from the side is two; and
    from there, where the two look alike, it says which: "One, in the middle"
    or "One on each side". A drag makes a lump as big as the drag, however
    short; only a click is as big as Size.
  - **Crease and Pinch make the clay fine ahead of themselves** (`softenFirst`):
    clay a wider brush left coarse was split flat under them, every old fold
    stayed, and the clays darken a fold, so a lash line had teeth all along it.
    All that is made fine is eased, out to its far edge, or crumbs stand there.
    Where small triangles stand beside big ones the bend a clay darkens by is
    read over the ring too (`SculptBends.pooled`).
  - **A press a hair outside the outline takes it too** (`SculptOutline.beside`),
    within the reach a press just inside has, and any brush takes one within 12
    points (`ModelerSculpting.beside`): working on an outline is where a drag
    that turned the view instead happened again and again.
  - **Smooth by a wide ring makes more passes** (`smoothOn`): its reach is a
    share of the ring, not of the triangles, or a lump as wide as the ring on
    fine clay stood through sixty strokes. Clay starts at 50% for the same
    reason: at 60% a few passes were horns.
  - Faint rings on a plain ball were the soft shadow it casts on itself, read
    16 times a pixel; 48 (`ModelerGroundShadow`) clears them at no measurable
    cost. They were not the normals.
  - The modelling bar's Scale tool pressed on clay takes up Stretch and says
    so: it did nothing at all there before.
  - **Stretch** (`SculptStretch`) scales about the far side of its box, or the
    middle with symmetry or Option, eased in beside a mask, and evens its
    triangles as it lands. Its box and handles are marks of the scene
    (`ModelerSculpting.stretchMarks`).
  - What the hand is doing is drawn through `standIns` until it has landed
    (`ModelerSculptHand.swift`).
- **Every brush in one click** (2026-12-23, `modeler.html` `#mdBrushes`):
  Brushes opens `SculptBrushChooser`: every brush by
  name, letter and a picture `SculptSample` lays with the brush itself and
  `SculptMesh.picture` shades, so a retuned brush shows its new mark. They are
  made off the main thread when sculpting first starts (`SculptSamples`). The
  groups (`SculptGroup`) are its headings; a letter takes a brush, Shift and
  the letter steps through its group. Until then they were seven buttons with
  the brushes behind press and hold, and nobody found them.
  - **Clay Layers** lays slabs. Its pad presses harder toward its sides
    (a round pad passes over its middle for longer, which made a dome) and
    lays less on what already stands above the brush's plane, or scrubbing
    over one place grows a leaning tower. Clay does the same against a plane.
    `SculptBrushMarksTests` holds heights, edges and crossings at the first
    settings.
  - The brushes with a shape of their own are **blades**
    (`SculptBrushMarks.swift`): a dab works in a frame with a heading, so it
    has a front and a side. `SculptBrush.fineness` is how many triangles lie
    along its radius (8, 12 for the ones with edges, 16 for Rake).
  - A dab's centre lands along the way the brush was facing, not along the
    normal of the point it hit, or a second pass along a groove climbs a wall.
  - **Grab** takes everything in the ring, both sides of an ear;
    **Grab Connected** measures along the surface, so one lip.
  - **Pull** narrows to a round tip and settles its outline as the button
    comes up (Taubin, then `mendTouched`; the other way round leaves thin
    corners). The worker lays a long fast move in 10 ms pieces.
  - **A brush never coarsens.** Its triangles are a share of its size, and
    until slice 5 a wide Grab over fine creases joined them down to that
    share: 62,890 triangles became 23,602 and the lines faded. The first time
    a stroke comes to a point it reads how fine the surface was there
    (`grain`), and where that was finer it joins only what it crowds itself.
  - A wide Grab on a fine sculpt moves tens of thousands of points: only the
    newest pointer place is followed, and its triangles are remade each 0.04
    of its radius. Moves gathered behind a slow step are shown as they are
    caught up with, never all at the end (they once stood still for 300 ms).
  - The last mend lets the few corners no flip or join will take give way
    toward their neighbours (a groove's wall), so 15 degrees holds however
    strokes cross.
  - A skin whose grid would pass 4 million cells is made coarser and says its
    real detail; the Detail field shows that and points to Remesh.
  - Speed a step on 652,000 triangles, optimised, brush 0.03 of a 0.4 ball:
    0.6 ms Grab, 1.2 Pull, 1.5 Clay Layers, 1.6 Crease, 1.9 Rake; twice as
    wide, 3.2 Grab, 6.8 Clay Layers and 14.6 Smooth, which repeats its passes
    on fine triangles (`Scripts/perf/sculpt-bench.sh`).
- **The brush set with one drag** (2026-12-23): ⌃⌥ and a drag set the brush in
  hand, sideways its size and up and down its strength, on the sculpt or off it
  (`SculptBrushDrag`, pure and tested; `ModelerSculpting.beginSetting`). Balls
  and slices have neither, so there ⌃ still turns the view.
  - One value at a time. It settles after 4 points of travel and changes over
    after 20 the other way with less than half that along; a first guess that
    is not borne out puts its value back.
  - From 120 points up the ring's edge goes as far as the hand; below, a point
    of travel is the same share of the size, so small brushes are set finely.
  - The ring stays where the drag began, filled to its strength
    (`ModelerStage.drawRing`), with both values beside it
    (`SculptBrushReadout`, placed by `SculptBrushDrag.labelFrame`), in a view of
    its own so a move does not draw the marks over the model again.
  - It touches only the desk, never the body, so there is nothing to undo.
    `ModelerSculpting.keyWhileSetting` takes every key until the button is up:
    with ⌃ held, Escape would not reach the sculpting keys.
- **Texturing** (2026-12-24): one brush lays every texture. `SculptTextureKind`
  is the list (names, sizes, how each is woven), `SculptTextureHeights` the
  height of each, `SculptHide` seats and raises them. The gallery is
  `SculptTextureGallery.swift`: `SculptGallery` opens from Brushes, the bar and
  the Texture row; its pictures are laid by the brush itself (`SculptSample`).
  - To add one: a case in `SculptTextureKind`, its `Weave`, its height. The
    schema, the gallery, the tests and `sculpt-bench.sh` go through all cases.
  - Scales, pebbles, wrinkles and grain were brushes and stay `SculptBrush`
    cases, so old steps and command names work; they lay the same skin.
  - Courses (brick, knit, cloth: `Weave.isRegular`) follow a heading kept for
    each mirrored side. One heading for both sent the far side askew.
  - A picture of the person's own is laid as `.draw` through `SculptTexture`,
    its strength times its share of the ring, so it is as deep for its size.
  - `SculptTextureKind` may not name anything in `SculptDesk`: the bench
    compiles the brushes without it.
- **Masks** (`SculptMask.swift`, slice 6): a number a point (`SculptMesh.mask`,
  0 to 255), heeded in the one place points are moved
  (`SculptEditMesh.move`), so every brush there is or will be leaves a masked
  point where it is; half masked, it goes half as far. Drawn as a vertex
  colour in the sculpt's own buffers; never in the picture or an export.
  - The mask brush paints the most of what is there and what it lays, never
    adding up, and splits triangles only along its rim where they are coarse.
    **Gotcha.** Remaking that rim at every dab, or a join keeping the darker
    of its two points, frays the edge into teeth; a join takes the mask as it
    was at the place it lands.
  - **Extract** cuts along the half masked line, not along triangles, evens
    that rim, stands it off by the thickness and sinks its underside 15
    percent so no gap shows, then remeshes. The shell leaves the body with
    `ModelerBody.takeExtracted()`, which every caller that runs steps and
    keeps parts must ask for; `modelSolid` and `modelSolidPart` do.
- **Slices** (`SculptSlice.swift`): the drawn line is swept along the view
  into a wall (through the eye in perspective) and everything on one side of
  it goes. Points within a quarter edge of the wall slide onto it, the rest
  of the edges crossing it are split, so carving away from the cut is
  untouched; a remesh would have worn it all down.
  - The wall is unrolled flat, the openings on it are found as outlines and
    holes and filled with evenly spaced points (`fullest(placing:)`,
    Delaunay), then rolled back. A lasso wholly inside the outline drills a
    hole, its wall opened down a seam.
  - A line that crosses itself (a lasso past its start) loses the loop
    (`SculptCutLine.untangled`). A cut that leaves an opening nothing fits is
    tried again a hundredth of a triangle away. In 1,800 random cuts drawn as
    the app draws them one was refused, none was left open, and seven, all
    jagged lassos over earlier cuts, left a corner under 15 degrees.
  - Speed, optimised: 10 ms on 6,000 triangles, 0.6 s on 260,000. The view
    cuts on a queue of its own (`ModelerSculpting.slice`) and lands it as a
    stroke.
  - It cuts the sculpt in hand only, as the brushes do; other parts under the
    red stay.
- **Hard edges** (`SculptHardEdge`, slice 6): the rim of a cut or a shell is
  shaded crisp. A point is hard when edges of 50 degrees or more part the
  triangles round it into two sides; one that merely ends there parts nothing,
  so a crease fades out smoothly. The picture and every export get a point for
  each side (`PrimitiveMesh.append`). The live view keeps one point a corner
  for speed, gives a hard one next to no normal and lights the sculpt by its
  normals as given (`ModelerViewport.litByNormalsAsGiven`): SceneKit evens out
  their lengths otherwise and the hint is lost. **Gotcha.** A multisampled
  pixel is read a little past its triangle, where that mix points backwards:
  it drew blue slivers of the inside's tint until turned round.
- **Next slices**: regions, stamps, insert; then the showcase creature and
  its films.

## Saying why, as it happens (built 2026-12-25)

Every tool was used by hand on a box, a rounded box, a cylinder, a stepped box
and a box with a hole (audit `2026-12-25-every-modelling-tool-by-hand.json`).
Most of what felt wrong was one thing: a tool that could not do what was asked
said nothing. `ModelerSession+Refusal.swift` holds the answer.

* **`session.refusal`** is why what is in hand would not land where it is now,
  in the words Return would use. It is set wherever a preview is worked out and
  turned down (push, move, rotate, scale, bevel, offset, a typed size) and goes
  the moment it is no longer true. The view shows `controller.words`: what was
  just said, else the refusal. A new tool sets it beside its `preview`.
* **A press that starts nothing** says what the tool wants ("Click a flat
  face"), until the pointer leaves that face, the next press or another tool. A
  size typed after it goes nowhere, so "100mm" never takes up Move.
* **Words belong to the act they answer**: `act` and `setTool` drop the last
  brief notice first (`dropWords`). A mode's held hint stays. Letting go of the
  pointer is the end of its press, not a new act (`act(letsGo:)`), so what the
  press landed stays said.
* **Nothing is drawn as if it would land when it will not**: an offset off its
  face is grey, a push or a round past its most stands where it stops with
  "max", the eraser lights only a line it can take (`canErase`), Push Pull and
  Offset light only a face they work on (`litFace`; Offset's is the picked one).
* **Move lifts.** Pulled along an axis standing off the face it was grabbed on,
  a pick goes along that axis ("On blue axis", `liftedOff`); before, a top
  pulled up slid back along itself and sheared the box.
* **A solid picked whole is lit whole**, rounds and corners too
  (`surfaces(ofFaces:)`), and a cylinder's seam is not picked with it.
* **Everything drawn is picked where it is drawn** (`ModelerSeenPicking.swift`,
  2026-12-25). A round's lines and surface are picked as the edge they stand for,
  with which pieces were picked beside it (`pickedParts`, a set, so two loops can
  share one round); the ends of its lines are points of their own
  (`ModelerPick.roundPoint`). Double click runs the loop along the curve a round
  leaves in a face (`seenLoop`, `seenOutline`), and with faces on a round is a
  face. Box, triple click, 1, 2 and 3 work on the same drawn things.
  A curve between two rounds outlines no flat face (`curveLoop`, 2026-12-26): it
  picks the far edge of the band that runs round it, else the outline of the
  patch at its corner, else of the round it ends. `Combo.unpicked` holds that
  every curve drawn is in a closed loop.
* **A loop runs along a round without asking it to change** (`worked`): a round
  picked only by its end curve, with other things, is lit, counted and measured,
  but Round, Offset, Move and Delete act on the rest. Picked alone it is that
  round. New code that acts on the pick reads `worked`, not `picks`.
* **A tool lights what it would take** (`wouldTake`): with nothing picked, Bevel,
  Move, Rotate and Scale light the edges or face under the pointer before the
  press, on models up to 1,000 faces.
* **An edge against the sky can be grabbed** (`skylineGrab`): Move, Rotate and
  Scale take the edge the pointer is on even when the ray through it passes the
  solid by, instead of the ground behind it.
* **At a corner of two different rounds** the sharp edge is trimmed to the nearer
  cut (`ModelerSoften`), so no part of its line goes missing. A few pixels of the
  bigger round's end curve still show beside it.
* **A round runs on round a corner that is itself round** (`ModelerSoftenTurn.swift`,
  2026-12-25). Where three softened edges meet, two of them run round the third
  when it is bigger, is a bevel, or bends the other way (a ring at one width,
  mitred past a bevel, the face keeping a curved corner: `.rim`), or the third runs
  up between two bigger ones and dies out. Worked out exactly, as a ball rolled
  along the edges leaves it. Three alike are still one ball (`fillCorner`), and so
  is anything else: two kinds of softening side by side past a third, or a radius
  that changes along its edge, which are blended and may crease. A patch never
  stands outside an outside corner (`swells`), and `soften` refuses a size that
  would leave the drawn solid open.
* **A round runs out where the next edge is sharp** (`ModelerSoftenRunOut.swift`,
  2026-12-26). Two softened edges and a sharp one at a corner: each is cut straight
  along its own edge, and they end on the curve where both are as deep below the
  face they share. The shallower stops there; the deeper runs on to the flat face
  and leaves its own curve in it, so a top follows a rounded or bevelled upright
  past the end of a smaller round. The two ends of a strip can then be cut at
  different places across it (`SoftEnd.across`, `fillStrip`). One filling and one
  cutting corner side by side (an inside corner) still use the blended patch.
* **Make Sharp goes through `makeSharp`**, which puts the model back and says so
  when a round would have to stop part way along an edge (one half of an edge a
  line cut in two).
* **Make Sharp takes only what is lit** (`ModelerSession+Sharp.swift`,
  2026-12-26). The piece over a corner is there only while the rounds that meet
  at it are, so making any one of them sharp takes it too, whichever is the
  bigger and also where they are equal. When a corner piece would go and is not
  lit, Make Sharp, Delete on a round and the right click's Make Sharp change
  nothing and say "Pick the corner piece too"; a corner piece alone says "Pick an
  edge beside it too". This holds for the upright a loop runs round as well. What
  is missing is worked out by making the model sharp and seeing which pieces
  went, not from which round is the smaller. It is marked on the model in red
  (`SharpAsk`) until the pick it goes with is let go: the piece itself is tinted in
  the scene as a picked one is (`askedSurfaces`, `ModelerViewport.Look.asked`),
  never a flat `ModelerMark.area` over the view, which tore where a corner curves
  away and showed through the model. Its outline is faint round the back, like a
  pick's. A dot stands on its middle; where that is out of sight, on the middle of
  what is seen of it; and where none of it is, on its middle over everything. A
  plain click on the piece or its dot adds it to the pick. A corner piece picked beside
  a round it has nothing to do with stays as it is. An upright smaller than the top
  over it runs on round the corner, so the corner is lit with it and goes with it
  without asking. `model_solid` names whole edges and is not asked.
* **Rounds that run on into each other light as one band** (`surfacesLit`): the
  patch between two picked rounds is lit with them. Edges softened differently
  read "Mixed" (`ModelerSoftMix`), and a change to one value keeps the rest of
  each edge's own.

## Not yet (in order)

1. ~~Store + layer, agent tool~~ (done, above). Still to add there: the
   `floor` option a solid made from numbers has, so a turned modelled solid
   stands on the floor instead of tipping in the air.
2. ~~In-plane intersection, eraser, trim~~ (done, above). Still to do:
   push-pulls that slide past a line drawn beside them (today `wouldCut`),
   a sweep of the eraser over several edges, lines drawn on the ground that
   cross a ground face's edge from outside it.
3. The modelling view (Next only): orbit, pan, zoom, ground, axes, tools with
   single keys, snapping with hints, typed sizes in the redline look.
4. Arcs and the Pen on faces, divide into N, groups and components, move,
   rotate, scale, arrays.
5. Dual contouring for sharp edges in the distance form; booleans between
   bodies through it.

## Sun and Sky, and lamps

Nothing picked, Properties opens with **Sun and Sky** (a switch, Place, Date, Time and its day strip, Weather, North, Use This View) and **Exposure** (Exposure, White, Look): `SunSkyInspector.swift`, shared with the picture's Light section. Display ▸ Rendered (⌃5) shows the model as the picture will be. View ▸ Picture goes back to the picture's own camera.

A lamp is a part (Model ▸ Parts ▸ Add Lamp, or right-click a face). Its rows sit on top of the part's: Kind, Light, Brightness, Warmth.

**Finishes follow their parts.** A drawn surface is named by its part's place in the list (`ModelerAssembly.block`), so `settleModel` first renames every finish, picture and shape key from the old places to the new (`ModelContent.followingParts`). Anything new stored by surface name has to join that function.

A press on the day strip needs the app in front (a SwiftUI gesture), so the journey walk types the time; dragging it is checked by hand or with `"front": true`.
