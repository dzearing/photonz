import Foundation

// MARK: - A soft edge between two surfaces
//
// Where two drawn surfaces meet at a crease, a ball of the radius asked for is
// rolled along it, touching both. Each surface is cut back to where the ball
// touched it, and the strip between runs from one to the other: a true arc
// when it is asked to meet them tangent, and when it is asked to match their
// bend, a curve that leaves each surface already bending as it does, so a
// reflection runs across with no kink. The radius is typed at places along
// the edge and changes smoothly between them.

/// A radius at a place along an edge, 0 at its start and 1 at its end.
public struct ModelerRadius: Hashable, Codable, Sendable {
    public var at: Double
    public var radius: Double
    public init(at: Double, radius: Double) { (self.at, self.radius) = (at, radius) }

    /// The radius at `t`: the typed ones, level at each highest and lowest,
    /// and never past them between (Fritsch and Carlson's slopes).
    public static func read(_ list: [ModelerRadius], at t: Double) -> Double {
        let r = list.sorted { $0.at < $1.at }
        guard let first = r.first, let last = r.last else { return 0 }
        if t <= first.at { return first.radius }
        if t >= last.at { return last.radius }
        let n = r.count
        let h = (0..<n - 1).map { max(r[$0 + 1].at - r[$0].at, 1e-12) }
        let d = (0..<n - 1).map { (r[$0 + 1].radius - r[$0].radius) / h[$0] }
        func slope(_ i: Int) -> Double {
            // Level at the ends too, so the edge runs on past them evenly.
            guard i > 0, i < n - 1, d[i - 1] * d[i] > 0 else { return 0 }
            let a = 2 * h[i] + h[i - 1], b = h[i] + 2 * h[i - 1]
            return (a + b) / (a / d[i - 1] + b / d[i])
        }
        let k = (0..<n - 1).first { t <= r[$0 + 1].at } ?? n - 2
        let f = (t - r[k].at) / h[k]
        return SkinSpline.at(Vec3(r[k].radius, 0, 0), Vec3(slope(k), 0, 0), Vec3(r[k + 1].radius, 0, 0), Vec3(slope(k + 1), 0, 0), h: h[k], f).0.x
    }
}

public struct ModelerEdgeBlend: Hashable, Codable, Sendable {
    /// The two surfaces, and the edge they share.
    public var a: Int, b: Int
    public var curve: ModelerSkin.Curve
    public var radii: [ModelerRadius]
    /// Tangent, or matching their bend as well.
    public var meets: ModelerSkin.Meeting

    public init(a: Int, b: Int, curve: ModelerSkin.Curve, radii: [ModelerRadius], meets: ModelerSkin.Meeting = .tangent) {
        (self.a, self.b, self.curve, self.radii, self.meets) = (a, b, curve, radii, meets)
    }

    func shifted(by s: Int) -> ModelerEdgeBlend {
        let c: ModelerSkin.Curve = switch curve {
        case .path(let id): .path(id + s)
        case .side(let id, let k): .side(surface: id + s, side: k)
        }
        return ModelerEdgeBlend(a: a + s, b: b + s, curve: c, radii: radii, meets: meets)
    }

    /// Where the ball touched at one place along the edge.
    struct Station: Sendable {
        var t: Double
        var edge: Vec3
        var radius: Double
        /// For each surface: where, its facing at the edge, its facing there
        /// (toward the ball), how it bends across.
        var a: Vec3, b: Vec3
        var facingA: Vec3, facingB: Vec3
        var outA: Vec3, outB: Vec3
        var bendA: Vec3, bendB: Vec3
        var wideA: Double, wideB: Double
    }

    struct Cut: Sendable {
        var id: Int
        var blend: ModelerEdgeBlend
        var stations: [Station]
        var closed: Bool
    }

    /// The ball rolled along the edge.
    func rolled(_ id: Int, _ A: ModelerSkinSolved, _ B: ModelerSkinSolved, edge: ModelerSkinCurve, detail: ModelerDetail) throws -> Cut {
        guard !radii.isEmpty, radii.allSatisfy({ $0.radius > 0 && $0.radius.isFinite && $0.at >= 0 && $0.at <= 1 }) else {
            throw skinRefusal("a soft edge needs a radius above 0 at one or more places from 0 (its start) to 1 (its end)")
        }
        let size = max(A.size, B.size)
        // Never two all but together: the run through them is read from how
        // it changes one to the next.
        let typed = ([0, 1] + radii.map(\.at)).reduce(into: [Double]()) { l, t in if !l.contains(where: { abs($0 - t) < 4e-3 }) { l.append(t) } }
        var ts = typed
        for t in edge.samples(detail) + (0...32).map({ Double($0) / 32 }) where !ts.contains(where: { abs($0 - t) < 4e-3 }) { ts.append(t) }
        ts.sort()
        let (near, far) = (A.scouts, B.scouts)
        var out: [Station] = []
        var lastA: (Double, Double)?, lastB: (Double, Double)?
        for t in ts {
            let s = edge.point(t)
            let h = 1e-4
            let T = (edge.point(min(1, t + h)) - edge.point(max(0, t - h))).normalized
            guard let pa = A.place(of: curve, t), let pb = B.place(of: curve, t) else {
                throw skinRefusal("surfaces \(a) and \(b) do not share \(curve.words)")
            }
            let ja = A.firmJet(pa.at.0, pa.at.1), jb = B.firmJet(pb.at.0, pb.at.1)
            /// Into the surface from its edge, square to the edge.
            func into(_ j: SkinJet, _ S: ModelerSkinSolved, _ at: (Double, Double)) -> Vec3 {
                let n = j.normal, w = n.cross(T).normalized
                let c = ModelerSkinSolved.centre(S.domain)
                let toward = j.a * (c.0 - at.0) + j.b * (c.1 - at.1)
                return toward.dot(w) < 0 ? w * -1 : w
            }
            let (ia, ib) = (into(ja, A, pa.at), into(jb, B, pb.at))
            let open = ModelerCurveSampler.angle(ia, ib)
            guard open < .pi - 0.02 else { throw skinRefusal("surfaces \(a) and \(b) already run on smoothly at \(Self.percent(t)) along the edge, so there is no edge to soften there") }
            guard open > 0.1 else { throw skinRefusal("surfaces \(a) and \(b) fold back on each other at \(Self.percent(t)) along the edge, with no room for a round") }
            // The side of each the other lies on.
            let na = ja.normal * (ja.normal.dot(ib) < 0 ? -1 : 1), nb = jb.normal * (jb.normal.dot(ia) < 0 ? -1 : 1)
            let r = ModelerRadius.read(radii, at: t)
            var c = s + (ia + ib).normalized * (r / sin(open / 2))
            var (qa, qb) = (lastA ?? pa.at, lastB ?? pb.at)
            var (fa, fb) = (s, s), (ma, mb) = (na, nb)
            var miss = Double.infinity
            for _ in 0..<30 {
                guard let x = A.cast(c, along: nil, from: near, near: qa), let y = B.cast(c, along: nil, from: far, near: qb) else { break }
                (qa, qb) = (x, y)
                let (u, v) = (A.reaching(x.0, x.1), B.reaching(y.0, y.1))
                (fa, fb) = (u.p, v.p)
                ma = u.normal; if ma.dot(na) < 0 { ma = ma * -1 }
                mb = v.normal; if mb.dot(nb) < 0 { mb = mb * -1 }
                let (ea, eb, ec) = (r - (c - fa).dot(ma), r - (c - fb).dot(mb), (s - c).dot(T))
                miss = max(abs(ea), abs(eb), abs(ec))
                if miss < 1e-11 * max(1, size) { break }
                // The step that puts the ball `r` off both, square to the edge.
                let k = ma.dot(mb.cross(T))
                guard abs(k) > 1e-9 else { break }
                c = c + (mb.cross(T) * ea + T.cross(ma) * eb + ma.cross(mb) * ec) * (1 / k)
            }
            guard miss < 1e-6 * size else {
                throw skinRefusal("a ball of \(ModelerFinisher.Builder.mm(r)) does not fit between surfaces \(a) and \(b) at \(Self.percent(t)) along the edge: use a smaller radius there")
            }
            for (S, q, name) in [(A, qa, a), (B, qb, b)] where !S.holds(q, by: 1e-3) {
                throw skinRefusal("a radius of \(ModelerFinisher.Builder.mm(r)) at \(Self.percent(t)) along the edge runs past the far side of surface \(name), so use a smaller one there")
            }
            (lastA, lastB) = (qa, qb)
            let (u, v) = (A.reaching(qa.0, qa.1), B.reaching(qb.0, qb.1))
            func across(_ m: Vec3, _ from: Vec3) -> Vec3 {
                // Toward the edge, square to it, in the surface.
                let w = m.cross(T).normalized
                return w.dot(s - from) < 0 ? w * -1 : w
            }
            let (da, db) = (across(ma, fa), across(mb, fb))
            out.append(Station(t: t, edge: s, radius: r, a: fa, b: fb, facingA: ja.normal, facingB: jb.normal, outA: ma, outB: mb,
                               bendA: ma * u.bend(along: da, normal: ma), bendB: mb * v.bend(along: db, normal: mb),
                               wideA: (fa - s).length, wideB: (fb - s).length))
        }
        return Cut(id: id, blend: self, stations: out, closed: edge.closed)
    }

    private static func percent(_ t: Double) -> String { String(format: "%.0f%%", t * 100) }
}

extension ModelerSkinSolved {
    /// Whether a place is on the surface, or past its edge by less than `by`.
    func holds(_ q: (Double, Double), by: Double) -> Bool {
        switch domain {
        case .square: q.0 > -by && q.0 < 1 + by && q.1 > -by && q.1 < 1 + by
        case .tube: q.1 > -by && q.1 < 1 + by
        case .polygon, .disk: hypot(q.0, q.1) < 1 + by
        }
    }
}

/// A soft edge as it came out.
public struct ModelerBlendMeasure: Hashable, Sendable {
    public var blend: Int
    public var length: Double
    /// How far back each surface was cut at its widest.
    public var widest: Double
    public var area: Double
    /// How it meets the two surfaces, read from the section it is drawn as:
    /// the worst corner between them, degrees, and the worst jump in how hard
    /// they bend, as a part of the bend of the round itself.
    public var angle: Double
    public var jump: Double
    /// The smallest and largest radius along it.
    public var smallest: Double, largest: Double
}

// MARK: - Laying it between two sheets

extension ModelerSheet {

    /// Cuts the surfaces of each blend back and draws the strip between them.
    mutating func blend(_ cuts: [ModelerEdgeBlend.Cut], detail: ModelerDetail) throws -> [ModelerBlendMeasure] {
        var out: [ModelerBlendMeasure] = []
        for cut in cuts {
            let (a, b) = (cut.blend.a, cut.blend.b)
            var (one, two, rest) = (only { $0 == a }, only { $0 == b }, only { $0 != a && $0 != b })
            guard !one.isEmpty, !two.isEmpty else { continue }
            // Along where the ball touched, everything back to the edge going.
            // It runs on past each end, so nothing is left beside it there.
            func back(_ s: inout ModelerSheet, _ at: KeyPath<ModelerEdgeBlend.Station, Vec3>, _ out: KeyPath<ModelerEdgeBlend.Station, Vec3>, _ wide: Double) {
                var line = cut.finely(at, out)
                // Faced as the sheet is, not toward the ball.
                if let f = line.first, let n = s.facing(near: f.p), n.dot(f.n) < 0 { for i in line.indices { line[i].n = line[i].n * -1 } }
                if !cut.closed, line.count > 1 {
                    let (a, b, y, z) = (line[0], line[1], line[line.count - 2], line[line.count - 1])
                    line[0].p = a.p + (a.p - b.p).normalized * wide
                    line[line.count - 1].p = z.p + (z.p - y.p).normalized * wide
                    line.insert(a, at: 1)
                    line.insert(z, at: line.count - 1)
                }
                let list = zip(line, line.dropFirst()).compactMap { x, y -> ModelerCutField.Run? in
                    let d = y.p - x.p
                    guard d.length > 0 else { return nil }
                    var left = x.n.cross(d).normalized
                    if left.dot(x.edge - x.p) < 0 { left = left * -1 }
                    return .init(a: x.p, b: y.p, na: x.n, nb: y.n, left: left, cut: 0, wa: 0, wb: 0, ta: x.t, tb: y.t)
                }
                let field = ModelerCutField(list, oneSided: true), own = s.at.count
                let least = cut.stations.map(\.radius).min() ?? 0
                let step = max(0.4 * least, 0.002 * s.extent)
                s.refine(near: field, step: step)
                s.clip(by: field, step: step)
                s.thin(keeping: own, offBy: min(0.01 * least, detail.chord), turning: max(detail.maxAngle * 0.5, 0.02), edges: false)
            }
            let wide = cut.stations.map { max($0.wideA, $0.wideB) }.max() ?? 0
            back(&one, \.a, \.outA, wide)
            back(&two, \.b, \.outB, wide)
            let strip = try ModelerSheet.strip(&one, &two, cut, detail)
            var whole = ModelerSheet()
            for s in [one, two, strip, rest] {
                whole.add(positions: s.positions, normals: s.normals, uvs: s.uvs, triangles: s.triangles, owner: 0)
                whole.owner.removeLast(s.triangles.count)
                whole.owner += s.owner
            }
            whole.weld()
            out.append(ModelerBlendMeasure(
                blend: cut.id, length: zip(cut.stations, cut.stations.dropFirst()).reduce(0) { $0 + ($1.1.edge - $1.0.edge).length },
                widest: wide,
                area: strip.triangles.indices.reduce(0) { $0 + strip.area($1) }, angle: cut.joins.angle, jump: cut.joins.jump,
                smallest: cut.stations.map(\.radius).min() ?? 0, largest: cut.stations.map(\.radius).max() ?? 0))
            self = whole
            rest = ModelerSheet()
        }
        return out
    }

    func facing(near p: Vec3) -> Vec3? {
        positions.indices.min { (positions[$0] - p).length < (positions[$1] - p).length }.map { normals[$0] }
    }

    /// The triangles drawn as part of some of what it holds.
    private func only(_ keep: (Int) -> Bool) -> ModelerSheet {
        var out = ModelerSheet()
        var corner: [Int: Int] = [:], spot: [Int: Int] = [:]
        func take(_ c: Int) -> Int {
            if let k = corner[c] { return k }
            let p = spot[place[c]] ?? out.at.count
            if p == out.at.count { out.at.append(at[place[c]]); spot[place[c]] = p }
            out.positions.append(positions[c])
            out.normals.append(normals[c])
            out.uvs.append(uvs[c])
            out.place.append(p)
            corner[c] = out.positions.count - 1
            return out.positions.count - 1
        }
        for (i, t) in triangles.enumerated() where keep(owner[i]) {
            out.triangles.append((take(t.0), take(t.1), take(t.2)))
            out.owner.append(owner[i])
        }
        return out
    }

    /// The corners along the cut, in order the way its triangles walk it.
    private func rimChain(closed: Bool) -> [Int] {
        var next: [Int: (Int, Int)] = [:]   // place to the next place, and the corner it leaves by
        var enters = Set<Int>()
        for (k, e) in openSides() where cutSides.contains(k) {
            next[place[e.0]] = (place[e.1], e.0)
            enters.insert(place[e.1])
        }
        guard !next.isEmpty else { return [] }
        let starts = next.keys.filter { !enters.contains($0) }.sorted()
        var corner: [Int: Int] = [:]
        for t in triangles { for c in [t.0, t.1, t.2] where corner[place[c]] == nil { corner[place[c]] = c } }
        var best: [Int] = []
        for s in starts.isEmpty ? [next.keys.min { (rim[$0]?.t ?? 0, $0) < (rim[$1]?.t ?? 0, $1) } ?? 0] : starts {
            var run = [next[s]?.1 ?? corner[s] ?? 0], p = s
            while let n = next[p] {
                p = n.0
                if let c = next[p]?.1 ?? corner[p] { run.append(c) }
                if p == s || run.count > next.count + 2 { break }
            }
            if run.count > best.count { best = run }
        }
        return best
    }

    private static func strip(_ one: inout ModelerSheet, _ two: inout ModelerSheet, _ cut: ModelerEdgeBlend.Cut, _ detail: ModelerDetail) throws -> ModelerSheet {
        struct Row { var p: [Vec3]; var n: [Vec3]; var t: [Double] }
        func row(_ s: ModelerSheet) -> (Row, rising: Bool) {
            var c = s.rimChain(closed: cut.closed)
            var t = c.map { s.rim[s.place[$0]]?.t ?? 0 }
            let m = t.count / 2
            let rising = t.count < 2 ? true : cut.closed ? (zip(t, t.dropFirst()).filter { $0.1 > $0.0 }.count * 2 > t.count) : (t[t.count - 1] + t[m] * 0 > t[0])
            if !rising { c.reverse(); t.reverse() }
            if cut.closed, t.count > 2 {
                // Comes back to where it began, a whole turn on.
                c.removeLast(); t.removeLast()
                let k = t.indices.min { t[$0] < t[$1] } ?? 0
                c = Array(c[k...] + c[..<k]); t = Array(t[k...] + t[..<k])
                c.append(c[0]); t.append(t[0] + 1)
            }
            for i in t.indices.dropFirst() { t[i] = max(t[i], t[i - 1]) }
            return (Row(p: c.map { s.positions[$0] }, n: c.map { s.normals[$0] }, t: t), rising)
        }
        let (A, forward) = row(one), (B, _) = row(two)
        guard A.p.count > 1, B.p.count > 1 else { throw skinRefusal("the soft edge could not be laid between surfaces \(cut.blend.a) and \(cut.blend.b): try a smaller radius") }
        // Every place either edge has a corner at, read across on the other.
        struct Column { var t: Double, a: Vec3, b: Vec3, na: Vec3, nb: Vec3 }
        var columns: [Column] = []
        var newA: [(Int, Vec3)] = [], newB: [(Int, Vec3)] = []
        func read(_ r: Row, _ k: Int, _ t: Double) -> (Vec3, Vec3, Bool) {
            let i = min(max(k - 1, 0), r.t.count - 2), span = r.t[i + 1] - r.t[i]
            let f = span > 0 ? min(max((t - r.t[i]) / span, 0), 1) : t >= r.t[i + 1] ? 1 : 0
            if f < 1e-6 { return (r.p[i], r.n[i], false) }
            if f > 1 - 1e-6 { return (r.p[i + 1], r.n[i + 1], false) }
            return (r.p[i] + (r.p[i + 1] - r.p[i]) * f, (r.n[i] * (1 - f) + r.n[i + 1] * f).normalized, true)
        }
        /// How far the next corner is, from one or the other.
        func stepAfter(_ t: [Double], _ k: Int, _ v: Double) -> Double {
            guard k > 0, k < t.count - 1 else { return 0 }
            return min(t[k + 1] - t[k], t[k] - t[k - 1])
        }
        var (i, j) = (0, 0)
        while i < A.t.count || j < B.t.count {
            let (ta, tb) = (i < A.t.count ? A.t[i] : .infinity, j < B.t.count ? B.t[j] : .infinity)
            // Two all but level are one line across: two lines a hair apart
            // would cross each other.
            if abs(ta - tb) < 1e-9 || abs(ta - tb) < 0.35 * max(stepAfter(A.t, i, ta), stepAfter(B.t, j, tb)) {
                columns.append(Column(t: ta, a: A.p[i], b: B.p[j], na: A.n[i], nb: B.n[j]))
                i += 1; j += 1
            } else if ta < tb {
                let (p, n, made) = read(B, j, ta)
                if made { newB.append((j - 1, p)) }
                columns.append(Column(t: ta, a: A.p[i], b: p, na: A.n[i], nb: n))
                i += 1
            } else {
                let (p, n, made) = read(A, i, tb)
                if made { newA.append((i - 1, p)) }
                columns.append(Column(t: tb, a: p, b: B.p[j], na: n, nb: B.n[j]))
                j += 1
            }
        }
        one.divideOpenSides(at: newA.map { (A.p[$0.0], A.p[$0.0 + 1], $0.1) })
        two.divideOpenSides(at: newB.map { (B.p[$0.0], B.p[$0.0 + 1], $0.1) })

        var out = ModelerSheet()
        let steps = max(detail.maxAngle > 0.1 ? 6 : 16, 4)
        var rows: [[Int]] = []
        var run = 0.0, whole = 0
        for (k, c) in columns.enumerated() {
            if k > 0 { run += (c.a - columns[k - 1].a).length }
            let at = cut.closed ? c.t - c.t.rounded(.down) : c.t
            let pts = cut.section(at, from: (c.a, c.na), to: (c.b, c.nb), steps)
            var ids: [Int] = [], up = 0.0
            // A line a hair from the last shares its inside: drawn apart the
            // two would cross each other.
            let hair = 0.12 * (c.b - c.a).length / Double(steps)
            let same = k > 0 && k < columns.count - 1 && (c.a - columns[whole].a).length < hair && (c.b - columns[whole].b).length < hair
            if !same { whole = k }
            for (m, q) in pts.enumerated() {
                if m > 0 { up += (q.0 - pts[m - 1].0).length }
                if same, m > 0, m < steps, let last = rows.last { ids.append(last[m]); continue }
                out.positions.append(q.0); out.normals.append(q.1); out.uvs.append((run, up))
                ids.append(out.positions.count - 1)
            }
            rows.append(ids)
        }
        for (x, y) in zip(rows, rows.dropFirst()) {
            for k in 0..<steps {
                for t in [(y[k], x[k], x[k + 1]), (y[k], x[k + 1], y[k + 1])] {
                    let p = [t.0, t.1, t.2].map { out.positions[$0] }
                    guard p[0] != p[1], p[1] != p[2], p[2] != p[0] else { continue }
                    out.triangles.append(forward ? t : (t.0, t.2, t.1))
                    out.owner.append(cut.id)
                }
            }
        }
        return out
    }

    /// Puts corners part way along open edges, the triangle there fanned to
    /// them, so a strip laid along the edge meets it corner to corner.
    private mutating func divideOpenSides(at points: [(Vec3, Vec3, Vec3)]) {
        guard !points.isEmpty else { return }
        var wanted: [UInt64: [Vec3]] = [:]
        var spot: [Vec3: Int] = [:]
        for k in cutSides { for p in [Int(k >> 32), Int(k & 0xffff_ffff)] { spot[at[p]] = p } }
        for (a, b, m) in points { if let x = spot[a], let y = spot[b] { wanted[Self.key(x, y), default: []].append(m) } }
        while !wanted.isEmpty {
        let was = wanted.count
        var out: [(Int, Int, Int)] = [], whose: [Int] = []
        for (i, t) in triangles.enumerated() {
            guard let (a, b, c) = [(t.0, t.1, t.2), (t.1, t.2, t.0), (t.2, t.0, t.1)].first(where: { wanted[Self.key(place[$0.0], place[$0.1])] != nil }),
                  let list = wanted.removeValue(forKey: Self.key(place[a], place[b])) else {
                out.append(t)
                whose.append(owner[i])
                continue
            }
            let (p, q) = (positions[a], positions[b]), l = (q - p).length
            var last = a
            for m in list.sorted(by: { ($0 - p).length < ($1 - p).length }) {
                let f = (m - p).length / l
                at.append(m)
                positions.append(m)
                normals.append((normals[a] * (1 - f) + normals[b] * f).normalized)
                uvs.append((uvs[a].0 * (1 - f) + uvs[b].0 * f, uvs[a].1 * (1 - f) + uvs[b].1 * f))
                place.append(at.count - 1)
                out.append((last, positions.count - 1, c))
                whose.append(owner[i])
                last = positions.count - 1
            }
            out.append((last, b, c))
            whose.append(owner[i])
        }
        (triangles, owner) = (out, whose)
        if wanted.count == was { break }
        }
    }
}

extension ModelerEdgeBlend.Cut {

    /// What the ball measured at `t`, on a smooth run through the places it
    /// was set down.
    func read(_ t: Double) -> ModelerEdgeBlend.Station {
        let n = stations.count
        var (lo, hi) = (0, max(0, n - 2))
        while lo < hi { let m = (lo + hi + 1) / 2; if stations[m].t <= t { lo = m } else { hi = m - 1 } }
        let x = stations[lo], y = stations[min(lo + 1, n - 1)]
        let h = y.t - x.t
        guard h > 0 else { return x }
        let f = min(max((t - x.t) / h, 0), 1)
        // The two either side, going round where the edge closes.
        let w = lo > 0 ? stations[lo - 1] : closed && n > 2 ? stations[n - 2] : x
        let z = lo + 2 < n ? stations[lo + 2] : closed && n > 2 ? stations[1] : y
        let before = lo > 0 ? x.t - w.t : closed ? 1 - w.t : 0, after = lo + 2 < n ? z.t - y.t : closed ? z.t : 0
        func run(_ k: KeyPath<ModelerEdgeBlend.Station, Vec3>) -> Vec3 {
            let d = (y[keyPath: k] - x[keyPath: k]) * (1 / h)
            func slope(_ other: Vec3, _ g: Double) -> Vec3 { g > 0 ? (d * g + other * h) * (1 / (g + h)) : d }
            let a = before > 0 ? slope((x[keyPath: k] - w[keyPath: k]) * (1 / before), before) : nil
            let b = after > 0 ? slope((z[keyPath: k] - y[keyPath: k]) * (1 / after), after) : nil
            // Past the end it goes on bending as it was.
            let m0 = a ?? (d * 3 - (b ?? d)) * 0.5, m1 = b ?? (d * 3 - (a ?? d)) * 0.5
            return SkinSpline.at(x[keyPath: k], m0, y[keyPath: k], m1, h: h, f).0
        }
        var out = x
        out.t = t
        (out.edge, out.a, out.b) = (run(\.edge), run(\.a), run(\.b))
        (out.outA, out.outB) = (run(\.outA).normalized, run(\.outB).normalized)
        (out.bendA, out.bendB) = (run(\.bendA), run(\.bendB))
        return out
    }

    /// How the section leaves each surface, read from places along it.
    var joins: (angle: Double, jump: Double) {
        var out = (angle: 0.0, jump: 0.0)
        for s in stations {
            let n = 400, pts = section(s.t, from: (s.a, s.outA), to: (s.b, s.outB), n).map(\.0)
            for (p, out0, bend) in [(Array(pts[0...2]), s.outA, s.bendA), ([pts[n], pts[n - 1], pts[n - 2]], s.outB, s.bendB)] {
                let (d, e) = (p[1] - p[0], p[2] - p[1]), l = (d.length + e.length) / 2
                guard l > 0 else { continue }
                let curve = (e.normalized - d.normalized) * (1 / l)
                // Half a step of the bend lies in the first chord's lean.
                let lean = d.normalized - curve * (d.length / 2)
                out.angle = max(out.angle, abs(asin(min(1, max(-1, lean.normalized.dot(out0))))) * 180 / .pi)
                out.jump = max(out.jump, abs((curve - bend).dot(out0)) * s.radius)
            }
        }
        return out
    }

    /// The line the ball touched one surface along, as finely as it is read.
    func finely(_ at: KeyPath<ModelerEdgeBlend.Station, Vec3>, _ out: KeyPath<ModelerEdgeBlend.Station, Vec3>) -> [(t: Double, p: Vec3, n: Vec3, edge: Vec3)] {
        var ts: [Double] = []
        for (x, y) in zip(stations, stations.dropFirst()) { ts += [x.t, (x.t * 3 + y.t) / 4, (x.t + y.t) / 2, (x.t + y.t * 3) / 4] }
        ts.append(stations.last?.t ?? 1)
        return ts.map { let s = read($0); return ($0, s[keyPath: at], s[keyPath: out], s.edge) }
    }

    /// The section's shape at `t`, as the places that pull it.
    private func pull(_ t: Double) -> [Vec3] {
        let s = read(t), chord = s.b - s.a
        func toward(_ from: Vec3, _ n: Vec3, _ d: Vec3) -> Vec3 {
            // In the surface, the way the section leaves it.
            let w = d - n * d.dot(n)
            return w.length > 1e-12 ? w.normalized : (s.edge - from).normalized
        }
        let (p, q) = (s.a, s.b), d0 = toward(p, s.outA, chord), d1 = toward(q, s.outB, chord * -1)
        let turn = ModelerCurveSampler.angle(d0, d1 * -1), c = chord.length
        if blend.meets == .curvature {
            // Leaving each surface bending as it does: five lengths set the
            // way out and the bend, so the two ends meet with no kink.
            let L = c / (2 * max(cos(turn / 2), 0.2)), h = 0.36 * L, g = 0.40 * L
            return [p, p + d0 * h, p + d0 * (h + g) + s.bendA * (1.25 * h * h),
                    q + d1 * (h + g) + s.bendB * (1.25 * h * h), q + d1 * h, q]
        }
        let R = c / (2 * max(sin(turn / 2), 1e-6)), h = turn < 1e-4 ? c / 3 : 4.0 / 3 * tan(turn / 4) * R
        return [p, p + d0 * h, q + d1 * h, q]
    }

    /// The section at `t`, from a corner of one sheet to one of the other,
    /// and the true facing at each place.
    func section(_ t: Double, from: (Vec3, Vec3), to: (Vec3, Vec3), _ steps: Int) -> [(Vec3, Vec3)] {
        func at(_ pull: [Vec3], _ u: Double) -> (Vec3, Vec3) {
            var w = pull, d = Vec3.zero
            for r in stride(from: pull.count - 1, to: 0, by: -1) {
                if r == 1 { d = w[1] - w[0] }
                for k in 0..<r { w[k] = w[k] * (1 - u) + w[k + 1] * u }
            }
            return (w[0], d)
        }
        let h = 1e-3
        let me = pull(t), (low, high) = closed ? (t - h, t + h) : (max(0, t - h), min(1, t + h))
        func turned(_ t: Double) -> Double { closed ? t - t.rounded(.down) : t }
        let (x, y) = (pull(turned(low)), pull(turned(high)))
        return (0...steps).map { i in
            if i == 0 { return from }
            if i == steps { return to }
            let u = Double(i) / Double(steps), (p, way) = at(me, u)
            let n = way.cross(at(y, u).0 - at(x, u).0).normalized
            let guess = from.1 * (1 - u) + to.1 * u
            return (p, n.length < 0.5 ? (guess - way.normalized * guess.dot(way.normalized)).normalized : n.dot(guess) < 0 ? n * -1 : n)
        }
    }
}
