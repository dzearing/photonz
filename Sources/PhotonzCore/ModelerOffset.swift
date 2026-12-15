import Foundation

// MARK: - Offset: a face's outline copied a set distance inside or outside it
//
// SketchUp's Offset tool. Inward, the copy is cut into the face, so the inset
// is a face of its own, ready to push in or through (a window recess, a
// picture frame's opening). Outward, the copy is drawn round the face: on the
// face it sits in (a rectangle drawn on a wall), or as a free frame round a
// lone face on the ground. A face of a solid has nothing outside it in its own
// plane to draw on, so outward there is refused rather than leaving lines
// hanging in the air (SketchUp would; our solids stay sound).
//
// Sides stay straight and corners sharp (each corner where the two offset
// sides meet), or every corner is rounded with a true arc of the offset's own
// radius: outward round a corner that is the arc round the old corner, as a
// pencil run round the shape at that distance would draw. A circle's offset
// is a circle. An outline with arcs among straight sides is not offset yet.

extension ModelerBody {

    /// The outline of `faceID` copied `distance` outside it (positive) or
    /// inside it (negative), corners sharp or `round`ed. Inward returns the
    /// inset face; outward the ring between the copy and the face. Nothing
    /// changes when it cannot be done: `tooFewCorners` when it is so far in
    /// the outline folds over, `outsideFace` when it runs off the face it is
    /// drawn on (or out of a face of a solid).
    ///
    /// With `hole` (1 for the face's first hole, and so on) it is that hole's
    /// outline that is copied, outward only (away from the hole, into the
    /// face): a frame round a window cut through a wall. The frame is
    /// returned, the hole inside it.
    @discardableResult
    public mutating func offset(_ faceID: Int, hole: Int = 0, by distance: Double, round: Bool = false) throws -> Int {
        let saved = self
        do {
            let id = try offsetUnchecked(faceID, hole: hole, by: distance, round: round)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return id
        } catch {
            self = saved
            throw error
        }
    }

    /// The copy `offset` would draw, as a closed run of points (the first
    /// repeated at the end), for a view to show while the distance is
    /// chosen; nil when it cannot be drawn.
    public func offsetOutline(_ faceID: Int, hole: Int = 0, by distance: Double, round: Bool) -> [Vec3]? {
        guard let (outer, plane) = offsetRing(faceID, hole: hole),
              let path = try? offsetPath(outer, plane: plane, by: distance, round: round) else { return nil }
        let pts = path.samples(detail: .standard)
        guard let first = pts.first else { return nil }
        return pts + [first]
    }

    /// Signed distance from `p` (on the face's plane) to the face's
    /// outline: negative inside, positive outside. Nil for a face that is not
    /// flat.
    public func offsetDistance(of p: Vec3, from faceID: Int, hole: Int = 0) -> Double? {
        guard let (outer, plane) = offsetRing(faceID, hole: hole) else { return nil }
        let ring = polygon(of: outer, detail: .standard).map(plane.local)
        guard ring.count >= 2 else { return nil }
        let q = plane.local(p)
        var best = Double.infinity
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            best = min(best, Self.distance2(q, a, b))
        }
        return ModelerTriangulate.contains(ring, q, strictly: false) ? -best : best
    }

    /// The loop an offset copies, anticlockwise round its plane's normal:
    /// the face's outline, or one of its holes turned round (so outward is
    /// away from the hole, into the face). Nil for a face that is not flat
    /// or a hole it does not have.
    func offsetRing(_ faceID: Int, hole: Int) -> ([Coedge], ModelerPlane)? {
        guard let f = faces[faceID], case .plane(let plane) = f.surface, f.loops.indices.contains(hole) else { return nil }
        let loop = f.loops[hole]
        return (hole == 0 ? loop : loop.reversed().map(\.reversed), plane)
    }

    /// What Offset works on when things are picked first (SketchUp's
    /// pre-selection): one face, or edges that are exactly one loop of a
    /// face, its outline (`hole` 0) before a hole's. Nil for anything else.
    public func offsetSource(for picks: [ModelerPick]) -> (face: Int, hole: Int)? {
        if picks.count == 1, case .face(let f) = picks[0], faces[f] != nil { return (f, 0) }
        var picked = Set<Int>()
        for p in picks {
            guard case .edge(let e) = p else { return nil }
            picked.insert(e)
        }
        guard !picked.isEmpty else { return nil }
        var hole: (face: Int, hole: Int)?
        for (fid, f) in faces.sorted(by: { $0.key < $1.key }) {
            guard case .plane = f.surface else { continue }
            for (li, l) in f.loops.enumerated() where Set(l.map(\.edge)) == picked {
                if li == 0 { return (fid, 0) }
                if hole == nil { hole = (fid, li) }
            }
        }
        return hole
    }

    static func distance2(_ q: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / len2 : 0
        t = min(1, max(0, t))
        return hypot(q.0 - (a.0 + dx * t), q.1 - (a.1 + dy * t))
    }

    private mutating func offsetUnchecked(_ faceID: Int, hole: Int, by distance: Double, round: Bool) throws -> Int {
        guard let f = faces[faceID] else { throw ModelerError.noSuchFace }
        guard case .plane(let plane) = f.surface, let outer = f.loops.first else { throw ModelerError.notAFlatFace }
        guard distance.isFinite, abs(distance) > Self.tolerance * 100 else { throw ModelerError.zeroDistance }
        if hole > 0 {
            // Round a hole: outward, on this face; into the hole there is
            // nothing to draw on.
            guard let (ring, _) = offsetRing(faceID, hole: hole) else { throw ModelerError.noSuchFace }
            guard distance > 0 else { throw ModelerError.outsideFace }
            let path = try offsetPath(ring, plane: plane, by: distance, round: round)
            let samples = path.samples(detail: .coarse)
            return try place(build(path), outline: samples, in: faceID)
        }
        let path = try offsetPath(outer, plane: plane, by: distance, round: round)
        let samples = path.samples(detail: .coarse)
        if distance < 0 {
            let loop = build(path)
            return try place(loop, outline: samples, in: faceID)
        }
        // Outward: on the face this one is an island in, else round a lone face.
        let edgeSet = Set(outer.map(\.edge))
        var host: Int?
        var shared = false
        for (fid, other) in faces where fid != faceID {
            for (li, l) in other.loops.enumerated() where l.contains(where: { edgeSet.contains($0.edge) }) {
                shared = true
                if li > 0, Set(l.map(\.edge)) == edgeSet, case .plane(let p)? = faces[fid]?.surface,
                   p.coincidence(with: plane), p.normal.dot(plane.normal) > 0 {
                    host = fid
                }
            }
        }
        if let host {
            let loop = build(path)
            return try place(loop, outline: samples, in: host)
        }
        guard !shared else { throw ModelerError.outsideFace }
        let loop = build(path)
        return addFace(.plane(plane), [loop, outer.reversed().map(\.reversed)])
    }

    /// The vertices and edges of an offset path, as a loop.
    private mutating func build(_ path: OffsetPath) -> [Coedge] {
        if case .circle(let c, let r) = path.shape {
            let v = addVertex(c + path.plane.u * r)
            return [Coedge(edge: addEdge(.arc(centre: c, axis: path.plane.normal, radius: r), v, v), forward: true)]
        }
        guard case .pieces(let pieces) = path.shape, !pieces.isEmpty else { return [] }
        // Each piece's start corner; a piece ends where the next begins.
        let starts = pieces.map { addVertex($0.start) }
        var loop: [Coedge] = []
        for (i, piece) in pieces.enumerated() {
            let a = starts[i], b = starts[(i + 1) % starts.count]
            loop.append(Coedge(edge: addEdge(piece.curve, a, b), forward: true))
        }
        return loop
    }

    /// The offset of `loop` as straight sides and arcs, anticlockwise round
    /// the plane's normal.
    func offsetPath(_ loop: [Coedge], plane: ModelerPlane, by d: Double, round: Bool) throws -> OffsetPath {
        guard abs(d) > Self.tolerance * 100 else { throw ModelerError.zeroDistance }
        // A whole circle: a circle.
        if loop.count == 1, let e = edges[loop[0].edge], case .arc(let c, _, let r) = e.curve, e.start == e.end {
            let radius = r + d
            guard radius > Self.tolerance * 1000 else { throw ModelerError.tooFewCorners }
            return OffsetPath(plane: plane, shape: .circle(centre: plane.project(c), radius: radius))
        }
        for c in loop {
            guard case .line? = edges[c.edge]?.curve else { throw ModelerError.notAFlatFace }
        }
        // The corners, anticlockwise, with corners on a straight run dropped.
        var ring = polygon(of: loop, detail: .coarse).map(plane.local)
        if ModelerTriangulate.signedArea(ring) < 0 { ring.reverse() }
        ring = Self.withoutStraightCorners(ring)
        let n = ring.count
        guard n >= 3 else { throw ModelerError.tooFewCorners }
        // Each side moved out by d along its outward normal (right of the way
        // it runs, for an anticlockwise ring).
        typealias P = (Double, Double)
        var dirs: [P] = []
        for i in 0..<n {
            let a = ring[i], b = ring[(i + 1) % n]
            let len = hypot(b.0 - a.0, b.1 - a.1)
            dirs.append(((b.0 - a.0) / len, (b.1 - a.1) / len))
        }
        // Corner i is where side i-1 meets side i.
        var corners: [P] = []
        for i in 0..<n {
            let u1 = dirs[(i + n - 1) % n], u2 = dirs[i]
            let n1: P = (u1.1, -u1.0), n2: P = (u2.1, -u2.0)
            let p1: P = (ring[i].0 + n1.0 * d, ring[i].1 + n1.1 * d)
            let p2: P = (ring[i].0 + n2.0 * d, ring[i].1 + n2.1 * d)
            let denom = u1.0 * u2.1 - u1.1 * u2.0
            guard abs(denom) > 1e-12 else { throw ModelerError.tooFewCorners }
            let t = ((p2.0 - p1.0) * u2.1 - (p2.1 - p1.1) * u2.0) / denom
            corners.append((p1.0 + u1.0 * t, p1.1 + u1.1 * t))
        }
        // Folded over: a side turned round, or the outline crosses itself.
        for i in 0..<n {
            let a = corners[i], b = corners[(i + 1) % n]
            let along = (b.0 - a.0) * dirs[i].0 + (b.1 - a.1) * dirs[i].1
            guard along > Self.tolerance * 1000 else { throw ModelerError.tooFewCorners }
        }
        guard ModelerTriangulate.signedArea(corners) > 0, !ModelerTriangulate.crossesItself(corners) else {
            throw ModelerError.tooFewCorners
        }
        let to3: (P) -> Vec3 = { plane.point($0.0, $0.1) }
        guard round else {
            return OffsetPath(plane: plane, shape: .pieces(corners.map { OffsetPath.Piece(start: to3($0), curve: .line) }))
        }
        // Every corner rounded with an arc of radius |d| touching both sides.
        let rho = abs(d)
        var cut: [Double] = []
        var turns: [Double] = []
        for i in 0..<n {
            let u1 = dirs[(i + n - 1) % n], u2 = dirs[i]
            let cross = u1.0 * u2.1 - u1.1 * u2.0
            let phi = atan2(abs(cross), u1.0 * u2.0 + u1.1 * u2.1)
            cut.append(rho * tan(phi / 2))
            turns.append(cross)
        }
        for i in 0..<n {
            let a = corners[i], b = corners[(i + 1) % n]
            guard cut[i] + cut[(i + 1) % n] <= hypot(b.0 - a.0, b.1 - a.1) + Self.tolerance * 1000 else {
                throw ModelerError.tooFewCorners
            }
        }
        var pieces: [OffsetPath.Piece] = []
        for i in 0..<n {
            let u1 = dirs[(i + n - 1) % n], u2 = dirs[i]
            let p = corners[i]
            let t1: P = (p.0 - u1.0 * cut[i], p.1 - u1.1 * cut[i])
            // Left of the way in for a left turn, right for a right turn.
            let side = turns[i] > 0 ? 1.0 : -1.0
            let centre: P = (t1.0 - u1.1 * rho * side, t1.1 + u1.0 * rho * side)
            let axis = turns[i] > 0 ? plane.normal : -plane.normal
            pieces.append(.init(start: to3(t1), curve: .arc(centre: to3(centre), axis: axis, radius: rho)))
            let t2: P = (p.0 + u2.0 * cut[i], p.1 + u2.1 * cut[i])
            let next = corners[(i + 1) % n]
            let nextCut = cut[(i + 1) % n]
            let t1Next: P = (next.0 - u2.0 * nextCut, next.1 - u2.1 * nextCut)
            if hypot(t1Next.0 - t2.0, t1Next.1 - t2.1) > Self.tolerance * 1000 {
                pieces.append(.init(start: to3(t2), curve: .line))
            }
        }
        return OffsetPath(plane: plane, shape: .pieces(pieces))
    }

    /// A ring with every corner that does not turn taken out (a side split
    /// by a line drawn to it is still one side).
    static func withoutStraightCorners(_ ring: [(Double, Double)]) -> [(Double, Double)] {
        var out = ring
        var i = 0
        while out.count > 3, i < out.count {
            let a = out[(i + out.count - 1) % out.count], b = out[i], c = out[(i + 1) % out.count]
            let ab = hypot(b.0 - a.0, b.1 - a.1), bc = hypot(c.0 - b.0, c.1 - b.1)
            let cross = (b.0 - a.0) * (c.1 - b.1) - (b.1 - a.1) * (c.0 - b.0)
            let dot = (b.0 - a.0) * (c.0 - b.0) + (b.1 - a.1) * (c.1 - b.1)
            if ab < 1e-9 || bc < 1e-9 || (abs(cross) <= 1e-9 * ab * bc && dot > 0) {
                out.remove(at: i)
            } else {
                i += 1
            }
        }
        return out
    }
}

/// An offset outline before it is made of edges.
struct OffsetPath {
    struct Piece {
        /// Where it starts; it ends where the next piece starts.
        var start: Vec3
        var curve: ModelerCurve
    }

    enum Shape {
        case circle(centre: Vec3, radius: Double)
        case pieces([Piece])
    }

    var plane: ModelerPlane
    var shape: Shape

    /// Points round it, the first not repeated.
    func samples(detail: ModelerDetail) -> [Vec3] {
        switch shape {
        case .circle(let c, let r):
            let n = max(12, detail.segments(radius: r, sweep: 2 * .pi))
            return (0..<n).map { i in
                let t = 2 * Double.pi * Double(i) / Double(n)
                return c + plane.u * (cos(t) * r) + plane.v * (sin(t) * r)
            }
        case .pieces(let pieces):
            var out: [Vec3] = []
            for (i, piece) in pieces.enumerated() {
                out.append(piece.start)
                guard case .arc(let c, let axis, let r) = piece.curve else { continue }
                let end = pieces[(i + 1) % pieces.count].start
                let a = piece.start - c, b = end - c
                var sweep = atan2(axis.dot(a.cross(b)), a.dot(b))
                if sweep <= 0 { sweep += 2 * .pi }
                let steps = max(2, detail.segments(radius: r, sweep: sweep))
                let other = axis.cross(a)
                for k in 1..<steps {
                    let t = sweep * Double(k) / Double(steps)
                    out.append(c + a * cos(t) + other * sin(t))
                }
            }
            return out
        }
    }
}
