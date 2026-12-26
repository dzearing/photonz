import CoreGraphics
import Foundation

// MARK: - A modelled solid on a layer, and model_solid for an agent
//
// A solid a person or an agent draws and push-pulls (`ModelerBody`) lands as a
// model layer, like a solid made from numbers (`SolidPrimitive`): its faces
// are drawn by the real-light renderer from a model file made of its
// triangles, so it is placed, turned, dressed per face, lit and shadowed with
// no second renderer. The exact body itself is not in the document: it sits
// behind a ref in the store (`ModeledSolid.body`), the way a picture's pixels
// do, so an undo of a push-pull swaps a ref and never copies a body, and the
// document compares as cheaply as it did before.
//
// model_solid takes its work as steps (draw on the ground or a face, split a
// face, push-pull a face) that land together as one undo step or not at all,
// and answers with every face of the body: where it is, which way it looks,
// how big it is. That read is how an agent finds the face to work on next.

/// What makes a model layer a solid that was drawn and push-pulled.
public struct ModeledSolid: Hashable, Codable, Sendable {
    /// The exact body's bytes in the store (`ModelerBody.stored()`).
    public var body: ModelRef
    /// Its colour, #RRGGBB: what a material that takes a colour wears.
    public var colorHex: String
    /// The guides laid on it in the modelling view (`ModelerGuide`): drawing
    /// aids, never drawn on the canvas. Nil is none.
    public var guides: [ModelerGuide]?
    /// Its parts (`ModelerParts.swift`): bodies of their own beside the
    /// loose one, in groups, as the Layers list shows them. Nil is none.
    public var parts: [ModelerPart]?
    /// Keys inside the model: its parts and groups moving, turning, growing
    /// and fading on the timeline (`ModelerPartKeys.swift`). Nil is none.
    public var partKeys: [ModelerPartKeys]?
    /// Whether its model file holds a node of its own per part, so a part's
    /// keys move that node alone. Nil is a file made before parts could be
    /// keyed: keying one makes the file again.
    public var partNodes: Bool?
    /// Where each part stands at the moment being drawn: set only on the
    /// copy of the layer handed to the renderer
    /// (`Layer.withModelPartsShown`), never kept in the file.
    public var shownPoses: [UUID: ModelerPartPose]?
    /// Keys on the numbers that made its shape: how far a face was
    /// push-pulled, over time (`ModelerShapeKeys.swift`). Nil is none.
    public var shapeKeys: [ModelerShapeKeys]?
    /// How far each keyed face stands from where it was built at the moment
    /// being drawn, by face id: set only on the copy handed to the renderer
    /// (`Layer.withModelShapesShown`), never kept in the file.
    public var shownShifts: [Int: Double]?
    /// What each keyed part wears at the moment being drawn, its colour and
    /// material (`ModelerPartLooks.swift`), by part id: set only on the copy
    /// handed to the renderer, never kept in the file.
    public var shownLooks: [UUID: ModelerPartLook]?

    enum CodingKeys: String, CodingKey {
        case body, colorHex, guides, parts, partKeys, partNodes, shapeKeys
    }

    /// The kind a body's bytes are kept as.
    public static let fileExtension = "pzsolid"
    /// The colour a new one comes in: a warm light grey, like card.
    public static let defaultColor = "#D9D6D0"

    public init(body: ModelRef, colorHex: String = Self.defaultColor) {
        self.body = body
        self.colorHex = colorHex
    }
}

// MARK: Keeping a body

extension ModelerBody {
    /// The body as bytes to keep in the store.
    public func stored() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// A body read back from `stored()`; nil for bytes that are not one.
    public init?(stored data: Data) {
        guard let body = try? JSONDecoder().decode(ModelerBody.self, from: data) else { return nil }
        self = body
    }

    /// The smallest box holding every face, sweep, smooth object and shape
    /// (a closed flat path, filled as a face is), as drawn at `detail`; nil
    /// for a body with none.
    public func bounds(detail: ModelerDetail = .standard) -> (Vec3, Vec3)? {
        var lo: Vec3?
        var hi = Vec3.zero
        let madeInto = skinPaths
        let shapes = (paths ?? [:]).keys.sorted().filter { !madeInto.contains($0) && isShape($0) }.flatMap { pathPoints($0, detail: detail) }
        // What is cut or thickened is as big as it came out.
        let done = finishedPieces(detail: detail), finished = Set(done.map(\.target)), apart = finishedMembers(finished)
        let swept = sweepMeshes(detail: detail).filter { !finished.contains($0.0) }.flatMap { $0.1.positions }
            + cageMeshes(.render).filter { !finished.contains($0.0) }.flatMap { $0.1.positions } + shapes
            + skinMeshes(detail: detail).filter { !apart.contains($0.0) }.flatMap { $0.1.positions }
            + done.flatMap(\.mesh.positions)
            + sculptCorners
            + wires.sorted().flatMap { samples(of: $0, detail: detail) }
        for p in triangles(detail: detail).flatMap({ [$0.a, $0.b, $0.c] }) + swept {
            if let l = lo {
                lo = Vec3(min(l.x, p.x), min(l.y, p.y), min(l.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            } else {
                lo = p
                hi = p
            }
        }
        return lo.map { ($0, hi) }
    }

    /// The box Frame All looks at: what `bounds` holds, and every open path
    /// drawn on its own too.
    public func framingBounds(detail: ModelerDetail = .standard) -> (Vec3, Vec3)? {
        var box = bounds(detail: detail)
        for id in (paths ?? [:]).keys {
            for p in pathPoints(id, detail: detail) {
                guard let (l, h) = box else {
                    box = (p, p)
                    continue
                }
                box = (Vec3(min(l.x, p.x), min(l.y, p.y), min(l.z, p.z)), Vec3(max(h.x, p.x), max(h.y, p.y), max(h.z, p.z)))
            }
        }
        return box
    }
}

// MARK: Steps

/// Which face a step works on.
public enum ModelerFaceChoice: Hashable, Sendable {
    case id(Int)
    /// The face the step before made or moved.
    case last
    /// No face: a polygon drawn standing in its own plane, anywhere (a
    /// gable, a roof's end), a face of its own looking the way its corners
    /// turn anticlockwise. Only a drawing step takes it.
    case air
}

/// A shape to draw. On a face, a rectangle's width runs across the face and
/// its height up it (`ModelerPlane.drawingAxes`); on the ground or a level
/// face, width runs along x and height along z.
public enum ModelerShape: Hashable, Sendable {
    case rectangle(center: Vec3, width: Double, height: Double)
    case circle(center: Vec3, radius: Double)
    case polygon([Vec3])
}

/// One thing done to a body.
public enum ModelerStep: Hashable, Sendable {
    /// A closed shape drawn on the ground (nil) or inside a flat face.
    case draw(ModelerShape, on: ModelerFaceChoice?)
    /// A straight line across a flat face, edge to edge, cutting it in two.
    case split(ModelerFaceChoice, from: Vec3, to: Vec3)
    /// A flat face pulled out (positive) or pushed in (negative); with
    /// `newFace` a copy moves and the old outline stays as a seam.
    case pushPull(ModelerFaceChoice, by: Double, newFace: Bool)
    /// A run of straight lines on a flat face's plane, inside the face or
    /// beyond it: edges from now on. Whatever area they close with the
    /// plane's other edges becomes a face, whatever face they divide splits,
    /// and lines that close nothing stay as loose edges
    /// (`ModelerCloseLoops.swift`).
    case line(ModelerFaceChoice, points: [Vec3])
    /// The same on a plane of its own (the ground, or the plane the line
    /// tool is drawing on).
    case lines([Vec3], on: ModelerPlane)
    /// The edge passing nearest the point (within 5 cm) erased: two pieces
    /// of one flat face join again; a lone face goes.
    case erase(near: Vec3)
    /// What is picked taken away, whatever it is, as SketchUp's Delete does
    /// (`ModelerDelete.swift`): lines, edges (and the faces that needed
    /// them), faces, the loose lines at a corner; `near`, the edge passing
    /// nearest each point (within 5 cm) too.
    case delete([ModelerPick], near: [Vec3] = [])
    /// The edge passing nearest the point (within 5 cm) divided into `into`
    /// equal pieces, leaving points to snap to (`ModelerDivide.swift`).
    case divide(near: Vec3, into: Int)
    /// The whole body grown or shrunk by a factor about the origin, its
    /// division points with it (the tape measure's resize).
    case resize(by: Double)
    /// A flat face's outline copied this far outside it (positive) or
    /// inside it (negative), corners sharp or rounded (`ModelerOffset.swift`),
    /// rounded to `radius`, or to the distance when it is nil.
    case offset(ModelerFaceChoice, by: Double, round: Bool, radius: Double? = nil)
    /// One of a flat face's holes (1 the first) offset this far outward,
    /// into the face: a frame round a window cut through a wall.
    case offsetHole(ModelerFaceChoice, hole: Int, by: Double, round: Bool, radius: Double? = nil)
    /// What is picked moved, turned or sized (`ModelerTransform.swift`),
    /// stretching what it is joined to; with `copies` it stays and a copy is
    /// made for each share of the motion ([1] one copy, [1, 2, 3] three
    /// spaced alike, [0.5, 1] two dividing it).
    case transform([ModelerPick], ModelerMotion, copies: [Double] = [])
    /// The whole solid joined to a face moved, turned or sized, or copied.
    case transformSolid(ModelerFaceChoice, ModelerMotion, copies: [Double] = [])
    /// A profile swept along a path (Follow Path, `ModelerSweep.swift`); with
    /// `reshape` the sweep of that id takes the new shape instead.
    case followPath(ModelerSweep, reshape: Int?)
    /// A path drawn on its own, for a face to follow later (the Path and
    /// Helix tools); what it made is the path's id.
    case drawPath(ModelerSweepPath)
    /// A flat face swept along a drawn path or a face's outline (Follow
    /// Path by hand, `ModelerFollowFace.swift`); the lone face and the path
    /// are taken in. What it made is the sweep's id.
    /// A path that ends on (or passes through) other lone shapes blends
    /// into them (`ModelerBlend.swift`), unless `into` says otherwise.
    case followFace(ModelerFaceChoice, along: ModelerPathChoice, hold: ModelerSweepHold, capped: Bool,
                    into: ModelerBlendInto = .found, ease: ModelerBlendEase = .even, curve: EasingCurve? = nil)
    /// A blended sweep's change of shape reset: where along the path it
    /// happens (`ease`), and its shapes' seams turned round their outlines
    /// (`turns`, one per shape after the start, a fraction of the way
    /// round). Nil keeps what it had. A named `ease` clears a drawn curve;
    /// a drawn `curve` (`cubic-bezier`) wins over the named ease.
    case blendSweep(Int, ease: ModelerBlendEase?, turns: [Double]?, curve: EasingCurve? = nil)
    /// A drawn path taken away.
    case erasePath(Int)
    /// The whole open surface a face is part of turned over, its back made
    /// its front (Reverse Faces, `ModelerReverse.swift`); refused for a
    /// closed solid, whose faces already face out.
    case reverse(ModelerFaceChoice)
    /// The solid joined to a face turned into a smooth object: a cage of
    /// points, edges and faces and the subdivision surface it describes
    /// (`ModelerBody+Cage.swift`). What it made is the cage's id.
    case smooth(ModelerFaceChoice)
    /// A smooth object's cage changed (`ModelerCageEdit.swift`); nil is the
    /// one the step before made or changed, or the only one.
    case cage(Int?, ModelerCageChange)
    /// Edges made soft (Round or Bevel, `ModelerSoften.swift`), or sharp
    /// again when the softening is nil. Every edge keeps its setting, so a
    /// later soften of the same edge changes it.
    case soften(ModelerEdgeChoice, ModelerSoftening?)
    /// Curves and the surfaces made from them (`ModelerSkinSteps.swift`).
    case skin(ModelerSkinStep)
    /// Panels, thickness and soft edges (`ModelerFinishStep`).
    case finish(ModelerFinishStep)
    /// Skeletons of balls and the sculpts skinned from them
    /// (`ModelerBody+Sculpt.swift`). What it made is the sculpt's id.
    case sculpt(ModelerSculptStep)
}

/// Which edges a step works on.
public enum ModelerEdgeChoice: Hashable, Sendable {
    /// The edge passing nearest each point (within 5 cm).
    case near([Vec3])
    case ids([Int])
    /// Every edge of a face.
    case face(ModelerFaceChoice)
    /// Every edge of the solid holding a face.
    case solid(ModelerFaceChoice)
    /// Every edge of the body.
    case all
}

/// One change to a cage, in its own numbers: points by index, faces by
/// index, edges by their two points.
public enum ModelerCageChange: Hashable, Sendable {
    /// Points (and the points of faces and edges) moved, turned or sized.
    case transform(points: Set<Int>, faces: Set<Int>, edges: [ModelerCage.EdgeKey], ModelerMotion)
    case extrude(faces: Set<Int>, distance: Double)
    case extrudeEdges([ModelerCage.EdgeKey], by: Vec3)
    case inset(faces: Set<Int>, distance: Double)
    case loopCut(ModelerCage.EdgeKey, count: Int)
    case slide([ModelerCage.EdgeKey], factor: Double)
    case bridge(Int, Int)
    /// Two loops of edges, in one list.
    case bridgeEdges([ModelerCage.EdgeKey])
    case merge(Set<Int>)
    case dissolveEdges([ModelerCage.EdgeKey])
    case dissolvePoints(Set<Int>)
    /// Edges and points creased, 0 smooth to 1 fully sharp.
    case crease(edges: [ModelerCage.EdgeKey], points: Set<Int>, weight: Double)
    case levels(view: Int?, render: Int?)
    /// Faces taken out, leaving an opening.
    case deleteFaces(Set<Int>)
    /// The smooth object taken away.
    case delete
}

extension ModelerCage {
    /// Does one change; what it made, for an answer (new faces, edges or the
    /// merged point), is dropped: the answer lists the whole cage.
    public mutating func apply(_ change: ModelerCageChange) throws {
        switch change {
        case .transform(let pts, let fs, let es, let motion):
            for f in fs where f < 0 || f >= faces.count { throw ModelerCageError.refused("there is no face \(f)") }
            let all = pts.union(points(ofFaces: fs)).union(es.flatMap { [$0.a, $0.b] })
            guard !all.isEmpty else { throw ModelerCageError.refused("name points, faces or edges to move") }
            try transform(points: all) { motion.apply($0) }
        case .extrude(let fs, let d): _ = try extrude(faces: fs, by: d)
        case .extrudeEdges(let es, let by): _ = try extrude(edges: es, by: by)
        case .inset(let fs, let d): _ = try inset(faces: fs, by: d)
        case .loopCut(let e, let n): _ = try loopCut(through: e, count: n)
        case .slide(let es, let f): try slide(edges: es, by: f)
        case .bridge(let a, let b): _ = try bridge(a, b)
        case .bridgeEdges(let es): _ = try bridge(edges: es)
        case .merge(let pts): _ = try merge(points: pts)
        case .deleteFaces(let fs): try delete(faces: fs)
        case .dissolveEdges(let es): try dissolve(edges: es)
        case .dissolvePoints(let pts): try dissolve(points: pts)
        case .crease(let es, let pts, let w):
            guard !es.isEmpty || !pts.isEmpty else { throw ModelerCageError.refused("name edges or points to crease") }
            let live = Set(edges)
            for e in es {
                guard live.contains(e) else { throw ModelerCageError.refused("there is no edge \(e.a)-\(e.b)") }
                setCrease(e, w)
            }
            for p in pts {
                guard p >= 0 && p < points.count else { throw ModelerCageError.refused("there is no point \(p)") }
                setCrease(point: p, w)
            }
        case .levels(let v, let r):
            if let v { viewLevel = min(max(v, 0), Self.maxLevel) }
            if let r { renderLevel = min(max(r, 0), Self.maxLevel) }
        case .delete:
            break
        }
    }
}

/// Why a run of steps stopped. Nothing of the run has landed.
public struct ModelerStepFailure: Error, Hashable, Sendable {
    /// Which step, counting from 1.
    public var step: Int
    public var words: String
    /// What the kernel refused, when it was the kernel (the modelling view
    /// shows it as a short label, `ModelerSession.label(for:)`).
    public var reason: ModelerError?

    public init(step: Int, words: String, reason: ModelerError? = nil) {
        self.step = step
        self.words = words
        self.reason = reason
    }
}

extension ModelerPlane {
    /// The two ways a person drawing on this plane reads as across and up:
    /// on a standing face across is level and up is as near straight up as
    /// the face allows; on a level face across is x and up is z.
    public var drawingAxes: (across: Vec3, up: Vec3) {
        let level = Vec3(0, 1, 0).cross(normal)
        if level.length < 1e-6 { return (Vec3(1, 0, 0), Vec3(0, 0, 1)) }
        let across = level.normalized
        return (across, normal.cross(across))
    }
}

extension ModelerBody {

    /// Does `steps` in order, all or none: a step that cannot be done leaves
    /// the body as it was before the first, and says which and why. Returns
    /// the face each step made or moved (a split, the half that kept its id).
    @discardableResult
    public mutating func run(_ steps: [ModelerStep]) throws -> [Int] {
        let saved = self
        var made: [Int] = []
        for (i, given) in steps.enumerated() {
            // Laid already, with the strokes before it.
            if i < made.count { continue }
            do {
                if let laid = try runStrokes(steps, from: i, last: made.last) {
                    made += [Int](repeating: laid.id, count: laid.steps)
                    continue
                }
            } catch let failure as ModelerStepFailure {
                self = saved
                throw failure
            }
            // What a named step is refused for is the step's own.
            let step = if case .finish(.made(let inner, _)) = given { inner } else { given }
            do {
                let before = self
                made.append(try runOne(given, last: made.last))
                try keepRoundsWhole(since: before, after: step)
            } catch let error as ModelerError {
                self = saved
                throw ModelerStepFailure(step: i + 1, words: Self.words(for: error, in: step, last: made.last),
                                         reason: error)
            } catch let failure as ModelerStepFailure {
                self = saved
                throw ModelerStepFailure(step: i + 1, words: failure.words, reason: failure.reason)
            }
        }
        // A round on an edge an edit took away goes with it.
        pruneSoftenings()
        do { try settleFinishes(since: saved) } catch let error as ModelerError {
            self = saved
            throw ModelerStepFailure(step: steps.count, words: Self.words(for: error, in: .finish(.uncut(0)), last: nil), reason: error)
        }
        return made
    }

    /// A step that leaves a round it did not mean to change unbuildable (a
    /// shape drawn or offset onto a round's strip) is refused, so a rounded
    /// solid is never left torn or drawn without its rounds. A push-pull
    /// has already settled its own rounds (`settleSoftenings`), and a step
    /// that sets rounds checks its own sizes.
    mutating func keepRoundsWhole(since before: ModelerBody, after step: ModelerStep) throws {
        guard let map = softenings, !map.isEmpty else { return }
        switch step {
        case .soften, .pushPull, .delete, .skin, .finish: return
        default: break
        }
        // A radius that changes along an edge touches or clears what is beside
        // it by how finely it is drawn, so it is read as fine as it is seen
        // as well.
        let changes = map.values.contains { $0.along != nil }
        let detail: ModelerDetail = changes ? .standard : .coarse
        let built = softened(detail: detail)
        let was = before.softenings?.isEmpty == false ? before.softened(detail: detail) : nil
        let newlyDropped = built.dropped.filter { map[$0] != nil && !(was?.dropped.contains($0) ?? false) }
        if newlyDropped.isEmpty, isWhole(built) && (!changes || isWhole(softened(detail: .coarse))) || was.map({ !before.isWhole($0) }) == true { return }
        throw ModelerError.wouldBreak(Self.ontoARound)
    }

    /// Why a shape that runs onto a round's or a bevel's strip is refused.
    static let ontoARound = "it runs onto a rounded edge; draw it clear of the round, or take the round off first"

    func face(_ choice: ModelerFaceChoice, last: Int?) throws -> Int {
        switch choice {
        case .id(let id):
            guard faces[id] != nil else { throw ModelerError.noSuchFace }
            return id
        case .air:
            throw ModelerStepFailure(step: 0, words: "only a polygon is drawn in the air; every other step works on a face.")
        case .last:
            guard let last else {
                throw ModelerStepFailure(step: 0, words: "\"last\" is the face the step before made or moved, and there is no step before.")
            }
            return last
        }
    }

    mutating func runOne(_ step: ModelerStep, last: Int?) throws -> Int {
        switch step {
        case .draw(.polygon(let points), .air?):
            // Its own plane, from its corners: nothing to stand on.
            return try draw(.polygon(points), on: nil)
        case .draw(let shape, let on):
            let plane: ModelerPlane
            let target: ModelerTarget
            if let on {
                let id = try face(on, last: last)
                guard case .plane(let p)? = faces[id]?.surface else { throw ModelerError.notAFlatFace }
                plane = p
                target = .face(id)
            } else {
                plane = .ground
                target = .plane(.ground)
            }
            let outline: ModelerOutline
            switch shape {
            case .rectangle(let c, let w, let h):
                let (across, up) = plane.drawingAxes
                let m = plane.project(c)
                let a = across * (w / 2), b = up * (h / 2)
                outline = .polygon([m - a - b, m + a - b, m + a + b, m - a + b])
            case .circle(let c, let r):
                outline = .circle(centre: plane.project(c), radius: r)
            case .polygon(let points):
                outline = .polygon(points.map(plane.project))
            }
            return try draw(outline, on: target)
        case .split(let choice, let a, let b):
            return try split(face(choice, last: last), from: a, to: b).0
        case .pushPull(let choice, let d, let newFace):
            return try pushPull(face(choice, last: last), by: d, newFace: newFace)
        case .line(let choice, let points):
            let id = try face(choice, last: last)
            guard case .plane(let plane)? = faces[id]?.surface else { throw ModelerError.notAFlatFace }
            return try drawEdges(points, on: plane).first ?? last ?? -1
        case .lines(let points, let plane):
            return try drawEdges(points, on: plane).first ?? last ?? -1
        case .erase(let p):
            guard let e = edge(nearest: p, within: 0.05) else { throw ModelerError.noSuchEdge }
            return try erase(edge: e) ?? last ?? -1
        case .delete(let picks, let near):
            let found = try near.map { p -> ModelerPick in
                guard let e = edge(nearest: p, within: 0.05) else { throw ModelerError.noSuchEdge }
                return .edge(e)
            }
            try delete(picks + found)
            // The face the step before made, while it is still there.
            return last.flatMap { faces[$0] != nil ? $0 : nil } ?? -1
        case .offset(let choice, let d, let round, let radius):
            return try offset(face(choice, last: last), by: d, round: round, radius: radius)
        case .offsetHole(let choice, let hole, let d, let round, let radius):
            return try offset(face(choice, last: last), hole: hole, by: d, round: round, radius: radius)
        case .divide(let p, let n):
            guard let e = edge(nearest: p, within: 0.05) else { throw ModelerError.noSuchEdge }
            try divide(edge: e, into: n)
            return last ?? -1
        case .resize(let k):
            try resize(by: k)
            return last ?? -1
        case .transform(let picks, let motion, let copies):
            for case .face(let id) in picks where faces[id] == nil { throw ModelerError.noSuchFace }
            if copies.isEmpty {
                try transform(picks, motion)
                return picks.lazy.compactMap { if case .face(let id) = $0 { id } else { nil } }.first ?? last ?? -1
            }
            return try copy(picks, motion, shares: copies).first ?? last ?? -1
        case .transformSolid(let choice, let motion, let copies):
            let fid = try face(choice, last: last)
            let all = ModelerPicking.connected(to: .face(fid), in: self)
            let picks = all.faces.map { ModelerPick.face($0) } + all.edges.map { .edge($0) }
            if copies.isEmpty {
                try transform(picks, motion)
                return fid
            }
            return try copy(picks, motion, shares: copies).first ?? fid
        case .followPath(let sweep, let reshape):
            // What it made is the sweep: its id is the one to reshape.
            if let id = reshape {
                try reshapeSweep(id, to: sweep)
                return id
            }
            return try addSweep(sweep)
        case .drawPath(let path):
            // An open path whose ends land on edges of its plane and close
            // an area with them is edges, and the area a face (SketchUp's
            // curve): anything else waits for a profile to follow it.
            if let face = try closingFace(of: path) { return face }
            return try addPath(path)
        case .followFace(let choice, let along, let hold, let capped, let into, let ease, let curve):
            // A shape (a drawn closed flat path) is a profile as a face is, and
            // a drawn line or curve is an end (a wedge's edge, a panel's side).
            var fid: Int
            if case .id(let id) = choice, isShape(id) || isLineEnd(id) {
                fid = id
            } else {
                fid = try face(choice, last: last)
            }
            return try followPath(face: fid, along: along, hold: hold, capped: capped, into: into, ease: ease, curve: curve).sweep
        case .blendSweep(let id, let ease, let turns, let curve):
            guard var sweep = sweeps?[id] else { throw ModelerError.noSuchFace }
            guard var blend = sweep.blend else { throw ModelerError.wouldBreak("that sweep carries one shape and has no blend to change") }
            if let ease {
                blend.ease = ease
                blend.curve = nil
            }
            if let curve { blend.curve = curve }
            if let turns {
                for (k, t) in turns.enumerated() where k < blend.sections.count { blend.sections[k].turn = t }
            }
            sweep.blend = blend
            try reshapeSweep(id, to: sweep)
            return id
        case .erasePath(let id):
            try removePath(id)
            return id
        case .reverse(let choice):
            return try reverseFaces(of: face(choice, last: last))
        case .finish(let step):
            return try run(step, last: last)
        case .skin(let step):
            return try run(step, last: last)
        case .sculpt(let step):
            return try runSculpt(step, last: last)
        case .smooth(let choice):
            // A surface made smooth, or a join of them.
            if case .id(let id) = choice, skins?[id] != nil || skinJoins?[id] != nil { return try run(.smooth([.id(id)], density: 8), last: last) }
            if choice == .last, let last, skins?[last] != nil || skinJoins?[last] != nil { return try run(.smooth([.id(last)], density: 8), last: last) }
            do {
                // "last" with no step before it: the body's one solid, if it
                // has only one.
                if choice == .last, last == nil {
                    let pieces = components()
                    guard pieces.count == 1, let any = pieces.first?.faces.first else {
                        throw ModelerStepFailure(step: 0, words: "say which solid: smooth is a face's id (the answer lists them); \"last\" works when the body has one solid or a step before made a face.")
                    }
                    return try smooth(solidWith: any)
                }
                return try smooth(solidWith: face(choice, last: last))
            } catch let e as ModelerCageError {
                throw ModelerStepFailure(step: 0, words: e.description + ".")
            }
        case .soften(let choice, let softening):
            let ids: [Int]
            switch choice {
            case .near(let points):
                var found: [Int] = []
                for p in points {
                    guard let e = edge(nearest: p, within: 0.05) else { throw ModelerError.noSuchEdge }
                    found.append(e)
                }
                ids = found
            case .ids(let list):
                for id in list where edges[id] == nil { throw ModelerError.noSuchEdge }
                ids = list
            case .face(let c):
                ids = softenableEdges(ofFace: try face(c, last: last))
            case .solid(let c):
                ids = softenableEdges(ofSolidWith: try face(c, last: last))
            case .all:
                ids = softenableEdges()
            }
            guard let softening else {
                try makeSharp(ids)
                return last ?? -1
            }
            if case .near = choice, let problem = ids.compactMap({ softenProblem($0) }).first {
                throw ModelerStepFailure(step: 0, words: "that edge was not softened: \(problem).")
            }
            try soften(ids, softening)
            return last ?? -1
        case .cage(let said, let change):
            let id: Int
            if let said {
                id = said
            } else if let last, cages?[last] != nil {
                id = last
            } else if let only = cages?.keys.first, cages?.count == 1 {
                id = only
            } else {
                throw ModelerStepFailure(step: 0, words: "say which smooth object: \"cage\" is its id from the answer's cages.")
            }
            do {
                if change == .delete {
                    try removeCage(id)
                } else {
                    let was = cages?[id]
                    try editCage(id) { try $0.apply(change) }
                    if case .transform(let pts, let fs, let es, let motion) = change, let was {
                        let all = pts.union(fs.flatMap { was.faces.indices.contains($0) ? was.faces[$0] : [] }).union(es.flatMap { [$0.a, $0.b] })
                        if all.count == was.points.count { try carryFinish(id, motion) }
                    }
                }
            } catch let e as ModelerCageError {
                throw ModelerStepFailure(step: 0, words: "smooth object \(id): " + e.description + ".")
            }
            return id
        }
    }

    /// A refusal in a person's words.
    static func words(for error: ModelerError, in step: ModelerStep, last: Int?) -> String {
        func faceName(_ c: ModelerFaceChoice) -> String {
            switch c {
            case .id(let id): return "face \(id)"
            case .last: return last.map { "face \($0)" } ?? "the last face"
            case .air: return "the air"
            }
        }
        let subject: String
        switch step {
        case .draw(_, let on): subject = on.map(faceName) ?? "the ground"
        case .split(let c, _, _), .pushPull(let c, _, _), .line(let c, _), .offset(let c, _, _, _), .offsetHole(let c, _, _, _, _), .reverse(let c):
            subject = faceName(c)
        case .lines: subject = "the ground"
        case .erase, .divide: subject = "the edge"
        case .delete: subject = "what was picked"
        case .resize: subject = "the model"
        case .transform: subject = "what was picked"
        case .transformSolid(let c, _, _): subject = "the solid with " + faceName(c)
        case .followPath(_, let reshape): subject = reshape.map { "sweep \($0)" } ?? "the sweep"
        case .drawPath: subject = "the path"
        case .followFace(let c, _, _, _, _, _, _): subject = faceName(c) + " swept along its path"
        case .blendSweep(let id, _, _, _): subject = "sweep \(id)"
        case .erasePath(let id): subject = "path \(id)"
        case .smooth(let c): subject = "the solid with " + faceName(c)
        case .cage(let id, _): subject = id.map { "smooth object \($0)" } ?? "the smooth object"
        case .soften: subject = "the edges"
        case .skin, .finish: subject = "the surface"
        case .sculpt: subject = "the sculpt"
        }
        func amount(_ d: Double) -> String { String(format: "%g", (d * 10_000).rounded() / 10_000) }
        switch error {
        case .tooFewCorners:
            if case .drawPath = step { return "a path needs at least two points apart." }
            if step.isOffset { return "there is no room for a copy of \(subject)'s outline that far from it; offset it by less\(step.roundsCorners ? ", or with sharp corners" : "")." }
            return "the shape on \(subject) has no area: it needs three corners not in one line, or a radius above 0."
        case .notFlat:
            return "the shape's corners do not lie flat on \(subject)."
        case .outsideFace:
            return "the shape or line lies outside \(subject), or a line on it never reaches from edge to edge, so nothing was cut."
        case .cannotOffset(let stop):
            switch stop {
            case .noFaceThere:
                if case .offsetHole = step { return "there is nothing inside a hole of \(subject) to draw on; offset it outward, by a distance above 0." }
                return "\(subject) is a side of a solid, with no face round it to draw on; offset it inward, by a distance below 0."
            case .runsOff: return "the copy of \(subject)'s outline reaches the edge of the face it is drawn on, or runs off it; offset it by less."
            case .crosses: return "the copy of \(subject)'s outline meets another shape or a hole on the same face; offset it by less."
            }
        case .noSuchFace:
            if case .followPath = step { return "there is no \(subject); the last answer lists the body's sweeps." }
            if case .followFace(_, .loop, _, _, _, _, _) = step { return "there is no face with that id to follow round; the last answer lists the body's faces." }
            return "there is no \(subject); the last answer lists the body's faces."
        case .notAFlatFace:
            if case .followFace = step { return "\(subject) is not made: only a flat face can be a profile." }
            return "\(subject) is round; drawing and push-pull work on flat faces."
        case .zeroDistance:
            return "a distance of 0 moves nothing."
        case .blocked(let at):
            return "\(subject) runs into other geometry after \(amount(at)); push-pull it at most \(amount(at))."
        case .wouldCut(let at):
            return "moving \(subject) further than \(amount(at)) would cut across a line beside it, which the modeler cannot join yet; move it at most \(amount(at))."
        case .wouldBreak(let why):
            if case .followPath = step { return "\(subject) was not made: \(why). Nothing was done." }
            if case .followFace = step { return "\(subject) was not made: \(why). Nothing was done." }
            if case .reverse = step { return "\(subject) was not turned over: \(why). Only an open surface (a face on the ground) turns over." }
            if case .finish = step { return "\(why.prefix(1).uppercased() + why.dropFirst()). Nothing was done." }
            if case .skin = step { return "\(why.prefix(1).uppercased() + why.dropFirst()). Nothing was done." }
            if case .soften(_, nil) = step { return "the edges were not made sharp: \(why). Nothing was done." }
            if case .soften = step { return "the edges were not softened: \(why). Nothing was done." }
            return "that would leave the solid broken (\(why)), so nothing was done."
        case .noSuchEdge:
            if case .followFace = step { return "there is no drawn path with that id; the last answer lists the body's paths." }
            if case .erasePath = step { return "there is no \(subject); the last answer lists the body's paths." }
            return "there is no edge there; the last answer lists the body's faces and their corners."
        case .wouldOpen:
            return "that edge is where two faces meet at an angle, so erasing it would open the solid; nothing was erased."
        case .roundSeam:
            return "that is the line a round face closes along, so it goes only with the face; nothing was deleted."
        case .nothingPicked:
            if case .delete = step { return "there is nothing there to delete: name faces or edges that are in the body, or corners with loose lines." }
            if case .soften = step { return "no edge there can be softened: soften needs straight edges between two flat faces." }
            return "nothing is picked to move: name faces (and edges or corners) that are in the body; a copy needs at least one face."
        case .wouldBend:
            return "a face joined to \(subject) would have to bend to follow it (a corner lifted alone, the side of a cylinder slid sideways, a circle stretched into an oval), so nothing moved."
        case .cannotCopy:
            return "a face whose outline mixes straight sides and arcs is copied only with its whole solid: add \"whole\": true."
        case .cannotResize:
            return "the model has a sweep, a drawn path or a smooth object, which a resize cannot reach yet; scale each solid with \"whole\": true instead."
        case .pathAlongFace(let end):
            return "\(subject) was not made: " + ModelerBody.alongFaceSentence(end) + " Nothing was done."
        }
    }
}

// MARK: Reading a body back

/// A body face by face, for an agent: what model_solid and read_document say.
public struct ModelerRead: Encodable, Hashable, Sendable {
    public struct Face: Encodable, Hashable, Sendable {
        public var id: Int
        /// What a person calls it in the panel: Top, Front, Front 2; nil for
        /// a slanted or round face (`ModelerPickFacts.faceNames`).
        public var name: String?
        /// flat or round.
        public var shape: String
        /// The middle of the face, x y z.
        public var center: [Double]
        /// The way a flat face looks; nil on a round one.
        public var facing: [Double]?
        /// A round face's axis and radius.
        public var axis: [Double]?
        public var radius: Double?
        /// A flat face's size across and up it (`ModelerPlane.drawingAxes`);
        /// a round one's width round and length along its axis.
        public var size: [Double]
        public var area: Double
        /// Holes cut in it.
        public var holes: Int
    }

    public struct Bounds: Encodable, Hashable, Sendable {
        public var min: [Double]
        public var max: [Double]

        public init(min: [Double], max: [Double]) { (self.min, self.max) = (min, max) }

        /// The box round a body.
        public init(of body: ModelerBody) {
            let (lo, hi) = body.bounds() ?? (.zero, .zero)
            self.init(min: ModelerRead.triple(lo), max: ModelerRead.triple(hi))
        }
    }

    /// A profile swept along a path.
    public struct Sweep: Encodable, Hashable, Sendable {
        public var id: Int
        /// follow or level.
        public var hold: String
        public var closed: Bool
        public var capped: Bool
        /// The path's length.
        public var length: Double
        public var volume: Double
        /// Where a bend tighter than the profile was trimmed.
        public var trimmedAt: [[Double]]?
        /// A blend: how many shapes it turns into after its start, and its ease.
        public var blendsInto: Int?
        public var ease: String?
        /// How many flat faces its surface is (a wedge 5); nil when it curves
        /// or twists.
        public var flatFaces: Int?
    }

    /// A path drawn on its own, waiting for a face to follow it.
    public struct Path: Encodable, Hashable, Sendable {
        public var id: Int
        public var start: [Double]
        public var end: [Double]
        public var closed: Bool
        public var length: Double
        /// True when it is closed and lies flat: a shape, a profile Follow
        /// Path carries as a face; nil otherwise.
        public var shape: Bool?
        public var name: String?
        /// The points it was drawn by, in order (what movePoint counts):
        /// only for a curve with a name or a surface on it, up to 60.
        public var points: [[Double]]?
    }

    /// A smooth object: its cage (points by index, faces as their points)
    /// and the levels its surface is drawn at.
    public struct Cage: Encodable, Hashable, Sendable {
        public struct CageFace: Encodable, Hashable, Sendable {
            public var points: [Int]
            public var center: [Double]
            public var facing: [Double]
        }
        public var id: Int
        /// Levels of subdivision in the modelling view and when rendered.
        public var view: Int
        public var render: Int
        public var pointCount: Int
        public var faceCount: Int
        public var closed: Bool
        /// Every point by index, x y z; left out over 400 points.
        public var points: [[Double]]?
        /// Every face by index; left out over 400 faces.
        public var faces: [CageFace]?
        /// Creased edges as [a, b, weight] and points as [point, weight].
        public var creases: [[Double]]?
        public var pointCreases: [[Double]]?
        public var volume: Double
        public var bounds: Bounds
    }

    /// A softened edge (Round or Bevel): where it runs, its setting, and the
    /// largest size it takes (a size asked past it was clamped to it).
    public struct Soft: Encodable, Hashable, Sendable {
        public var edge: Int
        public var from: [Double]
        public var to: [Double]
        public var shape: String
        public var size: Double
        public var largest: Double?
        public var segments: Int?
        public var profile: Double?
        /// A round whose radius changes: [how far along, radius], as built.
        public var radii: [[Double]]?
        public var meets: String?
    }

    public var faces: [Face]
    /// Every softened edge; nil when there are none.
    public var softened: [Soft]?
    /// Every smooth object, by id; nil when there are none.
    public var cages: [Cage]?
    /// Every sculpt, by id (`ModelerBody+Sculpt.swift`); nil when there are none.
    public var sculpts: [Sculpt]?
    /// Every sweep, by id; nil when there are none.
    public var sweeps: [Sweep]?
    /// Every drawn path, by id; nil when there are none.
    public var paths: [Path]?
    /// Every surface made from curves, how each edge two share measures, and
    /// every join; nil when there are none.
    public var surfaces: [Surface]?
    public var seams: [Seam]?
    public var joins: [Join]?
    /// Every piece of what is cut into panels or given a thickness, the gaps
    /// between them measured, the soft edges between surfaces, and any of it
    /// that cannot be worked out now; nil when there are none.
    public var panels: [Panel]?
    public var gaps: [Gap]?
    public var softSeams: [SoftSeam]?
    public var problems: [String]?
    /// The volume of every closed solid in it; 0 while it is only faces.
    public var volume: Double
    public var bounds: Bounds

    static func rounded(_ v: Double) -> Double {
        let r = (v * 10_000).rounded() / 10_000
        return r == 0 ? 0 : r
    }

    static func triple(_ v: Vec3) -> [Double] { [rounded(v.x), rounded(v.y), rounded(v.z)] }

    public init(_ body: ModelerBody) {
        var out: [Face] = []
        let names = ModelerPickFacts.faceNames(body)
        // A flat face reads as it is seen, a round's strip taken off it.
        let seen = body.seenSoft().map(ModelerBody.seenFaceTriangles) ?? [:]
        for fid in body.faces.keys.sorted() {
            guard let f = body.faces[fid] else { continue }
            let tris = seen[fid] ?? body.faceTriangles(fid, f, detail: .standard)
            var area = 0.0
            var centre = Vec3.zero
            for t in tris {
                let a = (t.1 - t.0).cross(t.2 - t.0).length / 2
                area += a
                centre = centre + (t.0 + t.1 + t.2) * (a / 3)
            }
            if area > 0 { centre = centre * (1 / area) }
            let points = tris.flatMap { [$0.0, $0.1, $0.2] }
            func extent(_ dir: Vec3) -> Double {
                let ds = points.map { $0.dot(dir) }
                return (ds.max() ?? 0) - (ds.min() ?? 0)
            }
            let holes = max(0, f.loops.count - 1)
            switch f.surface {
            case .plane(let p):
                let (across, up) = p.drawingAxes
                out.append(Face(id: fid, name: names[fid], shape: "flat", center: Self.triple(centre), facing: Self.triple(p.normal),
                                axis: nil, radius: nil, size: [Self.rounded(extent(across)), Self.rounded(extent(up))],
                                area: Self.rounded(area), holes: holes))
            case .cylinder(let c):
                let length = extent(c.axis)
                let round = length > 0 ? area / length : 0
                out.append(Face(id: fid, name: nil, shape: "round", center: Self.triple(centre), facing: nil,
                                axis: Self.triple(c.axis), radius: Self.rounded(c.radius),
                                size: [Self.rounded(round), Self.rounded(length)], area: Self.rounded(area), holes: holes))
            }
        }
        faces = out
        let soft = (body.softenings ?? [:]).keys.sorted().compactMap { id -> Soft? in
            guard let s = body.softenings?[id], let e = body.edges[id] else { return nil }
            return Soft(edge: id, from: Self.triple(body.position(e.start)), to: Self.triple(body.position(e.end)),
                        shape: s.shape.rawValue, size: Self.rounded(s.size),
                        largest: body.largestSoftSize(id, shape: s.shape).map(Self.rounded),
                        segments: s.segments, profile: s.profile == ModelerSoftening.defaultProfile ? nil : Self.rounded(s.profile),
                        radii: s.radiiBuilt?.map { [Self.rounded($0.at), Self.fine($0.radius)] }, meets: s.matchesBend == true ? "curvature" : nil)
        }
        softened = soft.isEmpty ? nil : soft
        let swept = body.sweepMeshes(detail: .standard)
        sweeps = swept.isEmpty ? nil : swept.map { id, m in
            let sweep = body.sweeps?[id]
            var length = 0.0
            let V = m.joints.count
            for s in m.runs.indices { length += (m.joints[(s + 1) % V] - m.joints[s]).length }
            // An open skin (ends left open, a panel) holds no volume.
            let holds = m.closed || (sweep?.capped ?? true)
            let vol = holds ? m.triangles.reduce(0) { $0 + m.positions[$1.0].dot(m.positions[$1.1].cross(m.positions[$1.2])) / 6 } : 0
            return Sweep(id: id, hold: sweep?.hold.rawValue ?? "follow", closed: m.closed, capped: sweep?.capped ?? true,
                         length: Self.rounded(length), volume: Self.rounded(vol),
                         trimmedAt: m.trimmedAt.isEmpty ? nil : m.trimmedAt.map(Self.triple),
                         blendsInto: sweep?.blend?.sections.count, ease: sweep?.blend?.easeWord,
                         flatFaces: m.flatFaces())
        }
        let smooth = body.cageMeshes(.render)
        cages = smooth.isEmpty ? nil : smooth.compactMap { id, m in
            guard let c = body.cages?[id] else { return nil }
            let vol = c.isClosed ? m.triangles.reduce(0) { $0 + m.positions[$1.0].dot(m.positions[$1.1].cross(m.positions[$1.2])) / 6 } : 0
            var lo = m.surfacePoints.first ?? .zero, hi = lo
            for p in m.surfacePoints {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
            let few = c.points.count <= 400 && c.faces.count <= 400
            return Cage(id: id, view: c.viewLevel, render: c.renderLevel, pointCount: c.points.count, faceCount: c.faces.count,
                        closed: c.isClosed,
                        points: few ? c.points.map(Self.triple) : nil,
                        faces: few ? c.faces.indices.map { Cage.CageFace(points: c.faces[$0], center: Self.triple(c.centre(of: $0)),
                                                                          facing: Self.triple(c.normal(of: $0))) } : nil,
                        creases: c.creases.isEmpty ? nil : c.creases.map { [Double($0.edge.a), Double($0.edge.b), Self.rounded($0.weight)] },
                        pointCreases: c.cornerCreases.isEmpty ? nil : c.cornerCreases.map { [Double($0.point), Self.rounded($0.weight)] },
                        volume: Self.rounded(vol), bounds: Bounds(min: Self.triple(lo), max: Self.triple(hi)))
        }
        sculpts = Self.sculpts(body)
        let drawn = (body.paths ?? [:]).keys.sorted()
        let madeInto = body.skinPaths
        paths = drawn.isEmpty ? nil : drawn.map { id in
            let pts = body.pathPoints(id)
            var length = 0.0
            for i in 0..<max(0, pts.count - 1) { length += (pts[i + 1] - pts[i]).length }
            return Path(id: id, start: Self.triple(pts.first ?? .zero), end: Self.triple(pts.last ?? .zero),
                        closed: body.paths?[id]?.closed ?? false, length: Self.rounded(length),
                        shape: body.isShape(id) ? true : nil, name: body.names?[id],
                        points: (body.names?[id] != nil || madeInto.contains(id)) && (body.paths?[id]?.anchors.count ?? 99) <= 60
                            ? body.paths?[id]?.anchors.map(Self.triple) : nil)
        }
        (surfaces, seams, joins) = Self.surfaces(body)
        (panels, gaps, softSeams, problems) = Self.finishes(body)
        volume = Self.rounded(body.volume())
        let (lo, hi) = body.bounds() ?? (.zero, .zero)
        bounds = Bounds(min: Self.triple(lo), max: Self.triple(hi))
    }
}

// MARK: Where the body sits on the canvas

/// How a model layer's box follows its body as the body changes, so it keeps
/// its size on the canvas (points per unit) and its place: the renderer
/// centres a model in its box and fits it across and down
/// (`ModelRenderer`), so the box's middle stands for the body's middle.
public enum ModelerPlacement {

    /// A side shorter than this share of the longest is flat, and says
    /// nothing about scale.
    static let flatShare = 0.01

    /// Points per unit the renderer draws a body of `bounds` at in `frame`.
    public static func pointsPerUnit(_ frame: CGRect, bounds: (Vec3, Vec3)) -> Double {
        let ex = bounds.1.x - bounds.0.x, ey = bounds.1.y - bounds.0.y
        let widest = max(ex, ey, bounds.1.z - bounds.0.z)
        var k = Double.infinity
        if ex > widest * flatShare, ex > 0 { k = min(k, Double(frame.width) / ex) }
        if ey > widest * flatShare, ey > 0 { k = min(k, Double(frame.height) / ey) }
        return k.isFinite ? k : 0
    }

    /// Where a model begun in the modelling view goes as it grows past the
    /// first small shape its scale was taken from: as it is while the picture
    /// holds it, else in the middle, four fifths of the picture at most. A
    /// deep model's near end looms toward the eye, so what counts is how big
    /// it is drawn: `bounds` is the body `box` holds.
    public static func fitted(_ box: CGRect, bounds: (Vec3, Vec3), in canvas: CGSize) -> CGRect {
        guard canvas.width > 0, canvas.height > 0, box.width > 0, box.height > 0 else { return box }
        let eye = Projection3D(camera: nil, canvas: canvas).eyeDistance
        // How far its near end stands in front of its middle, in points.
        let near = max(0, (bounds.1.z - bounds.0.z) / 2 * pointsPerUnit(box, bounds: bounds))
        func scale(_ side: CGFloat, _ room: CGFloat) -> Double {
            // side k eye / (eye - near k) = room, for k.
            eye.isFinite ? Double(room) * eye / (Double(side) * eye + Double(room) * near) : Double(room / side)
        }
        let picture = CGRect(origin: .zero, size: canvas)
        let fits = min(scale(box.width, canvas.width), scale(box.height, canvas.height)) >= 1
        if fits, picture.contains(box) { return box }
        let k = fits ? 1 : min(scale(box.width, 0.8 * canvas.width), scale(box.height, 0.8 * canvas.height))
        let width = max(1, (box.width * k).rounded()), height = max(1, (box.height * k).rounded())
        return CGRect(x: ((canvas.width - width) / 2).rounded(), y: ((canvas.height - height) / 2).rounded(), width: width, height: height)
    }

    /// How a sculpt shaped in the modelling view lands on the picture: turned
    /// the way it was being looked at, standing upright, so a creature shaped
    /// from the side is not left square on as a pair of legs. `bounds` is its
    /// body, front on in `frame`; the box comes back smaller when what is seen
    /// now is wider than the picture. Nil when it was seen from the front.
    public static func turned(_ frame: CGRect, bounds: (Vec3, Vec3), seenFrom camera: ModelerCamera, in canvas: CGSize) -> (degrees: Double, frame: CGRect)? {
        // The picture turns a model about its middle, anticlockwise from
        // above: the other way from an eye that walks round it.
        let yaw = atan2(sin(camera.yaw), cos(camera.yaw)), degrees = -(yaw * 180 / .pi).rounded()
        guard abs(degrees) >= 5 else { return nil }
        let k = pointsPerUnit(frame, bounds: bounds), c = abs(cos(yaw)), s = abs(sin(yaw))
        guard k > 0, frame.width > 0 else { return (degrees, frame) }
        let e = bounds.1 - bounds.0, wide = e.x * c + e.z * s, deep = e.z * c + e.x * s
        let seen = CGRect(x: frame.midX - wide * k / 2, y: frame.minY, width: wide * k, height: frame.height)
        let fits = fitted(seen, bounds: (Vec3(-wide / 2, 0, -deep / 2), Vec3(wide / 2, e.y, deep / 2)), in: canvas)
        guard fits != seen else { return (degrees, frame) }
        let size = fits.height / seen.height
        return (degrees, CGRect(x: fits.midX - frame.width * size / 2, y: fits.minY, width: frame.width * size, height: fits.height))
    }

    /// The box for a body that was `old` in `frame` and is now `new`.
    public static func frame(_ frame: CGRect, from old: (Vec3, Vec3), to new: (Vec3, Vec3)) -> CGRect {
        let k = pointsPerUnit(frame, bounds: old)
        guard k > 0 else { return frame }
        let oldMid = (old.0 + old.1) * 0.5, newMid = (new.0 + new.1) * 0.5
        let width = max(1, ((new.1.x - new.0.x) * k).rounded())
        let height = max(1, ((new.1.y - new.0.y) * k).rounded())
        let midX = Double(frame.midX) + (newMid.x - oldMid.x) * k
        // Canvas y runs down, the body's up.
        let midY = Double(frame.midY) - (newMid.y - oldMid.y) * k
        return CGRect(x: (midX - width / 2).rounded(), y: (midY - height / 2).rounded(), width: width, height: height)
    }
}

// MARK: - model_solid

/// A model_solid call: steps done to a new modelled solid or to `layer`'s.
public struct AgentModelerCall: Hashable, Sendable {
    /// The modelled solid worked on; nil starts a new one.
    public var layer: String?
    public var steps: [ModelerStep]
    public var colorHex: String?
    /// A new one's box in canvas points; nil centres it.
    public var frame: CGRect?
    public var name: String?
    /// A real material for the whole solid: nil leaves it, `.some(nil)` takes it off.
    public var material: NaturalMaterial??
    /// A pattern made by code laid on the whole solid's material, as
    /// set_model's (`MaterialPattern`): what it says changes, the rest stays.
    public var pattern: MaterialPattern.Change?
    /// Takes the whole solid's pattern off, leaving its material.
    public var takesPatternOff = false
    /// Degrees the pattern's run is turned about up; nil leaves it.
    public var turn: Double?
    /// Metres the pattern is moved along its run and across it; nil leaves it.
    public var shift: [Double]?
    /// The part the steps work on, by name or id (`ModelerParts.swift`): its
    /// own body, never merged with the rest; a name the model has not got
    /// starts a new part. Nil works on the loose body.
    public var part: String?
    /// The group a new part goes in, by name; made when the model has none
    /// of that name.
    public var group: String?
    /// What is done to the model's parts after the steps, in order
    /// (`ModelerPartsArrange.swift`).
    public var arrange: [ModelerPartAction] = []
    /// A plant grown as a part, or a plant part changed
    /// (`AgentPlant.swift`); its own call, without steps.
    public var plant: AgentPlantCall?
    /// A lamp built as a part (`AgentLampCall`), in place of steps.
    public var lamp: AgentLampCall?

    public init(layer: String? = nil, steps: [ModelerStep] = [], colorHex: String? = nil, frame: CGRect? = nil,
                name: String? = nil, material: NaturalMaterial?? = nil) {
        self.layer = layer
        self.steps = steps
        self.colorHex = colorHex
        self.frame = frame
        self.name = name
        self.material = material
    }

    /// Whether the call lays, changes, moves or takes off a pattern.
    public var touchesPattern: Bool { pattern != nil || takesPatternOff || turn != nil || shift != nil }

    /// The pattern part of the call in set_model's words, for the whole model.
    var patternLay: AgentModelScreenCall {
        var lay = AgentModelScreenCall(layer: layer ?? "", surface: nil, show: nil, touchesScreen: false)
        lay.pattern = pattern
        lay.takesPatternOff = takesPatternOff
        lay.turn = turn
        lay.shift = shift
        return lay
    }
}

extension ModelContent {

    /// Why `call`'s pattern cannot lie on this model, in plain words: a
    /// pattern lies on a material, the call's or the one the model wears.
    /// Nil when it can (or the call says nothing about a pattern).
    public func patternRefusal(for call: AgentModelerCall) -> String? {
        guard call.touchesPattern, !call.takesPatternOff, call.pattern?.surface == nil else { return nil }
        let under: NaturalMaterial? = switch call.material {
        case .some(let said): said
        case .none: material(for: nil)
        }
        return under == nil ? "a pattern lies on a material, and the solid wears none; say material too." : nil
    }

    /// Dresses the whole model as `call` says: its material, its colour where
    /// the material came in one of its own, then its pattern, turn and shift.
    /// The call was checked first (`patternRefusal`).
    public mutating func dress(_ call: AgentModelerCall) {
        if let material = call.material { wear(material, on: nil) }
        if let hex = call.colorHex, material(for: nil)?.comesInItsOwnColor == true {
            tune(MaterialTuning(colorHex: hex), on: nil)
        }
        if call.touchesPattern { layPattern(call.patternLay) }
    }
}

extension AgentTools {

    /// What a step of model_solid may say, the ones on curves and surfaces
    /// beside (`skinStepSchema`, `finishStepSchema`).
    private static let stepProperties: [String: AgentJSON] = [
        "draw": ["type": "string", "enum": ["rectangle", "circle", "polygon"]],
        "on": ["type": ["string", "integer"], "description": "ground (the standard), a face's id, last, or air for a polygon standing in its own plane off any face (a roof's end, a gable), facing the way its corners turn anticlockwise; pulled out, it is a solid of its own that may sit on the rest."],
        "center": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "width": ["type": "number"], "height": ["type": "number"], "radius": ["type": "number"],
        "points": ["type": "array", "description": "A polygon's or line's corners, [[x,y,z], ...]; in a cage step, point numbers."],
        "line": ["type": ["string", "integer"]],
        "erase": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "delete": ["type": ["integer", "array"], "description": "A face's id or a list ([] for none): it goes and leaves its edges as lines. \"edges\": [[x,y,z], ...] (a point on each) go too: a line across a flat face joins its pieces, an edge where faces meet takes those faces and opens the solid, a rounded edge goes sharp. All in one step."],
        "divide": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "into": ["type": "integer", "minimum": 2, "maximum": 1000],
        "split": ["type": ["string", "integer"]],
        "from": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "to": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "pushPull": ["type": ["string", "integer"]],
        "distance": ["type": "number"],
        "newFace": ["type": "boolean"],
        "offset": ["type": ["string", "integer"]],
        "hole": ["type": "integer", "minimum": 1],
        "round": ["type": "boolean"],
        "move": ["type": ["string", "integer", "array"]],
        "rotate": ["type": ["string", "integer", "array"]],
        "scale": ["type": ["string", "integer", "array"]],
        "by": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "axis": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "angle": ["type": "number"],
        "factor": ["type": ["number", "array"]],
        "edges": ["type": "array", "description": "Edge ids to move with a face; for delete, a point on each; in a cage step, edges as [a, b] point pairs."],
        "corners": ["type": "array", "items": ["type": "integer"]],
        "whole": ["type": "boolean"],
        "copies": ["type": "integer", "minimum": 1],
        "between": ["type": "integer", "minimum": 1],
        "followPath": ["type": "object", "description": "Sweep a flat profile along a path into a solid (a trim round an opening, a rail along a coil, a pipe): {\"profile\": [[0,0], [0,-0.15], {\"curve\": [[0.03,-0.08], [0.05,-0.03], [0.09,-0.03]]}, {\"arc\": [through, end]}, ...] in metres across and up, its (0,0) riding the path, or {\"circle\": {\"radius\": r}}; \"holes\": [profiles]; \"path\": [[x,y,z], [x,y,z], {\"curve\": [handle, handle, end]}, {\"arc\": [through, end]}, ...] or {\"helix\": {\"center\", \"radius\", \"rise\", \"turns\", \"left\"}}; \"closed\": true joins the ends; \"hold\": follow (turns with the path, never twists) or level (stays upright, for what a hand slides along on a slope); \"open\": true leaves the ends uncapped; \"reshape\": a sweep's id to change it. Or sweep a flat face already in the body, or a shape (a closed flat drawPath, its curves kept): \"profile\": its id, \"path\": a drawn path's id or {\"loop\": a face's id} (round its outline, from where the face touches it); a face not square to the path is stood square at its start, and a lone face and a drawn path are taken in. Corners mitre, bends tighter than the profile are trimmed; the answer lists sweeps with any trims. A drawn path that ends on another lone face or shape (a square, a path, a circle) blends into it: the solid turns smoothly from the profile into each shape the path ends on or passes through, matched round their outlines with no twist, every shape kept exactly where and how it was drawn (not stood square), and those are taken in; the path must leave each face (within 5 degrees of lying in one face but not the other it is refused; two flat shapes and a path all in one plane join into one flat shape, its id the answer's); a line or curve (an open drawPath) is an end too, met anywhere along it: line to shape makes a wedge, line to line an open panel; \"into\": none carries the profile unchanged, or face and shape ids to blend into; \"ease\": even, easeIn, easeOut, easeInOut or a drawn curve [x1, y1, x2, y2] (cubic-bezier) says where along the path the change happens.", "properties": [
            "profile": ["type": ["array", "object", "integer", "string"]],
            "holes": ["type": "array"],
            "path": ["type": ["array", "object", "integer"]],
            "closed": ["type": "boolean"],
            "hold": ["type": "string", "enum": ["follow", "level"]],
            "open": ["type": "boolean"],
            "reshape": ["type": "integer"],
            "into": ["type": ["string", "integer", "array"]],
            "ease": ["type": ["string", "array"], "description": "even, easeIn, easeOut, easeInOut, or a drawn curve [x1, y1, x2, y2] as in cubic-bezier."],
        ]],
        "blend": ["type": "integer", "description": "A blended sweep's id: with \"ease\" (even, easeIn, easeOut, easeInOut, or a drawn curve [x1, y1, x2, y2] as in cubic-bezier) moves where along its path the change of shape happens; with \"turn\" (a fraction of the way round, or a list, one per shape after the start) turns that shape's seam round its outline when the automatic match is not the one you want."],
        "ease": ["type": ["string", "array"], "description": "A blend's: even, easeIn, easeOut, easeInOut, or a drawn curve [x1, y1, x2, y2] as in cubic-bezier."],
        "turn": ["type": ["number", "array"]],
        "drawPath": ["type": ["array", "object"], "description": "A path drawn on its own for a face to follow later (followPath with the face's id as profile and this path's id): the same list as followPath's path, which may also run {\"through\": [[x,y,z], ...]} (one smooth curve through those points), or {\"helix\": {...}}; \"closed\": true joins its ends; a closed one lying flat is a shape, a profile followPath carries by its id. The answer lists paths."],
        "erasePath": ["type": "integer", "description": "A drawn path's id: takes it away."],
        "reverse": ["type": ["string", "integer"], "description": "A face's id or last: turns over the open surface it is part of (a flat face on the ground), its back made its front. A closed solid's faces already face out and refuse."],
        "soften": ["type": ["array", "object", "string"], "description": "Round or bevel edges: points on the edges [[x,y,z], ...] (each the edge within 5 cm), {\"face\": id} (its edges), {\"solid\": id} (every edge of the solid with that face), \"all\", or {\"curve\": the curve two surfaces share, \"between\": [both, only when more lie on it]}, which joins the two; with shape round (the default), bevel or sharp (takes it off), size (a round's radius, a bevel's cut back along each face, metres), segments (a bevel's flat steps; a round's facets, unsaid a true curve) and profile (0.5 a true round, toward 0 flatter, toward 1 fuller); \"radii\" changes a round along its edge, \"meet\": \"curvature\" has it leave each side with no kink in a reflection. A solid's straight edges between flat faces; a later soften of an edge changes it. The answer's softened lists each softened edge and says when a size was clamped to fit."],
        "shape": ["type": "string", "enum": ["round", "bevel", "sharp"]],
        "size": ["type": ["number", "array"], "items": ["type": "number"]],
        "segments": ["type": "integer", "minimum": 1, "maximum": 64],
        "profile": ["type": "number", "minimum": 0, "maximum": 1],
        "smooth": ["type": ["string", "integer", "array"], "description": "Surfaces (a list of ids or names, or a join's id; \"density\" 4 to 32 faces along each edge, 8 unsaid) become one smooth object lying on them, uncut ones only. Or a face's id or last: the solid joined to it (flat faces, straight edges, no holes) becomes a smooth object, a cage of points, edges and faces drawn as the rounded surface it describes (Catmull-Clark subdivision; a box becomes a pebble). Shape it with cage steps; the answer's cages list its points and faces by number."],
        "cage": ["type": ["string", "integer"], "description": "A smooth object's id from the answer's cages, its name, or last; with \"do\": move, rotate or scale (points, faces or edges; by, or center with angle/axis or factor), extrude (faces and distance out along their facing, moved as one piece; or open edges and by [x,y,z]), inset (faces, distance in from their sides), loopCut (edge [a,b], count: rings of edges round the body across it), slide (edges of one loop, factor -1 to 1 along the edges either side), bridge (two faces with as many sides, or the edges of two loops: a tube or band joins them), merge (points), dissolve (edges or points: their faces join), crease (edges or points, weight 0 smooth to 1 fully sharp: a hard shoulder line), levels (view, render: 0 to 4) or delete (faces: they go, leaving an opening; none named: the whole object). Faces are numbered by index, edges named [a, b] by their points; numbers change after an edit, so read the answer before the next."],
        "do": ["type": "string", "enum": ["move", "rotate", "scale", "extrude", "inset", "loopCut", "slide", "bridge", "merge", "dissolve", "crease", "levels", "delete"]],
        "faces": ["type": "array"],
        "edge": ["type": "array"],
        "weight": ["type": "number"],
        "count": ["type": "integer", "minimum": 1],
        "view": ["type": "integer", "minimum": 0, "maximum": 4],
        "render": ["type": "integer", "minimum": 0, "maximum": 4],
    ]

    static let modelerTool = AgentTool(
        name: "model_solid",
        description: "Model a solid in metres (y up, ground y 0), all steps one undo or none: draw, line, erase, delete, split, pushPull, offset, soften, move/rotate/scale (copies), followPath, drawPath, surface, trim, join, cutPanel, thicken, shell, smooth, cage; arrange moves, copies, shares, hides parts. The answer measures faces, seams, gaps, cages, volume, size. To size: the Photonz skill, recipes/modeling.md.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
            "layer": ["type": "string", "description": "A modelled solid's id from read_document or an earlier answer, to keep working on it; a face is then named by the id the last answer gave it, or \"last\" for the face the step before made or moved. Leave it out to start a new one."],
            "steps": ["type": "array", "minItems": 1, "description": "What to do, in order. Move, turn or resize faces (what they join stretches to follow, the solid stays closed; a face that would bend refuses): {\"move\": face or [faces], \"by\": [x,y,z]}, {\"rotate\": ..., \"center\", \"axis\" ([0,1,0] unsaid), \"angle\": degrees}, {\"scale\": ..., \"center\", \"factor\": n or [x,y,z]}; add \"edges\" and \"corners\" (ids) to move those too, \"whole\": true for the whole solid joined to the face, \"copies\": n to leave it and make n copies spaced by the motion (a row of windows on a wall, a fence), or \"between\": n for n copies dividing it, the last at its end. Or one of: {\"draw\": \"rectangle\", \"on\": \"ground\" or a face, \"center\": [x,y,z], \"width\", \"height\"} (on a standing face width runs level across it and height straight up it; on the ground or a level face width runs along x and height along z), {\"draw\": \"circle\", \"on\", \"center\", \"radius\"}, {\"draw\": \"polygon\", \"on\", \"points\": [[x,y,z], ...]} (on air it stands where its points are), {\"line\": face or ground, \"points\": [[x,y,z], ...]} (straight lines on that plane, in the face or past it: whatever area they close with the plane's edges, the solid's own included, becomes a face (a line across an L's notch), whatever face they divide splits, and lines that close nothing stay as loose edges), {\"erase\": [x,y,z]} (the edge passing within 5 cm of the point: two faces of one flat face join again; an edge where faces meet at an angle stays), {\"divide\": [x,y,z], \"into\": n} (the edge passing within 5 cm of the point cut into n equal pieces: points that lines and shapes then snap to, Division in the view), {\"split\": face, \"from\": [x,y,z], \"to\": [x,y,z]}, {\"pushPull\": face, \"distance\": metres, \"newFace\": true to leave the old outline as a seam} (positive pulls a face out the way it faces, negative pushes it in: exactly as far as the solid is thick, a face drawn on it cuts a hole right through, a window through a wall), or {\"offset\": face, \"distance\": metres, \"round\": true for corners rounded to the distance, or \"radius\": r for a radius of their own, held to the largest that fits} (the face's outline copied that far outside it, positive, or inside it, negative: inside makes an inset face to push in or through, a frame or a window recess; add \"hole\": n to copy the face's nth hole outward instead, a frame round a window cut through).", "items": ["type": "object", "properties": .object(stepProperties.merging(skinStepSchema) { $1 }.merging(finishStepSchema) { a, _ in a }.merging(sculptStepSchema) { a, _ in a })]],
            "frame": boxProperty("A new solid's box in canvas points: how big it is drawn and where. Centred, half the canvas's shorter side, when left out. As the solid grows it keeps its scale and place."),
            "color": ["type": "string", "description": "Its colour, #RRGGBB: what plastic, glass, ceramic and anodized metal wear."],
            "material": ["type": "string", "enum": materialWords, "description": "A real material for the whole solid, drawn under a real light: the same list as extrude's. One face or sweep: set_model surface Face<id> or Sweep<id>."],
            "pattern": patternProperty,
            "turn": ["type": "number", "description": "Degrees the pattern's run turns about up."],
            "shift": ["type": "array", "items": ["type": "number"], "description": "[along, across] metres it moves."],
            "name": ["type": "string", "description": "The layer's name in the Layers list."],
            "part": ["type": "string", "description": "A part of the model, by name or id: the steps work on its own body alone, which never merges with the rest (a wall on a floor stays a wall). A new name starts a new part. Leave it out for the model's loose body. The answer lists parts."],
            "group": ["type": "string", "description": "With part: the group a new part goes in, made if the model has none of that name (Ground Floor, Roof)."],
            "arrange": arrangeProperty,
            "plant": AgentPlantCall.property,
            "lamp": AgentLampCall.property,
        ]))

    static func modelerRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("model_solid: \(words)")) }
        var call = AgentModelerCall()
        call.layer = args["layer"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        for (i, item) in (args["arrange"]?.arrayValue ?? []).enumerated() {
            switch partAction(item) {
            case .success(let action): call.arrange.append(action)
            case .failure(let words): return fail("arrange \(i + 1): \(words.message)")
            }
        }
        if !call.arrange.isEmpty, call.layer == nil {
            return fail("arrange works on a model's parts; say layer, the model's id.")
        }
        let list = args["steps"]?.arrayValue ?? []
        if let said = args["plant"] {
            switch AgentPlantCall.parse(said) {
            case .success(let plant): call.plant = plant
            case .failure(let error): return fail(error.message)
            }
            guard list.isEmpty else { return fail("a plant grows on its own: leave steps out, and model anything else in a call of its own.") }
        }
        if let said = args["lamp"] {
            switch AgentLampCall.parse(said) {
            case .success(let lamp): call.lamp = lamp
            case .failure(let error): return fail(error.message)
            }
            guard list.isEmpty, call.plant == nil else { return fail("a lamp is built on its own: leave steps and plant out, and model anything else in a call of its own.") }
        }
        guard !list.isEmpty || !call.arrange.isEmpty || call.plant != nil || call.lamp != nil else {
            return fail("say steps: a list of draw, line, erase, delete, split, pushPull, offset, move, rotate, scale and followPath steps (or arrange, for parts).")
        }
        for (i, item) in list.enumerated() {
            switch modelerStep(item) {
            case .success(let step):
                // A smooth object or a sweep takes a name as a surface does.
                if let name = item.objectValue?["as"]?.stringValue, !name.isEmpty {
                    switch step {
                    case .smooth, .followPath, .followFace:
                        call.steps.append(.finish(.made(step, as: name)))
                        continue
                    default: break
                    }
                }
                call.steps.append(step)
            case .failure(let words): return fail("step \(i + 1): \(words.message)")
            }
        }
        if let said = args["color"]?.stringValue {
            guard let hex = hexColour(said) else { return fail("color is #RRGGBB, not \(said).") }
            call.colorHex = hex
        }
        if let said = args["material"]?.stringValue {
            if said.lowercased() == "none" {
                call.material = .some(nil)
            } else if let known = NaturalMaterial(named: said) {
                call.material = .some(known)
            } else {
                let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                return fail("material is one of \(names) or none, not \(said).")
            }
        }
        switch patternWords(args) {
        case .success(let words):
            (call.pattern, call.takesPatternOff, call.turn, call.shift) = (words.pattern, words.takesOff, words.turn, words.shift)
        case .failure(let error): return fail(error.message)
        }
        if call.layer == nil, call.touchesPattern, !call.takesPatternOff, (call.material ?? nil) == nil {
            return fail("a pattern lies on a material; say material too.")
        }
        if let frame = region(args["frame"]) {
            guard frame.width >= 1, frame.height >= 1 else { return fail("the frame needs a width and height of at least 1.") }
            call.frame = frame
        }
        call.name = args["name"]?.stringValue
        call.part = args["part"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        call.group = args["group"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if call.group != nil, call.part == nil {
            return fail("group is where a new part goes; say part too, the part's name.")
        }
        return .success(.modelSolid(document: document, call: call))
    }

    private static func modelerStep(_ json: AgentJSON) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        guard let step = json.objectValue else { return fail("each step is an object such as {\"draw\": \"rectangle\", ...}.") }
        func point(_ key: String) -> Vec3?? {
            guard let raw = step[key] else { return .some(nil) }
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return .some(Vec3(xs[0], xs[1], xs[2]))
        }
        func face(_ raw: AgentJSON?) -> ModelerFaceChoice?? {
            guard let raw else { return .some(nil) }
            if let n = raw.intValue { return .some(.id(n)) }
            if let word = raw.stringValue?.lowercased() {
                if word == "last" { return .some(.last) }
                if word == "ground" { return .some(nil) }
                if let n = Int(word) { return .some(.id(n)) }
            }
            return nil
        }
        func number(_ key: String) -> Double? {
            guard let v = step[key]?.doubleValue, v.isFinite, v > 0 else { return nil }
            return v
        }
        if let kind = step["draw"]?.stringValue?.lowercased() {
            let inTheAir = step["on"]?.stringValue?.lowercased() == "air"
            if inTheAir && kind != "polygon" {
                return fail("only a polygon is drawn in the air: its corners say the plane it stands in.")
            }
            guard let on = inTheAir ? .some(.air) : face(step["on"]) else { return fail("on is ground, a face's id, last or air.") }
            let shape: ModelerShape
            switch kind {
            case "rectangle", "rect":
                guard let c = point(step["center"] == nil ? "centre" : "center") else { return fail("center is [x, y, z].") }
                guard let c else { return fail("say a rectangle's center, [x, y, z].") }
                guard let w = number("width"), let h = number("height") else { return fail("a rectangle needs a width and a height above 0.") }
                shape = .rectangle(center: c, width: w, height: h)
            case "circle":
                guard let c = point(step["center"] == nil ? "centre" : "center") else { return fail("center is [x, y, z].") }
                guard let c else { return fail("say a circle's center, [x, y, z].") }
                guard let r = number("radius") else { return fail("a circle needs a radius above 0.") }
                shape = .circle(center: c, radius: r)
            case "polygon":
                guard let rows = step["points"]?.arrayValue, rows.count >= 3 else {
                    return fail("a polygon needs points, at least three [x, y, z].")
                }
                var pts: [Vec3] = []
                for row in rows {
                    guard let xs = row.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                        return fail("each point is [x, y, z].")
                    }
                    pts.append(Vec3(xs[0], xs[1], xs[2]))
                }
                shape = .polygon(pts)
            default:
                return fail("draw is rectangle, circle or polygon, not \(kind).")
            }
            return .success(.draw(shape, on: on))
        }
        if step["line"] != nil {
            guard let chosen = face(step["line"]) else { return fail("line is ground, a face's id or last.") }
            guard let rows = step["points"]?.arrayValue, rows.count >= 2 else {
                return fail("a line needs points, at least two [x, y, z].")
            }
            var pts: [Vec3] = []
            for row in rows {
                guard let xs = row.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                    return fail("each point is [x, y, z].")
                }
                pts.append(Vec3(xs[0], xs[1], xs[2]))
            }
            guard let f = chosen else { return .success(.lines(pts, on: .ground)) }
            return .success(.line(f, points: pts))
        }
        if step["erase"] != nil {
            guard let at = point("erase"), let at else { return fail("erase is a point on the edge, [x, y, z].") }
            return .success(.erase(near: at))
        }
        if step["delete"] != nil {
            func ids(_ key: String) -> [Int]? {
                guard let raw = step[key] else { return [] }
                if let n = raw.intValue ?? raw.stringValue.flatMap(Int.init) { return [n] }
                guard let list = raw.arrayValue else { return nil }
                let out = list.compactMap(\.intValue)
                return out.count == list.count ? out : nil
            }
            guard let fs = ids("delete"), let cs = ids("corners") else {
                return fail("delete is a face's id or a list of them ([] for none); corners is a list of ids.")
            }
            // An edge is named by a point on it, as erase and soften do, or
            // by its id.
            var es: [Int] = [], near: [Vec3] = []
            for raw in step["edges"]?.arrayValue ?? [] {
                if let n = raw.intValue { es.append(n); continue }
                guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                    return fail("delete's edges are points on them, [[x, y, z], ...].")
                }
                near.append(Vec3(xs[0], xs[1], xs[2]))
            }
            let picks = fs.map { ModelerPick.face($0) } + es.map { .edge($0) } + cs.map { .vertex($0) }
            guard !picks.isEmpty || !near.isEmpty else { return fail("say what to delete: faces by id, or edges by a point on each.") }
            return .success(.delete(picks, near: near))
        }
        if step["divide"] != nil {
            guard let at = point("divide"), let at else { return fail("divide is a point on the edge, [x, y, z].") }
            guard let n = step["into"]?.intValue, n >= 2, n <= 1_000 else {
                return fail("a divide needs into, the number of equal pieces, 2 to 1000.")
            }
            return .success(.divide(near: at, into: n))
        }
        if step["split"] != nil {
            guard let chosen = face(step["split"]), let f = chosen else { return fail("split is a face's id or last.") }
            guard let a = point("from"), let a, let b = point("to"), let b else {
                return fail("a split needs from and to, each [x, y, z] on the face's edge.")
            }
            return .success(.split(f, from: a, to: b))
        }
        if step["pushPull"] != nil {
            guard let chosen = face(step["pushPull"]), let f = chosen else { return fail("pushPull is a face's id or last.") }
            guard let d = step["distance"]?.doubleValue, d.isFinite, d != 0 else {
                return fail("a pushPull needs a distance other than 0: out positive, in negative.")
            }
            return .success(.pushPull(f, by: d, newFace: step["newFace"]?.boolValue ?? false))
        }
        if step["offset"] != nil {
            guard let chosen = face(step["offset"]), let f = chosen else { return fail("offset is a face's id or last.") }
            guard let d = step["distance"]?.doubleValue, d.isFinite, d != 0 else {
                return fail("an offset needs a distance other than 0: outside positive, inside negative.")
            }
            let radius = number("radius")
            if step["radius"] != nil, radius == nil { return fail("an offset's radius is its corners' radius, above 0.") }
            if radius != nil, step["round"]?.boolValue == false { return fail("radius rounds the corners; leave out round: false.") }
            let round = step["round"]?.boolValue ?? (radius != nil)
            if let h = step["hole"]?.doubleValue {
                guard h >= 1, h == h.rounded() else { return fail("hole is which of the face's holes, 1 for the first.") }
                guard d > 0 else { return fail("a hole's offset goes outward, into the face: a distance above 0.") }
                return .success(.offsetHole(f, hole: Int(h), by: d, round: round, radius: radius))
            }
            return .success(.offset(f, by: d, round: round, radius: radius))
        }
        if let made = finishStep(step) { return made }
        if let raw = step["soften"] {
            let choice: ModelerEdgeChoice
            if raw.stringValue?.lowercased() == "all" {
                choice = .all
            } else if let rows = raw.arrayValue, !rows.isEmpty {
                var pts: [Vec3] = []
                for row in rows {
                    guard let xs = row.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                        return fail("soften is a list of points on the edges, [[x, y, z], ...], or {\"face\": id}, {\"solid\": id}, {\"edges\": [ids]} or \"all\".")
                    }
                    pts.append(Vec3(xs[0], xs[1], xs[2]))
                }
                choice = .near(pts)
            } else if let obj = raw.objectValue {
                if let f = obj["face"] {
                    guard let chosen = face(f), let c = chosen else { return fail("soften's face is a face's id or last.") }
                    choice = .face(c)
                } else if let f = obj["solid"] {
                    guard let chosen = face(f), let c = chosen else { return fail("soften's solid is one of its faces' id or last.") }
                    choice = .solid(c)
                } else if let list = obj["edges"]?.arrayValue {
                    let ids = list.compactMap(\.intValue)
                    guard ids.count == list.count, !ids.isEmpty else { return fail("soften's edges are edge ids.") }
                    choice = .ids(ids)
                } else {
                    return fail("soften is points on the edges, {\"face\": id}, {\"solid\": id}, {\"edges\": [ids]} or \"all\".")
                }
            } else {
                return fail("soften is points on the edges, {\"face\": id}, {\"solid\": id}, {\"edges\": [ids]} or \"all\".")
            }
            let shapeWord = step["shape"]?.stringValue?.lowercased() ?? "round"
            if shapeWord == "sharp" { return .success(.soften(choice, nil)) }
            guard let shape = ModelerSoftening.Shape(rawValue: shapeWord) else {
                return fail("shape is round, bevel or sharp, not \(shapeWord).")
            }
            let along: [ModelerRadius]?
            switch radii(step) {
            case .success(let r): along = r
            case .failure(let e): return .failure(e)
            }
            guard along == nil || shape == .round else { return fail("radii are for a round; a bevel has one size.") }
            guard let size = number("size") ?? along?.map(\.radius).max() else { return fail("soften needs a size above 0: a round's radius, a bevel's cut back along each face, in metres; or radii at places along the edge.") }
            var softening = ModelerSoftening(shape, size: along?.map(\.radius).max() ?? size, radii: along)
            if let word = step["meet"]?.stringValue {
                guard shape == .round, let m = ModelerSkin.Meeting(word: word), m != .touch else { return fail("a round meets its faces tangent or curvature.") }
                softening.matchesBend = m == .curvature ? true : nil
            }
            if let n = step["segments"]?.intValue {
                guard n >= 1, n <= 64 else { return fail("segments is 1 to 64.") }
                softening.segments = n
            }
            if let p = step["profile"]?.doubleValue {
                guard p >= 0, p <= 1 else { return fail("profile is 0 (flat) to 1 (full); 0.5 is a true round.") }
                softening.profile = p
            }
            return .success(.soften(choice, softening))
        }
        if let made = sculptStep(step) { return made }
        if let made = skinStep(step) { return made }
        if step["smooth"] != nil {
            guard let chosen = face(step["smooth"]), let f = chosen else { return fail("smooth is a face's id or last: the solid joined to it becomes a smooth object.") }
            return .success(.smooth(f))
        }
        if step["cage"] != nil {
            return cageStep(step)
        }
        for kind in ["move", "rotate", "scale"] where step[kind] != nil {
            return transformStep(kind, step)
        }
        if step["blend"] != nil {
            return blendStep(step)
        }
        if let raw = step["followPath"] {
            if let o = raw.objectValue, o["profile"]?.intValue != nil || o["profile"]?.stringValue != nil {
                return followFaceStep(o)
            }
            return followPathStep(raw).map { .followPath($0.0, reshape: $0.1) }
        }
        if let raw = step["drawPath"] {
            switch pathValue(raw, closed: step["closed"]?.boolValue ?? false) {
            case .success(var path):
                path.closed = step["closed"]?.boolValue ?? false
                return .success(.drawPath(path))
            case .failure(let words):
                return fail("drawPath: \(words.message)")
            }
        }
        if let id = step["erasePath"]?.intValue {
            return .success(.erasePath(id))
        }
        if step["reverse"] != nil {
            guard let chosen = face(step["reverse"]), let f = chosen else { return fail("reverse is a face's id or last.") }
            return .success(.reverse(f))
        }
        return fail("a step is a draw, a line, an erase, a delete, a split, a pushPull, an offset, a move, a rotate, a scale, a followPath, a drawPath, an erasePath, a surface, a trim, a join, a movePoint, a cutPanel, a panel, a thicken, a shell, a reverse, a smooth, a cage, a skeleton or a stroke.")
    }

    /// {"cage": id or "last", "do": what, ...}: one change to a smooth
    /// object's cage, its points, faces and edges named by the numbers the
    /// answer's cages give them.
    static func cageStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError("cage: \(words)")) }
        var id: Int?, named: String?
        if let n = step["cage"]?.intValue {
            id = n
        } else if let w = step["cage"]?.stringValue?.lowercased(), w == "last" {
            id = nil
        } else if let w = step["cage"]?.stringValue, let n = Int(w) {
            id = n
        } else if let w = step["cage"]?.stringValue, !w.isEmpty {
            named = w
        } else {
            return fail("cage is a smooth object's id from the answer's cages, its name, or last.")
        }
        guard let what = step["do"]?.stringValue?.lowercased() else {
            return fail("say what to do: \"do\" is move, rotate, scale, extrude, inset, loopCut, slide, bridge, merge, dissolve, crease, levels or delete.")
        }
        func ints(_ key: String) -> Set<Int>? {
            guard let raw = step[key] else { return [] }
            if let n = raw.intValue { return [n] }
            guard let xs = raw.arrayValue else { return nil }
            let ns = xs.compactMap(\.intValue)
            return ns.count == xs.count ? Set(ns) : nil
        }
        func edgeList(_ key: String) -> [ModelerCage.EdgeKey]? {
            guard let raw = step[key]?.arrayValue else { return step[key] == nil ? [] : nil }
            if raw.count == 2, let a = raw[0].intValue, let b = raw[1].intValue { return [ModelerCage.EdgeKey(a, b)] }
            var out: [ModelerCage.EdgeKey] = []
            for e in raw {
                guard let ab = e.arrayValue, ab.count == 2, let a = ab[0].intValue, let b = ab[1].intValue else { return nil }
                out.append(ModelerCage.EdgeKey(a, b))
            }
            return out
        }
        func vec(_ key: String) -> Vec3? {
            guard let xs = step[key]?.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return Vec3(xs[0], xs[1], xs[2])
        }
        guard let points = ints("points") else { return fail("points is a list of point numbers.") }
        guard let faces = ints("faces") else { return fail("faces is a list of face numbers.") }
        guard let edges = edgeList("edges") else { return fail("edges is a list of [a, b] point pairs.") }
        let change: ModelerCageChange
        switch what {
        case "move", "rotate", "scale":
            guard !points.isEmpty || !faces.isEmpty || !edges.isEmpty else { return fail("\(what) needs points, faces or edges.") }
            let motion: ModelerMotion
            switch what {
            case "move":
                guard let by = vec("by") else { return fail("move needs by: [x, y, z].") }
                motion = .move(by)
            case "rotate":
                guard let c = vec("center") ?? vec("centre"), let deg = step["angle"]?.doubleValue else {
                    return fail("rotate needs center [x, y, z] and angle in degrees (axis [0,1,0] unless said).")
                }
                motion = .rotate(centre: c, axis: vec("axis") ?? Vec3(0, 1, 0), degrees: deg)
            default:
                guard let c = vec("center") ?? vec("centre") else { return fail("scale needs center [x, y, z] and factor.") }
                let f: Vec3
                if let k = step["factor"]?.doubleValue, k > 0 {
                    f = Vec3(k, k, k)
                } else if let v = vec("factor"), v.x > 0, v.y > 0, v.z > 0 {
                    f = v
                } else {
                    return fail("scale's factor is a number above 0 or [x, y, z].")
                }
                motion = .scale(centre: c, factors: f)
            }
            change = .transform(points: points, faces: faces, edges: edges, motion)
        case "extrude":
            if !edges.isEmpty {
                guard let by = vec("by") else { return fail("extruding open edges needs by: [x, y, z], where the new edge goes.") }
                change = .extrudeEdges(edges, by: by)
            } else {
                guard !faces.isEmpty, let d = step["distance"]?.doubleValue, d.isFinite else {
                    return fail("extrude needs faces and a distance (out along their facing; negative pushes in), or open edges and by.")
                }
                change = .extrude(faces: faces, distance: d)
            }
        case "inset":
            guard !faces.isEmpty, let d = step["distance"]?.doubleValue, d.isFinite, d > 0 else {
                return fail("inset needs faces and a distance above 0, in from their sides.")
            }
            change = .inset(faces: faces, distance: d)
        case "loopcut":
            let e = edgeList("edge") ?? []
            guard let edge = (e.isEmpty ? edges : e).first else { return fail("loopCut needs edge: [a, b], an edge the ring crosses.") }
            change = .loopCut(edge, count: step["count"]?.intValue ?? 1)
        case "slide":
            guard !edges.isEmpty, let f = step["factor"]?.doubleValue, f.isFinite else {
                return fail("slide needs edges (one loop) and factor, -1 to 1.")
            }
            change = .slide(edges, factor: f)
        case "bridge":
            if !edges.isEmpty {
                change = .bridgeEdges(edges)
            } else {
                guard faces.count == 2 else {
                    return fail("bridge needs faces: two faces with the same number of sides, or edges: two loops of as many.")
                }
                let pair = faces.sorted()
                change = .bridge(pair[0], pair[1])
            }
        case "merge":
            change = .merge(points.union(edges.flatMap { [$0.a, $0.b] }))
        case "dissolve":
            if !edges.isEmpty {
                change = .dissolveEdges(edges)
            } else if !points.isEmpty {
                change = .dissolvePoints(points)
            } else {
                return fail("dissolve needs edges or points.")
            }
        case "crease":
            guard let w = step["weight"]?.doubleValue, w.isFinite else { return fail("crease needs weight, 0 smooth to 1 fully sharp.") }
            change = .crease(edges: edges, points: points, weight: w)
        case "levels":
            change = .levels(view: step["view"]?.intValue, render: step["render"]?.intValue)
        case "delete":
            guard points.isEmpty, edges.isEmpty else {
                return fail("delete takes faces (they go and leave an opening) or nothing (the whole object goes); dissolve takes edges or points.")
            }
            change = faces.isEmpty ? .delete : .deleteFaces(faces)
        default:
            return fail("do is move, rotate, scale, extrude, inset, loopCut, slide, bridge, merge, dissolve, crease, levels or delete, not \(what).")
        }
        return .success(named.map { .finish(.cage($0, change)) } ?? .cage(id, change))
    }

    /// {"followPath": {"profile", "holes", "path", "closed", "hold", "open",
    /// "reshape"}}: a profile swept along a path.
    static func followPathStep(_ json: AgentJSON) -> Result<(ModelerSweep, Int?), AgentToolError> {
        func fail(_ words: String) -> Result<(ModelerSweep, Int?), AgentToolError> { .failure(AgentToolError("followPath: \(words)")) }
        guard let o = json.objectValue else { return fail("it is an object: {\"profile\": [...], \"path\": [...]}.") }
        func numbers(_ raw: AgentJSON?, _ n: Int) -> [Double]? {
            guard let xs = raw?.arrayValue?.compactMap(\.doubleValue), xs.count == n, xs.allSatisfy(\.isFinite) else { return nil }
            return xs
        }
        func xy(_ raw: AgentJSON?) -> ModelerXY? { numbers(raw, 2).map { ModelerXY($0[0], $0[1]) } }
        func xyz(_ raw: AgentJSON?) -> Vec3? { numbers(raw, 3).map { Vec3($0[0], $0[1], $0[2]) } }
        // A loop of the profile: a circle, or a start point then runs.
        func loop(_ raw: AgentJSON?) -> ModelerProfileLoop? {
            if let c = raw?.objectValue?["circle"]?.objectValue {
                guard let r = c["radius"]?.doubleValue, r > 0, r.isFinite else { return nil }
                let centre = xy(c["center"] ?? c["centre"]) ?? ModelerXY(0, 0)
                return .circle(centre: centre, radius: r)
            }
            guard let items = raw?.arrayValue, items.count >= 2, let start = xy(items.first) else { return nil }
            var segs: [ModelerProfileSegment] = []
            for item in items.dropFirst() {
                if let p = xy(item) {
                    segs.append(.line(to: p))
                } else if let c = item.objectValue?["curve"]?.arrayValue, c.count == 3,
                          let a = xy(c[0]), let b = xy(c[1]), let to = xy(c[2]) {
                    segs.append(.curve(a, b, to: to))
                } else if let c = item.objectValue?["arc"]?.arrayValue, c.count == 2, let through = xy(c[0]), let to = xy(c[1]) {
                    segs.append(.arc(through: through, to: to))
                } else {
                    return nil
                }
            }
            return ModelerProfileLoop(start: start, segments: segs)
        }
        let loopWords = "a list: a start [across, up], then [x, y] for a straight run, {\"curve\": [handle, handle, end]} or {\"arc\": [through, end]}; or {\"circle\": {\"radius\": r, \"center\": [x, y]}}"
        guard let outline = loop(o["profile"]) else { return fail("profile is \(loopWords).") }
        var holes: [ModelerProfileLoop] = []
        for raw in o["holes"]?.arrayValue ?? [] {
            guard let h = loop(raw) else { return fail("each hole is \(loopWords).") }
            holes.append(h)
        }
        var path: ModelerSweepPath
        switch pathValue(o["path"]) {
        case .success(let p): path = p
        case .failure(let words): return fail(words.message)
        }
        path.closed = o["closed"]?.boolValue ?? false
        var hold = ModelerSweepHold.follow
        if let word = o["hold"]?.stringValue?.lowercased() {
            guard let h = ModelerSweepHold(rawValue: word) else { return fail("hold is follow (turns with the path) or level (stays upright).") }
            hold = h
        }
        let reshape = o["reshape"]?.intValue
        return .success((ModelerSweep(profile: ModelerProfile(outline: outline, holes: holes), path: path, hold: hold,
                                      capped: !(o["open"]?.boolValue ?? false)), reshape))
    }

    /// A path: a list (a start, then straight runs, curves, arcs and
    /// helices) or a whole spiral {"helix": {...}}.
    static func pathValue(_ raw: AgentJSON?, closed: Bool = false) -> Result<ModelerSweepPath, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerSweepPath, AgentToolError> { .failure(AgentToolError(words)) }
        func numbers(_ raw: AgentJSON?, _ n: Int) -> [Double]? {
            guard let xs = raw?.arrayValue?.compactMap(\.doubleValue), xs.count == n, xs.allSatisfy(\.isFinite) else { return nil }
            return xs
        }
        func xyz(_ raw: AgentJSON?) -> Vec3? { numbers(raw, 3).map { Vec3($0[0], $0[1], $0[2]) } }
        var path: ModelerSweepPath
        func helix(_ h: [String: AgentJSON]) -> (centre: Vec3, axis: Vec3, turns: Double, rise: Double, left: Bool)? {
            guard let c = xyz(h["center"] ?? h["centre"]), let turns = h["turns"]?.doubleValue, turns > 0, turns <= 200,
                  let rise = h["rise"]?.doubleValue, rise.isFinite else { return nil }
            let axis = xyz(h["axis"]) ?? Vec3(0, 1, 0)
            guard axis.length > 1e-9 else { return nil }
            return (c, axis, turns, rise, h["left"]?.boolValue ?? false)
        }
        let helixWords = "{\"helix\": {\"center\": [x, y, z], \"radius\": r, \"rise\": metres (negative goes down), \"turns\": n, \"left\": true for left handed}}"
        if let h = raw?.objectValue?["helix"]?.objectValue {
            guard let spec = helix(h), let r = h["radius"]?.doubleValue, r > 0, r.isFinite else {
                return fail("a spiral path is \(helixWords).")
            }
            let up = spec.axis.normalized
            let out = up.anyPerpendicular
            let start = spec.centre + (abs(up.y) > 0.999 ? Vec3(r, 0, 0) : out * r)
            path = ModelerSweepPath(start: start, segments: [.helix(centre: spec.centre, axis: up, turns: spec.turns, rise: spec.rise, leftHanded: spec.left)])
        } else {
            guard let items = raw?.arrayValue, items.count >= 2, let start = xyz(items.first) else {
                return fail("path is a list: a start [x, y, z] (a point of the profile's place), then [x, y, z] for a straight run, {\"curve\": [handle, handle, end]}, {\"arc\": [through, end]} or {\"helix\": {\"center\", \"turns\", \"rise\", \"axis\", \"left\"}} round an axis from where the path is; or \(helixWords).")
            }
            var segs: [ModelerPathSegment] = []
            for item in items.dropFirst() {
                if let p = xyz(item) {
                    segs.append(.line(to: p))
                } else if let c = item.objectValue?["curve"]?.arrayValue, c.count == 3,
                          let a = xyz(c[0]), let b = xyz(c[1]), let to = xyz(c[2]) {
                    segs.append(.curve(a, b, to: to))
                } else if let c = item.objectValue?["arc"]?.arrayValue, c.count == 2, let through = xyz(c[0]), let to = xyz(c[1]) {
                    segs.append(.arc(through: through, to: to))
                } else if let c = item.objectValue?["through"]?.arrayValue {
                    let through = c.compactMap(xyz)
                    guard through.count == c.count, !through.isEmpty else { return fail("{\"through\": [[x, y, z], ...]} is the points one smooth curve runs through.") }
                    let from = ModelerSweepPath.end(of: start, segs) ?? start
                    // The whole of a closed curve runs smoothly past its start.
                    segs += ModelerSweepPath.smooth(from: from, through: through, closed: closed && items.count == 2)
                } else if let h = item.objectValue?["helix"]?.objectValue, let spec = helix(h) {
                    segs.append(.helix(centre: spec.centre, axis: spec.axis, turns: spec.turns, rise: spec.rise, leftHanded: spec.left))
                } else {
                    return fail("each later point of the path is [x, y, z], {\"curve\": [handle, handle, end]}, {\"through\": [points]} (one smooth curve), {\"arc\": [through, end]} or {\"helix\": {...}}.")
                }
            }
            path = ModelerSweepPath(start: start, segments: segs)
        }
        return .success(path)
    }

    /// {"followPath": {"profile": a face's id or "last", "path": a drawn
    /// path's id or {"loop": a face's id}, "hold", "open"}}: a face drawn in
    /// the body swept along a path.
    static func followFaceStep(_ o: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError("followPath: \(words)")) }
        let face: ModelerFaceChoice
        if let id = o["profile"]?.intValue {
            face = .id(id)
        } else if o["profile"]?.stringValue?.lowercased() == "last" {
            face = .last
        } else {
            return fail("profile is a flat face's id (or last), or a profile's points.")
        }
        let along: ModelerPathChoice
        if let id = o["path"]?.intValue {
            along = .path(id)
        } else if let id = o["path"]?.objectValue?["loop"]?.intValue {
            along = .loop(id)
        } else {
            switch pathValue(o["path"]) {
            case .success(var p):
                p.closed = o["closed"]?.boolValue ?? false
                along = .given(p)
            case .failure(let words):
                return fail("path is a drawn path's id, {\"loop\": a face's id} for its outline, or \(words.message)")
            }
        }
        var hold = ModelerSweepHold.follow
        if let word = o["hold"]?.stringValue?.lowercased() {
            guard let h = ModelerSweepHold(rawValue: word) else { return fail("hold is follow (turns with the path) or level (stays upright).") }
            hold = h
        }
        var into = ModelerBlendInto.found
        switch o["into"] {
        case nil: break
        case .some(let v) where v.stringValue?.lowercased() == "none": into = .none
        case .some(let v) where v.stringValue?.lowercased() == "found": into = .found
        case .some(let v):
            if let id = v.intValue {
                into = .faces([id])
            } else if let ids = v.arrayValue?.compactMap(\.intValue), !ids.isEmpty, ids.count == v.arrayValue?.count {
                into = .faces(ids)
            } else {
                return fail("into is found (every lone shape the path ends on or passes through, the default), none, or face and shape ids.")
            }
        }
        var ease = ModelerBlendEase.even
        var curve: EasingCurve?
        if let raw = o["ease"] {
            switch Self.blendTiming(raw) {
            case .success(let timing):
                if let e = timing.ease { ease = e }
                curve = timing.curve
            case .failure(let error): return fail(error.message)
            }
        }
        return .success(.followFace(face, along: along, hold: hold, capped: !(o["open"]?.boolValue ?? false), into: into,
                                    ease: ease, curve: curve))
    }

    static func blendEase(_ word: String) -> ModelerBlendEase? {
        let key = word.lowercased().filter { $0.isLetter }
        return ModelerBlendEase.allCases.first { $0.rawValue.lowercased() == key }
    }

    struct BlendTiming {
        var ease: ModelerBlendEase?
        var curve: EasingCurve?
    }

    /// A blend's `ease`: a named one, or a drawn curve as the four numbers
    /// of `cubic-bezier(x1, y1, x2, y2)`, its handles' runs along the path
    /// (x) from 0 to 1.
    static func blendTiming(_ raw: AgentJSON) -> Result<BlendTiming, AgentToolError> {
        let words = "ease is even, easeIn, easeOut, easeInOut, or a drawn curve [x1, y1, x2, y2] as in cubic-bezier, x1 and x2 from 0 to 1."
        if let word = raw.stringValue {
            guard let e = blendEase(word) else { return .failure(AgentToolError(words)) }
            return .success(BlendTiming(ease: e))
        }
        guard let list = raw.arrayValue, list.count == 4 else { return .failure(AgentToolError(words)) }
        let n = list.compactMap(\.doubleValue)
        guard n.count == 4, n.allSatisfy(\.isFinite), (0...1).contains(n[0]), (0...1).contains(n[2]) else {
            return .failure(AgentToolError(words))
        }
        return .success(BlendTiming(curve: .custom(x1: n[0], y1: n[1], x2: n[2], y2: n[3])))
    }

    /// {"blend": a sweep's id, "ease", "turn": a number or one per shape}:
    /// a blended sweep's change reset.
    static func blendStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError("blend: \(words)")) }
        guard let id = step["blend"]?.intValue else { return fail("blend is a blended sweep's id from the answer's sweeps.") }
        var ease: ModelerBlendEase?
        var curve: EasingCurve?
        if let raw = step["ease"] {
            switch blendTiming(raw) {
            case .success(let timing):
                ease = timing.ease
                curve = timing.curve
            case .failure(let error): return .failure(AgentToolError("blend: \(error.message)"))
            }
        }
        var turns: [Double]?
        if let raw = step["turn"] {
            if let t = raw.doubleValue, t.isFinite {
                turns = [t]
            } else if let ts = raw.arrayValue?.compactMap(\.doubleValue), ts.count == raw.arrayValue?.count, ts.allSatisfy(\.isFinite) {
                turns = ts
            } else {
                return fail("turn is a fraction of the way round each shape's outline (0.25 a quarter), or a list, one per shape after the start.")
            }
        }
        guard ease != nil || curve != nil || turns != nil else { return fail("say ease, turn or both.") }
        return .success(.blendSweep(id, ease: ease, turns: turns, curve: curve))
    }

    /// {"move" | "rotate" | "scale": face or [faces], ...}: what moves, the
    /// motion, and any copies.
    private static func transformStep(_ kind: String, _ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        func vector(_ key: String) -> Vec3?? {
            guard let raw = step[key] else { return .some(nil) }
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return .some(Vec3(xs[0], xs[1], xs[2]))
        }
        func ids(_ key: String) -> [Int]? {
            guard let raw = step[key] else { return [] }
            if let n = raw.intValue { return [n] }
            guard let list = raw.arrayValue else { return nil }
            let out = list.compactMap(\.intValue)
            return out.count == list.count ? out : nil
        }
        // What moves: faces by id (or last), edges and corners by id.
        var chosen: [ModelerFaceChoice] = []
        if let word = step[kind]?.stringValue?.lowercased(), word == "last" {
            chosen = [.last]
        } else if let word = step[kind]?.stringValue, let n = Int(word) {
            chosen = [.id(n)]
        } else if let list = ids(kind) {
            chosen = list.map { .id($0) }
        } else {
            return fail("\(kind) is a face's id, a list of them, or last.")
        }
        guard let edges = ids("edges"), let corners = ids("corners") else { return fail("edges and corners are lists of ids.") }
        let motion: ModelerMotion
        switch kind {
        case "move":
            guard let by = vector("by"), let by else { return fail("a move needs by: [x, y, z] in metres.") }
            motion = .move(by)
        case "rotate":
            guard let c = vector(step["center"] == nil ? "centre" : "center"), let c else {
                return fail("a rotate needs a center, [x, y, z], on the line it turns round.")
            }
            guard let axis = vector("axis") else { return fail("axis is [x, y, z].") }
            guard let angle = step["angle"]?.doubleValue, angle.isFinite, angle != 0 else {
                return fail("a rotate needs an angle in degrees other than 0, anticlockwise seen from the axis's tip.")
            }
            let a = axis ?? Vec3(0, 1, 0)
            guard a.length > 1e-9 else { return fail("axis cannot be [0, 0, 0].") }
            motion = .rotate(centre: c, axis: a, degrees: angle)
        default:
            guard let c = vector(step["center"] == nil ? "centre" : "center"), let c else {
                return fail("a scale needs a center, [x, y, z], that stays put.")
            }
            let factors: Vec3
            if let k = step["factor"]?.doubleValue {
                factors = Vec3(k, k, k)
            } else if let f = vector("factor"), let f {
                factors = f
            } else {
                return fail("a scale needs a factor: a number, or [x, y, z].")
            }
            guard factors.x > 0, factors.y > 0, factors.z > 0 else { return fail("every factor is above 0.") }
            motion = .scale(centre: c, factors: factors)
        }
        var shares: [Double] = []
        if let n = step["copies"]?.intValue {
            guard n >= 1, n <= 500 else { return fail("copies is 1 to 500.") }
            shares = (1...n).map(Double.init)
        } else if let n = step["between"]?.intValue {
            guard n >= 1, n <= 500 else { return fail("between is 1 to 500.") }
            shares = (1...n).map { Double($0) / Double(n) }
        }
        if kind == "scale", !shares.isEmpty { return fail("scale makes no copies; move or rotate does.") }
        if step["whole"]?.boolValue == true {
            guard chosen.count == 1, let face = chosen.first else { return fail("whole takes one face of the solid.") }
            return .success(.transformSolid(face, motion, copies: shares))
        }
        if chosen.contains(.last) {
            return fail("last works with whole: true; otherwise name the faces by id.")
        }
        let picks = chosen.compactMap { c -> ModelerPick? in if case .id(let n) = c { .face(n) } else { nil } }
            + edges.map { .edge($0) } + corners.map { .vertex($0) }
        return .success(.transform(picks, motion, copies: shares))
    }
}
