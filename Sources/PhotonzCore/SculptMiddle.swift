import Foundation

// MARK: - The middle of a sculpt
//
// Symmetry repeats what is done on one side of a sculpt on the other. Where
// the two sides meet is the sculpt's own middle: x = 0 for one built there,
// and wherever the sculpt stands or is turned otherwise, since it is moved
// with it. So a second sculpt beside the first is alike about itself, not
// about the model's middle.

/// The plane the two sides of a sculpt meet on.
public struct SculptMiddle: Hashable, Codable, Sendable {
    /// Across it, unit length, toward the sculpt's right (x above 0).
    public private(set) var normal: Vec3
    /// How far along `normal` it lies from 0, metres.
    public private(set) var offset: Double

    /// The model's own middle, x = 0.
    public static let x = SculptMiddle(normal: Vec3(1, 0, 0), offset: 0)

    /// Upright, through `x`.
    public init(x: Double) { self.init(normal: Vec3(1, 0, 0), offset: x) }

    init(normal: Vec3, offset: Double) {
        // Right is right whichever way it was turned.
        let first = [normal.x, normal.z, normal.y].first { abs($0) > 1e-9 } ?? 1
        let turn = first < 0 ? -1.0 : 1.0
        self.normal = normal * turn
        self.offset = offset * turn
    }

    /// How far `p` is to the right of it.
    public func distance(_ p: Vec3) -> Double { p.dot(normal) - offset }

    /// `p` on the other side.
    public func over(_ p: Vec3) -> Vec3 { p - normal * (2 * distance(p)) }

    /// A direction as it is on the other side.
    public func flipped(_ v: Vec3) -> Vec3 { v - normal * (2 * v.dot(normal)) }

    /// The place on it nearest `p`.
    public func onto(_ p: Vec3) -> Vec3 { p - normal * distance(p) }

    public func over(_ ray: ModelerRay) -> ModelerRay {
        ModelerRay(origin: over(ray.origin), direction: flipped(ray.direction))
    }

    /// Where it goes when what it is the middle of is moved.
    func moved(_ motion: ModelerMotion) -> SculptMiddle {
        let at = normal * offset, side = abs(normal.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
        let u = normal.cross(side).normalized, v = normal.cross(u)
        let to = motion.apply(at), n = (motion.apply(at + u) - to).cross(motion.apply(at + v) - to)
        guard n.length > 1e-12 else { return self }
        let out = SculptMiddle(normal: n.normalized, offset: to.dot(n.normalized))
        // Slid along itself it has not moved, whatever the rounding says.
        return (out.normal - normal).length < 1e-9 && abs(out.offset - offset) < 1e-9 ? self : out
    }
}

/// Carries a point or a direction of a stroke to one of its sides: the one it
/// is drawn on, or one across a middle. Each carries back what it carried.
struct SculptSide: Sendable {
    private var x = SIMD3<Float>(1, 0, 0), y = SIMD3<Float>(0, 1, 0), z = SIMD3<Float>(0, 0, 1)
    private var shift = SIMD3<Float>.zero
    /// Left and right have changed places.
    private(set) var isMirror = false

    /// As drawn.
    static let own = SculptSide()

    func way(_ v: SIMD3<Float>) -> SIMD3<Float> { x * v.x + y * v.y + z * v.z }
    func point(_ p: SIMD3<Float>) -> SIMD3<Float> { way(p) + shift }

    /// The side across `m` from this one.
    func across(_ m: SculptMiddle) -> SculptSide {
        func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        func flip(_ v: SIMD3<Float>) -> SIMD3<Float> { float(m.flipped(SculptMesh.vec(v))) }
        var out = self
        (out.x, out.y, out.z) = (flip(x), flip(y), flip(z))
        out.shift = float(m.over(SculptMesh.vec(shift)))
        out.isMirror.toggle()
        return out
    }

    /// Every side a stroke is laid on, its own first.
    static func all(_ s: SculptSymmetry, middle: SculptMiddle?) -> [SculptSide] {
        var out = [own]
        for (flag, m) in [(SculptSymmetry.x, middle ?? .x), (.y, SculptMiddle(normal: Vec3(0, 1, 0), offset: 0)),
                          (.z, SculptMiddle(normal: Vec3(0, 0, 1), offset: 0))] where s.contains(flag) {
            out += out.map { $0.across(m) }
        }
        return out
    }
}
