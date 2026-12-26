import Foundation

// MARK: - A skeleton of balls
//
// The quick way to rough out a creature: balls joined in a tree, each grown
// from the one before it. Between a ball and the one it grows from the skin
// runs as a tapered capsule (two spheres and the cone tangent to both), and
// where capsules meet, at an elbow or a hip, the union is blended so the
// skin fills the inside of the bend instead of creasing. A skeleton is
// mirrored across the middle (x = 0) when asked to be: a ball on the
// middle is shared by both sides, the rest are copied.
//
// The skin is meshed from that blended distance (`SculptSkinMesher`), so it
// is always one closed surface of even triangles, however the balls overlap.
// The technique is the one behind Blender's skin modifier and ZBrush's
// adaptive skin, done as a distance field: nothing of theirs is copied.

/// One ball of a skeleton.
public struct SculptBall: Hashable, Codable, Sendable {
    /// Its middle, in metres.
    public var center: Vec3
    public var radius: Double
    /// The ball it grows from, by its place in the list (always earlier);
    /// nil is a root.
    public var parent: Int?
    /// It stands on its side alone, with no copy across the middle: put there
    /// before symmetry was on. Nil for every other.
    public var alone: Bool?

    public init(center: Vec3, radius: Double, parent: Int? = nil) {
        self.center = center
        self.radius = radius
        self.parent = parent
    }
}

/// What a skeleton or a sculpt step is refused for, in a sentence.
public struct SculptError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ words: String) { description = words }
}

public struct SculptSkeleton: Hashable, Codable, Sendable {
    public var balls: [SculptBall]
    /// Copied across the middle: a ball on it is shared.
    public var mirror: Bool
    /// Where the middle is; nil x = 0.
    public var middle: SculptMiddle?

    public init(balls: [SculptBall], mirror: Bool = false, middle: SculptMiddle? = nil) {
        self.balls = balls
        self.mirror = mirror
        self.middle = middle
    }

    /// The middle its two sides meet on.
    public var plane: SculptMiddle { middle ?? .x }

    /// A ball this close to the middle is on it.
    static let middle = 1e-6

    /// The skeleton if it makes sense, or why not.
    public func validated() throws -> SculptSkeleton {
        guard !balls.isEmpty else { throw SculptError("a skeleton needs at least one ball") }
        for (i, b) in balls.enumerated() {
            guard b.radius > 0, b.radius.isFinite else { throw SculptError("ball \(i) needs a radius above 0") }
            guard b.center.x.isFinite, b.center.y.isFinite, b.center.z.isFinite else { throw SculptError("ball \(i) has no place") }
            if let p = b.parent {
                guard p >= 0, p < i else {
                    throw SculptError("ball \(i) grows from ball \(p), which is not a ball before it; from is the number of an earlier ball (0 the first)")
                }
            }
        }
        return self
    }

    /// Every ball with the mirror's copies after the given ones, each copy
    /// grown from the mirror of its parent (or the shared one on the middle).
    public var mirroredBalls: [SculptBall] {
        guard mirror else { return balls }
        var out = balls
        for i in out.indices { out[i].alone = nil }
        var copyOf: [Int: Int] = [:]
        for (i, b) in balls.enumerated() where hasCopy(i) {
            var m = b
            m.center = plane.over(b.center)
            if let p = b.parent { m.parent = copyOf[p] ?? p }
            copyOf[i] = out.count
            out.append(m)
        }
        return out
    }

    /// The tapered capsules and lone balls the skin is the blended union of.
    var pieces: [SculptCapsule] {
        let all = mirroredBalls
        var out: [SculptCapsule] = []
        var hasChild = Set<Int>()
        for b in all { if let p = b.parent { hasChild.insert(p) } }
        for (i, b) in all.enumerated() {
            if let p = b.parent, p < all.count {
                out.append(SculptCapsule(a: all[p].center, ra: all[p].radius, b: b.center, rb: b.radius))
            } else if !hasChild.contains(i) {
                out.append(SculptCapsule(a: b.center, ra: b.radius, b: b.center, rb: b.radius))
            }
        }
        return out
    }

    /// The finest detail worth meshing at by default: a quarter of the
    /// smallest ball, but never so fine the whole is more than about 200
    /// cells across.
    public var suggestedDetail: Double {
        let all = mirroredBalls
        let smallest = all.map(\.radius).min() ?? 0.1
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        for b in all {
            lo = Vec3(min(lo.x, b.center.x - b.radius), min(lo.y, b.center.y - b.radius), min(lo.z, b.center.z - b.radius))
            hi = Vec3(max(hi.x, b.center.x + b.radius), max(hi.y, b.center.y + b.radius), max(hi.z, b.center.z + b.radius))
        }
        let widest = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        return max(smallest / 4, widest / 200)
    }

    /// The skin: one closed, evenly meshed surface over the balls, its
    /// triangles about `detail` metres across (nil picks
    /// `suggestedDetail`).
    public func skin(detail: Double? = nil) throws -> SculptMesh { try skinned(detail: detail).mesh }

    /// The skin and the detail it was made at: coarser than asked past the
    /// most points a skin is worked out from, and finer when the
    /// skin did not close at that detail (a ball barely bigger than a
    /// triangle), up to three times, and refused in a sentence after that.
    public func skinned(detail: Double? = nil) throws -> (mesh: SculptMesh, detail: Double) {
        let checked = try validated()
        var d = detail ?? checked.suggestedDetail
        guard d > 0, d.isFinite else { throw SculptError("detail needs to be above 0") }
        let field = SculptField(pieces: checked.pieces)
        for _ in 0..<4 {
            let (m, made) = try SculptSkinMesher(field: field, detail: d).mesh()
            if m.quality.closed { return (m, made) }
            d *= 0.75
        }
        throw SculptError("the skin would not close: a ball is too small for this detail; make it bigger or say a finer detail")
    }
}

// MARK: The blended distance

/// Two balls and the cone tangent to both: a tapered capsule.
struct SculptCapsule: Sendable {
    var a: Vec3, ra: Double
    var b: Vec3, rb: Double
    /// How far the blend reaches: half the thinner end, so a thin limb
    /// gets a small fillet and never swells.
    var blend: Double { 0.5 * min(ra, rb) }

    var lo: Vec3 { Vec3(min(a.x - ra, b.x - rb), min(a.y - ra, b.y - rb), min(a.z - ra, b.z - rb)) }
    var hi: Vec3 { Vec3(max(a.x + ra, b.x + rb), max(a.y + ra, b.y + rb), max(a.z + ra, b.z + rb)) }

    /// Signed distance from `p` (negative inside), exact: the round cone of
    /// Inigo Quilez's distance functions, and the bigger ball when one
    /// swallows the other.
    func distance(_ p: Vec3) -> Double {
        let ba = b - a
        let l2 = ba.dot(ba)
        let rr = ra - rb
        let a2 = l2 - rr * rr
        guard a2 > 1e-12 else {
            return min((p - a).length - ra, (p - b).length - rb)
        }
        let il2 = 1 / l2
        let pa = p - a
        let y = pa.dot(ba)
        let z = y - l2
        let w = pa * l2 - ba * y
        let x2 = w.dot(w)
        let y2 = y * y * l2
        let z2 = z * z * l2
        let k = (rr < 0 ? -1.0 : (rr > 0 ? 1.0 : 0.0)) * rr * rr * x2
        if (z < 0 ? -1.0 : 1.0) * a2 * z2 > k { return (x2 + z2).squareRoot() * il2 - rb }
        if (y < 0 ? -1.0 : 1.0) * a2 * y2 < k { return (x2 + y2).squareRoot() * il2 - ra }
        return ((x2 * a2 * il2).squareRoot() + y * rr) * il2 - ra
    }
}

/// The union of a skeleton's capsules, blended where they meet.
struct SculptField: Sendable {
    let pieces: [SculptCapsule]

    /// The polynomial smooth minimum: `a` and `b` blended over `k`.
    @inline(__always) static func smoothMin(_ a: Double, _ b: Double, _ k: Double) -> Double {
        guard k > 0 else { return min(a, b) }
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    func distance(_ p: Vec3) -> Double {
        var d = Double.greatestFiniteMagnitude
        for c in pieces { d = Self.smoothMin(d, c.distance(p), c.blend) }
        return d
    }

    /// Which way the distance grows fastest at `p`: out of the skin.
    func gradient(_ p: Vec3, step: Double) -> Vec3 {
        let dx = distance(p + Vec3(step, 0, 0)) - distance(p - Vec3(step, 0, 0))
        let dy = distance(p + Vec3(0, step, 0)) - distance(p - Vec3(0, step, 0))
        let dz = distance(p + Vec3(0, 0, step)) - distance(p - Vec3(0, 0, step))
        let g = Vec3(dx, dy, dz)
        let l = g.length
        return l > 0 ? g * (1 / l) : Vec3(0, 1, 0)
    }

    var lo: Vec3 {
        pieces.reduce(Vec3(.infinity, .infinity, .infinity)) { Vec3(min($0.x, $1.lo.x), min($0.y, $1.lo.y), min($0.z, $1.lo.z)) }
    }
    var hi: Vec3 {
        pieces.reduce(Vec3(-.infinity, -.infinity, -.infinity)) { Vec3(max($0.x, $1.hi.x), max($0.y, $1.hi.y), max($0.z, $1.hi.z)) }
    }
}
