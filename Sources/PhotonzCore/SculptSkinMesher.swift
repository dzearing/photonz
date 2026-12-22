import Foundation

// MARK: - Meshing a skin
//
// A skeleton's blended distance made into triangles in three moves:
//
// 1. Sample the distance on a grid one detail apart, only near each capsule
//    (far from every capsule a point is simply outside).
// 2. Surface nets: one point in each grid cell the skin passes through, at
//    the middle of where the skin crosses the cell's edges, and a four-sided
//    face across every grid edge the skin crosses, cut into two triangles
//    along its shorter diagonal. The result is closed by construction.
// 3. Even it out: a few rounds of flipping edges that leave a thin triangle,
//    sliding each point toward the middle of its neighbours along the skin,
//    and putting it back on the skin. Surface nets alone leave triangles with
//    corners of a few degrees where the skin grazes a grid point; the rounds
//    take every corner above 15 degrees.

struct SculptSkinMesher {
    let field: SculptField
    /// The edge length aimed for, metres.
    private(set) var detail: Double

    /// The most grid points sampled: 4 million, about 16 MB of distances.
    static let gridLimit = 4_000_000

    init(field: SculptField, detail: Double) {
        self.field = field
        self.detail = detail
    }

    /// The skin, and how big its triangles really are: bigger than asked
    /// where the grid would have too many points.
    func mesh() throws -> (mesh: SculptMesh, detail: Double) {
        var h = detail
        let pad = 2.5 * h + (field.pieces.map(\.blend).max() ?? 0)
        let lo = field.lo - Vec3(pad, pad, pad), hi = field.hi + Vec3(pad, pad, pad)
        var dims = (0, 0, 0)
        while true {
            dims = (Int(((hi.x - lo.x) / h).rounded(.up)) + 1, Int(((hi.y - lo.y) / h).rounded(.up)) + 1,
                    Int(((hi.z - lo.z) / h).rounded(.up)) + 1)
            if dims.0 * dims.1 * dims.2 <= Self.gridLimit { break }
            h *= 1.15
        }
        let (nx, ny, nz) = dims
        func index(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        func point(_ i: Int, _ j: Int, _ k: Int) -> Vec3 { Vec3(lo.x + Double(i) * h, lo.y + Double(j) * h, lo.z + Double(k) * h) }

        // 1. The distance near each capsule.
        var value = [Float](repeating: 1e9, count: nx * ny * nz)
        for c in field.pieces {
            let reach = c.blend + 2 * h
            let i0 = max(0, Int(((c.lo.x - reach - lo.x) / h).rounded(.down))), i1 = min(nx - 1, Int(((c.hi.x + reach - lo.x) / h).rounded(.up)))
            let j0 = max(0, Int(((c.lo.y - reach - lo.y) / h).rounded(.down))), j1 = min(ny - 1, Int(((c.hi.y + reach - lo.y) / h).rounded(.up)))
            let k0 = max(0, Int(((c.lo.z - reach - lo.z) / h).rounded(.down))), k1 = min(nz - 1, Int(((c.hi.z + reach - lo.z) / h).rounded(.up)))
            guard i0 <= i1, j0 <= j1, k0 <= k1 else { continue }
            for k in k0...k1 {
                for j in j0...j1 {
                    for i in i0...i1 {
                        let n = index(i, j, k)
                        value[n] = Float(SculptField.smoothMin(Double(value[n]), c.distance(point(i, j, k)), c.blend))
                    }
                }
            }
        }

        // 2. Surface nets, one point per sheet of skin in a cell: where a
        // cell's face has its inside and outside corners in a checkerboard,
        // two sheets pass through the cell, and one shared point there would
        // join them in an edge four triangles use. The face's middle (the
        // mean of its corners, the same number from the cells on both sides)
        // says which corners join, so both cells split the sheets alike.
        var cellSlot = [Int32](repeating: -1, count: nx * ny * nz)
        var edgePoint: [Int32] = []
        var positions: [Vec3] = []
        let corners = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (0, 0, 1), (1, 0, 1), (0, 1, 1), (1, 1, 1)]
        let cellEdges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        // Each face's corners in order round it, and the edges between them
        // (corner k to corner k + 1).
        let faces: [([Int], [Int])] = [([0, 1, 3, 2], [0, 5, 1, 4]), ([4, 5, 7, 6], [2, 7, 3, 6]), ([0, 1, 5, 4], [0, 9, 2, 8]),
                                       ([2, 3, 7, 6], [1, 11, 3, 10]), ([0, 2, 6, 4], [4, 10, 6, 8]), ([1, 3, 7, 5], [5, 11, 7, 9])]
        var v = [Float](repeating: 0, count: 8)
        var group = [Int](repeating: 0, count: 12)
        func root(_ e: Int) -> Int {
            var e = e
            while group[e] != e { e = group[e] }
            return e
        }
        func join(_ a: Int, _ b: Int) { group[root(a)] = root(b) }
        for k in 0..<(nz - 1) {
            for j in 0..<(ny - 1) {
                for i in 0..<(nx - 1) {
                    var inside = 0
                    for (c, o) in corners.enumerated() {
                        v[c] = value[index(i + o.0, j + o.1, k + o.2)]
                        if v[c] < 0 { inside += 1 }
                    }
                    guard inside > 0, inside < 8 else { continue }
                    for e in 0..<12 { group[e] = e }
                    for (cs, es) in faces {
                        let crossing = (0..<4).filter { (v[cs[$0]] < 0) != (v[cs[($0 + 1) % 4]] < 0) }
                        if crossing.count == 2 {
                            join(es[crossing[0]], es[crossing[1]])
                        } else if crossing.count == 4 {
                            let middle = (v[cs[0]] + v[cs[1]] + v[cs[2]] + v[cs[3]]) / 4
                            if (middle < 0) == (v[cs[0]] < 0) {
                                // Corners 0 and 2 join across the middle: the
                                // sheets cut off corners 1 and 3.
                                join(es[0], es[1])
                                join(es[2], es[3])
                            } else {
                                join(es[3], es[0])
                                join(es[1], es[2])
                            }
                        }
                    }
                    let base = Int32(edgePoint.count)
                    cellSlot[index(i, j, k)] = base
                    edgePoint += [Int32](repeating: -1, count: 12)
                    var sums: [Int: (Vec3, Double)] = [:]
                    for (e, (a, b)) in cellEdges.enumerated() where (v[a] < 0) != (v[b] < 0) {
                        let t = Double(v[a] / (v[a] - v[b]))
                        let pa = point(i + corners[a].0, j + corners[a].1, k + corners[a].2)
                        let pb = point(i + corners[b].0, j + corners[b].1, k + corners[b].2)
                        let r = root(e)
                        let was = sums[r] ?? (.zero, 0)
                        sums[r] = (was.0 + pa + (pb - pa) * t, was.1 + 1)
                    }
                    var made: [Int: Int32] = [:]
                    for r in sums.keys.sorted() {
                        guard let (sum, n) = sums[r] else { continue }
                        made[r] = Int32(positions.count)
                        positions.append(sum * (1 / n))
                    }
                    for (e, (a, b)) in cellEdges.enumerated() where (v[a] < 0) != (v[b] < 0) {
                        edgePoint[Int(base) + e] = made[root(e)] ?? -1
                    }
                }
            }
        }
        /// The point of the sheet that crosses local edge `e` of cell (i, j, k).
        func sheet(_ i: Int, _ j: Int, _ k: Int, _ e: Int) -> Int32 {
            let base = cellSlot[index(i, j, k)]
            return base < 0 ? -1 : edgePoint[Int(base) + e]
        }
        var triangles: [SIMD3<UInt32>] = []
        func quad(_ q: [Int32], flip: Bool) {
            guard q.allSatisfy({ $0 >= 0 }) else { return }
            let a = q.map { UInt32($0) }
            let o = flip ? [a[3], a[2], a[1], a[0]] : a
            // Cut along the shorter diagonal.
            let d02 = (positions[Int(o[0])] - positions[Int(o[2])]).length
            let d13 = (positions[Int(o[1])] - positions[Int(o[3])]).length
            if d02 <= d13 {
                triangles.append(SIMD3(o[0], o[1], o[2]))
                triangles.append(SIMD3(o[0], o[2], o[3]))
            } else {
                triangles.append(SIMD3(o[0], o[1], o[3]))
                triangles.append(SIMD3(o[1], o[2], o[3]))
            }
        }
        // A grid edge seen from each cell round it is that cell's local edge
        // along the same axis at the opposite offsets.
        for k in 1..<(nz - 1) {
            for j in 1..<(ny - 1) {
                for i in 1..<(nx - 1) {
                    let here = value[index(i, j, k)] < 0
                    // Along x: the cells round it differ in j and k.
                    if here != (value[index(i + 1, j, k)] < 0) {
                        quad([sheet(i, j - 1, k - 1, 3), sheet(i, j, k - 1, 2), sheet(i, j, k, 0), sheet(i, j - 1, k, 1)], flip: !here)
                    }
                    // Along y: they differ in k and i.
                    if here != (value[index(i, j + 1, k)] < 0) {
                        quad([sheet(i - 1, j, k - 1, 7), sheet(i - 1, j, k, 5), sheet(i, j, k, 4), sheet(i, j, k - 1, 6)], flip: !here)
                    }
                    // Along z: they differ in i and j.
                    if here != (value[index(i, j, k + 1)] < 0) {
                        quad([sheet(i - 1, j - 1, k, 11), sheet(i, j - 1, k, 10), sheet(i, j, k, 8), sheet(i - 1, j, k, 9)], flip: !here)
                    }
                }
            }
        }
        guard !triangles.isEmpty else { throw SculptError("the skeleton is too small to skin at this detail") }

        // 3. Even it out.
        var mesh = SculptEvenMesh(positions: positions, triangles: triangles)
        if mesh.signedVolume < 0 { mesh.reverse() }
        let field = self.field
        let snap: (Vec3) -> Vec3 = { p in
            var q = p
            for _ in 0..<3 {
                let d = field.distance(q)
                if abs(d) < h * 1e-4 { break }
                q = q - field.gradient(q, step: h * 0.05) * d
            }
            return q
        }
        let normal: (Vec3) -> Vec3 = { field.gradient($0, step: h * 0.05) }
        for _ in 0..<6 {
            mesh.flipThin()
            mesh.relax(normal: normal, snap: snap)
        }
        mesh.flipThin()
        return (mesh.sculptMesh, h)
    }
}

// MARK: Evening out a mesh

/// A triangle mesh being evened out: edge flips and sliding points along
/// the surface. Kept in doubles while it works.
struct SculptEvenMesh {
    var positions: [Vec3]
    var triangles: [SIMD3<UInt32>]

    init(positions: [Vec3], triangles: [SIMD3<UInt32>]) {
        self.positions = positions
        self.triangles = triangles
    }

    var signedVolume: Double {
        triangles.reduce(0) { sum, t in
            sum + positions[Int(t.x)].dot(positions[Int(t.y)].cross(positions[Int(t.z)])) / 6
        }
    }

    mutating func reverse() { triangles = triangles.map { SIMD3($0.x, $0.z, $0.y) } }

    var sculptMesh: SculptMesh {
        SculptMesh(positions: positions.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }, triangles: triangles)
    }

    @inline(__always) static func key(_ a: UInt32, _ b: UInt32) -> UInt64 {
        a < b ? (UInt64(a) << 32 | UInt64(b)) : (UInt64(b) << 32 | UInt64(a))
    }

    /// The smallest corner of the triangle a, b, c, in radians.
    func smallestCorner(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Double {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        func angle(_ u: Vec3, _ v: Vec3) -> Double {
            let l = u.length * v.length
            return l > 0 ? acos(max(-1, min(1, u.dot(v) / l))) : 0
        }
        return min(angle(pb - pa, pc - pa), angle(pa - pb, pc - pb), angle(pa - pc, pb - pc))
    }

    func normal(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Vec3 {
        (positions[Int(b)] - positions[Int(a)]).cross(positions[Int(c)] - positions[Int(a)])
    }

    /// Flips every edge whose two triangles have a larger smallest corner
    /// the other way round, until none does (or a few sweeps pass). A flip
    /// never folds the surface, never makes an edge that is already there and
    /// never leaves a point with fewer than three triangles.
    mutating func flipThin() {
        let nt = triangles.count, nv = positions.count
        @inline(__always) func corner(_ t: Int, _ k: Int) -> UInt32 {
            let tri = triangles[t]
            return k == 0 ? tri.x : k == 1 ? tri.y : tri.z
        }
        // Half-edge h = 3t + k runs from corner k of triangle t to corner
        // k + 1; its twin runs the other way in the triangle across. Found
        // through the half-edges leaving each point.
        var first = [Int32](repeating: 0, count: nv + 1)
        for t in triangles {
            first[Int(t.x) + 1] += 1
            first[Int(t.y) + 1] += 1
            first[Int(t.z) + 1] += 1
        }
        for v in 0..<nv { first[v + 1] += first[v] }
        var fill = first
        var leaving = [Int32](repeating: 0, count: nt * 3)
        for h in 0..<(nt * 3) {
            let a = Int(corner(h / 3, h % 3))
            leaving[Int(fill[a])] = Int32(h)
            fill[a] += 1
        }
        var valence = [Int32](repeating: 0, count: nv)
        for v in 0..<nv { valence[v] = first[v + 1] - first[v] }
        var twin = [Int32](repeating: -1, count: nt * 3)
        for h in 0..<(nt * 3) {
            let a = corner(h / 3, h % 3), b = corner(h / 3, (h % 3 + 1) % 3)
            var found: Int32 = -1, many = false
            for m in Int(first[Int(b)])..<Int(first[Int(b) + 1]) {
                let g = Int(leaving[m])
                if corner(g / 3, (g % 3 + 1) % 3) == a {
                    if found >= 0 { many = true }
                    found = Int32(g)
                }
            }
            // An edge walked twice the same way, or by more than two
            // triangles, is left alone.
            if !many { twin[h] = found }
        }
        @inline(__always) func next(_ h: Int) -> Int { h - h % 3 + (h % 3 + 1) % 3 }
        /// Whether a and b are already joined by an edge: the half-edges
        /// round a, turned through, starting from `h`, one that leaves a.
        func joined(_ h: Int, _ b: UInt32) -> Bool {
            var g = h
            for _ in 0..<64 {
                if corner(g / 3, (g % 3 + 1) % 3) == b { return true }
                // The half-edge coming into a in g's triangle, then across.
                let into = next(next(g))
                let across = twin[into]
                guard across >= 0 else { break }
                g = Int(across)
                if g == h { return false }
            }
            // An open or tangled ring: look the slow way.
            for t in 0..<nt {
                let tri = triangles[t]
                let a = corner(h / 3, h % 3)
                if (tri.x == a || tri.y == a || tri.z == a) && (tri.x == b || tri.y == b || tri.z == b) { return true }
            }
            return false
        }
        /// The largest cosine of any corner of a, b, c (the smallest corner
        /// has the largest cosine).
        func worst(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Double {
            let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
            let ab = pb - pa, ac = pc - pa, bc = pc - pb
            let lab = ab.length, lac = ac.length, lbc = bc.length
            guard lab > 0, lac > 0, lbc > 0 else { return 1 }
            let ca = ab.dot(ac) / (lab * lac)
            let cb = -ab.dot(bc) / (lab * lbc)
            let cc = ac.dot(bc) / (lac * lbc)
            return max(ca, cb, cc)
        }
        for _ in 0..<4 {
            var flipped = 0
            for h in 0..<(nt * 3) {
                let g = Int(twin[h])
                guard g > h else { continue }
                let t0 = h / 3, t1 = g / 3
                let p = corner(t0, h % 3), q = corner(t0, (h % 3 + 1) % 3), c = corner(t0, (h % 3 + 2) % 3)
                let d = corner(t1, (g % 3 + 2) % 3)
                guard c != d, valence[Int(p)] > 3, valence[Int(q)] > 3 else { continue }
                let before = max(worst(p, q, c), worst(q, p, d))
                let after = max(worst(c, p, d), worst(d, q, c))
                guard after < before - 1e-6 else { continue }
                let n0 = normal(p, q, c), n1 = normal(q, p, d)
                guard n0.dot(n1) > 0.5 * n0.length * n1.length else { continue }
                let m0 = normal(c, p, d), m1 = normal(d, q, c)
                let avg = n0 + n1
                guard m0.dot(avg) > 0, m1.dot(avg) > 0 else { continue }
                // c -> p leaves c in t0: turn round c from there.
                let cp = 3 * t0 + (h % 3 + 2) % 3
                guard !joined(cp, d) else { continue }
                let qc = 3 * t0 + (h % 3 + 1) % 3
                let pd = 3 * t1 + (g % 3 + 1) % 3, dq = 3 * t1 + (g % 3 + 2) % 3
                let tcp = twin[cp], tpd = twin[pd], tdq = twin[dq], tqc = twin[qc]
                // After: t0 = (c, p, d), t1 = (d, q, c).
                triangles[t0] = SIMD3(c, p, d)
                triangles[t1] = SIMD3(d, q, c)
                func link(_ a: Int, _ b: Int32) {
                    twin[a] = b
                    if b >= 0 { twin[Int(b)] = Int32(a) }
                }
                link(3 * t0, tcp)
                link(3 * t0 + 1, tpd)
                link(3 * t1, tdq)
                link(3 * t1 + 1, tqc)
                twin[3 * t0 + 2] = Int32(3 * t1 + 2)
                twin[3 * t1 + 2] = Int32(3 * t0 + 2)
                valence[Int(p)] -= 1
                valence[Int(q)] -= 1
                valence[Int(c)] += 1
                valence[Int(d)] += 1
                flipped += 1
            }
            if flipped == 0 { break }
        }
    }

    /// Each point slid half way toward the middle of its neighbours, along
    /// the surface only (`normal`), then put back on it (`snap`).
    mutating func relax(normal: (Vec3) -> Vec3, snap: (Vec3) -> Vec3) {
        var sum = [Vec3](repeating: .zero, count: positions.count)
        var weight = [Double](repeating: 0, count: positions.count)
        // Each neighbour weighted by the area of the triangles it shares, so
        // the points spread by area, not by count.
        for t in triangles {
            let ids = [Int(t.x), Int(t.y), Int(t.z)]
            let area = cornerCross(ids[0], ids[1], ids[2]).length
            let mid = (positions[ids[0]] + positions[ids[1]] + positions[ids[2]]) * (1.0 / 3)
            for i in ids {
                sum[i] = sum[i] + mid * area
                weight[i] += area
            }
        }
        var moved = positions
        for i in positions.indices where weight[i] > 0 {
            let p = positions[i]
            let target = sum[i] * (1 / weight[i])
            let n = normal(p)
            var step = target - p
            step = step - n * step.dot(n)
            moved[i] = snap(p + step * 0.6)
        }
        positions = moved
    }

    private func cornerCross(_ a: Int, _ b: Int, _ c: Int) -> Vec3 {
        (positions[b] - positions[a]).cross(positions[c] - positions[a])
    }
}
