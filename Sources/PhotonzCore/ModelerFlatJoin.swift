import Foundation

// MARK: - Follow Path between flat shapes in one plane: one flat face
//
// When the start shape, the end shape and the path all lie in one plane (a
// square and a circle on the ground joined by a line on the ground), a
// blend would have no volume, and the user asked for the flat answer
// instead (2026-12-15: "take shape one and connect it to shape 2 as a 2d
// plane where the edge of the square connects to the edges of the
// rectangle"). Follow Path builds ONE flat shape in that plane: the far
// side of the start shape, a band whose two sides run from the start
// shape's edges to the end shape's, following the path (its width blending
// from one shape's width across the path to the other's), and the far side
// of the end shape.
//
// * Each side of the band leaves a shape at its widest point across the
//   path, nearest the band (a square's near corners). On a smooth outline
//   (a circle) the side meets it where it touches it, tangent, so the band
//   never cuts a sliver into the shape.
// * The shapes keep their true lines, arcs and curves; a side is a line
//   along a straight path and smooth curves along a bent one. The result is
//   a shape like any drawn with the Pen: pushed, pulled, reshaped by its
//   points, and Follow Path can carry it.
// * An end within 5 degrees of lying flat to the path counts as in the
//   plane (`ModelerBlend.shallowestMeeting`) and is laid into it. One end
//   flat and the other not (no plane holds them both) is refused, naming
//   the flat end, as before (`ModelerBody.refusal`).
//
// Tests: `ModelerFlatJoinTests`.

/// A stretch of an outline: where it starts, and the segment from there.
struct ModelerJoinPiece: Hashable {
    var from: Vec3
    var seg: ModelerPathSegment

    var to: Vec3 { ModelerSweepPath.end(of: from, [seg]) ?? from }

    /// The point a fraction `u` along it (by angle on an arc, by the curve's
    /// own parameter on a Bezier).
    func point(_ u: Double) -> Vec3 {
        switch seg {
        case .line(let to):
            return from + (to - from) * u
        case .curve(let a, let b, let to):
            let v = 1 - u
            return from * (v * v * v) + a * (3 * v * v * u) + b * (3 * v * u * u) + to * (u * u * u)
        case .arc(let through, let to):
            guard let c = ModelerCurveSampler.circle(from, through, to) else { return from + (to - from) * u }
            return c.centre + ModelerCurveSampler.rotate(from - c.centre, about: c.axis, by: c.sweep * u)
        case .helix:
            return from
        }
    }

    /// Its direction a fraction `u` along.
    func tangent(_ u: Double) -> Vec3 {
        let h = 1e-5
        let a = point(max(0, u - h)), b = point(min(1, u + h))
        return (b - a).normalized
    }

    /// The two pieces it splits into a fraction `u` along.
    func split(_ u: Double) -> (ModelerJoinPiece, ModelerJoinPiece) {
        let m = point(u)
        switch seg {
        case .line(let to):
            return (ModelerJoinPiece(from: from, seg: .line(to: m)), ModelerJoinPiece(from: m, seg: .line(to: to)))
        case .curve(let a, let b, let to):
            let ab = from + (a - from) * u, bc = a + (b - a) * u, cd = b + (to - b) * u
            let abc = ab + (bc - ab) * u, bcd = bc + (cd - bc) * u
            return (ModelerJoinPiece(from: from, seg: .curve(ab, abc, to: m)), ModelerJoinPiece(from: m, seg: .curve(bcd, cd, to: to)))
        case .arc(_, let to):
            return (ModelerJoinPiece(from: from, seg: .arc(through: point(u / 2), to: m)),
                    ModelerJoinPiece(from: m, seg: .arc(through: point((1 + u) / 2), to: to)))
        case .helix:
            return (self, self)
        }
    }

    /// Walked the other way.
    var reversed: ModelerJoinPiece {
        switch seg {
        case .line: ModelerJoinPiece(from: to, seg: .line(to: from))
        case .curve(let a, let b, _): ModelerJoinPiece(from: to, seg: .curve(b, a, to: from))
        case .arc(let through, _): ModelerJoinPiece(from: to, seg: .arc(through: through, to: from))
        case .helix: self
        }
    }

    /// Every point of it put through `f`.
    func mapped(_ f: (Vec3) -> Vec3) -> ModelerJoinPiece {
        switch seg {
        case .line(let to): ModelerJoinPiece(from: f(from), seg: .line(to: f(to)))
        case .curve(let a, let b, let to): ModelerJoinPiece(from: f(from), seg: .curve(f(a), f(b), to: f(to)))
        case .arc(let through, let to): ModelerJoinPiece(from: f(from), seg: .arc(through: f(through), to: f(to)))
        case .helix: self
        }
    }
}

/// A closed outline as pieces, and places on it.
struct ModelerJoinLoop {
    var pieces: [ModelerJoinPiece]

    /// A place on the outline: piece `i`, a fraction `u` along it.
    struct Place: Hashable {
        var i: Int
        var u: Double
    }

    func point(_ p: Place) -> Vec3 { pieces[p.i].point(p.u) }

    /// The outline from `a` round to `b`, the way it runs.
    func walk(from a: Place, to b: Place, tolerance: Double) -> [ModelerJoinPiece] {
        let n = pieces.count
        var out: [ModelerJoinPiece] = []
        if a.i == b.i, b.u > a.u {
            let tail = a.u > 0 ? pieces[a.i].split(a.u).1 : pieces[a.i]
            let rest = a.u < 1 ? (b.u - a.u) / (1 - a.u) : 1
            out.append(rest < 1 ? tail.split(rest).0 : tail)
        } else {
            out.append(a.u > 0 ? pieces[a.i].split(a.u).1 : pieces[a.i])
            var i = (a.i + 1) % n
            while i != b.i {
                out.append(pieces[i])
                i = (i + 1) % n
            }
            if b.u > 0 { out.append(b.u < 1 ? pieces[b.i].split(b.u).0 : pieces[b.i]) }
        }
        return out.filter { ($0.to - $0.from).length > tolerance || $0.point(0.5).distance(to: $0.from) > tolerance }
    }

    /// Places all round it, finely on its curves.
    func samples() -> [Place] {
        pieces.indices.flatMap { i -> [Place] in
            if case .line = pieces[i].seg { return [Place(i: i, u: 0)] }
            return (0..<256).map { Place(i: i, u: Double($0) / 256) }
        }
    }

    /// Whether the outline turns a corner at `p` (a joint between pieces
    /// whose directions differ), rather than running smoothly through it.
    func isCorner(_ p: Place) -> Bool {
        let n = pieces.count
        if p.u > 1e-9, p.u < 1 - 1e-9 { return false }
        let i = p.u >= 1 - 1e-9 ? (p.i + 1) % n : p.i
        let before = pieces[(i + n - 1) % n].tangent(1), after = pieces[i].tangent(0)
        return ModelerCurveSampler.angle(before, after) > 1 * Double.pi / 180
    }

    /// The place furthest along `direction`, ties going to the one furthest
    /// along `tie`; on a curve, found finely about the best sample.
    func support(_ direction: Vec3, tie: Vec3, size: Double) -> Place {
        var best: (place: Place, score: Double, tie: Double)?
        for p in samples() {
            let q = point(p)
            let s = q.dot(direction), t = q.dot(tie)
            guard let b = best else {
                best = (p, s, t)
                continue
            }
            if s > b.score + 1e-9 * size || (s > b.score - 1e-9 * size && t > b.tie) { best = (p, s, t) }
        }
        guard var place = best?.place else { return Place(i: 0, u: 0) }
        if case .line = pieces[place.i].seg { return place }
        // Finer, on the true curve about the best sample.
        var lo = max(0, place.u - 1.0 / 256), hi = min(1, place.u + 1.0 / 256)
        for _ in 0..<40 {
            let m1 = lo + (hi - lo) / 3, m2 = hi - (hi - lo) / 3
            if pieces[place.i].point(m1).dot(direction) < pieces[place.i].point(m2).dot(direction) { lo = m1 } else { hi = m2 }
        }
        let u = (lo + hi) / 2
        if pieces[place.i].point(u).dot(direction) >= point(place).dot(direction) { place.u = u }
        return place
    }
}

extension Vec3 {
    fileprivate func distance(to p: Vec3) -> Double { (self - p).length }
}

extension ModelerBody {

    /// The plane a Follow Path joins its two shapes in: the start shape, the
    /// end shape and the path all lie in it (each end within 5 degrees of
    /// lying flat to the path). Nil when that is not the case.
    func flatJoinPlane(face faceID: Int, path: ModelerSweepPath, stops: [(id: Int, at: Double)],
                       hold: ModelerSweepHold) -> ModelerPlane? {
        guard stops.count == 1, let stop = stops.first, stop.at > 1 - 1e-6,
              let s0 = ModelerSweep.startFrame(of: path, hold: hold),
              let s1 = ModelerSweep.frame(of: path, hold: hold, at: 1),
              let a = joinNormal(of: faceID, along: s0.along), let b = joinNormal(of: stop.id, along: s1.along) else { return nil }
        let limit = ModelerBlend.shallowestMeeting
        guard ModelerBlend.meeting(s0.along, a) < limit, ModelerBlend.meeting(s1.along, b) < limit else { return nil }
        let pts = path.joints(detail: .standard).points
        guard let first = pts.first, let last = pts.last else { return nil }
        let chord = last - first
        let length = zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
        guard length > 0 else { return nil }
        let nA = a.normalized
        var nB = b.normalized
        if nB.dot(nA) < 0 { nB = -nB }
        // The path's own plane, or for a straight path the shapes' facing
        // with its part along the path taken out.
        var far: (Vec3, Double)?
        if chord.length > 1e-12 {
            let d = chord.normalized
            for p in pts {
                let off = (p - first) - d * (p - first).dot(d)
                if off.length > (far?.1 ?? 1e-6 * length) { far = (off, off.length) }
            }
        }
        var n: Vec3
        if let (off, _) = far {
            n = chord.cross(off).normalized
        } else {
            let d = chord.length > 1e-12 ? chord.normalized : s0.along
            let m = nA + nB
            n = m - d * m.dot(d)
            guard n.length > 1e-9 else { return nil }
            n = n.normalized
        }
        if n.dot(nA) < 0 { n = -n }
        // Both shapes lie within the limit of that plane, and the path in it.
        guard ModelerCurveSampler.angle(nA, n) < limit, ModelerCurveSampler.angle(nB, n) < limit else { return nil }
        let plane = ModelerPlane(origin: first, normal: n)
        let tol = 1e-4 * length + 1e-7
        guard pts.allSatisfy({ abs(plane.distance(to: $0)) <= tol }) else { return nil }
        return plane
    }

    /// The way an end of a flat join faces: a face's or shape's plane, a
    /// curve's own plane, and for a straight line the plane holding it and
    /// the path's way `d` there (nil when the path runs along it).
    func joinNormal(of id: Int, along d: Vec3) -> Vec3? {
        if let flat = flatPlane(of: id) { return flat.normal }
        guard let (pts, own) = lineShape(id), let first = pts.first, let last = pts.last else { return nil }
        if let own { return own.normal }
        let n = d.cross(last - first)
        return n.length > 1e-12 ? n.normalized : nil
    }

    /// The outline of a lone flat face or shape as pieces, laid into `plane`;
    /// a line or a curve runs out along itself and back.
    func joinLoop(_ id: Int, in plane: ModelerPlane) throws -> ModelerJoinLoop {
        var start: Vec3
        var segs: [ModelerPathSegment]
        if let shape = paths?[id], shape.flatPlane() != nil {
            (start, segs) = (shape.start, shape.segments)
        } else if isLineEnd(id), let line = paths?[id], let back = line.reversed() {
            (start, segs) = (line.start, line.segments + back.segments)
        } else {
            guard let face = faces[id], face.loops.count == 1, let loop = face.loops.first else {
                throw ModelerError.wouldBreak("a shape with a hole cannot be joined yet")
            }
            guard standsAlone(id) else { throw ModelerError.wouldBreak("a face of a solid cannot be joined flat") }
            (start, segs) = segments(of: loop)
        }
        if let end = ModelerSweepPath.end(of: start, segs), (end - start).length > Self.tolerance { segs.append(.line(to: start)) }
        var pieces: [ModelerJoinPiece] = []
        var cursor = start
        for s in segs {
            if case .helix = s { throw ModelerError.notAFlatFace }
            let piece = ModelerJoinPiece(from: cursor, seg: s)
            pieces.append(piece.mapped(plane.project))
            cursor = piece.to
        }
        guard pieces.count >= 1 else { throw ModelerError.tooFewCorners }
        return ModelerJoinLoop(pieces: pieces)
    }

    /// The one flat shape joining `faceID` to `endID` along `path`, all in
    /// `plane`: the start shape's far side, the band's left side, the end
    /// shape's far side, the band's right side.
    func flatJoin(face faceID: Int, end endID: Int, path: ModelerSweepPath, in plane: ModelerPlane) throws -> ModelerSweepPath {
        let A = try joinLoop(faceID, in: plane), B = try joinLoop(endID, in: plane)
        let n = plane.normal
        // The path as points by length, in the plane.
        let C = path.joints(detail: .standard).points.map(plane.project)
        var along = [0.0]
        for i in 1..<C.count { along.append(along[i - 1] + (C[i] - C[i - 1]).length) }
        guard C.count >= 2, let total = along.last, total > 0 else { throw ModelerError.tooFewCorners }
        func at(_ s: Double) -> Vec3 {
            let d = min(total, max(0, s * total))
            var k = 0
            while k + 2 < C.count, along[k + 1] < d { k += 1 }
            let run = along[k + 1] - along[k]
            let t = run > 0 ? (d - along[k]) / run : 0
            return C[k] + (C[k + 1] - C[k]) * t
        }
        func direction(_ s: Double) -> Vec3 {
            let h = 0.004
            let a = at(max(0, s - h)), b = at(min(1, s + h))
            return (b - a).normalized
        }
        func left(_ s: Double) -> Vec3 { n.cross(direction(s)).normalized }
        let size = max(total, Self.size(of: A.pieces.map(\.from) + B.pieces.map(\.from)))
        let P0 = at(0), P1 = at(1), T0 = direction(0), T1 = direction(1)

        // A side of the band, from a place on A to a place on B.
        let steps = 48
        func side(_ a: Vec3, _ b: Vec3) -> [Vec3] {
            let yA = (a - P0).dot(left(0)), yB = (b - P1).dot(left(1))
            let base0 = P0 + left(0) * yA, base1 = P1 + left(1) * yB
            return (0...steps).map { j in
                let s = Double(j) / Double(steps)
                let base = at(s) + left(s) * (yA + (yB - yA) * s)
                return base + (a - base0) * (1 - s) + (b - base1) * s
            }
        }
        // Each side leaves A and meets B at their widest across the path,
        // nearest the band; on a smooth outline, where the side touches it.
        var ends: [(a: ModelerJoinLoop.Place, b: ModelerJoinLoop.Place)] = []
        var sides: [[Vec3]] = []
        for sign in [1.0, -1.0] {
            var pa = A.support(left(0) * sign, tie: T0, size: size)
            var pb = B.support(left(1) * sign, tie: -T1, size: size)
            var run = side(A.point(pa), B.point(pb))
            for _ in 0..<12 {
                var moved = false
                if !A.isCorner(pa), run.count > 1 {
                    let t = (run[1] - run[0]).normalized
                    let q = A.support(n.cross(t).normalized * sign, tie: T0, size: size)
                    if (A.point(q) - A.point(pa)).length > 1e-9 * size { (pa, moved) = (q, true) }
                }
                if !B.isCorner(pb), run.count > 1 {
                    let t = (run[run.count - 1] - run[run.count - 2]).normalized
                    let q = B.support(n.cross(t).normalized * sign, tie: -T1, size: size)
                    if (B.point(q) - B.point(pb)).length > 1e-9 * size { (pb, moved) = (q, true) }
                }
                run = side(A.point(pa), B.point(pb))
                if !moved { break }
            }
            ends.append((pa, pb))
            sides.append(run)
        }
        let (aL, bL) = ends[0], (aR, bR) = ends[1]
        let tol = Self.tolerance * 10
        guard (A.point(aL) - A.point(aR)).length > tol, (B.point(bL) - B.point(bR)).length > tol else {
            throw ModelerError.wouldBreak("a shape has no width across the path to join")
        }
        // The far side of each: of its two halves between the band's sides,
        // the one lying further from the band.
        func mean(_ pieces: [ModelerJoinPiece], _ origin: Vec3, _ dir: Vec3) -> Double {
            let pts = pieces.flatMap { p in (0..<8).map { p.point(Double($0) / 8) } }
            return pts.reduce(0) { $0 + ($1 - origin).dot(dir) } / Double(max(1, pts.count))
        }
        let aOne = A.walk(from: aL, to: aR, tolerance: tol), aTwo = A.walk(from: aR, to: aL, tolerance: tol)
        let farA = mean(aOne, P0, T0) < mean(aTwo, P0, T0) ? aOne.reversed().map(\.reversed) : aTwo
        let bOne = B.walk(from: bL, to: bR, tolerance: tol), bTwo = B.walk(from: bR, to: bL, tolerance: tol)
        let farB = mean(bOne, P1, T1) > mean(bTwo, P1, T1) ? bOne : bTwo.reversed().map(\.reversed)
        // A side as a line when it runs straight, else smooth curves through it.
        func sideSegments(_ run: [Vec3]) -> [ModelerPathSegment] {
            guard let a = run.first, let b = run.last else { return [] }
            let d = (b - a).normalized
            let straight = run.allSatisfy { p in ((p - a) - d * (p - a).dot(d)).length <= 1e-9 * size }
            if straight { return [.line(to: b)] }
            let k = 12
            let stride = run.count / k
            let pts = (0...k).map { run[min(run.count - 1, $0 * stride)] }.dropLast() + [b]
            let q = Array(pts)
            return (0..<(q.count - 1)).map { j in
                let p0 = j > 0 ? q[j - 1] : q[0] * 2 - q[1]
                let p3 = j + 2 < q.count ? q[j + 2] : q[q.count - 1] * 2 - q[q.count - 2]
                return .curve(q[j] + (q[j + 1] - p0) * (1.0 / 6), q[j + 1] - (p3 - q[j]) * (1.0 / 6), to: q[j + 1])
            }
        }
        var segs = sideSegments(sides[0])
        segs += farB.map(\.seg)
        segs += sideSegments(sides[1].reversed())
        segs += farA.map(\.seg)
        let joined = ModelerSweepPath(start: A.point(aL), segments: segs, closed: true)
        guard let flat = joined.flatPlane() else { throw ModelerError.wouldBreak("the joined shape is not flat") }
        if ModelerTriangulate.crossesItself(joined.joints(detail: .standard).points.map(flat.local)) {
            throw ModelerError.wouldBreak("the joined outline crosses itself")
        }
        return joined
    }
}
