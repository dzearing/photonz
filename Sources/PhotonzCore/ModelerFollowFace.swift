import Foundation

// MARK: - Follow Path from what is drawn
//
// The hand's way to a sweep (`ModelerSweep.swift`): the profile is a flat face
// drawn in the model, and the path is a path drawn on its own (the Path and
// Helix tools keep it on the body, `ModelerBody.paths`) or a face's outline
// (a moulding round a room's floor, a rim round a table top).
//
// * The face becomes the profile where it stands: its corners are read in
//   the frame the sweep starts with, so the sweep's first cross-section is
//   the face exactly. A face not square to the path's start (drawn lying
//   along it, or at a slant) is stood square there, turned about where it
//   meets the path, keeping its shape: SketchUp's Follow Me makes a person
//   place it square by hand and tilts the sweep when they miss.
// * Its arcs stay true arcs and its holes stay holes.
// * A face's outline as the path starts where the profile touches it, split
//   there on the true line or arc, and closes back with no seam.
// * An end can be a line or a curve drawn on its own (`isLineEnd`), met by
//   the path anywhere along it: a line to a shape is a closed wedge, the
//   line its sharp edge; lines at both ends are an open panel (the user,
//   2026-12-15). A line is carried as an outline out along it and back, with
//   no area (`ModelerBlendMatch.mirrored`). Tests: `ModelerBlendEdgeTests`.
// * The lone face and the drawn path are taken in by the sweep, as Follow Me
//   takes in its face; a face of a closed solid stays, and the sweep starts
//   from it. All of it is one step: refused, nothing changes.

/// Where a face is carried: a path drawn on its own, a face's outline, or a
/// path given in full (an agent's).
public enum ModelerPathChoice: Hashable, Sendable {
    case path(Int)
    case loop(Int)
    case given(ModelerSweepPath)
}

/// What Follow Path made: the sweep, whether the face had to be stood
/// square to the path first, and how many other shapes it blends into.
/// When the shapes and the path all lie in one plane it made no sweep but
/// one flat shape joining them (`ModelerFlatJoin.swift`): `joined`, and
/// `sweep` is that shape's id among the body's paths.
public struct ModelerFollowMade: Hashable, Sendable {
    public var sweep: Int
    public var stoodSquare: Bool
    public var blended: Int = 0
    public var joined: Bool = false
}

/// A Follow Path that would be refused: the path runs along the shape at
/// `end`, meeting it at `at`.
public struct ModelerFollowRefusal: Hashable, Sendable {
    public var end: ModelerPathEnd
    public var at: Vec3
}

/// Which other shapes a Follow Path blends into (`ModelerBlend.swift`).
public enum ModelerBlendInto: Hashable, Sendable {
    /// Every lone flat face or shape the path ends on or passes through.
    case found
    /// None: the profile is carried unchanged.
    case none
    /// These faces or shapes, each where the path meets it.
    case faces([Int])
}

extension ModelerBody {

    /// A face turned further than this from square to the path is stood
    /// square (radians).
    static let squareTolerance = 0.1 * Double.pi / 180

    /// Sweeps a flat face along a path into a solid, one step: the face and
    /// a drawn path it used are taken in (a face of a closed solid stays).
    /// Refused (and nothing changes) when the sweep would not be sound.
    /// A drawn path that ends on another lone shape (a square, a path to a
    /// circle) blends into it: the solid turns from the face into each shape
    /// the path meets, and those shapes are taken in too.
    @discardableResult
    public mutating func followPath(face faceID: Int, along choice: ModelerPathChoice, hold: ModelerSweepHold,
                                    capped: Bool = true, into: ModelerBlendInto = .found,
                                    ease: ModelerBlendEase = .even, curve: EasingCurve? = nil) throws -> ModelerFollowMade {
        let shape = isShape(faceID)
        let line = isLineEnd(faceID)
        if !shape, !line {
            guard let face = faces[faceID] else { throw ModelerError.noSuchFace }
            guard case .plane = face.surface else { throw ModelerError.notAFlatFace }
        }
        let (path, stops) = try blendPlan(face: faceID, along: choice, into: into)
        let profile: ModelerProfile
        let stood: Bool
        var sections: [ModelerBlendSection] = []
        var startFacing: ModelerBlendFacing?
        // Lines at every end make an open panel, not a solid.
        let sheet = line && !stops.isEmpty && stops.allSatisfy { isLineEnd($0.id) }
        if stops.isEmpty {
            if line { throw Self.lineAlone }
            (profile, stood) = try self.profile(of: faceID, toFollow: path, hold: hold)
        } else {
            // The shapes (or lines) and the path all in one plane: one flat
            // face joining them.
            if let plane = flatJoinPlane(face: faceID, path: path, stops: stops, hold: hold), let end = stops.first {
                return try joinFlat(face: faceID, end: end.id, along: choice, path: path, in: plane)
            }
            // A blend keeps every shape where and how it was drawn; a path
            // running along one is refused rather than the shape turned.
            // Only one end flat to the path is refused.
            if let refused = refusal(face: faceID, path: path, stops: stops, hold: hold) {
                throw ModelerError.pathAlongFace(refused.end)
            }
            guard let start = ModelerSweep.startFrame(of: path, hold: hold) else { throw ModelerError.tooFewCorners }
            let kept = try self.profile(of: faceID, keeping: start)
            (profile, startFacing, stood) = (kept.0, kept.1, false)
            for stop in stops {
                guard let frame = ModelerSweep.frame(of: path, hold: hold, at: stop.at) else { throw ModelerError.tooFewCorners }
                let (p, facing) = try self.profile(of: stop.id, keeping: frame)
                sections.append(ModelerBlendSection(profile: p, at: stop.at, facing: facing))
            }
        }
        let saved = self
        do {
            if case .path(let id) = choice { try removePath(id) }
            for id in [faceID] + stops.map(\.id) {
                if isShape(id) || isLineEnd(id) {
                    try removePath(id)
                } else if standsAlone(id) {
                    removeFace(id)
                }
            }
            let blend = sections.isEmpty ? nil : ModelerBlend(sections: sections, ease: ease, startFacing: startFacing, curve: curve)
            let id = try addSweep(ModelerSweep(profile: profile, path: path, hold: hold, capped: capped && !sheet, blend: blend))
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return ModelerFollowMade(sweep: id, stoodSquare: stood, blended: sections.count)
        } catch {
            self = saved
            throw error
        }
    }

    /// The path a Follow Path would take, walked from the profile, and the
    /// shapes it would blend into, each where the path meets it. A path
    /// drawn from the other shape to this one is walked the other way.
    public func blendPlan(face faceID: Int, along choice: ModelerPathChoice,
                          into: ModelerBlendInto = .found) throws -> (path: ModelerSweepPath, stops: [(id: Int, at: Double)]) {
        var path = try resolvedPath(choice, for: faceID)
        var stops: [(id: Int, at: Double)] = []
        guard !path.closed else { return (path, []) }
        switch into {
        case .none: break
        case .found:
            let pathID: Int? = if case .path(let id) = choice { id } else { nil }
            var found = blendStops(along: path, excluding: [faceID] + (pathID.map { [$0] } ?? []))
            if let me = touch(faceID, along: path), me > 1 - 1e-6, let reversed = path.reversed(),
               found.contains(where: { $0.at < 1e-6 }) {
                path = reversed
                found = blendStops(along: path, excluding: [faceID] + (pathID.map { [$0] } ?? []))
            }
            stops = found.filter { $0.at > 1e-6 }
        case .faces(let ids):
            for id in ids where id != faceID {
                guard let at = touch(id, along: path), at > 1e-6 else {
                    throw ModelerError.wouldBreak("the path does not reach a shape it should blend into")
                }
                stops.append((id, at))
            }
            stops.sort { $0.at < $1.at }
        }
        return (path, stops)
    }

    /// Why Follow Path would refuse to blend `faceID` along `choice`: the
    /// shape the path runs along (start, end or one in the middle) and
    /// where it meets it. Nil when it would not refuse for that reason (or
    /// would carry the face alone, unblended). Checked live while the path
    /// is under the pointer.
    public func followRefusal(face faceID: Int, along choice: ModelerPathChoice, hold: ModelerSweepHold,
                              into: ModelerBlendInto = .found) -> (end: ModelerPathEnd, at: Vec3)? {
        guard let (path, stops) = try? blendPlan(face: faceID, along: choice, into: into), !stops.isEmpty,
              flatJoinPlane(face: faceID, path: path, stops: stops, hold: hold) == nil else { return nil }
        return refusal(face: faceID, path: path, stops: stops, hold: hold)
    }

    /// The flat case of Follow Path, one step: the two shapes and a drawn
    /// path become one flat shape joining them (`flatJoin`).
    mutating func joinFlat(face faceID: Int, end endID: Int, along choice: ModelerPathChoice,
                           path: ModelerSweepPath, in plane: ModelerPlane) throws -> ModelerFollowMade {
        let joined = try flatJoin(face: faceID, end: endID, path: path, in: plane)
        let saved = self
        do {
            if case .path(let id) = choice { try removePath(id) }
            for id in [faceID, endID] {
                if isShape(id) || isLineEnd(id) { try removePath(id) } else { removeFace(id) }
            }
            let id = try addPath(joined)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return ModelerFollowMade(sweep: id, stoodSquare: false, joined: true)
        } catch {
            self = saved
            throw error
        }
    }

    func refusal(face faceID: Int, path: ModelerSweepPath, stops: [(id: Int, at: Double)],
                 hold: ModelerSweepHold) -> (end: ModelerPathEnd, at: Vec3)? {
        func along(_ t: Double) -> (Vec3, Vec3)? {
            if t <= 0 { return ModelerSweep.startFrame(of: path, hold: hold).map { ($0.origin, $0.along) } }
            return ModelerSweep.frame(of: path, hold: hold, at: t).map { ($0.origin, $0.along) }
        }
        let all = [(id: faceID, at: 0.0)] + stops
        for stop in all {
            guard let (point, d) = along(stop.at), let plane = endPlane(of: stop.id, along: d) else { continue }
            if ModelerBlend.meeting(d, plane.normal) < ModelerBlend.shallowestMeeting {
                let end: ModelerPathEnd = stop.at <= 0 ? .start : (stop.at >= 1 - 1e-6 ? .end : .middle)
                let place = stop.at >= 1 - 1e-6 ? (ModelerSweepPath.end(of: path.start, path.segments) ?? point) : point
                return (end, place)
            }
        }
        return nil
    }

    /// The plain sentence a refused blend says, for an agent.
    public static func alongFaceSentence(_ end: ModelerPathEnd) -> String {
        let which = switch end {
        case .start: "the shape at its start"
        case .end: "the shape at its end"
        case .middle: "a shape it passes through"
        }
        return "the path runs along \(which), within 5 degrees of lying flat in its face, and each shape is kept as it was drawn; draw the path so it leaves that face (out of its plane), not along it."
    }

    /// The plane a flat face or shape lies in.
    func flatPlane(of id: Int) -> ModelerPlane? {
        if let shape = paths?[id], let flat = shape.flatPlane() { return flat }
        if let face = faces[id], case .plane(let p) = face.surface { return p }
        return nil
    }

    /// Whether `id` is a line or a curve drawn on its own (an open drawn
    /// path, no spiral in it): Follow Path takes it as an end, a wedge's
    /// sharp edge or a panel's side.
    public func isLineEnd(_ id: Int) -> Bool {
        guard let p = paths?[id], !p.closed, !p.segments.isEmpty else { return false }
        return !p.segments.contains { if case .helix = $0 { true } else { false } }
    }

    /// Refused: a line with nothing to blend into.
    static let lineAlone = ModelerError.wouldBreak("a line or a curve sweeps only into a shape or another line where the path ends; draw the path on to one")

    /// A line end's run of points, and whether it is straight (its points
    /// all on the line through its ends) or bends in one plane (that
    /// plane). Nil when it is not a line end, or bends out of any one plane.
    func lineShape(_ id: Int) -> (points: [Vec3], plane: ModelerPlane?)? {
        guard isLineEnd(id), let p = paths?[id] else { return nil }
        let pts = p.joints(detail: .standard).points
        guard let first = pts.first, let last = pts.last, pts.count >= 2 else { return nil }
        let size = max(Self.size(of: pts), 1e-9)
        let chord = last - first
        if chord.length > 1e-9 * size {
            let e = chord.normalized
            if pts.allSatisfy({ (($0 - first) - e * ($0 - first).dot(e)).length <= 1e-7 * size }) { return (pts, nil) }
        }
        // Its bend's plane (Newell's normal of the run closed on its chord).
        var n = Vec3.zero
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            n = n + Vec3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        guard n.length > 1e-12 * size * size else { return (pts, nil) }
        let plane = ModelerPlane(origin: first, normal: n.normalized)
        guard pts.allSatisfy({ abs(plane.distance(to: $0)) <= 1e-7 * size }) else { return nil }
        return (pts, plane)
    }

    /// The plane an end's cross-section lies in where the path meets it
    /// running `d`: a face's or shape's own plane; a curve's own plane; for
    /// a straight line, the plane through it squarest to the path (lying
    /// along the path only when the path runs along the line).
    func endPlane(of id: Int, along d: Vec3) -> ModelerPlane? {
        if let flat = flatPlane(of: id) { return flat }
        guard let (pts, own) = lineShape(id), let first = pts.first, let last = pts.last else { return nil }
        if let own { return own }
        let e = (last - first).normalized
        let n = d - e * d.dot(e)
        guard n.length > 1e-9 else { return ModelerPlane(origin: first, normal: e.anyPerpendicular) }
        return ModelerPlane(origin: first, normal: n.normalized)
    }

    /// A face (or shape) as a blend's profile kept where it was drawn: read
    /// on the axes of `frame` (where on the path it stands) tilted onto its
    /// plane, about the point there, and those axes as its facing.
    public func profile(of faceID: Int, keeping frame: (origin: Vec3, along: Vec3, up: Vec3, across: Vec3)) throws
        -> (ModelerProfile, ModelerBlendFacing) {
        guard let plane = endPlane(of: faceID, along: frame.along) else { throw ModelerError.notAFlatFace }
        let rawLoops: [(start: Vec3, segments: [ModelerPathSegment])]
        if let shape = paths?[faceID], shape.flatPlane() != nil {
            rawLoops = [(shape.start, shape.segments)]
        } else if isLineEnd(faceID), let line = paths?[faceID], let back = line.reversed() {
            // A line or a curve: out along it and back, an outline with no area.
            rawLoops = [(line.start, line.segments + back.segments)]
        } else {
            guard let face = faces[faceID] else { throw ModelerError.notAFlatFace }
            rawLoops = seenSegments(of: faceID, face)
        }
        let n = plane.normal
        let side = n.anyPerpendicular
        let tilt = ModelerBlend.tilt(along: frame.along, across: frame.across, up: frame.up,
                                     to: ModelerBlendFacing(across: side, up: n.cross(side)))
        let origin = plane.project(frame.origin)
        func flat(_ q: Vec3) -> ModelerXY {
            let rel = q - origin
            return ModelerXY(rel.dot(tilt.across), rel.dot(tilt.up))
        }
        let loops: [ModelerProfileLoop] = rawLoops.map { (start, segs) in
            ModelerProfileLoop(start: flat(start), segments: segs.compactMap {
                switch $0 {
                case .line(let to): return .line(to: flat(to))
                case .arc(let through, let to): return .arc(through: flat(through), to: flat(to))
                case .curve(let a, let b, let to): return .curve(flat(a), flat(b), to: flat(to))
                case .helix: return nil
                }
            })
        }
        guard let outline = loops.first else { throw ModelerError.tooFewCorners }
        return (ModelerProfile(outline: outline, holes: Array(loops.dropFirst())),
                ModelerBlendFacing(across: tilt.across, up: tilt.up))
    }

    /// The lone flat faces and shapes `path` meets (ends on, or passes
    /// through), with how far along it meets each, in order.
    /// A line or a curve counts only where the path starts or ends on it,
    /// and not when the path carries straight on along it.
    public func blendStops(along path: ModelerSweepPath, excluding: [Int]) -> [(id: Int, at: Double)] {
        var ids = (paths ?? [:]).keys.filter { isShape($0) || isLineEnd($0) }
        ids += faces.keys.filter { id in
            guard case .plane? = faces[id]?.surface else { return false }
            let uses = edgeUses()
            return faces[id]?.loops.allSatisfy { $0.allSatisfy { (uses[$0.edge] ?? []).count < 2 } } ?? false
        }
        return ids.filter { !excluding.contains($0) }.compactMap { id -> (id: Int, at: Double)? in
            guard let at = touch(id, along: path) else { return nil }
            if isLineEnd(id) {
                guard at < 1e-6 || at > 1 - 1e-6, !runsAlong(id, path: path, atEnd: at > 0.5) else { return nil }
            }
            return (id, at)
        }.sorted { $0.at < $1.at }
    }

    /// Whether `path` runs along the line end `id` (within 5 degrees of it)
    /// where it starts, or ends, on it.
    func runsAlong(_ id: Int, path: ModelerSweepPath, atEnd: Bool) -> Bool {
        guard let (pts, _) = lineShape(id) else { return false }
        let frame = atEnd ? ModelerSweep.frame(of: path, hold: .follow, at: 1) : ModelerSweep.startFrame(of: path, hold: .follow)
        guard let frame, pts.count >= 2 else { return false }
        // The line's way where the path meets it.
        var best: (d: Double, dir: Vec3)?
        for i in 0..<(pts.count - 1) {
            let gap = Self.distance(from: frame.origin, toSegment: pts[i], pts[i + 1])
            if gap < (best?.d ?? .infinity) { best = (gap, (pts[i + 1] - pts[i]).normalized) }
        }
        guard let dir = best?.dir else { return false }
        let angle = ModelerCurveSampler.angle(dir, frame.along)
        return min(angle, .pi - angle) < ModelerBlend.shallowestMeeting
    }

    /// How far along `path` (0 to 1) it first meets the flat face or shape
    /// `id`, on it or inside its outline; the end wins when the path ends on
    /// it. Nil when it never does.
    func touch(_ id: Int, along path: ModelerSweepPath) -> Double? {
        if let (run, _) = lineShape(id) {
            // A line or a curve: where the path's joints pass on it.
            let near = ModelerDetail.standard.chord * 2 + 1e-9 * max(1, Self.size(of: run))
            func meets(_ p: Vec3) -> Bool {
                (0..<(run.count - 1)).contains { Self.distance(from: p, toSegment: run[$0], run[$0 + 1]) <= near }
            }
            let C = path.joints(detail: .standard).points
            guard C.count >= 2 else { return nil }
            var along = [0.0]
            for i in 1..<C.count { along.append(along[i - 1] + (C[i] - C[i - 1]).length) }
            guard let total = along.last, total > 0 else { return nil }
            if let last = C.last, meets(last) { return 1 }
            return C.indices.first { meets(C[$0]) }.map { along[$0] / total }
        }
        let plane: ModelerPlane
        let outline: [Vec3]
        if let shape = paths?[id], let flat = shape.flatPlane() {
            plane = flat
            outline = shape.joints(detail: .standard).points
        } else if let face = faces[id], case .plane(let p) = face.surface, let loop = face.loops.first {
            plane = p
            outline = polygon(of: loop, detail: .standard)
        } else {
            return nil
        }
        let flat = outline.map(plane.local)
        let extent = ModelerTriangulate.extent(flat)
        // A path snapped to a true circle lands up to a chord outside its
        // drawn polygon.
        let near = ModelerDetail.standard.chord * 2 + 1e-9 * max(1, extent)
        func meets(_ p: Vec3) -> Bool {
            guard abs(plane.distance(to: p)) <= near else { return false }
            let q = plane.local(p)
            if ModelerTriangulate.contains(flat, q, strictly: false) { return true }
            for i in flat.indices {
                let a = flat[i], b = flat[(i + 1) % flat.count]
                let d = Self.distance(from: Vec3(q.0, q.1, 0), toSegment: Vec3(a.0, a.1, 0), Vec3(b.0, b.1, 0))
                if d <= near { return true }
            }
            return false
        }
        let C = path.joints(detail: .standard).points
        guard C.count >= 2 else { return nil }
        var along = [0.0]
        for i in 1..<C.count { along.append(along[i - 1] + (C[i] - C[i - 1]).length) }
        let total = along[C.count - 1]
        guard total > 0 else { return nil }
        if let last = C.last, meets(last) { return 1 }
        for i in C.indices {
            if meets(C[i]) { return along[i] / total }
            // Passing through the shape's plane between two joints.
            if i + 1 < C.count {
                let da = plane.distance(to: C[i]), db = plane.distance(to: C[i + 1])
                if (da > near && db < -near) || (da < -near && db > near) {
                    let t = da / (da - db)
                    if meets(C[i] + (C[i + 1] - C[i]) * t) { return (along[i] + (along[i + 1] - along[i]) * t) / total }
                }
            }
        }
        return nil
    }

    /// The path a choice names, for the face `faceID` to follow.
    public func resolvedPath(_ choice: ModelerPathChoice, for faceID: Int) throws -> ModelerSweepPath {
        switch choice {
        case .path(let id):
            guard id != faceID else { throw ModelerError.wouldBreak("a shape cannot follow itself") }
            guard let p = paths?[id] else { throw ModelerError.noSuchEdge }
            return p
        case .loop(let id):
            guard id != faceID else { throw ModelerError.wouldBreak("a face cannot follow its own outline") }
            return try loopPath(of: id, near: faceID)
        case .given(let p):
            return p
        }
    }

    /// A face as a sweep's profile for `path`: its loops read in the frame
    /// the sweep starts with (`ModelerSweep.mesh`), stood square to the
    /// path's start first when it is not. True when it was stood square.
    public func profile(of faceID: Int, toFollow path: ModelerSweepPath, hold: ModelerSweepHold) throws -> (ModelerProfile, Bool) {
        guard let frame = ModelerSweep.startFrame(of: path, hold: hold) else { throw ModelerError.tooFewCorners }
        return try profile(of: faceID, in: frame)
    }

    /// A face (or shape) as a profile read in `frame` (where on a path it
    /// stands, and the path's frame there), stood square to the path first
    /// when it is not. True when it was stood square.
    public func profile(of faceID: Int, in frame: (origin: Vec3, along: Vec3, up: Vec3, across: Vec3)) throws -> (ModelerProfile, Bool) {
        let plane: ModelerPlane
        let rawLoops: [(start: Vec3, segments: [ModelerPathSegment])]
        if let shape = paths?[faceID], let flat = shape.flatPlane() {
            plane = flat
            rawLoops = [(shape.start, shape.segments)]
        } else {
            guard let face = faces[faceID], case .plane(let p) = face.surface else { throw ModelerError.notAFlatFace }
            plane = p
            rawLoops = seenSegments(of: faceID, face)
        }
        let d0 = frame.along, up = frame.up, across = frame.across, origin = frame.origin
        // Stand it square: the smallest turn taking its normal along the
        // path. Which way a face looks is only which way round it was drawn,
        // so of the two turns that stand it (one per side it looks to) the
        // one that lifts it is taken: a profile drawn lying on the ground
        // stands up from it, whichever way round the Pen went.
        let pivot = plane.project(origin)
        func turn(_ n: Vec3) -> (axis: Vec3, angle: Double) {
            let target = n.dot(d0) >= 0 ? d0 : -d0
            let axis = n.cross(target)
            return (axis, atan2(axis.length, n.dot(target)))
        }
        let corners = rawLoops.flatMap { loop in
            [loop.start] + loop.segments.compactMap { seg -> Vec3? in
                switch seg {
                case .line(let to), .curve(_, _, let to), .arc(_, let to): to
                case .helix: nil
                }
            }
        }
        func rise(_ t: (axis: Vec3, angle: Double)) -> Double {
            guard t.axis.length > 1e-12 else { return 0 }
            let up = Vec3(0, 1, 0)
            return corners.reduce(0) { $0 + ModelerCurveSampler.rotate($1 - pivot, about: t.axis.normalized, by: t.angle).dot(up) }
        }
        let one = turn(plane.normal), other = turn(-plane.normal)
        let (axis, angle) = rise(other) > rise(one) + 1e-9 * Double(max(corners.count, 1)) ? other : one
        let stood = angle > Self.squareTolerance
        func flat(_ q: Vec3) -> ModelerXY {
            var p = q
            if stood { p = pivot + ModelerCurveSampler.rotate(q - pivot, about: axis.normalized, by: angle) }
            let rel = p - origin
            return ModelerXY(rel.dot(across), rel.dot(up))
        }
        let loops: [ModelerProfileLoop] = rawLoops.map { (start, segs) in
            return ModelerProfileLoop(start: flat(start), segments: segs.compactMap {
                switch $0 {
                case .line(let to): return .line(to: flat(to))
                case .arc(let through, let to): return .arc(through: flat(through), to: flat(to))
                case .curve(let a, let b, let to): return .curve(flat(a), flat(b), to: flat(to))
                case .helix: return nil
                }
            })
        }
        guard let outline = loops.first else { throw ModelerError.tooFewCorners }
        return (ModelerProfile(outline: outline, holes: Array(loops.dropFirst())), stood)
    }

    /// A flat face's loops as they are seen, cut back where its edges are
    /// rounded or bevelled, as `segments(of:)` gives them: what a person
    /// carries along a path is the face they see, not the one before the
    /// rounding.
    func seenSegments(of faceID: Int, _ face: Face) -> [(start: Vec3, segments: [ModelerPathSegment])] {
        guard softenings?.isEmpty == false, face.loops.joined().contains(where: { c in
            // Any soft edge meeting its corners cuts it back.
            edges[c.edge].map { e in softenings?.keys.contains { id in
                edges[id].map { [$0.start, $0.end].contains(e.start) || [$0.start, $0.end].contains(e.end) } ?? false
            } ?? false } ?? false
        }) else { return face.loops.map { segments(of: $0) } }
        let soft = seenSoft()
        return face.loops.indices.map { k in
            guard let (found, plane) = seenSides(faceID, hole: k, soft: soft), let first = found.first, let last = found.last else {
                return segments(of: face.loops[k])
            }
            func at(_ q: (Double, Double)) -> Vec3 { plane.point(q.0, q.1) }
            // `seenSides` walks a hole the way it walks an outline; its loop
            // goes the other way round.
            let back = k > 0
            let segs = (back ? found.reversed() : found).flatMap { side -> [ModelerPathSegment] in
                func p(_ t: Double) -> Vec3 { at(side.curve.point(at: back ? 1 - t : t)) }
                guard case .arc = side.curve else { return [.line(to: p(1))] }
                return side.curve.isClosed ? [.arc(through: p(0.25), to: p(0.5)), .arc(through: p(0.75), to: p(1))] : [.arc(through: p(0.5), to: p(1))]
            }
            return (at(back ? last.end : first.start), segs)
        }
    }

    /// A loop of edges as true curves, walked the way the loop goes: where
    /// it starts, then a line or an arc (through its middle) per edge; a
    /// whole circle is two half arcs.
    func segments(of loop: [Coedge]) -> (start: Vec3, segments: [ModelerPathSegment]) {
        var segs: [ModelerPathSegment] = []
        let start = loop.first.map { position(self.start(of: $0)) } ?? .zero
        for c in loop {
            let b = position(end(of: c))
            guard let arc = arc(of: c) else {
                segs.append(.line(to: b))
                continue
            }
            if arc.sweep > 2 * .pi - 1e-9 {
                segs.append(.arc(through: arc.at(arc.sweep / 4), to: arc.at(arc.sweep / 2)))
                segs.append(.arc(through: arc.at(arc.sweep * 3 / 4), to: b))
            } else {
                segs.append(.arc(through: arc.at(arc.sweep / 2), to: b))
            }
        }
        return (start, segs)
    }

    /// An arc coedge as it is walked: its circle, the angle it turns, and
    /// the point any angle along it from where it starts.
    struct WalkedArc {
        var centre: Vec3
        var axis: Vec3
        var from: Vec3
        var sweep: Double
        func at(_ t: Double) -> Vec3 {
            let d0 = from - centre
            return centre + d0 * cos(t) + axis.cross(d0) * sin(t)
        }
        /// The arc from angle `t0` to `t1` as arcs through their middles, none
        /// turning more than half way round (so a closed ring is never one
        /// arc that starts where it ends); `end` is the exact end point.
        func pieces(from t0: Double, to t1: Double, ending end: Vec3) -> [ModelerPathSegment] {
            guard t1 - t0 > 1e-9 else { return [] }
            let n = Int(((t1 - t0) / (0.9 * .pi)).rounded(.up))
            return (0..<n).map { i in
                let a = t0 + (t1 - t0) * Double(i) / Double(n), b = t0 + (t1 - t0) * Double(i + 1) / Double(n)
                return .arc(through: at((a + b) / 2), to: i == n - 1 ? end : at(b))
            }
        }

        /// How far round from its start `p` lies (its foot on the circle).
        func angle(of p: Vec3) -> Double {
            let d0 = from - centre, d = p - centre
            var a = atan2(axis.dot(d0.cross(d)), d0.dot(d))
            if a < 0 { a += 2 * .pi }
            return a
        }
    }

    func arc(of c: Coedge) -> WalkedArc? {
        guard let edge = edges[c.edge], case .arc(let centre, let axis, _) = edge.curve else { return nil }
        return WalkedArc(centre: centre, axis: c.forward ? axis : -axis, from: position(start(of: c)),
                         sweep: sweep(of: edge))
    }

    /// A face's outline as a closed path, started at the point of it nearest
    /// the face `near` (where a profile touches it), on the true curve.
    public func loopPath(of faceID: Int, near profileID: Int) throws -> ModelerSweepPath {
        guard let loop = faces[faceID]?.loops.first, !loop.isEmpty else { throw ModelerError.noSuchFace }
        let touching = paths?[profileID]?.anchors ?? (faces[profileID]?.loops.first ?? []).map { position(start(of: $0)) }
        // The coedge and the point on it nearest any of the profile's corners.
        var best: (index: Int, point: Vec3, gap: Double)?
        for (i, c) in loop.enumerated() {
            let run = samples(of: c, detail: .standard)
            for p in touching {
                for k in 0..<max(0, run.count - 1) {
                    let q = Self.foot(of: p, on: run[k], run[k + 1])
                    let gap = (q - p).length
                    if gap < (best?.gap ?? .infinity) { best = (i, q, gap) }
                }
            }
        }
        guard let best else { throw ModelerError.noSuchFace }
        let c = loop[best.index]
        let a = position(start(of: c)), b = position(end(of: c))
        let tiny = Self.tolerance * 100
        var foot = best.point
        var head: [ModelerPathSegment] = []
        var tail: [ModelerPathSegment] = []
        if let arc = arc(of: c) {
            let r = (a - arc.centre).length
            let flat = (foot - arc.centre) - arc.axis * (foot - arc.centre).dot(arc.axis)
            if flat.length > 1e-12 { foot = arc.centre + flat.normalized * r }
            var tau = min(arc.angle(of: foot), arc.sweep)
            if (foot - a).length <= tiny {
                (foot, tau) = (a, 0)
            } else if (foot - b).length <= tiny {
                (foot, tau) = (b, arc.sweep)
            }
            head = arc.pieces(from: tau, to: arc.sweep, ending: b)
            tail = arc.pieces(from: 0, to: tau, ending: foot)
        } else {
            if (foot - a).length <= tiny { foot = a }
            if (foot - b).length <= tiny { foot = b }
            if (b - foot).length > tiny { head.append(.line(to: b)) }
            if (foot - a).length > tiny { tail.append(.line(to: foot)) }
        }
        // Round the rest of the loop from the end of the split edge.
        let rotated = Array(loop[(best.index + 1)...] + loop[..<best.index])
        let segs = head + segments(of: rotated).segments + tail
        return ModelerSweepPath(start: foot, segments: segs, closed: true)
    }

    static func foot(of p: Vec3, on a: Vec3, _ b: Vec3) -> Vec3 {
        let e = b - a
        let ee = e.dot(e)
        guard ee > 0 else { return a }
        return a + e * max(0, min(1, (p - a).dot(e) / ee))
    }

    /// Takes a face away with any edge and corner nothing else uses.
    mutating func removeFace(_ faceID: Int) {
        guard let face = faces[faceID] else { return }
        faces[faceID] = nil
        let used = Set(faces.values.flatMap { $0.loops.flatMap { $0.map(\.edge) } })
        for c in face.loops.flatMap({ $0 }) where !used.contains(c.edge) {
            edges[c.edge] = nil
        }
        let corners = Set(edges.values.flatMap { [$0.start, $0.end] })
        for v in vertices.keys where !corners.contains(v) { vertices[v] = nil }
    }

    /// The drawn path passing nearest `p`, if any passes within `within`.
    public func path(nearest p: Vec3, within: Double) -> Int? {
        var best: (Int, Double)?
        for id in (paths ?? [:]).keys.sorted() {
            let run = pathPoints(id)
            for i in 0..<max(0, run.count - 1) {
                let d = Self.distance(from: p, toSegment: run[i], run[i + 1])
                if d <= within, d < (best?.1 ?? .infinity) { best = (id, d) }
            }
        }
        return best?.0
    }

    /// A drawn path as a run of points to draw, a closed one ending where
    /// it began.
    public func pathPoints(_ id: Int, detail: ModelerDetail = .standard) -> [Vec3] {
        guard let path = paths?[id] else { return [] }
        let pts = path.joints(detail: detail).points
        return path.closed && pts.count > 2 ? pts + [pts[0]] : pts
    }
}
