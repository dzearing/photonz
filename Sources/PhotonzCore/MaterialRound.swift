import Foundation

// MARK: - Boards round a round face, and level on every standing one
//
// Boards laid on a whole part lie on every face the way cladding does
// (`pzFace` in the pattern shader): a face the run lies in shows them as they
// are, a standing face the run would meet end on takes them level along
// itself, and a round face has them unrolled about its axis, so a turn never
// shows a grid of board ends (`materials-go-on-any-part-of-a-model-and-lie-on-i`).

extension MaterialPattern.Kind {
    /// Lies face by face, as boards and photos do, rather than filling space
    /// as stone, tiles and a log's rings do.
    public var liesOnFaces: Bool { self == .stripes || self == .photo || self == .built }
}

extension MaterialPlacement {

    /// A round face's axis, where it is and how far out the face stands, in
    /// the model's metres: what a pattern is rolled round.
    public struct Round: Hashable, Codable, Sendable {
        /// Unit length, upward (or, level, whichever way).
        public var axis: Vec3
        /// The point of the axis nearest the model's origin, so heights along
        /// it are the model's own.
        public var centre: Vec3
        public var radius: Double

        public init(axis: Vec3, centre: Vec3, radius: Double) {
            let a = axis.normalized
            let up = a.y < -1e-9 || (abs(a.y) <= 1e-9 && (a.x < -1e-9 || (abs(a.x) <= 1e-9 && a.z < 0))) ? -a : a
            self.axis = up
            self.centre = centre - up * centre.dot(up)
            self.radius = radius
        }

        /// The round face through `points` facing `normals`, when they are
        /// one: a cylinder's side, most of the way round. Nil for a flat
        /// face, a rounded corner (a pattern carries round that by itself),
        /// a ball, or a surface of several faces.
        public init?(points: [Vec3], normals: [Vec3]) {
            guard points.count == normals.count, points.count >= 6 else { return nil }
            let first = normals[0]
            var axis = Vec3.zero
            for n in normals {
                let c = first.cross(n)
                if c.length > axis.length { axis = c }
            }
            guard axis.length > 0.3 else { return nil }
            axis = axis.normalized
            guard normals.allSatisfy({ abs($0.dot(axis)) < 0.02 }) else { return nil }
            // On a cylinder a point is its centre and so much of its facing:
            // the best such line through all of them.
            let count = Double(points.count)
            let flat = points.map { $0 - axis * $0.dot(axis) }
            let p = flat.reduce(.zero, +) * (1 / count), n = normals.reduce(.zero, +) * (1 / count)
            var over = 0.0, under = 0.0
            for i in points.indices {
                over += (flat[i] - p).dot(normals[i] - n)
                under += (normals[i] - n).dot(normals[i] - n)
            }
            guard under > 1e-9 else { return nil }
            let reach = over / under
            let centre = p - n * reach
            guard abs(reach) > 1e-9 else { return nil }
            for i in points.indices where (flat[i] - centre - normals[i] * reach).length > abs(reach) * 0.02 { return nil }
            // Most of the way round: no gap over 160 degrees.
            let u = first, v = axis.cross(first)
            let angles = normals.map { atan2($0.dot(v), $0.dot(u)) }.sorted()
            var gap = (angles.first ?? 0) + 2 * .pi - (angles.last ?? 0)
            for (a, b) in zip(angles, angles.dropFirst()) { gap = max(gap, b - a) }
            guard gap < 160 * .pi / 180 else { return nil }
            self.init(axis: axis, centre: centre, radius: abs(reach))
        }

        /// Upright enough that boards go round it as hoops; else they lie
        /// along it.
        public var isUpright: Bool { abs(axis.y) > 0.7 }

        /// The way a pattern set on this face is said to look
        /// (`MaterialPlacement.facing`): level and square to the axis, so its
        /// run starts level and a quarter turn stands it up.
        public var facing: Vec3 {
            let level = Vec3(0, 1, 0).cross(axis)
            return level.length < 0.3 ? Vec3(0, 0, 1) : level.normalized
        }
    }

    /// This placement on the round face `round`; nil leaves it as it is.
    public func rolled(_ round: Round?) -> MaterialPlacement {
        var p = self
        p.round = round
        return p
    }

    /// The frame a pattern of `kind` is measured in by the shader: a round
    /// face's own (two directions across its axis, then the axis), else
    /// `axes`.
    public func shaderAxes(for kind: MaterialPattern.Kind) -> (along: Vec3, across: Vec3, facing: Vec3) {
        if kind == .rings, let timber {
            // Its grain along it, turned about its widest side by as much as
            // the pattern is.
            let a = bounded.turn * .pi / 180
            guard a != 0, timber.frame == nil else { return (timber.along, timber.across, timber.facing) }
            let along = timber.along * cos(a) + timber.across * sin(a)
            return (along, timber.facing.cross(along).normalized, timber.facing)
        }
        guard kind.liesOnFaces, let round else { return axes(facing: nil) }
        let a = round.axis.anyPerpendicular.normalized
        return (a, round.axis.cross(a).normalized, round.axis)
    }

    /// Degrees the shader turns the run by, from going round the axis on a
    /// round face (a whole part's boards stay level whatever its turn), else
    /// this placement's own.
    public var shaderTurn: Double {
        guard let round else { return bounded.turn }
        return (facing == nil ? 0 : bounded.turn) + (round.isUpright ? 0 : 90)
    }

    /// The run, across it and out, on a flat face looking `normal`, for a
    /// pattern of `kind`: `axes` where the face shows it that way, else the
    /// level boards a standing face takes (`pzFace`).
    public func axes(of kind: MaterialPattern.Kind, on normal: Vec3) -> (along: Vec3, across: Vec3, facing: Vec3) {
        let own = axes(facing: nil)
        guard kind.liesOnFaces else { return own }
        var level = self
        level.turn = 0
        let flat = level.axes(facing: nil)
        let na = abs(normal.dot(flat.along)), nc = abs(normal.dot(flat.across)), nu = abs(normal.dot(flat.facing))
        guard max(na, nc) > nu else { return own }
        return nc >= na ? flat : (flat.across, -flat.along, flat.facing)
    }
}

extension ModelerBody {
    /// The round face a surface name stands for, for a pattern to be rolled
    /// round; nil for a flat face or no face.
    func patternRound(of surface: String) -> MaterialPlacement.Round? {
        guard surface.hasPrefix("Face"), let id = Int(surface.dropFirst(4)), let face = faces[id],
              case .cylinder(let c) = face.surface else { return nil }
        return MaterialPlacement.Round(axis: c.axis, centre: c.origin, radius: c.radius)
    }
}

extension ModelerPartTree {
    /// `ModelerBody.patternFacing(of:)` for any face of the whole model: the
    /// loose body's own, or a part's, whose names carry the part's block
    /// (`ModelerAssembly.block`). `body` reads a part's body where it stands.
    public func patternFacing(of surface: String, loose: ModelerBody?, body: (ModelerPart) -> ModelerBody?) -> Vec3? {
        guard surface.hasPrefix("Face"), let id = Int(surface.dropFirst(4)), id >= ModelerAssembly.block else {
            return loose?.patternFacing(of: surface)
        }
        let n = id / ModelerAssembly.block - 1
        guard parts.indices.contains(n) else { return nil }
        return body(parts[n])?.patternFacing(of: "Face\(id % ModelerAssembly.block)")
    }
}
