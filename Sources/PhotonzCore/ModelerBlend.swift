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
// * Tangent through the middle. With three or more shapes each place on the
//   outline runs on a smooth (Catmull-Rom) curve through its shapes, so the
//   solid has no kink at a middle shape.
// * Where along the path the change happens is a curve: even, ease in, ease
//   out, or in and out (`ModelerBlendEase`).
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

/// A shape the sweep turns into, at a place along its path.
public struct ModelerBlendSection: Hashable, Codable, Sendable {
    /// Read across and up in the path's frame where it stands, as the start
    /// profile is read at the start (`ModelerSweep.frame(of:hold:at:)`).
    public var profile: ModelerProfile
    /// How far along the path it stands: 0 the start, 1 the end.
    public var at: Double
    /// A turn of its seam round its outline past where the match put it, as
    /// a fraction of the way round (0.25 is a quarter of the way).
    public var turn: Double

    public init(profile: ModelerProfile, at: Double, turn: Double = 0) {
        self.profile = profile
        self.at = at
        self.turn = turn
    }
}

/// The shapes a sweep blends through after its start profile, in order
/// along the path, and how it moves between them.
public struct ModelerBlend: Hashable, Codable, Sendable {
    public var sections: [ModelerBlendSection]
    public var ease: ModelerBlendEase

    public init(sections: [ModelerBlendSection], ease: ModelerBlendEase = .even) {
        self.sections = sections
        self.ease = ease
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
    var ease: ModelerBlendEase

    /// Columns that are a corner of some shape (their shading is split).
    var cornerAny: [Bool] { (0..<(rows.first?.count ?? 0)).map { c in corner.contains { $0[c] } } }
    /// Columns that are a corner of every shape (drawn as an edge).
    var cornerAll: [Bool] { (0..<(rows.first?.count ?? 0)).map { c in corner.allSatisfy { $0[c] } } }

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
        // Each outline anticlockwise, as flat points with its corners.
        var loops: [[ModelerXY]] = []
        var corners: [[Bool]] = []
        for p in profiles {
            var (pts, corner) = p.outline.points(detail: detail)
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
        }
        let walked = loops.map(Walked.init)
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
                var u = s / w.length - offset[k]
                u -= u.rounded(.down)
                if u >= 1 - 1e-12 { u = 0 }
                marks.append((u, corners[k][i]))
            }
        }
        marks.sort { $0.u < $1.u }
        // Places closer than this along the outline are one column; a corner
        // wins the place when only one of them is a corner.
        let merge = 1e-3
        var columns: [(u: Double, corner: Bool)] = []
        for m in marks {
            if let last = columns.last, m.u - last.u < merge, !(m.corner && last.corner) {
                if m.corner, !last.corner { columns[columns.count - 1] = m }
                continue
            }
            columns.append(m)
        }
        // The seam (column 0) is the start shape's start.
        if let last = columns.last, columns.count > 1, 1 - last.u < merge, !(last.corner && (columns.first?.corner ?? false)) {
            if last.corner { columns[0] = (0, true) }
            columns.removeLast()
        }
        if let first = columns.first, first.u != 0 { columns[0].u = 0 }
        guard columns.count >= 3 else { throw ModelerError.tooFewCorners }
        var rows: [[ModelerXY]] = []
        var cornerRows: [[Bool]] = []
        for (k, w) in walked.enumerated() {
            rows.append(columns.map { w.point(at: $0.u + offset[k]) })
            cornerRows.append(columns.map { c in w.hasCorner(at: c.u + offset[k], within: merge, corners: corners[k]) })
        }
        self.rows = rows
        self.at = at
        self.corner = cornerRows
        self.ease = blend.ease
    }

    /// The shape a fraction `t` of the way along the path: on a smooth curve
    /// through the shapes, eased between each pair, and held past the last.
    func shape(at t: Double) -> [ModelerXY] {
        let n = rows.count
        guard n > 1, let last = at.last else { return rows.first ?? [] }
        if t >= last { return rows[n - 1] }
        var k = 0
        while k + 1 < n - 1, t >= at[k + 1] { k += 1 }
        let span = at[k + 1] - at[k]
        let s = ease.amount((t - at[k]) / span)
        // Hermite through k and k+1 with Catmull-Rom tangents (per unit along
        // the path); the ends take the straight line to their neighbour.
        let h00 = 2 * s * s * s - 3 * s * s + 1, h10 = s * s * s - 2 * s * s + s
        let h01 = -2 * s * s * s + 3 * s * s, h11 = s * s * s - s * s
        func tangent(_ i: Int, _ c: Int) -> ModelerXY {
            let lo = max(0, i - 1), hi = min(n - 1, i + 1)
            let d = at[hi] - at[lo]
            let a = rows[lo][c], b = rows[hi][c]
            return ModelerXY((b.x - a.x) / d, (b.y - a.y) / d)
        }
        return rows[k].indices.map { c in
            let p0 = rows[k][c], p1 = rows[k + 1][c]
            let m0 = tangent(k, c), m1 = tangent(k + 1, c)
            return ModelerXY(h00 * p0.x + h10 * span * m0.x + h01 * p1.x + h11 * span * m1.x,
                             h00 * p0.y + h10 * span * m0.y + h01 * p1.y + h11 * span * m1.y)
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
        let s = ease.amount((t - at[k]) / (at[k + 1] - at[k]))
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
