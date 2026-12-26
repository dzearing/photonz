import CoreGraphics
import Foundation

// MARK: - Slicing
//
// A line, a curve or a lasso drawn over a sculpt takes away everything on one
// side of it, straight through along the way one looks. Only the triangles
// the cut meets change, so carving elsewhere stays:
//
// 1. Every point is told how far it is from the cut in the drawing, above 0 on
//    the side that goes. A point a little off the cut slides onto it along
//    its own edge, and the edges that still cross are split where they do.
// 2. The triangles on the side that goes are taken out, which leaves open
//    loops lying on the wall the cut makes.
// 3. That wall unrolls flat: along the cut and through the model. The loops
//    are outlines there; each is filled and the filling remade into even
//    triangles, then rolled back up. A lasso wholly inside the outline
//    makes a wall that closes on itself: it is cut open down a seam, and the
//    seam's two sides are the same points when it is rolled up again.
// 4. The rim's thin triangles are mended without moving the rim.

/// A cut drawn over a sculpt.
public struct SculptCut: Hashable, Sendable {
    /// The line in space, two points or more, metres.
    public var path: [Vec3]
    /// Which way it goes through the model.
    public var through: Vec3
    /// Where it is seen from: the cut then follows its lines of sight. Nil
    /// goes straight along `through` everywhere.
    public var eye: Vec3?
    /// The path's ends are joined and what is inside goes; else it runs on
    /// straight past both ends.
    public var closed: Bool
    /// A point on the side that goes; nil takes the smaller side (of a
    /// closed one, the inside).
    public var away: Vec3?
    /// The other side goes instead.
    public var invert: Bool

    public init(path: [Vec3], through: Vec3, eye: Vec3? = nil, closed: Bool = false, away: Vec3? = nil, invert: Bool = false) {
        self.path = path
        self.through = through
        self.eye = eye
        self.closed = closed
        self.away = away
        self.invert = invert
    }

    /// The same cut on the other side of `middle`.
    func over(_ middle: SculptMiddle) -> SculptCut {
        var out = self
        out.path = path.map(middle.over)
        out.through = middle.flipped(through)
        out.eye = eye.map(middle.over)
        out.away = away.map(middle.over)
        return out
    }
}

/// A drawn line made fit to cut along: it never crosses itself, and an open
/// one runs on past both ends.
enum SculptCutLine {
    typealias Point = (x: Double, y: Double)

    /// Where two stretches cross, not counting a shared end.
    private static func crossing(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Point? {
        let u = (b.x - a.x, b.y - a.y), v = (d.x - c.x, d.y - c.y), k = u.0 * v.1 - u.1 * v.0
        guard abs(k) > 1e-18 else { return nil }
        let t = ((c.x - a.x) * v.1 - (c.y - a.y) * v.0) / k, s = ((c.x - a.x) * u.1 - (c.y - a.y) * u.0) / k
        guard t >= 0, t <= 1, s >= 0, s <= 1 else { return nil }
        return (a.x + u.0 * t, a.y + u.1 * t)
    }

    private static func area(_ p: [Point]) -> Double {
        var out = 0.0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            out += a.x * b.y - a.y * b.x
        }
        return out / 2
    }

    /// The line with no crossing left: where a lasso crosses itself (an
    /// overshot start, a figure of eight) its largest loop stays; where an
    /// open line does, the loop goes.
    static func untangled(_ line: [Point], closed: Bool) -> [Point] {
        var p = line
        for _ in 0..<200 {
            let n = p.count, last = closed ? n : n - 1
            guard n >= 4 else { return p }
            var found: (i: Int, j: Int, at: Point)?
            search: for i in 0..<(last - 2) {
                for j in (i + 2)..<last where !(closed && i == 0 && j == n - 1) {
                    if let at = crossing(p[i], p[i + 1], p[j], p[(j + 1) % n]) {
                        found = (i, j, at)
                        break search
                    }
                }
            }
            guard let found else { return p }
            let loop = [found.at] + p[(found.i + 1)...found.j]
            let rest = Array(p[...found.i]) + [found.at] + p[(found.j + 1)...]
            p = closed && abs(area(loop)) > abs(area(rest)) ? loop : rest
        }
        return p
    }

    /// An open line run on `far` past each end the way it was going over its
    /// last eighth, and the whole of its left side (y up) as one outline.
    static func ranOn(_ line: [Point], far: Double) -> (line: [Point], left: [Point]) {
        let n = line.count, back = max(1, (n - 1) / 8)
        func way(_ a: Point, _ b: Point) -> Point {
            let d = max(hypot(b.x - a.x, b.y - a.y), 1e-12)
            return ((b.x - a.x) / d, (b.y - a.y) / d)
        }
        func on(_ a: Point, _ w: Point) -> Point { (a.x + w.x * far, a.y + w.y * far) }
        var out = way(line[back], line[0]), end = way(line[n - 1 - back], line[n - 1])
        // Ends drawn in toward each other run on side by side, or they would
        // cross and close it.
        if crossing(line[0], on(line[0], out), line[n - 1], on(line[n - 1], end)) != nil {
            let d = hypot(out.x + end.x, out.y + end.y)
            if d > 1e-6 {
                out = ((out.x + end.x) / d, (out.y + end.y) / d)
                end = out
            }
        }
        let p = untangled([on(line[0], out)] + line + [on(line[n - 1], end)], closed: false)
        guard let a = p.first, let b = p.last else { return (p, p) }
        // Round its left on a ring past everything, from the end to the start.
        let mid = line[n / 2], from = atan2(b.y - mid.y, b.x - mid.x)
        var turn = atan2(a.y - mid.y, a.x - mid.x) - from
        while turn <= 0 { turn += 2 * .pi }
        let steps = max(1, Int((turn / (.pi / 8)).rounded(.up)))
        let ring = (0...steps).map { k -> Point in
            let t = from + turn * Double(k) / Double(steps)
            return (mid.x + cos(t) * far * 2.5, mid.y + sin(t) * far * 2.5)
        }
        return (p, p + ring)
    }
}

/// A cut laid flat: the drawing seen along `through`, and how far a point of
/// it lies from the line.
struct SculptCutPlan {
    let right: Vec3, up: Vec3, forward: Vec3, origin: Vec3
    /// How far in front of the eye the drawing lies; nil seen from nowhere.
    let depth: Double?
    /// The line, run on past its ends when it is open.
    let line: [(x: Double, y: Double)]
    let closed: Bool
    /// The line closed up round its left side, to tell the sides apart.
    private let left: [(x: Double, y: Double)]
    /// How far along the line each of its points is, and it whole.
    let ends: [Double]
    let length: Double
    /// 1 when the left (inside) goes, -1 when it stays.
    var side = 1.0

    init(_ cut: SculptCut, reach: Double) throws {
        let f = cut.through.normalized
        guard f.length > 0.5 else { throw SculptError("a cut needs a way through the model") }
        let hint = abs(f.y) < 0.95 ? Vec3(0, 1, 0) : Vec3(0, 0, -1)
        let r = f.cross(hint).normalized, u = r.cross(f)
        let first = cut.path.first ?? .zero
        (right, up, forward) = (r, u, f)
        origin = cut.eye ?? first
        depth = cut.eye.map { max((first - $0).dot(f), 1e-6) }
        closed = cut.closed
        var p: [(x: Double, y: Double)] = []
        for v in cut.path {
            guard let q = Self.flat(v, origin, r, u, f, depth) else { continue }
            if let was = p.last, hypot(was.x - q.x, was.y - q.y) < reach * 1e-6 { continue }
            p.append((q.x, q.y))
        }
        if closed {
            if let a = p.first, let b = p.last, p.count > 1, hypot(a.x - b.x, a.y - b.y) < reach * 1e-6 { p.removeLast() }
            guard p.count >= 3 else { throw SculptError("a lasso needs three points or more") }
            p = SculptCutLine.untangled(p, closed: true)
            var area = 0.0
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count]
                area += a.x * b.y - a.y * b.x
            }
            // Walked with its inside on the left.
            if area < 0 { p.reverse() }
            left = p
            p.append(p[0])
        } else {
            guard p.count >= 2 else { throw SculptError("a cut needs two points or more, apart from each other as seen along the way through") }
            (p, left) = SculptCutLine.ranOn(p, far: reach * 8)
        }
        line = p
        var at = [0.0]
        for i in 1..<p.count { at.append(at[i - 1] + hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }
        ends = at
        length = at[at.count - 1]
    }

    /// A point in the drawing, and how deep it is; nil behind the eye.
    private static func flat(_ v: Vec3, _ o: Vec3, _ r: Vec3, _ u: Vec3, _ f: Vec3, _ depth: Double?) -> (x: Double, y: Double, w: Double)? {
        let d = v - o, w = d.dot(f)
        guard let depth else { return (d.dot(r), d.dot(u), w) }
        guard w > 1e-6 else { return nil }
        return (d.dot(r) / w * depth, d.dot(u) / w * depth, w)
    }

    func flat(_ v: Vec3) -> (x: Double, y: Double, w: Double)? { Self.flat(v, origin, right, up, forward, depth) }

    /// The nearest place on the line: how far off, and how far along it.
    private func nearest(_ x: Double, _ y: Double) -> (off: Double, along: Double) {
        var best = Double.infinity, along = 0.0
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let dx = b.x - a.x, dy = b.y - a.y, run = dx * dx + dy * dy
            let t = run > 0 ? max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / run)) : 0
            let ox = x - a.x - dx * t, oy = y - a.y - dy * t, d = ox * ox + oy * oy
            if d < best { (best, along) = (d, ends[i - 1] + t * (ends[i] - ends[i - 1])) }
        }
        return (best.squareRoot(), along)
    }

    /// How far `v` is from the cut, above 0 on the side that goes.
    func off(_ v: Vec3) -> Double {
        guard let p = flat(v) else { return -.infinity }
        var inside = false
        var j = left.count - 1
        for i in left.indices {
            let a = left[i], b = left[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        let d = nearest(p.x, p.y).off * (inside ? side : -side)
        // The drawing is larger or smaller than life by how deep it is seen.
        return depth.map { d * p.w / $0 } ?? d
    }

    /// Where `v`, on the wall, is once the wall is unrolled: along the cut,
    /// and through the model, with the side that goes facing up.
    func unrolled(_ v: Vec3) -> (s: Double, w: Double) {
        guard let p = flat(v) else { return (0, 0) }
        return (nearest(p.x, p.y).along, p.w * side)
    }

    /// Back again.
    func rolled(_ s: Double, _ w: Double) -> Vec3 {
        let s = closed ? s - (s / length).rounded(.down) * length : s
        var i = 1
        while i < line.count - 1, ends[i] < s { i += 1 }
        let run = ends[i] - ends[i - 1], t = run > 0 ? (s - ends[i - 1]) / run : 0
        let x = line[i - 1].x + (line[i].x - line[i - 1].x) * t, y = line[i - 1].y + (line[i].y - line[i - 1].y) * t
        let d = w * side, k = depth.map { d / $0 } ?? 1
        return origin + forward * d + (right * x + up * y) * k
    }
}

extension SculptMesh {

    /// The mesh with one side of `cut` taken away and the cut face closed at
    /// `detail` or as fine as the triangles it meets. `across` cuts the other
    /// side of that middle the same.
    public func sliced(_ cut: SculptCut, detail: Double, across middle: SculptMiddle? = nil) throws -> SculptMesh {
        guard let (lo, hi) = bounds else { throw SculptError("the sculpt has no surface to cut") }
        let reach = (hi - lo).length + cut.path.reduce(0) { max($0, ($1 - (lo + hi) * 0.5).length) }
        // A cut can run exactly through a point where the surface turns back
        // on itself, and leave an opening no face fits: moved by a hundredth
        // of a triangle it does not.
        var trouble: SculptError?
        for k in 0..<5 {
            var near = cut
            let nudge = Double(k) * detail * 0.013
            near.path = cut.path.map { $0 + Vec3(nudge, nudge * 0.71, -nudge * 0.37) }
            do {
                return try sliced(near, detail: detail, reach: reach, across: middle)
            } catch let e as Unclosed {
                trouble = SculptError(e.words)
            }
        }
        throw trouble ?? SculptError("the cut could not be made")
    }

    /// An opening the cut left could not be filled.
    private struct Unclosed: Error { let words = "the cut could not be closed there; move it a little" }

    private func sliced(_ cut: SculptCut, detail: Double, reach: Double, across middle: SculptMiddle?) throws -> SculptMesh {
        var plan = try SculptCutPlan(cut, reach: reach)
        plan.side = side(of: plan, cut)
        guard let once = try sliced(plan, detail: detail) else { throw SculptError("the cut does not meet the sculpt") }
        guard let middle else { return once }
        var other = try SculptCutPlan(cut.over(middle), reach: reach)
        // Mirrored, what was on the left is on the right; the inside stays in.
        other.side = cut.closed ? plan.side : -plan.side
        return try once.sliced(other, detail: detail) ?? once
    }

    /// Which side of the cut goes, 1 for its left or inside.
    private func side(of plan: SculptCutPlan, _ cut: SculptCut) -> Double {
        let turn = cut.invert ? -1.0 : 1.0
        if let away = cut.away { return (plan.off(away) >= 0 ? 1 : -1) * turn }
        if cut.closed { return turn }
        return (isMostly(plan) ? -1 : 1) * turn
    }

    /// Whether more of the surface is on the side `plan` takes than not,
    /// from a sample of it, so it can be asked at every move of a drag.
    private func isMostly(_ plan: SculptCutPlan) -> Bool {
        var goes: Float = 0, stays: Float = 0
        for i in stride(from: 0, to: triangles.count, by: max(1, triangles.count / 4_000)) {
            let t = triangles[i]
            let a = positions[Int(t.x)], b = positions[Int(t.y)], c = positions[Int(t.z)]
            let size = sculptLength(sculptCross(b - a, c - a))
            if plan.off(Self.vec((a + b + c) / 3)) > 0 { goes += size } else { stays += size }
        }
        return goes > stays
    }

    /// Whether the left (or inside) of `cut` is what goes, for a view that
    /// shows it before it is cut.
    public func takesLeft(_ cut: SculptCut) -> Bool {
        guard let (lo, hi) = bounds, let plan = try? SculptCutPlan(cut, reach: (hi - lo).length * 4) else { return true }
        return side(of: plan, cut) > 0
    }

    static func vec(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
    static func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    /// Nil when nothing is on the side that goes.
    private func sliced(_ plan: SculptCutPlan, detail: Double) throws -> SculptMesh? {
        guard let (lo, hi) = bounds else { return nil }
        let size = (hi - lo).length, none = size * 1e-6
        var edit = SculptEditMesh(self)
        edit.minds = false

        // 1. How far each point is from the cut, those as good as on it on it.
        var off = [Double](repeating: 0, count: positions.count)
        let chunk = 4_096, chunks = (positions.count + chunk - 1) / chunk
        off.withUnsafeMutableBufferPointer { buffer in
            // Each pass writes its own run of points.
            nonisolated(unsafe) let into = buffer
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                for i in (c * chunk)..<Swift.min((c + 1) * chunk, positions.count) {
                    let d = plan.off(Self.vec(positions[i]))
                    into[i] = abs(d) < none ? 0 : d
                }
            }
        }
        // Less past the cut than a hundredth of a triangle is nothing to
        // take: a second cut along the first is one cut.
        guard off.contains(where: { $0 > detail * 0.01 }) else { return nil }
        guard off.contains(where: { $0 < 0 }) else { throw SculptError("the cut would take the whole sculpt away") }

        /// Where the edge meets the cut.
        func meeting(_ a: Int, _ b: Int) -> SIMD3<Float> {
            var p = Self.vec(edit.positions[a]), q = Self.vec(edit.positions[b]), fp = off[a], fq = off[b]
            var at = p
            for _ in 0..<24 {
                at = p + (q - p) * Swift.max(0.02, Swift.min(0.98, fp / (fp - fq)))
                let f = plan.off(at)
                if abs(f) < size * 1e-8 { break }
                if (f > 0) == (fp > 0) { (p, fp) = (at, f) } else { (q, fq) = (at, f) }
            }
            return Self.float(at)
        }
        func crosses(_ a: Int, _ b: Int) -> Bool { (off[a] > 0 && off[b] < 0) || (off[a] < 0 && off[b] > 0) }

        // A point nearer the cut than a quarter of an edge that crosses it
        // slides there; nearest first.
        var slides: [(share: Double, point: Int, to: Int)] = []
        for p in positions.indices where off[p] != 0 && abs(off[p]) < size {
            var best = 0.25, to = -1
            for q in edit.neighbours(p) where crosses(p, q) {
                let share = abs(off[p]) / (abs(off[p]) + abs(off[q]))
                if share < best { (best, to) = (share, q) }
            }
            if to >= 0 { slides.append((best, p, to)) }
        }
        slides.sort { ($0.share, $0.point) < ($1.share, $1.point) }
        for s in slides where crosses(s.point, s.to) {
            edit.positions[s.point] = meeting(s.point, s.to)
            off[s.point] = 0
        }
        var crossing: [(Int, Int)] = []
        for t in triangles {
            for (a, b) in [(Int(t.x), Int(t.y)), (Int(t.y), Int(t.z)), (Int(t.z), Int(t.x))] where a < b && crosses(a, b) { crossing.append((a, b)) }
        }
        for (a, b) in crossing where edit.split(a, b, at: meeting(a, b)) != nil { off.append(0) }

        // 2. What goes, goes.
        var staying: [SIMD3<UInt32>] = []
        staying.reserveCapacity(edit.triangles.count)
        for t in edit.triangles {
            let c = [Int(t.x), Int(t.y), Int(t.z)]
            let goes: Bool
            if c.contains(where: { off[$0] > 0 }) {
                goes = true
            } else if c.contains(where: { off[$0] < 0 }) {
                goes = false
            } else {
                // Lying in the wall itself: with whichever side it faces from.
                let n = sculptCross(edit.positions[c[1]] - edit.positions[c[0]], edit.positions[c[2]] - edit.positions[c[0]])
                let mid = (edit.positions[c[0]] + edit.positions[c[1]] + edit.positions[c[2]]) / 3
                let l = Swift.max(sculptLength(n), 1e-20)
                goes = plan.off(Self.vec(mid + n / l * Float(size * 1e-3))) < 0
            }
            if !goes { staying.append(t) }
        }
        guard staying.count < edit.triangles.count else { return nil }
        guard !staying.isEmpty else { throw SculptError("the cut would take the whole sculpt away") }

        // 3. The face left open is closed.
        var made = SculptMesh(positions: edit.positions, triangles: staying)
        var masks = edit.mask, grown = edit.skinned
        let rim = try made.close(plan, detail: detail)
        if !masks.isEmpty {
            // A point the opening passed through twice was made two.
            masks += [UInt8](repeating: 0, count: made.positions.count - masks.count)
            made.mask = masks
        }
        if !grown.isEmpty {
            grown += [UInt8](repeating: 0, count: made.positions.count - grown.count)
            made.grown = grown
        }

        if !edit.region.isEmpty { made.region = edit.region + [UInt8](repeating: 0, count: made.positions.count - edit.region.count) }

        // 4. The rim is mended without moving.
        return try made.mended(round: rim, detail: detail)
    }

    /// Fills the openings lying on the plan's wall. Returns the points round
    /// them.
    private mutating func close(_ plan: SculptCutPlan, detail: Double) throws -> [Int] {
        func key(_ a: UInt32, _ b: UInt32) -> UInt64 { UInt64(a) << 32 | UInt64(b) }
        func openEdges() -> [(UInt32, UInt32)] {
            var walked = Set<UInt64>()
            walked.reserveCapacity(triangles.count * 3)
            for t in triangles { for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { walked.insert(key(a, b)) } }
            return triangles.flatMap { t in [(t.x, t.y), (t.y, t.z), (t.z, t.x)].filter { !walked.contains(key($0.1, $0.0)) } }
        }
        var open = openEdges()

        // A point two openings share, or one touches twice, is made one for
        // each fan of triangles round it.
        var count: [UInt32: Int] = [:]
        for (a, _) in open { count[a, default: 0] += 1 }
        let shared = Set(count.filter { $0.value > 1 }.keys)
        if !shared.isEmpty {
            var round: [UInt32: [Int]] = [:]
            for (i, t) in triangles.enumerated() { for p in [t.x, t.y, t.z] where shared.contains(p) { round[p, default: []].append(i) } }
            for p in shared.sorted() {
                var left = round[p] ?? []
                var isFirst = true
                while let start = left.popLast() {
                    // The triangles joined to this one by an edge at `p`.
                    var fan = [start], k = 0
                    while k < fan.count {
                        let t = triangles[fan[k]]
                        let mine = Set([t.x, t.y, t.z]).subtracting([p])
                        k += 1
                        left.removeAll { i in
                            let o = triangles[i]
                            guard !mine.isDisjoint(with: [o.x, o.y, o.z]) else { return false }
                            fan.append(i)
                            return true
                        }
                    }
                    if !isFirst {
                        let new = UInt32(positions.count)
                        positions.append(positions[Int(p)])
                        for i in fan {
                            if triangles[i].x == p { triangles[i].x = new }
                            if triangles[i].y == p { triangles[i].y = new }
                            if triangles[i].z == p { triangles[i].z = new }
                        }
                    }
                    isFirst = false
                }
            }
            open = openEdges()
        }

        // The face's own outlines walk each open edge the other way.
        var next: [Int: Int] = [:]
        for (a, b) in open { next[Int(b)] = Int(a) }
        guard next.count == open.count else { throw Unclosed() }
        let rim = next.keys.sorted()

        // Openings that touched at a point are drawn apart there, or the
        // triangles between them would have no width.
        if !shared.isEmpty {
            var before: [Int: Int] = [:]
            for (a, b) in next { before[b] = a }
            let spots = Set(shared.map { positions[Int($0)] })
            for p in rim where spots.contains(positions[p]) {
                guard let a = before[p], let b = next[p] else { continue }
                let to = positions[p] + ((positions[a] + positions[b]) * 0.5 - positions[p]) * 0.3
                let u = plan.unrolled(Self.vec(to))
                positions[p] = Self.float(plan.rolled(u.s, u.w))
            }
        }

        // Unrolled flat. The drawing's scale stands for the depth the rim is at.
        var flat: [Int: (s: Double, w: Double)] = [:]
        var deep = 0.0
        for p in rim {
            let u = plan.unrolled(Self.vec(positions[p]))
            flat[p] = u
            deep += abs(u.w) / Double(rim.count)
        }
        let scale = plan.depth.map { deep / $0 } ?? 1
        let around = plan.length

        // A wall that closes on itself is opened where no outline crosses, or
        // else down a seam.
        var fine = 0.0
        for (a, b) in next { fine += Double(sculptLength(positions[a] - positions[b])) / Double(next.count) }
        fine = Swift.min(detail, fine * 1.4)
        var start = 0.0
        var seam: [(point: Int, w: Double)] = []
        if plan.closed {
            // The stretches of the way round that outlines cover.
            func turn(_ a: Int, _ b: Int) -> Double {
                let d = (flat[b]?.s ?? 0) - (flat[a]?.s ?? 0)
                return d - (d / around).rounded() * around
            }
            let bins = 720
            var covered = [Bool](repeating: false, count: bins)
            for (a, b) in next {
                let s = flat[a]?.s ?? 0, d = turn(a, b)
                let lo = Int((Swift.min(s, s + d) / around * Double(bins)).rounded(.down)), hi = Int((Swift.max(s, s + d) / around * Double(bins)).rounded(.down))
                for k in lo...hi { covered[((k % bins) + bins) % bins] = true }
            }
            // Openings side by side along the way round, none across the
            // stretch between: any will do.
            if let free = covered.firstIndex(of: false) {
                start = (Double(free) + 0.5) / Double(bins) * around
            } else {
                // Points are put on the outlines where they cross the seam.
                for (a, b) in next.sorted(by: { $0.key < $1.key }) {
                    let sa = flat[a]?.s ?? 0, d = turn(a, b), end = sa + d
                    guard (d > 0 && end >= around) || (d < 0 && end < 0) || sa == 0 else { continue }
                    let t = sa == 0 ? 0 : d > 0 ? (around - sa) / d : -sa / d
                    let wa = flat[a]?.w ?? 0, wb = flat[b]?.w ?? 0
                    if t < 0.2 || t > 0.8 {
                        // Near enough to an end: that point is the seam's.
                        let p = t < 0.2 ? a : b
                        guard !seam.contains(where: { $0.point == p }) else { continue }
                        flat[p] = (0, flat[p]?.w ?? 0)
                        seam.append((p, flat[p]?.w ?? 0))
                        continue
                    }
                    guard let i = triangles.firstIndex(where: { t in [(t.x, t.y), (t.y, t.z), (t.z, t.x)].contains { Int($0.0) == b && Int($0.1) == a } }) else { continue }
                    let m = positions.count, tri = triangles[i], w = wa + (wb - wa) * t
                    positions.append(Self.float(plan.rolled(0, w)))
                    flat[m] = (0, w)
                    let c = [tri.x, tri.y, tri.z].map(Int.init)
                    guard let far = c.first(where: { $0 != a && $0 != b }) else { continue }
                    triangles[i] = SIMD3(UInt32(b), UInt32(m), UInt32(far))
                    triangles.append(SIMD3(UInt32(m), UInt32(a), UInt32(far)))
                    next[a] = m
                    next[m] = b
                    seam.append((m, w))
                }
                guard !seam.isEmpty, seam.count % 2 == 0 else { throw Unclosed() }
            }
        }

        // The outlines in the flat, x along the cut. Down a seam, a point on
        // it is two: one at each end of the way round.
        var corners: [SIMD3<Float>] = [], owner: [Int] = []
        var place: [Int: Int] = [:], far: [Int: Int] = [:]
        func add(_ s: Double, _ w: Double, _ p: Int) -> Int {
            corners.append(SIMD3(Float(s * scale), Float(w), 0))
            owner.append(p)
            return corners.count - 1
        }
        let onSeam = Set(seam.map(\.point))
        for (p, u) in flat.sorted(by: { $0.key < $1.key }) {
            var s = u.s - start
            if plan.closed, s < 0 { s += around }
            place[p] = add(onSeam.contains(p) ? 0 : s, u.w, p)
            if onSeam.contains(p) { far[p] = add(around, u.w, p) }
        }
        var follow: [Int: Int] = [:]
        for (a, b) in next {
            guard let pa = place[a], let pb = place[b] else { continue }
            let sa = Double(corners[pa].x) / scale, sb = Double(corners[pb].x) / scale
            var (from, to) = (pa, pb)
            // The copy of a seam's point on the side the edge is.
            if onSeam.contains(a), let other = far[a], sb > around / 2 { from = other }
            if onSeam.contains(b), let other = far[b], sa > around / 2 { to = other }
            follow[from] = to
        }
        if !seam.isEmpty {
            // Down the seam, between each pair of crossings: up the far side
            // and down the near one, the same points on both.
            let order = seam.sorted { $0.w < $1.w }
            for k in stride(from: 0, to: order.count, by: 2) {
                let a = order[k], b = order[k + 1]
                guard let nearA = place[a.point], let nearB = place[b.point], let farA = far[a.point], let farB = far[b.point] else { continue }
                let n = Swift.max(1, Int(((b.w - a.w) / fine).rounded()))
                var up = farA, down = nearA
                for i in 1..<Swift.max(n, 1) {
                    let w = a.w + (b.w - a.w) * Double(i) / Double(n)
                    let p = positions.count
                    positions.append(Self.float(plan.rolled(0, w)))
                    let f = add(around, w, p), c = add(0, w, p)
                    follow[up] = f
                    follow[c] = down
                    (up, down) = (f, c)
                }
                follow[up] = farB
                follow[nearB] = down
            }
        }

        // Loops, and which is a hole in which.
        var loops: [[Int]] = []
        var seen = Set<Int>()
        for p in follow.keys.sorted() where !seen.contains(p) {
            var loop: [Int] = [], at = p
            while seen.insert(at).inserted {
                loop.append(at)
                guard let on = follow[at] else { throw Unclosed() }
                at = on
            }
            if loop.count >= 3 { loops.append(loop) }
        }
        typealias Point = ModelerTriangulate.Point
        func outline(_ l: [Int]) -> [Point] { l.map { (Double(corners[$0].x), Double(corners[$0].y)) } }
        func inside(_ q: Point, _ l: [Point]) -> Bool {
            var yes = false, j = l.count - 1
            for i in l.indices {
                if (l[i].1 > q.1) != (l[j].1 > q.1), q.0 < (l[j].0 - l[i].0) * (q.1 - l[i].1) / (l[j].1 - l[i].1) + l[i].0 { yes.toggle() }
                j = i
            }
            return yes
        }
        let shapes = loops.map { (ids: $0, at: outline($0), area: ModelerTriangulate.signedArea(outline($0))) }
        let outers = shapes.filter { $0.area > 0 }.sorted { $0.area < $1.area }
        var holes = [[Int]](repeating: [], count: outers.count)
        for (i, h) in shapes.enumerated() where h.area <= 0 {
            // A hole no outline holds is a sliver walked backwards by noise.
            guard let o = outers.firstIndex(where: { inside(h.at[0], $0.at) }) else { throw Unclosed() }
            holes[o].append(i)
        }
        for (k, o) in outers.enumerated() {
            let ids = o.ids + holes[k].flatMap { shapes[$0].ids }
            let filled = ModelerTriangulate.triangulate(outer: o.at, holes: holes[k].map { shapes[$0].at })
            var patch = SculptMesh(positions: ids.map { corners[$0] })
            patch.triangles = filled.map { SIMD3(UInt32($0.0), UInt32($0.1), UInt32($0.2)) }
            let even = patch.filled(detail: Float(fine))
            // The outline keeps its own points; new ones are rolled up.
            var number = ids.map { UInt32(owner[$0]) }
            for p in even.positions[ids.count...] {
                number.append(UInt32(positions.count))
                positions.append(Self.float(plan.rolled(Double(p.x) / scale + start, Double(p.y))))
            }
            triangles += even.triangles.map { SIMD3(number[Int($0.x)], number[Int($0.y)], number[Int($0.z)]) }
        }
        return Array(flat.keys).sorted()
    }

    /// A flat patch with nothing but its outline's points, remade into even
    /// triangles inside it. The outline's points stay the first.
    private func filled(detail: Float) -> SculptMesh {
        var edit = SculptEditMesh(self)
        edit.fixed = Set(positions.indices)
        edit.fewest = 1
        edit.fullest(placing: spaced(detail: detail))
        // Eased toward even spacing, and turned to suit.
        for _ in 0..<4 {
            var to: [(Int, SIMD3<Float>)] = []
            for p in positions.count..<max(edit.positions.count, positions.count) {
                if let mid = edit.neighbourMean(p) { to.append((p, edit.positions[p] + (mid - edit.positions[p]) * 0.5)) }
            }
            for (p, at) in to { edit.place(p, at: at) }
            edit.fullest()
        }
        // Nothing of the outline went, so what is left keeps its number.
        var number = [UInt32](repeating: 0, count: edit.positions.count)
        var out = SculptMesh(positions: positions)
        for i in edit.positions.indices {
            if i < positions.count { number[i] = UInt32(i); continue }
            guard !edit.deadPoint[i] else { continue }
            number[i] = UInt32(out.positions.count)
            out.positions.append(edit.positions[i])
        }
        for (i, t) in edit.triangles.enumerated() where !edit.deadTriangle[i] {
            out.triangles.append(SIMD3(number[Int(t.x)], number[Int(t.y)], number[Int(t.z)]))
        }
        return out
    }

    /// Points `detail` apart in rows, each row set over by half, over the
    /// box this outline fills, none nearer the outline than they are to
    /// each other by much.
    private func spaced(detail: Float) -> [SIMD3<Float>] {
        guard let first = positions.first, detail > 0 else { return [] }
        var low = first, high = first
        for p in positions { (low, high) = (simdLow(low, p), simdHigh(high, p)) }
        struct Square: Hashable { var x: Int, y: Int }
        func square(_ p: SIMD3<Float>) -> Square { Square(x: Int(((p.x - low.x) / detail).rounded(.down)), y: Int(((p.y - low.y) / detail).rounded(.down))) }
        var near: [Square: [SIMD3<Float>]] = [:]
        // The outline is what has a triangle on one side only.
        var edges = Set<SIMD2<UInt32>>()
        for t in triangles { for e in [SIMD2(t.x, t.y), SIMD2(t.y, t.z), SIMD2(t.z, t.x)] { edges.insert(e) } }
        for e in edges where !edges.contains(SIMD2(e.y, e.x)) {
            let a = positions[Int(e.x)], b = positions[Int(e.y)]
            let n = max(1, Int((sculptLength(b - a) / (detail * 0.4)).rounded(.up)))
            for i in 0..<n {
                let p = a + (b - a) * (Float(i) / Float(n))
                near[square(p), default: []].append(p)
            }
        }
        var out: [SIMD3<Float>] = []
        let rise = detail * 0.866
        let rows = Int((high.y - low.y) / rise), across = Int((high.x - low.x) / detail)
        guard rows < 20_000, across < 20_000 else { return [] }
        for j in 0...rows {
            for i in 0...across {
                let p = SIMD3(low.x + (Float(i) + (j % 2 == 0 ? 0.25 : 0.75)) * detail, low.y + (Float(j) + 0.5) * rise, first.z)
                let s = square(p)
                var clear = true
                for x in -1...1 where clear {
                    for y in -1...1 where clear {
                        for q in near[Square(x: s.x + x, y: s.y + y)] ?? [] where sculptDot(p - q, p - q) < detail * detail * 0.45 { clear = false }
                    }
                }
                if clear { out.append(p) }
            }
        }
        return out
    }

    private func simdLow(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) }
    private func simdHigh(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)) }

    /// The thin triangles round a cut's rim mended, the rim staying a clean
    /// line: its own crowded points joined along it, the rest round it.
    private func mended(round rim: [Int], detail: Double) throws -> SculptMesh {
        var edit = SculptEditMesh(self)
        edit.minds = false
        edit.ceiling = Float(detail) * 1.5
        var line = Set(rim)
        // Two points of the rim closer than half as far as the rim's others.
        var lengths: [Float] = []
        for p in rim { for q in edit.neighbours(p) where q > p && line.contains(q) { lengths.append(sculptLength(edit.positions[q] - edit.positions[p])) } }
        lengths.sort()
        let typical = lengths.isEmpty ? Float(detail) : lengths[lengths.count / 2]
        for _ in 0..<3 {
            for p in line.sorted() where !edit.deadPoint[p] {
                let near = edit.neighbours(p).filter { line.contains($0) && sculptLength(edit.positions[$0] - edit.positions[p]) < typical * 0.5 }
                    .sorted { sculptLength(edit.positions[$0] - edit.positions[p]) < sculptLength(edit.positions[$1] - edit.positions[p]) }
                for q in near where edit.collapse(p, into: q, to: edit.positions[q], longest: Float(detail) * 2) {
                    line.remove(p)
                    break
                }
            }
        }
        edit.fixed = line
        edit.mendRound(line.sorted(), detail: typical)
        // What is still thin has a side of the rim crowded, or two of its
        // sides nearly touching: one of its points is joined into another
        // where that one is, so the rim loses points and never bends. What
        // no join will take gives way along the rim.
        edit.fixed = []
        for round in 0..<12 {
            let near = edit.withRing(edit.withRing(line.filter { !edit.deadPoint[$0] }.sorted()))
            var thin: [Int] = []
            var seen = Set<Int>()
            for p in near where !edit.deadPoint[p] { for t in edit.around[p] where seen.insert(Int(t)).inserted && edit.isThin(Int(t), 15) { thin.append(Int(t)) } }
            if thin.isEmpty { break }
            for t in thin.sorted() where !edit.deadTriangle[t] && edit.isThin(t, 15) {
                let tri = edit.triangles[t], c = [Int(tri.x), Int(tri.y), Int(tri.z)]
                let sides = [(c[0], c[1]), (c[1], c[2]), (c[2], c[0])]
                    .sorted { sculptLength(edit.positions[$0.0] - edit.positions[$0.1]) < sculptLength(edit.positions[$1.0] - edit.positions[$1.1]) }
                // The longest side turned, when it is flat enough.
                if edit.flipBetter(sides[2].0, sides[2].1) { continue }
                for (a, b) in sides.prefix(round < 4 ? 1 : 2) {
                    // The rim's point stays, whichever way round they are.
                    let ways = line.contains(a) == line.contains(b) ? [(a, b), (b, a)] : line.contains(b) ? [(a, b)] : [(b, a)]
                    if let (gone, _) = ways.first(where: { edit.collapse($0.0, into: $0.1, to: edit.positions[$0.1], longest: Float(detail) * 2.5) }) {
                        line.remove(gone)
                        break
                    }
                }
                guard round >= 2, !edit.deadTriangle[t], edit.isThin(t, 15) else { continue }
                for p in c where !edit.deadPoint[p] {
                    let all = edit.neighbours(p), ns = line.contains(p) ? all.filter(line.contains) : all
                    guard ns.count >= 2, !line.contains(p) || ns.count == 2 else { continue }
                    let mid = ns.reduce(SIMD3<Float>.zero) { $0 + edit.positions[$1] } / Float(ns.count)
                    edit.place(p, at: edit.positions[p] + (mid - edit.positions[p]) * 0.3)
                }
            }
        }
        let out = edit.mesh
        guard out.quality.closed else { throw Unclosed() }
        return out
    }
}

// MARK: - Drawing a cut on the screen

/// A cut as it is dragged: a straight line, a curve, or a lasso.
public struct SculptSliceDrag: Hashable, Sendable {
    public let tool: SculptTool
    private var raw: [CGPoint]

    public init(tool: SculptTool, from: CGPoint) {
        self.tool = tool
        raw = [from]
    }

    public var closed: Bool { tool == .sliceLasso }

    public mutating func move(to: CGPoint, shift: Bool = false) {
        guard tool == .sliceLine else {
            if let last = raw.last, hypot(to.x - last.x, to.y - last.y) >= 1.5 { raw.append(to) }
            return
        }
        guard shift else {
            raw = [raw[0], to]
            return
        }
        // Level, upright or halfway between.
        let dx = to.x - raw[0].x, dy = to.y - raw[0].y
        let step = CGFloat.pi / 4, a = (atan2(dy, dx) / step).rounded() * step, way = CGPoint(x: cos(a), y: sin(a))
        let far = dx * way.x + dy * way.y
        func clean(_ v: CGFloat, _ on: CGFloat) -> CGFloat { abs(on) < 1e-9 ? v : v + on * far }
        raw = [raw[0], CGPoint(x: clean(raw[0].x, way.x), y: clean(raw[0].y, way.y))]
    }

    /// Whether it has gone far enough to cut.
    public var isCut: Bool {
        let xs = raw.map(\.x), ys = raw.map(\.y)
        let wide = (xs.max() ?? 0) - (xs.min() ?? 0), tall = (ys.max() ?? 0) - (ys.min() ?? 0)
        return closed ? raw.count >= 6 && min(wide, tall) > 6 : hypot(wide, tall) > 6
    }

    /// The line to draw and to cut along: a freehand one evened out, no more
    /// than 96 points.
    public var points: [CGPoint] {
        guard tool != .sliceLine, raw.count > 2 else { return raw }
        var ends: [CGFloat] = [0]
        let ring = closed ? raw + [raw[0]] : raw
        for i in 1..<ring.count { ends.append(ends[i - 1] + hypot(ring[i].x - ring[i - 1].x, ring[i].y - ring[i - 1].y)) }
        let total = ends[ends.count - 1]
        guard total > 0 else { return raw }
        let n = max(closed ? 12 : 8, min(closed ? 96 : 95, Int(total / 6)))
        var i = 1
        var out = (0...n).map { k -> CGPoint in
            let at = total * CGFloat(k) / CGFloat(n)
            while i < ring.count - 1, ends[i] < at { i += 1 }
            let run = ends[i] - ends[i - 1], t = run > 0 ? (at - ends[i - 1]) / run : 0
            return CGPoint(x: ring[i - 1].x + (ring[i].x - ring[i - 1].x) * t, y: ring[i - 1].y + (ring[i].y - ring[i - 1].y) * t)
        }
        if closed { out.removeLast() }
        out = SculptCutLine.untangled(out.map { ($0.x, $0.y) }, closed: closed).map { CGPoint(x: $0.x, y: $0.y) }
        let count = out.count
        for round in 0..<8 {
            let by: CGFloat = round % 2 == 0 ? 0.5 : -0.52
            let was = out
            for j in 0..<count where closed || (j > 0 && j < count - 1) {
                let a = was[(j + count - 1) % count], b = was[(j + 1) % count]
                out[j].x += ((a.x + b.x) / 2 - was[j].x) * by
                out[j].y += ((a.y + b.y) / 2 - was[j].y) * by
            }
        }
        return out
    }

    /// The cut it makes in a view of `size` looked at through `camera`.
    public func cut(camera: ModelerCamera, size: CGSize, option: Bool) -> SculptCut {
        let plane = ModelerPlane(origin: camera.target, normal: camera.forward)
        let path = points.compactMap { p -> Vec3? in
            let ray = camera.ray(at: p, in: size)
            return ray.hit(plane).map { ray.point(at: $0) }
        }
        return SculptCut(path: path, through: camera.forward, eye: camera.parallel ? nil : camera.eye, closed: closed, invert: option)
    }

    /// What goes, as an outline to shade: the lasso's own, or the line run on
    /// past the view's edges and round its left (`left`) or right. For what
    /// goes outside a lasso, the caller fills the view less this.
    public func shade(left: Bool) -> [CGPoint] {
        let p = points
        guard !closed, p.count >= 2 else { return p }
        return (left ? run(p.map { ($0.x, -$0.y) }).left : run(p.reversed().map { ($0.x, -$0.y) }).left).map { CGPoint(x: $0.x, y: -$0.y) }
    }

    /// The screen's y runs down; a line's left is told with y up.
    private func run(_ p: [SculptCutLine.Point]) -> (line: [SculptCutLine.Point], left: [SculptCutLine.Point]) { SculptCutLine.ranOn(p, far: 8_000) }

    /// The line itself, run on past the view's edges when it is open.
    public var stroke: [CGPoint] {
        let p = points
        return closed || p.count < 2 ? p : run(p.map { ($0.x, -$0.y) }).line.map { CGPoint(x: $0.x, y: -$0.y) }
    }
}
