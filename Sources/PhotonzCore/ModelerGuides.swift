import Foundation

// MARK: - Guides and the tape measure
//
// SketchUp's Tape Measure, in the modelling view. Click an edge and move off
// it: a dashed guide follows the pointer, parallel to the edge; type a
// distance (300, 30cm, 1' 6") and Return lays it exactly that far away. Click
// a point and move: a guide point follows along the drag, and the readout is
// the distance between the two, the way a redline reads. Guides are drawing
// aids, not geometry: they never cast, never render on the canvas, and are
// kept with the modelled solid (`ModeledSolid.guides`) so they come back the
// next time it is opened. They snap like geometry (`ModelerPicker.infer`): on
// a guide, where two cross, where one meets an edge, and a guide point, which
// is also where a guide stands through the plane being drawn on.

/// A guide: an endless line, or a point.
public enum ModelerGuide: Hashable, Codable, Sendable {
    /// The line through `through` running along `along` (unit length) both
    /// ways without end.
    case line(through: Vec3, along: Vec3)
    case point(Vec3)

    /// The same guide with its direction unit length.
    public var normalized: ModelerGuide {
        switch self {
        case .line(let through, let along): .line(through: through, along: along.normalized)
        case .point: self
        }
    }
}

extension ModelerGuide {
    /// How long a guide's dashes are from `distance` away: about 8 points on
    /// screen, in doublings, so a zoom does not stretch them at every step and
    /// send them crawling along the line.
    public static func dashLength(at distance: Double) -> Double {
        let near = max(distance * 0.012, 0.01)
        return 0.01 * exp2((log2(near / 0.01)).rounded())
    }

    /// A line guide's dashes, well past what a view about `target` from
    /// `distance` away shows; none for a point. They are laid out from the
    /// guide's own point, so they stand still on it whatever the view does.
    public func dashes(about target: Vec3, distance: Double) -> [[Vec3]] {
        guard case .line(let through, let along) = normalized else { return [] }
        let dash = Self.dashLength(at: distance), reach = max(distance * 4, 20)
        let middle = (target - through).dot(along)
        let start = ((middle - reach) / (dash * 2)).rounded(.down) * dash * 2
        return ModelerDisplay.dashes([[through + along * start, through + along * (middle + reach)]], length: dash, limit: 4_000)
    }
}

/// What the tape measure was clicked on first.
public enum ModelerTapeStart: Hashable, Sendable {
    /// A straight edge or a guide line: guides laid from it run parallel to
    /// it.
    case edge(through: Vec3, along: Vec3)
    /// A point: a corner, a middle, a guide point, or anywhere on a face.
    case point(Vec3)
}

extension ModelerTapeStart {
    /// Where the tape reaches back to from `to`: the nearest point of the
    /// edge's line, or the point clicked.
    func foot(of to: Vec3) -> Vec3 {
        switch self {
        case .edge(let through, let along):
            return through + along * (to - through).dot(along)
        case .point(let p):
            return p
        }
    }

    /// The guide the tape lays reaching `to`; nil while it is too short.
    func guide(to: Vec3) -> ModelerGuide? {
        let tiny = ModelerBody.tolerance * 100
        switch self {
        case .edge(_, let along):
            let foot = foot(of: to)
            guard (to - foot).length > tiny else { return nil }
            return .line(through: to, along: along)
        case .point(let p):
            guard (to - p).length > tiny else { return nil }
            return .point(to)
        }
    }
}

// MARK: Snapping to guides

extension ModelerPicker {

    /// The guide lines lying in `plane`, and the points worth landing on that
    /// guides make there: where two cross, where one meets a straight edge,
    /// the guide points in it and where a guide passes through it.
    func guideSnaps(_ guides: [ModelerGuide], on plane: ModelerPlane) -> (lines: [(through: Vec3, along: Vec3)],
                                                                          points: [SnapPoint]) {
        let n = plane.normal
        var lines: [(through: Vec3, along: Vec3)] = []
        var points: [SnapPoint] = []
        for guide in guides {
            switch guide.normalized {
            case .point(let p):
                if abs(plane.distance(to: p)) < 1e-6 { points.append(SnapPoint(point: p, kind: .guidePoint)) }
            case .line(let through, let along):
                let across = along.dot(n)
                if abs(across) < 1e-6 {
                    if abs(plane.distance(to: through)) < 1e-6 { lines.append((through, along)) }
                } else {
                    // It stands through the plane: a point where it passes.
                    let t = -plane.distance(to: through) / across
                    points.append(SnapPoint(point: through + along * t, kind: .guidePoint))
                }
            }
        }
        // Where two lines cross.
        for i in lines.indices {
            for j in lines.indices where j > i {
                let a = lines[i], b = lines[j]
                let den = a.along.cross(b.along).dot(n)
                guard abs(den) > 1e-12 else { continue }
                let t = (b.through - a.through).cross(b.along).dot(n) / den
                points.append(SnapPoint(point: a.through + a.along * t, kind: .guideCrossing))
            }
        }
        // Where a line meets a straight edge lying in the plane.
        for line in lines {
            for id in body.edges.keys.sorted() {
                guard let edge = body.edges[id], case .line = edge.curve else { continue }
                let a = body.position(edge.start), b = body.position(edge.end)
                guard abs(plane.distance(to: a)) < 1e-6, abs(plane.distance(to: b)) < 1e-6 else { continue }
                let e = b - a
                let den = line.along.cross(e).dot(n)
                guard abs(den) > 1e-12 else { continue }
                let w = a - line.through
                let u = w.cross(line.along).dot(n) / den
                guard u >= -1e-9, u <= 1 + 1e-9 else { continue }
                points.append(SnapPoint(point: a + e * u, kind: .guideEdge, edge: id))
            }
        }
        return (lines, points)
    }

    /// The point on a guide line in `lines` nearest `p`, within `reach`.
    static func onGuide(_ p: Vec3, lines: [(through: Vec3, along: Vec3)], reach: Double) -> Vec3? {
        var best: (Vec3, Double)?
        for line in lines {
            let q = line.through + line.along * (p - line.through).dot(line.along)
            let d = (q - p).length
            if d <= reach, d < (best?.1 ?? .infinity) { best = (q, d) }
        }
        return best?.0
    }

    /// Where the line through `origin` along `direction` crosses a guide line
    /// in `lines`, nearest `near` and within `reach` of it.
    static func guideCrossing(from origin: Vec3, along direction: Vec3, lines: [(through: Vec3, along: Vec3)],
                              near: Vec3, reach: Double, normal n: Vec3) -> Vec3? {
        var best: (Vec3, Double)?
        for line in lines {
            let den = direction.cross(line.along).dot(n)
            guard abs(den) > 1e-12 else { continue }
            let t = (line.through - origin).cross(line.along).dot(n) / den
            guard abs(t) > 1e-9 else { continue }
            let q = origin + direction * t
            let d = (q - near).length
            if d <= reach, d < (best?.1 ?? .infinity) { best = (q, d) }
        }
        return best?.0
    }

    /// The guide the ray passes nearest, within `angle` as seen from its
    /// origin: its place in `guides`, and how far along the ray.
    public static func guide(along ray: ModelerRay, in guides: [ModelerGuide],
                             angle: Double = ModelerSession.snapAngle) -> (index: Int, t: Double)? {
        var best: (index: Int, t: Double, score: Double)?
        for (i, guide) in guides.enumerated() {
            var t: Double
            var gap: Double
            switch guide.normalized {
            case .point(let p):
                let w = p - ray.origin
                t = w.dot(ray.direction)
                gap = (w - ray.direction * t).length
            case .line(let c, let d):
                let w = ray.origin - c
                let b = ray.direction.dot(d)
                let den = 1 - b * b
                guard den > 1e-9 else { continue }
                t = (b * d.dot(w) - ray.direction.dot(w)) / den
                let s = d.dot(w) + b * t
                gap = (w + ray.direction * t - d * s).length
            }
            guard t > 1e-6 else { continue }
            let score = gap / t
            if score <= angle, score < (best?.score ?? .infinity) { best = (i, t, score) }
        }
        return best.map { ($0.index, $0.t) }
    }
}

// MARK: Resizing to a measured length

/// The tape measure's last measurement between two points of the model,
/// kept after the second click so a length typed then resizes the model to
/// it (SketchUp's way of putting a traced model to scale).
public struct ModelerMeasure: Hashable, Sendable {
    public var from: Vec3
    public var to: Vec3
    public var length: Double { (to - from).length }
}

extension ModelerBody {
    /// The whole body grown or shrunk by `k` about the origin, so what sits
    /// on the ground stays on it; Divide's points go with their edges.
    /// Throws, changing nothing, for a factor of 0 or less, or a body with a
    /// sweep, a drawn path or a smooth object, which it cannot reach.
    public mutating func resize(by k: Double) throws {
        guard k.isFinite, k > 1e-9 else { throw ModelerError.zeroDistance }
        guard (sweeps ?? [:]).isEmpty, (paths ?? [:]).isEmpty, (cages ?? [:]).isEmpty, (skins ?? [:]).isEmpty else {
            throw ModelerError.cannotResize
        }
        guard abs(k - 1) > 1e-12, !vertices.isEmpty else { return }
        let saved = self
        do {
            try transformUnchecked(Set(vertices.keys), .scale(centre: .zero, factors: Vec3(k, k, k)))
            if let problem = check().first { throw ModelerError.wouldBreak(problem) }
        } catch {
            self = saved
            throw error
        }
    }
}

extension ModelerSession {
    /// The points a tape's second click measures to rather than laying a
    /// guide point on.
    static let tapePoints: Set<ModelerInference.Kind> = [.endpoint, .midpoint, .division, .center, .guideCrossing,
                                                         .guideEdge, .guidePoint]

    /// A length typed now resizes the model to the last measurement.
    var takesResizeLength: Bool { draft == nil && measured != nil && tool == .tape }

    /// Return after a length typed to a measurement: the model resized so
    /// the measured distance becomes that length.
    mutating func enterResize() -> [ModelerStep]? {
        defer {
            typed = ""
            measured = nil
        }
        guard let m = measured, m.length > ModelerBody.tolerance * 100,
              let length = units.values(typed)?.first, length > 0 else { return nil }
        let k = length / m.length
        guard abs(k - 1) > 1e-9 else { return nil }
        return [.resize(by: k)]
    }
}
