import Foundation

// MARK: - Follow Path that blends: one shape at the start, another at the end
//
// SketchUp's Follow Me carries one profile along a path unchanged. Here a
// sweep can carry its profile into other shapes placed along the path (a
// square at one end, a circle at the other; a third shape in the middle), and
// the solid turns smoothly from each into the next. No rule says the shapes
// must match:
//
// * Matched by length round each outline, starts lined up. Matching point k
//   to point k twists a blend between shapes drawn with different counts (a
//   square's 4 corners against a circle's 48 samples). Instead each outline is
//   read by how far round it a point lies (0 at its start, 1 back at it), the
//   later shape is turned round its outline to the turn that lies nearest the
//   one before it (both centred and scaled to the same size first, so a small
//   circle into a large rectangle still lines up), and every shape is read at
//   the same set of places: each one's own corners and samples, so a square
//   keeps its corners exactly and a circle keeps its curve. A person can turn
//   the match further (`ModelerBlendSection.turn`).
// * Corners soften rather than sliver. A corner of one shape that is smooth
//   in the next (a square into a circle) is carried as a crease whose
//   shading softens along the way: sharp at the square, smooth at the circle.
// * Smooth through the middle. With three or more shapes each place on the
//   outline runs on a cubic spline through its shapes, so neither the slope
//   nor the curvature jumps at a middle shape.
// * Shapes with the same stretches (a bonnet's row of sections) go stretch
//   for stretch, and points drawn along a curve are read as that curve
//   (`ModelerBlendSmooth.swift`).
// * Where along the path the change happens is a curve: even, ease in, ease
//   out, or in and out (`ModelerBlendEase`), or one a person draws
//   (`ModelerBlend.curve`, the same `cubic-bezier` curve keys are drawn with).
//   Tests: `ModelerBlendCurveTests`.
//
// The path, its no-twist frame, its mitres and its fold trimming are the
// plain sweep's (`ModelerSweep.mesh`); only the shape at each joint changes.
// Tests: `ModelerBlendTests`.

/// Where along the path a blend makes its change.
public enum ModelerBlendEase: String, Hashable, Codable, Sendable, CaseIterable {
    /// The same amount everywhere along the path.
    case even
    /// Slow at first, the change mostly near the end.
    case easeIn
    /// Most of the change at the start, slowing into the end.
    case easeOut
    /// Slow at both ends, quickest in the middle.
    case easeInOut

    /// How far through the change a fraction `t` of the way along is.
    public func amount(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        switch self {
        case .even: return t
        case .easeIn: return t * t
        case .easeOut: return 1 - (1 - t) * (1 - t)
        case .easeInOut: return t * t * (3 - 2 * t)
        }
    }

    /// What a person reads for it.
    public var label: String {
        switch self {
        case .even: "Even"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .easeInOut: "Ease In and Out"
        }
    }
}

/// Where a blend's shape was drawn: its own axes in the plane it lies in.
/// A shape with a facing keeps it: the solid meets it exactly as drawn
/// (not stood square to the path), tilting from one shape's facing to the
/// next along the way. Its profile is read on these axes, about the point
/// where the path meets it.
public struct ModelerBlendFacing: Hashable, Codable, Sendable {
    public var across: Vec3
    public var up: Vec3

    public init(across: Vec3, up: Vec3) {
        self.across = across
        self.up = up
    }

    /// The way the shape looks (either side; the sweep takes the one the
    /// path leaves by).
    public var normal: Vec3 { across.cross(up).normalized }
}

/// A shape the sweep turns into, at a place along its path.
public struct ModelerBlendSection: Hashable, Codable, Sendable {
    /// Read across and up in the path's frame where it stands, as the start
    /// profile is read at the start (`ModelerSweep.frame(of:hold:at:)`), or
    /// on its own axes when it keeps its facing.
    public var profile: ModelerProfile
    /// How far along the path it stands: 0 the start, 1 the end.
    public var at: Double
    /// A turn of its seam round its outline past where the match put it, as
    /// a fraction of the way round (0.25 is a quarter of the way).
    public var turn: Double
    /// Kept where it was drawn, tilted to the path (nil: square to it).
    public var facing: ModelerBlendFacing?

    public init(profile: ModelerProfile, at: Double, turn: Double = 0, facing: ModelerBlendFacing? = nil) {
        self.profile = profile
        self.at = at
        self.turn = turn
        self.facing = facing
    }
}

/// The shapes a sweep blends through after its start profile, in order
/// along the path, and how it moves between them.
public struct ModelerBlend: Hashable, Codable, Sendable {
    public var sections: [ModelerBlendSection]
    public var ease: ModelerBlendEase
    /// The start profile kept where it was drawn (nil: square to the path).
    public var startFacing: ModelerBlendFacing?
    /// A curve the person drew for where the change happens (two handles of
    /// a `cubic-bezier`); it wins over `ease`. Nil: the named ease.
    public var curve: EasingCurve?

    public init(sections: [ModelerBlendSection], ease: ModelerBlendEase = .even, startFacing: ModelerBlendFacing? = nil,
                curve: EasingCurve? = nil) {
        self.sections = sections
        self.ease = ease
        self.startFacing = startFacing
        self.curve = curve
    }

    /// How far through the change a fraction `t` of the way from one shape
    /// to the next is: the drawn curve's, else the named ease's.
    public func amount(_ t: Double) -> Double {
        if let curve { return curve.value(at: min(1, max(0, t))) }
        return ease.amount(t)
    }

    /// What it reads as for an agent: the ease's name, or the drawn curve
    /// as `cubic-bezier(x1, y1, x2, y2)`.
    public var easeWord: String { curve?.title ?? ease.rawValue }

    /// Whether any of its shapes keeps the facing it was drawn with.
    public var keepsFacing: Bool { startFacing != nil || sections.contains { $0.facing != nil } }

    /// The steepest a path may meet a shape it keeps the facing of: closer
    /// than this to lying in the shape's plane, the solid would have to lie
    /// flat in it (radians from the plane).
    public static let shallowestMeeting = 5 * Double.pi / 180

    /// How a path running `along` meets a shape facing `normal`: its angle
    /// out of the shape's plane (0 lying in it, pi/2 straight out).
    public static func meeting(_ along: Vec3, _ normal: Vec3) -> Double {
        let d = along.normalized, n = normal.normalized
        return asin(min(1, abs(d.dot(n))))
    }

    /// The tilt that takes a path's frame (`along`, `across`, `up`) to a
    /// shape facing `facing`: the smallest turn of `along` onto the shape's
    /// normal (the side the path leaves by), as a turn in the frame's own
    /// across and up (radians), and the frame's across and up so turned,
    /// lying in the shape's plane.
    static func tilt(along d: Vec3, across x: Vec3, up u: Vec3, to facing: ModelerBlendFacing)
        -> (local: ModelerXY, across: Vec3, up: Vec3) {
        var n = facing.normal
        if n.dot(d) < 0 { n = -n }
        let axis = d.cross(n)
        let s = axis.length
        guard s > 1e-12 else { return (ModelerXY(0, 0), x, u) }
        let k = axis * (1 / s)
        let angle = atan2(s, d.dot(n))
        return (ModelerXY(k.dot(x) * angle, k.dot(u) * angle),
                ModelerCurveSampler.rotate(x, about: k, by: angle).normalized,
                ModelerCurveSampler.rotate(u, about: k, by: angle).normalized)
    }

    /// A profile read on `facing`'s axes, read again on `across` and `up`
    /// (both lying in the same plane): a turn, or a mirror when the two
    /// pairs run opposite ways round.
    static func reread(_ profile: ModelerProfile, from facing: ModelerBlendFacing, across: Vec3, up: Vec3) -> ModelerProfile {
        profile.mapped { p in
            let w = facing.across * p.x + facing.up * p.y
            return ModelerXY(w.dot(across), w.dot(up))
        }
    }
}

// MARK: Matching shapes

/// Every shape of a blend read at the same places round its outline.
struct ModelerBlendMatch {
    /// `rows[k][c]`: shape k (0 the start profile) at column c.
    var rows: [[ModelerXY]]
    /// Where each shape stands along the path, 0 to 1.
    var at: [Double]
    /// `corner[k][c]`: column c is a corner of shape k.
    var corner: [[Bool]]
    /// How far through the change each fraction between two shapes is.
    var timing: ModelerBlend

    /// Columns that are a corner of some shape (their shading is split).
    var cornerAny: [Bool] { (0..<(rows.first?.count ?? 0)).map { c in corner.contains { $0[c] } } }
    /// Columns that are a corner of every shape (drawn as an edge).
    var cornerAll: [Bool] { (0..<(rows.first?.count ?? 0)).map { c in corner.allSatisfy { $0[c] } } }

    /// `degenerate[k]`: shape k is a line or a curve, not a closed shape
    /// (an outline that runs out along it and back, with no area).
    var degenerate: [Bool]
    /// Every shape is a line or a curve: the blend is an open sheet, made of
    /// the columns from 0 to `halfColumn` (out along the lines) only.
    var sheet: Bool { !degenerate.isEmpty && degenerate.allSatisfy { $0 } }
    /// The column at the far end of the lines (half way round), for a sheet.
    var halfColumn: Int

    /// The slope each column runs through each shape with (per unit along).
    private var slopes: [[ModelerXY]]

    private init(rows: [[ModelerXY]], at: [Double], corner: [[Bool]], timing: ModelerBlend, degenerate: [Bool], halfColumn: Int) {
        self.rows = rows
        self.at = at
        self.corner = corner
        self.timing = timing
        self.degenerate = degenerate
        self.halfColumn = halfColumn
        slopes = Self.slopes(rows, at: at)
    }

    init(start: ModelerProfile, blend: ModelerBlend, detail: ModelerDetail) throws {
        let profiles = [start] + blend.sections.map(\.profile)
        guard profiles.allSatisfy(\.holes.isEmpty) else {
            throw ModelerError.wouldBreak("a shape with a hole cannot blend yet")
        }
        var at = [0.0]
        for s in blend.sections {
            guard s.at.isFinite, s.at > (at.last ?? 0) + 1e-9, s.at <= 1 + 1e-9 else {
                throw ModelerError.wouldBreak("the shapes of a blend must stand in order along the path")
            }
            at.append(min(1, s.at))
        }
        // Shapes with the same stretches go stretch for stretch, unless a
        // person turned one by hand (`ModelerBlendSmooth.swift`).
        if blend.sections.allSatisfy({ $0.turn == 0 }), let same = ModelerBlendStretches(profiles, detail: detail) {
            self.init(rows: same.rows, at: at, corner: same.corner, timing: blend, degenerate: profiles.map { _ in false }, halfColumn: 0)
            return
        }
        // Each outline anticlockwise, as flat points with its corners. A line
        // or a curve (out along it and back, no area) is kept as its way out
        // mirrored exactly, so its two sides meet point for point.
        var loops: [[ModelerXY]] = []
        var corners: [[Bool]] = []
        var degenerate: [Bool] = []
        for p in profiles {
            var (pts, corner) = p.outline.points(detail: detail)
            if let smooth = ModelerBlendStretches([p], detail: detail), smooth.curved { (pts, corner) = (smooth.rows[0], smooth.corner[0]) }
            if let line = Self.mirrored(pts, corner) {
                loops.append(line.points)
                corners.append(line.corner)
                degenerate.append(true)
                continue
            }
            guard pts.count >= 3 else { throw ModelerError.tooFewCorners }
            let area = ModelerTriangulate.signedArea(pts.map { ($0.x, $0.y) })
            guard abs(area) > 1e-14 else { throw ModelerError.tooFewCorners }
            if area < 0 {
                // Reversed, the loop still starts at the same point.
                pts = [pts[0]] + pts.dropFirst().reversed()
                corner = [corner[0]] + corner.dropFirst().reversed()
            }
            loops.append(pts)
            corners.append(corner)
            degenerate.append(false)
        }
        let walked = loops.map(Walked.init)
        // Places closer than this along the outline are one column; a corner
        // wins the place when only one of them is a corner.
        let merge = 1e-3
        var rows: [[ModelerXY]] = []
        var cornerRows: [[Bool]] = []
        // `fold[c]`: for a blend with a line, where column c lies on the line's
        // way out (0 to 0.5).
        var fold: [Double] = []
        if let k0 = degenerate.firstIndex(of: true) {
            // A line among the shapes: every shape is matched by the line's two
            // ends, not by how far round it a point lies.
            let byLine = try Self.byLine(walked, corners: corners, degenerate: degenerate, line: k0,
                                         turns: [0] + blend.sections.map(\.turn), detail: detail, merge: merge)
            rows = byLine.rows
            cornerRows = byLine.corner
            fold = byLine.fold
        } else {
            // Each shape's seam turned to lie nearest the one before.
            var offset = [0.0]
            for k in 1..<max(1, walked.count) {
                let best = Self.bestTurn(walked[k - 1], from: offset[k - 1], walked[k])
                offset.append(best + blend.sections[k - 1].turn)
            }
            // The columns: every shape's own points, read on the common turn.
            var marks: [(u: Double, corner: Bool)] = []
            for (k, w) in walked.enumerated() {
                for (i, s) in w.cumulative.dropLast().enumerated() {
                    marks.append((Self.frac(s / w.length - offset[k]), corners[k][i]))
                }
            }
            var columns = Self.merged(marks, within: merge)
            // The seam (column 0) is the start shape's start.
            if let last = columns.last, columns.count > 1, 1 - last.u < merge, !(last.corner && (columns.first?.corner ?? false)) {
                if last.corner { columns[0] = (0, true) }
                columns.removeLast()
            }
            if let first = columns.first, first.u != 0 { columns[0].u = 0 }
            guard columns.count >= 3 else { throw ModelerError.tooFewCorners }
            for (k, w) in walked.enumerated() {
                rows.append(columns.map { w.point(at: $0.u + offset[k]) })
                cornerRows.append(columns.map { c in w.hasCorner(at: c.u + offset[k], within: merge, corners: corners[k]) })
            }
        }
        self.init(rows: rows, at: at, corner: cornerRows, timing: blend, degenerate: degenerate,
                  halfColumn: fold.firstIndex(where: { $0 >= 0.5 }) ?? 0)
        if degenerate.allSatisfy({ $0 }), halfColumn == 0 { throw ModelerError.tooFewCorners }
    }

    /// A loop that runs out along a line or a curve and back (no area, each
    /// point met again on the way back) as its way out and that way exactly
    /// mirrored; nil when it encloses a shape.
    static func mirrored(_ pts: [ModelerXY], _ corner: [Bool]) -> (points: [ModelerXY], corner: [Bool])? {
        let n = pts.count
        guard n >= 2 else { return nil }
        var cum = [0.0]
        for i in 0..<n {
            let a = pts[i], b = pts[(i + 1) % n]
            cum.append(cum[i] + hypot(b.x - a.x, b.y - a.y))
        }
        guard let total = cum.last, total > 1e-12 else { return nil }
        let area = ModelerTriangulate.signedArea(pts.map { ($0.x, $0.y) })
        guard abs(area) <= 1e-9 * total * total else { return nil }
        // The turn back: the point half way round.
        guard let ib = (1..<n).min(by: { abs(cum[$0] - total / 2) < abs(cum[$1] - total / 2) }) else { return nil }
        let out = Array(pts[0...ib])
        // Each point of the way back lies on the way out.
        let back = Array(pts[ib...]) + [pts[0]]
        let reach = 1e-6 * total
        func near(_ p: ModelerXY) -> Bool {
            for i in 0..<(out.count - 1) {
                let a = out[i], b = out[i + 1]
                let d = ModelerBody.distance(from: p.v3, toSegment: a.v3, b.v3)
                if d <= reach + 1e-12 { return true }
            }
            return false
        }
        guard back.allSatisfy(near) else { return nil }
        let outCorner = Array(corner[0...ib])
        return (out + out.dropFirst().dropLast().reversed(), outCorner + outCorner.dropFirst().dropLast().reversed())
    }

    /// `u` wrapped into 0 up to 1.
    static func frac(_ u: Double) -> Double {
        var f = u - u.rounded(.down)
        if f >= 1 - 1e-12 { f = 0 }
        return f
    }

    /// Places in order, those closer than `within` made one; a corner wins
    /// the place when only one of them is a corner.
    static func merged(_ marks: [(u: Double, corner: Bool)], within: Double) -> [(u: Double, corner: Bool)] {
        var columns: [(u: Double, corner: Bool)] = []
        for m in marks.sorted(by: { $0.u < $1.u }) {
            if let last = columns.last, m.u - last.u < within, !(m.corner && last.corner) {
                if m.corner, !last.corner { columns[columns.count - 1] = m }
                continue
            }
            columns.append(m)
        }
        return columns
    }

    /// A blend with a line among its shapes, matched by the line's two ends.
    ///
    /// Every shape is read on one common way round, `t` from 0 to 1, in four
    /// stretches: the first end (0 to `cap`), the way out along the line
    /// (`cap` to 0.5), the far end (0.5 to 0.5 + `cap`) and the way back. A
    /// line sits at its first end, runs out along itself, sits at its far end
    /// and runs back. A shape (`ends(of:)`) holds at each end the corners on
    /// that side of its middle, the edges between them shrinking to the
    /// line's end there, and spreads the two stretches left evenly along the
    /// line. So a square standing over a line parallel to it is a wedge: its
    /// two sides shrink to the line's ends and its top and bottom run along
    /// it. `cap` is 0 when every shape meets each end at one point (a circle,
    /// a diamond, another line).
    static func byLine(_ walked: [Walked], corners: [[Bool]], degenerate: [Bool], line k0: Int, turns: [Double],
                       detail: ModelerDetail, merge: Double)
        throws -> (rows: [[ModelerXY]], corner: [[Bool]], fold: [Double]) {
        func direction(_ w: Walked) -> ModelerXY {
            let a = w.point(at: 0), b = w.point(at: 0.5)
            return ModelerXY(b.x - a.x, b.y - a.y)
        }
        let d0 = direction(walked[k0])
        let dl = hypot(d0.x, d0.y)
        guard dl > 1e-12 else { throw ModelerError.tooFewCorners }
        let d = ModelerXY(d0.x / dl, d0.y / dl)
        // Each line read forwards or reversed (it runs the first line's way,
        // or is turned a half by hand); each shape's place at the four knots.
        var flipped = [Bool](repeating: false, count: walked.count)
        var knots = [[Double]](repeating: [], count: walked.count)
        for (k, w) in walked.enumerated() {
            if degenerate[k] {
                let dk = direction(w)
                let halves = Int((turns[k] * 2).rounded())
                flipped[k] = (k != k0 && dk.x * d.x + dk.y * d.y < 0) != (abs(halves) % 2 == 1)
                continue
            }
            knots[k] = Self.ends(of: w, corners: corners[k], along: d).map { $0 + turns[k] }
        }
        let cap = knots.contains { $0.count == 4 && ($0[1] - $0[0] > 1e-9 || $0[3] - $0[2] > 1e-9) } ? 0.05 : 0
        let tk = [0, cap, 0.5, 0.5 + cap, 1]
        /// Where the line's way out a column `t` stands, 0 to 0.5.
        func foldOf(_ t: Double) -> Double {
            if t <= cap { return 0 }
            if t <= 0.5 { return 0.5 * (t - cap) / (0.5 - cap) }
            if t <= 0.5 + cap { return 0.5 }
            return 0.5 * (1 - (t - 0.5 - cap) / (0.5 - cap))
        }
        /// Shape k's place round its outline at `t`.
        func place(_ k: Int, _ t: Double) -> Double {
            let u = knots[k] + [knots[k][0] + 1]
            for i in 0..<4 where t <= tk[i + 1] || i == 3 {
                let s = tk[i + 1] > tk[i] ? (t - tk[i]) / (tk[i + 1] - tk[i]) : 0
                return u[i] + (u[i + 1] - u[i]) * min(1, max(0, s))
            }
            return u[0]
        }
        /// The `t` of shape k's place `u` round its outline.
        func column(_ k: Int, _ u: Double) -> Double {
            let us = knots[k] + [knots[k][0] + 1]
            let v = us[0] + frac(u - us[0])
            for i in 0..<4 where v <= us[i + 1] + 1e-12 {
                let run = us[i + 1] - us[i]
                return run > 1e-12 ? tk[i] + (tk[i + 1] - tk[i]) * (v - us[i]) / run : tk[i]
            }
            return 0
        }
        // The columns. Along the line: every shape's own points and the line
        // read finely along its length (it has only its ends as points when
        // straight), so a panel between two lines bends smoothly and a
        // wedge's sides run evenly to its edge. Each is a place on the line's
        // way out, `fold`, met on the way back too, so the line's two sides
        // meet point for point. At the ends: the points a shape holds there.
        var onLine: [(u: Double, corner: Bool)] = []
        var atEnds: [(t: Double, fold: Double, corner: Bool)] = []
        let along = max(16, min(256, Int((Double.pi / max(detail.maxAngle, 1e-3)).rounded(.up))))
        onLine += (0...along).map { (0.5 * Double($0) / Double(along), false) }
        for (k, w) in walked.enumerated() {
            for (i, s) in w.cumulative.dropLast().enumerated() {
                let u = s / w.length
                if degenerate[k] {
                    // The way out only; the way back is the same points.
                    guard u <= 0.5 + 1e-12 else { continue }
                    onLine.append((flipped[k] ? 0.5 - u : u, corners[k][i]))
                    continue
                }
                let t = column(k, u)
                if t > 1e-12, t < cap - 1e-12 {
                    atEnds.append((t, 0, corners[k][i]))
                } else if t > 0.5 + 1e-12, t < 0.5 + cap - 1e-12 {
                    atEnds.append((t, 0.5, corners[k][i]))
                } else {
                    onLine.append((foldOf(t), corners[k][i]))
                }
            }
        }
        var places = merged(onLine.map { (min(0.5, max(0, $0.u)), $0.corner) }, within: merge)
        // The line's two ends are always places of their own, exactly.
        if let first = places.first, first.u != 0 { places[0].u = 0 }
        if let last = places.last, abs(last.u - 0.5) < merge { places[places.count - 1].u = 0.5 } else { places.append((0.5, false)) }
        // Two corners a rounding apart (two lines' ends) are one place, an
        // end exactly when either is.
        places = places.reduce(into: []) { out, p in
            guard let last = out.last, p.u - last.u < 1e-9 else { out.append(p); return }
            out[out.count - 1] = (p.u == 0.5 ? 0.5 : last.u, last.corner || p.corner)
        }
        var columns: [(t: Double, fold: Double)] = [(0, 0), (0.5 + cap, 0.5)]
        for p in places {
            columns.append((cap + p.u / 0.5 * (0.5 - cap), p.u))
            if p.u > 0, p.u < 0.5 { columns.append((0.5 + cap + (0.5 - p.u) / 0.5 * (0.5 - cap), p.u)) }
        }
        for e in merged(atEnds.map { ($0.t, $0.corner) }, within: merge) { columns.append((e.u, e.u < 0.5 ? 0 : 0.5)) }
        columns.sort { $0.t < $1.t }
        // Two at the very same place (an end with nothing held there) are one.
        columns = columns.reduce(into: []) { out, c in
            if let last = out.last, c.t - last.t < 1e-9 { return }
            out.append(c)
        }
        guard columns.count >= 3 else { throw ModelerError.tooFewCorners }
        var rows: [[ModelerXY]] = []
        var cornerRows: [[Bool]] = []
        for (k, w) in walked.enumerated() {
            if degenerate[k] {
                // Read on the way out only: a column and its mirror are the
                // very same point.
                let f = columns.map { flipped[k] ? 0.5 - $0.fold : $0.fold }
                rows.append(f.map { w.point(at: $0) })
                cornerRows.append(f.map { w.hasCorner(at: $0, within: merge, corners: corners[k]) })
                continue
            }
            let u = columns.map { place(k, $0.t) }
            rows.append(u.map { w.point(at: $0) })
            cornerRows.append(u.map { w.hasCorner(at: $0, within: merge, corners: corners[k]) })
        }
        return (rows, cornerRows, columns.map(\.fold))
    }

    /// Where a shape meets a line running `d` (a unit direction): the stretch
    /// of its outline held at the line's first end and the one held at its
    /// far end, as four places round it in order (first end's start and end,
    /// far end's start and end; the later ones may run past 1).
    ///
    /// Its corners on the first end's side of its middle (along `d`), joined
    /// by edges that stay on that side, are held at the first end: the run of
    /// them holding the corner furthest that way. The far end likewise. A
    /// corner level with the middle goes to neither. A side with no corner
    /// is held at its one point furthest that way (the middle of them when
    /// several tie, as along a flat edge).
    static func ends(of w: Walked, corners: [Bool], along d: ModelerXY) -> [Double] {
        let n = w.points.count
        let samples = (0..<256).map { w.point(at: Double($0) / 256) }
        let cx = samples.reduce(0) { $0 + $1.x } / 256, cy = samples.reduce(0) { $0 + $1.y } / 256
        let spread = (samples.reduce(0) { $0 + ($1.x - cx) * ($1.x - cx) + ($1.y - cy) * ($1.y - cy) } / 256).squareRoot()
        let tol = 1e-3 * max(spread, 1e-12)
        let p = w.points.map { ($0.x - cx) * d.x + ($0.y - cy) * d.y }
        let u = (0..<n).map { w.cumulative[$0] / w.length }
        func side(_ i: Int) -> Int? { p[i] < -tol ? 0 : (p[i] > tol ? 1 : nil) }
        let cornerAt = (0..<n).filter { $0 < corners.count && corners[$0] }
        // Whether the outline from point a on to point b stays on side e.
        func stays(_ a: Int, _ b: Int, _ e: Int) -> Bool {
            var i = (a + 1) % n
            while i != b {
                if side(i) != e { return false }
                i = (i + 1) % n
            }
            return true
        }
        func held(_ e: Int) -> (Double, Double) {
            let better: (Double, Double) -> Bool = e == 0 ? { $0 < $1 } : { $0 > $1 }
            let mine = cornerAt.filter { side($0) == e }
            if let far = mine.min(by: { better(p[$0], p[$1]) }), let j = cornerAt.firstIndex(of: far) {
                let m = cornerAt.count
                var first = j, last = j, taken = 1
                while taken < m {
                    let prev = cornerAt[(first - 1 + m) % m]
                    guard side(prev) == e, stays(prev, cornerAt[first], e) else { break }
                    first = (first - 1 + m) % m
                    taken += 1
                }
                while taken < m {
                    let next = cornerAt[(last + 1) % m]
                    guard side(next) == e, stays(cornerAt[last], next, e) else { break }
                    last = (last + 1) % m
                    taken += 1
                }
                let a = u[cornerAt[first]]
                return (a, a + frac(u[cornerAt[last]] - a))
            }
            // No corner this side: the point furthest that way, the middle of
            // a run that ties.
            guard let best = (0..<n).min(by: { better(p[$0], p[$1]) }) else { return (0, 0) }
            let level = 1e-9 * max(spread, 1e-12)
            var lo = best, hi = best, taken = 1
            while taken < n, abs(p[(lo - 1 + n) % n] - p[best]) <= level { lo = (lo - 1 + n) % n; taken += 1 }
            while taken < n, abs(p[(hi + 1) % n] - p[best]) <= level { hi = (hi + 1) % n; taken += 1 }
            let a = u[lo], mid = a + frac(u[hi] - a) / 2
            return (mid, mid)
        }
        let first = held(0), far = held(1)
        let a0 = frac(first.0)
        let a1 = a0 + (first.1 - first.0)
        var b0 = a0 + frac(far.0 - a0)
        if b0 < a1 { b0 = a1 }
        let b1 = min(a0 + 1, b0 + (far.1 - far.0))
        return [a0, a1, b0, b1]
    }

    /// The shape a fraction `t` of the way along the path: on a smooth curve
    /// through the shapes, eased between each pair, and held past the last.
    func shape(at t: Double) -> [ModelerXY] {
        Self.through(rows, slopes: slopes, at: at, amount: timing.amount, t: t)
    }

    /// Values (rows of points, one row per place) a fraction `t` of the way
    /// along: on a smooth curve through them, eased between each pair, and
    /// held past the last.
    static func through(_ rows: [[ModelerXY]], slopes: [[ModelerXY]], at: [Double], amount: (Double) -> Double, t: Double) -> [ModelerXY] {
        let n = rows.count
        guard n > 1, let last = at.last else { return rows.first ?? [] }
        if t >= last { return rows[n - 1] }
        var k = 0
        while k + 1 < n - 1, t >= at[k + 1] { k += 1 }
        let span = at[k + 1] - at[k]
        let s = amount((t - at[k]) / span)
        return rows[k].indices.map { c in
            ModelerSplineSlopes.point(rows[k][c], slopes[k][c], rows[k + 1][c], slopes[k + 1][c], h: span, s)
        }
    }

    /// How much of a crease column `c` carries a fraction `t` along: 1 where
    /// it is a corner, 0 where it is smooth, eased between.
    func creaseAmount(_ c: Int, at t: Double) -> Double {
        let n = rows.count
        guard n > 1, let last = at.last else { return corner.first?[c] == true ? 1 : 0 }
        if t >= last { return corner[n - 1][c] ? 1 : 0 }
        var k = 0
        while k + 1 < n - 1, t >= at[k + 1] { k += 1 }
        let s = timing.amount((t - at[k]) / (at[k + 1] - at[k]))
        return (corner[k][c] ? 1 : 0) * (1 - s) + (corner[k + 1][c] ? 1 : 0) * s
    }

    /// The turn of `b` round its outline (0 to 1) that lies nearest `a`
    /// turned by `aTurn`, both centred and scaled to the same size.
    static func bestTurn(_ a: Walked, from aTurn: Double, _ b: Walked) -> Double {
        let n = 128
        let pa = a.normalised(samples: n, turn: aTurn)
        let bs = b.normalised(samples: 1024, turn: 0)
        func cost(_ off: Double) -> Double {
            var sum = 0.0
            for i in 0..<n {
                var u = Double(i) / Double(n) + off
                u -= u.rounded(.down)
                let q = bs[min(1023, Int(u * 1024))]
                let p = pa[i]
                sum += (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)
            }
            return sum
        }
        var best = (off: 0.0, cost: Double.infinity)
        for i in 0..<256 {
            let off = Double(i) / 256
            let c = cost(off)
            // Ties go to the smaller turn, so a match that is already right stays.
            if c < best.cost - 1e-9 { best = (off, c) }
        }
        // Finer, about the best.
        var lo = best.off - 1.0 / 256, hi = best.off + 1.0 / 256
        for _ in 0..<30 {
            let m1 = lo + (hi - lo) / 3, m2 = hi - (hi - lo) / 3
            if cost(m1) < cost(m2) { hi = m2 } else { lo = m1 }
        }
        let fine = (lo + hi) / 2
        let off = cost(fine) < best.cost ? fine : best.off
        return off - off.rounded(.down)
    }

    /// An outline read by how far round it a point lies.
    struct Walked {
        var points: [ModelerXY]
        /// Length to each point, the last entry the whole way round.
        var cumulative: [Double]
        var length: Double { cumulative.last ?? 0 }

        init(_ pts: [ModelerXY]) {
            points = pts
            var c = [0.0]
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                c.append(c[i] + hypot(b.x - a.x, b.y - a.y))
            }
            cumulative = c
        }

        /// The point a fraction `u` of the way round (any number; it wraps).
        func point(at u: Double) -> ModelerXY {
            var f = u - u.rounded(.down)
            if f >= 1 { f = 0 }
            let s = f * length
            // The stretch holding s.
            var lo = 0, hi = points.count
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if cumulative[mid] <= s { lo = mid } else { hi = mid }
            }
            let a = points[lo], b = points[(lo + 1) % points.count]
            let run = cumulative[lo + 1] - cumulative[lo]
            let t = run > 0 ? (s - cumulative[lo]) / run : 0
            return ModelerXY(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        }

        /// Whether a corner of this outline lies within `within` of `u`.
        func hasCorner(at u: Double, within: Double, corners: [Bool]) -> Bool {
            for (i, isCorner) in corners.enumerated() where isCorner {
                var d = abs(cumulative[i] / length - (u - u.rounded(.down)))
                d = min(d, 1 - d)
                if d < within { return true }
            }
            return false
        }

        /// `samples` points evenly round it from `turn`, centred on their
        /// middle and scaled so their spread is 1.
        func normalised(samples n: Int, turn: Double) -> [ModelerXY] {
            let pts = (0..<n).map { point(at: Double($0) / Double(n) + turn) }
            let cx = pts.reduce(0) { $0 + $1.x } / Double(n), cy = pts.reduce(0) { $0 + $1.y } / Double(n)
            let spread = (pts.reduce(0) { $0 + ($1.x - cx) * ($1.x - cx) + ($1.y - cy) * ($1.y - cy) } / Double(n)).squareRoot()
            let k = spread > 0 ? 1 / spread : 1
            return pts.map { ModelerXY(($0.x - cx) * k, ($0.y - cy) * k) }
        }
    }
}
