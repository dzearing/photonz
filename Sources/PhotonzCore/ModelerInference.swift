import Foundation

// MARK: - Inference snapping
//
// Where a point being drawn lands, and what it landed on, so the view can say
// so: a corner, the middle of an edge, a circle's center, somewhere on an edge,
// or on a face; and, from the last corner of a line, along the red, green or
// blue axis, or parallel or at right angles to an edge lying on the same
// plane. An arrow key holds an axis and Shift holds the way the line points
// (`ModelerLock`), so a person can carry a direction past what would pull it
// away. Points win over directions, and the nearer kind of point over the
// looser one (a corner before a middle, a middle before a center, a center
// before anywhere on an edge), so the hint a person sees is predictable.
//
// Everything is in the plane being drawn on; round edges are met on their
// true circles, never on the facets they are shown with.

/// The three axes, coloured as the view draws them: red across, green in
/// depth, blue up.
public enum ModelerAxis: String, CaseIterable, Hashable, Codable, Sendable {
    case red, green, blue

    public var direction: Vec3 {
        switch self {
        case .red: Vec3(1, 0, 0)
        case .green: Vec3(0, 0, 1)
        case .blue: Vec3(0, 1, 0)
        }
    }

    public var title: String {
        switch self {
        case .red: "Red"
        case .green: "Green"
        case .blue: "Blue"
        }
    }

    /// The arrow key that holds it, as a menu prints it.
    public var arrow: String {
        switch self {
        case .red: "\u{2192}"
        case .green: "\u{2190}"
        case .blue: "\u{2191}"
        }
    }
}

/// What a point being drawn snapped to.
public struct ModelerInference: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case endpoint, midpoint, center, onEdge, onFace
        /// A point Divide left on an edge (`ModelerDivide.swift`).
        case division
        /// On the grid, or where the pointer is with no grid.
        case grid
        /// Where two guides cross, where a guide meets an edge, a guide
        /// point (or where a guide stands through the plane), and anywhere
        /// on a guide line (`ModelerGuides.swift`).
        case guideCrossing, guideEdge, guidePoint, onGuide
    }

    /// The direction it runs from the last corner, when it runs along one.
    public enum Guide: Hashable, Sendable {
        case axis(ModelerAxis)
        case parallel(edge: Int)
        case perpendicular(edge: Int)
        /// The way the line pointed when Shift went down.
        case held
        /// Square off the face a path began on.
        case faceNormal(face: Int)
    }

    public var point: Vec3
    public var kind: Kind
    public var guide: Guide?
    /// The corner the guide runs from.
    public var from: Vec3?
    /// The guide is held by an arrow key or Shift.
    public var locked = false
    /// The edge it lies on or takes its direction from.
    public var edge: Int?

    public init(point: Vec3, kind: Kind, guide: Guide? = nil, from: Vec3? = nil, locked: Bool = false, edge: Int? = nil) {
        self.point = point
        self.kind = kind
        self.guide = guide
        self.from = from
        self.locked = locked
        self.edge = edge
    }

    /// The tag beside the hint: what it snapped to, or the way it runs.
    public var label: String? {
        switch kind {
        case .endpoint: return "Endpoint"
        case .midpoint: return "Midpoint"
        case .division: return "Division"
        case .center: return "Center"
        case .onEdge: return "On edge"
        case .guideCrossing: return "Guide crossing"
        case .guideEdge: return "Guide meets edge"
        case .guidePoint: return "Guide point"
        case .onGuide: return "On guide"
        case .onFace, .grid: break
        }
        switch guide {
        case .axis(let a)?: return "On \(a.title.lowercased()) axis"
        case .parallel?: return "Parallel"
        case .perpendicular?: return "Perpendicular"
        case .faceNormal?: return "Perpendicular to face"
        case .held?: return nil
        case nil: break
        }
        return kind == .onFace ? "On face" : nil
    }
}

/// A direction held while a line is drawn.
public struct ModelerLock: Hashable, Sendable {
    public var guide: ModelerInference.Guide
    /// Unit length.
    public var direction: Vec3
    /// Held by Shift (let go when Shift comes up) rather than an arrow key.
    public var byShift: Bool
}

extension ModelerPicker {

    /// A point worth landing on: a corner, the middle of an edge, a center.
    struct SnapPoint {
        var point: Vec3
        var kind: ModelerInference.Kind
        var edge: Int?
    }

    /// The corners, middles and centers lying in `plane`, the nearer kinds
    /// first; with no plane, every one of them.
    func snapPoints(on plane: ModelerPlane?) -> [SnapPoint] {
        func inPlane(_ p: Vec3) -> Bool { plane.map { abs($0.distance(to: p)) < 1e-6 } ?? true }
        var out: [SnapPoint] = []
        // Corners as drawn: on a softened body the round's corners, never
        // the sharp corner it replaced.
        for c in seenCorners where inPlane(c) { out.append(SnapPoint(point: c, kind: .endpoint)) }
        // The points of paths and shapes drawn on their own.
        for p in body.pathAnchors where inPlane(p) { out.append(SnapPoint(point: p, kind: .endpoint)) }
        // The points Divide left on edges (not on one a round replaced).
        out += divisionSnaps(on: plane).filter { $0.edge.map { body.softening(of: $0) == nil } ?? true }
        for line in seenLines {
            guard let id = line.part.edge, line.points.allSatisfy(inPlane) else { continue }
            if case .edge = line.part, let edge = body.edges[id], case .arc(let c, let axis, _) = edge.curve {
                guard inPlane(c) else { continue }
                out.append(SnapPoint(point: c, kind: .center, edge: id))
                guard edge.start != edge.end else { continue }
                let half = body.sweep(of: edge) / 2
                let d0 = body.position(edge.start) - c
                out.append(SnapPoint(point: c + d0 * cos(half) + axis.cross(d0) * sin(half), kind: .midpoint, edge: id))
            } else {
                // A straight edge's middle as drawn; a round's curve's on
                // the true curve.
                out.append(SnapPoint(point: line.middle, kind: .midpoint, edge: id))
            }
        }
        return out
    }

    /// The straight edges lying in `plane`, as unit directions.
    func straightDirections(on plane: ModelerPlane) -> [(edge: Int, direction: Vec3)] {
        var out: [(Int, Vec3)] = []
        for line in seenLines where line.isStraight {
            guard let id = line.part.edge, let (a, b) = line.ends else { continue }
            if case .edge = line.part, case .arc? = body.edges[id]?.curve { continue }
            guard abs(plane.distance(to: a)) < 1e-6, abs(plane.distance(to: b)) < 1e-6, (b - a).length > 1e-9 else { continue }
            out.append((id, (b - a).normalized))
        }
        return out
    }

    /// Where the line through `origin` along `direction` (both in `plane`)
    /// crosses an edge lying in that plane, nearest `near` and within
    /// `reach` of it; round edges are met on their true circles.
    func crossing(from origin: Vec3, along direction: Vec3, near: Vec3, reach: Double,
                  on plane: ModelerPlane) -> (point: Vec3, edge: Int)? {
        let n = plane.normal
        var best: (Vec3, Int, Double)?
        func consider(_ q: Vec3, _ edge: Int) {
            let d = (q - near).length
            if d <= reach, d < (best?.2 ?? .infinity) { best = (q, edge, d) }
        }
        // origin + direction t = a + (b - a) u, solved in the plane.
        func segment(_ a: Vec3, _ b: Vec3, _ id: Int) {
            let e = b - a
            let den = direction.cross(e).dot(n)
            guard abs(den) > 1e-12 else { return }
            let w = a - origin
            let t = w.cross(e).dot(n) / den
            let u = w.cross(direction).dot(n) / den
            guard u >= -1e-9, u <= 1 + 1e-9, abs(t) > 1e-9 else { return }
            consider(origin + direction * t, id)
        }
        for line in seenLines {
            guard let id = line.part.edge, let edge = body.edges[id] else { continue }
            guard line.points.allSatisfy({ abs(plane.distance(to: $0)) < 1e-6 }) else { continue }
            let a = body.position(edge.start)
            var curve = edge.curve
            // A round's lines and an edge cut back to one are met as drawn.
            if case .edge = line.part {} else { curve = .line }
            switch curve {
            case .line:
                for (p, q) in zip(line.points, line.points.dropFirst()) { segment(p, q, id) }
            case .arc(let c, let axis, let r):
                guard abs(plane.distance(to: c)) < 1e-6 else { continue }
                let w = origin - c
                let bq = direction.dot(w), cq = w.dot(w) - r * r
                let disc = bq * bq - cq
                guard disc >= 0 else { continue }
                let sweep = body.sweep(of: edge)
                let d0 = a - c
                for t in [-bq - disc.squareRoot(), -bq + disc.squareRoot()] where abs(t) > 1e-9 {
                    let q = origin + direction * t
                    let dq = q - c
                    var angle = atan2(axis.dot(d0.cross(dq)), d0.dot(dq))
                    if angle < 0 { angle += 2 * .pi }
                    if edge.start == edge.end || angle <= sweep + 1e-9 { consider(q, id) }
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// The corner the ray passes nearest, within `angle` as seen from its
    /// origin.
    public func corner(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle) -> Vec3? {
        var best: (Vec3, Double)?
        for p in seenCorners + body.pathAnchors {
            let w = p - ray.origin
            let t = w.dot(ray.direction)
            guard t > 1e-6 else { continue }
            let score = (w - ray.direction * t).length / t
            if score <= angle, score < (best?.1 ?? .infinity) { best = (p, score) }
        }
        return best?.0
    }

    /// Where a point being drawn at `p` (on `plane`, the pointer's own place)
    /// lands, and on what.
    ///
    /// - `from`: the last corner of a line, for directions; nil for a shape's
    ///   corner or a line's first.
    /// - `extra`: corners drawn so far that are not in the body yet.
    /// - `lock`: a held direction from `from`.
    /// - `onFace`: the pointer is over a face, not the ground.
    /// - `guides`: the guides shown, which snap like geometry.
    /// - `onlyDirections`: leave the body's own points and edges out (the Line
    ///   tool finds those by sight, `seenSnap`): guides and directions only.
    public func infer(_ p: Vec3, on plane: ModelerPlane, reach: Double, grid spacing: Double,
                      from: Vec3? = nil, extra: [Vec3] = [], lock: ModelerLock? = nil,
                      onFace: Bool = false, guides: [ModelerGuide] = [],
                      around: [ModelerPicker] = [], onlyDirections: Bool = false) -> ModelerInference {
        let around = onlyDirections ? [] : around
        var points = onlyDirections ? [] : snapPoints(on: plane)
        // The other parts' points snap as the body's own; their edges'
        // numbers are another body's, so none is named.
        for other in around {
            points += other.snapPoints(on: plane).map { SnapPoint(point: $0.point, kind: $0.kind) }
        }
        points.insert(contentsOf: extra.map { SnapPoint(point: $0, kind: .endpoint) }, at: 0)
        let guided: (lines: [(through: Vec3, along: Vec3)], points: [SnapPoint]) =
            guides.isEmpty ? ([], []) : guideSnaps(guides, on: plane)
        points.append(contentsOf: guided.points)
        if let from { points.removeAll { ($0.point - from).length < 1e-9 } }

        // A held direction: everything lands on its line.
        if let from, let lock {
            let dir = lock.direction
            let q = from + dir * (p - from).dot(dir)
            var found = ModelerInference(point: q, kind: .grid, guide: lock.guide, from: from, locked: true)
            if let hit = points.filter({ (($0.point - from) - dir * ($0.point - from).dot(dir)).length < 1e-6 })
                .min(by: { ($0.point - q).length < ($1.point - q).length }), (hit.point - q).length <= reach {
                found.point = hit.point
                found.kind = hit.kind
                found.edge = hit.edge
            } else if let cross = crossing(from: from, along: dir, near: q, reach: reach, on: plane) {
                found.point = cross.point
                found.kind = .onEdge
                found.edge = cross.edge
            } else if let cross = Self.guideCrossing(from: from, along: dir, lines: guided.lines, near: q, reach: reach,
                                                     normal: plane.normal) {
                found.point = cross
                found.kind = .onGuide
            } else {
                found.point = from + dir * ModelerSnap.grid((p - from).dot(dir), spacing: spacing)
            }
            return found
        }

        // A point: the nearest of the first kind within reach.
        for kind in [ModelerInference.Kind.endpoint, .guideCrossing, .guideEdge, .midpoint, .division, .guidePoint, .center] {
            let near = points.filter { $0.kind == kind && ($0.point - p).length <= reach }
            if let hit = near.min(by: { ($0.point - p).length < ($1.point - p).length }) {
                return Self.withAxis(ModelerInference(point: hit.point, kind: kind, edge: hit.edge), from: from)
            }
        }
        if !onlyDirections, let on = pointOnEdge(near: p, within: reach, on: plane)
            ?? around.lazy.compactMap({ $0.pointOnEdge(near: p, within: reach, on: plane) }).first {
            return Self.withAxis(ModelerInference(point: on, kind: .onEdge), from: from)
        }
        if let on = Self.onGuide(p, lines: guided.lines, reach: reach) {
            return Self.withAxis(ModelerInference(point: on, kind: .onGuide), from: from)
        }

        // A direction from the last corner.
        if let from, (p - from).length > reach {
            var guides: [(ModelerInference.Guide, Vec3, Int?)] = ModelerAxis.allCases
                .filter { abs($0.direction.dot(plane.normal)) < 1e-6 }
                .map { (.axis($0), $0.direction, nil) }
            for (edge, d) in straightDirections(on: plane) {
                guard !ModelerAxis.allCases.contains(where: { abs(abs($0.direction.dot(d)) - 1) < 1e-9 }) else { continue }
                guides.append((.parallel(edge: edge), d, edge))
                guides.append((.perpendicular(edge: edge), plane.normal.cross(d).normalized, edge))
            }
            var best: (ModelerInference.Guide, Vec3, Int?, Double)?
            for (guide, d, edge) in guides {
                let w = p - from
                let gap = (w - d * w.dot(d)).length
                if gap <= reach, gap < (best?.3 ?? .infinity) - 1e-12 { best = (guide, d, edge, gap) }
            }
            if let (guide, d, edge, _) = best {
                let dir = (p - from).dot(d) < 0 ? -d : d
                let q = from + dir * (p - from).dot(dir)
                if let cross = crossing(from: from, along: dir, near: q, reach: reach, on: plane) {
                    return ModelerInference(point: cross.point, kind: .onEdge, guide: guide, from: from, edge: cross.edge)
                }
                if let cross = Self.guideCrossing(from: from, along: dir, lines: guided.lines, near: q, reach: reach,
                                                  normal: plane.normal) {
                    return ModelerInference(point: cross, kind: .onGuide, guide: guide, from: from)
                }
                let length = ModelerSnap.grid((p - from).dot(dir), spacing: spacing)
                return ModelerInference(point: from + dir * length, kind: onFace ? .onFace : .grid, guide: guide, from: from,
                                        edge: edge)
            }
        }

        let free = ModelerSnap.grid(p, on: plane, spacing: spacing)
        return ModelerInference(point: free, kind: onFace ? .onFace : .grid, from: from)
    }

    /// A point that lies straight along an axis from `from` says so.
    static func withAxis(_ found: ModelerInference, from: Vec3?) -> ModelerInference {
        guard let from else { return found }
        let w = found.point - from
        guard w.length > 1e-9 else { return found }
        var out = found
        out.from = from
        for axis in ModelerAxis.allCases where w.normalized.cross(axis.direction).length < 1e-9 {
            out.guide = .axis(axis)
        }
        return out
    }
}
