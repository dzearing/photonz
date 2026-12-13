import Foundation

// MARK: - Solids as exact distances, for joining and rounding
//
// The second half of the modeler's kernel (docs/design/modeler.md). Drawing
// and push-pull work on the boundary model (`ModelerBody`); joining solids
// and rounding the edge where they meet is where polygon modellers shred
// geometry, because two faceted curves never meet cleanly. Here every solid
// is an exact signed distance (negative inside), a join or a cut is a min or a
// max, and a rounded join is the rolling-ball blend of the two distances, so
// the fillet is exact wherever the surfaces meet at right angles and smooth
// everywhere. Triangles come only at the end, from `mesh`, which walks a grid
// and puts one corner in each cell the surface crosses (surface nets), pulls
// it onto the true surface, and joins neighbouring cells into a closed skin.
//
// Written for this project from the published methods (Gibson's surface nets;
// the rounded min/max of Mercury's hg_sdf, MIT); no code was copied.

public indirect enum ModelerField: Hashable, Codable, Sendable {
    /// A capped cylinder centred on `centre`, `length` long along `axis`.
    case cylinder(centre: Vec3, axis: Vec3, radius: Double, length: Double)
    case box(centre: Vec3, half: Vec3)
    case sphere(centre: Vec3, radius: Double)
    /// The two together, the crease where they meet rounded to `round`.
    case union(ModelerField, ModelerField, round: Double)
    /// The first with the second cut away, the cut's edge rounded to `round`.
    case subtract(ModelerField, ModelerField, round: Double)
    /// Only where both are, the edge rounded to `round`.
    case intersect(ModelerField, ModelerField, round: Double)

    /// Signed distance to the surface: negative inside.
    public func distance(_ p: Vec3) -> Double {
        switch self {
        case .cylinder(let c, let axis, let r, let length):
            let a = axis.normalized
            let d = p - c
            let h = d.dot(a)
            let radial = (d - a * h).length
            let qx = radial - r, qy = abs(h) - length / 2
            let outside = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot()
            return min(max(qx, qy), 0) + outside
        case .box(let c, let half):
            let d = p - c
            let qx = abs(d.x) - half.x, qy = abs(d.y) - half.y, qz = abs(d.z) - half.z
            let outside = Vec3(max(qx, 0), max(qy, 0), max(qz, 0)).length
            return min(max(qx, max(qy, qz)), 0) + outside
        case .sphere(let c, let r):
            return (p - c).length - r
        case .union(let a, let b, let r):
            let da = a.distance(p), db = b.distance(p)
            guard r > 0 else { return min(da, db) }
            let ux = max(r - da, 0), uy = max(r - db, 0)
            return max(r, min(da, db)) - (ux * ux + uy * uy).squareRoot()
        case .intersect(let a, let b, let r):
            return Self.roundMax(a.distance(p), b.distance(p), r)
        case .subtract(let a, let b, let r):
            return Self.roundMax(a.distance(p), -b.distance(p), r)
        }
    }

    static func roundMax(_ da: Double, _ db: Double, _ r: Double) -> Double {
        guard r > 0 else { return max(da, db) }
        let ux = max(r + da, 0), uy = max(r + db, 0)
        return min(-r, max(da, db)) + (ux * ux + uy * uy).squareRoot()
    }

    /// The way the distance grows fastest at `p` (the outward normal on the
    /// surface).
    public func gradient(_ p: Vec3, step h: Double = 1e-6) -> Vec3 {
        Vec3(distance(p + Vec3(h, 0, 0)) - distance(p - Vec3(h, 0, 0)),
             distance(p + Vec3(0, h, 0)) - distance(p - Vec3(0, h, 0)),
             distance(p + Vec3(0, 0, h)) - distance(p - Vec3(0, 0, h))) / (2 * h)
    }

    /// A closed triangle skin of the solid inside `bounds`, cells `cell` wide.
    /// Each corner is pulled onto the true surface; triangles are wound
    /// anticlockwise from outside.
    public func mesh(bounds: LitBounds, cell: Double) -> (positions: [Vec3], triangles: [(Int, Int, Int)]) {
        let lo = bounds.min - Vec3(cell, cell, cell) * 1.5
        let size = bounds.size + Vec3(cell, cell, cell) * 3
        let nx = max(2, Int((size.x / cell).rounded(.up)) + 1)
        let ny = max(2, Int((size.y / cell).rounded(.up)) + 1)
        let nz = max(2, Int((size.z / cell).rounded(.up)) + 1)
        func at(_ i: Int, _ j: Int, _ k: Int) -> Vec3 { lo + Vec3(Double(i), Double(j), Double(k)) * cell }
        var value = [Double](repeating: 0, count: nx * ny * nz)
        func idx(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        for k in 0..<nz { for j in 0..<ny { for i in 0..<nx { value[idx(i, j, k)] = distance(at(i, j, k)) } } }

        // One corner per cell the surface crosses.
        var cellVertex = [Int](repeating: -1, count: nx * ny * nz)
        var positions: [Vec3] = []
        let corners = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (0, 0, 1), (1, 0, 1), (0, 1, 1), (1, 1, 1)]
        let cellEdges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        for k in 0..<(nz - 1) {
            for j in 0..<(ny - 1) {
                for i in 0..<(nx - 1) {
                    let vals = corners.map { value[idx(i + $0.0, j + $0.1, k + $0.2)] }
                    let inside = vals.filter { $0 < 0 }.count
                    guard inside > 0, inside < 8 else { continue }
                    var sum = Vec3.zero
                    var n = 0.0
                    for (a, b) in cellEdges where (vals[a] < 0) != (vals[b] < 0) {
                        let t = vals[a] / (vals[a] - vals[b])
                        let pa = at(i + corners[a].0, j + corners[a].1, k + corners[a].2)
                        let pb = at(i + corners[b].0, j + corners[b].1, k + corners[b].2)
                        sum = sum + pa.mixed(with: pb, by: t)
                        n += 1
                    }
                    var p = sum / n
                    // Onto the true surface, kept inside the cell.
                    let cmin = at(i, j, k), cmax = at(i + 1, j + 1, k + 1)
                    for _ in 0..<4 {
                        let g = gradient(p, step: cell * 1e-3)
                        let g2 = g.dot(g)
                        guard g2 > 1e-12 else { break }
                        p = p - g * (distance(p) / g2)
                        p = Vec3(min(max(p.x, cmin.x), cmax.x), min(max(p.y, cmin.y), cmax.y), min(max(p.z, cmin.z), cmax.z))
                    }
                    cellVertex[idx(i, j, k)] = positions.count
                    positions.append(p)
                }
            }
        }

        // One quad for every grid edge the surface crosses, from the four
        // cells around it, split along its shorter diagonal.
        var tris: [(Int, Int, Int)] = []
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, flip: Bool) {
            guard a >= 0, b >= 0, c >= 0, d >= 0 else { return }
            let (p, q, r, s) = flip ? (a, d, c, b) : (a, b, c, d)
            if (positions[p] - positions[r]).length <= (positions[q] - positions[s]).length {
                tris.append((p, q, r))
                tris.append((p, r, s))
            } else {
                tris.append((p, q, s))
                tris.append((q, r, s))
            }
        }
        for k in 1..<(nz - 1) {
            for j in 1..<(ny - 1) {
                for i in 1..<(nx - 1) {
                    let v0 = value[idx(i, j, k)]
                    // Along x.
                    if i + 1 < nx, (v0 < 0) != (value[idx(i + 1, j, k)] < 0) {
                        quad(cellVertex[idx(i, j - 1, k - 1)], cellVertex[idx(i, j, k - 1)],
                             cellVertex[idx(i, j, k)], cellVertex[idx(i, j - 1, k)], flip: v0 >= 0)
                    }
                    // Along y.
                    if j + 1 < ny, (v0 < 0) != (value[idx(i, j + 1, k)] < 0) {
                        quad(cellVertex[idx(i - 1, j, k - 1)], cellVertex[idx(i - 1, j, k)],
                             cellVertex[idx(i, j, k)], cellVertex[idx(i, j, k - 1)], flip: v0 >= 0)
                    }
                    // Along z.
                    if k + 1 < nz, (v0 < 0) != (value[idx(i, j, k + 1)] < 0) {
                        quad(cellVertex[idx(i - 1, j - 1, k)], cellVertex[idx(i, j - 1, k)],
                             cellVertex[idx(i, j, k)], cellVertex[idx(i - 1, j, k)], flip: v0 >= 0)
                    }
                }
            }
        }
        return (positions, tris)
    }
}

/// What a triangle skin is like: whether it is closed, how thin its thinnest
/// triangles are, how far it strays from the true surface, and its volume.
public struct ModelerSkinReport: Hashable, Sendable {
    public var triangles: Int
    /// Edges not shared by exactly two triangles.
    public var openOrTangledEdges: Int
    /// Triangles with an angle under `sliverAngle` degrees.
    public var slivers: Int
    public var sliverAngle: Double
    public var smallestAngle: Double
    /// Furthest a triangle's middle strays from the true surface.
    public var largestStray: Double
    public var volume: Double

    public init(positions: [Vec3], triangles: [(Int, Int, Int)], field: ModelerField?, sliverAngle: Double = 10) {
        self.triangles = triangles.count
        self.sliverAngle = sliverAngle
        var edgeCount: [Int64: Int] = [:]
        var smallest = 180.0
        var slivers = 0
        var stray = 0.0
        var volume = 0.0
        for (a, b, c) in triangles {
            for (p, q) in [(a, b), (b, c), (c, a)] {
                let key = Int64(min(p, q)) << 32 | Int64(max(p, q))
                edgeCount[key, default: 0] += 1
            }
            let pa = positions[a], pb = positions[b], pc = positions[c]
            func angle(_ o: Vec3, _ x: Vec3, _ y: Vec3) -> Double {
                let u = (x - o).normalized, v = (y - o).normalized
                return acos(max(-1, min(1, u.dot(v)))) * 180 / .pi
            }
            let m = min(angle(pa, pb, pc), angle(pb, pc, pa), angle(pc, pa, pb))
            smallest = min(smallest, m)
            if m < sliverAngle { slivers += 1 }
            if let f = field { stray = max(stray, abs(f.distance((pa + pb + pc) / 3))) }
            volume += pa.dot(pb.cross(pc)) / 6
        }
        self.openOrTangledEdges = edgeCount.values.filter { $0 != 2 }.count
        self.slivers = slivers
        self.smallestAngle = smallest
        self.largestStray = stray
        self.volume = volume
    }
}
