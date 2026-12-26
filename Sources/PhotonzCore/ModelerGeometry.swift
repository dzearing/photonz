import Foundation

// MARK: - The exact geometry the modeler keeps
//
// The modeler stores what a shape IS, not a polygon standing in for it: a
// circle is a centre, an axis and a radius; the side of a pulled circle is a
// cylinder. Triangles are made only to draw, export and render
// (`ModelerBody.tessellate`), at whatever smoothness is asked for then, so a
// round thing stays round at any size and combining round things never has
// to reconcile two different polygon approximations of the same circle.
//
// Units are the scene's (metres), y is up, like `LitScene`.

extension Vec3 {
    static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    var isFiniteVector: Bool { x.isFinite && y.isFinite && z.isFinite }

    /// Any unit vector at right angles to this one, the same one every time
    /// for the same direction.
    var anyPerpendicular: Vec3 {
        let n = normalized
        let helper = abs(n.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
        return helper.cross(n).normalized
    }
}

/// A flat plane: a point on it, the way its front faces, and the direction
/// that counts as "across" on it.
public struct ModelerPlane: Hashable, Codable, Sendable {
    public var origin: Vec3
    /// Unit length, the side the plane's face looks toward.
    public var normal: Vec3
    /// Unit length, at right angles to `normal`.
    public var u: Vec3

    public init(origin: Vec3, normal: Vec3, u: Vec3? = nil) {
        let n = normal.normalized
        self.origin = origin
        self.normal = n
        if let u, abs(u.normalized.dot(n)) < 1e-9, u.length > 0 {
            self.u = u.normalized
        } else {
            self.u = n.anyPerpendicular
        }
    }

    /// The ground: y = 0, facing up, "across" along x.
    public static let ground = ModelerPlane(origin: .zero, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))

    /// The second direction on the plane, so (u, v, normal) turn the usual way.
    public var v: Vec3 { normal.cross(u) }

    /// How far `p` is in front of the plane (negative behind it).
    public func distance(to p: Vec3) -> Double { (p - origin).dot(normal) }

    /// `p` moved straight onto the plane.
    public func project(_ p: Vec3) -> Vec3 { p - normal * distance(to: p) }

    /// `p` in the plane's own two directions.
    public func local(_ p: Vec3) -> (Double, Double) {
        let d = p - origin
        return (d.dot(u), d.dot(v))
    }

    public func point(_ a: Double, _ b: Double) -> Vec3 { origin + u * a + v * b }

    /// The same plane facing the other way.
    public var flipped: ModelerPlane { ModelerPlane(origin: origin, normal: -normal, u: u) }

    public func translated(by d: Vec3) -> ModelerPlane { ModelerPlane(origin: origin + d, normal: normal, u: u) }

    /// Whether `other` is the same plane, facing either way.
    public func coincidence(with other: ModelerPlane) -> Bool {
        abs(abs(normal.dot(other.normal)) - 1) < 1e-9 && abs(distance(to: other.origin)) < 1e-6
    }
}

/// A cylinder's surface: an axis line, a radius, and which way its face looks
/// (away from the axis for a post, toward it for the wall of a hole).
public struct ModelerCylinder: Hashable, Codable, Sendable {
    public var origin: Vec3
    /// Unit length.
    public var axis: Vec3
    public var radius: Double
    /// True when the face looks away from the axis.
    public var outward: Bool
    /// Unit length, at right angles to `axis`: where angle 0 is.
    public var reference: Vec3

    public init(origin: Vec3, axis: Vec3, radius: Double, outward: Bool, reference: Vec3? = nil) {
        let a = axis.normalized
        self.origin = origin
        self.axis = a
        self.radius = radius
        self.outward = outward
        if let r = reference {
            let flat = r - a * r.dot(a)
            self.reference = flat.length > 1e-12 ? flat.normalized : a.anyPerpendicular
        } else {
            self.reference = a.anyPerpendicular
        }
    }

    /// The angle round the axis and the height along it of `p`.
    public func parameters(of p: Vec3) -> (angle: Double, height: Double) {
        let d = p - origin
        let h = d.dot(axis)
        let flat = d - axis * h
        let other = axis.cross(reference)
        return (atan2(flat.dot(other), flat.dot(reference)), h)
    }

    public func point(angle: Double, height: Double) -> Vec3 {
        let other = axis.cross(reference)
        return origin + axis * height + (reference * cos(angle) + other * sin(angle)) * radius
    }

    /// The way the face looks at `p`.
    public func normal(at p: Vec3) -> Vec3 {
        let d = p - origin
        let radial = (d - axis * d.dot(axis)).normalized
        return outward ? radial : -radial
    }

    /// How far `p` is from the surface, positive on the side the face looks to.
    public func distance(to p: Vec3) -> Double {
        let d = p - origin
        let r = (d - axis * d.dot(axis)).length
        return outward ? r - radius : radius - r
    }
}

/// What a face lies on.
public enum ModelerSurface: Hashable, Codable, Sendable {
    case plane(ModelerPlane)
    case cylinder(ModelerCylinder)

    public func distance(to p: Vec3) -> Double {
        switch self {
        case .plane(let pl): return pl.distance(to: p)
        case .cylinder(let c): return c.distance(to: p)
        }
    }

    public func normal(at p: Vec3) -> Vec3 {
        switch self {
        case .plane(let pl): return pl.normal
        case .cylinder(let c): return c.normal(at: p)
        }
    }

    /// The same surface looking the other way.
    public var flipped: ModelerSurface {
        switch self {
        case .plane(let pl): return .plane(pl.flipped)
        case .cylinder(var c):
            c.outward.toggle()
            return .cylinder(c)
        }
    }

    /// Whether `other` is the same surface in space: +1 facing the same way,
    /// -1 facing the opposite way, nil when they are different surfaces.
    public func coincidence(with other: ModelerSurface, tolerance: Double) -> Int? {
        switch (self, other) {
        case (.plane(let a), .plane(let b)):
            let d = a.normal.dot(b.normal)
            guard abs(abs(d) - 1) < 1e-9, abs(a.distance(to: b.origin)) < tolerance else { return nil }
            return d > 0 ? 1 : -1
        case (.cylinder(let a), .cylinder(let b)):
            guard abs(abs(a.axis.dot(b.axis)) - 1) < 1e-9, abs(a.radius - b.radius) < tolerance else { return nil }
            let off = b.origin - a.origin
            guard (off - a.axis * off.dot(a.axis)).length < tolerance else { return nil }
            return a.outward == b.outward ? 1 : -1
        default:
            return nil
        }
    }
}

/// The shape of an edge between its two corners. A line needs nothing more
/// than its corners; an arc runs anticlockwise round `axis` (seen from the
/// end the axis points to) from its first corner to its second, and when the
/// two corners are the same corner it is a whole circle.
public enum ModelerCurve: Hashable, Codable, Sendable {
    case line
    case arc(centre: Vec3, axis: Vec3, radius: Double)

    public func translated(by d: Vec3) -> ModelerCurve {
        switch self {
        case .line: return .line
        case .arc(let c, let a, let r): return .arc(centre: c + d, axis: a, radius: r)
        }
    }
}

/// A shape to draw: a run of straight sides, or a circle.
public enum ModelerOutline: Hashable, Codable, Sendable {
    case polygon([Vec3])
    case circle(centre: Vec3, radius: Double)
}

/// Where a shape is drawn.
public enum ModelerTarget: Hashable, Sendable {
    /// On an open plane (the ground), making a new face of its own.
    case plane(ModelerPlane)
    /// Inside an existing face, cutting it out of that face.
    case face(Int)
}

/// Why the modeler would not do something. The body is left exactly as it
/// was whenever one of these is thrown.
public enum ModelerError: Error, Hashable, Sendable {
    case tooFewCorners
    case notFlat
    case outsideFace
    case noSuchFace
    case notAFlatFace
    case zeroDistance
    /// The move would run into other geometry this far along.
    case blocked(at: Double)
    /// The move would cut across a line or an edge on a face beside it, which
    /// needs the two to be intersected; it can go this far cleanly.
    case wouldCut(at: Double)
    /// The result would not be a sound solid (named for the log).
    case wouldBreak(String)
    /// There is no such edge.
    case noSuchEdge
    /// Erasing the edge would open a solid: the faces meeting there are at an
    /// angle, so there is no flat face to join them into.
    case wouldOpen
    /// Delete on the line a round face closes along: the face is drawn from
    /// it, so it goes only when the face does.
    case roundSeam
    /// Move, Rotate or Scale with nothing picked, or a copy with no face.
    case nothingPicked
    /// A face joined to what moved would have to bend (or a circle become
    /// an ellipse) to follow it.
    case wouldBend
    /// A face whose outline mixes straight sides and arcs is copied only
    /// with the whole solid it belongs to.
    case cannotCopy
    /// The tape measure's resize reaches faces and their edges only, not
    /// sweeps, drawn paths or smooth objects.
    case cannotResize
    /// A blend's path runs along a shape it meets (within
    /// `ModelerBlend.shallowestMeeting` of lying in its plane), so the
    /// solid would lie flat in it: which shape, the one at its start, its
    /// end, or one it passes in the middle.
    case pathAlongFace(ModelerPathEnd)
    /// An outline copied outward (or into a hole) has nothing to be drawn on.
    case cannotOffset(ModelerOffsetStop)
}

/// What stops an outline copied a distance from a face or a hole.
public enum ModelerOffsetStop: String, Hashable, Sendable {
    /// No face lies there at all: round a solid's own face, inside a hole.
    case noFaceThere
    /// The face it is drawn on ends first, or just there.
    case runsOff
    /// It meets another shape or a hole on that face.
    case crosses
}

/// Which of a blend's shapes: the one the path starts on, the one it ends
/// on, or one it passes through.
public enum ModelerPathEnd: String, Hashable, Sendable {
    case start, end, middle
}

/// How finely round things are cut into triangles for drawing.
public struct ModelerDetail: Hashable, Codable, Sendable {
    /// The furthest a straight segment may stray from the true curve.
    public var chord: Double
    /// The largest angle one segment may turn through.
    public var maxAngle: Double

    public init(chord: Double, maxAngle: Double) {
        self.chord = chord
        self.maxAngle = maxAngle
    }

    /// For drawing on screen.
    public static let standard = ModelerDetail(chord: 0.0005, maxAngle: .pi / 48)
    /// For measuring areas and volumes in tests and checks.
    public static let exact = ModelerDetail(chord: 1e-6, maxAngle: .pi / 720)
    /// For quick checks where only straight-sided results are compared.
    public static let coarse = ModelerDetail(chord: 0.01, maxAngle: .pi / 16)

    /// Segments to cut `sweep` radians of a circle of `radius` into.
    public func segments(radius: Double, sweep: Double) -> Int {
        var step = maxAngle
        if radius > chord, chord > 0 {
            step = min(step, 2 * acos(max(-1, 1 - chord / radius)))
        }
        guard step > 0, step.isFinite else { return 3 }
        return max(1, Int((abs(sweep) / step).rounded(.up)))
    }

    /// Smooth enough that a cylinder filling a frame `pixels` wide shows no
    /// facet on its outline: the chord strays under half a pixel.
    public static func filling(pixels: Double, radius: Double) -> ModelerDetail {
        let pixel = 2 * radius / max(1, pixels)
        return ModelerDetail(chord: pixel * 0.5, maxAngle: .pi / 24)
    }
}
