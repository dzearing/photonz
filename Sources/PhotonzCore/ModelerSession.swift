import CoreGraphics
import Foundation

// MARK: - The modelling view's working parts
//
// Everything the modelling view decides, kept pure so it is tested here and
// the app only draws what it says: the camera (an orbit about a target) and
// the ray under the pointer, what a ray lands on (the nearest face, or the
// ground), the grid, sizes typed while drawing, and the session that turns a
// press, a drag, a click and typing into model steps (`ModelerStep`). The app
// runs those steps as one undo each (`EditorState.modelSolid`) and hands the
// body back with `replaceBody`.
//
// Coordinates are the body's: metres, y up, the ground the plane y = 0.

/// A ray from the eye through a point of the view.
public struct ModelerRay: Hashable, Sendable {
    public var origin: Vec3
    /// Unit length.
    public var direction: Vec3

    public init(origin: Vec3, direction: Vec3) {
        self.origin = origin
        self.direction = direction.normalized
    }

    public func point(at t: Double) -> Vec3 { origin + direction * t }

    /// How far along the ray it meets `plane`, ahead of its origin; nil when
    /// it runs alongside it or away from it.
    public func hit(_ plane: ModelerPlane) -> Double? {
        let d = direction.dot(plane.normal)
        guard abs(d) > 1e-9 else { return nil }
        let t = (plane.origin - origin).dot(plane.normal) / d
        return t > 1e-9 ? t : nil
    }
}

/// What Select has picked in the modelling view.
public enum ModelerPick: Hashable, Sendable {
    case face(Int)
    case edge(Int)
    /// A corner, picked in point mode (`ModelerPickKind.vertex`).
    case vertex(Int)
    /// An end of a round's or a bevel's lines, which is no corner of the
    /// body's own (`ModelerSeenPicking.swift`).
    case roundPoint(ModelerRoundPoint)
}

/// The modelling view's camera: it looks at `target` from `distance` away,
/// turned `yaw` about the upright and tipped `pitch` above level. In
/// perspective it sees `fieldOfView` degrees top to bottom; in parallel
/// (`parallel`) its rays all run one way and it shows as much as perspective
/// shows at the target's depth, so switching between the two never jumps.
public struct ModelerCamera: Hashable, Codable, Sendable {
    public var target: Vec3
    public var yaw: Double
    public var pitch: Double
    public var distance: Double
    /// Top to bottom of the view, in degrees.
    public var fieldOfView: Double
    /// A flat, parallel view: what is far is drawn as big as what is near.
    public var parallel: Bool = false

    /// How far over the top or under the bottom it may tip: never straight
    /// down, where across and up would be lost.
    public static let pitchLimit = 1.55
    public static let nearest = 0.05
    public static let furthest = 2_000.0
    /// Radians turned per point dragged.
    public static let orbitRate = 0.008

    /// Looking down on the ground from the front and a little to the right.
    public static let start = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10)

    public init(target: Vec3, yaw: Double, pitch: Double, distance: Double, fieldOfView: Double = 40,
                parallel: Bool = false) {
        self.target = target
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
        self.fieldOfView = fieldOfView
        self.parallel = parallel
    }

    private enum CodingKeys: String, CodingKey { case target, yaw, pitch, distance, fieldOfView, parallel }

    /// A camera written before parallel existed reads as perspective.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = try c.decode(Vec3.self, forKey: .target)
        yaw = try c.decode(Double.self, forKey: .yaw)
        pitch = try c.decode(Double.self, forKey: .pitch)
        distance = try c.decode(Double.self, forKey: .distance)
        fieldOfView = try c.decodeIfPresent(Double.self, forKey: .fieldOfView) ?? 40
        parallel = try c.decodeIfPresent(Bool.self, forKey: .parallel) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(target, forKey: .target)
        try c.encode(yaw, forKey: .yaw)
        try c.encode(pitch, forKey: .pitch)
        try c.encode(distance, forKey: .distance)
        try c.encode(fieldOfView, forKey: .fieldOfView)
        if parallel { try c.encode(parallel, forKey: .parallel) }
    }

    public var eye: Vec3 {
        target + Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * away
    }

    /// How far the eye stands from the target. A flat view is the same from
    /// anywhere along its line, so it stands well clear of the model: as near
    /// as its zoom says, zoomed in on a face, Back had it inside the head.
    private var away: Double { parallel ? min(max(distance, 100), distance * 200) : distance }

    public var forward: Vec3 { (target - eye).normalized }

    public var right: Vec3 {
        let r = forward.cross(Vec3(0, 1, 0))
        return r.length < 1e-9 ? Vec3(cos(yaw), 0, -sin(yaw)) : r.normalized
    }

    public var up: Vec3 { right.cross(forward) }

    private var halfHeight: Double { tan(fieldOfView * .pi / 360) }

    /// Half the height the view shows at the target's depth, in metres: in
    /// parallel, half the height it shows everywhere (SceneKit's
    /// `orthographicScale`).
    public var halfHeightAtTarget: Double { distance * halfHeight }

    /// The ray through `point` of a view `size` big, top-left origin. In
    /// parallel every ray runs straight ahead from its own place on the
    /// plane through the eye.
    public func ray(at point: CGPoint, in size: CGSize) -> ModelerRay {
        let w = max(Double(size.width), 1), h = max(Double(size.height), 1)
        let nx = (2 * Double(point.x) / w - 1) * halfHeight * (w / h)
        let ny = (1 - 2 * Double(point.y) / h) * halfHeight
        if parallel {
            return ModelerRay(origin: eye + (right * nx + up * ny) * distance, direction: forward)
        }
        return ModelerRay(origin: eye, direction: forward + right * nx + up * ny)
    }

    /// Where `world` shows in a view `size` big; nil behind the eye.
    public func project(_ world: Vec3, in size: CGSize) -> CGPoint? {
        let w = max(Double(size.width), 1), h = max(Double(size.height), 1)
        let d = world - eye
        let depth = d.dot(forward)
        guard depth > 1e-6 else { return nil }
        let scale = parallel ? distance : depth
        let x = d.dot(right) / (scale * halfHeight * (w / h))
        let y = d.dot(up) / (scale * halfHeight)
        return CGPoint(x: (x + 1) / 2 * w, y: (1 - y) / 2 * h)
    }

    /// Turns about the target by a drag of `dx`, `dy` points: right turns
    /// the model right, down tips its top toward you.
    public mutating func orbit(by dx: Double, _ dy: Double) {
        yaw -= dx * Self.orbitRate
        pitch = min(max(pitch + dy * Self.orbitRate, -Self.pitchLimit), Self.pitchLimit)
    }

    /// Slides the view so what is at the target's depth follows a drag of
    /// `dx`, `dy` points.
    public mutating func pan(by dx: Double, _ dy: Double, in size: CGSize) {
        let perPoint = 2 * distance * halfHeight / max(Double(size.height), 1)
        target = target - right * (dx * perPoint) + up * (dy * perPoint)
    }

    /// Moves in (`factor` under 1) or out, keeping what is under `point`
    /// where it is on screen.
    public mutating func zoom(by factor: Double, toward point: CGPoint?, in size: CGSize) {
        guard factor.isFinite, factor > 0 else { return }
        let f = min(max(distance * factor, Self.nearest), Self.furthest) / distance
        guard let point else {
            distance *= f
            return
        }
        let ray = ray(at: point, in: size)
        let along = ray.direction.dot(forward)
        guard along > 1e-6 else { return }
        let q = ray.point(at: away / along)
        target = q + (target - q) * f
        distance *= f
    }

    /// A camera at the starting angle that sees all of the box `lo`...`hi`.
    public static func framing(_ lo: Vec3, _ hi: Vec3) -> ModelerCamera {
        start.framing(lo, hi)
    }

    /// This camera, looking from where it does in the projection it has,
    /// moved to see all of the box `lo`...`hi` (Frame All, Frame Selection).
    public func framing(_ lo: Vec3, _ hi: Vec3) -> ModelerCamera {
        var camera = self
        let radius = max((hi - lo).length / 2, 0.5)
        camera.target = (lo + hi) * 0.5
        let half = camera.fieldOfView * .pi / 360
        camera.distance = min(max(radius / sin(half) * 1.15, Self.nearest), Self.furthest)
        return camera
    }
}

// MARK: What a ray lands on

/// Where the pointer is on the model: a face of it, or the ground.
public struct ModelerSurfaceHit: Hashable, Sendable {
    /// nil on the ground.
    public var face: Int?
    public var point: Vec3
    /// The plane to draw on; nil on a round face.
    public var plane: ModelerPlane?
}

/// A body's triangles kept for finding what is under the pointer.
public struct ModelerPicker: Sendable {
    public let triangles: [ModelerTriangle]
    private let planes: [Int: ModelerPlane]
    public let body: ModelerBody
    /// The body with its softened edges built, when any is soft: what the
    /// view draws, so what is picked and snapped to.
    public let soft: ModelerSoftened?
    /// Every line the body is drawn with, saying what each is: its edges,
    /// and on a softened body the edges cut back where they meet a round
    /// and the round's own lines, never the sharp corner it replaced.
    public let seenLines: [ModelerSoftLine]
    /// Every line as a run of points and the edge it stands for, for
    /// finding the one under the pointer.
    private let edgeRuns: [(edge: Int, points: [Vec3])]
    /// Corners the view does not draw: those a round has replaced.
    public let hiddenVertices: Set<Int>
    /// The points the view does draw: every corner of the body but those a
    /// round replaced, and the ends of the rounds' own lines.
    let seenPoints: [(pick: ModelerPick, at: Vec3)]
    /// Where in `seenLines` each line is, and each round's own lines.
    let lineIndex: [ModelerSoftPart: Int]
    let roundLines: [Int: [ModelerSoftPart]]
    /// Their places alone, for snapping on the pointer's way.
    let seenCorners: [Vec3]

    public init(_ body: ModelerBody, detail: ModelerDetail = .standard) {
        let soft = body.softenings?.isEmpty == false ? body.softened(detail: detail) : nil
        self.soft = soft
        triangles = soft.map(ModelerBody.triangles(of:)) ?? body.triangles(detail: detail)
        var planes: [Int: ModelerPlane] = [:]
        for (id, face) in body.faces {
            if case .plane(let p) = face.surface { planes[id] = p }
        }
        self.planes = planes
        self.body = body
        if let soft, !soft.pieces.isEmpty {
            let lines = soft.pieces + body.wires.sorted().map { ModelerSoftLine(.edge($0), body.samples(of: $0, detail: detail)) }
            seenLines = lines
            var hidden = Set<Int>()
            for line in soft.pieces where line.part.isRoundLine {
                if let id = line.part.edge, let e = body.edges[id] { hidden.formUnion([e.start, e.end]) }
            }
            hiddenVertices = hidden
            lineIndex = Dictionary(lines.indices.map { (lines[$0].part, $0) }, uniquingKeysWith: { first, _ in first })
            var round: [Int: [ModelerSoftPart]] = [:]
            for line in soft.pieces where line.part.isRoundLine { if let id = line.part.edge { round[id, default: []].append(line.part) } }
            roundLines = round
        } else {
            seenLines = body.edges.keys.sorted().map { ModelerSoftLine(.edge($0), body.samples(of: $0, detail: detail)) }
            hiddenVertices = []
            lineIndex = [:]
            roundLines = [:]
        }
        seenPoints = Self.seenPoints(body, lines: soft?.pieces ?? [], hidden: hiddenVertices)
        seenCorners = seenPoints.map(\.at)
        edgeRuns = seenLines.compactMap { line in line.part.edge.map { ($0, line.points) } }
    }

    /// The line the ray passes nearest, as `edge(along:)` finds it, and what
    /// that line is.
    public func line(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle,
                     throughFaces: Bool = false) -> (line: ModelerSoftLine, point: Vec3)? {
        let wall = throughFaces ? .infinity : face(along: ray)?.t ?? .infinity
        var best: (index: Int, point: Vec3, score: Double, t: Double)?
        for (k, line) in seenLines.enumerated() where line.part.edge != nil {
            let run = line.points
            for i in 0..<max(0, run.count - 1) {
                let (t, q, gap) = Self.closest(ray, run[i], run[i + 1])
                guard t > 1e-6, t <= wall * 1.01 + 1e-6 else { continue }
                let score = gap / t
                guard score <= angle else { continue }
                // Two lines dead in line: the nearer one is the one seen.
                if let now = best, score > now.score - 1e-9, !(abs(score - now.score) <= 1e-9 && t < now.t - 1e-9) { continue }
                best = (k, q, score, t)
            }
        }
        return best.map { (seenLines[$0.index], $0.point) }
    }

    /// The edge the ray passes nearest, within `angle` as seen from its
    /// origin, and the point on it there; edges hidden behind a face are
    /// left out.
    /// With `throughFaces` (X-ray, Wireframe) nothing hides one.
    public func edge(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle,
                     throughFaces: Bool = false) -> (edge: Int, point: Vec3)? {
        guard let found = line(along: ray, angle: angle, throughFaces: throughFaces), let edge = found.line.part.edge else { return nil }
        return (edge, found.point)
    }

    /// The nearest point on segment a-b to the ray: how far along the ray,
    /// the point on the segment, and the gap between them.
    static func closest(_ ray: ModelerRay, _ a: Vec3, _ b: Vec3) -> (Double, Vec3, Double) {
        let d = ray.direction, e = b - a, w = ray.origin - a
        let dd = d.dot(d), de = d.dot(e), ee = e.dot(e), dw = d.dot(w), ew = e.dot(w)
        let den = dd * ee - de * de
        var u = den > 1e-15 ? (dd * ew - de * dw) / den : 0
        u = max(0, min(1, ee > 0 ? u : 0))
        let q = a + e * u
        let t = max(0, (q - ray.origin).dot(d) / dd)
        return (t, q, (ray.point(at: t) - q).length)
    }

    /// The corner lying in `plane` nearest `p`, within `within`.
    public func corner(near p: Vec3, within: Double, on plane: ModelerPlane) -> Vec3? {
        var best: (Vec3, Double)?
        for c in seenCorners where abs(plane.distance(to: c)) < 1e-6 {
            let d = (c - p).length
            if d <= within, d < (best?.1 ?? .infinity) { best = (c, d) }
        }
        return best?.0
    }

    /// The point on an edge lying in `plane` nearest `p`, within `within`:
    /// on a round edge, on its true circle.
    public func pointOnEdge(near p: Vec3, within: Double, on plane: ModelerPlane) -> Vec3? {
        var best: (Vec3, Double)?
        for run in edgeRuns {
            guard run.points.allSatisfy({ abs(plane.distance(to: $0)) < 1e-6 }) else { continue }
            for i in 0..<max(0, run.points.count - 1) {
                let a = run.points[i], b = run.points[i + 1]
                let ab = b - a
                let len2 = ab.dot(ab)
                let u = len2 > 0 ? max(0, min(1, (p - a).dot(ab) / len2)) : 0
                var q = a + ab * u
                if case .arc(let c, let axis, let r)? = body.edges[run.edge]?.curve {
                    let flat = (q - c) - axis * (q - c).dot(axis)
                    if flat.length > 0 { q = c + flat.normalized * r }
                }
                let d = (q - p).length
                if d <= within, d < (best?.1 ?? .infinity) { best = (q, d) }
            }
        }
        return best?.0
    }

    /// A flat face lying in `plane` that the run of points crosses.
    public func flatFace(on plane: ModelerPlane, containing points: [Vec3]) -> Int? {
        guard points.count >= 2 else { return nil }
        for id in planes.keys.sorted() {
            guard let fp = planes[id], fp.coincidence(with: plane), let face = body.faces[id] else { continue }
            let loops = face.loops.map { body.polygon(of: $0, detail: .coarse).map(fp.local) }
            guard let outer = loops.first else { continue }
            for i in 0..<(points.count - 1) {
                let m = fp.local((points[i] + points[i + 1]) * 0.5)
                if ModelerTriangulate.contains(outer, m, strictly: true),
                   !loops.dropFirst().contains(where: { ModelerTriangulate.contains($0, m, strictly: false) }) {
                    return id
                }
            }
        }
        return nil
    }

    /// The nearest face along `ray`, seen from either side.
    public func face(along ray: ModelerRay) -> (face: Int, t: Double)? {
        var best: (face: Int, t: Double)?
        for tri in triangles {
            guard let t = Self.hit(ray, tri.a, tri.b, tri.c), t < (best?.t ?? .infinity) else { continue }
            best = (tri.face, t)
        }
        return best
    }

    /// The nearest face along `ray`, or the ground where the ray meets it
    /// first; nil when it meets neither. Looking up from under the ground,
    /// which draws nothing from there, the model is seen through it, so a
    /// face wins.
    public func surface(along ray: ModelerRay) -> ModelerSurfaceHit? {
        let onFace = face(along: ray)
        let ground = ray.hit(.ground)
        if let onFace, ray.direction.y > 0 || onFace.t <= (ground ?? .infinity) + 1e-6 {
            let plane = planes[onFace.face]
            var point = ray.point(at: onFace.t)
            if let plane { point = plane.project(point) }
            return ModelerSurfaceHit(face: onFace.face, point: point, plane: plane)
        }
        guard let ground else { return nil }
        let p = ray.point(at: ground)
        return ModelerSurfaceHit(face: nil, point: Vec3(p.x, 0, p.z), plane: .ground)
    }

    /// Möller and Trumbore's ray and triangle test.
    static func hit(_ ray: ModelerRay, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Double? {
        let e1 = b - a, e2 = c - a
        let p = ray.direction.cross(e2)
        let det = e1.dot(p)
        guard abs(det) > 1e-14 else { return nil }
        let inv = 1 / det
        let s = ray.origin - a
        let u = s.dot(p) * inv
        guard u >= -1e-9, u <= 1 + 1e-9 else { return nil }
        let q = s.cross(e1)
        let v = ray.direction.dot(q) * inv
        guard v >= -1e-9, u + v <= 1 + 1e-9 else { return nil }
        let t = e2.dot(q) * inv
        return t > 1e-9 ? t : nil
    }
}

/// Snapping a point or a distance.
public enum ModelerSnap {
    /// `p` moved onto the nearest crossing of a grid `spacing` apart on
    /// `plane`, run along the plane's own across and up from where the
    /// origin falls on it. A spacing of 0 is no grid.
    public static func grid(_ p: Vec3, on plane: ModelerPlane, spacing: Double) -> Vec3 {
        guard spacing > 0, spacing.isFinite else { return p }
        let (across, up) = plane.drawingAxes
        let o = plane.project(.zero)
        let d = plane.project(p) - o
        let a = (d.dot(across) / spacing).rounded() * spacing
        let b = (d.dot(up) / spacing).rounded() * spacing
        return o + across * a + up * b
    }

    /// `d` to the nearest multiple of `spacing` (unchanged with no grid).
    public static func grid(_ d: Double, spacing: Double) -> Double {
        guard spacing > 0, spacing.isFinite else { return d }
        return (d / spacing).rounded() * spacing
    }

    /// How far along the line from `anchor` in the direction `normal` the
    /// pointer's ray passes nearest it; nil when the ray runs along it.
    public static func pullDistance(_ ray: ModelerRay, from anchor: Vec3, along normal: Vec3) -> Double? {
        let n = normal.normalized
        let w0 = anchor - ray.origin
        let b = n.dot(ray.direction)
        let denominator = 1 - b * b
        guard denominator > 1e-9 else { return nil }
        let d = n.dot(w0), e = ray.direction.dot(w0)
        return (b * e - d) / denominator
    }
}

extension ModelerSnap {
    /// The grid lines to show faintly while drawing on `plane`: a patch
    /// `reach` either way of `centre`, `spacing` apart, cut to `outline`
    /// (a face's outline, in order) when there is one, so the grid lies on
    /// the face and never across what stands in front of it.
    public static func gridLines(on plane: ModelerPlane, around centre: Vec3, spacing: Double, reach: Double,
                                 inside outline: [Vec3]?) -> [[Vec3]] {
        guard spacing > 0, reach > 0 else { return [] }
        let (across, up) = plane.drawingAxes
        let origin = grid(centre, on: plane, spacing: spacing)
        let n = min(Int((reach / spacing).rounded(.up)), 80)
        let r = Double(n) * spacing
        var segments: [(Vec3, Vec3)] = []
        for i in -n...n {
            let k = Double(i) * spacing
            segments.append((origin + across * k - up * r, origin + across * k + up * r))
            segments.append((origin + up * k - across * r, origin + up * k + across * r))
        }
        guard let outline, outline.count >= 3 else { return segments.map { [$0.0, $0.1] } }
        let flat = outline.map { p -> (Double, Double) in let d = p - origin; return (d.dot(across), d.dot(up)) }
        func local(_ p: Vec3) -> (Double, Double) { let d = p - origin; return (d.dot(across), d.dot(up)) }
        func inside(_ p: (Double, Double)) -> Bool {
            var odd = false
            var j = flat.count - 1
            for i in flat.indices {
                let a = flat[i], b = flat[j]
                if (a.1 > p.1) != (b.1 > p.1), p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 { odd.toggle() }
                j = i
            }
            return odd
        }
        var out: [[Vec3]] = []
        for (a, b) in segments {
            let pa = local(a), pb = local(b)
            var cuts: [Double] = [0, 1]
            var j = flat.count - 1
            for i in flat.indices {
                let c = flat[j], d = flat[i]
                j = i
                let rx = pb.0 - pa.0, ry = pb.1 - pa.1, sx = d.0 - c.0, sy = d.1 - c.1
                let den = rx * sy - ry * sx
                guard abs(den) > 1e-12 else { continue }
                let t = ((c.0 - pa.0) * sy - (c.1 - pa.1) * sx) / den
                let u = ((c.0 - pa.0) * ry - (c.1 - pa.1) * rx) / den
                if t > 0, t < 1, u >= 0, u <= 1 { cuts.append(t) }
            }
            cuts.sort()
            for k in 0..<(cuts.count - 1) where cuts[k + 1] - cuts[k] > 1e-9 {
                let m = (cuts[k] + cuts[k + 1]) / 2
                guard inside((pa.0 + (pb.0 - pa.0) * m, pa.1 + (pb.1 - pa.1) * m)) else { continue }
                out.append([a + (b - a) * cuts[k], a + (b - a) * cuts[k + 1]])
            }
        }
        return out
    }
}

// MARK: Typed sizes

/// Sizes typed while drawing: "2.5", "250cm", "3, 2", "3x2", "12in", "2'".
public enum ModelerTyped {
    static let units: [(String, Double)] = [
        ("mm", 0.001), ("cm", 0.01), ("km", 1000), ("m", 1), ("in", 0.0254), ("ft", 0.3048),
        ("\"", 0.0254), ("'", 0.3048),
    ]

    /// The sizes typed, in metres; nil when it does not read as sizes. A
    /// bare number is `bare` metres (the model's unit, `ModelerUnits`); a
    /// number with a unit of its own is in that unit.
    public static func values(_ text: String, bare: Double = 1) -> [Double]? {
        let unified = text.lowercased()
            .replacingOccurrences(of: "×", with: ",")
            .replacingOccurrences(of: "x", with: ",")
            .replacingOccurrences(of: ";", with: ",")
        let parts = unified.split(separator: ",", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var out: [Double] = []
        for raw in parts {
            var part = raw.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { return nil }
            if let feetAndInches = Self.feetAndInches(part) {
                out.append(feetAndInches)
                continue
            }
            var scale = bare
            for (unit, k) in units where part.hasSuffix(unit) {
                part = String(part.dropLast(unit.count)).trimmingCharacters(in: .whitespaces)
                scale = k
                break
            }
            guard let n = Self.amount(part) else { return nil }
            out.append(n * scale)
        }
        return out
    }

    /// A number as typed, with a fraction a builder writes: 2.5, -3,
    /// 1/2, 2 1/2; nil for anything else.
    static func amount(_ part: String) -> Double? {
        let words = part.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        func plain(_ w: String) -> Double? {
            guard !w.isEmpty, w.allSatisfy({ "0123456789.-+".contains($0) }), let n = Double(w), n.isFinite else { return nil }
            return n
        }
        func fraction(_ w: String) -> Double? {
            let p = w.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2, let a = plain(p[0]), let b = plain(p[1]), b != 0, a >= 0, b > 0 else { return nil }
            return a / b
        }
        switch words.count {
        case 1: return plain(words[0]) ?? fraction(words[0])
        case 2:
            guard let whole = plain(words[0]), let f = fraction(words[1]) else { return nil }
            return whole < 0 || words[0].hasPrefix("-") ? whole - f : whole + f
        default: return nil
        }
    }

    /// Feet and inches together, as a builder writes them: 1' 6", 1'6,
    /// 8' 2 1/2", in metres; nil for anything else.
    static func feetAndInches(_ part: String) -> Double? {
        let pieces = part.split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false)
        guard pieces.count == 2 else { return nil }
        var inches = pieces[1].trimmingCharacters(in: .whitespaces)
        guard !inches.isEmpty else { return nil }
        if inches.hasSuffix("\"") { inches = String(inches.dropLast()).trimmingCharacters(in: .whitespaces) }
        if inches.hasSuffix("in") { inches = String(inches.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        let feet = pieces[0].trimmingCharacters(in: .whitespaces)
        guard feet.allSatisfy({ "0123456789.-".contains($0) }), let f = Double(feet), f.isFinite,
              let i = amount(inches), i >= 0 else { return nil }
        return f < 0 || feet.hasPrefix("-") ? f * 0.3048 - i * 0.0254 : f * 0.3048 + i * 0.0254
    }

    /// A length in metres as the view shows it: "2.5 m", "1.235 m".
    public static func words(_ metres: Double) -> String {
        "\(number(metres)) m"
    }

    public static func number(_ v: Double) -> String {
        var s = String(format: "%.3f", (v * 1000).rounded() / 1000)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }
}

// MARK: Tools

/// The modelling view's tools. Each but Select has one letter, live only
/// in the modelling view; Space returns to Select.
public enum ModelerTool: String, CaseIterable, Hashable, Codable, Sendable {
    case select, line, rectangle, circle, pen, path, helix, pushPull, move, rotate, scale, offset, bevel, followPath, sculpt, eraser,
         tape, protractor, orbit, pan, zoom

    /// Shown on the tool bar. Orbit, Pan and Zoom are tools (O, H, Z, Edit >
    /// Tools, SketchUp's keys) but are about how you look at the model, which
    /// the tool bar never holds (UX-PATTERNS, the placement contract's
    /// viewport header row): the view cube, the gestures and the keys carry
    /// them.
    public var inToolBar: Bool { !movesTheView }

    /// Orbit, Pan or Zoom: a drag with it moves the view, not the model.
    public var movesTheView: Bool { self == .orbit || self == .pan || self == .zoom }

    /// The tooltip's second line, for a tool whose drag does more than one
    /// thing: how each gesture is reached.
    public var detail: String? {
        switch self {
        case .select: "Drag a box. \u{2303} drag or O orbits"
        case .orbit: "Drag turns. \u{21E7} drag pans"
        case .pan: "Drag slides the view"
        case .zoom: "Drag up moves in"
        case .bevel: "Drag an edge. \u{2325} Round or Bevel"
        case .sculpt: "Soft forms: balls and brushes"
        default: nil
        }
    }

    public var title: String {
        switch self {
        case .select: "Select"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .circle: "Circle"
        case .pen: "Pen"
        case .path: "Path"
        case .helix: "Helix"
        case .pushPull: "Push Pull"
        case .followPath: "Follow Path"
        case .move: "Move"
        case .rotate: "Rotate"
        case .scale: "Scale"
        case .offset: "Offset"
        case .bevel: "Bevel"
        case .sculpt: "Sculpt"
        case .eraser: "Eraser"
        case .tape: "Tape Measure"
        case .protractor: "Protractor"
        case .orbit: "Orbit"
        case .pan: "Pan"
        case .zoom: "Zoom"
        }
    }

    public var letter: Character? {
        switch self {
        case .select: nil
        case .line: "l"
        case .rectangle: "r"
        case .circle: "c"
        // Photoshop's P is SketchUp's Push Pull here (UX-PATTERNS §7); N
        // is free in SketchUp, in Photoshop and in the view.
        case .pen: "n"
        // SketchUp's A (its Arc, where a path's curves will be drawn); X
        // and U are free in SketchUp and in the view. Follow Me has no key
        // of its own there.
        case .path: "a"
        case .helix: "x"
        case .pushPull: "p"
        case .followPath: "u"
        // SketchUp's letters (UX-PATTERNS §7: Photoshop keeps M, Q and S on
        // the picture; the modelling view takes them while it is up).
        case .move: "m"
        case .rotate: "q"
        case .scale: "s"
        case .offset: "f"
        // Free in SketchUp (which needs a plug-in to bevel) and in the
        // view; Blender's bevel is Ctrl-B. Photoshop's B (Brush) keeps it on
        // the picture (UX-PATTERNS §7).
        case .bevel: "b"
        // Free in SketchUp and in the view; it swaps the bar for the
        // sculpting tools (`SculptTool`).
        case .sculpt: "k"
        case .eraser: "e"
        case .tape: "t"
        // SketchUp gives the protractor no key; D (degrees) is free in the
        // view and is never part of a typed size.
        case .protractor: "d"
        // SketchUp's O, H and Z, free in the view (Photoshop's H and Z,
        // Hand and Zoom, keep them on the picture).
        case .orbit: "o"
        case .pan: "h"
        case .zoom: "z"
        }
    }

    /// The key as a menu and a tooltip print it.
    public var keyName: String { letter.map { String($0).uppercased() } ?? "Space" }

    /// The tooltip: its title and its key.
    public var help: String { "\(title) (\(keyName))" }

    public var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .circle: "circle"
        case .pen: "pencil.and.outline"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .helix: "tornado"
        case .pushPull: "square.stack.3d.up"
        case .followPath: "point.forward.to.point.capsulepath"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: "rotate.right"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .offset: "square.dashed.inset.filled"
        case .bevel: "rectangle.roundedtop"
        case .sculpt: "hand.point.up.braille"
        case .eraser: "eraser"
        case .tape: "ruler"
        case .protractor: "angle"
        case .orbit: "rotate.3d"
        case .pan: "hand.raised"
        case .zoom: "magnifyingglass"
        }
    }

    public static func tool(forLetter letter: Character) -> ModelerTool? {
        allCases.first { $0.letter.map { String($0) == letter.lowercased() } ?? false }
    }
}

// MARK: What is being drawn

/// A shape or a push-pull under way.
public enum ModelerDraft: Hashable, Sendable {
    case rectangle(face: Int?, plane: ModelerPlane, from: Vec3, to: Vec3)
    case circle(face: Int?, plane: ModelerPlane, centre: Vec3, rim: Vec3)
    case pull(face: Int, anchor: Vec3, normal: Vec3, distance: Double)
    /// A run of lines: the corners clicked so far, and where the next one
    /// would go.
    case line(face: Int?, plane: ModelerPlane, points: [Vec3], to: Vec3)
    /// The tape measure, from an edge or a point to where the pointer is
    /// (`ModelerGuides.swift`).
    case tape(ModelerTapeStart, to: Vec3)
    /// Offset: a flat face's outline copied `distance` outside it (positive)
    /// or inside (negative), the copy as it would be drawn, and where the
    /// pointer is (`ModelerOffset.swift`).
    case offset(face: Int, plane: ModelerPlane, distance: Double, round: Bool, outline: [Vec3], to: Vec3)
    /// The protractor: its centre, the base direction once it is set (unit
    /// length, in the plane), and where the pointer is: on the base's line
    /// before it is set, at the angle the guide swings to after
    /// (`ModelerProtractor.swift`).
    case protractor(plane: ModelerPlane, centre: Vec3, base: Vec3?, to: Vec3)
    /// Move: from the point grabbed to where it goes; `plane` is the one
    /// through the grab it slides on when nothing else holds it.
    case move(grab: Vec3, plane: ModelerPlane, to: Vec3)
    /// Rotate: a protractor (centre, base once set, where the pointer is)
    /// that turns what is picked as it swings.
    case rotate(plane: ModelerPlane, centre: Vec3, base: Vec3?, to: Vec3)
    /// Scale: about `anchor` (the far side of what is picked, or its
    /// middle), the grabbed point pulled along the line from it, and the
    /// factors along x, y and z it scales by.
    case scale(anchor: Vec3, grab: Vec3, factors: Vec3)
    /// The Path tool: the face it began on and the way that face looks (its
    /// first run may stand square off it), the corners so far, and where the
    /// next would go (`ModelerSession+Path.swift`).
    case path(face: Int?, normal: Vec3?, points: [Vec3], to: Vec3)
    /// The Helix tool: the plane its axis stands up from, its centre, the
    /// rim once the radius is set, where the pointer is (the radius, then
    /// the rise), and the turns (negative turns the other way).
    case helix(plane: ModelerPlane, centre: Vec3, rim: Vec3?, to: Vec3, turns: Double)
    /// The Pen: Photonz's own Pen on a plane (`ModelerSession+Pen.swift`).
    case pen(ModelerPenDraft)
    /// A sweep's path point being moved with Select: the sweep, which point,
    /// the plane it moves on, from where to where.
    case reshape(sweep: Int, anchor: Int, plane: ModelerPlane, from: Vec3, to: Vec3)
    /// Divide: an edge, the pieces it is being cut into, and where the
    /// pointer meets it (`ModelerDivide.swift`).
    case divide(edge: Int, count: Int, to: Vec3)
    /// Bevel: edges being softened (`ModelerSession+Bevel.swift`).
    case bevel(ModelerBevelDraft)
    /// Shell: the faces it leaves open, the plane of the one the pointer is
    /// read on, the wall's thickness (in, or out below 0) and where the
    /// pointer is (`ModelerSession+Finish.swift`).
    case shell(open: [Int], plane: ModelerPlane, thickness: Double, to: Vec3)

    /// A rectangle's two sides along its plane's across and up, signed the
    /// way it was pulled.
    var sides: (Double, Double) {
        guard case .rectangle(_, let plane, let a, let b) = self else { return (0, 0) }
        let (across, up) = plane.drawingAxes
        return ((b - a).dot(across), (b - a).dot(up))
    }

    /// The outline to draw while it is under way, closed.
    public var outline: [Vec3] {
        switch self {
        case .rectangle(_, let plane, let a, _):
            let (across, up) = plane.drawingAxes
            let (w, h) = sides
            return [a, a + across * w, a + across * w + up * h, a + up * h, a]
        case .circle(_, let plane, let c, let rim):
            let r = (rim - c).length
            let (across, up) = plane.drawingAxes
            return (0...96).map { i in
                let t = Double(i) / 96 * 2 * .pi
                return c + across * (cos(t) * r) + up * (sin(t) * r)
            }
        case .pull:
            return []
        case .line(_, _, let points, let to):
            return points + [to]
        case .tape(let start, let to):
            return [start.foot(of: to), to]
        case .offset(_, _, _, _, let outline, _):
            return outline
        case .protractor(_, let centre, let base, let to), .rotate(_, let centre, let base, let to):
            // The base being set; after, the view draws the dial and wedge.
            return base == nil ? [centre, to] : []
        case .move(let grab, _, let to):
            return [grab, to]
        case .scale(let anchor, let grab, let f):
            return [anchor, anchor + ModelerMotion.stretch(grab - anchor, f)]
        case .path(_, _, let points, let to):
            return points + [to]
        case .helix(let plane, let centre, let rim, let to, let turns):
            guard let rim else {
                let r = (to - centre).length
                return (0...96).map { i in
                    let t = Double(i) / 96 * 2 * .pi
                    return centre + plane.u * (cos(t) * r) + plane.v * (sin(t) * r)
                }
            }
            let rise = (to - centre).dot(plane.normal)
            guard let path = ModelerDraft.helixPath(plane: plane, centre: centre, rim: rim, rise: rise, turns: turns) else {
                return [centre, rim]
            }
            return path.joints(detail: .coarse).points
        case .pen(let d):
            return d.outline
        case .reshape(_, _, _, let from, let to):
            return [from, to]
        case .divide:
            // The view draws its points (`ModelerSession.divisionPreview`).
            return []
        case .bevel(let d):
            // The preview body is the picture; the handle runs in from the edge.
            return [d.anchor, d.to]
        case .shell:
            // The preview body is the picture.
            return []
        }
    }

    /// A protractor or Rotate's dial: its plane, centre, base and where the
    /// pointer is.
    public var dial: (plane: ModelerPlane, centre: Vec3, base: Vec3?, to: Vec3)? {
        switch self {
        case .protractor(let plane, let centre, let base, let to), .rotate(let plane, let centre, let base, let to):
            return (plane, centre, base, to)
        default:
            return nil
        }
    }

    /// The protractor's swing from its base, in degrees (-180 to 180); nil
    /// before the base is set or for any other draft.
    public var protractorAngle: Double? {
        guard let (plane, centre, base, to) = dial, let base, (to - centre).length > 1e-9 else { return nil }
        return ModelerProtractor.degrees(from: base, to: (to - centre).normalized, plane: plane)
    }

    /// The measurement shown beside it, in the model's units.
    public func readout(_ units: ModelerUnits = ModelerUnits()) -> String {
        switch self {
        case .rectangle:
            let (w, h) = sides
            return units.words([abs(w), abs(h)], separator: " × ")
        case .circle(_, _, let c, let rim):
            return "r \(units.words((rim - c).length))"
        case .pull(_, _, _, let d):
            return units.words(d)
        case .line(_, _, let points, let to):
            return units.words(((points.last ?? to) - to).length)
        case .tape(let start, let to):
            return units.words((to - start.foot(of: to)).length)
        case .offset(_, _, let d, _, _, _):
            return units.words(abs(d)) + (d < 0 ? " in" : " out")
        case .protractor, .rotate:
            return protractorAngle.map(ModelerAngle.words) ?? ""
        case .move(let grab, _, let to):
            return units.words((to - grab).length)
        case .scale(_, _, let f):
            return ModelerDraft.factorWords(f)
        case .path(_, _, let points, let to):
            return units.words(((points.last ?? to) - to).length)
        case .helix(let plane, let centre, let rim, let to, let turns):
            guard rim != nil else { return "r \(units.words((to - centre).length))" }
            let n = ModelerTyped.number(abs(turns))
            return units.words((to - centre).dot(plane.normal)) + ", \(n) turn\(abs(turns) == 1 ? "" : "s")"
                + (turns < 0 ? " left" : "")
        case .pen(let d):
            guard let last = d.pen.anchors.last else { return "" }
            return units.words((d.world(last.point) - d.to).length)
        case .reshape(_, _, _, let from, let to):
            return units.words((to - from).length)
        case .divide(_, let n, _):
            return "\(n) segments"
        case .bevel(let d):
            if let most = d.largest { return units.words(most) + " max" }
            return units.words(d.softening.size)
        case .shell(_, _, let t, _):
            return units.words(abs(t)) + (t < 0 ? " out" : " in")
        }
    }

    /// The same draft at the sizes typed, kept going the way it was going.
    func sized(_ values: [Double]) -> ModelerDraft {
        guard let first = values.first else { return self }
        func signed(_ v: Double, like s: Double) -> Double { s < 0 && v > 0 ? -v : v }
        switch self {
        case .rectangle(let face, let plane, let a, _):
            let (across, up) = plane.drawingAxes
            let (w, h) = sides
            let w2 = signed(first, like: w)
            let h2 = values.count > 1 ? signed(values[1], like: h) : h
            return .rectangle(face: face, plane: plane, from: a, to: a + across * w2 + up * h2)
        case .circle(let face, let plane, let c, let rim):
            let (across, _) = plane.drawingAxes
            let dir = (rim - c).length > 1e-9 ? (rim - c).normalized : across
            return .circle(face: face, plane: plane, centre: c, rim: c + dir * abs(first))
        case .pull(let face, let anchor, let normal, let d):
            return .pull(face: face, anchor: anchor, normal: normal, distance: signed(first, like: d))
        case .line(let face, let plane, let points, let to):
            guard let last = points.last else { return self }
            let dir = (to - last).length > 1e-9 ? (to - last).normalized : plane.drawingAxes.across
            return .line(face: face, plane: plane, points: points, to: last + dir * abs(first))
        case .tape(let start, let to):
            // The same way it was going, that far.
            let foot = start.foot(of: to)
            guard (to - foot).length > 1e-9 else { return self }
            return .tape(start, to: foot + (to - foot).normalized * abs(first))
        case .offset(let face, let plane, let d, let round, let outline, let to):
            // The way the pointer went; inside before it has gone either way.
            return .offset(face: face, plane: plane, distance: signed(first, like: d == 0 ? -1 : d), round: round,
                           outline: outline, to: to)
        case .bevel(var d):
            d.softening.size = abs(first)
            d.to = d.anchor + d.inward * d.depth(of: abs(first))
            return .bevel(d)
        case .shell(let open, let plane, let t, let to):
            return .shell(open: open, plane: plane, thickness: signed(first, like: t), to: to)
        case .protractor, .rotate, .scale, .divide:
            // An angle, a factor or a count, not a length: `ModelerSession`
            // reads it (`ModelerSession+Typed.swift`).
            return self
        case .move(let grab, let plane, let to):
            let dir = (to - grab).length > 1e-9 ? (to - grab).normalized : plane.u
            return .move(grab: grab, plane: plane, to: grab + dir * abs(first))
        case .path(let face, let normal, let points, let to):
            guard let last = points.last else { return self }
            let dir = (to - last).length > 1e-9 ? (to - last).normalized : normal ?? Vec3(1, 0, 0)
            return .path(face: face, normal: normal, points: points, to: last + dir * abs(first))
        case .helix(let plane, let centre, let rim, let to, let turns):
            guard let rim else {
                let dir = (to - centre).length > 1e-9 ? (to - centre).normalized : plane.u
                return .helix(plane: plane, centre: centre, rim: nil, to: centre + dir * abs(first), turns: turns)
            }
            // The rise (a minus goes down), then the turns (a minus turns left).
            let newTurns = values.count > 1 && values[1] != 0 ? values[1] : turns
            return .helix(plane: plane, centre: centre, rim: rim, to: rim + plane.normal * first, turns: newTurns)
        case .pen:
            return self
        case .reshape(let id, let k, let plane, let from, let to):
            let dir = (to - from).length > 1e-9 ? (to - from).normalized : plane.u
            return .reshape(sweep: id, anchor: k, plane: plane, from: from, to: from + dir * abs(first))
        }
    }

    /// The steps it makes; nil while it has no size.
    func steps(copyFace: Bool) -> [ModelerStep]? {
        let tiny = ModelerBody.tolerance * 100
        switch self {
        case .rectangle(let face, let plane, let a, _):
            let (across, up) = plane.drawingAxes
            let (w, h) = sides
            guard abs(w) > tiny, abs(h) > tiny else { return nil }
            if face == nil, abs(plane.normal.y) < 0.999 {
                // Stood upright off any face (an arrow key): a shape standing
                // where it was drawn, as the Pen's.
                let corners = [a, a + across * w, a + across * w + up * h, a + up * h]
                return [.drawPath(ModelerSweepPath(start: a, segments: corners.dropFirst().map { .line(to: $0) } + [.line(to: a)],
                                                   closed: true))]
            }
            let centre = a + across * (w / 2) + up * (h / 2)
            return [.draw(.rectangle(center: centre, width: abs(w), height: abs(h)), on: face.map { .id($0) })]
        case .circle(let face, let plane, let c, let rim):
            let r = (rim - c).length
            guard r > tiny else { return nil }
            if face == nil, abs(plane.normal.y) < 0.999 {
                // Stood upright off any face: a round shape standing there.
                let d = (rim - c) * (1 / r), e = plane.normal.cross(d).normalized
                return [.drawPath(ModelerSweepPath(start: c + d * r, segments: [
                    .arc(through: c + e * r, to: c - d * r), .arc(through: c - e * r, to: c + d * r),
                ], closed: true))]
            }
            return [.draw(.circle(center: c, radius: r), on: face.map { .id($0) })]
        case .pull(let face, _, _, let d):
            guard abs(d) > tiny else { return nil }
            return [.pushPull(.id(face), by: d, newFace: copyFace)]
        case .offset(let face, _, let d, let round, _, _):
            guard abs(d) > tiny else { return nil }
            return [.offset(.id(face), by: d, round: round)]
        case .bevel(let d):
            var s = d.softening
            if let most = d.largest { s.size = min(s.size, most) }
            guard s.size > tiny else { return nil }
            return [.soften(.ids(d.edges), s)]
        case .shell(let open, _, let t, _):
            guard abs(t) > tiny else { return nil }
            return [.finish(.shell(open: open.map { .id($0) }, thickness: t))]
        case .line, .tape, .protractor, .move, .rotate, .scale, .path, .helix, .pen, .reshape, .divide:
            // A line lands as it is clicked (`ModelerSession.click`); the
            // tape and the protractor lay a guide, which is no step of the
            // body.
            return nil
        }
    }
}

// MARK: The session

/// One sitting in the modelling view: the body as it is, the tool in hand,
/// the camera, and whatever is being drawn.
public struct ModelerSession: Sendable {
    public private(set) var body: ModelerBody
    public private(set) var picker: ModelerPicker
    /// The model's other parts round the body (`setSurroundings`): drawn
    /// on and snapped to, never changed.
    public internal(set) var surroundings: ModelerPicker?
    /// The plane of the other part's face the shape under way began on; its
    /// face lands in the air there (`ModelerSession+Surroundings.swift`).
    var airPlane: ModelerPlane?
    /// The pointer is over one of the other parts' faces, nearer than
    /// anything of the body.
    var hoverOnSurroundings = false
    public private(set) var tool: ModelerTool
    public var camera: ModelerCamera
    /// The grid's spacing in metres; 0 is no grid.
    public var grid: Double = 0.25
    /// The unit sizes are read and typed in (`ModelerUnits`); the grid
    /// follows it.
    public var units = ModelerUnits() {
        didSet {
            if units.unit != oldValue.unit { grid = units.grid }
            retype()
        }
    }
    /// Option held: a push-pull copies the face out and leaves its outline.
    public var copyFace = false
    /// Push Pull leaves the old outline as a seam without Option held (Model
    /// ▸ Shape ▸ Leave the Outline), until another tool is taken up.
    public internal(set) var leavesOutline = false
    /// Faces hide nothing from the pointer (X-ray, Wireframe:
    /// `ModelerDisplay.picksThroughFaces`): an edge behind one can be picked.
    public var seesThrough = false
    public internal(set) var draft: ModelerDraft?
    public internal(set) var typed = "" {
        didSet { if typed.isEmpty { (pointed, refusedSteps, typedMost, typedReads, owesTyped) = (nil, nil, nil, false, false) } }
    }
    /// What the pointer had drawn when a size began to be typed, whether what
    /// is typed reads as one, the most of it that goes when that is less, and
    /// the steps it makes when the kernel refuses them
    /// (`ModelerSession+Typed.swift`).
    var pointed: ModelerPointed?
    var typedReads = false
    /// The view works a typed size out off the main thread on a big model
    /// (`typedToWork`); without it every size is worked out as it is typed.
    public var worksTypedAhead = false
    var facesWorkedAtOnce = Self.facesWorkedInTheKey
    var owesTyped = false
    var typedStamp = 0
    var typedMost: Double?
    var refusedSteps: [ModelerStep]?
    /// Why what is in hand would not land where it is now, or why the last
    /// press started nothing; nil when there is nothing to say
    /// (`ModelerSession+Refusal.swift`).
    public internal(set) var refusal: String?
    /// A push or a pull dragged past where it can go, drawn where it stops.
    var pullIsHeld = false
    /// The press that started nothing: the face it was on, and whether a
    /// size is being typed for it all the same.
    var refusedPress: ModelerRefusedPress?
    /// Where the pointer was last followed to.
    var followed: ModelerRay?
    public internal(set) var hover: ModelerSurfaceHit?
    /// With the Eraser, the edge under the pointer.
    public internal(set) var hoverEdge: Int?
    /// With the Eraser or Follow Path, the drawn path under the pointer.
    public private(set) var hoverPath: Int?
    /// With Follow Path, when the path under the pointer would be refused
    /// because it runs along a shape it would blend (`followRefusal`):
    /// which shape, and where, marked before the click.
    public private(set) var followRefused: ModelerFollowRefusal?
    /// How Follow Path holds the profile: level (a handrail stays upright)
    /// or turning with the path (a banked tube). Option tapped with Follow
    /// Path in hand, or Model ▸ Shape ▸ Keep Level, switches it.
    public internal(set) var sweepHold: ModelerSweepHold = .level
    /// With Select, the sweep under the pointer and the point of its path
    /// a press would move (`ModelerSession+Pen.swift`).
    public internal(set) var hoverSweep: Int?
    public internal(set) var hoverJoint: ModelerSweepJoint?
    /// Smooth objects' cages kept for picking (`ModelerCagePicking.swift`).
    public internal(set) var cagePicker: ModelerCagePicker
    /// What Select has picked of a smooth object's cage; kept apart from
    /// `picks`, and never both at once (`ModelerSession+Cage.swift`).
    public internal(set) var cagePick: ModelerCagePick? {
        didSet { if cagePick != nil { skinPick = nil } }
    }
    /// With Select, the part of a cage a press would pick and drag.
    public internal(set) var hoverCage: ModelerCageHit?
    /// The cage pick Move, Rotate, Scale or Select's drag is moving.
    public internal(set) var movingCage: ModelerCagePick?
    /// Curves and surfaces kept for picking, and what Select has picked of
    /// them; never both at once with `picks` or `cagePick`
    /// (`ModelerSession+Skin.swift`).
    public internal(set) var skinPicker: ModelerSkinPicker
    public internal(set) var skinPick: ModelerSkinPick?
    public internal(set) var hoverSkin: ModelerSkinHit?
    /// The curves Move, Rotate, Scale or Select's drag is moving.
    public internal(set) var movingSkin: ModelerSkinPick?
    var grabsSkin: Bool {
        switch hoverSkin?.part {
        case .point?, .curve(.path)?: true
        default: false
        }
    }
    /// A loop cut under way: the edge it cuts across and how many rings.
    public internal(set) var cageLoopCut: ModelerCageLoopCut?
    /// An Extrude, Inset, Slide or Crease following the pointer
    /// (`ModelerSession+CagePull.swift`).
    public internal(set) var cagePull: ModelerCagePull?
    /// What to pick once the step just handed back lands.
    var cagePickAfter: ModelerCagePick?
    /// A cage command is under way: the next click, Return or number is its.
    public var cageCommandUnderWay: Bool { cageLoopCut != nil || cagePull != nil || ask != nil }
    /// Cut Panel, Soften Edge or Thicken shown with its number, waiting for
    /// another or for Return (`ModelerSession+Ask.swift`).
    public internal(set) var ask: ModelerAsk?
    /// The panels there were when the cut just handed back was asked for, so
    /// the ones it makes can be picked.
    var panelsBeforeCut: Set<Int>?
    /// The axis an arrow key stood the Pen's plane across before its first
    /// point (SketchUp's arrow keys on its drawing tools): the next shape is
    /// drawn upright, square to it, through wherever it starts. Kept from
    /// shape to shape until the arrow is pressed again or the tool changes.
    public internal(set) var penStandsAcross: ModelerAxis?
    /// A line segment just landed without closing anything: the line goes on
    /// from its end once the body comes back (`replaceBody`).
    var lineCarriesOn: (base: ModelerLineBase, from: Vec3)?
    /// The plane the line under way began on, which it is drawn on again
    /// when the pointer leaves the faces it starts from
    /// (`ModelerLineSnap.swift`).
    var lineBase: ModelerLineBase?
    /// A shape picked as Follow Path's profile (a drawn closed flat path).
    public internal(set) var profileShape: Int?
    /// The view's height in points, for the pen's screen-sized reach.
    public var viewHeight: Double = 600
    /// Shift is down: the pen holds its point or handle to 45 degrees.
    public internal(set) var shiftHeld = false
    /// The turns a new helix makes until others are typed.
    public internal(set) var helixTurns = 2.0
    /// With the Line, where a click would put the first corner (snapped).
    public private(set) var hoverPoint: Vec3?
    /// What the point being drawn (or about to be) snapped to, for the view
    /// to show: a corner, a middle, an axis (`ModelerInference`).
    public internal(set) var inference: ModelerInference?
    /// A direction held while a line is drawn: an arrow key's axis, or the
    /// way it pointed when Shift went down.
    public internal(set) var lock: ModelerLock?
    /// The body as the push-pull under way would leave it.
    public internal(set) var preview: ModelerBody?
    /// The last push-pull's distance, which a double click repeats.
    public private(set) var lastPull: Double?
    /// The last offset's distance, which a double click repeats.
    public private(set) var lastOffset: Double?
    /// Bevel's shape (Option switches it while Bevel is in hand), its steps
    /// and profile, kept from one bevel to the next.
    public internal(set) var bevelShape: ModelerSoftening.Shape = .round
    public internal(set) var bevelSegments: Int?
    public internal(set) var bevelProfile: Double = ModelerSoftening.defaultProfile
    /// The last bevel, which a double click repeats.
    public internal(set) var lastBevel: ModelerSoftening?
    /// Offset rounds every corner (its options, Option tapped, or Model ▸
    /// Shape ▸ Round Corners); kept from one offset to the next, as SketchUp
    /// keeps a tool's toggles.
    public internal(set) var roundsCorners = false
    /// The radius those corners were set to; nil follows the distance.
    public internal(set) var cornerRadius: Double?
    /// The radius the copy being drawn came out with; nil with sharp corners.
    public internal(set) var offsetCorner: ModelerOffsetCorner?
    /// A distance and a size set in the tool's options with nothing under way,
    /// for the next press.
    var nextOffset: Double?
    var nextBevel: Double?
    /// The size being drawn was set in the options: it no longer follows the
    /// pointer (`ModelerSession+Options.swift`).
    public internal(set) var holdsSize = false
    /// The pointer is over the options: what is being drawn waits.
    var waits = false
    /// Which loop the offset under way copies: 0 the face's outline, else
    /// that hole of it (a picked loop round a hole).
    public internal(set) var offsetHole = 0
    /// What lies round the loop being copied outward, found once for each
    /// (a big model has many faces to look through).
    var offsetGround: (face: Int, hole: Int, ground: ModelerBody.OffsetGround)?
    /// Everything Select has picked, in the order it was picked: what Frame
    /// Selection frames (`ModelerPicking`).
    public internal(set) var picks: [ModelerPick] = [] {
        didSet {
            if !picks.isEmpty { skinPick = nil }
            if !pickedParts.isEmpty { pickedParts = pickedParts.filter { picks.contains($0.key) } }
            if let ask = sharpAsk, !ask.picks.isSubset(of: picks) { sharpAsk = nil }
        }
    }
    /// What Make Sharp asked to have picked too (`ModelerSession+Sharp.swift`).
    var sharpAsk: SharpAsk?
    /// On a softened body, which pieces of it each picked edge was picked
    /// by: lines of its round, its strip, or a corner patch. The pick is
    /// the edge (so the round stays editable as one thing); this is what is
    /// lit and what the panel reads. An edge picked any other way has none.
    public internal(set) var pickedParts: [ModelerPick: Set<ModelerSoftPart>] = [:]
    /// The last thing picked: what the panel tells of when it is alone.
    public var picked: ModelerPick? { picks.last }
    /// Select picks only this kind (keys 1, 2, 3); nil picks an edge, else
    /// a face, as SketchUp's Select does.
    public private(set) var pickMode: ModelerPickKind?
    /// In a pick mode, what a click would pick now: lit on the pointer's way.
    public private(set) var hoverPick: ModelerPick?
    /// The piece of a softened body `hoverPick` is under the pointer by.
    public private(set) var hoverPart: ModelerSoftPart?
    /// With nothing picked, what a press of Bevel, Move, Rotate or Scale
    /// would take, lit on the pointer's way (`ModelerSession+Refusal.swift`).
    public internal(set) var wouldTake: [ModelerPick] = []
    /// The face `wouldTake` was worked out for, not to do it again on it.
    var wouldTakeFace: Int?
    /// The guides laid with the tape measure, kept with the model
    /// (`ModeledSolid.guides`).
    public private(set) var guides: [ModelerGuide] = []
    /// Guides are drawn and drawn to; hidden, they are neither.
    public var showsGuides = true
    /// The tape's last point-to-point measurement, while a typed length
    /// could resize the model to it (`ModelerGuides.swift`).
    public internal(set) var measured: ModelerMeasure?
    /// The guide Select last clicked, by its place in `guides`: what Delete
    /// takes.
    public internal(set) var pickedGuide: Int?
    var pressedAt: CGPoint?
    var dragged = false
    /// What Move, Rotate or Scale is moving: the pick when it pressed, else
    /// what was under the pointer.
    public internal(set) var moving: [ModelerPick] = []
    /// The copy Move or Rotate just made with Option, which typing x5 or /5
    /// then repeats (`ModelerSession+Move.swift`).
    public internal(set) var lastCopy: ModelerCopyMade?

    /// How far the pointer moves before a press is a drag, in points.
    public static let dragSlop = 4.0

    public init(body: ModelerBody, guides: [ModelerGuide] = []) {
        self.body = body
        self.guides = guides.map(\.normalized)
        picker = ModelerPicker(body)
        cagePicker = ModelerCagePicker(body)
        skinPicker = ModelerSkinPicker(body)
        // An empty model starts with a shape to draw; a made one with Select.
        tool = body.faces.isEmpty && body.skins == nil ? .rectangle : .select
        if let (lo, hi) = body.bounds() {
            camera = .framing(lo, hi)
        } else {
            camera = .start
        }
    }

    /// The body after a step landed (or an undo), kept from now on.
    public mutating func replaceBody(_ body: ModelerBody) {
        offsetGround = nil
        sharpAsk = nil
        // The pick follows what it was across the edit: a push can make a
        // stretched edge again under a new number (`ModelerPickFacts.following`).
        var kept: [ModelerPick] = []
        for pick in picks {
            if let now = ModelerPickFacts.following(pick, from: self.body, to: body), !kept.contains(now) { kept.append(now) }
        }
        let parts = pickedParts
        picks = kept
        pickedParts = parts.filter { kept.contains($0.key) }
        if var made = lastCopy {
            made.picks = made.picks.compactMap { ModelerPickFacts.following($0, from: self.body, to: body) }
            lastCopy = made.picks.isEmpty ? nil : made
        }
        moving = []
        let carriesOn = lineCarriesOn
        lineCarriesOn = nil
        self.body = body
        picker = ModelerPicker(body)
        settlePicks()
        cagePicker = ModelerCagePicker(body)
        skinPicker = ModelerSkinPicker(body)
        skinPick = skinPick.flatMap { fitting($0, body) }
        hoverSkin = nil
        movingSkin = nil
        cagePick = (cagePickAfter ?? cagePick).flatMap { pick in body.cages?[pick.cage].flatMap(pick.fitting) }
        if deletingCagePick { cagePick = nil }
        deletingCagePick = false
        cagePickAfter = nil
        hoverCage = nil
        cagePull = nil
        ask = nil
        pickNewPanels()
        draft = nil
        holdsSize = false
        waits = false
        preview = nil
        typed = ""
        if let face = hover?.face, body.faces[face] == nil { hover = nil }
        hoverEdge = nil
        hoverPick = nil
        (wouldTake, wouldTakeFace) = ([], nil)
        picks.removeAll { pick in
            switch pick {
            case .face(let id): body.faces[id] == nil
            case .edge(let id): body.edges[id] == nil
            case .vertex(let id): body.vertices[id] == nil
            case .roundPoint(let point): body.vertices[point.corner] == nil
            }
        }
        if let c = carriesOn, tool == .line {
            var base = c.base
            base.face = base.face.flatMap { body.faces[$0] != nil ? $0 : nil }
            lineBase = base
            draft = .line(face: base.face, plane: base.plane, points: [c.from], to: c.from)
        }
    }

    /// Select's click: picks the edge the ray passes nearest, else the face
    /// it lands on, else nothing; in a pick mode only that kind. Shift adds
    /// to the pick and Command takes away (`change`). Any other tool in hand
    /// leaves the pick be.
    public mutating func pick(_ ray: ModelerRay, _ change: ModelerPickChange = .replace) {
        guard tool == .select else { return }
        if change == .replace, let piece = askedPiece(under: ray) { return take(picker.surface(piece), .add) }
        if pickCage(ray, change) { return }
        if pickSkin(ray, change) { return }
        if pickMode == nil, change == .replace, picker.edge(along: ray, throughFaces: seesThrough) == nil,
           showsGuides, let guide = ModelerPicker.guide(along: ray, in: guides),
           seesThrough || guide.t <= (picker.face(along: ray)?.t ?? .infinity) * 1.01 + 1e-6 {
            // A guide on its own: in front of the face, or on it.
            picks = []
            pickedGuide = guide.index
            return
        }
        pickedGuide = nil
        take(seen(under: ray), change)
    }

    /// What a click picks under the ray, with the piece of a softened body
    /// it was picked by: a round's line picks that line's round, its strip
    /// the round, and a corner patch every round meeting there.
    public func seen(under ray: ModelerRay) -> [ModelerSeen] {
        guard picker.soft != nil else { return under(ray).map { [ModelerSeen($0)] } ?? [] }
        if pickMode == .vertex { return under(ray).map { [ModelerSeen($0)] } ?? [] }
        if pickMode != .face, let found = picker.line(along: ray, throughFaces: seesThrough), let one = ModelerSeen(line: found.line.part) {
            return [one]
        }
        if let tri = picker.softPiece(along: ray), let part: ModelerSoftPart = tri.edge.map({ .round(edge: $0) }) ?? tri.corner.map({ .corner(vertex: $0) }) {
            return picker.surface(part)
        }
        return pickMode == .edge ? [] : picker.face(along: ray).map { [ModelerSeen(.face($0.face))] } ?? []
    }

    /// The picks as they are drawn: on a softened body the lines the round
    /// is drawn with, never the sharp edge it replaced. While a change is
    /// previewed, on the preview.
    public func pickMarks() -> ModelerPickMarks {
        if let preview {
            let soft = preview.softenings?.isEmpty == false ? preview.softened(detail: .standard) : nil
            return ModelerPickMarks(picks, parts: pickedParts, in: preview, soft: soft)
        }
        return ModelerPickMarks(picks, parts: pickedParts, in: picker.body, soft: picker.soft)
    }

    /// An edge as it is drawn: cut back where it meets a round, or a
    /// softened edge's round outline; never the sharp corner a round
    /// replaced.
    public func seenRuns(ofEdge edge: Int) -> [[Vec3]] {
        ModelerPickMarks([.edge(edge)], in: picker.body, soft: picker.soft).edges
    }

    /// The pick under the pointer in a pick mode, as it is drawn.
    public func hoverMarks() -> ModelerPickMarks? {
        if !wouldTake.isEmpty, draft == nil { return ModelerPickMarks(wouldTake, in: picker.body, soft: picker.soft) }
        return hoverPick.map { pick in
            ModelerPickMarks([pick], parts: hoverPart.map { [pick: [$0]] } ?? [:], in: picker.body, soft: picker.soft)
        }
    }

    /// What the panel says about the picks.
    public var pickFacts: ModelerPickFacts.Facts {
        ModelerPickFacts.facts(of: picks, parts: pickedParts, in: picker, mode: pickMode)
    }

    /// What a click picks under the ray, by the pick mode.
    public func under(_ ray: ModelerRay) -> ModelerPick? {
        switch pickMode {
        case .vertex?:
            return picker.point(along: ray, throughFaces: seesThrough)
        case .edge?:
            if let edge = picker.edge(along: ray, throughFaces: seesThrough) { return .edge(edge.edge) }
            return picker.softEdge(along: ray).map { .edge($0.edge) }
        case .face?:
            if let round = picker.softEdge(along: ray) { return .edge(round.edge) }
            return picker.face(along: ray).map { .face($0.face) }
        case nil:
            if let edge = picker.edge(along: ray, throughFaces: seesThrough) { return .edge(edge.edge) }
            // A softened edge's round picks that edge, so it can be changed.
            if let round = picker.softEdge(along: ray) { return .edge(round.edge) }
            return picker.face(along: ray).map { .face($0.face) }
        }
    }

    /// Select's double click: an edge's loop, or a face with its edges
    /// (`ModelerPicking.loop`); in a pick mode, as that kind.
    public mutating func pickLoop(_ ray: ModelerRay, _ change: ModelerPickChange = .replace) {
        guard tool == .select else { return }
        if pickCageLoop(ray, change) { return }
        pickedGuide = nil
        take(picker.soft == nil ? loop(under: ray).map { ModelerSeen($0) } : seenLoop(under: ray), change)
    }

    private func loop(under ray: ModelerRay) -> [ModelerPick] {
        let hit = picker.face(along: ray)
        let point = pickMode == .vertex ? picker.point(along: ray, throughFaces: seesThrough) : nil
        var found: [ModelerPick]
        if pickMode != .face, point == nil, let edge = picker.edge(along: ray, throughFaces: seesThrough) {
            let near = hit?.face ?? facing(edge.edge, ray)
            found = ModelerPicking.loop(from: edge.edge, near: near, in: body).map { .edge($0) }
        } else if case .vertex(let v)? = point {
            // A corner: the loop round the face under it, else the corner.
            let face = hit.flatMap { ModelerPicking.vertices(of: $0.face, in: body).contains(v) ? $0.face : nil }
            found = face.map { [.face($0)] } ?? [.vertex(v)]
        } else if let face = hit?.face {
            found = [.face(face)] + body.withoutSeams(ModelerPickFacts.edges(of: face, in: body).sorted()).map { .edge($0) }
        } else {
            found = []
        }
        if let mode = pickMode { found = ModelerPicking.convert(found, to: mode, in: body) }
        return found
    }

    /// The same on a softened body, along the lines it is drawn with.
    private func seenLoop(under ray: ModelerRay) -> [ModelerSeen] {
        let strip = picker.softPiece(along: ray), face = strip == nil ? picker.face(along: ray)?.face : nil
        let point = pickMode == .vertex ? picker.point(along: ray, throughFaces: seesThrough) : nil
        func outlined(_ face: Int) -> [ModelerSeen] {
            [ModelerSeen(.face(face))] + picker.seenOutline(of: face).flatMap { $0 }.compactMap(ModelerSeen.init(line:))
        }
        var found: [ModelerSeen]
        if pickMode != .face, point == nil, let line = picker.line(along: ray, throughFaces: seesThrough)?.line.part {
            let near = face ?? line.edge.flatMap { facing($0, ray) }
            found = picker.seenLoop(from: line, near: near).compactMap(ModelerSeen.init(line:))
        } else if let point {
            let round = face.map(outlined) ?? []
            found = picker.convert(round, to: .vertex).contains(ModelerSeen(point)) ? round : [ModelerSeen(point)]
        } else if let edge = strip?.edge {
            found = [ModelerSeen(.edge(edge), .round(edge: edge))] + (picker.roundLines[edge] ?? []).compactMap(ModelerSeen.init(line:))
        } else if let corner = strip?.corner {
            found = picker.surface(.corner(vertex: corner))
        } else {
            found = face.map(outlined) ?? []
        }
        if let mode = pickMode { found = picker.convert(found, to: mode) }
        return found
    }

    /// Select's triple click: everything joined to what is under the ray.
    public mutating func pickConnected(_ ray: ModelerRay, _ change: ModelerPickChange = .replace) {
        guard tool == .select else { return }
        pickedGuide = nil
        let seed = under(ray) ?? picker.face(along: ray).map { .face($0.face) }
        guard let seed else {
            if change == .replace { picks = [] }
            return
        }
        pickJoined(to: seed, change)
    }

    /// Pick Whole Solid: everything joined to what was picked last, as a
    /// triple click does. False with nothing of a solid picked.
    @discardableResult
    public mutating func pickWholeSolid() -> Bool {
        guard let seed = picks.last else { return false }
        if tool != .select { setTool(.select) }
        pickJoined(to: seed, .replace)
        return true
    }

    private mutating func pickJoined(to seed: ModelerPick, _ change: ModelerPickChange) {
        let all = ModelerPicking.connected(to: seed, in: body)
        guard picker.soft == nil else {
            take(picker.everything(vertices: all.vertices, edges: all.edges, faces: all.faces, as: pickMode), change)
            return
        }
        var found: [ModelerPick]
        switch pickMode {
        case .vertex?: found = all.vertices.map { .vertex($0) }
        case .edge?: found = body.withoutSeams(all.edges).map { .edge($0) }
        case .face?: found = all.faces.map { .face($0) }
        case nil: found = all.faces.map { .face($0) } + body.withoutSeams(all.edges).map { .edge($0) }
        }
        take(found.map { ModelerSeen($0) }, change)
    }

    /// Select's drag from empty space: the box from `from` to `to` (view
    /// points, a view `size` big, seen through `camera`) picks by the way it
    /// was dragged (`ModelerBoxPick`) and the pick mode, changing `base`, the
    /// pick as the drag began, so a box grown and shrunk under the hand is
    /// always measured from where it started.
    public mutating func pickBox(from: CGPoint, to: CGPoint, camera: ModelerCamera, size: CGSize,
                                 _ change: ModelerPickChange, over base: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>] = [:]) {
        guard tool == .select else { return }
        pickedGuide = nil
        let rect = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
        let how = ModelerBoxPick(from: from, to: to)
        let found = picker.soft == nil
            ? ModelerPicking.box(rect, how, mode: pickMode, camera: camera, size: size, in: body).map { ModelerSeen($0) }
            : picker.box(rect, how, mode: pickMode, camera: camera, size: size)
        let now = ModelerPicking.apply(found, to: base, parts: parts, change)
        picks = now.picks
        pickedParts = now.parts
        pickCageBox(rect, ModelerBoxPick(from: from, to: to), camera: camera, size: size, change, solidFound: !found.isEmpty)
    }

    /// The face beside an edge that looks most toward the eye.
    private func facing(_ edge: Int, _ ray: ModelerRay) -> Int? {
        ModelerPicking.faces(of: edge, in: body).sorted().min { a, b in
            func look(_ f: Int) -> Double {
                if case .plane(let p)? = body.faces[f]?.surface { return p.normal.dot(ray.direction) }
                return 0
            }
            return look(a) < look(b)
        }
    }

    /// Keys 1, 2, 3 and the viewport header: Select picks only `mode` from
    /// now on (nil: an edge, else a face). What is picked becomes that kind.
    public mutating func setPickMode(_ mode: ModelerPickKind?) {
        pickMode = mode
        hoverPick = nil
        if let mode, picker.soft != nil {
            take(picker.convert(picker.seen(picks, parts: pickedParts), to: mode), .replace)
        } else if let mode {
            picks = ModelerPicking.convert(picks, to: mode, in: body)
        }
        if let mode, let pick = cagePick, let cage = body.cages?[pick.cage] { cagePick = pick.converted(to: mode, in: cage) }
    }

    /// Picks exactly `picks`, replacing the pick: a part carried whole by
    /// Move, Rotate or Scale (`ModelerPartsArrange.swift`) is every face and
    /// edge of it.
    public mutating func pickExactly(_ picks: [ModelerPick]) {
        // The whole of each, whatever piece of it was picked before.
        pickedParts = [:]
        self.picks = picks
        cagePick = nil
        skinPick = nil
        pickedGuide = nil
    }

    /// Lets go of the pick.
    public mutating func clearPick() {
        picks = []
        cagePick = nil
        skinPick = nil
        pickedGuide = nil
    }

    // MARK: Delete

    /// Whether Delete would take the pick now: something of the model is
    /// picked, and no shape or size is under way (the key is theirs then).
    public var canDeletePick: Bool {
        guard draft == nil, !cageCommandUnderWay, typed.isEmpty else { return false }
        if skinPick != nil { return skinDeletion != nil }
        return cagePick != nil ? cageDeletion != nil : body.canDelete(worked)
    }

    /// Delete: the step that takes everything picked (`ModelerDelete.swift`);
    /// nil when nothing would go.
    public mutating func deletePick() -> [ModelerStep]? {
        guard canDeletePick else { return nil }
        if skinPick != nil { return skinDeletion }
        // A cage's parts are numbered afresh once some go, so what is left of
        // the pick would light others in their place.
        deletingCagePick = cagePick != nil
        if cagePick != nil { return cageDeletion }
        guard roundDeleteRefusal == nil else {
            _ = askToSharpen()
            return nil
        }
        return [.delete(deletable)]
    }

    /// Why Delete takes nothing of the pick, in a toast's few words.
    public var deleteRefusal: String {
        skinPick != nil ? "A surface is made from it" : cagePick != nil ? "That would tear the surface" : roundDeleteRefusal ?? "Faces need that corner"
    }

    /// The pick a right-click's Delete acts on: the pick as it is when
    /// `target` is part of it, else `target` alone.
    public mutating func pickForDelete(_ target: ModelerPick) {
        // Lit only by a corner piece, the round itself is not picked.
        let isLit = pickedParts[target]?.allSatisfy { if case .corner = $0 { true } else { false } } != true
        if !picks.contains(target) || !isLit { pickExactly([target]) }
    }

    /// A smooth object's picked edges or points dissolve into what is round
    /// them, so its surface stays whole; every face picked, the object goes.
    private var deletingCagePick = false

    private var cageDeletion: [ModelerStep]? {
        guard let pick = cagePick, let cage = body.cages?[pick.cage] else { return nil }
        if pick.faces.count == cage.faces.count { return [.cage(pick.cage, .delete)] }
        if !pick.faces.isEmpty {
            // The faces go and leave an opening, when the rest holds together.
            var trial = cage
            guard (try? trial.delete(faces: pick.faces)) != nil else { return nil }
            return [.cage(pick.cage, .deleteFaces(pick.faces))]
        }
        return cageCommand(.dissolve)?.steps
    }

    // MARK: Guides

    /// The guides as the document has them (on opening, after an undo).
    public mutating func replaceGuides(_ guides: [ModelerGuide]) {
        self.guides = guides.map(\.normalized)
        if let i = pickedGuide, !self.guides.indices.contains(i) { pickedGuide = nil }
    }

    /// Delete with a guide picked: that guide goes. False with none picked.
    @discardableResult
    public mutating func deletePickedGuide() -> Bool {
        guard let i = pickedGuide, guides.indices.contains(i) else { return false }
        guides.remove(at: i)
        pickedGuide = nil
        return true
    }

    /// Edit ▸ Delete Guides: every guide goes.
    public mutating func deleteAllGuides() {
        guides = []
        pickedGuide = nil
    }

    /// The guide the tape measure or the protractor would lay now; nil
    /// while neither is under way, the tape is too short or the protractor
    /// has no base yet.
    public var layingGuide: ModelerGuide? {
        switch draft {
        case .tape(let start, let to)?:
            return start.guide(to: to)
        case .protractor(_, let centre, _?, let to)? where (to - centre).length > 1e-9:
            return .line(through: centre, along: (to - centre).normalized)
        default:
            return nil
        }
    }

    /// The guides that are drawn to: none while they are hidden.
    private var snapGuides: [ModelerGuide] { showsGuides ? guides : [] }

    /// Every point the picks are drawn with on a softened body.
    private var pickedPlaces: [Vec3] {
        let marks = ModelerPickMarks(picks, parts: pickedParts, in: body, soft: picker.soft)
        return marks.edges.flatMap { $0 } + marks.outlines.flatMap { $0 } + marks.points
    }

    /// The box round what is picked; nil with nothing picked.
    public func pickedBounds() -> (Vec3, Vec3)? {
        let points = cagePick.map(cagePoints) ?? skinPick.map(skinBox) ?? (picker.soft == nil ? ModelerPicking.points(of: picks, in: body) : pickedPlaces)
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points.dropFirst() {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (lo, hi)
    }

    public mutating func setTool(_ tool: ModelerTool) {
        cancel()
        nextOffset = nil
        nextBevel = nil
        sharpAsk = nil
        self.tool = tool
        if leavesOutline { (leavesOutline, copyFace) = (false, false) }
        hoverPick = nil
        (wouldTake, wouldTakeFace) = ([], nil)
        profileShape = nil
        hoverSweep = nil
        hoverJoint = nil
        hoverCage = nil
        hoverSkin = nil
        penStandsAcross = nil
    }

    /// Drops what is being drawn, and anything typed for it.
    public mutating func cancel() {
        measured = nil
        draft = nil
        refusal = nil
        refusedPress = nil
        pullIsHeld = false
        holdsSize = false
        waits = false
        offsetCorner = nil
        offsetGround = nil
        lineCarriesOn = nil
        lineBase = nil
        airPlane = nil
        preview = nil
        typed = ""
        moving = []
        movingCage = nil
        movingSkin = nil
        cageLoopCut = nil
        cagePull = nil
        ask = nil
        panelsBeforeCut = nil
        cagePickAfter = nil
        lastCopy = nil
        if [.move, .rotate].contains(tool) { copyFace = false }
        lock = nil
        inference = nil
        pressedAt = nil
        dragged = false
    }

    /// Bevel has a bevel under way.
    public var isBevelling: Bool {
        if case .bevel? = draft { return true }
        return false
    }

    /// The measurement beside what is being drawn: what was typed while it
    /// is being typed, its size otherwise.
    public var readout: String? {
        guard let draft else {
            if let cagePull { return typed.isEmpty ? cagePull.words(units) : typed }
            if let ask { return ask.words(units, typed: typed) }
            if takesResizeLength, let measured { return typed.isEmpty ? units.words(measured.length) : typed }
            return takesArrayCount && !typed.isEmpty ? typed : nil
        }
        if !typed.isEmpty { return typedMost.map { "\(typed) · \(units.words($0)) max" } ?? typed }
        // Nothing is drawn of a copy that will not be made, so nothing says
        // how far out it is.
        if case .offset = draft, refusal != nil { return nil }
        let words = draft.readout(units)
        if case .pull = draft, pullIsHeld { return words + " max" }
        return words.isEmpty ? nil : words
    }

    /// Where the readout sits: the far corner of a shape, the moved face.
    public var readoutAnchor: Vec3? {
        switch draft {
        case .rectangle(_, _, _, let to)?: return to
        case .circle(_, _, _, let rim)?: return rim
        case .pull(_, let anchor, let normal, let d)?: return anchor + normal * d
        case .line(_, _, _, let to)?: return to
        case .tape(_, let to)?: return to
        case .offset(_, _, _, _, _, let to)?: return to
        case .protractor(_, _, _, let to)?, .rotate(_, _, _, let to)?, .move(_, _, let to)?: return to
        case .scale(let anchor, let grab, let f)?: return anchor + ModelerMotion.stretch(grab - anchor, f)
        case .path(_, _, _, let to)?, .helix(_, _, _, let to, _)?, .reshape(_, _, _, _, let to)?: return to
        case .pen(let d)?: return d.to
        case .divide(_, _, let to)?: return to
        case .bevel(let d)?: return d.to
        case .shell(_, _, _, let to)?: return to
        case nil: return cagePull?.anchor ?? ask?.at ?? measured.map { $0.to * (preview == nil ? 1 : resizeFactor(typed) ?? 1) } ?? lastCopy?.at
        }
    }

    // MARK: Pointer

    /// The pointer moved with no button down.
    public mutating func move(_ ray: ModelerRay, at point: CGPoint) {
        hover = surfaceHit(ray)
        if let refusedPress, refusedPress.face != hover?.face { forgetRefusedPress() }
        // Only a line it can take away: any other opens the solid.
        hoverEdge = tool == .eraser ? picker.edge(along: ray, throughFaces: seesThrough).flatMap { body.canErase($0.edge) ? $0.edge : nil } : nil
        hoverPath = [.eraser, .followPath].contains(tool) ? picker.path(along: ray) : nil
        followRefused = nil
        if tool == .followPath, let path = hoverPath, let profile = followProfile, path != profile,
           let refused = body.followRefusal(face: profile, along: .path(path), hold: sweepHold) {
            followRefused = ModelerFollowRefusal(end: refused.end, at: refused.at)
        }
        let hovered = tool == .select && pickMode != nil ? seen(under: ray).first : nil
        hoverPick = hovered?.pick
        hoverPart = hovered?.part
        hoverPoint = nil
        noteWouldTake(ray)
        if cagePull != nil || ask != nil {
            hoverCage = nil
        } else if tool == .select, draft == nil {
            hoverJoint = picker.sweepJoint(along: ray)
            hoverSweep = hoverJoint?.sweep ?? picker.sweep(along: ray)
            hoverCage = hoverJoint == nil ? cageUnder(ray) : nil
            hoverSkin = hoverJoint == nil && hoverCage == nil ? skinUnder(ray) : nil
        }
        if draft == nil {
            inference = nil
            if tool == .line {
                inference = lineStart(ray)
                hoverPoint = inference?.point
            } else if [.rectangle, .circle, .tape, .protractor, .path, .helix, .pen].contains(tool), let hit = hover,
               let plane = hit.plane {
                let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
                inference = found
                if tool == .path || tool == .pen { hoverPoint = found.point }
            }
            if tool == .pen, let corner = corner(along: ray) {
                inference = ModelerInference(point: corner, kind: .endpoint)
                hoverPoint = corner
            }
        }
        follow(ray)
    }

    /// A press. Returns steps when it finishes a shape begun with a click.
    @discardableResult
    public mutating func press(_ ray: ModelerRay, at point: CGPoint) -> [ModelerStep]? {
        forgetRefusedPress()
        let steps = pressed(ray, at: point)
        if steps == nil { noteRefusedPress(ray) }
        return steps
    }

    private mutating func pressed(_ ray: ModelerRay, at point: CGPoint) -> [ModelerStep]? {
        hover = surfaceHit(ray)
        // A size typed is what a click lands, as it is drawn.
        let sized = pressTyped()
        if sized.landed {
            pressedAt = point
            dragged = false
            return sized.steps
        }
        if case .line? = draft {
            follow(ray)
            pressedAt = point
            dragged = false
            return click()
        }
        if case .path? = draft {
            follow(ray)
            pressedAt = point
            dragged = false
            return clickPath()
        }
        if case .helix? = draft {
            follow(ray)
            pressedAt = point
            dragged = false
            return clickHelix()
        }
        if case .pen? = draft {
            pressedAt = point
            dragged = false
            pressPen(ray)
            return nil
        }
        if case .reshape? = draft {
            // Clicked, moved and clicked: it lands.
            follow(ray)
            return commitReshape()
        }
        if tool == .select, draft == nil, let joint = hoverJoint {
            pressedAt = point
            dragged = false
            startReshape(joint, ray: ray)
            return nil
        }
        if cageLoopCut != nil { return commitCageLoopCut() }
        if ask != nil { return commitAsk() }
        if cagePull != nil {
            followCagePull(ray)
            return commitCagePull()
        }
        if tool == .select, draft == nil, let hit = cageUnder(ray) {
            pressedAt = point
            dragged = false
            pressCage(hit, ray: ray)
            return nil
        }
        if let hit = skinGrab(ray) {
            pressedAt = point
            dragged = false
            pressSkin(hit, ray: ray)
            return nil
        }
        if case .protractor(_, _, nil, _)? = draft {
            // The second click sets the base.
            follow(ray)
            pressedAt = point
            dragged = false
            setProtractorBase()
            return nil
        }
        if case .rotate(_, _, nil, _)? = draft {
            follow(ray)
            pressedAt = point
            dragged = false
            setRotateBase()
            return nil
        }
        if draft != nil {
            follow(ray)
            return commit()
        }
        pressedAt = point
        dragged = false
        measured = nil
        if tool == .offset, let source = body.offsetSource(for: worked), case .plane(let plane)? = body.faces[source.face]?.surface {
            // Picked first (a face, or a loop of edges round a face or a
            // hole): Offset works on that, wherever the click lands.
            offsetHole = source.hole
            let at = ray.hit(plane).map(ray.point(at:)) ?? hover?.point ?? plane.origin
            draft = .offset(face: source.face, plane: plane, distance: 0, round: roundsCorners, outline: [], to: plane.project(at))
            inference = nil
            takeSizeSet()
            return nil
        }
        if tool == .bevel {
            pressBevel(ray)
            takeSizeSet()
            return nil
        }
        if draft == nil, pressToMoveCage(ray) { return nil }
        if draft == nil, pressToMoveSkin(ray) { return nil }
        if tool == .line {
            startLine(ray)
            return nil
        }
        guard let hit = skylineGrab(ray) ?? hover else { return nil }
        if pressToMove(ray, hit: hit) { return nil }
        airPlane = hoverOnSurroundings ? hit.plane : nil
        switch tool {
        case .select, .line, .move, .rotate, .scale, .orbit, .pan, .zoom, .bevel, .sculpt:
            return nil
        case .eraser:
            if let path = picker.path(along: ray) { return [.erasePath(path)] }
            guard let found = picker.edge(along: ray, throughFaces: seesThrough) else { return nil }
            hoverEdge = body.canErase(found.edge) ? found.edge : nil
            return [.erase(near: found.point)]
        case .rectangle:
            guard let plane = hit.plane else { return nil }
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
            inference = found
            if let standing = standingPlane(through: found.point, under: plane) {
                draft = .rectangle(face: nil, plane: standing, from: found.point, to: found.point)
            } else {
                draft = .rectangle(face: hit.face, plane: plane, from: found.point, to: found.point)
            }
        case .circle:
            guard let plane = hit.plane else { return nil }
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
            inference = found
            if let standing = standingPlane(through: found.point, under: plane) {
                draft = .circle(face: nil, plane: standing, centre: found.point, rim: found.point)
            } else {
                draft = .circle(face: hit.face, plane: plane, centre: found.point, rim: found.point)
            }
        case .pushPull:
            guard let face = hit.face, let plane = hit.plane else { return nil }
            draft = .pull(face: face, anchor: hit.point, normal: plane.normal, distance: 0)
            preview = nil
        case .tape:
            guard let start = tapeStart(ray, hit: hit) else { return nil }
            draft = .tape(start, to: start.foot(of: hit.point))
            inference = nil
        case .offset:
            guard let face = hit.face, let plane = hit.plane else { return nil }
            offsetHole = 0
            draft = .offset(face: face, plane: plane, distance: 0, round: roundsCorners, outline: [], to: hit.point)
            inference = nil
            takeSizeSet()
        case .path:
            guard let plane = hit.plane else { return nil }
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
            inference = found
            draft = .path(face: hit.face, normal: hit.face == nil ? nil : plane.normal, points: [found.point], to: found.point)
        case .helix:
            guard let plane = hit.plane else { return nil }
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
            inference = found
            draft = .helix(plane: ModelerPlane(origin: found.point, normal: plane.normal, u: plane.u), centre: found.point,
                           rim: nil, to: found.point, turns: helixTurns)
        case .followPath:
            return followClick(ray, hit: hit)
        case .pen:
            startPen(ray, hit: hit)
        case .protractor:
            guard let plane = hit.plane else { return nil }
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil)
            inference = found.kind == .onFace ? nil : found
            let centre = found.point
            draft = .protractor(plane: ModelerPlane(origin: centre, normal: plane.normal, u: plane.u),
                                centre: centre, base: nil, to: centre)
        }
        return nil
    }

    /// The protractor's base, from the centre to where the pointer is; a
    /// pointer still on the centre sets none.
    private mutating func setProtractorBase() {
        guard case .protractor(let plane, let centre, nil, let to)? = draft else { return }
        let run = plane.project(to) - centre
        guard run.length > ModelerBody.tolerance * 100 else { return }
        draft = .protractor(plane: plane, centre: centre, base: run.normalized, to: to)
        inference = nil
    }

    /// Offset's corners: rounded, or sharp again. A copy being drawn
    /// follows at once.
    public mutating func toggleRoundCorners() {
        if tool == .bevel {
            toggleBevelShape()
            return
        }
        setRoundCorners(!roundsCorners)
    }

    /// What the tape measure starts from under the pointer: a point worth
    /// landing on, else an edge or a guide line (guides then run parallel
    /// to it), else the place on the face or ground.
    private func tapeStart(_ ray: ModelerRay, hit: ModelerSurfaceHit) -> ModelerTapeStart? {
        let points: Set<ModelerInference.Kind> = [.endpoint, .midpoint, .division, .center, .guideCrossing, .guideEdge,
                                                  .guidePoint]
        if let plane = hit.plane {
            let found = infer(ray, on: plane, near: hit.point, onFace: hit.face != nil, grid: 0)
            if points.contains(found.kind) { return .point(found.point) }
        }
        // The line as it is drawn: a round's own line, not the sharp edge.
        if let found = picker.line(along: ray, throughFaces: seesThrough), let id = found.line.part.edge,
           case .line? = body.edges[id]?.curve, found.line.isStraight, let (a, b) = found.line.ends {
            if (b - a).length > 1e-9 { return .edge(through: a, along: (b - a).normalized) }
        }
        if let guide = ModelerPicker.guide(along: ray, in: snapGuides) {
            switch guides[guide.index] {
            case .line(let through, let along): return .edge(through: through, along: along)
            case .point(let p): return .point(p)
            }
        }
        return .point(hit.point)
    }

    /// The tool in hand (Push Pull or Offset) begun on `face` with nothing
    /// pressed, at its middle: `startOnPickedFace`.
    mutating func startDraft(on face: Int, plane: ModelerPlane, at middle: Vec3) {
        inference = nil
        if tool == .offset {
            offsetHole = 0
            draft = .offset(face: face, plane: plane, distance: 0, round: roundsCorners, outline: [], to: middle)
            takeSizeSet()
        } else {
            draft = .pull(face: face, anchor: middle, normal: plane.normal, distance: 0)
            preview = nil
        }
    }

    /// The pointer moved with the button down.
    public mutating func drag(_ ray: ModelerRay, at point: CGPoint) {
        if let start = pressedAt, hypot(Double(point.x - start.x), Double(point.y - start.y)) > Self.dragSlop {
            dragged = true
        }
        if case .line? = draft { hover = surfaceHit(ray) }
        follow(ray)
    }

    /// The button came up. A drag finishes its shape; a click leaves it
    /// following the pointer until the next click.
    public mutating func release(_ ray: ModelerRay, at point: CGPoint) -> [ModelerStep]? {
        drag(ray, at: point)
        defer { pressedAt = nil }
        if case .pen? = draft { return releasePen() }
        if case .reshape? = draft {
            // A drag lands where it was let go; a click keeps it moving
            // until the next click.
            return dragged ? commitReshape() : nil
        }
        if tool == .select, movingCage != nil || movingSkin != nil, !dragged {
            // A click on the cage only picks.
            cancel()
            return nil
        }
        guard draft != nil, dragged else { return nil }
        let sized = pressTyped()
        if sized.landed { return sized.steps }
        if case .protractor(_, _, nil, _)? = draft {
            // Dragged out from the centre: the release sets the base.
            setProtractorBase()
            return nil
        }
        if case .rotate(_, _, nil, _)? = draft {
            setRotateBase()
            return nil
        }
        if case .line(_, _, let points, _)? = draft {
            // A drag from the first corner: the release is the next corner.
            guard points.count == 1 else { return nil }
            return click()
        }
        if case .path(_, _, let points, _)? = draft {
            guard points.count == 1 else { return nil }
            return clickPath()
        }
        if case .helix(_, _, nil, _, _)? = draft {
            // Dragged out from the centre: the release sets the radius.
            return clickHelix()
        }
        if case .helix? = draft { return nil }
        return commit()
    }

    /// A double click: with Push Pull, the last distance again on the face
    /// clicked.
    public mutating func doubleClick(_ ray: ModelerRay, at point: CGPoint) -> [ModelerStep]? {
        if case .path? = draft { return finishPath(closed: false) }
        if case .pen? = draft { return finishPen() }
        cancel()
        if tool == .bevel { return repeatBevel(ray) }
        if tool == .offset {
            guard let lastOffset, let face = picker.surface(along: ray)?.face else { return nil }
            return [.offset(.id(face), by: lastOffset, round: roundsCorners, radius: roundsCorners ? cornerRadius : nil)]
        }
        guard tool == .pushPull, let lastPull, let hit = picker.surface(along: ray), let face = hit.face,
              hit.plane != nil else { return nil }
        return settled(.pull(face: face, anchor: hit.point, normal: hit.plane?.normal ?? .zero, distance: lastPull))
    }

    mutating func follow(_ ray: ModelerRay) {
        if !waits {
            followed = ray
            pointed?.moved = true
        }
        if cagePull != nil {
            followCagePull(ray)
            return
        }
        guard typed.isEmpty, !holdsSize, !waits, let draft else { return }
        if case .divide = draft {
            followDivide(ray)
            return
        }
        if case .bevel = draft {
            followBevel(ray)
            return
        }
        if case .shell = draft {
            followShell(ray)
            return
        }
        if movesSomething {
            followMove(ray)
            return
        }
        switch draft {
        case .rectangle(let face, let plane, let a, _):
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let found = infer(ray, on: plane, near: plane.project(ray.point(at: t)), onFace: face != nil)
            inference = onlyIfOn(face, found)
            self.draft = .rectangle(face: face, plane: plane, from: a, to: found.point)
        case .circle(let face, let plane, let c, _):
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let p = plane.project(ray.point(at: t))
            let found = infer(ray, on: plane, near: p, onFace: face != nil)
            let landed = found.kind != .grid && found.kind != .onFace && (found.point - c).length > 1e-9
            inference = landed ? found : nil
            let dir = (p - c).length > 1e-9 ? (p - c).normalized : plane.drawingAxes.across
            let rim = landed ? found.point : c + dir * ModelerSnap.grid((p - c).length, spacing: grid)
            self.draft = .circle(face: face, plane: plane, centre: c, rim: rim)
        case .pull(let face, let anchor, let normal, _):
            guard var d = ModelerSnap.pullDistance(ray, from: anchor, along: normal) else { return }
            d = ModelerSnap.grid(d, spacing: grid)
            inference = nil
            // Over a corner: level with it.
            if let corner = corner(along: ray) {
                let level = (corner - anchor).dot(normal)
                if abs(level) > ModelerBody.tolerance * 100 {
                    d = level
                    inference = ModelerInference(point: corner, kind: .endpoint)
                }
            }
            self.draft = .pull(face: face, anchor: anchor, normal: normal, distance: d)
            updatePreview()
        case .line:
            followLine(ray)
        case .tape(let start, _):
            guard let hit = picker.surface(along: ray) else { return }
            var p = hit.point
            var exact = false
            inference = nil
            if let plane = hit.plane {
                var from: Vec3?
                if case .point(let a) = start { from = a }
                let found = infer(ray, on: plane, near: hit.point, from: from, onFace: hit.face != nil, grid: 0)
                p = found.point
                exact = found.kind != .grid && found.kind != .onFace
                if exact || found.guide != nil { inference = found }
            }
            // Off a point of the model, the distance keeps to the grid.
            let foot = start.foot(of: p)
            let run = p - foot
            if !exact, grid > 0, run.length > 1e-9 {
                p = foot + run.normalized * ModelerSnap.grid(run.length, spacing: grid)
            }
            self.draft = .tape(start, to: p)
        case .offset(let face, let plane, _, let round, _, _):
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let p = plane.project(ray.point(at: t))
            // To a point worth landing on (a corner, a guide) exactly; else
            // free, in steps of a twenty-fifth of the grid (1 cm on 25 cm).
            let found = infer(ray, on: plane, near: p, onFace: true, grid: 0)
            let exact = found.kind != .grid && found.kind != .onFace
            inference = exact ? found : nil
            guard var d = body.offsetDistance(of: exact ? found.point : p, from: face, hole: offsetHole, soft: picker.soft) else { return }
            if !exact, grid > 0 { d = ModelerSnap.grid(d, spacing: grid / 25) }
            // Round a hole only outward: into the hole is nothing to draw on.
            if offsetHole > 0 { d = max(d, 0) }
            drawOffset(face: face, plane: plane, by: d, round: round, to: p)
            if refusal != nil { inference = nil }
        case .protractor(let plane, let centre, let base, _):
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let p = plane.project(ray.point(at: t))
            guard let base else {
                // The base: along an axis or an edge, as a line's side is.
                let found = infer(ray, on: plane, near: p, from: centre, onFace: true, grid: 0)
                inference = found.kind == .onFace && found.guide == nil ? nil : found
                self.draft = .protractor(plane: plane, centre: centre, base: nil, to: found.point)
                return
            }
            // Exactly onto a point worth landing on; else in 15 degree steps.
            let found = infer(ray, on: plane, near: p, onFace: true, grid: 0)
            let exact = ![.grid, .onFace, .onEdge, .onGuide].contains(found.kind)
                && (found.point - centre).length > ModelerBody.tolerance * 100
            inference = exact ? found : nil
            if exact {
                self.draft = .protractor(plane: plane, centre: centre, base: base, to: found.point)
            } else {
                let reach = max((p - centre).length, 1e-6)
                let deg = ModelerAngle.snapped(ModelerProtractor.degrees(from: base, to: (p - centre).normalized,
                                                                         plane: plane))
                let dir = ModelerProtractor.direction(base: base, plane: plane, degrees: deg)
                self.draft = .protractor(plane: plane, centre: centre, base: base, to: centre + dir * reach)
            }
        case .move, .rotate, .scale:
            break
        case .path:
            followPathPoint(ray)
        case .helix:
            followHelix(ray)
        case .pen:
            followPen(ray)
        case .reshape:
            followReshape(ray)
        case .divide:
            followDivide(ray)
        case .shell:
            followShell(ray)
        case .bevel:
            followBevel(ray)
        }
    }

    /// How near the pointer's ray must pass a corner or an edge to land on
    /// it, as an angle seen from the eye (radians).
    public static let snapAngle = 0.01

    /// Where a point being drawn lands (`ModelerPicker.infer`), with the
    /// reach the pointer's ray gives at that depth.
    func infer(_ ray: ModelerRay, on plane: ModelerPlane, near p: Vec3, from: Vec3? = nil,
                       extra: [Vec3] = [], onFace: Bool, grid: Double? = nil,
               onlyDirections: Bool = false) -> ModelerInference {
        let reach = Self.snapAngle * max((p - ray.origin).length, 1e-6)
        return picker.infer(p, on: plane, reach: reach, grid: grid ?? self.grid, from: from, extra: extra,
                            lock: from == nil ? nil : lock, onFace: onFace, guides: snapGuides,
                            around: surroundings.map { [$0] } ?? [], onlyDirections: onlyDirections)
    }

    // MARK: Holding a direction

    /// An arrow key while a line is under way: holds `axis` as the way the
    /// next side runs, or lets go when it is already held. False (and
    /// nothing changes) when no line is under way or the axis stands off
    /// the plane being drawn on.
    @discardableResult
    public mutating func lockAxis(_ axis: ModelerAxis) -> Bool {
        underTyped(follows: true) { $0.lockPointed(axis) }
    }

    private mutating func lockPointed(_ axis: ModelerAxis) -> Bool {
        if Self.standsAcross.contains(tool), draft == nil {
            penStandsAcross = penStandsAcross == axis ? nil : axis
            return true
        }
        if case .rectangle(_, let plane, let a, _)? = draft {
            // First corner down: the rectangle stands across the axis there.
            draft = .rectangle(face: nil, plane: Self.standing(across: axis, through: a, under: plane), from: a, to: a)
            inference = nil
            return true
        }
        if case .circle(_, let plane, let c, _)? = draft {
            draft = .circle(face: nil, plane: Self.standing(across: axis, through: c, under: plane), centre: c, rim: c)
            inference = nil
            return true
        }
        if case .pen(var d)? = draft, d.pen.anchors.count == 1, !d.pen.isPressing {
            // One point down: the plane turns about it.
            let n = axis.direction
            let p = d.plane.origin
            d.plane = ModelerPlane(origin: p, normal: n, u: abs(d.plane.u.dot(n)) < 1e-6 ? d.plane.u : n.anyPerpendicular)
            d.face = nil
            d.pen = PenSession()
            d.pen.press(at: d.local(p), constrained: false, breaking: false, zoom: CGFloat(pointsPerMetre(at: p)))
            _ = d.pen.release()
            d.to = p
            draft = .pen(d)
            inference = nil
            return true
        }
        if case .protractor(let plane, let centre, nil, _)? = draft {
            // The protractor stands across the axis (SketchUp's arrow keys).
            let n = axis.direction
            let u = abs(plane.u.dot(n)) < 1e-6 ? plane.u : n.anyPerpendicular
            draft = .protractor(plane: ModelerPlane(origin: centre, normal: n, u: u), centre: centre, base: nil,
                                to: centre)
            inference = nil
            return true
        }
        if case .rotate(let plane, let centre, nil, _)? = draft {
            // Rotate's protractor stands across the axis, as SketchUp's.
            let n = axis.direction
            let u = abs(plane.u.dot(n)) < 1e-6 ? plane.u : n.anyPerpendicular
            draft = .rotate(plane: ModelerPlane(origin: centre, normal: n, u: u), centre: centre, base: nil, to: centre)
            inference = nil
            return true
        }
        if case .path? = draft {
            // A path runs in 3D: any axis.
            lock = lock?.guide == .axis(axis) ? nil : ModelerLock(guide: .axis(axis), direction: axis.direction, byShift: false)
            return true
        }
        if case .reshape? = draft {
            // Any axis: Up lifts the point.
            lock = lock?.guide == .axis(axis) ? nil : ModelerLock(guide: .axis(axis), direction: axis.direction, byShift: false)
            return true
        }
        if case .move? = draft {
            // Any axis: Up lifts what moves.
            lock = lock?.guide == .axis(axis) ? nil : ModelerLock(guide: .axis(axis), direction: axis.direction, byShift: false)
            return true
        }
        guard case .line(_, let plane, _, _)? = draft else { return false }
        if lock?.guide == .axis(axis) {
            lock = nil
            return true
        }
        guard abs(axis.direction.dot(plane.normal)) < 1e-6 else { return false }
        lock = ModelerLock(guide: .axis(axis), direction: axis.direction, byShift: false)
        return true
    }

    /// Whether an arrow key holds an axis now: a line under way, or a
    /// protractor whose base is not set yet (it turns to stand across it).
    public var holdsAnAxis: Bool {
        switch draft {
        case .line?, .path?, .protractor(_, _, nil, _)?, .move?, .rotate(_, _, nil, _)?, .reshape?: true
        case .pen(let d)?: d.pen.anchors.count == 1
        case nil: Self.standsAcross.contains(tool)
        case .rectangle?, .circle?: true
        default: false
        }
    }

    /// The tools an arrow key stands upright before their first click
    /// (SketchUp's arrow keys): the next shape is drawn standing across the
    /// axis, through wherever it starts.
    public static let standsAcross: [ModelerTool] = [.pen, .rectangle, .circle]

    /// The plane standing across `axis` through `at`, keeping `under`'s
    /// across when it lies in it.
    static func standing(across axis: ModelerAxis, through at: Vec3, under: ModelerPlane) -> ModelerPlane {
        let n = axis.direction
        return ModelerPlane(origin: at, normal: n, u: abs(under.u.dot(n)) < 1e-6 ? under.u : n.anyPerpendicular)
    }

    /// The plane Rectangle or Circle stands on when an arrow key stood it.
    func standingPlane(through at: Vec3, under: ModelerPlane) -> ModelerPlane? {
        guard let axis = penStandsAcross else { return nil }
        return Self.standing(across: axis, through: at, under: under)
    }

    /// Lets go of a held direction (the down arrow).
    public mutating func unlock() {
        underTyped(follows: true) { $0.lock = nil }
    }

    /// Shift down holds the way the line points now (its axis or edge
    /// when it runs along one); Shift up lets go.
    public mutating func setShift(_ down: Bool) {
        shiftHeld = down
        guard down else {
            if lock?.byShift == true { lock = nil }
            return
        }
        if lock == nil, case .move(let grab, _, let to)? = draft, (to - grab).length > 1e-9 {
            var guide = ModelerInference.Guide.held
            if let g = inference?.guide { guide = g }
            lock = ModelerLock(guide: guide, direction: (to - grab).normalized, byShift: true)
            return
        }
        if lock == nil, case .path(_, _, let points, let to)? = draft, let last = points.last, (to - last).length > 1e-9 {
            lock = ModelerLock(guide: inference?.guide ?? .held, direction: (to - last).normalized, byShift: true)
            return
        }
        guard lock == nil, case .line(_, _, let points, let to)? = draft, let last = points.last,
              (to - last).length > 1e-9 else { return }
        let direction = (to - last).normalized
        var guide = ModelerInference.Guide.held
        if let g = inference?.guide, inference?.kind == .grid || inference?.kind == .onFace { guide = g }
        lock = ModelerLock(guide: guide, direction: direction, byShift: true)
    }

    /// A click with a line under way: the corner lands. Closing on the first
    /// corner makes a face; a run that divides a face lands as a line on it;
    /// anything else keeps drawing from the new corner.
    mutating func click() -> [ModelerStep]? {
        guard case .line(let face, let plane, var points, let to)? = draft else { return nil }
        if let last = points.last, (last - to).length <= ModelerBody.tolerance * 100 { return nil }
        if points.count >= 3, let first = points.first, (first - to).length <= ModelerBody.tolerance * 100,
           points.allSatisfy({ Self.lies($0, in: plane) }) {
            var steps: [ModelerStep] = [.draw(.polygon(points), on: face.map { .id($0) })]
            if face == nil, let air = airPlane, air == plane {
                steps = [.draw(.polygon(Self.facing(points, air.normal)), on: .air)]
            }
            cancel()
            return steps
        }
        points.append(to)
        typed = ""
        lock = nil
        if face == nil, let air = airPlane, air == plane, points.allSatisfy({ Self.lies($0, in: air) }) {
            // On another part's plane: the run lands as one face when it closes.
            draft = .line(face: face, plane: plane, points: points, to: to)
            return nil
        }
        // Edges first, faces follow (SketchUp): each segment lands as an edge
        // at once. When it closes an area or divides a face the line ends
        // there; otherwise it carries on from its end.
        guard let landed = landing(points, drawn: plane) else {
            draft = .line(face: face, plane: plane, points: points, to: to)
            return nil
        }
        if landed.closed {
            cancel()
            return landed.steps
        }
        let on = carryingOn(from: to, drawn: plane, face: face)
        airPlane = nil
        lineBase = on
        draft = .line(face: on.face, plane: on.plane, points: [to], to: to)
        lineCarriesOn = (on, to)
        return landed.steps
    }

    private mutating func updatePreview() {
        pullIsHeld = false
        guard case .pull(let face, let anchor, let normal, let d)? = draft, abs(d) > 1e-9 else {
            preview = nil
            refusal = nil
            return
        }
        let settled = settledDistance(face, d)
        var trial = body
        if (try? trial.pushPull(face, by: settled, newFace: copyFace)) != nil {
            preview = trial
            refusal = nil
            if abs(settled - d) > ModelerBody.tolerance {
                // Stopped by something: the number says where it stopped, not
                // where the pointer went on to.
                draft = .pull(face: face, anchor: anchor, normal: normal, distance: settled)
                pullIsHeld = true
            }
        } else {
            preview = nil
            // Nowhere to go at all: why the push itself was turned down.
            refusal = refusalWords([.pushPull(.id(face), by: d, newFace: copyFace)])
        }
    }

    /// How far a push-pull of `d` can really go: the whole way, or up to
    /// where it would run into or cut across something.
    func settledDistance(_ face: Int, _ d: Double) -> Double {
        var trial = body
        do {
            try trial.pushPull(face, by: d, newFace: copyFace)
            return d
        } catch ModelerError.blocked(let at), ModelerError.wouldCut(let at) {
            let sign = d < 0 ? -1.0 : 1.0
            for margin in [0, 1e-3 * max(1, at)] where at - margin > ModelerBody.tolerance * 100 {
                var again = body
                if (try? again.pushPull(face, by: sign * (at - margin), newFace: copyFace)) != nil {
                    return sign * (at - margin)
                }
            }
            return 0
        } catch {
            return 0
        }
    }

    private mutating func settled(_ draft: ModelerDraft) -> [ModelerStep]? {
        var draft = draft
        if case .pull(let face, let anchor, let normal, let d) = draft {
            draft = .pull(face: face, anchor: anchor, normal: normal, distance: settledDistance(face, d))
        }
        if let air = inTheAir(draft) { return air }
        guard var steps = draft.steps(copyFace: copyFace) else { return nil }
        if case .offset(let face, let d, let round, _)? = steps.first, steps.count == 1 {
            let radius = round ? cornerRadius : nil
            steps = offsetHole > 0 ? [.offsetHole(face, hole: offsetHole, by: d, round: round, radius: radius)]
                : [.offset(face, by: d, round: round, radius: radius)]
        }
        if case .pull(_, _, _, let d) = draft { lastPull = d }
        if case .offset(_, _, let d, _, _, _) = draft, refusal == nil { lastOffset = d }
        if case .soften(_, let s?)? = steps.first { lastBevel = s }
        return steps
    }

    mutating func commit() -> [ModelerStep]? {
        guard let draft else { return nil }
        if case .divide = draft { return commitDivide() }
        if movesSomething {
            if case .rotate(_, _, nil, _) = draft { return nil }
            return commitMove()
        }
        if case .tape(.point(let from), let to) = draft, let kind = inference?.kind,
           Self.tapePoints.contains(kind), (to - from).length > ModelerBody.tolerance * 100 {
            // Point to point: a measurement, which a typed length can then
            // resize the model to; a guide point on a point adds nothing.
            cancel()
            measured = ModelerMeasure(from: from, to: to)
            return nil
        }
        if case .tape = draft {
            if let guide = layingGuide { guides.append(guide.normalized) }
            cancel()
            return nil
        }
        if case .protractor(_, _, let base, _) = draft {
            guard base != nil else { return nil }
            if let guide = layingGuide { guides.append(guide.normalized) }
            cancel()
            return nil
        }
        let steps = settled(draft)
        cancel()
        return steps
    }

    // MARK: Return

    /// Return: the size typed (`ModelerSession+Typed.swift`), or the shape as
    /// drawn, lands.
    public mutating func enter() -> [ModelerStep]? {
        if cageLoopCut != nil { return commitCageLoopCut() }
        if ask != nil { return commitAsk() }
        if !typed.isEmpty { return enterTyped() }
        if cagePull != nil { return commitCagePull() }
        if takesResizeLength { measured = nil }
        switch draft {
        case nil, .protractor(_, _, nil, _)?: return nil
        case .move?, .rotate?, .scale?: return commitMove()
        case .pen?: return finishPen()
        case .path?: return finishPath(closed: false)
        default: return landDraft()
        }
    }

    // MARK: Words

    /// The same for a step: one on curves and surfaces says what of them.
    public static func label(for error: ModelerError, of step: ModelerStep?) -> String {
        if case .skin? = step, case .wouldBreak(let words) = error { return skinLabel(words) }
        if case .finish? = step, case .wouldBreak(let words) = error { return finishLabel(words) }
        if case .soften(_, nil)? = step, case .wouldBreak = error { return "The round can't stop there" }
        if let step, step.isOffset {
            if error == .tooFewCorners { return "No room to offset that far" }
            // Where a round or a bevel begins is where the face seen ends.
            if step.offsetsOutward, error == .wouldBreak(ModelerBody.ontoARound) { return label(for: .cannotOffset(.runsOff)) }
        }
        return label(for: error)
    }

    /// What the kernel refused, as a short label for the view.
    public static func label(for error: ModelerError) -> String {
        switch error {
        case .tooFewCorners: "Too small to make a face"
        case .notFlat: "Not flat"
        case .outsideFace: "Draw it on the face"
        case .noSuchFace: "That face is gone"
        case .notAFlatFace: "Draw on a flat face"
        case .zeroDistance: "Nothing moved"
        case .blocked: "Something is in the way"
        case .wouldCut: "It would cut a line beside it"
        case .wouldBreak: "That would break the solid"
        case .noSuchEdge: "That edge is gone"
        case .wouldOpen: "That would open the solid"
        case .roundSeam: "A round face needs that line"
        case .nothingPicked: "Pick something first"
        case .wouldBend: "A face beside it would bend"
        case .cannotCopy: "Copy the whole solid"
        case .cannotResize: "Resize works on faces only"
        case .pathAlongFace(let end):
            switch end {
            case .start: "Path must leave the start face"
            case .end: "Path must leave the end face"
            case .middle: "Path must leave a middle face"
            }
        case .cannotOffset(let stop):
            switch stop {
            case .noFaceThere: "No face there to draw on"
            case .runsOff: "It must stay inside the face"
            case .crosses: "It would cross another shape"
            }
        }
    }
}

// MARK: Edges to draw

extension ModelerBody {
    /// A face's outline as a closed run of points (the first not repeated).
    public func outline(of faceID: Int, detail: ModelerDetail = .coarse) -> [Vec3]? {
        guard let loop = faces[faceID]?.loops.first else { return nil }
        return polygon(of: loop, detail: detail)
    }

    /// One edge as a run of points from its start to its end.
    public func points(ofEdge edgeID: Int, detail: ModelerDetail = .standard) -> [Vec3] {
        samples(of: edgeID, detail: detail)
    }

    /// Every edge as a run of points to draw as a line, leaving out the seam
    /// a round face is closed along (it is not an edge a person sees).
    /// `sweepDetail` as `mesh(detail:cageLevel:sweepDetail:)` takes it.
    /// Without `loose`, the loose lines are left out (`looseLines`).
    public func edgeLines(detail: ModelerDetail, sweepDetail: ModelerDetail? = nil, loose: Bool = true) -> [[Vec3]] {
        let uses = edgeUses()
        var out: [[Vec3]] = []
        let soft = softenings?.isEmpty == false ? softened(detail: detail).lines : nil
        if let soft {
            out = soft
            // Rounds draw the faces' lines; loose lines are drawn as they are.
            if loose { out += looseLines(detail: detail) }
        }
        for id in edges.keys.sorted() where soft == nil && (loose || !wires.contains(id)) {
            let faces = Set((uses[id] ?? []).map(\.face))
            if faces.count == 1, (uses[id]?.count ?? 0) > 1 { continue }
            out.append(samples(of: id, detail: detail))
        }
        let done = finishedPieces(detail: sweepDetail ?? detail, cageLevel: .view)
        let finished = Set(done.map(\.target)), apart = finishedMembers(finished)
        for p in done { out += p.mesh.edgeLines }
        for (id, m) in sweepMeshes(detail: sweepDetail ?? detail) where !finished.contains(id) { out += m.edgeLines }
        let bare = loose ? [] : loosePaths
        for id in (paths ?? [:]).keys.sorted() where !bare.contains(id) { out.append(pathPoints(id, detail: detail)) }
        for (id, m) in skinMeshes(detail: sweepDetail ?? detail) where !apart.contains(id) { out += m.edgeLines }
        return out
    }

    /// The lines drawn that bound no face (`wires`), as runs of points: the
    /// view draws them apart, so a line lying over a face it does not divide
    /// never passes for a split.
    public func looseLines(detail: ModelerDetail) -> [[Vec3]] {
        wires.sorted().map { samples(of: $0, detail: detail) } + loosePaths.sorted().map { pathPoints($0, detail: detail) }
    }

    /// The drawn curves no surface is made from and no shape fills: ones
    /// waiting for a surface or a sweep, and ones that only cut a surface.
    /// Drawn as loose lines are, for a dark line is lost on the dark ground.
    var loosePaths: Set<Int> {
        guard let paths, !paths.isEmpty else { return [] }
        let cuts = skinPaths
        let edges = Set((skins ?? [:]).values.flatMap(\.madeFrom).compactMap { if case .path(let id) = $0 { id } else { nil } })
        return Set(paths.keys.filter { id in
            !edges.contains(id) && (cuts.contains(id) || shapeTriangles(id, detail: .coarse) == nil)
        })
    }
}
