import CoreGraphics
import Foundation

// MARK: - Which of a big sculpt's triangles there are to draw
//
// Most of a sculpt of millions of triangles does not show: it is past the
// edge of the view, or on the side that faces away, and far off its triangles
// are smaller than a pixel. The view draws the clumps that can be seen
// (`SculptClumps`) and leaves the rest out, and where triangles are finer
// than the screen can show it draws fewer (`SculptLevels`).
//
// What is left out is only what cannot be seen, so the picture is the same
// one, moving or still, and nothing pops when the view stops.

/// Where a viewport looks from, as the clumps are asked about it.
public struct SculptEye: Hashable, Sendable {
    /// Where it stands.
    public internal(set) var at: SIMD3<Float>
    var forward: SIMD3<Float>
    var right: SIMD3<Float>
    var up: SIMD3<Float>
    /// Half the view across and up: a metre ahead, or anywhere in parallel.
    var half: SIMD2<Float>
    var parallel: Bool
    /// How big a pixel is, metres, a metre ahead or anywhere in parallel.
    var pixel: Float

    /// `size` is the view's in points, `scale` pixels to a point.
    public init(_ camera: ModelerCamera, size: CGSize, scale: Double) {
        func f(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        (at, forward, right, up) = (f(camera.eye), f(camera.forward), f(camera.right), f(camera.up))
        parallel = camera.parallel
        let w = max(Double(size.width), 1), h = max(Double(size.height), 1)
        let tall = camera.parallel ? camera.halfHeightAtTarget : tan(camera.fieldOfView * .pi / 360)
        half = SIMD2(Float(tall * w / h), Float(tall))
        pixel = Float(2 * tall / (h * max(scale, 0.1)))
    }

    /// Nearer than this a viewport draws nothing (its camera's `zNear`).
    static let near: Float = 0.01
}

/// The clumps to draw, and how finely.
public struct SculptSight: Sendable, Equatable {
    public var clumps: [Int32] = []
    /// For every clump which level it is drawn at, 0 all of it; empty when
    /// everything is.
    public var levels: [UInt8] = []
    /// The most triangles that can be.
    public var triangles = 0

    /// Whether drawing this shows everything `other` does, as finely, and
    /// little it does not: a view that turns a little goes on with what it
    /// has.
    public func isEnough(for other: SculptSight) -> Bool {
        guard triangles <= other.triangles + other.triangles / 4 + 20_000 else { return false }
        if !levels.isEmpty {
            guard levels.count == other.levels.count, zip(levels, other.levels).allSatisfy({ $0 <= $1 }) else { return false }
        } else if !other.levels.isEmpty, triangles > 100_000 {
            // Much finer than it need be: what is far off is drawn with less.
            return false
        }
        // Both are in order.
        var i = 0
        for c in other.clumps {
            while i < clumps.count, clumps[i] < c { i += 1 }
            guard i < clumps.count, clumps[i] == c else { return false }
        }
        return true
    }
}

extension SculptClumps {
    /// What any of `eyes` can see, all of it with none. `seesBacks` when the far side shows: lines
    /// or glass, or a surface with a hole in it. `loose` is how far from
    /// where it lies a triangle may be drawn, metres. `roomy` takes in what
    /// comes into sight as an eye moves on a little.
    public func sight(from eyes: [SculptEye], seesBacks: Bool, loose: Float, levels: SculptLevels?, roomy: Bool = false) -> SculptSight {
        let widely: Float = roomy ? 1.12 : 1.01, turning: Float = roomy ? 0.08 : 0, finely: Float = roomy ? 0.8 : 1
        var out = SculptSight()
        out.clumps.reserveCapacity(bounds.count)
        let finest = levels?.reach.first ?? .infinity
        var level = [UInt8](repeating: UInt8(levels?.reach.count ?? 0), count: levels == nil ? 0 : bounds.count)
        var isReduced = false
        let backs = seesBacks || eyes.contains { isCut(by: $0, loose: loose) }
        for c in bounds.indices {
            let b = bounds[c]
            guard !b.isEmpty else {
                // Nothing of it is left, but points it had may be: sewn to
                // the foot of a horn, they are drawn where they stand.
                if !level.isEmpty { level[c] = 0 }
                continue
            }
            let mid = (b.low + b.high) * 0.5, half = (b.high - b.low) * 0.5 + loose, r = sculptLength(half)
            var isSeen = eyes.isEmpty, pixel = Float.infinity
            for eye in eyes {
                let v = mid - eye.at, z = sculptDot(v, eye.forward), deep = Self.reach(half, eye.forward)
                // How big a pixel is where the clump comes nearest, for every
                // clump: one not seen shares points with one that is.
                pixel = min(pixel, eye.parallel ? eye.pixel : eye.pixel * max(z - deep, SculptEye.near))
                if isSeen { continue }
                guard z + deep > 0 else { continue }
                // A hair wider than the view, for what sits on its edge.
                let wide = eye.half * widely
                if eye.parallel {
                    guard abs(sculptDot(v, eye.right)) <= wide.x + Self.reach(half, eye.right),
                          abs(sculptDot(v, eye.up)) <= wide.y + Self.reach(half, eye.up) else { continue }
                } else {
                    let r1 = eye.right - eye.forward * wide.x, r2 = eye.right + eye.forward * wide.x
                    let u1 = eye.up - eye.forward * wide.y, u2 = eye.up + eye.forward * wide.y
                    guard sculptDot(v, r1) <= Self.reach(half, r1), -sculptDot(v, r2) <= Self.reach(half, r2),
                          sculptDot(v, u1) <= Self.reach(half, u1), -sculptDot(v, u2) <= Self.reach(half, u2) else { continue }
                }
                // Facing away from the eye, every triangle of it.
                if !backs, b.spread <= 1 {
                    let away = eye.parallel ? sculptDot(eye.forward, b.axis) - b.spread - turning
                        : sculptDot(v, b.axis) - (b.spread + turning) * sculptLength(v) - r * (1 + b.spread)
                    if away > 0 { continue }
                }
                isSeen = true
            }
            pixel *= finely
            if let levels, !eyes.isEmpty, pixel * SculptLevels.shows >= finest {
                level[c] = levels.level(c, pixel: pixel)
                if level[c] > 0 { isReduced = true }
            } else if !level.isEmpty { level[c] = 0 }
            if isSeen {
                out.clumps.append(Int32(c))
                out.triangles += Self.size
            }
        }
        if isReduced { out.levels = level }
        return out
    }

    /// How far a box of half size `half` reaches along `way`.
    @inline(__always)
    private static func reach(_ half: SIMD3<Float>, _ way: SIMD3<Float>) -> Float {
        half.x * abs(way.x) + half.y * abs(way.y) + half.z * abs(way.z)
    }

    /// Whether the plane nothing is drawn nearer than goes through a clump in
    /// view: the inside shows there.
    private func isCut(by eye: SculptEye, loose: Float) -> Bool {
        bounds.contains { b in
            guard !b.isEmpty else { return false }
            let v = (b.low + b.high) * 0.5 - eye.at, half = (b.high - b.low) * 0.5 + loose
            let z = sculptDot(v, eye.forward), deep = Self.reach(half, eye.forward)
            guard z - deep < SculptEye.near * 1.1, z + deep > 0 else { return false }
            let wide = eye.half * (eye.parallel ? 1.01 : 1.01 * SculptEye.near * 1.1)
            return abs(sculptDot(v, eye.right)) <= wide.x + Self.reach(half, eye.right)
                && abs(sculptDot(v, eye.up)) <= wide.y + Self.reach(half, eye.up)
        }
    }

    /// Writes clump `c` alone, whole, where `write` put it: `at` triangles in.
    public func write(_ c: Int, corners: UnsafePointer<UInt32>, to out: UnsafeMutablePointer<UInt32>, at: Int) {
        let all = Self.places(c)
        (out + 3 * at).update(from: corners + 3 * all.lowerBound, count: 3 * all.count)
    }

    /// Writes the corners of what `sight` draws to `out`, which has room for
    /// `sight.triangles`, and says how many triangles that is. `corners` holds
    /// every triangle's where it stands (`place(of:)`).
    public func write(_ sight: SculptSight, levels: SculptLevels?, corners: UnsafePointer<UInt32>,
                      to out: UnsafeMutablePointer<UInt32>) -> Int {
        let clumps = sight.clumps
        guard !clumps.isEmpty else { return 0 }
        let pieces = 32, each = (clumps.count + pieces - 1) / pieces
        // Where each piece starts writing.
        var starts = [Int](repeating: 0, count: pieces + 1)
        for k in 0..<pieces {
            starts[k + 1] = min(clumps.count, (k + 1) * each) * Self.size
        }
        let reduced = sight.levels.isEmpty ? nil : levels
        let from = starts
        let made = sculptMap(pieces, least: 1) { k -> Int in
            var at = out + 3 * from[k]
            let first = at
            for i in min(clumps.count, k * each)..<min(clumps.count, (k + 1) * each) {
                let all = Self.places(Int(clumps[i]))
                if let reduced {
                    reduced.write(corners + 3 * all.lowerBound, all.count, sight.levels, &at)
                } else {
                    at.update(from: corners + 3 * all.lowerBound, count: 3 * all.count)
                    at += 3 * all.count
                }
            }
            return (at - first) / 3
        }
        guard reduced != nil else { return from[pieces] }
        // The pieces closed up.
        var end = made[0]
        for k in 1..<pieces where made[k] > 0 {
            if end != from[k] { (out + 3 * end).update(from: out + 3 * from[k], count: 3 * made[k]) }
            end += made[k]
        }
        return end
    }
}

/// Coarser drawings of a sculpt, for where its triangles are smaller than the
/// screen can show.
///
/// Each point of a clump stands in for those near it: at every level each
/// point has one that stands for it, no further off than the level's reach. A
/// triangle is drawn with the points standing for its corners, and not at all
/// when two of them are the same. A point is drawn at its own clump's level
/// whichever triangle it is a corner of, so clumps drawn at different levels
/// meet without a crack.
public struct SculptLevels: Sendable {
    /// How far a point may be drawn from where it lies, in pixels.
    static let shows: Float = 0.5

    /// How far from a point the one standing for it may be, level by level.
    public let reach: [Float]
    /// The clump each point belongs to.
    private let owner: [UInt32]
    /// Which point stands for each, a level after another.
    private let stands: [UInt32]
    /// Clumps a brush touched since, drawn whole.
    private var isOld: [Bool]

    public init(_ clumps: SculptClumps, triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>]) {
        let points = positions.count, whole = clumps.bounds.count
        var owner = [UInt32](repeating: .max, count: points)
        // The points each clump has, side by side.
        var own: [UInt32] = [], starts = [0]
        own.reserveCapacity(points)
        var sum: Float = 0
        for c in 0..<whole {
            for k in SculptClumps.places(c) where clumps.order[k] != SculptClumps.none {
                let t = triangles[Int(clumps.order[k])]
                sum += sculptLength(positions[Int(t.x)] - positions[Int(t.y)])
                for i in 0..<3 where owner[Int(t[i])] == .max {
                    owner[Int(t[i])] = UInt32(c)
                    own.append(t[i])
                }
            }
            starts.append(own.count)
        }
        let edge = triangles.isEmpty ? 1 : sum / Float(triangles.count)
        let reach = (0..<6).map { edge * 0.3 * Float(1 << $0) }
        let stands = [UInt32](unsafeUninitializedCapacity: points * reach.count) { out, made in
            nonisolated(unsafe) let to = out
            // A point no triangle has stands for itself.
            for i in 0..<(points * reach.count) { to.initializeElement(at: i, to: UInt32(i % max(points, 1))) }
            sculptSpread(whole, least: 16) { part in
                var kept: [UInt32] = []
                for c in part {
                    for (l, far) in reach.enumerated() {
                        kept.removeAll(keepingCapacity: true)
                        for i in starts[c]..<starts[c + 1] {
                            let p = own[i], at = positions[Int(p)]
                            var best = far * far, by: UInt32?
                            for q in kept {
                                let d = positions[Int(q)] - at, off = sculptDot(d, d)
                                if off <= best { (best, by) = (off, q) }
                            }
                            if let by { to[l * points + Int(p)] = by } else { kept.append(p) }
                        }
                    }
                }
            }
            made = points * reach.count
        }
        (self.reach, self.owner, self.stands) = (reach, owner, stands)
        isOld = [Bool](repeating: false, count: whole)
    }

    /// A brush touched clump `c`: it is drawn whole from now on.
    public mutating func touch(_ c: Int) { if c < isOld.count { isOld[c] = true } }

    /// The level clump `c` is drawn at where a pixel is `pixel` metres.
    @inline(__always)
    func level(_ c: Int, pixel: Float) -> UInt8 {
        guard c < isOld.count, !isOld[c] else { return 0 }
        var level = 0
        while level < reach.count, reach[level] <= pixel * Self.shows { level += 1 }
        return UInt8(level)
    }

    /// `count` triangles from `from` on, with the points standing for theirs.
    @inline(__always)
    fileprivate func write(_ from: UnsafePointer<UInt32>, _ count: Int, _ levels: [UInt8], _ to: inout UnsafeMutablePointer<UInt32>) {
        owner.withUnsafeBufferPointer { owner in
            stands.withUnsafeBufferPointer { stands in
                levels.withUnsafeBufferPointer { levels in
                    func shown(_ p: UInt32) -> UInt32 {
                        guard Int(p) < owner.count, owner[Int(p)] != .max else { return p }
                        let l = Int(levels[Int(owner[Int(p)])])
                        return l == 0 ? p : stands[(l - 1) * owner.count + Int(p)]
                    }
                    for k in 0..<count {
                        let a = shown(from[3 * k]), b = shown(from[3 * k + 1]), c = shown(from[3 * k + 2])
                        if a == b || b == c || a == c { continue }
                        to[0] = a
                        to[1] = b
                        to[2] = c
                        to += 3
                    }
                }
            }
        }
    }
}

extension SculptMesh {
    /// Whether every edge has a triangle on either side, so the inside never
    /// shows. An edge read one way and back comes to nothing.
    public var hasNoHoles: Bool {
        let sums: [UInt64] = triangles.withUnsafeBufferPointer { triangles in
            sculptGather(triangles.count, least: 8_192) { part, out in
                var sum: UInt64 = 0
                for i in part {
                    let t = triangles[i]
                    for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                        var h = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                        h = (h ^ (h >> 33)) &* 0xff51_afd7_ed55_8ccd
                        h = (h ^ (h >> 33)) &* 0xc4ce_b9fe_1a85_ec53
                        h ^= h >> 33
                        sum = a < b ? sum &+ h : sum &- h
                    }
                }
                out.append(sum)
            }
        }
        return sums.reduce(0, &+) == 0
    }
}
