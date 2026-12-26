import Foundation

// MARK: - A ready part put on the surface
//
// Any part of the model can be stood on a sculpt with a click: a stud, an
// ear, a tooth, a buckle. The part is not joined to the sculpt. Each one put down is a copy, a part of its own
// in a group beside the original, so it can still be moved, coloured or
// thrown away (`EditorState.insertModelPart`); Remesh joins it in when it is
// to become one skin.

/// Where one copy of a part is put.
public struct SculptInsert: Hashable, Sendable {
    /// The place on the surface, and the way the surface faces there.
    public var at: Vec3
    public var normal: Vec3
    /// How wide the part's foot is, metres: its longer side over the ground.
    public var width: Double
    /// Degrees it is turned about the way it stands.
    public var turn: Double
    /// How much of its height is under the surface, 0 to 1, so no gap shows
    /// where the surface curves away from it.
    public var sink: Double
    /// The middle this one stands across from where it was put; nil for one
    /// that stands there.
    public var middle: SculptMiddle?
    public var isMirrored: Bool { middle != nil }

    public init(at: Vec3, normal: Vec3, width: Double, turn: Double = 0, sink: Double = 0.15) {
        (self.at, self.normal, self.width, self.turn, self.sink) = (at, normal, width, turn, sink)
    }

    public func over(_ middle: SculptMiddle) -> SculptInsert {
        var out = self
        out.middle = middle
        return out
    }

    /// The motions that carry a part whose box is `low` to `high`, standing
    /// up the model's y, to its place: sized, turned, leaned the way the
    /// surface faces and set down. Empty when the part has no size.
    ///
    /// The mirrored one stands as the other's reflection does. A motion cannot
    /// turn a body inside out, so a part that is not alike on its own two
    /// sides is reflected first (`ModelerBody.reflected`), which `reflected`
    /// says was done.
    public func motions(low: Vec3, high: Vec3, reflected: Bool = false) -> [ModelerMotion] {
        let across = max(high.x - low.x, high.z - low.z), tall = high.y - low.y
        guard normal.length > 1e-12, width > 0 else { return [] }
        // Something flat and upright, such as a leaf, is as wide as it is
        // tall when it has no foot to speak of.
        let wide = across > 1e-9 ? across : tall
        guard wide > 1e-9 else { return [] }
        let size = width / wide
        let foot = Vec3((low.x + high.x) / 2, low.y, (low.z + high.z) / 2)
        let up = Vec3(0, 1, 0), n = normal.normalized
        var out: [ModelerMotion] = [.move(-foot), .scale(centre: .zero, factors: Vec3(size, size, size))]
        if turn != 0 { out.append(.rotate(centre: .zero, axis: up, degrees: turn)) }
        // Leaned by the shortest way, so its front stays to the front.
        let axis = up.cross(n), lean = atan2(axis.length, up.dot(n)) * 180 / .pi
        if lean > 1e-6 { out.append(.rotate(centre: .zero, axis: axis.length > 1e-9 ? axis.normalized : Vec3(1, 0, 0), degrees: lean)) }
        out.append(.move(at - n * (tall * size * min(max(sink, 0), 1))))
        guard let middle else { return out }
        // Fetched from where it stands: only a reflected one stands across.
        return (reflected ? [] : [out[0]]) + Self.turn(to: middle) + out.dropFirst(reflected ? 0 : 1).map { Self.across($0, middle) }
    }

    /// Reflected across x = 0 and then across `middle`: a turn and a move.
    private static func turn(to middle: SculptMiddle) -> [ModelerMotion] {
        let x = Vec3(1, 0, 0), axis = x.cross(middle.normal)
        var out: [ModelerMotion] = []
        if axis.length > 1e-9 { out.append(.rotate(centre: .zero, axis: axis.normalized, degrees: 2 * atan2(axis.length, x.dot(middle.normal)) * 180 / .pi)) }
        if middle.offset != 0 { out.append(.move(middle.normal * (2 * middle.offset))) }
        return out
    }

    /// `m` as it is on the other side of `middle`.
    private static func across(_ m: ModelerMotion, _ middle: SculptMiddle) -> ModelerMotion {
        switch m {
        case .move(let d): .move(middle.flipped(d))
        case .rotate(let c, let a, let deg): .rotate(centre: middle.over(c), axis: middle.flipped(a), degrees: -deg)
        case .scale(let c, let f): .scale(centre: middle.over(c), factors: f)
        }
    }
}

/// What an agent's `insert` says: a part, and where its copies go.
public struct ModelerPartInsert: Hashable, Sendable {
    public var at: [Vec3]
    /// The foot's width, metres; nil keeps the part's own size.
    public var width: Double?
    /// The way the copies stand; nil the way the sculpt faces at each.
    public var facing: Vec3?
    public var turn = 0.0
    public var sink = 0.15
    /// One more across x = 0 for each that is off it.
    public var mirror = false

    public init(at: [Vec3], width: Double? = nil, facing: Vec3? = nil, turn: Double = 0, sink: Double = 0.15, mirror: Bool = false) {
        (self.at, self.width, self.facing, self.turn, self.sink, self.mirror) = (at, width, facing, turn, sink, mirror)
    }

    /// The copies it puts down, `own` the part's foot as it is; `surface`
    /// finds the place on the model nearest a point.
    public func spots(own: Double, surface: (Vec3) -> (point: Vec3, normal: Vec3)?) -> [SculptInsert]? {
        var out: [SculptInsert] = []
        for p in at {
            var place = p, way = facing
            if way == nil {
                guard let found = surface(p) else { return nil }
                (place, way) = (found.point, found.normal)
            }
            let one = SculptInsert(at: place, normal: way ?? Vec3(0, 1, 0), width: width ?? own, turn: turn, sink: sink)
            out += one.sides(across: mirror ? .x : nil)
        }
        return out
    }
}

extension SculptInsert {
    /// It, and the one across `middle` when there is one and it is not the
    /// same place.
    public func sides(across middle: SculptMiddle?) -> [SculptInsert] {
        guard let middle, abs(middle.distance(at)) > width * 0.2 else { return [self] }
        return [self, over(middle)]
    }
}

extension ModelerBody {
    /// The body turned into its own reflection across x = 0. Only a sculpt
    /// can be; nil for anything with hard faces or curves, which stand as
    /// they are.
    public var reflected: ModelerBody? {
        guard let sculpts, !sculpts.isEmpty, faces.isEmpty, vertices.isEmpty, cages?.isEmpty ?? true, skins?.isEmpty ?? true,
              paths?.isEmpty ?? true, sweeps?.isEmpty ?? true else { return nil }
        var out = self
        out.sculpts = sculpts.mapValues { $0.moved(.scale(centre: .zero, factors: Vec3(-1, 1, 1))) }
        return out
    }

    /// The nearest place to `p` on any of its sculpts, and how the surface
    /// faces there.
    public func sculptSurface(near p: Vec3) -> (point: Vec3, normal: Vec3)? {
        let q = SIMD3(Float(p.x), Float(p.y), Float(p.z))
        var best: (d: Float, mesh: SculptMesh, point: Int)?
        for s in (sculpts ?? [:]).values {
            for i in s.mesh.positions.indices {
                let d = s.mesh.positions[i] - q, far = sculptDot(d, d)
                if far < best?.d ?? .infinity { best = (far, s.mesh, i) }
            }
        }
        guard let best else { return nil }
        var n = SIMD3<Float>.zero
        let at = UInt32(best.point), all = best.mesh.positions
        for t in best.mesh.triangles where t.x == at || t.y == at || t.z == at {
            n += sculptCross(all[Int(t.y)] - all[Int(t.x)], all[Int(t.z)] - all[Int(t.x)])
        }
        let long = sculptLength(n)
        guard long > 0 else { return nil }
        n /= long
        // As near as the surface is flat there: the point itself, dropped on
        // to the nearest corner's own plane.
        let normal = Vec3(Double(n.x), Double(n.y), Double(n.z)), c = all[best.point]
        let corner = Vec3(Double(c.x), Double(c.y), Double(c.z))
        return (p - normal * (p - corner).dot(normal), normal)
    }
}
