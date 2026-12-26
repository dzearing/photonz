import Foundation

// MARK: - Move, rotate and scale what is picked
//
// SketchUp's Move, Rotate and Scale on the exact body. What is picked (faces,
// edges, corners, or a whole solid) names a set of corners; those corners go
// where the motion takes them and everything else stays. A face whose corners
// all move goes with them whole (its plane or cylinder moved, turned or
// sized); a face only some of whose corners move stretches to meet them, so a
// box's top lifted makes its sides taller and the solid stays closed. A face
// that would have to bend to follow (a box's corner lifted alone, the side of
// a cylinder sheared) refuses, and the body is left exactly as it was.
//
// Copies leave what is picked where it is and make it again where the motion
// takes it, once for each share of the motion asked for: [1] is one copy at
// the end of the move, [1, 2, 3, 4, 5] five spaced alike (SketchUp's x5), and
// [0.2, 0.4, 0.6, 0.8, 1] five dividing the move (its /5). A whole solid is
// copied whole; a face of a larger one is drawn again at its new place, cut
// into the face it lands on (a window copied along a wall is a window in the
// wall), or standing on its own where there is none.

/// What a move, a turn or a resize does to a point.
public enum ModelerMotion: Hashable, Sendable {
    /// Along a run, in metres.
    case move(Vec3)
    /// Round the line through `centre` along `axis`, anticlockwise seen from
    /// the end the axis points to.
    case rotate(centre: Vec3, axis: Vec3, degrees: Double)
    /// Grown or shrunk about `centre` by a factor along each axis (x, y, z);
    /// every factor above 0.
    case scale(centre: Vec3, factors: Vec3)

    /// Nothing moves.
    public var isNothing: Bool {
        switch self {
        case .move(let d): return d.length <= ModelerBody.tolerance * 10
        case .rotate(_, let axis, let deg): return abs(deg) < 1e-9 || axis.length < 1e-12
        case .scale(_, let f): return abs(f.x - 1) < 1e-12 && abs(f.y - 1) < 1e-12 && abs(f.z - 1) < 1e-12
        }
    }

    /// `t` of the motion: a share of the run or the angle (0.5 is half way),
    /// or several of them (3 goes three times as far); for a scale, the
    /// factors to the power `t`.
    public func times(_ t: Double) -> ModelerMotion {
        switch self {
        case .move(let d): return .move(d * t)
        case .rotate(let c, let a, let deg): return .rotate(centre: c, axis: a, degrees: deg * t)
        case .scale(let c, let f): return .scale(centre: c, factors: Vec3(pow(f.x, t), pow(f.y, t), pow(f.z, t)))
        }
    }

    /// Where the motion takes `p`.
    public func apply(_ p: Vec3) -> Vec3 {
        switch self {
        case .move(let d): return p + d
        case .rotate(let c, let axis, let deg): return c + Self.turn(p - c, about: axis.normalized, degrees: deg)
        case .scale(let c, let f): return c + Self.stretch(p - c, f)
        }
    }

    /// A direction lying along the shape (an edge's way, a plane's across):
    /// turned with it, or stretched with it.
    func along(_ d: Vec3) -> Vec3 {
        switch self {
        case .move: return d
        case .rotate(_, let axis, let deg): return Self.turn(d, about: axis.normalized, degrees: deg)
        case .scale(_, let f): return Self.stretch(d, f).normalized
        }
    }

    /// The way a face looks: turned with it, or kept square to it after a
    /// stretch (a normal goes by the inverse of a scale).
    func facing(_ n: Vec3) -> Vec3 {
        switch self {
        case .move: return n
        case .rotate(_, let axis, let deg): return Self.turn(n, about: axis.normalized, degrees: deg)
        case .scale(_, let f): return Vec3(n.x / f.x, n.y / f.y, n.z / f.z).normalized
        }
    }

    /// How a circle standing square to `axis` grows, when it stays a circle;
    /// nil when the motion would make it an ellipse.
    func circleFactor(axis: Vec3) -> Double? {
        guard case .scale(_, let f) = self else { return 1 }
        if abs(f.x - f.y) < 1e-12, abs(f.y - f.z) < 1e-12 { return f.x }
        let a = axis.normalized
        // Two directions square to the axis must grow alike, and the axis
        // must stay square to them.
        let p = a.anyPerpendicular, q = a.cross(p)
        let sp = Self.stretch(p, f), sq = Self.stretch(q, f), sa = Self.stretch(a, f)
        guard abs(sp.length - sq.length) < 1e-9 * max(1, sp.length), abs(sp.dot(sq)) < 1e-9,
              abs(sp.dot(sa)) < 1e-9, abs(sq.dot(sa)) < 1e-9 else { return nil }
        return sp.length
    }

    static func turn(_ v: Vec3, about k: Vec3, degrees: Double) -> Vec3 {
        let a = degrees * .pi / 180
        let c = cos(a), s = sin(a)
        return v * c + k.cross(v) * s + k * (k.dot(v) * (1 - c))
    }

    static func stretch(_ v: Vec3, _ f: Vec3) -> Vec3 { Vec3(v.x * f.x, v.y * f.y, v.z * f.z) }
}

extension ModelerBody {

    /// The corners a pick names: a face's every corner, an edge's ends, a
    /// corner itself.
    public func corners(of picks: [ModelerPick]) -> Set<Int> {
        var out = Set<Int>()
        for pick in picks {
            switch pick {
            case .face(let id): out.formUnion(ModelerPicking.vertices(of: id, in: self))
            case .edge(let id): out.formUnion(ModelerPicking.ends(of: id, in: self))
            case .vertex(let id): if vertices[id] != nil { out.insert(id) }
            // A round goes where the corner it was made at goes.
            case .roundPoint(let point): if vertices[point.corner] != nil { out.insert(point.corner) }
            }
        }
        return out
    }

    /// Moves, turns or sizes what is picked, stretching what it is joined
    /// to. Throws, leaving the body as it was, when nothing is picked, the
    /// motion moves nothing, a face would have to bend, or the solid would
    /// not stay sound.
    public mutating func transform(_ picks: [ModelerPick], _ motion: ModelerMotion) throws {
        let moving = corners(of: picks)
        guard !moving.isEmpty else { throw ModelerError.nothingPicked }
        guard !motion.isNothing else { throw ModelerError.zeroDistance }
        let saved = self
        do {
            try transformUnchecked(moving, motion)
            if let problem = movedProblems(since: saved).first { throw ModelerError.wouldBreak(problem) }
        } catch {
            self = saved
            throw error
        }
    }

    /// Moves the corners `moving` by `motion`, the edges and faces they
    /// carry with them, and refits the faces they stretch.
    mutating func transformUnchecked(_ moving: Set<Int>, _ motion: ModelerMotion) throws {
        if case .scale(_, let f) = motion {
            guard f.x > 1e-9, f.y > 1e-9, f.z > 1e-9, f.isFiniteVector else { throw ModelerError.wouldBreak("a scale of 0 or less") }
        }
        // Divide's points keep their share of the edge they sit on.
        let divided = divisionShares()
        for v in moving {
            guard var vertex = vertices[v] else { continue }
            vertex.position = motion.apply(vertex.position)
            vertices[v] = vertex
        }
        defer { replaceDivisions(divided) }
        // Edges: a line follows its corners; an arc moves only whole.
        for (id, edge) in edges {
            let s = moving.contains(edge.start), e = moving.contains(edge.end)
            guard case .arc(let c, let axis, let r) = edge.curve, s || e else { continue }
            guard s && e else { throw ModelerError.wouldBend }
            guard let k = motion.circleFactor(axis: axis) else { throw ModelerError.wouldBend }
            var moved = edge
            moved.curve = .arc(centre: motion.apply(c), axis: motion.facing(axis), radius: r * k)
            edges[id] = moved
        }
        sizeRounds(moving, motion)
        // Faces: whole ones go with their corners, stretched ones are refit.
        for (fid, face) in faces {
            var corners = Set<Int>()
            for loop in face.loops { for c in loop { corners.insert(start(of: c)) } }
            let count = corners.intersection(moving).count
            guard count > 0 else { continue }
            var f = face
            if count == corners.count {
                switch face.surface {
                case .plane(let p):
                    f.surface = .plane(ModelerPlane(origin: motion.apply(p.origin), normal: motion.facing(p.normal),
                                                    u: Self.square(motion.along(p.u), to: motion.facing(p.normal))))
                case .cylinder(let c):
                    guard let k = motion.circleFactor(axis: c.axis) else { throw ModelerError.wouldBend }
                    let axis = motion.facing(c.axis)
                    f.surface = .cylinder(ModelerCylinder(origin: motion.apply(c.origin), axis: axis, radius: c.radius * k,
                                                          outward: c.outward, reference: motion.along(c.reference)))
                }
            } else {
                switch face.surface {
                case .plane(let old):
                    f.surface = .plane(try refit(face, was: old))
                case .cylinder(let c):
                    // A round face stretches only along its own axis.
                    for v in corners where abs(c.distance(to: position(v))) > 1e-7 * max(1, c.radius) {
                        throw ModelerError.wouldBend
                    }
                    // Its circles stay square to its axis, centred on it.
                    for loop in face.loops {
                        for co in loop {
                            guard case .arc(let centre, let axis, let r)? = edges[co.edge]?.curve else { continue }
                            let off = centre - c.origin
                            guard abs(abs(axis.dot(c.axis)) - 1) < 1e-9, abs(r - c.radius) < 1e-7 * max(1, r),
                                  (off - c.axis * off.dot(c.axis)).length < 1e-7 * max(1, r) else {
                                throw ModelerError.wouldBend
                            }
                        }
                    }
                }
            }
            faces[fid] = f
        }
    }

    /// Grown or shrunk evenly, a solid keeps its shape, so the rounds and
    /// bevels on it grow with it: those whose two faces are sized whole.
    /// Stretched one way they keep their size, as a true round has one radius.
    private mutating func sizeRounds(_ moving: Set<Int>, _ motion: ModelerMotion) {
        guard case .scale(_, let f) = motion, abs(f.x - f.y) < 1e-12, abs(f.y - f.z) < 1e-12,
              let map = softenings, !map.isEmpty else { return }
        let uses = edgeUses()
        for (id, s) in map {
            guard let beside = uses[id], beside.allSatisfy({ u in
                (faces[u.face]?.loops ?? []).joined().allSatisfy { moving.contains(start(of: $0)) }
            }) else { continue }
            softenings?[id] = s.sized(by: f.x)
        }
    }

    /// What is wrong with the faces a move changed: those whose loops,
    /// surface or corners changed, and those walking a circle that turned
    /// though its corner stayed put (turned about its own rim point).
    func movedProblems(since old: ModelerBody) -> [String] {
        var changedEdges = Set<Int>()
        for (eid, e) in edges where old.edges[eid].map({ $0.curve != e.curve }) ?? false { changedEdges.insert(eid) }
        var touched = Set<Int>()
        for (fid, f) in faces {
            if old.faces[fid] != f || f.loops.contains(where: { l in
                l.contains { old.vertices[start(of: $0)] != vertices[start(of: $0)] || changedEdges.contains($0.edge) }
            }) {
                touched.insert(fid)
            }
        }
        return check(only: touched) + holesOutside(changedSince: old)
    }

    /// Holes of a changed flat face that have left its outline or landed in
    /// another hole: a window slid off the end of its wall.
    func holesOutside(changedSince old: ModelerBody) -> [String] {
        var problems: [String] = []
        for (fid, f) in faces where f.loops.count > 1 {
            guard case .plane(let plane) = f.surface else { continue }
            let moved = old.faces[fid] != f || f.loops.contains { l in
                l.contains { old.vertices[start(of: $0)] != vertices[start(of: $0)] }
            }
            guard moved else { continue }
            let flat = f.loops.map { polygon(of: $0, detail: .coarse).map(plane.local) }
            for (i, hole) in flat.enumerated().dropFirst() {
                // The middle of a side: never on a corner another loop shares.
                guard hole.count >= 2 else { continue }
                let p = ((hole[0].0 + hole[1].0) / 2, (hole[0].1 + hole[1].1) / 2)
                if !ModelerTriangulate.contains(flat[0], p, strictly: true) {
                    problems.append("face \(fid) has a hole outside it")
                }
                for (j, other) in flat.enumerated().dropFirst() where j != i
                    && ModelerTriangulate.contains(other, p, strictly: true) {
                    problems.append("face \(fid) has a hole inside another")
                }
            }
        }
        return problems
    }

    /// `u` made square to `n` (it already is, but for rounding).
    static func square(_ u: Vec3, to n: Vec3) -> Vec3 {
        let flat = u - n * u.dot(n)
        return flat.length > 1e-12 ? flat.normalized : n.anyPerpendicular
    }

    /// The plane a flat face stretched by its corners now lies in; throws
    /// when its corners no longer lie in one plane, or it would turn over.
    private func refit(_ face: Face, was old: ModelerPlane) throws -> ModelerPlane {
        guard let outer = face.loops.first else { throw ModelerError.noSuchFace }
        let pts = polygon(of: outer, detail: .coarse)
        guard let fit = Self.bestPlane(pts) else { throw ModelerError.wouldBreak("a face would have no area") }
        guard fit.normal.dot(old.normal) > 1e-6 else { throw ModelerError.wouldBreak("a face would turn over") }
        let all = face.loops.flatMap { $0.map { position(start(of: $0)) } }
        let size = Self.size(of: all)
        let plane = ModelerPlane(origin: fit.origin, normal: fit.normal, u: Self.square(old.u, to: fit.normal))
        for p in all where abs(plane.distance(to: p)) > 1e-9 * max(1, size) { throw ModelerError.wouldBend }
        // A circle on it must still stand square to it.
        for loop in face.loops {
            for c in loop {
                guard case .arc(let centre, let axis, _)? = edges[c.edge]?.curve else { continue }
                guard abs(abs(axis.dot(plane.normal)) - 1) < 1e-9, abs(plane.distance(to: centre)) < 1e-7 * max(1, size) else {
                    throw ModelerError.wouldBend
                }
            }
        }
        return plane
    }

    // MARK: Copies

    /// Copies what is picked once for each share of `motion` in `shares`
    /// ([1] one copy where the motion ends; [1, 2, 3] three spaced alike).
    /// A whole solid picked is copied whole; a face of a larger one is drawn
    /// again where it lands, cut into the face there. Returns the copies'
    /// faces. Throws, leaving the body as it was, when no face is picked or
    /// a copy cannot be made.
    @discardableResult
    public mutating func copy(_ picks: [ModelerPick], _ motion: ModelerMotion, shares: [Double]) throws -> [Int] {
        guard !motion.isNothing else { throw ModelerError.zeroDistance }
        let picked = Set(ModelerPicking.convert(picks, to: .face, in: self).compactMap { pick -> Int? in
            if case .face(let id) = pick { id } else { nil }
        })
        guard !picked.isEmpty, !shares.isEmpty else { throw ModelerError.nothingPicked }
        let saved = self
        do {
            var wholes: [[Int]] = []
            var loose: [Int] = []
            var covered = Set<Int>()
            for comp in components() where !comp.faces.isEmpty && Set(comp.faces).isSubset(of: picked) {
                wholes.append(comp.faces.sorted())
                covered.formUnion(comp.faces)
            }
            for f in picked.sorted() where !covered.contains(f) { loose.append(f) }
            // The outlines are read before anything is added.
            let outlines = try loose.map { try copyOutline(of: $0) }
            var made: [Int] = []
            for share in shares {
                guard share.isFinite, abs(share) > 1e-12 else { continue }
                let m = motion.times(share)
                for whole in wholes {
                    let (faceMap, cornerSet) = duplicate(whole, from: saved)
                    try transformUnchecked(cornerSet, m)
                    made += whole.compactMap { faceMap[$0] }
                }
                for (outline, plane) in outlines {
                    made.append(try drawCopy(outline, plane: plane, motion: m))
                }
            }
            if let problem = movedProblems(since: saved).first { throw ModelerError.wouldBreak(problem) }
            return made
        } catch {
            self = saved
            throw error
        }
    }

    /// A face's outline as a shape to draw again, and its plane: straight
    /// sides, or one true circle.
    private func copyOutline(of fid: Int) throws -> (ModelerOutline, ModelerPlane) {
        guard let f = faces[fid], let outer = f.loops.first else { throw ModelerError.noSuchFace }
        guard case .plane(let plane) = f.surface else { throw ModelerError.notAFlatFace }
        if outer.count == 1, let e = edges[outer[0].edge], case .arc(let c, _, let r) = e.curve, e.start == e.end {
            return (.circle(centre: c, radius: r), plane)
        }
        for c in outer {
            guard case .line? = edges[c.edge]?.curve else { throw ModelerError.cannotCopy }
        }
        // As it is seen: its rounded edges are not part of it.
        if softenings?.isEmpty == false, let sides = seenSides(fid)?.sides, sides.allSatisfy({ if case .line = $0.curve { true } else { false } }) {
            return (.polygon(sides.map { plane.point($0.start.0, $0.start.1) }), plane)
        }
        return (.polygon(outer.map { position(start(of: $0)) }), plane)
    }

    /// Draws an outline copied by `motion`: into the flat face it lands on,
    /// else as a face of its own.
    private mutating func drawCopy(_ outline: ModelerOutline, plane: ModelerPlane, motion: ModelerMotion) throws -> Int {
        let moved: ModelerOutline
        let probe: Vec3
        switch outline {
        case .polygon(let pts):
            let m = pts.map(motion.apply)
            moved = .polygon(m)
            probe = m.reduce(Vec3.zero, +) / Double(max(1, m.count))
        case .circle(let c, let r):
            guard let k = motion.circleFactor(axis: plane.normal) else { throw ModelerError.wouldBend }
            moved = .circle(centre: motion.apply(c), radius: r * k)
            probe = motion.apply(c)
        }
        let landed = ModelerPlane(origin: motion.apply(plane.origin), normal: motion.facing(plane.normal),
                                  u: Self.square(motion.along(plane.u), to: motion.facing(plane.normal)))
        if let host = flatFace(at: probe, on: landed) {
            return try draw(moved, on: .face(host))
        }
        return try draw(moved, on: .plane(landed))
    }

    /// The flat face lying in `plane` (facing its way) with `p` inside it.
    func flatFace(at p: Vec3, on plane: ModelerPlane) -> Int? {
        for fid in faces.keys.sorted() {
            guard let f = faces[fid], case .plane(let fp) = f.surface, fp.normal.dot(plane.normal) > 1 - 1e-9,
                  abs(fp.distance(to: p)) < 1e-6 else { continue }
            let loops = f.loops.map { polygon(of: $0, detail: .coarse).map(fp.local) }
            guard let outer = loops.first else { continue }
            let q = fp.local(p)
            if ModelerTriangulate.contains(outer, q, strictly: true),
               !loops.dropFirst().contains(where: { ModelerTriangulate.contains($0, q, strictly: false) }) {
                return fid
            }
        }
        return nil
    }

    /// Adds a copy of `faceIDs` (and their edges and corners) from `source`
    /// under new numbers. Returns each face's copy and the copy's corners.
    private mutating func duplicate(_ faceIDs: [Int], from source: ModelerBody) -> ([Int: Int], Set<Int>) {
        var vmap: [Int: Int] = [:]
        var emap: [Int: Int] = [:]
        var fmap: [Int: Int] = [:]
        for fid in faceIDs {
            guard let f = source.faces[fid] else { continue }
            for loop in f.loops {
                for c in loop where emap[c.edge] == nil {
                    guard let e = source.edges[c.edge] else { continue }
                    for v in [e.start, e.end] where vmap[v] == nil { vmap[v] = addVertex(source.position(v)) }
                    emap[c.edge] = addEdge(e.curve, vmap[e.start] ?? e.start, vmap[e.end] ?? e.end)
                }
            }
        }
        for fid in faceIDs {
            guard let f = source.faces[fid] else { continue }
            let loops = f.loops.map { $0.map { Coedge(edge: emap[$0.edge] ?? $0.edge, forward: $0.forward) } }
            fmap[fid] = addFace(f.surface, loops)
        }
        return (fmap, Set(vmap.values))
    }
}
