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

    func mesh() throws -> SculptMesh {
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
        return mesh.sculptMesh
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
        var edgeTris: [UInt64: SIMD2<Int32>] = [:]
        edgeTris.reserveCapacity(triangles.count * 3 / 2)
        var valence = [Int32](repeating: 0, count: positions.count)
        func note(_ t: Int) {
            let tri = triangles[t]
            for (a, b) in [(tri.x, tri.y), (tri.y, tri.z), (tri.z, tri.x)] {
                let k = Self.key(a, b)
                if var two = edgeTris[k] {
                    if two.x == Int32(t) || two.y == Int32(t) { continue }
                    two.y = Int32(t)
                    edgeTris[k] = two
                } else {
                    edgeTris[k] = SIMD2(Int32(t), -1)
                }
            }
        }
        for t in triangles.indices { note(t) }
        for t in triangles { valence[Int(t.x)] += 1; valence[Int(t.y)] += 1; valence[Int(t.z)] += 1 }

        for _ in 0..<4 {
            var flipped = 0
            for k in Array(edgeTris.keys) {
                guard let two = edgeTris[k], two.y >= 0 else { continue }
                let a = UInt32(k >> 32), b = UInt32(k & 0xFFFF_FFFF)
                let t0 = Int(two.x), t1 = Int(two.y)
                guard let c = other(triangles[t0], a, b), let d = other(triangles[t1], a, b) else { continue }
                guard c != d, edgeTris[Self.key(c, d)] == nil, valence[Int(a)] > 3, valence[Int(b)] > 3 else { continue }
                let before = min(smallestCorner(a, b, c), smallestCorner(a, b, d))
                let after = min(smallestCorner(c, d, a), smallestCorner(c, d, b))
                guard after > before + 1e-3 else { continue }
                // Which way round each triangle walks: keep the old sense.
                let n0 = normal(triangles[t0].x, triangles[t0].y, triangles[t0].z)
                let n1 = normal(triangles[t1].x, triangles[t1].y, triangles[t1].z)
                guard n0.dot(n1) > 0.5 * n0.length * n1.length else { continue }
                // Triangle t0 walks a to b (rotated so it reads a, b, c) or b to a.
                let forward = walks(triangles[t0], a, b)
                let (p, q) = forward ? (a, b) : (b, a)
                // t0 = (p, q, c), t1 = (q, p, d); after: (c, p, d) and (d, q, c).
                let new0 = SIMD3(c, p, d), new1 = SIMD3(d, q, c)
                let m0 = normal(new0.x, new0.y, new0.z), m1 = normal(new1.x, new1.y, new1.z)
                let avg = n0 + n1
                guard m0.dot(avg) > 0, m1.dot(avg) > 0 else { continue }
                triangles[t0] = new0
                triangles[t1] = new1
                edgeTris[k] = nil
                edgeTris[Self.key(c, d)] = SIMD2(Int32(t0), Int32(t1))
                // p-d moved from t1 to t0; q-c moved from t0 to t1.
                replace(&edgeTris, Self.key(p, d), Int32(t1), Int32(t0))
                replace(&edgeTris, Self.key(q, c), Int32(t0), Int32(t1))
                valence[Int(a)] -= 1
                valence[Int(b)] -= 1
                valence[Int(c)] += 1
                valence[Int(d)] += 1
                flipped += 1
            }
            if flipped == 0 { break }
        }
    }

    private func replace(_ map: inout [UInt64: SIMD2<Int32>], _ k: UInt64, _ from: Int32, _ to: Int32) {
        guard var two = map[k] else { return }
        if two.x == from { two.x = to } else if two.y == from { two.y = to }
        map[k] = two
    }

    private func other(_ t: SIMD3<UInt32>, _ a: UInt32, _ b: UInt32) -> UInt32? {
        for v in [t.x, t.y, t.z] where v != a && v != b { return v }
        return nil
    }

    /// Whether the triangle walks from a straight to b.
    private func walks(_ t: SIMD3<UInt32>, _ a: UInt32, _ b: UInt32) -> Bool {
        (t.x == a && t.y == b) || (t.y == a && t.z == b) || (t.z == a && t.x == b)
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
