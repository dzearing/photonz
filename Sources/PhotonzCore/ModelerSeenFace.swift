import Foundation

// MARK: - A face as it is seen
//
// A rounded or bevelled edge is kept beside the sharp body and built when the
// body is drawn (`ModelerSoften.swift`), so a face's own loops run where its
// edges were before the rounding. A person works on the face they see: its
// outline cut back to where each round meets it. This is that outline, as
// straight sides and true arcs, for what works on a face (Offset, the sizes in
// Properties, the agent's readout), and the way back: a stroke that ends on
// the edge seen is carried on under the round to the sharp edge it stands for,
// so it divides the face it looks like it divides and stays right when the
// round's size changes.

/// One side of a face's outline, in its plane's own two directions.
struct ModelerSide {
    var curve: Curve2
    /// Sides that together draw one curve (a flattened round's end, the edge
    /// of a round whose radius changes): the corners between them are not
    /// corners of the face.
    var run: Int?

    var start: (Double, Double) { curve.point(at: 0) }
    var end: (Double, Double) { curve.point(at: 1) }
}

extension ModelerBody {

    /// The rounds as built, for reading faces as they are seen: `given` when
    /// the caller has them already, nil with nothing soft.
    func seenSoft(_ given: ModelerSoftened? = nil) -> ModelerSoftened? {
        guard softenings?.isEmpty == false else { return nil }
        return given ?? softened(detail: .standard)
    }

    /// Each flat face's triangles as drawn, the rounds taken off it.
    static func seenFaceTriangles(_ soft: ModelerSoftened) -> [Int: [(Vec3, Vec3, Vec3)]] {
        var out: [Int: [(Vec3, Vec3, Vec3)]] = [:]
        for t in soft.triangles { if case .face(let id) = t.owner { out[id, default: []].append(t.p) } }
        return out
    }

    /// A flat face's outline (or a hole's) as it is seen, anticlockwise
    /// round its normal: straight sides and arcs, sides in one line joined.
    /// With `sharp` it is where the edges were before any rounding. Nil for a
    /// face that is not flat or a hole it does not have.
    func seenSides(_ faceID: Int, hole: Int = 0, soft given: ModelerSoftened? = nil,
                   sharp: Bool = false) -> (sides: [ModelerSide], plane: ModelerPlane)? {
        guard let f = faces[faceID], case .plane(let plane) = f.surface, f.loops.indices.contains(hole) else { return nil }
        let soft = sharp ? nil : seenSoft(given)
        let loop = f.loops[hole]
        let corners: [(points: [Vec3], curved: Bool)] = loop.indices.map { i in
            let key = "\(faceID).\(hole).\(i)"
            if let take = soft?.cornerTakes[key], !take.isEmpty { return (take, soft?.curvedCorners.contains(key) == true) }
            return ([soft?.cornerPoints[key] ?? position(start(of: loop[i]))], false)
        }
        var out: [ModelerSide] = []
        var runs = 0
        func chords(_ points: [Vec3]) {
            runs += 1
            for (a, b) in zip(points, points.dropFirst()) where (b - a).length > Self.tolerance {
                out.append(ModelerSide(curve: .line(plane.local(a), plane.local(b)), run: points.count > 2 ? runs : nil))
            }
        }
        for (i, c) in loop.enumerated() {
            let (points, curved) = corners[i]
            if points.count > 1 {
                if curved, let arc = Self.arc(through: points.map(plane.local)) {
                    out.append(ModelerSide(curve: arc))
                } else {
                    chords(points)
                }
            }
            guard let from = points.last, let to = corners[(i + 1) % loop.count].points.first, let e = edges[c.edge] else { continue }
            if case .arc = e.curve {
                let whole = curve2(c.edge, plane: plane)
                guard case .arc(let centre, let r, let a0, let sweep) = whole else { continue }
                out.append(ModelerSide(curve: c.forward ? whole : .arc(centre: centre, radius: r, start: a0 + sweep, sweep: -sweep)))
            } else if let b = soft?.between[c.edge] {
                chords([from] + (c.forward ? b.left : b.right.reversed()) + [to])
            } else {
                chords([from, to])
            }
        }
        if hole > 0 {
            out = out.reversed().map { s in
                switch s.curve {
                case .line(let a, let b): ModelerSide(curve: .line(b, a), run: s.run)
                case .arc(let c, let r, let a0, let sweep):
                    ModelerSide(curve: .arc(centre: c, radius: r, start: a0 + sweep, sweep: -sweep), run: s.run)
                }
            }
        }
        return (Self.joined(out), plane)
    }

    /// The arc of a true circle through every one of `points`, in order; nil
    /// when they are not on one.
    static func arc(through points: [(Double, Double)]) -> Curve2? {
        guard points.count >= 3, let a = points.first, let c = points.last else { return nil }
        let b = points[points.count / 2]
        let (bx, by, cx, cy) = (b.0 - a.0, b.1 - a.1, c.0 - a.0, c.1 - a.1)
        let den = 2 * (bx * cy - by * cx)
        guard abs(den) > 1e-18 else { return nil }
        let b2 = bx * bx + by * by, c2 = cx * cx + cy * cy
        let o = (a.0 + (cy * b2 - by * c2) / den, a.1 + (bx * c2 - cx * b2) / den)
        let r = Curve2.gap(a, o)
        guard r.isFinite, r > tolerance, points.allSatisfy({ abs(Curve2.gap($0, o) - r) < 1e-6 * r }) else { return nil }
        let a0 = atan2(a.1 - o.1, a.0 - o.0)
        var sweep = atan2(c.1 - o.1, c.0 - o.0) - a0
        if den > 0 { while sweep <= 0 { sweep += 2 * .pi } } else { while sweep >= 0 { sweep -= 2 * .pi } }
        return .arc(centre: o, radius: r, start: a0, sweep: sweep)
    }

    /// Neighbouring sides on one line, or on one circle, as one side.
    static func joined(_ sides: [ModelerSide]) -> [ModelerSide] {
        func together(_ x: ModelerSide, _ y: ModelerSide) -> ModelerSide? {
            guard x.run == nil, y.run == nil else { return nil }
            switch (x.curve, y.curve) {
            case (.line(let a, let b), .line(_, let d)):
                let u = (b.0 - a.0, b.1 - a.1), v = (d.0 - b.0, d.1 - b.1)
                let lu = hypot(u.0, u.1), lv = hypot(v.0, v.1)
                guard abs(u.0 * v.1 - u.1 * v.0) <= 1e-9 * lu * lv, u.0 * v.0 + u.1 * v.1 > 0 else { return nil }
                return ModelerSide(curve: .line(a, d))
            case (.arc(let c, let r, let a0, let s), .arc(let c2, let r2, _, let s2)):
                guard Curve2.gap(c, c2) <= 1e-9 * r, abs(r - r2) <= 1e-9 * r, (s > 0) == (s2 > 0) else { return nil }
                let sweep = abs(abs(s + s2) - 2 * .pi) < 1e-9 ? (s > 0 ? 2 * .pi : -2 * .pi) : s + s2
                return ModelerSide(curve: .arc(centre: c, radius: r, start: a0, sweep: sweep))
            default:
                return nil
            }
        }
        var out: [ModelerSide] = []
        for s in sides {
            if let last = out.last, let one = together(last, s) { out[out.count - 1] = one } else { out.append(s) }
        }
        while out.count > 1, let last = out.last, let first = out.first, let one = together(last, first) {
            out.removeLast()
            out[0] = one
        }
        return out
    }

    /// Sides as a closed run of points, the first not repeated.
    static func ring(_ sides: [ModelerSide], detail: ModelerDetail) -> [(Double, Double)] {
        sides.flatMap { s -> [(Double, Double)] in
            guard case .arc(_, let r, _, let sweep) = s.curve else { return [s.start] }
            let n = max(s.curve.isClosed ? 12 : 2, detail.segments(radius: r, sweep: abs(sweep)))
            return (0..<n).map { s.curve.point(at: Double($0) / Double(n)) }
        }
    }

    /// How far `q` is from the nearest of `sides`.
    static func distance(_ q: (Double, Double), to sides: [ModelerSide]) -> Double {
        sides.reduce(.infinity) { min($0, distance(q, to: $1.curve)) }
    }

    static func distance(_ q: (Double, Double), to curve: Curve2) -> Double {
        switch curve {
        case .line(let a, let b):
            return distance2(q, a, b)
        case .arc(let c, let r, let a0, let sweep):
            var d = (atan2(q.1 - c.1, q.0 - c.0) - a0) * (sweep > 0 ? 1 : -1)
            d = d.truncatingRemainder(dividingBy: 2 * .pi)
            if d < 0 { d += 2 * .pi }
            if d <= abs(sweep) + 1e-12 { return abs(Curve2.gap(q, c) - r) }
            return min(Curve2.gap(q, curve.point(at: 0)), Curve2.gap(q, curve.point(at: 1)))
        }
    }

    // MARK: Room for a round

    /// How far back from `edge` a round can run on the faces beside it.
    ///
    /// Something in the way takes the whole distance up to it, less what a
    /// round of its own already takes: a hole or an inset, or a line drawn on
    /// the face. The edge across the same outline leaves half, so it can be
    /// softened as far, unless it is soft already. An edge softened in the same
    /// step (`together`) always leaves half. With `fitting` the question is
    /// only whether a round already there still fits what is there now.
    func softRoom(_ edge: Int, together: Set<Int> = [], fitting: Bool = false) -> Double {
        guard let e = edges[edge] else { return 0 }
        let a = position(e.start), d = (position(e.end) - a).normalized, length = (position(e.end) - a).length
        let uses = edgeUses()
        let most = fitting ? 1.0 : 0.98
        var room = Double.infinity
        for u in uses[edge] ?? [] {
            guard let f = faces[u.face], case .plane(let plane) = f.surface else { continue }
            // Into the face from the edge; past the edge the other way (a wall
            // that rises beyond its end) nothing is in the way.
            let into = u.forward ? plane.normal.cross(d) : d.cross(plane.normal)
            /// Whether an edge runs across from this one, not beyond its end.
            func isAcross(_ id: Int) -> Bool {
                guard let o = edges[id], case .line = o.curve else { return true }
                let s = (position(o.start) - a).dot(d), t = (position(o.end) - a).dot(d)
                return max(s, t) > 1e-6 && min(s, t) < length - 1e-6
            }
            for (li, loop) in f.loops.enumerated() {
                for (ci, c) in loop.enumerated() {
                    let before = loop[(ci + loop.count - 1) % loop.count]
                    for (k, p) in samples(of: c, detail: .coarse).dropLast().enumerated() {
                        let off = p - a, across = off - d * off.dot(d), far = across.length
                        guard far > 1e-9, across.dot(into) > 0 else { continue }
                        let way = across / far
                        var taken = 0.0, half = false
                        for near in k == 0 ? [before, c] : [c] where near.edge != edge && isAcross(near.edge) {
                            // How squarely it faces the edge being softened.
                            var facing = 1.0
                            if case .line? = edges[near.edge]?.curve {
                                let run = (position(end(of: near)) - position(start(of: near))).normalized
                                facing = -plane.normal.cross(run).dot(way)
                            }
                            guard facing > 0.05 else { continue }
                            if !fitting, together.contains(near.edge) {
                                half = true
                            } else if let s = softenings?[near.edge], let g = softGeometry(near.edge, s, uses: uses[near.edge]) {
                                taken = max(taken, g.setback * facing)
                            } else if !fitting, li == u.loop, !isFlat(across: near.edge, uses: uses) {
                                half = true
                            }
                        }
                        room = min(room, half ? far * 0.5 * 0.98 : (far - taken) * most)
                    }
                }
            }
        }
        return room.isFinite ? max(0, room) : 0
    }

    /// Whether the two faces an edge joins lie in one plane: a line drawn on
    /// a face, which no round goes on.
    private func isFlat(across edge: Int, uses: [Int: [(face: Int, loop: Int, index: Int, forward: Bool)]]) -> Bool {
        guard let us = uses[edge], us.count == 2, case .plane(let p)? = faces[us[0].face]?.surface,
              case .plane(let q)? = faces[us[1].face]?.surface else { return false }
        return p.normal.dot(q.normal) > 1 - 1e-9
    }

    // MARK: Strokes that end on the edge seen

    /// The part of a flat face a round has replaced: from its sharp edge
    /// `back` into the face.
    struct SeenStrip {
        var a: Vec3
        /// Unit, along the sharp edge.
        var along: Vec3
        var length: Double
        /// Unit, into the face.
        var into: Vec3
        var back: Double

        /// How far `p` is into the face from the sharp edge.
        func depth(_ p: Vec3) -> Double { (p - a).dot(into) }
        func spans(_ p: Vec3) -> Bool {
            let t = (p - a).dot(along)
            return t >= -ModelerBody.imprintTolerance && t <= length + ModelerBody.imprintTolerance
        }
        /// Under the round, or on the edge the face shows.
        func covers(_ p: Vec3) -> Bool {
            depth(p) > ModelerBody.imprintTolerance && depth(p) <= back + ModelerBody.imprintTolerance
        }
    }

    /// The strips the rounds of `faceID`'s edges take, and the corners it
    /// shows where two of them meet, each with the sharp corner it stands for.
    func seenStrips(_ faceID: Int) -> (strips: [SeenStrip], corners: [(seen: Vec3, sharp: Vec3)]) {
        guard softenings?.isEmpty == false, let f = faces[faceID], case .plane = f.surface else { return ([], []) }
        let uses = edgeUses()
        var strips: [SeenStrip] = []
        var corners: [(seen: Vec3, sharp: Vec3)] = []
        for loop in f.loops {
            let own: [SeenStrip?] = loop.map { c in
                guard let s = softenings?[c.edge], let g = softGeometry(c.edge, s, uses: uses[c.edge]), g.along == nil else { return nil }
                return SeenStrip(a: g.a, along: g.d, length: (g.b - g.a).length, into: g.left == faceID ? g.wL : g.wR, back: g.setback)
            }
            strips += own.compactMap { $0 }
            for i in loop.indices {
                guard let y = own[i], let x = own[(i + loop.count - 1) % loop.count] else { continue }
                // Back from the corner along each edge until past the other.
                let p = position(start(of: loop[i]))
                let out = away(loop[i].edge, from: start(of: loop[i])), back = away(loop[(i + loop.count - 1) % loop.count].edge, from: start(of: loop[i]))
                let d1 = out.dot(x.into), d2 = back.dot(y.into)
                guard abs(d1) > 1e-9, abs(d2) > 1e-9 else { continue }
                corners.append((p + out * (x.back / d1) + back * (y.back / d2), p))
            }
        }
        return (strips, corners)
    }

    /// A closed shape drawn on `faceID` whose side lies on the edge the face
    /// shows, or under its round, with that side carried on to the sharp edge.
    func carriedUnderRounds(_ outline: ModelerOutline, on faceID: Int) -> ModelerOutline {
        guard case .polygon(let points) = outline, points.count >= 3 else { return outline }
        let strips = seenStrips(faceID).strips
        guard !strips.isEmpty else { return outline }
        return .polygon(Self.carried(points, closed: true, strips))
    }

    /// Sides lying on or under a strip moved out to its sharp edge, the
    /// corners found again where the sides now meet.
    private static func carried(_ points: [Vec3], closed: Bool, _ strips: [SeenStrip]) -> [Vec3] {
        let n = points.count
        let moved: [SeenStrip?] = (0..<(closed ? n : n - 1)).map { i in
            let a = points[i], b = points[(i + 1) % n]
            return strips.first { s in
                s.covers(a) && s.covers(b) && abs(s.depth(a) - s.depth(b)) <= imprintTolerance && (s.spans(a) || s.spans(b))
            }
        }
        guard moved.contains(where: { $0 != nil }) else { return points }
        return points.indices.map { i in
            let p = points[i]
            let x = closed || i > 0 ? moved[(i + moved.count - 1) % moved.count] : nil
            let y = i < moved.count ? moved[i] : nil
            func slid(_ s: SeenStrip, toward q: Vec3) -> Vec3 {
                // Along the side that is not moved, out to the sharp edge.
                let way = (p - q).normalized, rate = -way.dot(s.into)
                return rate > 0.05 ? p + way * (s.depth(p) / rate) : p - s.into * s.depth(p)
            }
            switch (x, y) {
            case (nil, nil): return p
            case (let s?, nil): return i + 1 < n || closed ? slid(s, toward: points[(i + 1) % n]) : p - s.into * s.depth(p)
            case (nil, let s?): return i > 0 || closed ? slid(s, toward: points[(i + n - 1) % n]) : p - s.into * s.depth(p)
            case (let s?, let t?):
                // A corner of two edges, or a point on one long side.
                let q = p - s.into * s.depth(p)
                let turn = 1 - pow(s.into.dot(t.into), 2)
                guard turn > 1e-9 else { return q }
                let slide = (t.into - s.into * t.into.dot(s.into)) / turn
                return q - slide * t.depth(q)
            }
        }
    }

    /// A flat face's outline as seen and as it was before any rounding, for
    /// telling where a stroke that ends on the first meets the second.
    struct SeenRim {
        var plane: ModelerPlane
        var seen: [ModelerSide]
        var sharp: [ModelerSide]
        var ring: [(Double, Double)]
        var strips: [SeenStrip]
        var corners: [(seen: Vec3, sharp: Vec3)]

        /// Straight across the round from `p` to the edge it stands for, for a
        /// line so near a corner that running on it would meet the next edge
        /// (at `r`), under the round's end, instead.
        func foot(_ p: Vec3, missedBy r: Vec3) -> Vec3? {
            let tol = ModelerBody.imprintTolerance
            guard let s = strips.first(where: { $0.spans(p) && abs($0.depth(p) - $0.back) <= tol }), abs(s.depth(r)) > tol else { return nil }
            return p - s.into * s.depth(p)
        }

        /// How near `side` a point is on it. An arc is drawn as short
        /// straight lines, and a point picked on one is a hair inside the arc.
        private static func reach(_ side: ModelerSide) -> Double {
            guard case .arc(_, let r, _, _) = side.curve else { return ModelerBody.imprintTolerance }
            return max(ModelerBody.imprintTolerance, r * 0.01)
        }

        /// The side of the outline seen that `p` is on, when a round has moved
        /// it there.
        private func side(at p: (Double, Double)) -> ModelerSide? {
            guard ModelerBody.distance(p, to: sharp) > ModelerBody.imprintTolerance else { return nil }
            return seen.first { ModelerBody.distance(p, to: $0.curve) <= Self.reach($0) }
        }

        func shows(_ p: Vec3) -> Bool { side(at: plane.local(p)) != nil }

        /// Where the line from `q` ending at `p`, on an edge the face shows,
        /// meets the sharp outline: run on when it comes from the face, cut
        /// back when it comes from outside it. Nil when it does not end there.
        func landing(_ p: Vec3, from q: Vec3) -> (point: Vec3, fromInside: Bool)? {
            let at = plane.local(p), from = plane.local(q)
            let far = Curve2.gap(at, from)
            guard far > ModelerBody.imprintTolerance, let on = side(at: at) else { return nil }
            let way = ((at.0 - from.0) / far, (at.1 - from.1) / far)
            let back = min(far / 2, max(1e-4, 3 * Self.reach(on)))
            let inside = OffsetPath.isInside((at.0 - way.0 * back, at.1 - way.1 * back), seen, ring: ring)
            let size = ring.reduce(far) { max($0, Curve2.gap($1, at)) } * 4
            let line = inside ? Curve2.line(at, (at.0 + way.0 * size, at.1 + way.1 * size)) : .line(at, from)
            let met = sharp.flatMap { Curve2.meetings(line, $0.curve, tol: 1e-9) }.min { Curve2.gap($0, at) < Curve2.gap($1, at) }
            return met.map { (plane.point($0.0, $0.1), inside) }
        }
    }

    /// The outlines of `faceID` a round has moved, its holes' among them.
    func seenRim(_ faceID: Int, soft given: ModelerSoftened? = nil) -> SeenRim? {
        guard let soft = seenSoft(given), let f = faces[faceID], let outer = seenSides(faceID, soft: soft) else { return nil }
        var seen = outer.sides, sharp: [ModelerSide] = []
        for h in f.loops.indices {
            if h > 0 { seen += seenSides(faceID, hole: h, soft: soft)?.sides ?? [] }
            sharp += seenSides(faceID, hole: h, sharp: true)?.sides ?? []
        }
        let (strips, corners) = seenStrips(faceID)
        return SeenRim(plane: outer.plane, seen: seen, sharp: sharp, ring: Self.ring(outer.sides, detail: .standard),
                       strips: strips, corners: corners)
    }

    /// A run of lines drawn on `faceID` carried on under the rounds: a side
    /// along the edge the face shows goes to the sharp edge, and an end on it
    /// runs on, the way it was going, to the sharp edge.
    func carriedUnderRounds(_ points: [Vec3], on faceID: Int, soft: ModelerSoftened? = nil) -> [Vec3] {
        guard points.count >= 2, let rim = seenRim(faceID, soft: soft) else { return points }
        var out = Self.carried(points, closed: false, rim.strips)
        for atStart in [true, false] {
            let p = atStart ? points[0] : points[points.count - 1]
            let i = atStart ? 0 : out.count - 1
            guard out[i] == p else { continue }
            let land = rim.landing(p, from: out[atStart ? 1 : out.count - 2])
            if land?.fromInside != false, let c = rim.corners.first(where: { ($0.seen - p).length <= Self.imprintTolerance }) {
                out.insert(c.sharp, at: atStart ? 0 : out.count)
            } else if let land {
                if land.fromInside, let foot = rim.foot(p, missedBy: land.point) {
                    out.insert(foot, at: atStart ? 0 : out.count)
                } else {
                    out[i] = land.point
                }
            }
        }
        return out
    }

    /// Loose lines in `plane` joined to a stroke through `points` that end on
    /// the edge a face shows, run on to the sharp edge and joined to it: the
    /// strokes before this one, waiting for it to close them.
    mutating func carryWiresUnderRounds(joinedTo points: [Vec3], on plane: ModelerPlane, soft: ModelerSoftened? = nil) -> Bool {
        let tol = Self.imprintTolerance
        guard !wires.isEmpty else { return false }
        let rims = faces.keys.sorted().filter { faceLies($0, in: plane, tol: tol) == true }.compactMap { seenRim($0, soft: soft) }
        guard !rims.isEmpty else { return false }
        var left = wires.sorted().filter { edgeLies($0, in: plane, tol: tol) }
        var reached = points, joined: [Int] = []
        while let i = left.firstIndex(where: { id in
            guard let e = edges[id] else { return false }
            return [e.start, e.end].contains { v in reached.contains { ($0 - position(v)).length <= tol } }
        }) {
            let id = left.remove(at: i)
            joined.append(id)
            if let e = edges[id] { reached += [position(e.start), position(e.end)] }
        }
        var met: [Int: Int] = [:]
        for e in edges.values { met[e.start, default: 0] += 1; met[e.end, default: 0] += 1 }
        var any = false
        for id in joined {
            guard let e = edges[id], case .line = e.curve else { continue }
            for (v, other) in [(e.start, e.end), (e.end, e.start)] where met[v] == 1 {
                let at = position(v), from = position(other)
                let landed = rims.compactMap { r in r.landing(at, from: from).flatMap { l in l.fromInside && r.foot(at, missedBy: l.point) != nil ? nil : l.point } }
                guard let q = landed.first else { continue }
                // Onto a corner already there, or a new one splitting the edge.
                let under = edges.keys.sorted().filter { !wires.contains($0) && onEdge($0, q, tolerance: tol) }
                let corner = edges.values.lazy.flatMap { [$0.start, $0.end] }.first { $0 != v && (position($0) - q).length <= tol }
                    ?? under.first.flatMap { splitEdge($0, at: q) }
                guard let corner else { continue }
                if v == e.start { edges[id]?.start = corner } else { edges[id]?.end = corner }
                any = true
            }
        }
        return any
    }
}
