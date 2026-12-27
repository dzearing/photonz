import Foundation

// MARK: - A grab held to the surface it took hold of
//
// A grab remakes its triangles as it goes, and every remaking moves points a
// little off the shape they stand for. Left alone, those little moves were
// carried on with the hand: the lip of a dent crumbled and lumps came up on
// its wall. Where a point belongs is known, though. It lay somewhere on the
// surface as it was picked up, and it has gone its share of the hand's way
// from there. So after each remaking every point is asked where it lay, that
// place is put back on the old surface, and the point goes to where the hand
// has that place now. Nothing is left to add up.

/// The surface under a grab as it was picked up.
struct SculptOldSurface: Sendable {
    private let near: SculptRemesher.NearestTriangle
    /// Each triangle's corners' normals, three to a triangle.
    private let normals: [SIMD3<Float>]

    /// What lies within `radius` of any of `centers`; nil with nothing there.
    init?(_ edit: SculptEditMesh, within radius: Float, of centers: [SIMD3<Float>], reach: Float) {
        var tris: [(Vec3, Vec3, Vec3)] = [], normals: [SIMD3<Float>] = []
        for (t, tri) in edit.triangles.enumerated() where !edit.deadTriangle[t] {
            let a = edit.positions[Int(tri.x)], b = edit.positions[Int(tri.y)], c = edit.positions[Int(tri.z)]
            guard centers.contains(where: { m in
                min(sculptLength(a - m), sculptLength(b - m), sculptLength(c - m)) < radius
            }) else { continue }
            tris.append((SculptMesh.vec(a), SculptMesh.vec(b), SculptMesh.vec(c)))
            for i in 0..<3 {
                let n = edit.normal(at: Int(tri[i])), l = sculptLength(n)
                normals.append(l > 0 ? n / l : .zero)
            }
        }
        guard !tris.isEmpty else { return nil }
        near = SculptRemesher.NearestTriangle(tris: tris, reach: Double(reach))
        self.normals = normals
    }

    /// `body` with the surface laid out plainly: it is asked thousands of
    /// times on every core at once, and counting who holds an array took ten
    /// times as long as the asking.
    func reading<T>(_ body: (Reader) -> T) -> T {
        near.corners.withUnsafeBufferPointer { corners in
            normals.withUnsafeBufferPointer { normals in
                near.start.withUnsafeBufferPointer { start in
                    near.members.withUnsafeBufferPointer { members in
                        body(Reader(corners: corners, normals: normals, start: start, members: members, origin: near.origin, size: near.size,
                                    across: (near.bx, near.by, near.bz)))
                    }
                }
            }
        }
    }

    struct Reader: @unchecked Sendable {
        // Read only, and only while `reading` holds them.
        fileprivate let corners: UnsafeBufferPointer<Vec3>, normals: UnsafeBufferPointer<SIMD3<Float>>
        fileprivate let start: UnsafeBufferPointer<Int32>, members: UnsafeBufferPointer<Int32>
        fileprivate let origin: Vec3, size: Double, across: (x: Int, y: Int, z: Int)

        /// The place on it nearest `p`, on the curve its corners lie on and not
        /// on its flat triangles; nil further off than it was read for.
        func onto(_ p: SIMD3<Float>) -> SIMD3<Float>? {
            let from = SculptMesh.vec(p), d = (from - origin) * (1 / size)
            guard d.x >= 0, d.y >= 0, d.z >= 0 else { return nil }
            let x = Int(d.x), y = Int(d.y), z = Int(d.z)
            guard x < across.x, y < across.y, z < across.z else { return nil }
            let cell = (z * across.y + y) * across.x + x
            var k = -1, at = Vec3.zero, far = Double.infinity
            for m in Int(start[cell])..<Int(start[cell + 1]) {
                let t = 3 * Int(members[m]), q = SculptRemesher.NearestTriangle.closest(from, corners[t], corners[t + 1], corners[t + 2]), l = (q - from).dot(q - from)
                if l < far { (k, at, far) = (t, q, l) }
            }
            guard k >= 0 else { return nil }
            let q = SculptMesh.float(at), a = SculptMesh.float(corners[k]), b = SculptMesh.float(corners[k + 1]), c = SculptMesh.float(corners[k + 2])
            let whole = sculptCross(b - a, c - a), area = sculptDot(whole, whole)
            guard area > 0 else { return q }
            let u = sculptDot(sculptCross(b - q, c - q), whole) / area, v = sculptDot(sculptCross(c - q, a - q), whole) / area
            let na = normals[k], nb = normals[k + 1], nc = normals[k + 2]
            let bow = na * (sculptDot(q - a, na) * u) + nb * (sculptDot(q - b, nb) * v) + nc * (sculptDot(q - c, nc) * (1 - u - v))
            return q - bow * 0.75
        }
    }
}

/// What a grab takes hold of right through a sculpt. Seen from the side a chin
/// is one thing, but each side's own ring lies round clay well off the middle:
/// two rings drew it down into two tusks. One hold round the middle takes all
/// there is between, and less of it the further off the middle it lies: held
/// alike all the way across, the sides of a ball, which end nearer the ring's
/// centre than its middle does, went further and hung below it in an arch.
struct SculptThrough: Sendable {
    let from: SIMD3<Float>, to: SIMD3<Float>
    /// How much of the way off the middle counts as way from the ring's centre.
    private static let off: Float = 0.5

    func distance(_ p: SIMD3<Float>) -> Float {
        let run = to - from, l = sculptDot(run, run), way = p - (from + to) * 0.5
        let along = l > 0 ? run * (sculptDot(way, run) / l) : .zero
        return sculptLength(way - along * (1 - Self.off))
    }

    /// Places along it no further apart than `gap`, so that whatever lies
    /// within `radius` of its middle by `distance` lies within that of one.
    func along(every gap: Float, radius: Float) -> [SIMD3<Float>] {
        let run = to - from, l = sculptLength(run)
        guard l > 0 else { return [from] }
        let middle = (from + to) * 0.5, reach = run * (radius / Self.off / l), n = min(64, max(1, Int((radius / Self.off * 2 / max(gap, 1e-9)).rounded(.up))))
        return (0...n).map { middle + reach * (Float($0) / Float(n) * 2 - 1) }
    }
}

/// Where a grab has every place now, by where it lay.
struct SculptGrabMap: @unchecked Sendable {
    // Read only, and only while whoever made it holds them.
    let centers: UnsafeBufferPointer<SIMD3<Float>>, ways: UnsafeBufferPointer<SIMD3<Float>>, meetings: UnsafeBufferPointer<SculptMeeting>
    /// The pull as it was drawn.
    let pull: SIMD3<Float>
    let radius: Float
    let falloff: SculptFalloff
    let through: SculptThrough?

    /// Whose side `p` is on.
    func side(_ p: SIMD3<Float>) -> Int {
        var best = 0, far = Float.infinity
        for f in 0..<centers.count {
            let d = centers[f] - p, l = sculptDot(d, d)
            if l < far { (best, far) = (f, l) }
        }
        return best
    }

    /// Between two brushes side by side a point takes some of each, more than
    /// either's own: the nearer one's alone would fold where they meet, and
    /// two dents pressed beside a middle would have a torn ridge between them.
    func share(_ p: SIMD3<Float>) -> Float {
        if let through { return falloff.weight(through.distance(p) / radius) }
        var left: Float = 1
        for f in 0..<centers.count { left *= 1 - falloff.weight(sculptLength(p - centers[f]) / radius) }
        return 1 - left
    }

    func goes(_ lay: SIMD3<Float>) -> (at: SIMD3<Float>, share: Float) {
        let share = share(lay)
        guard share > 0 else { return (lay, 0) }
        let way = ways[side(lay)]
        var to = lay + way * share
        for m in 0..<meetings.count {
            let one = meetings[m]
            to -= one.way * (sculptDot(way, one.way) * one.softLag(one.distance(lay), share, lever: one.lever(pull, least: radius * 0.5)))
        }
        return (to, share)
    }

    /// About where what is now at `at` with `share` of the pull lay.
    func before(_ at: SIMD3<Float>, share: Float) -> SIMD3<Float> {
        var out = at - ways[side(at)] * share
        for m in 0..<meetings.count {
            let one = meetings[m], d = one.distance(at)
            out += one.away(at) * (one.before(d, share, pull: pull) - (d - sculptDot(pull, one.way) * share))
        }
        return out
    }

    /// Where what is now at `at` lay, looked for from `start` a step at a time,
    /// and how far off that still is.
    func lay(of at: SIMD3<Float>, from start: SIMD3<Float>, near: Float) -> (SIMD3<Float>, Float) {
        var lay = start, to = goes(lay).at, off = at - to, far = sculptLength(off)
        let h = radius * 0.002
        for _ in 0..<8 where far > near {
            // How it goes there for a little way each way here.
            let x = (goes(lay + SIMD3(h, 0, 0)).at - to) / h, y = (goes(lay + SIMD3(0, h, 0)).at - to) / h, z = (goes(lay + SIMD3(0, 0, h)).at - to) / h
            let yz = sculptCross(y, z), size = sculptDot(x, yz)
            guard abs(size) > 0.02 else { break }
            let next = lay + SIMD3(sculptDot(yz, off), sculptDot(sculptCross(z, x), off), sculptDot(sculptCross(x, y), off)) / size
            let there = goes(next).at, now = sculptLength(at - there)
            guard now < far * 0.98 else { break }
            (lay, to, off, far) = (next, there, at - there, now)
        }
        return (lay, far)
    }
}
