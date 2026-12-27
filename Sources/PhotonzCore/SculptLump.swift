import Foundation

// MARK: - Another lump of clay
//
// Add Clay puts a ball down where it is pressed: at the brush's size for a
// click, as big as the drag for a drag, however short. On the clay it is blended in when the
// button comes up; away from it it stands by itself, and is blended in when it
// is moved to touch.

public struct SculptLump: Hashable, Sendable {
    /// Its middle, and what one point on the screen is there, metres.
    public var at: Vec3
    private let scale: Double
    /// Its radius for a click, points.
    private let least: Double
    private var dragged = 0.0

    /// `size` is the ring's width, points.
    public init(at: Vec3, size: Double, metresPerPoint: Double) {
        (self.at, scale, least) = (at, max(metresPerPoint, 1e-9), size / 2)
    }

    /// The pointer `points` from where it went down: the ball reaches it.
    public mutating func drag(to points: Double) { dragged = max(0, points) }

    /// A click with a shake in it is still a click: under this, points.
    static let shake = 8.0

    public var radius: Double { (dragged < Self.shake ? least : dragged) * scale }

    /// How wide it is now, points: the ring's width for a click, and what the
    /// drag has made of it from there.
    public var width: Double { (dragged < Self.shake ? least : dragged) * 2 }

    /// What it comes to with symmetry on, which the side view alone cannot show.
    public enum Place: Hashable, Sendable {
        case middle, eachSide, asSeen

        /// Said while it is put down.
        public var words: String? {
            switch self {
            case .middle: "One, in the middle"
            case .eachSide: "One on each side"
            case .asSeen: nil
            }
        }
    }

    /// Seen from the side, near the outline is a nose, a jaw or a neck, one
    /// thing on the middle; well inside it is an ear. Asked as big as it is
    /// now, so it can change as it is dragged bigger.
    public func place(_ ray: ModelerRay, across middle: SculptMiddle?, cast: (ModelerRay) -> SculptHit?) -> Place {
        guard let middle, abs(ray.direction.dot(middle.normal)) > SculptOutline.side else { return .asSeen }
        return SculptOutline.takesMiddle(ray, middle, radius: max(radius * 1.6, Self.near * scale), cast: cast) ? .middle : .eachSide
    }

    /// How near the outline a small one is still on it, points.
    static let near = 30.0

    /// Its middle on each side: one ball on the middle itself when it stands
    /// about there.
    public func centres(across middle: SculptMiddle?) -> [Vec3] {
        guard let middle else { return [at] }
        return abs(middle.distance(at)) < radius * 0.25 ? [middle.onto(at)] : [at, middle.over(at)]
    }

    /// How wide the hollow round a ball is for a softness of 0 to 1.
    static func blend(_ softness: Double, radius: Double) -> Double { min(max(softness, 0), 1) * radius * 0.8 }

    /// The ball itself, a sculpt of its own.
    public func mesh(detail: Double) throws -> SculptMesh { try .ball(at: at, radius: radius, detail: min(detail, radius / 8)) }

    /// `clay` with the ball blended in, on both sides of `middle`; nil when it
    /// does not touch it.
    public func joined(to clay: SculptMesh, softness: Double, detail: Double, across middle: SculptMiddle? = nil) throws -> SculptMesh? {
        var out = clay, isIn = false
        for c in centres(across: middle) {
            let ball = try SculptMesh.ball(at: c, radius: radius, detail: min(detail, radius / 8))
            if let next = try out.joined(with: ball, blend: Self.blend(softness, radius: radius), detail: detail) { (out, isIn) = (next, true) }
        }
        return isIn ? out : nil
    }
}

extension SculptMesh {
    /// The same on the other side of `middle`.
    func over(_ middle: SculptMiddle) -> SculptMesh {
        var out = self
        out.positions = positions.map { Self.float(middle.over(Self.vec($0))) }
        out.triangles = triangles.map { SIMD3($0.x, $0.z, $0.y) }
        return out
    }

    /// This with a lump that stood by itself blended in, and what it is on the
    /// other side of `middle`; nil when they do not touch.
    public func taking(_ lump: SculptMesh, softness: Double, detail: Double, across middle: SculptMiddle? = nil) throws -> SculptMesh? {
        guard let (lo, hi) = lump.bounds else { return nil }
        let size = hi - lo, blend = SculptLump.blend(softness, radius: min(size.x, size.y, size.z) / 2)
        guard var out = try joined(with: lump, blend: blend, detail: detail) else { return nil }
        if let middle, abs(middle.distance((lo + hi) * 0.5)) > max(size.x, size.y, size.z) * 0.1,
           let both = try out.joined(with: lump.over(middle), blend: blend, detail: detail) { out = both }
        return out
    }
}
