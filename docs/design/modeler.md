# The 3D modeler's kernel

Status: kernel slice landed 2026-12-12 (task
`a-3d-modeler-part-1-open-any-solid-and-edit-its`). No modelling view yet.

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

## Where model data lives (decided, not built)

A body is value-typed and Codable, but it does not go inline in the document:
it goes behind a ref in a store, the way pictures do (`ImageRef`) and model
files do (`ModelRef`), keyed by content. A layer holds the ref; History holds
refs, so undoing a push-pull swaps 16 bytes, never a mesh. The renderer reads
`ModelerBody.mesh(detail:)`, a `PrimitiveMesh` with one named surface per face,
so it is drawn by the existing real-light path with no second renderer.

## Not yet (in order)

1. Store + layer: a modelled body behind a ref on a model layer, drawn by the
   real-light renderer; agent tools to draw, split and push-pull.
2. In-plane intersection (an arrangement): a line or shape that crosses
   existing edges splits them, eraser and trim, and push-pulls that slide past
   a line drawn beside them (today `wouldCut`).
3. The modelling view (Next only): orbit, pan, zoom, ground, axes, tools with
   single keys, snapping with hints, typed sizes in the redline look.
4. Arcs and the Pen on faces, divide into N, groups and components, move,
   rotate, scale, arrays.
5. Dual contouring for sharp edges in the distance form; booleans between
   bodies through it.
