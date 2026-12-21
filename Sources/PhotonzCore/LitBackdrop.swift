import Foundation

// MARK: - A set that never ends
//
// The set's wall is built exactly as big as the canvas and its floor twice as
// wide, which is all the straight-on camera ever sees and all the light in
// the room is worked out from. Swung, tipped or pulled back, a camera looks
// past them. What it meets there is this: the same wall carried on up, down
// and to both sides, the same floor carried on under it with the same curve
// between them. Far off to each side the wall bends round toward the viewer,
// as a studio's cyc does, so the widest lens swung furthest still looks at
// wall.
//
// Only the eye meets it (`LightTransport`'s trace, `carriedOn`): no light,
// shadow or bounce does. So the built room is lit as it always was, and a
// straight-on frame, which never looks past the wall, is the frame it was.

public struct LitBackdrop: Hashable, Codable, Sendable {
    /// The solids it carries on, by name: the wall, and the floor if any.
    public var wall: String
    public var floor: String?
    /// Half the built wall's width and height, in metres.
    public var halfWidth: Double
    public var halfHeight: Double
    /// How far to each side of the middle the wall runs flat, and the radius
    /// of the bend it turns toward the viewer by after that.
    public var flat: Double
    public var bend: Double
    /// The height of the floor's top and of its underside; nil for no floor.
    public var floorTop: Double?
    public var floorUnder: Double?
    /// The radius of the floor's curve up into the wall (0: a corner), and
    /// how high above the floor the floor's own colour goes.
    public var sweep: Double
    public var lip: Double

    public init(wall: String, floor: String? = nil, halfWidth: Double, halfHeight: Double, flat: Double,
                bend: Double, floorTop: Double? = nil, floorUnder: Double? = nil, sweep: Double = 0, lip: Double = 0) {
        self.wall = wall
        self.floor = floor
        self.halfWidth = halfWidth
        self.halfHeight = halfHeight
        self.flat = flat
        self.bend = bend
        self.floorTop = floorTop
        self.floorUnder = floorUnder
        self.sweep = sweep
        self.lip = lip
    }

    /// Whether `camera` looks no further than the built wall: every corner
    /// of its frame lands on it (or on the floor before it), as a
    /// straight-on camera's do. `aspect` is the frame's width over height.
    public func isAllThatShows(to camera: LitCamera, aspect: Double) -> Bool {
        let (forward, right, up) = camera.basis
        let half = tan(min(max(camera.fieldOfView, 1), 170) * .pi / 360)
        for x in [-1.0, 1] {
            for y in [-1.0, 1] {
                let d = forward + right * (x * half * aspect) + up * (y * half)
                guard d.z < -1e-9, camera.position.z > 0 else { return false }
                let at = camera.position + d * (-camera.position.z / d.z)
                guard abs(at.x) <= halfWidth + 1e-3, abs(at.y) <= halfHeight + 1e-3 else { return false }
            }
        }
        return true
    }

    /// Where the eye meets it.
    public struct Meeting: Hashable, Sendable {
        public var distance: Double
        /// Facing into the room.
        public var normal: Vec3
        public var isFloor: Bool
    }

    /// How far inside the room `p` is (never more than the sweep's radius,
    /// negative outside), and the way in. The room is convex and so this is
    /// concave along any line, which is what lets `meet` close in on the
    /// surface from outside without ever stepping past it.
    private func inside(_ p: Vec3, floor: Double?, flip: Double, sweep: Double)
        -> (depth: Double, normal: Vec3, nearFloor: Bool) {
        let qx = max(abs(p.x) - flat, 0), qz = max(bend - p.z, 0)
        let q = (qx * qx + qz * qz).squareRoot()
        let toWall = bend - q
        let wallNormal = q > 0 ? Vec3(p.x < 0 ? qx / q : -qx / q, 0, qz / q) : Vec3(0, 0, 1)
        let toFloor = floor.map { (p.y - $0) * flip } ?? .infinity
        let u = max(sweep - toWall, 0), v = toFloor.isFinite ? max(sweep - toFloor, 0) : 0
        let l = (u * u + v * v).squareRoot()
        let up = Vec3(0, flip, 0)
        guard l > 1e-9 else { return (sweep, toWall < toFloor ? wallNormal : up, toFloor <= toWall) }
        return (sweep - l, wallNormal * (u / l) + up * (v / l), v > u)
    }

    /// Where a ray from `origin` along `direction` (unit) meets it, or nil
    /// for one that goes off straight up or straight back at the viewer.
    /// From under the floor, its underside and the wall below it.
    public func meet(from origin: Vec3, along direction: Vec3) -> Meeting? {
        guard origin.z >= 0 else { return nil }
        let o = origin, d = direction
        var floorAt: Double?, flip = 1.0, sweep = 0.0
        if let top = floorTop {
            if o.y >= top {
                floorAt = top
                sweep = self.sweep
            } else if let under = floorUnder, o.y < under {
                floorAt = under
                flip = -1
            }
        }
        // A camera panned out past the bend carries the flat wall with it.
        var room = self
        room.flat = max(flat, abs(o.x) + 1)
        // As far as the flat sides of the room let it go: at or past the
        // surface.
        let side = room.flat + bend
        var t = Double.infinity
        if d.z < 0 { t = min(t, -o.z / d.z) }
        if d.x != 0 { t = min(t, ((d.x > 0 ? side : -side) - o.x) / d.x) }
        if let floorAt, d.y * flip < 0 { t = min(t, (floorAt - o.y) / d.y) }
        guard t.isFinite, t > 0 else { return nil }
        var at = room.inside(o + d * t, floor: floorAt, flip: flip, sweep: sweep)
        for _ in 0..<24 where at.depth < -1e-7 {
            let slope = at.normal.x * d.x + at.normal.y * d.y + at.normal.z * d.z
            guard slope < -1e-9 else { break }
            t -= at.depth / slope
            at = room.inside(o + d * t, floor: floorAt, flip: flip, sweep: sweep)
        }
        guard t > 0 else { return nil }
        let y = o.y + d.y * t
        let isFloor = floorAt.map { flip < 0 ? at.nearFloor : y <= $0 + max(lip, 1e-4) } ?? false
        return Meeting(distance: t, normal: at.normal, isFloor: isFloor)
    }
}

extension LitStage {
    /// The set of a lit room carried on past its built edges: `wall` and
    /// `floor` as the room stands them, `eye` how far off the camera stands.
    static func backdrop(wall: LitSolid, floor: LitSolid?, width: Double, height: Double, eye: Double) -> LitBackdrop {
        var drop = LitBackdrop(wall: wall.name, halfWidth: width / 2, halfHeight: height / 2,
                               flat: width * 1.5 + eye, bend: 5)
        // Through a floor of glass the wall behind goes on down.
        guard let floor, (floor.material.bounded.transmission) <= 0 else { return drop }
        let top = floorTop(floor)
        drop.floor = floor.name
        drop.floorTop = top
        switch floor.shape {
        case let .mesh(_, size):
            // As `PrimitiveMesh.sweep` draws it: a little of its height is
            // the straight lip above the curve.
            drop.lip = size.y - sweepThickness
            drop.sweep = min(drop.lip, min(drop.lip, size.z - sweepThickness) * 0.95)
            drop.floorUnder = top - sweepThickness
        case let .box(size, _):
            drop.floorUnder = top - size.y
        default: break
        }
        return drop
    }
}
