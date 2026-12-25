import Foundation

// MARK: - A copy of an outline a set distance inside or outside it
//
// The outline is straight sides and arcs of true circles. Each side is moved
// out by the distance (a line along its normal, an arc to a bigger or smaller
// circle about the same centre). Where that opens a gap at a corner the two
// sides are run on until they meet, so corners stay sharp; where it makes them
// cross, or leaves a short side no room, only the parts that are really that
// far from the outline are kept, and those join up into the copy. Then, when
// asked, every corner is rounded with an arc of the offset's own radius:
// outward round a corner that is the arc round the old corner, as a pencil run
// round the shape at that distance would draw.
//
// A copy that would fall into two pieces, or into none, is refused.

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

extension OffsetPath {
    typealias P = (Double, Double)

    /// The copy of `sides` (anticlockwise round the plane's normal) `d` outside
    /// them, or inside when it is negative.
    init(_ sides: [ModelerSide], plane: ModelerPlane, by d: Double, round: Bool) throws {
        guard abs(d) > ModelerBody.tolerance * 100 else { throw ModelerError.zeroDistance }
        // A whole circle: a circle.
        if sides.count == 1, case .arc(let c, let r, _, _) = sides[0].curve {
            guard r + d > ModelerBody.tolerance * 1000 else { throw ModelerError.tooFewCorners }
            self.init(plane: plane, shape: .circle(centre: plane.point(c.0, c.1), radius: r + d))
            return
        }
        guard sides.count >= 2 else { throw ModelerError.tooFewCorners }
        var ring = try Self.trimmed(Self.moved(sides, by: d), from: sides, by: d)
        if ring.count == 1, case .arc(let c, let r, _, _) = ring[0].curve {
            self.init(plane: plane, shape: .circle(centre: plane.point(c.0, c.1), radius: r))
            return
        }
        guard ring.count >= 2 else { throw ModelerError.tooFewCorners }
        if round { ring = try (try? Self.rounded(ring, by: abs(d))) ?? Self.opened(ring, by: abs(d)) }
        self.init(plane: plane, shape: .pieces(ring.map { s in
            let start = plane.point(s.start.0, s.start.1)
            switch s.curve {
            case .line: return Piece(start: start, curve: .line)
            case .arc(let c, let r, _, let sweep):
                return Piece(start: start, curve: .arc(centre: plane.point(c.0, c.1), axis: sweep > 0 ? plane.normal : -plane.normal, radius: r))
            }
        }))
    }

    /// The way a curve runs at one of its ends, unit length.
    static func way(_ c: Curve2, atEnd: Bool) -> P {
        switch c {
        case .line(let a, let b):
            let l = hypot(b.0 - a.0, b.1 - a.1)
            return ((b.0 - a.0) / l, (b.1 - a.1) / l)
        case .arc(_, _, let a0, let sweep):
            let a = a0 + (atEnd ? sweep : 0), s = sweep > 0 ? 1.0 : -1.0
            return (-sin(a) * s, cos(a) * s)
        }
    }

    /// A curve moved `d` to the right of the way it runs; nil for an arc with
    /// no radius left.
    static func moved(_ c: Curve2, by d: Double) -> Curve2? {
        switch c {
        case .line(let a, let b):
            let u = way(c, atEnd: false)
            return .line((a.0 + u.1 * d, a.1 - u.0 * d), (b.0 + u.1 * d, b.1 - u.0 * d))
        case .arc(let o, let r, let a0, let sweep):
            let r2 = sweep > 0 ? r + d : r - d
            return r2 > ModelerBody.tolerance * 100 ? .arc(centre: o, radius: r2, start: a0, sweep: sweep) : nil
        }
    }

    static func turn(_ u: P, _ v: P) -> Double { u.0 * v.1 - u.1 * v.0 }

    /// Where the line or the whole circle of `x` meets that of `y`, nearest `p`.
    static func meeting(_ x: Curve2, _ y: Curve2, near p: P) -> P? {
        func whole(_ c: Curve2) -> Curve2 {
            switch c {
            case .line(let a, _):
                let u = way(c, atEnd: false), far = 1e4 + 10 * (Curve2.gap(a, p) + abs(p.0) + abs(p.1))
                return .line((a.0 - u.0 * far, a.1 - u.1 * far), (a.0 + u.0 * far, a.1 + u.1 * far))
            case .arc(let o, let r, let a0, _):
                return .arc(centre: o, radius: r, start: a0, sweep: 2 * .pi)
            }
        }
        // Two lines exactly, however long they are taken to be.
        if case .line(let a, _) = x, case .line(let b, _) = y {
            let u = way(x, atEnd: false), v = way(y, atEnd: false), den = turn(u, v)
            guard abs(den) > 1e-12 else { return nil }
            let t = turn((b.0 - a.0, b.1 - a.1), v) / den
            return (a.0 + u.0 * t, a.1 + u.1 * t)
        }
        return Curve2.meetings(whole(x), whole(y), tol: 1e-9)
            .filter { q in
                // Not an end of a line taken to be long.
                Curve2.gap(q, p) < 1e4
            }
            .min { Curve2.gap($0, p) < Curve2.gap($1, p) }
    }

    /// `c` run on, back or forward, until it reaches `p` on its line or circle.
    static func runOn(_ c: Curve2, to p: P, atEnd: Bool) -> Curve2 {
        switch c {
        case .line(let a, let b):
            return atEnd ? .line(a, p) : .line(p, b)
        case .arc(let o, let r, let a0, let sweep):
            let s = sweep > 0 ? 1.0 : -1.0
            let edge = atEnd ? a0 + sweep : a0
            var more = ((atan2(p.1 - o.1, p.0 - o.0) - edge) * (atEnd ? s : -s)).truncatingRemainder(dividingBy: 2 * .pi)
            if more < -1e-9 { more += 2 * .pi }
            return atEnd ? .arc(centre: o, radius: r, start: a0, sweep: sweep + s * more)
                : .arc(centre: o, radius: r, start: a0 - s * more, sweep: sweep + s * more)
        }
    }

    /// Every side moved, and run on to its neighbour where the move opened a
    /// gap between them.
    /// (With `arcs`, by an arc round the old corner instead.)
    static func moved(_ sides: [ModelerSide], by d: Double, arcs: Bool = false) -> [ModelerSide] {
        let n = sides.count
        var out = sides.map { s in moved(s.curve, by: d).map { ModelerSide(curve: $0, run: s.run) } }
        // Where the move made two neighbours cross, each stops at the crossing:
        // found from the two themselves, since between two sides almost in line
        // the ends past it are as far from the outline as anything kept. A side
        // that has no room left between its two crossings is left as it is, for
        // `trimmed` to drop.
        var stops: [(from: P?, to: P?)] = Array(repeating: (nil, nil), count: n)
        for i in 0..<n {
            let j = (i + 1) % n
            guard let x = out[i]?.curve, let y = out[j]?.curve,
                  turn(way(sides[i].curve, atEnd: true), way(sides[j].curve, atEnd: false)) * d < 0,
                  let p = meeting(x, y, near: x.point(at: 1)),
                  x.parameter(of: p, tol: 1e-9) != nil, y.parameter(of: p, tol: 1e-9) != nil else { continue }
            stops[i].to = p
            stops[j].from = p
        }
        for i in 0..<n {
            guard let c = out[i]?.curve, let a = stops[i].from.flatMap({ c.parameter(of: $0, tol: 1e-9) }),
                  let b = stops[i].to.flatMap({ c.parameter(of: $0, tol: 1e-9) }), a >= b else { continue }
            stops[i] = (nil, nil)
            stops[(i + n - 1) % n].to = nil
            stops[(i + 1) % n].from = nil
        }
        for i in 0..<n {
            guard let c = out[i]?.curve else { continue }
            let (from, to) = stops[i]
            switch c {
            case .line(let a, let b):
                out[i]?.curve = .line(from ?? a, to ?? b)
            case .arc(let o, let r, let a0, let sweep):
                let t0 = from.flatMap { c.parameter(of: $0, tol: 1e-9) } ?? 0, t1 = to.flatMap { c.parameter(of: $0, tol: 1e-9) } ?? 1
                out[i]?.curve = .arc(centre: o, radius: r, start: a0 + sweep * t0, sweep: sweep * (t1 - t0))
            }
        }
        var joins: [Int: ModelerSide] = [:]
        for i in 0..<n {
            let j = (i + 1) % n
            guard let x = out[i], let y = out[j] else { continue }
            let t = turn(way(sides[i].curve, atEnd: true), way(sides[j].curve, atEnd: false))
            guard t * d > 0, Curve2.gap(x.end, y.start) > 1e-12 else { continue }
            let corner = sides[i].end
            // As far as a sharp corner reaches, and no further: where the two
            // never meet, an arc round the old corner joins them.
            if !arcs, let p = meeting(x.curve, y.curve, near: x.end), Curve2.gap(p, corner) < 50 * abs(d) {
                out[i]?.curve = runOn(x.curve, to: p, atEnd: true)
                out[j]?.curve = runOn(y.curve, to: p, atEnd: false)
            } else {
                let a = atan2(x.end.1 - corner.1, x.end.0 - corner.0)
                var sweep = atan2(y.start.1 - corner.1, y.start.0 - corner.0) - a
                if d > 0, sweep < 0 { sweep += 2 * .pi }
                if d < 0, sweep > 0 { sweep -= 2 * .pi }
                joins[i] = ModelerSide(curve: .arc(centre: corner, radius: abs(d), start: a, sweep: sweep))
            }
        }
        return out.indices.flatMap { i in [out[i], joins[i]].compactMap { $0 } }
    }

    static func isInside(_ q: P, _ sides: [ModelerSide], ring: [P]) -> Bool {
        // Beside an arc, by the arc itself, not the chords that draw it.
        if let near = sides.min(by: { ModelerBody.distance(q, to: $0.curve) < ModelerBody.distance(q, to: $1.curve) }),
           case .arc(let o, let r, _, let sweep) = near.curve,
           abs(abs(Curve2.gap(q, o) - r) - ModelerBody.distance(q, to: near.curve)) < 1e-12, abs(Curve2.gap(q, o) - r) < 0.1 * r {
            return (Curve2.gap(q, o) < r) == (sweep > 0)
        }
        return ModelerTriangulate.contains(ring, q, strictly: false)
    }

    /// The parts of the moved sides that are `d` from the outline they were
    /// moved from, joined end to end.
    static func trimmed(_ raw: [ModelerSide], from sides: [ModelerSide], by d: Double) throws -> [ModelerSide] {
        let tol = 1e-7
        let outline = ModelerBody.ring(sides, detail: .standard)
        var kept: [ModelerSide] = []
        for (i, s) in raw.enumerated() {
            var ts = [0.0, 1.0]
            for (j, o) in raw.enumerated() where j != i {
                for p in Curve2.meetings(s.curve, o.curve, tol: tol) {
                    if let t = s.curve.parameter(of: p, tol: tol) { ts.append(t) }
                }
            }
            ts.sort()
            var from = 0.0
            for t in ts.dropFirst() where s.curve.length(from: from, to: t) > tol * 4 {
                defer { from = t }
                let mid = s.curve.point(at: (from + t) / 2)
                guard ModelerBody.distance(mid, to: sides) >= abs(d) - tol * 10, isInside(mid, sides, ring: outline) == (d < 0) else { continue }
                switch s.curve {
                case .line: kept.append(ModelerSide(curve: .line(s.curve.point(at: from), s.curve.point(at: t)), run: s.run))
                case .arc(let c, let r, let a0, let sweep):
                    kept.append(ModelerSide(curve: .arc(centre: c, radius: r, start: a0 + sweep * from, sweep: sweep * (t - from)), run: s.run))
                }
            }
        }
        guard var last = kept.first else { throw ModelerError.tooFewCorners }
        // Joined end to end into one loop, using every part.
        var ring = [kept.removeFirst()]
        while !kept.isEmpty {
            guard let k = kept.indices.min(by: { Curve2.gap(kept[$0].start, last.end) < Curve2.gap(kept[$1].start, last.end) }),
                  Curve2.gap(kept[k].start, last.end) <= tol * 20 else { throw ModelerError.tooFewCorners }
            last = kept.remove(at: k)
            ring.append(last)
        }
        guard Curve2.gap(last.end, ring[0].start) <= tol * 20 else { throw ModelerError.tooFewCorners }
        ring = ModelerBody.joined(ring)
        let flat = ModelerBody.ring(ring, detail: .standard)
        guard flat.count >= 3, ModelerTriangulate.signedArea(flat) > 0, !ModelerTriangulate.crossesItself(flat) else {
            throw ModelerError.tooFewCorners
        }
        return ring
    }

    /// Its corners rounded where the arc takes up more than the sides next to
    /// it, as beside an edge whose radius changes, drawn in short straight
    /// steps: stepped in by `rho` and back out, which leaves the arc of a
    /// circle rolled round inside it. An inside corner stays as it is.
    static func opened(_ ring: [ModelerSide], by rho: Double) throws -> [ModelerSide] {
        let inner = try trimmed(moved(ring, by: -rho, arcs: true), from: ring, by: -rho)
        return try trimmed(moved(inner, by: rho, arcs: true), from: inner, by: rho)
    }

    /// Every corner rounded with an arc of radius `rho` touching both sides.
    static func rounded(_ ring: [ModelerSide], by rho: Double) throws -> [ModelerSide] {
        let n = ring.count
        var fillets: [Int: (arc: Curve2, from: P, to: P)] = [:]   // by the side before it
        for i in 0..<n {
            let x = ring[i], y = ring[(i + 1) % n]
            if let a = x.run, a == y.run { continue }
            let u = way(x.curve, atEnd: true), v = way(y.curve, atEnd: false), t = turn(u, v)
            // Running straight on: no corner.
            if abs(t) < 1e-6, u.0 * v.0 + u.1 * v.1 > 0 { continue }
            // Its middle is `rho` to the side the corner turns to, off both.
            let s = t > 0 ? -rho : rho
            guard let a = moved(x.curve, by: s), let b = moved(y.curve, by: s), let o = meeting(a, b, near: x.end) else {
                throw ModelerError.tooFewCorners
            }
            let p = x.curve.snapped(o), q = y.curve.snapped(o)
            let a0 = atan2(p.1 - o.1, p.0 - o.0)
            var sweep = atan2(q.1 - o.1, q.0 - o.0) - a0
            if t > 0, sweep < 0 { sweep += 2 * .pi }
            if t < 0, sweep > 0 { sweep -= 2 * .pi }
            fillets[i] = (.arc(centre: o, radius: rho, start: a0, sweep: sweep), p, q)
        }
        var out: [ModelerSide] = []
        for i in 0..<n {
            let c = ring[i].curve, tol = ModelerBody.tolerance * 1000
            // From where the corner before leaves it to where the next takes it.
            var ends = (0.0, 1.0)
            for (k, p) in [(0, fillets[(i + n - 1) % n]?.to), (1, fillets[i]?.from)] {
                guard let p else { continue }
                guard let t = c.parameter(of: p, tol: tol) else { throw ModelerError.tooFewCorners }
                if k == 0 { ends.0 = t } else { ends.1 = t }
            }
            let left = c.length(from: ends.0, to: ends.1) * (ends.1 > ends.0 ? 1 : -1)
            guard left > -tol else { throw ModelerError.tooFewCorners }
            if left > tol {
                switch c {
                case .line: out.append(ModelerSide(curve: .line(fillets[(i + n - 1) % n]?.to ?? c.point(at: 0), fillets[i]?.from ?? c.point(at: 1)), run: ring[i].run))
                case .arc(let o, let r, let a0, let sweep):
                    out.append(ModelerSide(curve: .arc(centre: o, radius: r, start: a0 + sweep * ends.0, sweep: sweep * (ends.1 - ends.0)), run: ring[i].run))
                }
            }
            if let f = fillets[i] { out.append(ModelerSide(curve: f.arc)) }
        }
        return out
    }
}
