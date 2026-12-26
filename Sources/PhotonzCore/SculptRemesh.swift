import Foundation

// MARK: - Remesh
//
// Any closed triangles (a sculpt, a pushed box, a smooth cage, several of
// them overlapping) made into one closed, evenly meshed sculpt, as a voxel
// remesh does, in four moves:
//
// 1. Rays along x, y and z through every grid line: where each one crosses
//    the triangles and which way (going in or coming out). Counting the
//    crossings along a ray says, for any grid point on it, how many solids
//    it is inside; inside any one is inside the result, so overlapping pieces
//    join into one and the buried parts go.
// 2. Surface nets, only in the cells the surface passes through (found from
//    the crossings and grown face to face, so no cell is missed): a point in
//    each cell at the middle of where the surface really crosses the cell's
//    edges, and a four-sided face across every crossed grid edge. Closed by
//    construction. A cell two sheets pass through gets a point for each.
// 3. Even it out: flips that grow the thinnest corners, points slid toward
//    the middle of their neighbours along the surface and put back on the
//    triangles it was made from.
// 4. Round what was sharp. A point near a hard edge goes back onto one face
//    or the other, never onto the edge, so the edge zigzags between them:
//    the points beside a sharp bend are smoothed until it runs even, which
//    rounds it by about a triangle.
//
// The grid is never stored whole: only the rays that hit something and the
// cells the surface passes through, so its cost follows the surface's area.
// The grid sits a fraction of a cell off round numbers, so a face lying on a
// round coordinate (a box from the ground up) never runs along a grid line.

enum SculptRemesher {

    /// The most triangles a remesh may make: past this it is refused.
    static let triangleLimit = 3_000_000

    /// The triangles of `positions` (every three entries of `indices` one
    /// triangle, wound so their front faces out) remeshed at `detail`.
    static func remesh(positions: [SIMD3<Float>], indices: [UInt32], detail: Double) throws -> SculptMesh {
        guard detail > 0, detail.isFinite else { throw SculptError("detail is above 0") }
        let tris = stride(from: 0, to: indices.count - 2, by: 3).compactMap { k -> (Vec3, Vec3, Vec3)? in
            let a = Int(indices[k]), b = Int(indices[k + 1]), c = Int(indices[k + 2])
            guard a < positions.count, b < positions.count, c < positions.count else { return nil }
            func v(_ p: SIMD3<Float>) -> Vec3 { Vec3(Double(p.x), Double(p.y), Double(p.z)) }
            return (v(positions[a]), v(positions[b]), v(positions[c]))
        }
        guard !tris.isEmpty else { throw SculptError("there is nothing to remesh: the part has no surface") }
        var area = 0.0
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        for t in tris {
            area += (t.1 - t.0).cross(t.2 - t.0).length / 2
            for p in [t.0, t.1, t.2] {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
        }
        // An even mesh at edge h has about 2.3 triangles per h squared.
        let expected = area / (detail * detail) * 2.3
        guard expected <= Double(triangleLimit) else {
            let finest = (area * 2.3 / Double(triangleLimit)).squareRoot()
            throw SculptError(String(format: "a remesh at %.4f m would make about %.0f million triangles; the finest this part takes is about %.4f m", detail, expected / 1e6, finest))
        }
        let h = detail
        let origin = lo - Vec3(2 * h, 2 * h, 2 * h) + Vec3(0.318_309_9, 0.271_828_2, 0.141_421_4) * h
        let dims = [0, 1, 2].map { a in Int(((hi[a] + 2 * h - origin[a]) / h).rounded(.up)) + 1 }
        let grid = Grid(origin: origin, h: h, n: dims)

        var clock = DispatchTime.now().uptimeNanoseconds
        func lap(_ w: String) {
            guard ProcessInfo.processInfo.environment["PHOTONZ_REMESH_LAPS"] != nil else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            print("remesh lap \(w): \((now - clock) / 1_000_000) ms")
            clock = now
        }
        // 1. Rays.
        let rays = [0, 1, 2].map { RayFamily(axis: $0, grid: grid, tris: tris) }
        for f in rays {
            let share = Double(f.brokenColumns) / Double(max(1, f.columnsHit))
            if f.brokenColumns > 2, share > 0.002 {
                throw SculptError("only closed solids can be remeshed: this part has an open surface (a face with nothing behind it, or a gap)")
            }
        }

        lap("rays")
        // 2. Surface nets.
        var nets = Nets(grid: grid, rays: rays)
        try nets.build()
        lap("nets")
        guard !nets.triangles.isEmpty else {
            throw SculptError("there is nothing inside to remesh: the part's surfaces enclose no space at this detail")
        }

        // 3. Even it out, snapping back onto what it was made from.
        var mesh = SculptEvenMesh(positions: nets.positions, triangles: nets.triangles)
        if mesh.signedVolume < 0 { mesh.reverse() }
        let near = NearestTriangle(tris: tris, reach: h)
        lap("buckets")
        for _ in 0..<4 {
            mesh.flipThin()
            lap("flip")
            mesh.relax(onto: near)
            lap("relax")
        }
        mesh.flipThin()
        mesh.roundSharp()
        mesh.flipThin()
        lap("round")
        return mesh.sculptMesh
    }

    // MARK: The grid

    struct Grid: Sendable {
        let origin: Vec3
        let h: Double
        let nx: Int, ny: Int, nz: Int
        var n: [Int] { [nx, ny, nz] }
        init(origin: Vec3, h: Double, n: [Int]) {
            self.origin = origin
            self.h = h
            nx = n[0]
            ny = n[1]
            nz = n[2]
        }
        @inline(__always) func coordinate(_ axis: Int, _ i: Int) -> Double {
            (axis == 0 ? origin.x : axis == 1 ? origin.y : origin.z) + Double(i) * h
        }
        @inline(__always) func key(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        @inline(__always) func cell(_ key: Int) -> (Int, Int, Int) { (key % nx, (key / nx) % ny, key / (nx * ny)) }
    }

    /// Every ray along one axis, with where it crosses the triangles and
    /// how many solids it is inside just after each crossing. Rays are kept
    /// as runs of one list (column c's crossings are `start[c]..<start[c+1]`).
    struct RayFamily: Sendable {
        let axis: Int
        let u: Int, v: Int
        let nu: Int, nv: Int
        var start: [Int32]
        /// Where each crossing is along the axis, sorted within a column.
        var at: [Double]
        /// How many solids the ray is inside just after each crossing.
        var inside: [Int32]
        var brokenColumns = 0
        var columnsHit = 0

        init(axis: Int, grid: Grid, tris: [(Vec3, Vec3, Vec3)]) {
            self.axis = axis
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            self.u = u
            self.v = v
            let dims = grid.n
            let nu = dims[u], nv = dims[v]
            self.nu = nu
            self.nv = nv
            let h = grid.h
            // Each run of triangles makes its own list; they are put
            // together by column after.
            let runs = max(1, min(16, tris.count / 4096))
            let each = (tris.count + runs - 1) / runs
            var lists = [[(Int32, Double, Int8)]](repeating: [], count: runs)
            lists.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let into = buffer
                DispatchQueue.concurrentPerform(iterations: runs) { r in
                    var out: [(Int32, Double, Int8)] = []
                    func pick(_ p: Vec3, _ a: Int) -> Double { a == 0 ? p.x : a == 1 ? p.y : p.z }
                    let ou = grid.coordinate(u, 0), ov = grid.coordinate(v, 0)
                    for t in min(r * each, tris.count)..<min((r + 1) * each, tris.count) {
                        let (a, b, c) = tris[t]
                        let n = (b - a).cross(c - a)
                        let na = pick(n, axis)
                        guard abs(na) > 1e-18 else { continue }
                        let sign: Int8 = na < 0 ? 1 : -1
                        let au = pick(a, u), av = pick(a, v), bu = pick(b, u), bv = pick(b, v), cu = pick(c, u), cv = pick(c, v)
                        let i0 = max(0, Int(((min(au, bu, cu) - ou) / h).rounded(.up)))
                        let i1 = min(nu - 1, Int(((max(au, bu, cu) - ou) / h).rounded(.down)))
                        let j0 = max(0, Int(((min(av, bv, cv) - ov) / h).rounded(.up)))
                        let j1 = min(nv - 1, Int(((max(av, bv, cv) - ov) / h).rounded(.down)))
                        guard i0 <= i1, j0 <= j1 else { continue }
                        let aa = pick(a, axis), ba = pick(b, axis), ca = pick(c, axis)
                        // Twice the signed area in (u, v) and each corner's
                        // share of it at the ray.
                        let whole = (bu - au) * (cv - av) - (bv - av) * (cu - au)
                        for j in j0...j1 {
                            let pv = ov + Double(j) * h
                            for i in i0...i1 {
                                let pu = ou + Double(i) * h
                                let wa = (bu - pu) * (cv - pv) - (bv - pv) * (cu - pu)
                                let wb = (cu - pu) * (av - pv) - (cv - pv) * (au - pu)
                                let wc = (au - pu) * (bv - pv) - (av - pv) * (bu - pu)
                                let hit = whole > 0 ? (wa >= 0 && wb >= 0 && wc >= 0) : (wa <= 0 && wb <= 0 && wc <= 0)
                                guard hit else { continue }
                                out.append((Int32(i + nu * j), (wa * aa + wb * ba + wc * ca) / whole, sign))
                            }
                        }
                    }
                    into[r] = out
                }
            }
            // Counting sort by column, then each column's few crossings in
            // order along the ray.
            var count = [Int32](repeating: 0, count: nu * nv + 1)
            for list in lists { for e in list { count[Int(e.0) + 1] += 1 } }
            for c in 0..<(nu * nv) { count[c + 1] += count[c] }
            start = count
            let total = Int(count[nu * nv])
            var fill = count
            var at = [Double](repeating: 0, count: total)
            var sign = [Int8](repeating: 0, count: total)
            for list in lists {
                for e in list {
                    let k = Int(fill[Int(e.0)])
                    at[k] = e.1
                    sign[k] = e.2
                    fill[Int(e.0)] += 1
                }
            }
            var inside = [Int32](repeating: 0, count: total)
            var broken = 0, hit = 0
            for c in 0..<(nu * nv) {
                let s = Int(count[c]), e = Int(count[c + 1])
                guard s < e else { continue }
                hit += 1
                if e - s > 1 {
                    for k in (s + 1)..<e {
                        let x = at[k], g = sign[k]
                        var m = k - 1
                        while m >= s, at[m] > x {
                            at[m + 1] = at[m]
                            sign[m + 1] = sign[m]
                            m -= 1
                        }
                        at[m + 1] = x
                        sign[m + 1] = g
                    }
                }
                var w: Int32 = 0
                for k in s..<e {
                    w += Int32(sign[k])
                    inside[k] = w
                }
                if w != 0 { broken += 1 }
            }
            self.at = at
            self.inside = inside
            brokenColumns = broken
            columnsHit = hit
        }

        /// Whether the point `s` along the ray at (iu, iv) is inside, or nil
        /// when that ray's crossings do not add up (it grazed an edge).
        @inline(__always) func isInside(_ iu: Int, _ iv: Int, at s: Double) -> Bool? {
            let c = iu + nu * iv
            let r0 = Int(start[c]), r1 = Int(start[c + 1])
            guard r0 < r1 else { return false }
            guard inside[r1 - 1] == 0 else { return nil }
            var lo = r0, hi = r1
            while lo < hi {
                let m = (lo + hi) >> 1
                if at[m] < s { lo = m + 1 } else { hi = m }
            }
            return lo == r0 ? false : inside[lo - 1] > 0
        }

        /// Where the ray at (iu, iv) goes from inside to outside (or back)
        /// between s0 and s1; nil when it does not.
        @inline(__always) func crossing(_ iu: Int, _ iv: Int, from s0: Double, to s1: Double) -> Double? {
            let c = iu + nu * iv
            let r0 = Int(start[c]), r1 = Int(start[c + 1])
            var lo = r0, hi = r1
            while lo < hi {
                let m = (lo + hi) >> 1
                if at[m] < s0 { lo = m + 1 } else { hi = m }
            }
            var k = lo
            while k < r1, at[k] <= s1 {
                let before = k == r0 ? false : inside[k - 1] > 0
                if before != (inside[k] > 0) { return at[k] }
                k += 1
            }
            return nil
        }
    }

    // MARK: Surface nets on the cells the surface passes through

    /// For each of the 256 ways a cell's corners can be in or out: which
    /// of its 12 edges the surface crosses, and which of the cell's points
    /// (one per sheet of surface through it) each crossed edge belongs to.
    /// Where a face has its inside corners across from each other, the
    /// inside corners join through it, so pieces that touch join, and both
    /// cells on the face read it the same way.
    struct CellTable: Sendable {
        /// 12 entries a mask: the point of each edge, -1 where uncrossed.
        var edgePoint: [Int8]
        var points: [Int8]

        static let corners = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (0, 0, 1), (1, 0, 1), (0, 1, 1), (1, 1, 1)]
        static let cellEdges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        /// Each face's corners in order round it, and the edges between
        /// them (corner k to corner k + 1).
        static let faces: [([Int], [Int])] = [
            ([0, 1, 3, 2], [0, 5, 1, 4]), ([4, 5, 7, 6], [2, 7, 3, 6]), ([0, 1, 5, 4], [0, 9, 2, 8]),
            ([2, 3, 7, 6], [1, 11, 3, 10]), ([0, 2, 6, 4], [4, 10, 6, 8]), ([1, 3, 7, 5], [5, 11, 7, 9]),
        ]
        /// The neighbour across each face.
        static let across = [(0, 0, -1), (0, 0, 1), (0, -1, 0), (0, 1, 0), (-1, 0, 0), (1, 0, 0)]

        static let shared = CellTable()

        init() {
            edgePoint = [Int8](repeating: -1, count: 256 * 12)
            points = [Int8](repeating: 0, count: 256)
            for mask in 0..<256 {
                let v = (0..<8).map { mask & (1 << $0) != 0 }
                var group = Array(0..<12)
                func root(_ e: Int) -> Int {
                    var e = e
                    while group[e] != e { e = group[e] }
                    return e
                }
                func join(_ a: Int, _ b: Int) { group[root(a)] = root(b) }
                for (cs, es) in Self.faces {
                    let crossing = (0..<4).filter { v[cs[$0]] != v[cs[($0 + 1) % 4]] }
                    if crossing.count == 2 {
                        join(es[crossing[0]], es[crossing[1]])
                    } else if crossing.count == 4 {
                        if v[cs[0]] {
                            // Corners 0 and 2 are inside and join: the
                            // sheets cut off corners 1 and 3.
                            join(es[0], es[1])
                            join(es[2], es[3])
                        } else {
                            join(es[3], es[0])
                            join(es[1], es[2])
                        }
                    }
                }
                var ids: [Int: Int8] = [:]
                for (e, (a, b)) in Self.cellEdges.enumerated() where v[a] != v[b] {
                    let r = root(e)
                    if ids[r] == nil { ids[r] = Int8(ids.count) }
                    edgePoint[mask * 12 + e] = ids[r] ?? -1
                }
                points[mask] = Int8(ids.count)
            }
        }
    }

    struct Nets {
        let grid: Grid
        let rays: [RayFamily]
        let table = CellTable.shared
        var positions: [Vec3] = []
        var triangles: [SIMD3<UInt32>] = []
        /// Whether each grid point is inside: -1 not read yet, 0 out, 1 in.
        /// A whole grid of bytes while it is small enough, a dictionary past.
        private var dense: [Int8]
        private var sparse: [Int: Bool] = [:]
        private let isDense: Bool
        /// Each active cell's slot, and per slot the point of each of its
        /// 12 edges (-1 where none).
        private var slot: [Int: Int32] = [:]
        private var cellPoints: [Int32] = []

        static let denseLimit = 96_000_000

        init(grid: Grid, rays: [RayFamily]) {
            self.grid = grid
            self.rays = rays
            let total = grid.nx * grid.ny * grid.nz
            isDense = total <= Self.denseLimit
            dense = isDense ? [Int8](repeating: -1, count: total) : []
        }

        /// Whether grid point (i, j, k) is inside: read off the x ray, or
        /// the y or z one where a ray grazed an edge and does not add up.
        @inline(__always) mutating func inside(_ i: Int, _ j: Int, _ k: Int) -> Bool {
            let key = grid.key(i, j, k)
            if isDense {
                let s = dense[key]
                if s >= 0 { return s == 1 }
            } else if let s = sparse[key] {
                return s
            }
            let s = rays[0].isInside(j, k, at: grid.coordinate(0, i))
                ?? rays[1].isInside(k, i, at: grid.coordinate(1, j))
                ?? rays[2].isInside(i, j, at: grid.coordinate(2, k)) ?? false
            if isDense { dense[key] = s ? 1 : 0 } else { sparse[key] = s }
            return s
        }

        @inline(__always) mutating func mask(_ i: Int, _ j: Int, _ k: Int) -> Int {
            var m = 0
            if inside(i, j, k) { m |= 1 }
            if inside(i + 1, j, k) { m |= 2 }
            if inside(i, j + 1, k) { m |= 4 }
            if inside(i + 1, j + 1, k) { m |= 8 }
            if inside(i, j, k + 1) { m |= 16 }
            if inside(i + 1, j, k + 1) { m |= 32 }
            if inside(i, j + 1, k + 1) { m |= 64 }
            if inside(i + 1, j + 1, k + 1) { m |= 128 }
            return m
        }

        mutating func build() throws {
            let (nx, ny, nz) = (grid.nx, grid.ny, grid.nz)
            // Seed: every cell round a grid edge an x ray crosses.
            var queue: [Int] = []
            var seen = Set<Int>()
            let fx = rays[0]
            for k in 0..<nz {
                for j in 0..<ny {
                    let c = j + fx.nu * k
                    for e in Int(fx.start[c])..<Int(fx.start[c + 1]) {
                        let i = Int(((fx.at[e] - grid.origin.x) / grid.h).rounded(.down))
                        for dk in -1...0 {
                            for dj in -1...0 {
                                let jj = j + dj, kk = k + dk
                                guard i >= 0, i < nx - 1, jj >= 0, jj < ny - 1, kk >= 0, kk < nz - 1 else { continue }
                                let key = grid.key(i, jj, kk)
                                if seen.insert(key).inserted { queue.append(key) }
                            }
                        }
                    }
                }
            }
            // Grow face to face: a face with corners on both sides is a
            // face the surface crosses, so the cell beyond it is crossed too.
            var active: [(Int, Int)] = []
            var q = 0
            let faceMasks = CellTable.faces.map { f in f.0.reduce(0) { $0 | (1 << $1) } }
            while q < queue.count {
                let key = queue[q]
                q += 1
                let (i, j, k) = grid.cell(key)
                let m = mask(i, j, k)
                guard m != 0, m != 255 else { continue }
                active.append((key, m))
                for f in 0..<6 {
                    let fm = m & faceMasks[f]
                    guard fm != 0, fm != faceMasks[f] else { continue }
                    let o = CellTable.across[f]
                    let a = i + o.0, b = j + o.1, c = k + o.2
                    guard a >= 0, a < nx - 1, b >= 0, b < ny - 1, c >= 0, c < nz - 1 else {
                        throw SculptError("the surface reached the edge of the remesh grid")
                    }
                    let nk = grid.key(a, b, c)
                    if seen.insert(nk).inserted { queue.append(nk) }
                }
            }
            active.sort { $0.0 < $1.0 }
            slot.reserveCapacity(active.count)
            cellPoints = [Int32](repeating: -1, count: active.count * 12)
            positions.reserveCapacity(active.count + active.count / 8)
            for (n, (key, m)) in active.enumerated() {
                slot[key] = Int32(n)
                place(n, key, m)
            }
            triangles.reserveCapacity(active.count * 2)
            for (key, _) in active { connect(key) }
        }

        /// The cell's point or points: one per sheet of surface through it,
        /// at the middle of where the surface really crosses its edges.
        private mutating func place(_ n: Int, _ key: Int, _ m: Int) {
            let (i, j, k) = grid.cell(key)
            let count = Int(table.points[m])
            var sums = (Vec3.zero, Vec3.zero, Vec3.zero, Vec3.zero)
            var hits = (0.0, 0.0, 0.0, 0.0)
            for e in 0..<12 {
                let g = Int(table.edgePoint[m * 12 + e])
                guard g >= 0 else { continue }
                let ca = CellTable.corners[CellTable.cellEdges[e].0]
                let axis = e >> 2
                let pi = i + ca.0, pj = j + ca.1, pk = k + ca.2
                var p = Vec3(grid.coordinate(0, pi), grid.coordinate(1, pj), grid.coordinate(2, pk))
                switch axis {
                case 0:
                    p.x = rays[0].crossing(pj, pk, from: p.x, to: p.x + grid.h) ?? p.x + grid.h / 2
                case 1:
                    p.y = rays[1].crossing(pk, pi, from: p.y, to: p.y + grid.h) ?? p.y + grid.h / 2
                default:
                    p.z = rays[2].crossing(pi, pj, from: p.z, to: p.z + grid.h) ?? p.z + grid.h / 2
                }
                switch g {
                case 0: sums.0 = sums.0 + p; hits.0 += 1
                case 1: sums.1 = sums.1 + p; hits.1 += 1
                case 2: sums.2 = sums.2 + p; hits.2 += 1
                default: sums.3 = sums.3 + p; hits.3 += 1
                }
            }
            let base = Int32(positions.count)
            if count > 0 { positions.append(sums.0 * (1 / hits.0)) }
            if count > 1 { positions.append(sums.1 * (1 / hits.1)) }
            if count > 2 { positions.append(sums.2 * (1 / hits.2)) }
            if count > 3 { positions.append(sums.3 * (1 / hits.3)) }
            for e in 0..<12 {
                let g = table.edgePoint[m * 12 + e]
                if g >= 0 { cellPoints[n * 12 + e] = base + Int32(g) }
            }
        }

        @inline(__always) private func sheet(_ i: Int, _ j: Int, _ k: Int, _ e: Int) -> Int32 {
            guard let s = slot[grid.key(i, j, k)] else { return -1 }
            return cellPoints[Int(s) * 12 + e]
        }

        private mutating func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32, flip: Bool) {
            guard a >= 0, b >= 0, c >= 0, d >= 0, a != b, a != c, a != d, b != c, b != d, c != d else { return }
            let o = flip ? (UInt32(d), UInt32(c), UInt32(b), UInt32(a)) : (UInt32(a), UInt32(b), UInt32(c), UInt32(d))
            let d02 = (positions[Int(o.0)] - positions[Int(o.2)]).length
            let d13 = (positions[Int(o.1)] - positions[Int(o.3)]).length
            if d02 <= d13 {
                triangles.append(SIMD3(o.0, o.1, o.2))
                triangles.append(SIMD3(o.0, o.2, o.3))
            } else {
                triangles.append(SIMD3(o.0, o.1, o.3))
                triangles.append(SIMD3(o.1, o.2, o.3))
            }
        }

        /// The faces across the crossed grid edges that start at this
        /// cell's lowest corner: each grid edge is visited from one cell.
        private mutating func connect(_ key: Int) {
            let (i, j, k) = grid.cell(key)
            let here = inside(i, j, k)
            if here != inside(i + 1, j, k) {
                quad(sheet(i, j - 1, k - 1, 3), sheet(i, j, k - 1, 2), sheet(i, j, k, 0), sheet(i, j - 1, k, 1), flip: !here)
            }
            if here != inside(i, j + 1, k) {
                quad(sheet(i - 1, j, k - 1, 7), sheet(i - 1, j, k, 5), sheet(i, j, k, 4), sheet(i, j, k - 1, 6), flip: !here)
            }
            if here != inside(i, j, k + 1) {
                quad(sheet(i - 1, j - 1, k, 11), sheet(i, j - 1, k, 10), sheet(i, j, k, 8), sheet(i - 1, j, k, 9), flip: !here)
            }
        }
    }

    // MARK: Snapping back onto the original

    /// The nearest point on a set of triangles, found among those bucketed
    /// near the point asked about.
    struct NearestTriangle: Sendable {
        let corners: [Vec3]
        let size: Double
        let origin: Vec3
        let bx: Int, by: Int, bz: Int
        var start: [Int32]
        var members: [Int32]

        init(tris: [(Vec3, Vec3, Vec3)], reach: Double) {
            let pts = tris.flatMap { [$0.0, $0.1, $0.2] }
            corners = pts
            var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
            for p in pts {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
            // Buckets twice the reach across, fewer if there would be too many.
            var size = reach * 2
            let span = hi - lo + Vec3(reach * 8, reach * 8, reach * 8)
            while (span.x / size) * (span.y / size) * (span.z / size) > 8_000_000 { size *= 1.25 }
            self.size = size
            origin = lo - Vec3(reach * 4, reach * 4, reach * 4)
            bx = Int(span.x / size) + 1
            by = Int(span.y / size) + 1
            bz = Int(span.z / size) + 1
            let (bx, by, bz, origin) = (self.bx, self.by, self.bz, self.origin)
            func range(_ t: Int) -> (Int, Int, Int, Int, Int, Int) {
                let a = pts[3 * t], b = pts[3 * t + 1], c = pts[3 * t + 2]
                func cell(_ v: Double, _ o: Double, _ n: Int) -> Int { max(0, min(n - 1, Int(((v - o) / size).rounded(.down)))) }
                return (cell(min(a.x, b.x, c.x) - reach, origin.x, bx), cell(max(a.x, b.x, c.x) + reach, origin.x, bx),
                        cell(min(a.y, b.y, c.y) - reach, origin.y, by), cell(max(a.y, b.y, c.y) + reach, origin.y, by),
                        cell(min(a.z, b.z, c.z) - reach, origin.z, bz), cell(max(a.z, b.z, c.z) + reach, origin.z, bz))
            }
            var count = [Int32](repeating: 0, count: bx * by * bz + 1)
            for t in 0..<tris.count {
                let r = range(t)
                for z in r.4...r.5 { for y in r.2...r.3 { for x in r.0...r.1 { count[(z * by + y) * bx + x + 1] += 1 } } }
            }
            for c in 0..<(bx * by * bz) { count[c + 1] += count[c] }
            var fill = count
            var members = [Int32](repeating: 0, count: Int(count[bx * by * bz]))
            for t in 0..<tris.count {
                let r = range(t)
                for z in r.4...r.5 {
                    for y in r.2...r.3 {
                        for x in r.0...r.1 {
                            let c = (z * by + y) * bx + x
                            members[Int(fill[c])] = Int32(t)
                            fill[c] += 1
                        }
                    }
                }
            }
            start = count
            self.members = members
        }

        func closest(to p: Vec3) -> Vec3 {
            let x = Int(((p.x - origin.x) / size).rounded(.down)), y = Int(((p.y - origin.y) / size).rounded(.down))
            let z = Int(((p.z - origin.z) / size).rounded(.down))
            guard x >= 0, x < bx, y >= 0, y < by, z >= 0, z < bz else { return p }
            let c = (z * by + y) * bx + x
            var best = p, bestD = Double.infinity
            for m in Int(start[c])..<Int(start[c + 1]) {
                let t = Int(members[m]) * 3
                let q = Self.closest(p, corners[t], corners[t + 1], corners[t + 2])
                let d = (q - p).dot(q - p)
                if d < bestD {
                    bestD = d
                    best = q
                }
            }
            return best
        }

        /// The point of triangle abc nearest p (Ericson, Real-Time
        /// Collision Detection, 5.1.5).
        static func closest(_ p: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Vec3 {
            let ab = b - a, ac = c - a, ap = p - a
            let d1 = ab.dot(ap), d2 = ac.dot(ap)
            if d1 <= 0, d2 <= 0 { return a }
            let bp = p - b
            let d3 = ab.dot(bp), d4 = ac.dot(bp)
            if d3 >= 0, d4 <= d3 { return b }
            let vc = d1 * d4 - d3 * d2
            if vc <= 0, d1 >= 0, d3 <= 0 { return a + ab * (d1 / (d1 - d3)) }
            let cp = p - c
            let d5 = ab.dot(cp), d6 = ac.dot(cp)
            if d6 >= 0, d5 <= d6 { return c }
            let vb = d5 * d2 - d1 * d6
            if vb <= 0, d2 >= 0, d6 <= 0 { return a + ac * (d2 / (d2 - d6)) }
            let va = d3 * d6 - d5 * d4
            if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6))) }
            let denom = 1 / (va + vb + vc)
            return a + ab * (vb * denom) + ac * (vc * denom)
        }
    }
}

extension SculptEvenMesh {
    /// Smooths the points beside a sharp bend, and only those.
    mutating func roundSharp() {
        let n = positions.count
        var normals = [Vec3](repeating: .zero, count: n)
        var faces: [Vec3] = []
        faces.reserveCapacity(triangles.count)
        for t in triangles {
            let cross = normal(t.x, t.y, t.z)
            faces.append(cross * (1 / max(cross.length, 1e-30)))
            for v in [t.x, t.y, t.z] { normals[Int(v)] = normals[Int(v)] + cross }
        }
        for v in 0..<n { normals[v] = normals[v] * (1 / max(normals[v].length, 1e-30)) }
        // About 23 degrees off the point's own way: more than any ball the
        // detail suits bends across one triangle.
        var sharp = [Bool](repeating: false, count: n)
        for (k, t) in triangles.enumerated() {
            for v in [t.x, t.y, t.z] where faces[k].dot(normals[Int(v)]) < 0.92 { sharp[Int(v)] = true }
        }
        // And the points round them, so the rounding fades into the face.
        var near = sharp
        for t in triangles where sharp[Int(t.x)] || sharp[Int(t.y)] || sharp[Int(t.z)] {
            (near[Int(t.x)], near[Int(t.y)], near[Int(t.z)]) = (true, true, true)
        }
        let touched = triangles.filter { near[Int($0.x)] || near[Int($0.y)] || near[Int($0.z)] }
        guard !touched.isEmpty else { return }
        // In and then most of the way out again, so what is thin (a horn's
        // tip) is evened without shrinking. More passes than this start to
        // grow slow waves along a long edge instead.
        for pass in 0..<12 {
            let step = pass % 2 == 0 ? 0.6 : -0.5
            var sum = [Vec3](repeating: .zero, count: n)
            var count = [Double](repeating: 0, count: n)
            for t in touched {
                let a = Int(t.x), b = Int(t.y), c = Int(t.z)
                let pa = positions[a], pb = positions[b], pc = positions[c]
                sum[a] = sum[a] + pb + pc
                sum[b] = sum[b] + pc + pa
                sum[c] = sum[c] + pa + pb
                count[a] += 2
                count[b] += 2
                count[c] += 2
            }
            for v in 0..<n where near[v] && count[v] > 0 {
                positions[v] = positions[v] * (1 - step) + sum[v] * (step / count[v])
            }
        }
    }

    /// Each point slid toward the middle of its neighbours along the surface
    /// the mesh itself makes there, then put back on the triangles `near`
    /// holds. The points are put back in parallel.
    mutating func relax(onto near: SculptRemesher.NearestTriangle) {
        let n = positions.count
        var sum = [Vec3](repeating: .zero, count: n)
        var weight = [Double](repeating: 0, count: n)
        var normal = [Vec3](repeating: .zero, count: n)
        for t in triangles {
            let a = Int(t.x), b = Int(t.y), c = Int(t.z)
            let pa = positions[a], pb = positions[b], pc = positions[c]
            let cross = (pb - pa).cross(pc - pa)
            let area = cross.length
            let mid = (pa + pb + pc) * (area / 3)
            sum[a] = sum[a] + mid
            sum[b] = sum[b] + mid
            sum[c] = sum[c] + mid
            weight[a] += area
            weight[b] += area
            weight[c] += area
            normal[a] = normal[a] + cross
            normal[b] = normal[b] + cross
            normal[c] = normal[c] + cross
        }
        let was = positions
        var moved = positions
        let runs = max(1, min(16, n / 8192))
        let each = (n + runs - 1) / runs
        moved.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let into = buffer
            DispatchQueue.concurrentPerform(iterations: runs) { r in
                for i in min(r * each, n)..<min((r + 1) * each, n) where weight[i] > 0 {
                    let len = normal[i].length
                    guard len > 0 else { continue }
                    let nn = normal[i] * (1 / len)
                    let p = was[i]
                    var step = sum[i] * (1 / weight[i]) - p
                    step = step - nn * step.dot(nn)
                    into[i] = near.closest(to: p + step * 0.6)
                }
            }
        }
        positions = moved
    }
}

extension ModelerBody {

    /// Everything solid in the body (faces, sweeps, smooth objects, sculpts)
    /// made into one evenly meshed sculpt at `detail` (nil: the finest
    /// sculpt's own, or one that makes about 40,000 triangles). Overlapping
    /// pieces join. Returns the sculpt's id.
    public mutating func remesh(detail: Double?) throws -> Int {
        let drawn = mesh(detail: .standard, cageLevel: .render)
        let indices = drawn.surfaces.flatMap(\.indices)
        guard !indices.isEmpty else { throw SculptError("there is nothing to remesh: the part has no surface") }
        var h = detail ?? (sculpts ?? [:]).values.map(\.detail).min()
        if h == nil {
            var area = 0.0
            for k in stride(from: 0, to: indices.count - 2, by: 3) {
                let a = drawn.positions[Int(indices[k])], b = drawn.positions[Int(indices[k + 1])], c = drawn.positions[Int(indices[k + 2])]
                area += Double(sculptLength(sculptCross(b - a, c - a))) / 2
            }
            h = (area * 2.3 / 40_000).squareRoot()
        }
        guard let h, h > 0, h.isFinite else { throw SculptError("detail is above 0") }
        let made = try SculptRemesher.remesh(positions: drawn.positions, indices: indices, detail: h)
        var fresh = ModelerBody()
        fresh.nextID = nextID
        let id = fresh.newID()
        var sculpt = ModelerSculpt(skeleton: nil, detail: h, mesh: made)
        // Made afresh, it is still worked on both sides at once.
        if let was = (sculpts ?? [:]).sorted(by: { $0.key < $1.key }).map(\.value).first(where: \.isSymmetric) {
            (sculpt.symmetry, sculpt.middle) = (true, was.middle ?? was.skeleton?.middle)
        }
        fresh.sculpts = [id: sculpt]
        self = fresh
        return id
    }
}

private extension Vec3 {
    /// x, y or z by number (0, 1, 2).
    subscript(_ axis: Int) -> Double {
        get { axis == 0 ? x : axis == 1 ? y : z }
        set {
            switch axis {
            case 0: x = newValue
            case 1: y = newValue
            default: z = newValue
            }
        }
    }
}
