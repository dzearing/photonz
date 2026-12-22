import Foundation

// MARK: - A sculpted surface
//
// A sculpt is a plain closed mesh of triangles: points and the triangles
// that join them, nothing else. It is what a skeleton's skin is made into
// and what brushes push and pull (later slices). Unlike the rest of a body
// it can hold hundreds of thousands of triangles, so two things about it are
// deliberate:
//
// * It is kept as packed bytes, not numbers: 12 bytes a point and 12 a
//   triangle, written as base64 inside the body's JSON. A 500k triangle
//   sculpt is about 12 MB of base64 rather than 50 MB of decimal numbers.
// * Its hash reads its counts and a fixed sample of its points, never all of
//   them: a body is hashed on every edit, and equality (which stays exact)
//   is what decides whether two are the same.

public struct SculptMesh: Sendable {
    /// Every point, in metres.
    public var positions: [SIMD3<Float>]
    /// Every triangle, its corners walked anticlockwise seen from outside.
    public var triangles: [SIMD3<UInt32>]
    /// How masked each point is, 0 to 255 (`SculptMask.swift`): strokes leave
    /// what is masked alone. Nil is no mask at all.
    public var mask: [UInt8]?

    public init(positions: [SIMD3<Float>] = [], triangles: [SIMD3<UInt32>] = [], mask: [UInt8]? = nil) {
        self.positions = positions
        self.triangles = triangles
        self.mask = mask
    }

    /// How a mesh measures up: whether it is closed and sound, how even
    /// its triangles are, what it holds.
    public struct Quality: Hashable, Sendable {
        /// Edges with a triangle on one side only.
        public var openEdges: Int
        /// Edges walked by more than two triangles, or twice the same way.
        public var tangledEdges: Int
        /// The smallest corner angle of any triangle, in degrees.
        public var smallestAngle: Double
        public var shortestEdge: Double
        public var longestEdge: Double
        /// The middle edge length.
        public var typicalEdge: Double
        /// Cubic metres inside it (negative when it is inside out).
        public var volume: Double
        /// How many separate pieces it is in.
        public var pieces: Int

        public var closed: Bool { openEdges == 0 && tangledEdges == 0 }
    }

    /// Measures the mesh. Linear in its size; run it once per change.
    public var quality: Quality {
        var uses: [UInt64: Int32] = [:]
        uses.reserveCapacity(triangles.count * 3 / 2)
        var smallest = Double.pi
        var lengths: [Float] = []
        lengths.reserveCapacity(triangles.count * 3 / 2)
        var volume = 0.0
        for t in triangles {
            let ids = [t.x, t.y, t.z]
            for k in 0..<3 {
                let a = ids[k], b = ids[(k + 1) % 3]
                let key = a < b ? (UInt64(a) << 32 | UInt64(b)) : (UInt64(b) << 32 | UInt64(a))
                // Forward walks count +1, backward walks +1000: a sound edge
                // reads 1001 exactly.
                let add: Int32 = a < b ? 1 : 1000
                if let was = uses[key] {
                    uses[key] = was + add
                } else {
                    uses[key] = add
                    lengths.append(sculptLength(positions[Int(b)] - positions[Int(a)]))
                }
            }
            let p0 = positions[Int(t.x)], p1 = positions[Int(t.y)], p2 = positions[Int(t.z)]
            smallest = min(smallest, sculptAngle(p1 - p0, p2 - p0), sculptAngle(p0 - p1, p2 - p1), sculptAngle(p0 - p2, p1 - p2))
            volume += Double(sculptDot(p0, sculptCross(p1, p2))) / 6
        }
        var open = 0, tangled = 0
        for (_, n) in uses where n != 1001 {
            if n == 1 || n == 1000 { open += 1 } else { tangled += 1 }
        }
        lengths.sort()
        return Quality(openEdges: open, tangledEdges: tangled, smallestAngle: smallest * 180 / .pi,
                       shortestEdge: Double(lengths.first ?? 0), longestEdge: Double(lengths.last ?? 0),
                       typicalEdge: Double(lengths.isEmpty ? 0 : lengths[lengths.count / 2]),
                       volume: volume, pieces: pieces)
    }

    /// How many separate pieces the triangles make.
    public var pieces: Int {
        var parent = Array(0..<positions.count)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        var used = [Bool](repeating: false, count: positions.count)
        for t in triangles {
            let a = root(Int(t.x)), b = root(Int(t.y)), c = root(Int(t.z))
            parent[b] = a
            parent[root(c)] = a
            used[Int(t.x)] = true
            used[Int(t.y)] = true
            used[Int(t.z)] = true
        }
        var roots = Set<Int>()
        for i in positions.indices where used[i] { roots.insert(root(i)) }
        return roots.count
    }

    /// A normal at every point: the triangles round it, weighted by their area.
    public var normals: [SIMD3<Float>] {
        var out = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for t in triangles {
            let p0 = positions[Int(t.x)], p1 = positions[Int(t.y)], p2 = positions[Int(t.z)]
            let n = sculptCross(p1 - p0, p2 - p0)
            out[Int(t.x)] += n
            out[Int(t.y)] += n
            out[Int(t.z)] += n
        }
        return out.map { n in
            let l = sculptLength(n)
            return l > 0 ? n / l : SIMD3(0, 1, 0)
        }
    }

    /// Which points stand on a hard edge (`SculptHardEdge`), such as the rim
    /// of a cut.
    public var hardPoints: [Bool] {
        var out = [Bool](repeating: false, count: positions.count)
        for (p, sides) in sides(normals) where sides.count > 1 { out[p] = true }
        return out
    }

    /// The triangles round each point that may stand on a hard edge, in the
    /// sides the edge parts them into (one where it parts nothing), and each
    /// side's own normal.
    func sides(_ normals: [SIMD3<Float>]) -> [Int: [SculptHardEdge.Side]] {
        var maybe = [Bool](repeating: false, count: positions.count), any = false
        for t in triangles {
            let p0 = positions[Int(t.x)], n = sculptCross(positions[Int(t.y)] - p0, positions[Int(t.z)] - p0)
            let l = sculptLength(n) * SculptHardEdge.near
            for v in [t.x, t.y, t.z] where sculptDot(n, normals[Int(v)]) < l {
                maybe[Int(v)] = true
                any = true
            }
        }
        guard any else { return [:] }
        var round: [Int: [Int]] = [:]
        for (i, t) in triangles.enumerated() {
            for v in [t.x, t.y, t.z] where maybe[Int(v)] { round[Int(v), default: []].append(i) }
        }
        return Dictionary(uniqueKeysWithValues: round.map { p, around in
            (p, SculptHardEdge.sides(of: UInt32(p), around: around, triangles: triangles, positions: positions))
        })
    }

    /// The smallest box holding every point; nil for an empty mesh.
    public var bounds: (Vec3, Vec3)? {
        guard var lo = positions.first else { return nil }
        var hi = lo
        for p in positions {
            lo = pointwiseMin(lo, p)
            hi = pointwiseMax(hi, p)
        }
        return (Vec3(Double(lo.x), Double(lo.y), Double(lo.z)), Vec3(Double(hi.x), Double(hi.y), Double(hi.z)))
    }

    /// Every point moved by `motion`.
    public func moved(_ motion: ModelerMotion) -> SculptMesh {
        var out = self
        out.positions = positions.map { p in
            let q = motion.apply(Vec3(Double(p.x), Double(p.y), Double(p.z)))
            return SIMD3(Float(q.x), Float(q.y), Float(q.z))
        }
        // A mirroring scale turns the mesh inside out: walk every triangle
        // the other way.
        if case .scale(_, let f) = motion, f.x * f.y * f.z < 0 {
            out.triangles = triangles.map { SIMD3($0.x, $0.z, $0.y) }
        }
        return out
    }
}

// MARK: Equality, hashing and the packed bytes

extension SculptMesh: Equatable, Hashable {
    public static func == (a: SculptMesh, b: SculptMesh) -> Bool {
        a.positions == b.positions && a.triangles == b.triangles && a.mask == b.mask
    }

    /// Counts and a fixed sample of 32 points and triangles: equal meshes
    /// hash alike, and hashing never reads a big one whole.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(positions.count)
        hasher.combine(triangles.count)
        let n = positions.count, m = triangles.count
        for k in 0..<min(32, n) { hasher.combine(positions[k * n / min(32, n)]) }
        for k in 0..<min(32, m) { hasher.combine(triangles[k * m / min(32, m)]) }
        hasher.combine(mask != nil)
    }
}

extension SculptMesh: Codable {
    enum CodingKeys: String, CodingKey { case points, triangles, mask }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var points = [Float]()
        points.reserveCapacity(positions.count * 3)
        for p in positions { points += [p.x, p.y, p.z] }
        var tris = [UInt32]()
        tris.reserveCapacity(triangles.count * 3)
        for t in triangles { tris += [t.x, t.y, t.z] }
        try c.encode(points.withUnsafeBytes { Data($0) }.base64EncodedString(), forKey: .points)
        try c.encode(tris.withUnsafeBytes { Data($0) }.base64EncodedString(), forKey: .triangles)
        if let mask { try c.encode(Data(mask).base64EncodedString(), forKey: .mask) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let p = Data(base64Encoded: try c.decode(String.self, forKey: .points)),
              let t = Data(base64Encoded: try c.decode(String.self, forKey: .triangles)),
              p.count % 12 == 0, t.count % 12 == 0 else {
            throw DecodingError.dataCorruptedError(forKey: .points, in: c, debugDescription: "a sculpt's bytes are not packed points and triangles")
        }
        let floats: [Float] = p.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let ints: [UInt32] = t.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        positions = stride(from: 0, to: floats.count, by: 3).map { SIMD3(floats[$0], floats[$0 + 1], floats[$0 + 2]) }
        triangles = stride(from: 0, to: ints.count, by: 3).map { SIMD3(ints[$0], ints[$0 + 1], ints[$0 + 2]) }
        let n = UInt32(positions.count)
        guard triangles.allSatisfy({ $0.x < n && $0.y < n && $0.z < n }) else {
            throw DecodingError.dataCorruptedError(forKey: .triangles, in: c, debugDescription: "a sculpt's triangle names a point it does not have")
        }
        mask = try c.decodeIfPresent(String.self, forKey: .mask).flatMap { Data(base64Encoded: $0) }.map { [UInt8]($0) }
        // A mask that does not fit its points is dropped, not trusted.
        if mask?.count != positions.count { mask = nil }
    }
}

// MARK: Small vector helpers (Float), kept here so the core needs no simd import

@inline(__always) func sculptDot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
@inline(__always) func sculptCross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inline(__always) func sculptLength(_ a: SIMD3<Float>) -> Float { sculptDot(a, a).squareRoot() }
/// The angle between two runs, in radians.
@inline(__always) func sculptAngle(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
    let la = sculptLength(a), lb = sculptLength(b)
    guard la > 0, lb > 0 else { return 0 }
    return Double(acos(max(-1, min(1, sculptDot(a, b) / (la * lb)))))
}

/// Where a surface turns too sharply to be shaded as if it were round: the rim
/// of a cut, the edge of a shell. A point is hard when edges that sharp part
/// the triangles round it into two sides or more; a sharp edge that ends at the
/// point parts nothing, so a fold fades out smoothly.
enum SculptHardEdge {
    /// Two triangles turned this far from each other meet in a hard edge:
    /// the cosine of 50 degrees.
    static let turn: Float = 0.6428
    /// A point with a hard edge has a triangle turned at least half of that
    /// from its normal; a little less is asked, so none is missed.
    static let near: Float = 0.94

    struct Side {
        var triangles: [Int]
        var normal: SIMD3<Float>
    }

    static func sides(of p: UInt32, around: [Int], triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>]) -> [Side] {
        let facing = around.map { t -> SIMD3<Float> in
            let c = triangles[t], a = positions[Int(c.x)]
            return sculptCross(positions[Int(c.y)] - a, positions[Int(c.z)] - a)
        }
        // The corner after `p` and the one before it, going round.
        let ends = around.map { t -> (next: UInt32, last: UInt32) in
            let c = triangles[t]
            return c.x == p ? (c.y, c.z) : c.y == p ? (c.z, c.x) : (c.x, c.y)
        }
        var side = Array(around.indices)
        for i in around.indices {
            for j in around.indices where ends[j].next == ends[i].last {
                guard sculptDot(facing[i], facing[j]) >= turn * sculptLength(facing[i]) * sculptLength(facing[j]) else { continue }
                let a = side[i], b = side[j]
                if a != b { for k in side.indices where side[k] == b { side[k] = a } }
            }
        }
        var out: [Side] = [], place: [Int: Int] = [:]
        for i in around.indices {
            if let k = place[side[i]] {
                out[k].triangles.append(around[i])
                out[k].normal += facing[i]
            } else {
                place[side[i]] = out.count
                out.append(Side(triangles: [around[i]], normal: facing[i]))
            }
        }
        for k in out.indices {
            let l = sculptLength(out[k].normal)
            out[k].normal = l > 0 ? out[k].normal / l : SIMD3(0, 1, 0)
        }
        return out
    }
}
