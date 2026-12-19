import Foundation

// MARK: - From curves to a surface's base
//
// Puts a surface's curves in order, lines up their starts and directions,
// finds where they cross, and says in one sentence what is wrong when they do
// not describe a surface.

struct SkinBuilder {
    let id: Int
    let skin: ModelerSkin
    let paths: [Int: ModelerSweepPath]
    let neighbours: [Int: ModelerSkinSolved]

    /// Curves that should meet may miss by this share of the surface's size
    /// and are drawn together.
    static let slack = 0.004

    func solve() throws -> ModelerSkinSolved {
        let curves = try skin.curves.map { try curve($0) }
        guard !curves.isEmpty else { throw skinRefusal("a surface needs curves to be made from") }
        for (i, c) in skin.curves.enumerated() where skin.curves[..<i].contains(c) && skin.kind != .loft {
            throw skinRefusal("\(c.words) is named twice")
        }
        switch skin.kind {
        case .loft: return try loft(curves)
        case .rails: return try rails(curves)
        case .network: return try network(curves)
        case .edges: return try edges(curves)
        }
    }

    private func curve(_ c: ModelerSkin.Curve) throws -> ModelerSkinCurve {
        switch c {
        case .path(let id):
            guard let p = paths[id] else { throw skinRefusal("there is no drawn curve \(id)") }
            guard let c = ModelerSkinCurve(p) else { throw skinRefusal("curve \(id) has no length") }
            return c
        case .side(let s, let side):
            guard let other = neighbours[s] else { throw skinRefusal("there is no surface \(s)") }
            guard let c = other.edgeCurve(side) else {
                throw skinRefusal("surface \(s) has no \(ModelerSkin.sideWord(side)) edge")
            }
            return c
        }
    }

    private static func extent(_ curves: [ModelerSkinCurve]) -> Double {
        ModelerBody.size(of: curves.flatMap { c in (0...8).map { c.point(Double($0) / 8) } })
    }

    private static func metres(_ d: Double) -> String { String(format: "%g m", (d * 10_000).rounded() / 10_000) }

    // MARK: Loft

    private func loft(_ curves: [ModelerSkinCurve]) throws -> ModelerSkinSolved {
        guard curves.count >= 2 else { throw skinRefusal("a loft needs two or more cross-section curves") }
        let closed = curves[0].closed
        guard curves.allSatisfy({ $0.closed == closed }) else {
            throw skinRefusal("some of the sections are closed and some are open; a loft needs them all one or the other")
        }
        var reads: [SkinRead] = []
        for (k, c) in curves.enumerated() {
            var read = SkinRead(curve: c)
            if closed {
                if k == 0 {
                    // Starts at a corner when it has one, so corners run on
                    // as creases rather than through the middle of a face.
                    if let first = c.corners.first { (read.t0, read.t1) = (first, first + 1) }
                } else {
                    read = Self.lined(c, to: reads[k - 1])
                }
                if let turns = skin.turns, turns.indices.contains(k), turns[k] != 0 {
                    read.t0 += turns[k]
                    read.t1 += turns[k]
                }
            } else if k > 0 {
                let last = reads[k - 1]
                let a = (last.point(0) - c.start).length + (last.point(1) - c.end).length
                let b = (last.point(0) - c.end).length + (last.point(1) - c.start).length
                if b < a { (read.t0, read.t1) = (1, 0) }
            }
            reads.append(read)
        }
        let creases = Self.matchCorners(&reads)

        // Along the loft, sections stand as far apart as they really are.
        var at = [0.0]
        for k in 1..<reads.count {
            var gap = 0.0
            for i in 0...16 { gap += (reads[k].point(Double(i) / 16) - reads[k - 1].point(Double(i) / 16)).length }
            guard gap / 17 > 1e-7 else { throw skinRefusal("sections \(k) and \(k + 1) lie in the same place") }
            at.append(at[k - 1] + gap / 17)
        }
        let total = at[at.count - 1]
        at = at.map { $0 / total }
        at[at.count - 1] = 1

        let last = reads.count - 1
        let sides = [SkinSide(read: reads[0], curve: skin.curves[0]), SkinSide(read: reads[0]),
                     SkinSide(read: reads[last].flipped, curve: skin.curves[last]), SkinSide(read: reads[0])]
        let inner = reads.indices.dropFirst().dropLast().map { (curve: skin.curves[$0], read: reads[$0], at: at[$0], isAcross: true) }
        return try ModelerSkinSolved(id: id, skin: skin, domain: closed ? .tube : .square,
                                     base: .woven(across: reads, SkinShares(at), up: [], nil, crossings: []),
                                     sides: sides, inner: inner, creasesA: creases, neighbours: neighbours)
    }

    /// A closed section read so it lies over the one before it: the same way
    /// round, from the place that leaves the least to twist.
    private static func lined(_ c: ModelerSkinCurve, to last: SkinRead) -> SkinRead {
        let n = 96
        func shape(_ pts: [Vec3]) -> (points: [Vec3], normal: Vec3) {
            let mid = pts.reduce(Vec3.zero) { $0 + $1 } / Double(pts.count)
            let off = pts.map { $0 - mid }
            let r = max((off.reduce(0) { $0 + $1.dot($1) } / Double(pts.count)).squareRoot(), 1e-12)
            var normal = Vec3.zero
            for i in off.indices { normal = normal + off[i].cross(off[(i + 1) % off.count]) }
            return (off.map { $0 / r }, normal.normalized)
        }
        let before = shape((0..<n).map { last.point(Double($0) / Double(n)) })
        var best = (t0: 0.0, way: 1.0, score: Double.infinity)
        let facing = before.normal.dot(shape((0..<n).map { c.point(Double($0) / Double(n)) }).normal)
        let ways = abs(facing) < 0.1 ? [1.0, -1.0] : [facing > 0 ? 1.0 : -1.0]
        // A corner lines up with a corner when both have as many.
        let corners = c.corners
        let starts = corners.count == last.curve.corners.count && !corners.isEmpty ? corners : (0..<n).map { Double($0) / Double(n) }
        func twist(_ t0: Double, _ way: Double) -> Double {
            let pts = shape((0..<n).map { c.point(t0 + way * Double($0) / Double(n)) }).points
            var score = 0.0
            for i in 0..<n { score += (pts[i] - before.points[i]).dot(pts[i] - before.points[i]) }
            return score
        }
        for way in ways {
            for t0 in starts {
                // Two starts as good as each other: the curve's own.
                let score = twist(t0, way) + min(t0, 1 - t0) * 1e-6
                if score < best.score { best = (t0, way, score) }
            }
        }
        if starts.count == n {
            // Between two of the places tried.
            var lo = best.t0 - 1 / Double(n), hi = best.t0 + 1 / Double(n)
            for _ in 0..<24 {
                let a = lo + (hi - lo) * 0.382, b = lo + (hi - lo) * 0.618
                if twist(a, best.way) < twist(b, best.way) { hi = b } else { lo = a }
            }
            best.t0 = abs((lo + hi) / 2) < 1e-7 ? 0 : (lo + hi) / 2
        }
        var read = SkinRead(curve: c)
        (read.t0, read.t1) = (best.t0, best.t0 + best.way)
        return read
    }

    /// Curves with as many corners as each other are matched corner to
    /// corner. Answers where the surface creases.
    private static func matchCorners(_ reads: inout [SkinRead]) -> [Double] {
        let all = reads.map(\.corners)
        let n = all[0].count
        guard all.allSatisfy({ $0.count == n }) else {
            return merged(all.flatMap { $0 })
        }
        guard n > 0 else { return [] }
        let mean = (0..<n).map { k in all.reduce(0) { $0 + $1[k] } / Double(all.count) }
        for i in reads.indices {
            // The match is read before the flip and the span, so it is made
            // in the curve's own order.
            let to = reads[i].flip ? all[i].map { 1 - $0 }.reversed() : all[i]
            let from = reads[i].flip ? mean.map { 1 - $0 }.reversed() : mean
            reads[i].match = SkinMatch([0] + from + [1], [0] + to + [1], even: true)
        }
        return mean
    }

    private static func merged(_ xs: [Double]) -> [Double] {
        var out: [Double] = []
        for x in xs.sorted() where x - (out.last ?? -1) > 1e-4 { out.append(x) }
        return out
    }

    // MARK: Edges

    private func edges(_ curves: [ModelerSkinCurve]) throws -> ModelerSkinSolved {
        if curves.count == 1 {
            let c = curves[0]
            let gap = c.closed ? 0 : (c.start - c.end).length
            guard c.closed || gap < Self.slack * c.length else {
                throw skinRefusal("\(skin.curves[0].words) is open (its ends are \(Self.metres(gap)) apart); one curve fills only when it closes")
            }
            let corners = c.corners
            if corners.count < 2 {
                let round = (0..<256).map { c.point(Double($0) / 256) }
                return try ModelerSkinSolved(id: id, skin: skin, domain: .disk, base: .disk([SkinWave(round)]),
                                             sides: [SkinSide(read: SkinRead(curve: c), curve: skin.curves[0])], neighbours: neighbours)
            }
            let reads = corners.indices.map { k -> SkinRead in
                var r = SkinRead(curve: c)
                r.t0 = corners[k]
                r.t1 = k + 1 < corners.count ? corners[k + 1] : corners[0] + 1
                return r
            }
            return try boundary(reads, [ModelerSkin.Curve?](repeating: skin.curves[0], count: reads.count))
        }
        for (i, c) in curves.enumerated() where c.closed {
            throw skinRefusal("\(skin.curves[i].words) is closed already; give it alone to fill it")
        }
        // Put end to end.
        let size = Self.extent(curves)
        var left = Array(curves.indices.dropFirst())
        var order = [(index: 0, back: false)]
        var tip = curves[0].end
        while !left.isEmpty {
            var best = (at: 0, back: false, gap: Double.infinity)
            for (k, i) in left.enumerated() {
                let a = (curves[i].start - tip).length, b = (curves[i].end - tip).length
                if a < best.gap { best = (k, false, a) }
                if b < best.gap { best = (k, true, b) }
            }
            let i = left.remove(at: best.at)
            guard best.gap <= Self.slack * size else {
                if curves.count == 2 { return try loft(curves) }
                throw skinRefusal("the curves do not close a loop: \(skin.curves[order[order.count - 1].index].words) ends \(Self.metres(best.gap)) from \(skin.curves[i].words), the nearest")
            }
            order.append((i, best.back))
            tip = best.back ? curves[i].start : curves[i].end
        }
        let gap = (tip - curves[0].start).length
        guard gap <= Self.slack * size else {
            if curves.count == 2 { return try loft(curves) }
            throw skinRefusal("the curves do not close a loop: \(skin.curves[order[order.count - 1].index].words) ends \(Self.metres(gap)) from \(skin.curves[0].words)")
        }
        var reads: [SkinRead] = []
        var names: [ModelerSkin.Curve?] = []
        for o in order {
            var whole = SkinRead(curve: curves[o.index])
            if o.back { (whole.t0, whole.t1) = (1, 0) }
            // Four curves are the four sides whatever corners each has;
            // otherwise a corner in a curve starts another side.
            let cuts = curves.count == 4 || curves.count == 2 ? [] : whole.corners
            let ends = [0] + cuts + [1]
            for (a, b) in zip(ends, ends.dropFirst()) {
                var r = whole
                r.t0 = whole.t(SkinScalar(a)).f
                r.t1 = whole.t(SkinScalar(b)).f
                reads.append(r)
                names.append(skin.curves[o.index])
            }
        }
        // Ends that miss each other by a hair are drawn together.
        for i in reads.indices {
            let j = (i + 1) % reads.count
            let a = reads[i].curve.point(reads[i].t1), b = reads[j].curve.point(reads[j].t0)
            guard (a - b).length > 1e-9 * size else { continue }
            reads[i].ends.1 = (b - a) * 0.5
            reads[j].ends.0 = (a - b) * 0.5
        }
        return try boundary(reads, names)
    }

    /// A surface inside sides that run head to tail round it.
    private func boundary(_ reads: [SkinRead], _ names: [ModelerSkin.Curve?]) throws -> ModelerSkinSolved {
        let size = Self.extent(reads.map(\.curve))
        for (i, a) in reads.enumerated() {
            // Neighbours in the loop that leave the corner the same way
            // enclose nothing there.
            let b = reads[(i + 1) % reads.count]
            let out = a(SkinScalar(1, a: 1)).a * -1, on = b(SkinScalar(0, a: 1)).a
            guard ModelerCurveSampler.angle(out, on) > 0.5 * .pi / 180 || reads.count == 2 else {
                throw skinRefusal("\(names[i]?.words ?? "a side") doubles back along \(names[(i + 1) % reads.count]?.words ?? "the next") where they meet")
            }
        }
        switch reads.count {
        case 2:
            // A leaf: two curves that meet at both ends.
            let pair = [reads[0], reads[1].flipped]
            let sides = [SkinSide(read: reads[0], curve: names[0]), SkinSide(read: reads[0], collapsed: true),
                         SkinSide(read: reads[1], curve: names[1]), SkinSide(read: reads[0], collapsed: true)]
            return try ModelerSkinSolved(id: id, skin: skin, domain: .square,
                                         base: .woven(across: pair, SkinShares([0, 1]), up: [], nil, crossings: []),
                                         sides: sides, neighbours: neighbours)
        case 4:
            var across = [reads[0], reads[2].flipped], up = [reads[3].flipped, reads[1]]
            let ca = Self.matchCorners(&across), cb = Self.matchCorners(&up)
            let sides = [SkinSide(read: across[0], curve: names[0]), SkinSide(read: up[1], curve: names[1]),
                         SkinSide(read: across[1].flipped, curve: names[2]), SkinSide(read: up[0].flipped, curve: names[3])]
            guard size > 1e-9 else { throw skinRefusal("these curves have no size") }
            let crossings = [[across[0].point(0), across[0].point(1)], [across[1].point(0), across[1].point(1)]]
            return try ModelerSkinSolved(id: id, skin: skin, domain: .square,
                                         base: .woven(across: across, SkinShares([0, 1]), up: up, SkinShares([0, 1]), crossings: crossings),
                                         sides: sides, creasesA: ca, creasesB: cb, neighbours: neighbours)
        default:
            guard reads.count <= 24 else { throw skinRefusal("a boundary of \(reads.count) sides is more than the 24 one surface takes; split it") }
            return try ModelerSkinSolved(id: id, skin: skin, domain: .polygon(reads.count), base: .polygon(reads),
                                         sides: zip(reads, names).map { SkinSide(read: $0, curve: $1) }, neighbours: neighbours)
        }
    }

    // MARK: Network

    private struct Crossing { var a: Double, b: Double, gap: Double, point: Vec3 }

    /// Where two curves pass closest.
    private static func crossing(_ p: ModelerSkinCurve, _ q: ModelerSkinCurve) -> Crossing {
        let n = 48
        let pp = (0...n).map { p.point(Double($0) / Double(n)) }, qq = (0...n).map { q.point(Double($0) / Double(n)) }
        var best = (i: 0, j: 0, d: Double.infinity)
        for i in 0...n { for j in 0...n { let d = (pp[i] - qq[j]).length; if d < best.d { best = (i, j, d) } } }
        var a = Double(best.i) / Double(n), b = Double(best.j) / Double(n)
        for _ in 0..<30 {
            let x = p.at(a), y = q.at(b), off = x.p - y.p
            // Both gaps at right angles to their curves (least squares).
            let m11 = x.d.dot(x.d), m12 = -x.d.dot(y.d), m22 = y.d.dot(y.d)
            let r1 = -x.d.dot(off), r2 = y.d.dot(off)
            let det = m11 * m22 - m12 * m12
            guard abs(det) > 1e-18 * m11 * m22 else { break }
            let da = (r1 * m22 - r2 * m12) / det, db = (r2 * m11 - r1 * m12) / det
            a = min(max(a + da, 0), 1)
            b = min(max(b + db, 0), 1)
            if abs(da) + abs(db) < 1e-13 { break }
        }
        let x = p.point(a), y = q.point(b)
        return Crossing(a: a, b: b, gap: (x - y).length, point: (x + y) * 0.5)
    }

    private func network(_ curves: [ModelerSkinCurve]) throws -> ModelerSkinSolved {
        for (i, c) in curves.enumerated() where c.closed {
            throw skinRefusal("\(skin.curves[i].words) is closed; a network's curves run from side to side")
        }
        guard curves.count >= 4 else { throw skinRefusal("a network needs at least two curves each way") }
        let size = Self.extent(curves), n = curves.count
        var cross: [[Crossing]] = []
        for i in 0..<n { cross.append((0..<n).map { $0 > i ? Self.crossing(curves[i], curves[$0]) : Crossing(a: 0, b: 0, gap: .infinity, point: .zero) }) }
        func at(_ i: Int, _ j: Int) -> Crossing {
            if i < j { return cross[i][j] }
            let c = cross[j][i]
            return Crossing(a: c.b, b: c.a, gap: c.gap, point: c.point)
        }
        let slack = Self.slack * size
        // Those that cross the first are one family, the rest with it the
        // other: the first curve's own family never meets it.
        let up = (1..<n).filter { at(0, $0).gap <= slack }
        let across = [0] + (1..<n).filter { !up.contains($0) }
        guard across.count >= 2, up.count >= 2 else {
            throw skinRefusal("a network needs at least two curves each way; \(skin.curves[0].words) is crossed by \(up.count)")
        }
        for i in across {
            for j in up where at(i, j).gap > slack {
                throw skinRefusal("\(skin.curves[i].words) misses \(skin.curves[j].words) by \(Self.metres(at(i, j).gap)); every curve one way must cross every curve the other way")
            }
        }
        let rows = across.sorted { at(up[0], $0).a < at(up[0], $1).a }
        let columns = up.sorted { at(across[0], $0).a < at(across[0], $1).a }
        func reads(_ list: [Int], crossedBy other: [Int]) throws -> ([SkinRead], [Double]) {
            var spans: [(Double, Double)] = [], shares: [[Double]] = []
            for i in list {
                let t = other.map { at(i, $0).a }
                let rising = t[t.count - 1] >= t[0]
                guard zip(t, t.dropFirst()).allSatisfy({ rising ? $1 > $0 + 1e-6 : $1 < $0 - 1e-6 }) else {
                    throw skinRefusal("\(skin.curves[i].words) crosses the others in a different order from the rest")
                }
                spans.append((t[0], t[t.count - 1]))
                shares.append(t.map { ($0 - t[0]) / (t[t.count - 1] - t[0]) })
            }
            var mean = other.indices.map { k in shares.reduce(0) { $0 + $1[k] } / Double(shares.count) }
            mean[0] = 0
            mean[mean.count - 1] = 1
            return (list.indices.map { k in
                var r = SkinRead(curve: curves[list[k]])
                func tidy(_ t: Double) -> Double { t < 1e-9 ? 0 : t > 1 - 1e-9 ? 1 : t }
                (r.t0, r.t1) = (tidy(spans[k].0), tidy(spans[k].1))
                var s = shares[k]
                s[s.count - 1] = 1
                if other.count > 2 { r.match = SkinMatch(mean, s) }
                return r
            }, mean)
        }
        let (A, alongA) = try reads(rows, crossedBy: columns)
        let (B, alongB) = try reads(columns, crossedBy: rows)
        let crossings = rows.map { i in columns.map { at(i, $0).point } }
        let (m, k) = (rows.count - 1, columns.count - 1)
        func name(_ i: Int) -> ModelerSkin.Curve { skin.curves[i] }
        let sides = [SkinSide(read: A[0], curve: name(rows[0])), SkinSide(read: B[k], curve: name(columns[k])),
                     SkinSide(read: A[m].flipped, curve: name(rows[m])), SkinSide(read: B[0].flipped, curve: name(columns[0]))]
        let inner = (1..<max(1, m)).map { (curve: name(rows[$0]), read: A[$0], at: alongB[$0], isAcross: true) }
            + (1..<max(1, k)).map { (curve: name(columns[$0]), read: B[$0], at: alongA[$0], isAcross: false) }
        return try ModelerSkinSolved(id: id, skin: skin, domain: .square,
                                     base: .woven(across: A, SkinShares(alongB), up: B, SkinShares(alongA), crossings: crossings),
                                     sides: sides, inner: inner, creasesA: Self.merged(A.flatMap(\.corners)),
                                     creasesB: Self.merged(B.flatMap(\.corners)), neighbours: neighbours)
    }

    // MARK: Rails

    private func rails(_ sections: [ModelerSkinCurve]) throws -> ModelerSkinSolved {
        guard let names = skin.rails, names.count == 2 else { throw skinRefusal("a section is swept along exactly two rails") }
        let curves = try names.map { try curve($0) }
        for (i, c) in curves.enumerated() where c.closed { throw skinRefusal("\(names[i].words) is closed; a rail runs from end to end") }
        for (i, c) in sections.enumerated() where c.closed {
            throw skinRefusal("\(skin.curves[i].words) is closed; a section between two rails runs from one to the other")
        }
        let size = Self.extent(curves + sections)
        var first = SkinRead(curve: curves[0]), second = SkinRead(curve: curves[1])
        if (curves[0].start - curves[1].end).length + (curves[0].end - curves[1].start).length
            < (curves[0].start - curves[1].start).length + (curves[0].end - curves[1].end).length {
            (second.t0, second.t1) = (1, 0)
        }
        // Where each section stands: between the points of the rails its ends
        // are on, or at the start when it was drawn somewhere else.
        struct Stand { var read: SkinRead, index: Int, a: Double, b: Double, on: Bool }
        var stands: [Stand] = []
        for (i, c) in sections.enumerated() {
            var read = SkinRead(curve: c)
            func reach(_ p: Vec3, _ q: Vec3) -> (Double, Double, Double) {
                let x = curves[0].nearest(p), y = curves[1].nearest(q)
                return (first.s(at: x.t) ?? 0, second.s(at: y.t) ?? 0, max(x.gap, y.gap))
            }
            var r = reach(c.start, c.end)
            let back = reach(c.end, c.start)
            if back.2 < r.2 {
                r = back
                (read.t0, read.t1) = (1, 0)
            }
            let on = r.2 <= Self.slack * 2 * size
            guard on || sections.count == 1 else {
                throw skinRefusal("\(skin.curves[i].words) does not reach both rails (off by \(Self.metres(r.2)))")
            }
            stands.append(Stand(read: read, index: i, a: on ? r.0 : 0, b: on ? r.1 : 0, on: on))
        }
        stands.sort { $0.a < $1.a }
        func tidy(_ x: Double) -> Double { x < 1e-5 ? 0 : x > 1 - 1e-5 ? 1 : x }
        for k in stands.indices { (stands[k].a, stands[k].b) = (tidy(stands[k].a), tidy(stands[k].b)) }
        var marks = [(0.0, 0.0)]
        for s in stands where s.a > 0 && s.a < 1 && s.b > 0 && s.b < 1 { marks.append((s.a, s.b)) }
        marks.append((1, 1))
        let common = marks.map { ($0.0 + $0.1) / 2 }
        if marks.count > 2 {
            guard let x = SkinMatch(common, marks.map(\.0)), let y = SkinMatch(common, marks.map(\.1)) else {
                throw skinRefusal("the sections cross each other between the rails")
            }
            (first.match, second.match) = (x, y)
        }
        func place(_ s: Stand) -> Double { (s.a + s.b) / 2 }

        // Up, square to the rails and to the line across them, all the way.
        let n = 64
        var ups: [Vec3] = []
        for k in 0...n {
            let v = Double(k) / Double(n)
            let a = first(SkinScalar(v, a: 1)), b = second(SkinScalar(v, a: 1))
            let way = a.a.normalized + b.a.normalized
            var up = (b.p - a.p).cross(way)
            if up.length < 1e-9 * size * size { up = ups.last ?? Vec3(0, 1, 0) }
            up = up.normalized
            if let last = ups.last, last.dot(up) < 0 { up = up * -1 }
            ups.append(up)
        }
        if let lead = ups.max(by: { abs($0.y) < abs($1.y) }), lead.y < 0 { ups = ups.map { $0 * -1 } }
        let up = ModelerSkinCurve(through: ups)

        var made: [ModelerSkinSolved.RailSection] = []
        for s in stands {
            let v = place(s)
            let p = s.read.point(0), q = s.read.point(1)
            let width = (q - p).length
            guard width > 1e-6 * size else { throw skinRefusal("\(skin.curves[s.index].words) starts and ends in the same place, so it spans nothing") }
            let across = (q - p) / width
            var rise: Vec3
            if s.on {
                rise = up.point(v)
            } else {
                // Drawn elsewhere: stood up on the rails by its own plane.
                let pts = (0...16).map { s.read.point(Double($0) / 16) }
                let n = ModelerBody.bestPlane(pts)?.normal ?? across.anyPerpendicular
                rise = n.cross(across)
                if rise.dot(up.point(v)) < 0 { rise = rise * -1 }
            }
            rise = (rise - across * rise.dot(across)).normalized
            made.append(.init(read: s.read, origin: p, across: across, up: rise, along: rise.cross(across), width: width))
        }
        var reads = made.map(\.read)
        let creases = Self.matchCorners(&reads)
        for k in made.indices { made[k].read = reads[k] }
        var at = stands.map(place)
        guard zip(at, at.dropFirst()).allSatisfy({ $1 - $0 > 1e-4 }) else { throw skinRefusal("two sections stand at the same place on the rails") }
        // Beyond the first and last section each is carried on unchanged.
        if made.count > 1 {
            if at[0] > 0 { at.insert(0, at: 0); made.insert(made[0], at: 0) }
            if at[at.count - 1] < 1 { at.append(1); made.append(made[made.count - 1]) }
        }
        let start = stands[0].on && stands[0].a == 0 && stands[0].b == 0 ? skin.curves[stands[0].index] : nil
        let last = stands[stands.count - 1]
        let end = last.on && last.a == 1 && last.b == 1 ? skin.curves[last.index] : nil
        let creasesB = Self.merged(first.corners + second.corners)
        let sides = [SkinSide(read: made[0].read, curve: start), SkinSide(read: second, curve: names[1]),
                     SkinSide(read: made[made.count - 1].read.flipped, curve: end), SkinSide(read: first.flipped, curve: names[0])]
        return try ModelerSkinSolved(id: id, skin: skin, domain: .square,
                                     base: .rails(first, second, up: up, sections: made, made.count > 1 ? SkinShares(at) : nil,
                                                  keepsHeight: skin.keepsHeight ?? false),
                                     sides: sides, creasesA: creases, creasesB: creasesB, neighbours: neighbours)
    }
}
