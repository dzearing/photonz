import Foundation

// MARK: - A blend's surface as one smooth surface
//
// A blend through a row of sections (a bonnet, a hull) has to shade as one
// curved surface, not as the strips between the points it was drawn with:
//
// * Sections with the same stretches are matched stretch for stretch. Matched
//   by length round the outline, the same corner of two sections lands at two
//   different places and the surface ripples between them.
// * Points along a curve are read as that curve. A section drawn as a polygon
//   has a corner at every point; three or more shallow ones in a row (each
//   under `shallowest`) are points on a curve, and the outline runs through
//   them as a cubic spline. A lone shallow corner (a ridge), and every sharper
//   one, is an edge the person drew and stays crisp. A side much longer than
//   the ones beside it stays straight, the curve meeting it without a kink.
// * The run through the sections is a cubic spline too, so its curvature does
//   not jump where a section stands.
// * Shading normals are read off the surface's own slopes along and round it,
//   so uneven rows do not shade unevenly.
//
// Tests: `ModelerBlendSmoothTests`.

/// Slopes of a cubic spline through points at uneven places.
enum ModelerSplineSlopes {
    enum End {
        /// The curve leaves at this slope.
        case clamped(ModelerXY)
        /// The bend of the first stretch runs on unchanged to the end.
        case open
    }

    /// The slope at each of `p` (standing at `x`, rising) that makes the
    /// curve's bend continuous through every inner point.
    static func slopes(_ p: [ModelerXY], at x: [Double], start: End = .open, end: End = .open) -> [ModelerXY] {
        let n = p.count
        guard n > 1 else { return p.map { _ in ModelerXY(0, 0) } }
        let h = (0..<(n - 1)).map { max(1e-12, x[$0 + 1] - x[$0]) }
        let d = (0..<(n - 1)).map { ModelerXY((p[$0 + 1].x - p[$0].x) / h[$0], (p[$0 + 1].y - p[$0].y) / h[$0]) }
        // Three bands: below, on and above the diagonal.
        var lo = [Double](repeating: 0, count: n), on = [Double](repeating: 1, count: n), up = [Double](repeating: 0, count: n)
        var r = [ModelerXY](repeating: ModelerXY(0, 0), count: n)
        // An open end keeps one bend over its stretch; with three points it
        // runs out straight, which strays less past them, and a single
        // stretch leaves toward its other end.
        let (diagonal, beside): (Double, Double) = n > 3 ? (1, 1) : (n == 3 ? (2, 1) : (1, 0))
        switch start {
        case .clamped(let m): r[0] = m
        case .open: (on[0], up[0], r[0]) = (diagonal, beside, ModelerXY(d[0].x * (diagonal + beside), d[0].y * (diagonal + beside)))
        }
        switch end {
        case .clamped(let m): r[n - 1] = m
        case .open: (on[n - 1], lo[n - 1], r[n - 1]) = (diagonal, beside, ModelerXY(d[n - 2].x * (diagonal + beside), d[n - 2].y * (diagonal + beside)))
        }
        for i in stride(from: 1, to: n - 1, by: 1) {
            let a = 1 / h[i - 1], b = 1 / h[i]
            (lo[i], on[i], up[i]) = (a, 2 * (a + b), b)
            r[i] = ModelerXY(3 * (a * d[i - 1].x + b * d[i].x), 3 * (a * d[i - 1].y + b * d[i].y))
        }
        for i in 1..<n {
            let w = lo[i] / on[i - 1]
            on[i] -= w * up[i - 1]
            r[i] = ModelerXY(r[i].x - w * r[i - 1].x, r[i].y - w * r[i - 1].y)
        }
        var m = r
        m[n - 1] = ModelerXY(r[n - 1].x / on[n - 1], r[n - 1].y / on[n - 1])
        for i in stride(from: n - 2, through: 0, by: -1) {
            m[i] = ModelerXY((r[i].x - up[i] * m[i + 1].x) / on[i], (r[i].y - up[i] * m[i + 1].y) / on[i])
        }
        return m
    }

    /// The same for a closed ring: `h[i]` is the run from point i to the next.
    static func ringSlopes(_ p: [ModelerXY], runs h: [Double]) -> [ModelerXY] {
        // Wrapped far enough each way that the ends no longer tell.
        let n = p.count, wrap = 20
        var x = [0.0], q: [ModelerXY] = []
        for j in -wrap..<(n + wrap) {
            let i = ((j % n) + n) % n
            q.append(p[i])
            x.append((x.last ?? 0) + h[i])
        }
        let m = slopes(q, at: x)
        return Array(m[wrap..<(wrap + n)])
    }

    /// The curve between two points `h` apart, a fraction `s` of the way.
    static func point(_ p0: ModelerXY, _ m0: ModelerXY, _ p1: ModelerXY, _ m1: ModelerXY, h: Double, _ s: Double) -> ModelerXY {
        let h00 = 2 * s * s * s - 3 * s * s + 1, h10 = (s * s * s - 2 * s * s + s) * h
        let h01 = -2 * s * s * s + 3 * s * s, h11 = (s * s * s - s * s) * h
        return ModelerXY(h00 * p0.x + h10 * m0.x + h01 * p1.x + h11 * m1.x, h00 * p0.y + h10 * m0.y + h01 * p1.y + h11 * m1.y)
    }
}

extension ModelerBlendMatch {

    /// The slopes a blend runs through its shapes with: `[shape][column]`. Where
    /// two shapes stand much closer together than their neighbours (one
    /// stretch over `uneven` times the next) the change is meant to be quick,
    /// and a spline would throw the surface out beyond both; the runs either
    /// side are then smoothed on their own, meeting there at one slope.
    static func slopes(_ rows: [[ModelerXY]], at: [Double], uneven: Double = 4) -> [[ModelerXY]] {
        let n = rows.count
        guard n > 1 else { return rows.map { $0.map { _ in ModelerXY(0, 0) } } }
        var breaks = [0]
        for i in stride(from: 1, to: n - 1, by: 1) {
            let a = at[i] - at[i - 1], b = at[i + 1] - at[i]
            if max(a, b) > uneven * min(a, b) { breaks.append(i) }
        }
        breaks.append(n - 1)
        var out = rows
        for c in rows[0].indices {
            func across(_ i: Int) -> ModelerSplineSlopes.End {
                guard i > 0, i < n - 1 else { return .open }
                let a = rows[i - 1][c], b = rows[i + 1][c], d = at[i + 1] - at[i - 1]
                return .clamped(ModelerXY((b.x - a.x) / d, (b.y - a.y) / d))
            }
            for (a, b) in zip(breaks, breaks.dropFirst()) {
                let m = ModelerSplineSlopes.slopes((a...b).map { rows[$0][c] }, at: Array(at[a...b]), start: across(a), end: across(b))
                for i in a...b { out[i][c] = m[i - a] }
            }
        }
        return out
    }
}

/// Shapes with the same stretches, matched stretch for stretch.
struct ModelerBlendStretches {
    /// Corners under this turn may be points on a curve (a twelve sided shape
    /// turns 30 degrees at each corner, and keeps them).
    static let shallowest = 29.5 * Double.pi / 180
    /// A side this many times longer than the ones beside it is a straight
    /// side, not a wide gap between two points of a curve.
    static let longSide = 3.0

    var rows: [[ModelerXY]]
    var corner: [[Bool]]
    /// Some points were read as points on a curve.
    var curved: Bool

    private enum Stretch {
        case line
        case curve(ModelerXY, ModelerXY)
        case arc(centre: ModelerXY, sweep: Double)
    }

    /// An outline as its points and the stretch leaving each.
    private struct Section {
        var p: [ModelerXY]
        var stretch: [Stretch]

        init?(_ loop: ModelerProfileLoop) {
            var pts = [loop.start], out: [Stretch] = []
            let size = ModelerSweep.extent([loop.start.v3] + loop.segments.map {
                switch $0 { case .line(let to), .curve(_, _, let to), .arc(_, let to): to.v3 }
            })
            let tol = 1e-9 * max(size, 1e-9)
            for s in loop.segments {
                let from = pts[pts.count - 1]
                switch s {
                case .line(let to):
                    guard hypot(to.x - from.x, to.y - from.y) > tol else { continue }
                    out.append(.line)
                    pts.append(to)
                case .curve(let a, let b, let to):
                    out.append(.curve(a, b))
                    pts.append(to)
                case .arc(let m, let to):
                    out.append(Self.arc(from, m, to))
                    pts.append(to)
                }
            }
            guard let last = pts.last else { return nil }
            if hypot(last.x - loop.start.x, last.y - loop.start.y) > tol { out.append(.line) } else { pts.removeLast() }
            guard pts.count >= 3, pts.count == out.count else { return nil }
            p = pts
            stretch = out
            let around = p.indices.flatMap { i in (0..<8).map { self.point(i, Double($0) / 8) } }
            let area = ModelerTriangulate.signedArea(around.map { ($0.x, $0.y) })
            guard abs(area) > 1e-14, ModelerBlendMatch.mirrored(around, around.map { _ in false }) == nil else { return nil }
            if area < 0 { reverse() }
        }

        private static func arc(_ a: ModelerXY, _ m: ModelerXY, _ b: ModelerXY) -> Stretch {
            let (bx, by, cx, cy) = (m.x - a.x, m.y - a.y, b.x - a.x, b.y - a.y)
            let d = 2 * (bx * cy - by * cx)
            let b2 = bx * bx + by * by, c2 = cx * cx + cy * cy
            guard abs(d) > 1e-9 * max(b2, c2) else { return .line }
            let c = ModelerXY(a.x + (cy * b2 - by * c2) / d, a.y + (bx * c2 - cx * b2) / d)
            func angle(_ p: ModelerXY) -> Double { atan2(p.y - c.y, p.x - c.x) }
            func turn(_ t: Double) -> Double { t < 0 ? t + 2 * .pi : t }
            let toEnd = turn(angle(b) - angle(a)), toMiddle = turn(angle(m) - angle(a))
            return .arc(centre: c, sweep: toMiddle <= toEnd ? toEnd : toEnd - 2 * .pi)
        }

        private mutating func reverse() {
            let n = p.count
            let old = stretch
            p = [p[0]] + p.dropFirst().reversed()
            stretch = (0..<n).map { i in
                switch old[n - 1 - i] {
                case .line: .line
                case .curve(let a, let b): .curve(b, a)
                case .arc(let c, let sweep): .arc(centre: c, sweep: -sweep)
                }
            }
        }

        mutating func turn(by k: Int) {
            p = Array(p[k...] + p[..<k])
            stretch = Array(stretch[k...] + stretch[..<k])
        }

        func isLine(_ i: Int) -> Bool { if case .line = stretch[i] { true } else { false } }

        /// A fraction `f` of the way along stretch `i`.
        func point(_ i: Int, _ f: Double) -> ModelerXY {
            let a = p[i], b = p[(i + 1) % p.count]
            if f <= 0 { return a }
            if f >= 1 { return b }
            switch stretch[i] {
            case .line: return ModelerXY(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f)
            case .curve(let c, let d):
                let g = 1 - f
                let (w0, w1, w2, w3) = (g * g * g, 3 * g * g * f, 3 * g * f * f, f * f * f)
                return ModelerXY(w0 * a.x + w1 * c.x + w2 * d.x + w3 * b.x, w0 * a.y + w1 * c.y + w2 * d.y + w3 * b.y)
            case .arc(let c, let sweep):
                let (s, k) = (sin(sweep * f), cos(sweep * f))
                let (x, y) = (a.x - c.x, a.y - c.y)
                return ModelerXY(c.x + x * k - y * s, c.y + x * s + y * k)
            }
        }

        /// The way the outline turns at point `i`, radians.
        func turn(at i: Int) -> Double {
            let n = p.count, before = (i + n - 1) % n, e = 1e-4
            let a = isLine(before) ? p[before] : point(before, 1 - e), b = isLine(i) ? p[(i + 1) % n] : point(i, e)
            return ModelerCurveSampler.angle(p[i].v3 - a.v3, b.v3 - p[i].v3)
        }
    }

    /// Nil when the shapes do not have the same stretches (or one is a line).
    init?(_ profiles: [ModelerProfile], detail: ModelerDetail) {
        var made: [Section] = []
        for p in profiles {
            guard let s = Section(p.outline), s.p.count == made.first?.p.count ?? s.p.count else { return nil }
            made.append(s)
        }
        guard let n = made.first?.p.count else { return nil }
        for k in 1..<max(1, made.count) { made[k].turn(by: Self.nearestTurn(made[k - 1], made[k])) }
        let sections = made
        func next(_ i: Int) -> Int { (i + 1) % n }
        func previous(_ i: Int) -> Int { (i + n - 1) % n }
        let count = Double(sections.count)

        // Each stretch's share of the way round, the same for every shape, so
        // the surface is as smooth round it as each outline is.
        let share = (0..<n).map { i in
            sections.reduce(0.0) { sum, s in
                let runs = (0..<n).map { hypot(s.p[next($0)].x - s.p[$0].x, s.p[next($0)].y - s.p[$0].y) }
                return sum + runs[i] / max(runs.reduce(0, +), 1e-12)
            } / count
        }
        let straight = (0..<n).map { i in sections.allSatisfy { $0.isLine(i) } }
        let turns = sections.map { s in (0..<n).map { s.turn(at: $0) } }
        let shallow = (0..<n).map { i in
            straight[i] && straight[previous(i)]
                && turns.reduce(0) { $0 + $1[i] } / count < Self.shallowest && turns.allSatisfy { $0[i] < 1.5 * Self.shallowest }
        }
        // On a curve: one of three or more shallow corners in a row.
        let onCurve = (0..<n).map { i -> Bool in
            guard shallow[i] else { return false }
            var run = 1, j = next(i)
            while run < 3, shallow[j] { (run, j) = (run + 1, next(j)) }
            j = previous(i)
            while run < 3, shallow[j] { (run, j) = (run + 1, previous(j)) }
            return run >= 3
        }
        curved = onCurve.contains(true)
        // Straight sides between curves: the curve meets them along the side.
        let side = (0..<n).map { i -> Bool in
            guard straight[i] else { return true }
            let (a, b) = (onCurve[i], onCurve[next(i)])
            if !a, !b { return true }
            return (!a || share[i] > Self.longSide * share[previous(i)]) && (!b || share[i] > Self.longSide * share[next(i)])
        }

        // The slopes each shape leaves and reaches its points at.
        var slopes: [[ModelerXY]] = []
        var ends: [EndKey: (ModelerXY?, ModelerXY?)] = [:]
        for s in sections {
            var m = [ModelerXY](repeating: ModelerXY(0, 0), count: n)
            if side.contains(true) || onCurve.contains(false) {
                // Runs of curve between straight sides and corners.
                for first in 0..<n where !side[first] && (side[previous(first)] || !onCurve[first]) {
                    var idx = [first], x = [0.0], i = first
                    repeat {
                        x.append((x.last ?? 0) + max(share[i], 1e-9))
                        i = next(i)
                        idx.append(i)
                    } while !side[i] && onCurve[i] && i != first
                    func along(_ i: Int, like j: Int) -> ModelerSplineSlopes.End {
                        // The straight side `i`'s way, at the pace of stretch `j`.
                        let d = (s.p[next(i)].v3 - s.p[i].v3).normalized
                        let pace = (s.p[next(j)].v3 - s.p[j].v3).length / max(share[j], 1e-9)
                        return .clamped(ModelerXY(d.x * pace, d.y * pace))
                    }
                    let last = idx[idx.count - 1]
                    let found = ModelerSplineSlopes.slopes(idx.map { s.p[$0] }, at: x,
                                                           start: onCurve[first] ? along(previous(first), like: first) : .open,
                                                           end: onCurve[last] ? along(last, like: previous(last)) : .open)
                    // A run from a corner to the next one: a corner's two sides
                    // never share a slope, so each is kept on its own stretch.
                    for (k, i) in idx.enumerated() where onCurve[i] { m[i] = found[k] }
                    ends[EndKey(shape: slopes.count, stretch: first)] = (found[0], nil)
                    let lastStretch = previous(last)
                    let held = ends[EndKey(shape: slopes.count, stretch: lastStretch)]?.0
                    ends[EndKey(shape: slopes.count, stretch: lastStretch)] = (held, found[found.count - 1])
                }
            } else {
                m = ModelerSplineSlopes.ringSlopes(s.p, runs: share.map { max($0, 1e-9) })
            }
            slopes.append(m)
        }
        let fitted = slopes, held = ends
        func point(_ k: Int, _ i: Int, _ f: Double) -> ModelerXY {
            let s = sections[k]
            guard !side[i] else { return s.point(i, f) }
            let e = held[EndKey(shape: k, stretch: i)]
            return ModelerSplineSlopes.point(s.p[i], e?.0 ?? fitted[k][i], s.p[next(i)], e?.1 ?? fitted[k][next(i)], h: max(share[i], 1e-9), f)
        }

        // How finely each stretch is cut: by how far it turns in any shape,
        // and a straight side by how far it turns from shape to shape.
        let step = max(detail.maxAngle, 1e-3)
        let pieces = (0..<n).map { i -> Int in
            var most = 1
            if side[i], straight[i] {
                for (a, b) in zip(sections, sections.dropFirst()) {
                    let t = ModelerCurveSampler.angle(a.p[next(i)].v3 - a.p[i].v3, b.p[next(i)].v3 - b.p[i].v3)
                    most = max(most, Int((t / step).rounded(.up)))
                }
                return min(most, 24)
            }
            for k in sections.indices {
                let q = (0...16).map { point(k, i, Double($0) / 16).v3 }
                let sharpest = (1..<16).map { ModelerCurveSampler.angle(q[$0] - q[$0 - 1], q[$0 + 1] - q[$0]) }.max() ?? 0
                most = max(most, Int((16 * sharpest / step).rounded(.up)))
            }
            return min(max(most, step < 0.1 ? 3 : 1), 128)
        }
        rows = sections.indices.map { k in
            (0..<n).flatMap { i in (0..<pieces[i]).map { point(k, i, Double($0) / Double(pieces[i])) } }
        }
        corner = sections.indices.map { k in
            (0..<n).flatMap { i in (0..<pieces[i]).map { $0 == 0 && !onCurve[i] && turns[k][i] > ModelerSweepPath.cornerAngle } }
        }
    }

    private struct EndKey: Hashable {
        var shape: Int
        var stretch: Int
    }

    /// The whole points to turn `b` round its outline by so it lies nearest
    /// `a`, both centred and scaled to the same size.
    private static func nearestTurn(_ a: Section, _ b: Section) -> Int {
        let n = a.p.count
        func normalised(_ s: Section) -> [ModelerXY] {
            let pts = (0..<n).flatMap { [s.p[$0], s.point($0, 0.5)] }
            let count = Double(pts.count)
            let cx = pts.reduce(0) { $0 + $1.x } / count, cy = pts.reduce(0) { $0 + $1.y } / count
            let spread = (pts.reduce(0) { $0 + ($1.x - cx) * ($1.x - cx) + ($1.y - cy) * ($1.y - cy) } / count).squareRoot()
            let k = spread > 0 ? 1 / spread : 1
            return pts.map { ModelerXY(($0.x - cx) * k, ($0.y - cy) * k) }
        }
        let pa = normalised(a), pb = normalised(b)
        var best = (turn: 0, cost: Double.infinity)
        for t in 0..<n {
            let cost = pa.indices.reduce(0.0) { sum, i in
                let q = pb[(i + 2 * t) % (2 * n)]
                return sum + (pa[i].x - q.x) * (pa[i].x - q.x) + (pa[i].y - q.y) * (pa[i].y - q.y)
            }
            if cost < best.cost - 1e-9 { best = (t, cost) }
        }
        return best.turn
    }
}

extension ModelerSweep {

    /// A blend's shading normals, read off its slopes along and round it (each
    /// the curve through a point and its two neighbours) in place of the mean
    /// of the triangles about the point, which leans toward the longer ones.
    /// A place where the two disagree by much (a trimmed fold, a side shrunk
    /// to nothing) keeps the triangles' own.
    static func slopeNormals(_ sum: inout [Vec3], tracks: [[Vec3]], sharp: [Bool], corner: [Bool], sides: Int,
                             rowIn: [Int], rowOut: [Int], colIn: [Int], colOut: [Int], id: (Int, Int) -> Int) {
        let rows = tracks.count, m = corner.count
        let open = sides < m
        /// The slope at `p`, from the point before and the point after it.
        func slope(_ a: Vec3?, _ p: Vec3, _ b: Vec3?) -> Vec3 {
            switch (a, b) {
            case (nil, nil): return .zero
            case (let a?, nil): return (p - a).normalized
            case (nil, let b?): return (b - p).normalized
            case (let a?, let b?):
                let u = p - a, v = b - p, hu = u.length, hv = v.length
                guard hu > 0, hv > 0 else { return (hu > 0 ? u : v).normalized }
                return (u * (hv / hu) + v * (hu / hv)).normalized
            }
        }
        /// At an end or a crease: the slope of the curve through this point
        /// and the two on from it, when they lie on the same smooth run.
        func leaving(_ p: Vec3, _ b: Vec3?, _ c: Vec3?) -> Vec3 {
            guard let b else { return .zero }
            let u = b - p, hu = u.length
            guard let c, hu > 0, (c - b).length > 0 else { return u.normalized }
            let v = c - b, hv = v.length
            return (u * ((2 * hu + hv) / (hu * (hu + hv))) - v * (hu / (hv * (hu + hv)))).normalized
        }
        /// Along a run of points: the slope at `i` on the side `after` it.
        func along(_ at: (Int) -> Vec3?, _ stops: (Int) -> Bool, _ i: Int, after: Bool) -> Vec3 {
            guard let p = at(i) else { return .zero }
            if !stops(i) { return slope(at(i - 1), p, at(i + 1)) }
            let d = after ? 1 : -1
            let s = leaving(p, at(i + d), stops(i + d) ? nil : at(i + 2 * d))
            return after ? s : -s
        }
        func rowStops(_ i: Int) -> Bool { i <= 0 || i >= rows - 1 || sharp[i] }
        func wrapped(_ k: Int) -> Int { ((k % m) + m) % m }
        func columnStops(_ k: Int) -> Bool { open ? (k <= 0 || k >= sides || corner[k]) : corner[wrapped(k)] }
        for i in 0..<rows {
            for k in 0..<(open ? sides + 1 : m) {
                func down(_ j: Int) -> Vec3? { tracks.indices.contains(j) ? tracks[j][k] : nil }
                func round(_ j: Int) -> Vec3? { open ? ((0...sides).contains(j) ? tracks[i][j] : nil) : tracks[i][wrapped(j)] }
                for afterRow in rowIn[i] == rowOut[i] ? [i == 0] : [false, true] {
                    for afterColumn in colIn[k] == colOut[k] ? [false] : [false, true] {
                        let v = id(afterRow ? rowOut[i] : rowIn[i], afterColumn ? colOut[k] : colIn[k])
                        let flat = sum[v].normalized
                        let a = along(down, rowStops, i, after: afterRow), b = along(round, columnStops, k, after: afterColumn)
                        let n = a.cross(b)
                        guard n.length > 0.05, flat.length > 0.5 else { continue }
                        let unit = n.normalized, facing = unit.dot(flat)
                        guard abs(facing) > 0.9 else { continue }
                        sum[v] = facing > 0 ? unit : -unit
                    }
                }
            }
        }
    }
}
