import Foundation

// MARK: - A curve as a surface reads it
//
// A drawn path (lines, true curves, arcs) read by how far along it a place is
// (0 at its start, 1 at its end), with its slope and bend there. It is split
// where it turns a corner: each stretch between corners is one smooth run,
// and the surface creases along a corner. Straight runs that turn only a
// little at each point are points along one curve, as a blend reads them.

struct ModelerSkinCurve: Sendable {

    /// One smooth stretch, `from` to `to` along the whole curve: points
    /// evenly along it and the slope at each (against the stretch's own 0 to
    /// 1). `a` to `b` is the part of that stretch used.
    struct Piece: Sendable {
        var from: Double, to: Double
        var points: [Vec3]
        var slopes: [Vec3]
        var a = 0.0, b = 1.0
        /// How far the stretch turns in all, in radians: how many straight
        /// cuts it is drawn with.
        var turning: Double

        func at(_ t: Double) -> (Vec3, Vec3, Vec3) {
            let f = (t - from) / (to - from), scale = (b - a) / (to - from)
            let x = min(max(a + (b - a) * f, 0), 1)
            let n = points.count - 1
            let k = min(n - 1, Int(x * Double(n)))
            let r = SkinSpline.at(points[k], slopes[k], points[k + 1], slopes[k + 1], h: 1 / Double(n), x * Double(n) - Double(k))
            return (r.0, r.1 * scale, r.2 * (scale * scale))
        }
    }

    var pieces: [Piece]
    var closed: Bool
    var length: Double
    /// Where a closed curve's reading starts along its stretches.
    var shift = 0.0
    /// The places this curve is always cut at when it is a seam made from a
    /// surface already cut (a trimmed edge): nil cuts it by how it turns.
    var cuts: [Double]?

    // MARK: Reading

    private func place(_ t: Double, after: Bool) -> (Piece, Double) {
        var x = t
        if closed {
            x = t + shift
            x -= x.rounded(.down)
            if !after, x == 0, t + shift > 0 { x = 1 }
        }
        x = min(max(x, 0), 1)
        var k = 0
        while k < pieces.count - 1, after ? x >= pieces[k].to : x > pieces[k].to { k += 1 }
        return (pieces[k], x)
    }

    /// The point, slope and bend at `t`; at a corner, of the stretch before
    /// it unless `after`.
    func at(_ t: Double, after: Bool = false) -> (p: Vec3, d: Vec3, dd: Vec3) {
        let (piece, x) = place(t, after: after)
        let r = piece.at(x)
        return (r.0, r.1, r.2)
    }

    func point(_ t: Double) -> Vec3 { at(t).p }

    /// The curve read at a place that varies over a surface.
    func callAsFunction(_ t: SkinScalar) -> SkinJet {
        let r = at(t.f)
        return SkinJet(p: r.p, a: r.d * t.a, b: r.d * t.b,
                       aa: r.dd * (t.a * t.a) + r.d * t.aa,
                       ab: r.dd * (t.a * t.b) + r.d * t.ab,
                       bb: r.dd * (t.b * t.b) + r.d * t.bb)
    }

    var start: Vec3 { point(0) }
    var end: Vec3 { closed ? point(0) : point(1) }

    /// Where it turns corners, between its ends (for a closed curve, its
    /// start counts when it is a corner).
    var corners: [Double] {
        guard closed else { return pieces.dropLast().map(\.to) }
        guard pieces.count > 1 || cornerAtSeam else { return [] }
        return pieces.map { p in
            let t = p.from - shift
            return t - t.rounded(.down)
        }.sorted()
    }

    /// A closed curve of one stretch whose ends meet at a corner.
    var cornerAtSeam: Bool {
        guard closed, pieces.count == 1 else { return false }
        return ModelerCurveSampler.angle(pieces[0].at(1).1, pieces[0].at(0).1) > ModelerSweepPath.cornerAngle
    }

    /// Where it is cut into straight runs at `detail`. The same curve is
    /// always cut at the same places, whichever surface asks, so two surfaces
    /// that share it share every point along it and no gap opens between.
    func samples(_ detail: ModelerDetail) -> [Double] {
        if let cuts { return cuts }
        var out = [0.0]
        for p in pieces {
            let share = p.to - p.from
            let floor = max(2, Int((Double(Self.fewest(detail)) * share).rounded(.up)))
            let n = max(floor, Int((p.turning / max(detail.maxAngle, 1e-3)).rounded(.up)))
            for k in 1...n { out.append(k == n ? p.to : p.from + share * Double(k) / Double(n)) }
        }
        guard closed, shift != 0 else { return out }
        var turned = out.dropLast().map { t -> Double in
            let x = t - shift
            let w = x - x.rounded(.down)
            return w > 1 - 1e-12 ? 0 : w
        }
        turned.sort()
        return turned + [(turned.first ?? 0) + 1]
    }

    /// The fewest cuts a whole curve gets, straight or not: a surface bends
    /// beside a straight edge too.
    static func fewest(_ detail: ModelerDetail) -> Int { detail.maxAngle < 0.1 ? 20 : 8 }

    var reversed: ModelerSkinCurve {
        var out = self
        out.pieces = pieces.reversed().map { p in
            var q = p
            q.from = 1 - p.to
            q.to = 1 - p.from
            q.points = p.points.reversed()
            q.slopes = p.slopes.reversed().map { $0 * -1 }
            q.a = 1 - p.b
            q.b = 1 - p.a
            return q
        }
        let s = -shift
        out.shift = s - s.rounded(.down)
        out.cuts = cuts.map { $0.reversed().map { 1 - $0 } }
        return out
    }

    /// The part from `t0` to `t1` as a curve of its own.
    func part(_ t0: Double, _ t1: Double) -> ModelerSkinCurve {
        guard t1 >= t0 else { return part(t1, t0).reversed }
        let lo = t0 + (closed ? shift : 0), hi = t1 + (closed ? shift : 0)
        var out: [Piece] = []
        for turn in closed ? [0.0, 1.0, 2.0] : [0.0] {
            for p in pieces {
                let a = max(lo, p.from + turn), b = min(hi, p.to + turn)
                guard b - a > 1e-10 else { continue }
                var q = p
                let span = p.to - p.from
                q.a = p.a + (p.b - p.a) * (a - turn - p.from) / span
                q.b = p.a + (p.b - p.a) * (b - turn - p.from) / span
                q.from = (a - lo) / (hi - lo)
                q.to = (b - lo) / (hi - lo)
                q.turning = p.turning * (b - a) / span
                // A stretch running on through a closed curve's start stays
                // one stretch only when it is smooth there; a corner splits it.
                out.append(q)
            }
        }
        if !out.isEmpty { out[out.count - 1].to = 1 }
        return ModelerSkinCurve(pieces: out, closed: false, length: length * (hi - lo))
    }

    /// Curves end to end as one, each taking its share of the length.
    static func joined(_ curves: [ModelerSkinCurve]) -> ModelerSkinCurve {
        guard curves.count != 1 else { return curves[0] }
        let total = max(curves.reduce(0) { $0 + $1.length }, 1e-12)
        var at = 0.0
        var out: [Piece] = []
        for c in curves {
            let share = c.length / total
            for var p in c.pieces {
                p.from = at + p.from * share
                p.to = at + p.to * share
                out.append(p)
            }
            at += share
        }
        if !out.isEmpty { out[out.count - 1].to = 1 }
        return ModelerSkinCurve(pieces: out, closed: false, length: total)
    }

    /// Closed and turned so that it reads from `t` on.
    func startingAt(_ t: Double) -> ModelerSkinCurve {
        guard closed else { return self }
        var out = self
        out.shift = shift + t
        out.shift -= out.shift.rounded(.down)
        out.cuts = nil
        return out
    }

    /// The point of the curve nearest `p`: where, and how far off.
    func nearest(_ p: Vec3) -> (t: Double, gap: Double) {
        let n = 64
        var best = (t: 0.0, gap: Double.infinity)
        for i in 0...n {
            let g = (point(Double(i) / Double(n)) - p).length
            if g < best.gap { best = (Double(i) / Double(n), g) }
        }
        var lo = max(0, best.t - 1 / Double(n)), hi = min(1, best.t + 1 / Double(n))
        for _ in 0..<60 {
            let a = lo + (hi - lo) * 0.382, b = lo + (hi - lo) * 0.618
            if (point(a) - p).length < (point(b) - p).length { hi = b } else { lo = a }
        }
        let t = (lo + hi) / 2, g = (point(t) - p).length
        if g < best.gap { best = (t, g) }
        return best
    }
}

// MARK: From a drawn path

extension ModelerSkinCurve {

    /// Points drawn close together along a curve turn less than this at each;
    /// a sharper turn is a corner.
    static let drawnCurveTurn = 30 * Double.pi / 180

    /// Nil when the path has no length.
    init?(_ path: ModelerSweepPath) {
        struct Leg {
            var seg: ModelerPathSegment
            var from: Vec3, to: Vec3
            var t0: Vec3, t1: Vec3
            var line: Bool
        }
        let size = max(1e-9, ModelerSweepPath.extent(of: path.start, path.segments))
        var segs = path.segments
        if path.closed, let e = ModelerSweepPath.end(of: path.start, segs), (e - path.start).length > 1e-9 * size {
            segs.append(.line(to: path.start))
        }
        var legs: [Leg] = []
        var at = path.start
        for seg in segs {
            let s = ModelerCurveSampler.sample(seg, from: at, detail: .coarse)
            guard let to = s.points.last else { continue }
            var line = false
            if case .line = seg { line = true }
            if !line || (to - at).length > 1e-9 * size {
                legs.append(Leg(seg: seg, from: at, to: to, t0: s.startTangent, t1: s.endTangent, line: line))
            }
            at = to
        }
        guard !legs.isEmpty else { return nil }
        let n = legs.count
        let loops = path.closed && (at - path.start).length <= max(1e-6 * size, 1e-9)

        // How sharply each joint turns; points along a drawn curve (two or
        // more gentle turns in a row between straight runs) do not corner.
        func turn(_ i: Int) -> Double { ModelerCurveSampler.angle(legs[(i + n - 1) % n].t1, legs[i % n].t0) }
        let joints = loops ? 0..<n : 1..<n
        var gentle = [Bool](repeating: false, count: n)
        for i in joints {
            let b = (i + n - 1) % n
            gentle[i] = legs[b].line && legs[i].line && turn(i) < Self.drawnCurveTurn && turn(i) > 1e-9
        }
        func drawn(_ i: Int) -> Bool {
            guard gentle[i] else { return false }
            let next = (i + 1) % n, last = (i + n - 1) % n
            return (joints.contains(next) && next != i && gentle[next]) || (joints.contains(last) && last != i && gentle[last])
        }
        var corner = [Bool](repeating: false, count: n)
        for i in joints { corner[i] = turn(i) > ModelerSweepPath.cornerAngle && !drawn(i) }

        // Stretches between corners, a closed path's from its first corner.
        var first = 0
        if loops, let c = corner.firstIndex(of: true) { first = c }
        var runs: [[Leg]] = [[]]
        for k in 0..<n {
            let i = (first + k) % n
            if k > 0, corner[i] { runs.append([]) }
            runs[runs.count - 1].append(legs[i])
        }
        let ring = loops && !corner.contains(true)

        var pieces: [Piece] = []
        var lengths: [Double] = []
        for run in runs {
            let curved = run.contains { !$0.line }
            if run.count == 1, let leg = run.first, leg.line {
                let d = leg.to - leg.from
                pieces.append(Piece(from: 0, to: 0, points: [leg.from, leg.to], slopes: [d, d], turning: 0))
                lengths.append(d.length)
            } else if !curved {
                let built = Self.throughPoints(run.map(\.from) + (ring ? [] : [run[run.count - 1].to]), ring: ring)
                pieces.append(built.0)
                lengths.append(built.1)
            } else {
                let built = Self.evenly(run.map { ($0.seg, $0.from, $0.to) }, ring: ring,
                                        t0: run[0].t0, t1: run[run.count - 1].t1)
                pieces.append(built.0)
                lengths.append(built.1)
            }
        }
        let total = lengths.reduce(0, +)
        guard total > 1e-9 else { return nil }
        var along = 0.0
        for k in pieces.indices {
            pieces[k].from = along
            along += lengths[k] / total
            pieces[k].to = k == pieces.count - 1 ? 1 : along
        }
        self.init(pieces: pieces, closed: loops, length: total)
        // Read from the path's own start, wherever the first corner is.
        if loops, first > 0 {
            let s = nearestOnPieces(path.start)
            shift = s >= 1 ? 0 : s
        }
    }

    private func nearestOnPieces(_ p: Vec3) -> Double {
        var plain = self
        plain.closed = false
        return plain.nearest(p).t
    }

    /// A smooth run through drawn points, read evenly along it.
    private static func throughPoints(_ pts: [Vec3], ring: Bool) -> (Piece, Double) {
        var x = [0.0]
        for i in 1..<pts.count { x.append(x[i - 1] + (pts[i] - pts[i - 1]).length) }
        let m: [Vec3]
        var P = pts, M: [Vec3]
        if ring {
            var h = (1..<pts.count).map { x[$0] - x[$0 - 1] }
            h.append((pts[0] - pts[pts.count - 1]).length)
            m = SkinSpline.ringSlopes(h, pts)
            x.append(x[x.count - 1] + h[h.count - 1])
            P.append(pts[0])
            M = m + [m[0]]
        } else {
            m = SkinSpline.slopes(x, pts)
            M = m
        }
        let count = P.count
        return evenly(stretches: count - 1, ring: ring, t0: M[0], t1: M[count - 1]) { k, f in
            let r = SkinSpline.at(P[k], M[k], P[k + 1], M[k + 1], h: x[k + 1] - x[k], f)
            return (r.0, r.1 * (x[k + 1] - x[k]))
        }
    }

    private static func evenly(_ legs: [(ModelerPathSegment, Vec3, Vec3)], ring: Bool, t0: Vec3, t1: Vec3) -> (Piece, Double) {
        let reads = legs.map { reader($0.0, $0.1) }
        return evenly(stretches: legs.count, ring: ring, t0: t0, t1: t1) { reads[$0]($1) }
    }

    /// A path segment as a function of 0 to 1: its point and its slope.
    private static func reader(_ seg: ModelerPathSegment, _ p0: Vec3) -> @Sendable (Double) -> (Vec3, Vec3) {
        switch seg {
        case .line(let to):
            return { f in (p0 + (to - p0) * f, to - p0) }
        case .curve(let c1, let c2, let p3):
            return { f in
                let g = 1 - f
                let p = p0 * (g * g * g) + c1 * (3 * g * g * f) + c2 * (3 * g * f * f) + p3 * (f * f * f)
                let d = (c1 - p0) * (3 * g * g) + (c2 - c1) * (6 * g * f) + (p3 - c2) * (3 * f * f)
                return (p, d)
            }
        case .arc(let through, let to):
            guard let c = ModelerCurveSampler.circle(p0, through, to) else { return { f in (p0 + (to - p0) * f, to - p0) } }
            let r0 = p0 - c.centre
            return { f in
                let r = ModelerCurveSampler.rotate(r0, about: c.axis, by: c.sweep * f)
                return (c.centre + r, c.axis.cross(r) * c.sweep)
            }
        case .helix(let centre, let rawAxis, let turns, let rise, let left):
            let axis = rawAxis.normalized
            let rel = p0 - centre
            let base = axis * rel.dot(axis), r0 = rel - base
            let total = 2 * Double.pi * turns * (left ? -1 : 1) * (rise >= 0 ? 1 : -1)
            return { f in
                let r = ModelerCurveSampler.rotate(r0, about: axis, by: total * f)
                return (centre + base + axis * (rise * f) + r, axis.cross(r) * total + axis * rise)
            }
        }
    }

    /// Points evenly along a run of stretches (each read 0 to 1), as one
    /// smooth piece, with its length.
    private static func evenly(stretches: Int, ring: Bool, t0: Vec3, t1: Vec3,
                               _ read: (Int, Double) -> (Vec3, Vec3)) -> (Piece, Double) {
        // Gauss's five places: the length of a stretch of any of these
        // curves to far past what a drawing can show.
        let gx = [0.046910077030668, 0.230765344947158, 0.5, 0.769234655052842, 0.953089922969332]
        let gw = [0.118463442528095, 0.239314335249683, 0.284444444444444, 0.239314335249683, 0.118463442528095]
        func length(_ k: Int, _ a: Double, _ b: Double) -> Double {
            var s = 0.0
            for i in 0..<5 { s += gw[i] * read(k, a + (b - a) * gx[i]).1.length }
            return s * (b - a)
        }
        let cells = max(8, 48 / stretches)
        var table = [0.0]
        for k in 0..<stretches {
            for c in 0..<cells {
                table.append(table[table.count - 1] + length(k, Double(c) / Double(cells), Double(c + 1) / Double(cells)))
            }
        }
        let total = table[table.count - 1]
        let n = max(64, stretches * 4)
        var points: [Vec3] = []
        var turning = 0.0
        var lastWay: Vec3?
        var cell = 0
        for i in 0...n {
            let s = total * Double(i) / Double(n)
            while cell < table.count - 2, table[cell + 1] < s { cell += 1 }
            let k = cell / cells, a = Double(cell % cells) / Double(cells), w = 1 / Double(cells)
            let want = s - table[cell], have = table[cell + 1] - table[cell]
            var f = have > 0 ? min(max(want / have, 0), 1) : 0
            for _ in 0..<4 {
                let v = read(k, a + w * f).1.length * w
                guard v > 1e-15 else { break }
                f = min(max(f - (length(k, a, a + w * f) - want) / v, 0), 1)
            }
            let r = read(k, a + w * f)
            points.append(i == n && ring ? points[0] : r.0)
            let way = r.1.length > 1e-12 * total ? r.1.normalized : lastWay ?? .zero
            if let last = lastWay { turning += ModelerCurveSampler.angle(last, way) }
            lastWay = way
        }
        let slopes: [Vec3]
        if ring {
            let m = SkinSpline.ringSlopes([Double](repeating: 1 / Double(n), count: n), Array(points.dropLast()))
            slopes = m + [m[0]]
        } else {
            let x = (0...n).map { Double($0) / Double(n) }
            slopes = SkinSpline.slopes(x, points, start: .slope(t0.normalized * total), end: .slope(t1.normalized * total))
        }
        return (Piece(from: 0, to: 1, points: points, slopes: slopes, turning: turning), total)
    }

    /// A smooth curve through points already evenly placed (a surface's own
    /// free edge), split at `corners` (indices into `points`).
    init(through points: [Vec3], corners: [Int] = []) {
        var pieces: [Piece] = []
        var lengths: [Double] = []
        let ends = [0] + corners.filter { $0 > 0 && $0 < points.count - 1 } + [points.count - 1]
        for (a, b) in zip(ends, ends.dropFirst()) {
            let run = Array(points[a...b])
            let n = run.count - 1
            let x = (0...n).map { Double($0) / Double(n) }
            let m = SkinSpline.slopes(x, run)
            var turning = 0.0
            for i in 1..<m.count { turning += ModelerCurveSampler.angle(m[i - 1], m[i]) }
            pieces.append(Piece(from: Double(a) / Double(points.count - 1), to: Double(b) / Double(points.count - 1),
                                points: run, slopes: m, turning: turning))
            lengths.append(zip(run, run.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length })
        }
        self.init(pieces: pieces, closed: false, length: lengths.reduce(0, +))
    }
}
