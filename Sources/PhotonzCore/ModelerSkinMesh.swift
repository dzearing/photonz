import Foundation

// MARK: - A surface as triangles, and cut by curves
//
// Every edge is cut where its curve is always cut, whichever surface asks, so
// two surfaces sharing a curve share each point along it. Inside, a
// four-sided surface is a plain grid; anything else (three or five and more
// sides, a disk, anything trimmed) is its outline filled with even
// triangles. Each corner's shading is the surface's own facing there, never
// the triangles'.

public struct ModelerSkinMesh: Sendable {
    public var positions: [Vec3] = []
    public var normals: [Vec3] = []
    /// Metres across and along, for a material's pattern.
    public var uvs: [(Double, Double)] = []
    public var triangles: [(Int, Int, Int)] = []
    /// Its edges and creases, as lines to draw.
    public var edgeLines: [[Vec3]] = []

    public var corners: [(Vec3, Vec3, Vec3)] { triangles.map { (positions[$0.0], positions[$0.1], positions[$0.2]) } }
    public var area: Double { corners.reduce(0) { $0 + ($1.1 - $1.0).cross($1.2 - $1.0).length / 2 } }
    /// What the triangles hold, meant only when they close.
    public var volume: Double { corners.reduce(0) { $0 + $1.0.dot($1.1.cross($1.2)) / 6 } }

    /// The same triangles facing the other way.
    var turnedOver: ModelerSkinMesh {
        var out = self
        out.normals = normals.map { $0 * -1 }
        out.triangles = triangles.map { ($0.0, $0.2, $0.1) }
        return out
    }
}

/// A place on a surface with the point there.
struct SkinNode: Sendable {
    var a: Double, b: Double
    var p: Vec3
    /// Left by this trim, in the order trims are kept; nil for the surface's
    /// own edge or inside.
    var trim: Int?
}

extension ModelerSkinSolved {

    // MARK: Triangles

    func mesh(_ detail: ModelerDetail) -> ModelerSkinMesh {
        var nodes: [SkinNode] = []
        var tris: [(Int, Int, Int)] = []
        if let region {
            for piece in region { fill(piece, detail, &nodes, &tris) }
        } else {
            switch domain {
            case .square: grid(detail, &nodes, &tris)
            case .tube: tube(detail, &nodes, &tris)
            case .polygon, .disk: fill([outline(detail)], detail, &nodes, &tris)
            }
        }
        return finished(nodes, tris, detail)
    }

    /// Cut lists along a and b: every place its edges and creases are cut.
    private func cuts(_ detail: ModelerDetail) -> (a: [Double], b: [Double]) {
        // How long it runs each way, through its middle.
        func length(_ alongA: Bool) -> Double {
            var last: Vec3?, sum = 0.0
            for m in 0...12 {
                let x = Double(m) / 12
                let p = alongA ? jet(x, 0.5).p : jet(0.5, x).p
                if let last { sum += (p - last).length }
                last = p
            }
            return sum
        }
        let (longA, longB) = (length(true), length(false))
        // Long thin triangles shade in steps, so neither way is cut more than
        // one and a half times as long as the other.
        func evened(_ n: Int, _ mine: Double, _ others: Int, _ other: Double) -> Int {
            guard mine > 0, other > 0 else { return n }
            return min(max(n, Int((mine / other * Double(others) / 1.5).rounded(.up))), 160)
        }
        func list(_ i: Int, _ j: Int, _ creases: [Double], atLeast: Int = 0) -> [Double] {
            var all: [Double] = []
            if domain != .tube || i == 0 {
                if !sides[i].collapsed { all += sides[i].read.samples(detail).map { i == 3 ? 1 - $0 : $0 } }
                if !sides[j].collapsed { all += sides[j].read.samples(detail).map { j == 2 || j == 3 ? 1 - $0 : $0 } }
            }
            // How far the surface itself turns between its edges.
            var turning = 0.0
            for k in 1...3 {
                let c = Double(k) / 4
                var last: (way: Vec3, face: Vec3)?, sum = 0.0, faces = 0.0
                for m in 0...24 {
                    let x = Double(m) / 24
                    let at = i == 0 ? firmJet(x, c) : firmJet(c, x)
                    let now = (way: i == 0 ? at.a : at.b, face: at.normal)
                    if let last {
                        sum += ModelerCurveSampler.angle(last.way, now.way)
                        // A highlight turns twice as fast as the facing it
                        // runs along.
                        faces += 2 * ModelerCurveSampler.angle(last.face, now.face)
                    }
                    last = now
                }
                turning = max(turning, sum, faces)
            }
            let fewest = detail.maxAngle < 0.1 ? 36 : ModelerSkinCurve.fewest(detail)
            let n = max(atLeast, fewest, Int((turning / max(detail.maxAngle, 1e-3)).rounded(.up)))
            let keep = Set([0, 1] + creases)
            func thinned(_ list: [Double], _ gap: Double) -> [Double] {
                var out: [Double] = []
                for x in (list + creases + [0, 1]).sorted() {
                    guard let last = out.last, x - last < gap else { out.append(x); continue }
                    if keep.contains(x) {
                        if !keep.contains(last) { out[out.count - 1] = x } else if x - last > 1e-9 { out.append(x) }
                    }
                }
                return out
            }
            // Cut where its edges are, or evenly when that is too few for the
            // surface between them; the outline is met either way.
            let out = thinned(all, 0.45 / Double(max(n, all.count / 2)))
            return out.count > n ? out : thinned((0...n).map { Double($0) / Double(n) }, 0.45 / Double(n))
        }
        var a = list(0, 2, creasesA), b = list(1, 3, creasesB)
        let (na, nb) = (a.count - 1, b.count - 1)
        let (ea, eb) = (evened(na, longA, nb, longB), evened(nb, longB, na, longA))
        if ea > na { a = list(0, 2, creasesA, atLeast: ea) }
        if eb > nb { b = list(1, 3, creasesB, atLeast: eb) }
        return (a, b)
    }

    private func node(_ a: Double, _ b: Double) -> SkinNode { SkinNode(a: a, b: b, p: jet(a, b).p) }

    /// The outline, anticlockwise, cut where its curves are.
    func outline(_ detail: ModelerDetail) -> [SkinNode] {
        keyedOutline(detail).map(\.node)
    }

    private func keyedOutline(_ detail: ModelerDetail) -> [(node: SkinNode, key: Double)] {
        var out: [(node: SkinNode, key: Double)] = []
        let seam = domain == .tube ? cuts(detail).b : []
        for (i, side) in sides.enumerated() {
            let free = domain == .tube && i % 2 == 1
            let s = side.collapsed ? [0, 1] : free ? (i == 1 ? seam : seam.reversed().map { 1 - $0 })
                : domain == .disk ? side.read.ring(detail) : side.read.samples(detail)
            for x in s.dropLast() {
                let at = Self.place(domain, side: i, x).at
                let p: Vec3
                if free {
                    // The seam of a tube is one line, read from one side.
                    p = jet(0, at.1).p
                } else if side.collapsed {
                    p = jet(at.0, at.1).p
                } else {
                    p = side.read.point(x)
                }
                out.append((SkinNode(a: at.0, b: at.1, p: p), Double(i) + x))
            }
        }
        return out
    }

    private func grid(_ detail: ModelerDetail, _ nodes: inout [SkinNode], _ tris: inout [(Int, Int, Int)]) {
        let (U, V) = cuts(detail)
        let m = U.count, n = V.count
        // Every place but the outline's.
        for j in 1..<(n - 1) { for i in 1..<(m - 1) { nodes.append(node(U[i], V[j])) } }
        func at(_ i: Int, _ j: Int) -> Int { (j - 1) * (m - 2) + i - 1 }
        if n > 3, m > 3 {
            for j in 1..<(n - 2) {
                for i in 1..<(m - 2) {
                    tris.append((at(i, j), at(i + 1, j), at(i + 1, j + 1)))
                    tris.append((at(i, j), at(i + 1, j + 1), at(i, j + 1)))
                }
            }
        }
        var inside: [(Int, Double)] = []
        for i in 1..<(m - 1) { inside.append((at(i, 1), U[i])) }
        // The first is reached again at the end of the walk round, down the
        // last side: its corner is the one it starts at.
        inside[0].1 = -V[1]
        if n > 3 { for j in 2..<(n - 1) { inside.append((at(m - 2, j), 1 + V[j])) } }
        if n > 3, m > 3 {
            for i in stride(from: m - 3, through: 1, by: -1) { inside.append((at(i, n - 2), 3 - U[i])) }
            for j in stride(from: n - 3, to: 1, by: -1) { inside.append((at(1, j), 4 - V[j])) }
        }
        let outer = keyedOutline(detail).map { o -> (Int, Double) in
            nodes.append(o.node)
            return (nodes.count - 1, o.key)
        }
        Self.zip(outer, inside, around: 4, &tris)
    }

    private func tube(_ detail: ModelerDetail, _ nodes: inout [SkinNode], _ tris: inout [(Int, Int, Int)]) {
        let (cutA, V) = cuts(detail)
        let U = Array(cutA.dropLast())
        var rows: [[(Int, Double)]] = []
        func edge(_ i: Int) -> [(Int, Double)] {
            var out: [(Int, Double)] = []
            for s in sides[i].read.ring(detail).dropLast() {
                let at = Self.place(domain, side: i, s).at
                nodes.append(SkinNode(a: at.0, b: at.1, p: sides[i].read.point(s)))
                out.append((nodes.count - 1, at.0 >= 1 ? 0 : at.0))
            }
            return out.sorted { $0.1 < $1.1 }
        }
        rows.append(edge(0))
        for j in 1..<(V.count - 1) {
            rows.append(U.map { u in
                nodes.append(node(u, V[j]))
                return (nodes.count - 1, u)
            })
        }
        rows.append(edge(2))
        for (low, high) in Swift.zip(rows, rows.dropFirst()) { Self.zip(low, high, around: 1, &tris) }
    }

    /// Triangles between two rings of points, each with how far round it is.
    private static func zip(_ outer: [(Int, Double)], _ inner: [(Int, Double)], around: Double, _ tris: inout [(Int, Int, Int)]) {
        var i = 0, j = 0
        let (m, n) = (outer.count, inner.count)
        func key(_ ring: [(Int, Double)], _ k: Int) -> Double { ring[k % ring.count].1 + (k >= ring.count ? around : 0) }
        while i < m || j < n {
            let o = outer[i % m].0, p = inner[j % n].0
            if j >= n || (i < m && key(outer, i + 1) <= key(inner, j + 1) + 1e-12) {
                tris.append((o, outer[(i + 1) % m].0, p))
                i += 1
            } else {
                tris.append((o, inner[(j + 1) % n].0, p))
                j += 1
            }
        }
    }

    /// An outline (and its holes) filled with even triangles.
    private func fill(_ loops: [[SkinNode]], _ detail: ModelerDetail, _ nodes: inout [SkinNode], _ tris: inout [(Int, Int, Int)]) {
        // How far one step inside is, each way.
        let sa: Double, sb: Double
        switch domain {
        case .square, .tube:
            let (a, b) = cuts(detail)
            (sa, sb) = (Double(a.count - 1), Double(b.count - 1))
        case .polygon, .disk:
            sa = max(6, Double(outline(detail).count) / (2 * .pi))
            sb = sa
        }
        let base = nodes.count
        var flat: [(Double, Double)] = []
        for l in loops { for n in l { nodes.append(n); flat.append((n.a * sa, n.b * sb)) } }
        var rings: [[(Double, Double)]] = []
        var k = 0
        for l in loops { rings.append(Array(flat[k..<(k + l.count)])); k += l.count }
        var mine = ModelerTriangulate.triangulate(outer: rings[0], holes: Array(rings.dropFirst()))
            .filter { $0.0 != $0.1 && $0.1 != $0.2 && $0.0 != $0.2 }
        SkinFill.even(&mine, &flat, longest: 1.45)
        for q in flat.dropFirst(nodes.count - base) { nodes.append(node(q.0 / sa, q.1 / sb)) }
        tris += mine.map { (base + $0.0, base + $0.1, base + $0.2) }
    }

    private func finished(_ nodes: [SkinNode], _ tris: [(Int, Int, Int)], _ detail: ModelerDetail) -> ModelerSkinMesh {
        var out = ModelerSkinMesh()
        struct Key: Hashable { var node: Int, a: Int8, b: Int8 }
        var made: [Key: Int] = [:]
        made.reserveCapacity(nodes.count)
        let creased = !creasesA.isEmpty || !creasesB.isEmpty
        func on(_ x: Double, _ list: [Double]) -> Bool { list.contains { abs($0 - x) < 1e-9 } }
        let spans = (span(alongA: true), span(alongA: false))
        func corner(_ i: Int, _ mid: (Double, Double)) -> Int {
            let n = nodes[i]
            var key = Key(node: i, a: 0, b: 0)
            var at = (n.a, n.b)
            if creased {
                // Each side of a crease is lit by its own face.
                if on(n.a, creasesA) { key.a = mid.0 > n.a ? 1 : -1; at.0 += Double(key.a) * 1e-6 }
                if on(n.b, creasesB) { key.b = mid.1 > n.b ? 1 : -1; at.1 += Double(key.b) * 1e-6 }
            }
            if let k = made[key] { return k }
            made[key] = out.positions.count
            out.positions.append(n.p)
            out.normals.append(normal(at.0, at.1))
            out.uvs.append((n.a * spans.0, n.b * spans.1))
            return out.positions.count - 1
        }
        let speck = 1e-9 * max(size, 1e-9)
        for t in tris {
            let (p, q, r) = (nodes[t.0], nodes[t.1], nodes[t.2])
            guard (p.p - q.p).length > speck, (q.p - r.p).length > speck, (r.p - p.p).length > speck else { continue }
            let mid = ((p.a + q.a + r.a) / 3, (p.b + q.b + r.b) / 3)
            let ids = (corner(t.0, mid), corner(t.1, mid), corner(t.2, mid))
            out.triangles.append(turnedOver ? (ids.0, ids.2, ids.1) : ids)
        }
        out.edgeLines = lines(detail)
        return out
    }

    private func span(alongA: Bool) -> Double {
        guard domain == .square || domain == .tube else { return size / 2 }
        var l = 0.0
        for k in 0..<8 {
            let x = Double(k) / 8, y = Double(k + 1) / 8
            l += alongA ? (jet(y, 0.5).p - jet(x, 0.5).p).length : (jet(0.5, y).p - jet(0.5, x).p).length
        }
        return l
    }

    private func lines(_ detail: ModelerDetail) -> [[Vec3]] {
        var out: [[Vec3]] = []
        if let region {
            for loops in region { for l in loops where l.count > 1 {
                // A tube's seam is no edge.
                var run: [Vec3] = []
                for i in 0...l.count {
                    let n = l[i % l.count], last = l[(i + l.count - 1) % l.count]
                    let seam = domain == .tube && n.a == last.a && (n.a == 0 || n.a == 1)
                    if i > 0, seam {
                        if run.count > 1 { out.append(run) }
                        run = []
                    }
                    run.append(n.p)
                }
                if run.count > 1 { out.append(run) }
            } }
        } else {
            for (i, side) in sides.enumerated() where !side.collapsed && !(domain == .tube && i % 2 == 1) {
                out.append(side.read.samples(detail).map(side.read.point))
            }
        }
        guard region == nil else { return out }
        let (U, V) = creasesA.isEmpty && creasesB.isEmpty ? ([], []) : cuts(detail)
        for c in creasesA { out.append(V.map { jet(c, $0).p }) }
        for c in creasesB { out.append(U.map { jet($0, c).p }) }
        return out
    }
}

/// Even triangles inside an outline whose own cuts stay as they are.
enum SkinFill {
    private static func key(_ a: Int, _ b: Int) -> UInt64 {
        a < b ? UInt64(a) << 32 | UInt64(b) : UInt64(b) << 32 | UInt64(a)
    }

    static func even(_ tris: inout [(Int, Int, Int)], _ pts: inout [(Double, Double)], longest: Double) {
        flip(&tris, pts)
        for _ in 0..<10 {
            var uses: [UInt64: Int] = [:]
            for t in tris { for e in [key(t.0, t.1), key(t.1, t.2), key(t.2, t.0)] { uses[e, default: 0] += 1 } }
            var middle: [UInt64: Int] = [:]
            func length(_ a: Int, _ b: Int) -> Double { hypot(pts[a].0 - pts[b].0, pts[a].1 - pts[b].1) }
            // The longest first: a triangle is halved, not shredded.
            for t in tris {
                let edges = [(t.0, t.1), (t.1, t.2), (t.2, t.0)].filter { uses[key($0.0, $0.1)] == 2 }
                guard let e = edges.max(by: { length($0.0, $0.1) < length($1.0, $1.1) }), length(e.0, e.1) > longest,
                      middle[key(e.0, e.1)] == nil else { continue }
                pts.append(((pts[e.0].0 + pts[e.1].0) / 2, (pts[e.0].1 + pts[e.1].1) / 2))
                middle[key(e.0, e.1)] = pts.count - 1
            }
            guard !middle.isEmpty else { break }
            var out: [(Int, Int, Int)] = []
            out.reserveCapacity(tris.count * 2)
            for t in tris { split(t, middle, pts, &out) }
            tris = out
            flip(&tris, pts)
        }
    }

    private static func split(_ t: (Int, Int, Int), _ middle: [UInt64: Int], _ pts: [(Double, Double)], _ out: inout [(Int, Int, Int)]) {
        for (a, b, c) in [(t.0, t.1, t.2), (t.1, t.2, t.0), (t.2, t.0, t.1)] {
            guard let m = middle[key(a, b)] else { continue }
            split((a, m, c), middle, pts, &out)
            split((m, b, c), middle, pts, &out)
            return
        }
        out.append(t)
    }

    /// Turns the edge between two triangles wherever the other way across
    /// makes them fatter (Delaunay's test), until none does. Each turn looks
    /// again only at the four edges round it, so a fill costs about what its
    /// triangles do, not that times the passes.
    private static func flip(_ tris: inout [(Int, Int, Int)], _ pts: [(Double, Double)]) {
        let n = tris.count
        guard n > 1 else { return }
        var v: [Int] = []
        v.reserveCapacity(n * 3)
        for t in tris { v.append(t.0); v.append(t.1); v.append(t.2) }
        // The triangle across each edge, -1 at the rim. Edge k of triangle t
        // runs from its corner k to the next.
        var across = [Int](repeating: -1, count: n * 3)
        var first: [UInt64: Int] = [:]
        first.reserveCapacity(n * 2)
        for e in 0..<(n * 3) {
            let k = key(v[e], v[e - e % 3 + (e + 1) % 3])
            if let f = first[k] {
                if across[f] < 0 {
                    across[e] = f / 3
                    across[f] = e / 3
                }
            } else { first[k] = e }
        }
        func relink(_ t: Int, _ a: Int, _ b: Int, to u: Int) {
            guard t >= 0 else { return }
            for k in 0..<3 where v[t * 3 + k] == b && v[t * 3 + (k + 1) % 3] == a { across[t * 3 + k] = u }
        }
        var queue = Array(0..<(n * 3))
        var left = n * 40
        while let e = queue.popLast(), left > 0 {
            let t = e / 3, k = e % 3, u = across[e]
            guard u >= 0, u != t else { continue }
            let a = v[e], b = v[t * 3 + (k + 1) % 3], c = v[t * 3 + (k + 2) % 3]
            guard let f = (0..<3).first(where: { v[u * 3 + $0] == b && v[u * 3 + ($0 + 1) % 3] == a }) else { continue }
            let d = v[u * 3 + (f + 2) % 3]
            guard c != d else { continue }
            // c is left of a to b, d right of it.
            let (ax, ay) = (pts[a].0 - pts[d].0, pts[a].1 - pts[d].1)
            let (bx, by) = (pts[b].0 - pts[d].0, pts[b].1 - pts[d].1)
            let (cx, cy) = (pts[c].0 - pts[d].0, pts[c].1 - pts[d].1)
            let inside = (ax * ax + ay * ay) * (bx * cy - cx * by) - (bx * bx + by * by) * (ax * cy - cx * ay)
                + (cx * cx + cy * cy) * (ax * by - bx * ay)
            guard inside > 1e-9, bx * cy - by * cx > 1e-12, ax * cy - ay * cx < -1e-12 else { continue }
            let bc = across[t * 3 + (k + 1) % 3], ca = across[t * 3 + (k + 2) % 3]
            let ad = across[u * 3 + (f + 1) % 3], db = across[u * 3 + (f + 2) % 3]
            relink(ca, c, a, to: u)
            relink(db, d, b, to: t)
            (v[t * 3], v[t * 3 + 1], v[t * 3 + 2]) = (d, b, c)
            (v[u * 3], v[u * 3 + 1], v[u * 3 + 2]) = (c, a, d)
            (across[t * 3], across[t * 3 + 1], across[t * 3 + 2]) = (db, bc, u)
            (across[u * 3], across[u * 3 + 1], across[u * 3 + 2]) = (ca, ad, t)
            for x in [t * 3, t * 3 + 1, u * 3, u * 3 + 1] { queue.append(x) }
            left -= 1
        }
        for t in 0..<n { tris[t] = (v[t * 3], v[t * 3 + 1], v[t * 3 + 2]) }
    }
}
