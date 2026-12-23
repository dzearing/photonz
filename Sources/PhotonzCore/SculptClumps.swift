import Foundation

// MARK: - A big sculpt in clumps of near neighbours
//
// Two things ask a sculpt of millions of triangles for a small part of it,
// many times a second: the pointer, where its ray meets the surface, and the
// view, which triangles can be seen. Both read clumps: a hundred or so
// triangles that lie together, with a box round them and which ways they
// face. What a clump's box and facing rule out, none of its triangles is read
// for.
//
// The clumps of a mesh are the same whoever makes them, so the sculpt held
// open to be brushed and the one drawn begin with the same ones. A brush moves
// points and makes triangles as it goes: each new one joins a clump of those
// made close by, and the clumps touched are read again. Both are said in the
// change that is handed out (`SculptChange`).

public struct SculptClumps: Sendable {
    /// How many triangles stand in a clump.
    public static let size = 128

    /// Round a clump's triangles, and which ways they face.
    public struct Bounds: Sendable, Equatable {
        public var low = SIMD3<Float>(repeating: .infinity)
        public var high = SIMD3<Float>(repeating: -.infinity)
        /// Every triangle faces within an angle of this; `spread` is that
        /// angle's sine, 2 when they face too many ways to say.
        public var axis = SIMD3<Float>.zero
        public var spread: Float = 2

        public init() {}
        public var isEmpty: Bool { low.x > high.x }
    }

    /// The number of the triangle at each place, near ones side by side:
    /// `size` places to a clump, `none` where nothing stands yet.
    public private(set) var order: [UInt32]
    /// Where each triangle stands in `order`.
    private var place: [UInt32]
    public private(set) var bounds: [Bounds]
    /// The next place for a triangle made in a patch of space, by patch.
    private var next: [UInt64: Int] = [:]

    static let none = UInt32.max

    public init(_ mesh: SculptMesh) { self.init(triangles: mesh.triangles, positions: mesh.positions) }

    init(triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>]) {
        var order = Self.nearTogether(triangles, positions)
        let clumps = (order.count + Self.size - 1) / Self.size
        var place = [UInt32](repeating: 0, count: triangles.count)
        for (k, t) in order.enumerated() { place[Int(t)] = UInt32(k) }
        order += repeatElement(Self.none, count: clumps * Self.size - order.count)
        (self.order, self.place) = (order, place)
        bounds = triangles.withUnsafeBufferPointer { triangles in
            positions.withUnsafeBufferPointer { positions in
                order.withUnsafeBufferPointer { order in
                    sculptMap(clumps, least: 64) { c in
                        Self.round(Self.places(c), positions) { order[$0] == Self.none ? .zero : triangles[Int(order[$0])] }
                    }
                }
            }
        }
    }

    // MARK: Which clump

    /// How many places there are, empty ones included.
    public var placeCount: Int { bounds.count * Self.size }

    /// Where triangle `t` stands among them all.
    @inline(__always)
    func place(of t: Int) -> Int { Int(place[t]) }

    /// The places clump `c` has.
    @inline(__always)
    public static func places(_ c: Int) -> Range<Int> { (c * size)..<((c + 1) * size) }

    // MARK: Following a brush

    /// The clumps a change touched, as they are now. What stands in them is
    /// then the business of whoever draws the change.
    public mutating func take(_ change: SculptChange) {
        let clumps = change.placeCount / Self.size
        if clumps > bounds.count { bounds += repeatElement(Bounds(), count: clumps - bounds.count) }
        for c in change.clumps where c.index < bounds.count { bounds[c.index] = c.bounds }
    }

    /// Gives the triangles made since a place each, beside those made close by.
    private mutating func seat(_ edit: SculptEditMesh) {
        let from = place.count
        guard edit.triangles.count > from else { return }
        let patches = edit.reading { r in
            sculptMap(r.triangles.count - from, least: 1_024) { i in Self.patch(r.triangles[from + i], r.positions) }
        }
        place.reserveCapacity(edit.triangles.count)
        for (i, patch) in patches.enumerated() {
            var at = next[patch] ?? 0
            // The last clump of the patch is full, or it has none.
            if at % Self.size == 0 {
                at = placeCount
                bounds.append(Bounds())
                order += repeatElement(Self.none, count: Self.size)
            }
            order[at] = UInt32(from + i)
            place.append(UInt32(at))
            next[patch] = at + 1
        }
    }

    /// The patch of space a triangle lies in: 8 to 16 of its own edges across,
    /// so that one of skin and one of a broad flat are never in a clump.
    private static func patch(_ t: SIMD3<UInt32>, _ positions: UnsafeBufferPointer<SIMD3<Float>>) -> UInt64 {
        let a = positions[Int(t.x)], b = positions[Int(t.y)], c = positions[Int(t.z)]
        let edge = max(sculptLength(b - a), sculptLength(c - b), sculptLength(a - c), 1e-9)
        guard edge.isFinite else { return 0 }
        let scale = Int(edge.exponent) + 4, across = Float(sign: .plus, exponent: scale, significand: 1)
        let at = (a / across).rounded(.down)
        func cell(_ v: Float) -> UInt64 { UInt64(truncatingIfNeeded: Int32(max(-1e6, min(1e6, v)))) & 0x3FFFF }
        return UInt64(truncatingIfNeeded: scale & 0xFF) << 54 | cell(at.x) << 36 | cell(at.y) << 18 | cell(at.z)
    }

    /// Reads the clumps `log` touched again, and says which they are.
    mutating func follow(_ edit: SculptEditMesh, _ log: SculptChangeLog, _ seen: SculptMarks) -> [Int] {
        seat(edit)
        seen.start(bounds.count)
        var touched: [Int] = []
        for t in log.triangles {
            let c = Int(place[t]) / Self.size
            if seen.mark(c) { touched.append(c) }
        }
        edit.reading { r in
            for p in log.points where !edit.deadPoint[p] {
                for k in r.range(p) {
                    let c = Int(place[Int(r.list[k])]) / Self.size
                    if seen.mark(c) { touched.append(c) }
                }
            }
        }
        let read = edit.reading { r in
            edit.deadTriangle.withUnsafeBufferPointer { dead in
                sculptMap(touched.count, least: 16) { i in
                    Self.round(Self.places(touched[i]), r.positions) { k in
                        let t = order[k]
                        return t == Self.none || dead[Int(t)] ? .zero : r.triangles[Int(t)]
                    }
                }
            }
        }
        for (i, c) in touched.enumerated() { bounds[c] = read[i] }
        return touched
    }

    @inline(__always)
    private static func round(_ places: Range<Int>, _ positions: UnsafeBufferPointer<SIMD3<Float>>,
                              _ triangle: (Int) -> SIMD3<UInt32>) -> Bounds {
        var out = Bounds(), sum = SIMD3<Float>.zero
        func facing(_ k: Int) -> SIMD3<Float>? {
            let t = triangle(k)
            guard t.x != t.y else { return nil }
            let a = positions[Int(t.x)], b = positions[Int(t.y)], c = positions[Int(t.z)]
            out.low = pointwiseMin(out.low, pointwiseMin(a, pointwiseMin(b, c)))
            out.high = pointwiseMax(out.high, pointwiseMax(a, pointwiseMax(b, c)))
            let n = sculptCross(b - a, c - a), l = sculptLength(n)
            return l > 0 ? n / l : nil
        }
        for k in places { if let n = facing(k) { sum += n } }
        let l = sculptLength(sum)
        guard l > 1e-6 else { return out }
        out.axis = sum / l
        var least: Float = 1
        for k in places { if let n = facing(k) { least = min(least, sculptDot(n, out.axis)) } }
        // A hair over, for what a sum of `Float`s may be out by.
        if least > 0.01 { out.spread = min(1, (1 - least * least).squareRoot() + 0.002) }
        return out
    }

    // MARK: A ray

    /// As `SculptRayCast.first`: the nearest triangle `ray` meets from
    /// outside, the one of the lowest number where two are as near.
    func first(_ ray: ModelerRay, triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>], dead: [Bool]) -> (t: Float, triangle: Int)? {
        triangles.withUnsafeBufferPointer { triangles in
            positions.withUnsafeBufferPointer { positions in
                nearest(ray) { k, cast in
                    guard order[k] != Self.none else { return (nil, -1) }
                    let i = Int(order[k])
                    return dead[i] ? (nil, i) : (cast.meets(triangles[i], positions), i)
                }
            }
        }
    }

    /// The nearest place `ray` meets the surface from outside, asked of
    /// whoever has the triangles where they stand: `corners` gives those of
    /// the one at a place, and `normal` which way the surface faces there.
    public func hit(_ ray: ModelerRay, corners: (Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>),
                    normal: (Int) -> SIMD3<Float>) -> SculptHit? {
        let first = nearest(ray) { k, cast in
            let (a, b, c) = corners(k)
            return (cast.meets(a, b, c), k)
        }
        return first.map { SculptRayCast.hit(ray, $0.t, normal($0.triangle)) }
    }

    @inline(__always)
    private func nearest(_ ray: ModelerRay, _ meets: (Int, SculptRayCast.Ray) -> (Float?, Int)) -> (t: Float, triangle: Int)? {
        let cast = SculptRayCast.Ray(ray), slack = SculptRayCast.slack(cast)
        // The boxes it goes through, nearest first.
        var through: [(from: Float, clump: Int)] = []
        bounds.withUnsafeBufferPointer { bounds in
            for c in bounds.indices {
                let one = (bounds[c].low - slack - cast.o) * cast.over, two = (bounds[c].high + slack - cast.o) * cast.over
                let near = pointwiseMin(one, two), far = pointwiseMax(one, two)
                let from = max(near.x, near.y, near.z), to = min(far.x, far.y, far.z)
                if from <= to, to >= 0 { through.append((from, c)) }
            }
        }
        through.sort { $0.from < $1.from }
        var near = Float.infinity, which = -1
        for (from, c) in through {
            // Nothing in a box further off can be nearer.
            if from > near { break }
            for k in Self.places(c) {
                let (at, i) = meets(k, cast)
                if let at, at < near || (at == near && i < which) { (near, which) = (at, i) }
            }
        }
        return which >= 0 ? (near, which) : nil
    }

    /// Whether `p` is inside the surface: a line from it comes out through
    /// it more often than it goes in. `corners` are of the triangle standing
    /// at a place, nil for none. Three lines vote, as one may graze an edge.
    public func holds(_ p: SIMD3<Float>, corners: (Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)?) -> Bool {
        var votes = 0
        for way in [SIMD3<Float>(0.5373, 0.7019, 0.4676), SIMD3(-0.7411, 0.3127, 0.5942), SIMD3(0.2719, -0.4483, -0.8515)] {
            let over = 1 / way
            var out = 0
            for c in bounds.indices where !bounds[c].isEmpty {
                let one = (bounds[c].low - p) * over, two = (bounds[c].high - p) * over
                let near = pointwiseMin(one, two), far = pointwiseMax(one, two)
                let to = min(far.x, far.y, far.z)
                guard max(near.x, near.y, near.z) <= to * 1.0001, to >= 0 else { continue }
                for k in Self.places(c) {
                    guard let (a, b, c) = corners(k) else { continue }
                    let u = b - a, v = c - a, h = sculptCross(way, v), det = sculptDot(u, h)
                    guard det != 0 else { continue }
                    let s = p - a, x = sculptDot(s, h) / det, q = sculptCross(s, u), y = sculptDot(way, q) / det
                    // A negative `det` is met from behind: it goes out there.
                    if x >= 0, y >= 0, x + y <= 1, sculptDot(v, q) / det > 0 { out += det < 0 ? 1 : -1 }
                }
            }
            if out > 0 { votes += 1 }
        }
        return votes > 1
    }

    // MARK: Standing them together

    /// Triangle numbers so that near ones stand near each other: by the cell
    /// of a fine grid each lies in, along a curve that never jumps far.
    private static func nearTogether(_ triangles: [SIMD3<UInt32>], _ positions: [SIMD3<Float>]) -> [UInt32] {
        guard !triangles.isEmpty else { return [] }
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for p in positions { (lo, hi) = (pointwiseMin(lo, p), pointwiseMax(hi, p)) }
        let e = hi - lo, scale = 1_023 / max(e.x, e.y, e.z, 1e-20)
        func spread(_ v: UInt32) -> UInt32 {
            var x = v & 1_023
            x = (x | x << 16) & 0x030000FF
            x = (x | x << 8) & 0x0300F00F
            x = (x | x << 4) & 0x030C30C3
            return (x | x << 2) & 0x09249249
        }
        var from = triangles.withUnsafeBufferPointer { triangles in
            positions.withUnsafeBufferPointer { positions in
                sculptMap(triangles.count, least: 8_192) { i -> (key: UInt32, at: UInt32) in
                    let t = triangles[i], c = (positions[Int(t.x)] + positions[Int(t.y)] + positions[Int(t.z)]) / 3
                    let g = (c - lo) * scale
                    func cell(_ v: Float) -> UInt32 { v > 0 ? UInt32(min(v, 1_023)) : 0 }
                    return (spread(cell(g.x)) | spread(cell(g.y)) << 1 | spread(cell(g.z)) << 2, UInt32(i))
                }
            }
        }
        var to = from
        for shift in [0, 10, 20] as [UInt32] {
            var at = [Int](repeating: 0, count: 1_025)
            for v in from { at[Int((v.key >> shift) & 1_023) + 1] += 1 }
            for k in 0..<1_024 { at[k + 1] += at[k] }
            for v in from {
                let k = Int((v.key >> shift) & 1_023)
                to[at[k]] = v
                at[k] += 1
            }
            swap(&from, &to)
        }
        return from.map(\.at)
    }
}
