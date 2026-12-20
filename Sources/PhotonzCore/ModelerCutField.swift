import Foundation

// MARK: - How far a place is from a cut
//
// A curve cast onto a surface, as short straight runs lying on it, read by
// how far any place is from the nearest of them. Several curves are read
// together, each less its own width, so where two gaps cross the edge runs
// round the crossing by itself.

struct ModelerCutField: Sendable {

    struct Run: Sendable {
        var a: Vec3, b: Vec3
        /// The surface's facing at each end.
        var na: Vec3, nb: Vec3
        /// Which way is the curve's left, in the surface.
        var left: Vec3
        var cut: Int
        /// How far from the curve the surface is cut back, at each end.
        var wa: Double, wb: Double
        /// How far along the curve each end is.
        var ta: Double, tb: Double
    }

    struct Hit: Sendable {
        var d: Double
        /// The distance less the width there: 0 on the edge of the gap.
        var f: Double
        /// From the place to the curve.
        var way: Vec3
        var cut: Int
        var t: Double
        /// The surface's facing at the curve, and whether the place is on
        /// the curve's left.
        var facing: Vec3
        var onLeft: Bool
        /// The curve's left there.
        var left: Vec3 = .zero
        /// Which run.
        var run = 0
    }

    private struct Node {
        var lo: Vec3, hi: Vec3
        /// Its runs, or its two halves.
        var from: Int, to: Int
        var left = -1, right = -1
    }

    private(set) var runs: [Run]
    private var nodes: [Node] = []
    let widest: Double
    /// The surface is cut on the line itself, everything on its left going,
    /// rather than a width either side of it.
    let oneSided: Bool

    init(_ given: [Run], oneSided one: Bool = false) {
        runs = given
        oneSided = one
        widest = given.reduce(0) { max($0, $1.wa, $1.wb) }
        guard !runs.isEmpty else { return }
        build(0, runs.count)
    }

    @discardableResult
    private mutating func build(_ from: Int, _ to: Int) -> Int {
        var lo = Vec3(.infinity, .infinity, .infinity), hi = lo * -1
        for r in runs[from..<to] {
            for p in [r.a, r.b] {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
        }
        let me = nodes.count
        nodes.append(Node(lo: lo, hi: hi, from: from, to: to))
        guard to - from > 4 else { return me }
        let d = hi - lo
        let m = (from + to) / 2
        func at(_ r: Run) -> Double {
            let c = r.a + r.b
            return d.x >= d.y && d.x >= d.z ? c.x : d.y >= d.z ? c.y : c.z
        }
        runs[from..<to].sort { at($0) < at($1) }
        let l = build(from, m), r = build(m, to)
        nodes[me].left = l
        nodes[me].right = r
        return me
    }

    private func off(_ n: Node, _ p: Vec3) -> Double {
        // Written out: this is asked hundreds of thousands of times a cut.
        let x = p.x < n.lo.x ? n.lo.x - p.x : p.x > n.hi.x ? p.x - n.hi.x : 0
        let y = p.y < n.lo.y ? n.lo.y - p.y : p.y > n.hi.y ? p.y - n.hi.y : 0
        let z = p.z < n.lo.z ? n.lo.z - p.z : p.z > n.hi.z ? p.z - n.hi.z : 0
        return (x * x + y * y + z * z).squareRoot()
    }

    /// The nearest run to `p`, of those facing much the way `facing` does.
    func nearest(_ p: Vec3, facing: Vec3?, within: Double) -> Hit? {
        guard !nodes.isEmpty else { return nil }
        var best: Hit?
        var most = within
        var todo = [0]
        while let k = todo.popLast() {
            let n = nodes[k]
            guard off(n, p) - widest < most else { continue }
            if n.left >= 0 {
                let (l, r) = (off(nodes[n.left], p), off(nodes[n.right], p))
                if l < r { todo.append(n.right); todo.append(n.left) } else { todo.append(n.left); todo.append(n.right) }
                continue
            }
            var i = n.from - 1
            while i + 1 < n.to {
                i += 1
                let r = runs[i]
                if let facing, facing.dot(r.na) < -0.1 { continue }
                let d = r.b - r.a, l = d.dot(d)
                var s = l > 0 ? (p - r.a).dot(d) / l : 0
                s = s < 0 ? 0 : s > 1 ? 1 : s
                let way = r.a + d * s - p, far = way.length
                let f = far - (r.wa + (r.wb - r.wa) * s)
                if f < most || (f == most && best == nil) {
                    most = f
                    best = Hit(d: far, f: f, way: way, cut: r.cut, t: r.ta + (r.tb - r.ta) * s,
                               facing: (r.na * (1 - s) + r.nb * s).normalized, onLeft: way.dot(r.left) < 0, left: r.left, run: i)
                }
            }
        }
        if oneSided, let d = best?.d, best?.onLeft == true { best?.f = -d }
        return best
    }
}

// MARK: - A cut down a crease

extension ModelerCutField {
    /// Where a cut runs along a crease the body folds away on each side of
    /// it: there the gap stands square to the line half way between the two
    /// sides, each cut back far enough for that, and its walls run straight in
    /// side by side rather than into one another. `halves` is half of each
    /// cut's gap.
    func alongCreases(of sheet: ModelerSheet, halves: [Int: Double]) -> ModelerCutField {
        // Beside each run, how far to its left each bit of surface lies (-1 to
        // 1, read across the run) and which way it faces.
        var beside = [[(side: Double, facing: Vec3)]](repeating: [], count: runs.count)
        for (i, t) in sheet.triangles.enumerated() {
            let m = (sheet.positions[t.0] + sheet.positions[t.1] + sheet.positions[t.2]) * (1.0 / 3)
            guard let h = nearest(m, facing: nil, within: 0.5 * widest), h.d > 0 else { continue }
            // Only beside it: past a corner in the curve is neither side.
            let d = (runs[h.run].b - runs[h.run].a).normalized, way = h.way.normalized
            guard abs(way.dot(d)) < 0.3 else { continue }
            let n = (sheet.positions[t.1] - sheet.positions[t.0]).cross(sheet.positions[t.2] - sheet.positions[t.0]).normalized * sheet.area(i)
            beside[h.run].append((-way.dot(h.left), n))
        }
        var left = [Vec3](repeating: .zero, count: runs.count), right = left
        for (k, list) in beside.enumerated() {
            guard let lo = list.map(\.side).min(), let hi = list.map(\.side).max() else { continue }
            // The run's own left lies in one of its two sides, so past a
            // square crease the other side reads near 0: what tells them
            // apart is half way between the two, not 0.
            let split = hi - lo > 0.5 ? (lo + hi) / 2 : 0
            for b in list { if b.side > split { left[k] = left[k] + b.facing } else { right[k] = right[k] + b.facing } }
        }
        var out = runs, folds = false
        // A run too short to have a triangle of its own reads its neighbours'.
        var near: [Int: [Int]] = [:]
        for i in runs.indices { near[runs[i].cut, default: []].append(i) }
        for list in near.values {
            let order = list.sorted { runs[$0].ta < runs[$1].ta }
            for (k, i) in order.enumerated() {
                var l = left[i], r = right[i], reach = 1
                while l.length == 0 || r.length == 0, reach < 6 {
                    for j in [k - reach, k + reach] where order.indices.contains(j) {
                        guard (runs[order[j]].a - runs[i].a).length < 4 * widest else { continue }
                        if left[i].length == 0 { l = l + left[order[j]] }
                        if right[i].length == 0 { r = r + right[order[j]] }
                    }
                    reach += 1
                }
                guard l.length > 0, r.length > 0 else { continue }
                let (a, b) = (l.normalized, r.normalized)
                guard a.dot(b) < 0.97, a.dot(b) > -0.9, let half = halves[runs[i].cut] else { continue }
                let n = (a + b).normalized, d = (runs[i].b - runs[i].a).normalized
                out[i].na = n
                out[i].nb = n
                let side = n.cross(d).normalized
                out[i].left = side.dot(runs[i].left) < 0 ? side * -1 : side
                let more = half / max(n.dot(a), 0.3) - half
                out[i].wa += more
                out[i].wb += more
                folds = true
            }
        }
        return folds ? ModelerCutField(out, oneSided: oneSided) : self
    }
}

// MARK: - Casting a curve onto a sheet

extension ModelerSheet {

    /// One connected stretch of a cast curve.
    struct Cast: Sendable {
        var runs: [ModelerCutField.Run]
        /// Whether it comes back on itself.
        var length: Double { runs.reduce(0) { $0 + ($1.b - $1.a).length } }
    }

    /// `curve` laid on the sheet: along `along`, or square to the plane it was
    /// drawn in, or (a curve in no plane) to the nearest place. The side of
    /// the body it meets first is cut; `through` cuts every side it passes.
    func cast(_ points: [Vec3], closed: Bool, along given: Vec3?, through: Bool) -> [Cast] {
        guard points.count >= 2 else { return [] }
        let size = max(extent, 1e-9)
        var along = given?.normalized
        let reach = ModelerBody.size(of: points)
        let off = points.map { ModelerSkinCurve.gap($0, points[0], points[points.count - 1]) }.max() ?? 0
        if along == nil {
            if closed || off > 1e-3 * reach {
                let ring = closed ? points : points + [points[0]]
                guard let flat = ModelerBody.bestPlane(ring), points.allSatisfy({ abs(flat.distance(to: $0)) < 1e-4 * max(reach, 1e-9) }) else {
                    return nearest(points, closed: closed)
                }
                along = flat.normal
            } else {
                // A straight line lies in many planes: it is cast the way the
                // surface faces nearest its middle.
                let m = (points[0] + points[points.count - 1]) * 0.5, d = (points[points.count - 1] - points[0]).normalized
                var best = (Double.infinity, Vec3.zero)
                for i in positions.indices {
                    let l = (positions[i] - m).length
                    if l < best.0 { best = (l, best.0 < 1e-3 * size ? best.1 : l < 1e-3 * size ? normals[i] : (positions[i] - m).normalized) }
                }
                var way = best.1 - d * best.1.dot(d)
                // Near enough along an axis is meant along it.
                for axis in [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)] where abs(axis.dot(d)) < 1e-6 && abs(way.normalized.dot(axis)) > 0.94 {
                    way = axis
                }
                guard way.length > 1e-6 else { return nearest(points, closed: closed) }
                along = way.normalized
            }
        }
        guard let d = along, d.length > 0 else { return [] }
        return curtain(points, closed: closed, along: d, through: through, size: size)
    }

    private func curtain(_ points: [Vec3], closed: Bool, along d: Vec3, through: Bool, size: Double) -> [Cast] {
        let u = d.anyPerpendicular, v = d.cross(u)
        func flat(_ p: Vec3) -> (Double, Double) { (p.dot(u), p.dot(v)) }
        // The curve's straight runs, seen along `d`.
        struct Wall { var a: Vec3, e: Vec3, n: Vec3, l: Double, t: Double, lo: (Double, Double), hi: (Double, Double) }
        var walls: [Wall] = []
        let ring = closed ? points + [points[0]] : points
        var t = 0.0
        for (a, b) in zip(ring, ring.dropFirst()) {
            let w = b - a, e = w - d * w.dot(d), l = e.length
            guard l > 1e-9 * size else { continue }
            let (p, q) = (flat(a), flat(b))
            walls.append(Wall(a: a, e: e * (1 / l), n: d.cross(e * (1 / l)), l: l, t: t,
                              lo: (min(p.0, q.0), min(p.1, q.1)), hi: (max(p.0, q.0), max(p.1, q.1))))
            t += l
        }
        guard !walls.isEmpty else { return [] }
        // Which walls stand over a patch of the view.
        let lo = (walls.map(\.lo.0).min() ?? 0, walls.map(\.lo.1).min() ?? 0), hi = (walls.map(\.hi.0).max() ?? 0, walls.map(\.hi.1).max() ?? 0)
        let cell = max(hi.0 - lo.0, hi.1 - lo.1, 1e-9) / 48
        func col(_ x: Double, _ l: Double) -> Int { Int(((x - l) / cell).rounded(.down)) }
        let across = 50
        var over = [[Int]](repeating: [], count: across * across)
        for (i, w) in walls.enumerated() {
            for x in col(w.lo.0, lo.0)...min(across - 1, col(w.hi.0, lo.0)) { for y in col(w.lo.1, lo.1)...min(across - 1, col(w.hi.1, lo.1)) { over[x * across + y].append(i) } }
        }
        // Most triangles of a body made fine beside other cuts stand under no
        // wall: they cost a look at the patch they lie in and nothing more.
        var under: [Int] = []
        var made: [(run: ModelerCutField.Run, wall: Int, depth: Double)] = []
        let seen = at.map(flat)
        for tri in triangles {
            let (i, j, k) = (place[tri.0], place[tri.1], place[tri.2])
            let x0 = min(seen[i].0, seen[j].0, seen[k].0), x1 = max(seen[i].0, seen[j].0, seen[k].0)
            let y0 = min(seen[i].1, seen[j].1, seen[k].1), y1 = max(seen[i].1, seen[j].1, seen[k].1)
            guard x1 >= lo.0, x0 <= hi.0, y1 >= lo.1, y0 <= hi.1 else { continue }
            under.removeAll(keepingCapacity: true)
            for x in max(0, col(x0, lo.0))...min(across - 1, max(0, col(x1, lo.0))) { for y in max(0, col(y0, lo.1))...min(across - 1, max(0, col(y1, lo.1))) {
                for w in over[x * across + y] where !under.contains(w) { under.append(w) }
            } }
            if under.isEmpty { continue }
            under.sort()
            for w in under {
                let wall = walls[w]
                func side(_ p: Int) -> Double { (at[p] - wall.a).dot(wall.n) }
                let s = [side(i), side(j), side(k)]
                var ends: [(Vec3, Vec3)] = []
                for (a, b, ca, cb) in [(i, j, tri.0, tri.1), (j, k, tri.1, tri.2), (k, i, tri.2, tri.0)] {
                    let (fa, fb) = (a == i ? s[0] : a == j ? s[1] : s[2], b == i ? s[0] : b == j ? s[1] : s[2])
                    guard (fa >= 0) != (fb >= 0) else { continue }
                    // From the lower place, so both sides find the same point.
                    let low = a < b
                    let (p, q, fp, fq, np, nq) = low ? (at[a], at[b], fa, fb, normals[ca], normals[cb]) : (at[b], at[a], fb, fa, normals[cb], normals[ca])
                    let f = fp / (fp - fq)
                    ends.append((p + (q - p) * f, np * (1 - f) + nq * f))
                }
                guard ends.count == 2 else { continue }
                var (p, q) = (ends[0], ends[1])
                var (x, y) = ((p.0 - wall.a).dot(wall.e), (q.0 - wall.a).dot(wall.e))
                if x > y { swap(&p, &q); swap(&x, &y) }
                guard y >= 0, x <= wall.l else { continue }
                func cutAt(_ z: Double) -> (Vec3, Vec3) {
                    let f = y - x > 1e-12 * size ? (z - x) / (y - x) : 0
                    return (p.0 + (q.0 - p.0) * f, p.1 * (1 - f) + q.1 * f)
                }
                let (a, b) = (x < 0 ? cutAt(0) : p, y > wall.l ? cutAt(wall.l) : q)
                guard (b.0 - a.0).length > 1e-10 * size else { continue }
                let n = (a.1 + b.1).normalized
                let left = (wall.n - n * n.dot(wall.n)).normalized
                made.append((.init(a: a.0, b: b.0, na: a.1.normalized, nb: b.1.normalized, left: left, cut: 0, wa: 0, wb: 0,
                                   ta: wall.t + max(x, 0), tb: wall.t + min(y, wall.l)), w,
                             ((a.0 + b.0) * 0.5 - wall.a).dot(d)))
            }
        }
        guard !made.isEmpty else { return [] }
        // Stretches: runs that meet end to end.
        var up = Array(made.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while up[i] != i { up[i] = up[up[i]]; i = up[i] }
            return i
        }
        let near = 1e-6 * size
        var found: [Cell: [(Vec3, Int)]] = [:]
        for (i, m) in made.enumerated() {
            for p in [m.run.a, m.run.b] {
                let c = Cell(p, near * 2)
                for x in -1...1 { for y in -1...1 { for z in -1...1 {
                    for (q, o) in found[Cell(x: c.x + x, y: c.y + y, z: c.z + z)] ?? [] where (q - p).length <= near { up[root(i)] = root(o) }
                } } }
                found[c, default: []].append((p, i))
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in made.indices { groups[root(i), default: []].append(i) }
        guard !through, groups.count > 1 else { return groups.keys.sorted().map { k in Cast(runs: (groups[k] ?? []).map { made[$0].run }) } }
        // The side met first: from outside, the nearer; from inside, the way
        // it is nearer on the whole, toward the viewer when there is nothing
        // between them.
        let ahead = made.filter { $0.depth >= 0 }, behind = made.filter { $0.depth < 0 }
        var sense = 1.0
        if ahead.isEmpty { sense = -1 } else if !behind.isEmpty {
            let a = ahead.reduce(0) { $0 + $1.depth } / Double(ahead.count), b = -behind.reduce(0) { $0 + $1.depth } / Double(behind.count)
            if abs(a - b) < 1e-3 * size {
                let lead = abs(d.z) > 0.01 ? d.z : abs(d.y) > 0.01 ? d.y : d.x
                sense = lead > 0 ? 1 : -1
            } else { sense = a < b ? 1 : -1 }
        }
        var first: [Int: (Double, Int)] = [:]
        var of: [Int: Set<Int>] = [:]
        for (i, m) in made.enumerated() {
            let g = root(i)
            of[g, default: []].insert(m.wall)
            let x = m.depth * sense
            guard x >= -near else { continue }
            if first[m.wall].map({ x < $0.0 }) ?? true { first[m.wall] = (x, g) }
        }
        let kept = groups.keys.sorted().filter { g in
            let mine = of[g] ?? []
            return mine.filter { first[$0]?.1 == g }.count * 2 >= mine.count
        }
        return kept.map { k in Cast(runs: (groups[k] ?? []).map { made[$0].run }) }
    }

    /// A curve in no plane, each place of it laid on the nearest of the
    /// surface.
    private func nearest(_ points: [Vec3], closed: Bool) -> [Cast] {
        guard !triangles.isEmpty else { return [] }
        let size = max(extent, 1e-9)
        let open = Set(openSides().values.flatMap { [place[$0.0], place[$0.1]] })
        func lay(_ p: Vec3) -> (Vec3, Vec3)? {
            var best = (Double.infinity, Vec3.zero, Vec3.zero, false)
            for t in triangles {
                let (a, b, c) = (positions[t.0], positions[t.1], positions[t.2])
                let (q, w) = ModelerSheet.closest(p, a, b, c)
                let l = (q - p).length
                if l < best.0 {
                    let n = (normals[t.0] * w.0 + normals[t.1] * w.1 + normals[t.2] * w.2).normalized
                    let rim = (w.0 < 1e-9 && open.contains(place[t.1]) && open.contains(place[t.2]))
                        || (w.1 < 1e-9 && open.contains(place[t.0]) && open.contains(place[t.2]))
                        || (w.2 < 1e-9 && open.contains(place[t.0]) && open.contains(place[t.1]))
                    best = (l, q, n, rim)
                }
            }
            // Past the surface's own edge: it lands on nothing.
            if best.3, best.0 > 1e-6 * size, abs((p - best.1).normalized.dot(best.2)) < 0.9 { return nil }
            return (best.1, best.2)
        }
        var out: [Cast] = []
        var run: [ModelerCutField.Run] = []
        var last: (Vec3, Vec3)?
        var t = 0.0
        for p in closed ? points + [points[0]] : points {
            guard let here = lay(p) else {
                if !run.isEmpty { out.append(Cast(runs: run)) }
                run = []
                last = nil
                continue
            }
            if let last, (here.0 - last.0).length > 1e-9 * size {
                let d = here.0 - last.0, n = (here.1 + last.1).normalized
                run.append(.init(a: last.0, b: here.0, na: last.1, nb: here.1, left: n.cross(d).normalized, cut: 0, wa: 0, wb: 0, ta: t, tb: t + d.length))
                t += d.length
            }
            last = here
        }
        if !run.isEmpty { out.append(Cast(runs: run)) }
        return out
    }

    /// The point of a triangle nearest `p`, and how much of each corner it is.
    static func closest(_ p: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> (Vec3, (Double, Double, Double)) {
        let ab = b - a, ac = c - a, ap = p - a
        let d1 = ab.dot(ap), d2 = ac.dot(ap)
        if d1 <= 0, d2 <= 0 { return (a, (1, 0, 0)) }
        let bp = p - b, d3 = ab.dot(bp), d4 = ac.dot(bp)
        if d3 >= 0, d4 <= d3 { return (b, (0, 1, 0)) }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 {
            let v = d1 / (d1 - d3)
            return (a + ab * v, (1 - v, v, 0))
        }
        let cp = p - c, d5 = ab.dot(cp), d6 = ac.dot(cp)
        if d6 >= 0, d5 <= d6 { return (c, (0, 0, 1)) }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 {
            let w = d2 / (d2 - d6)
            return (a + ac * w, (1 - w, 0, w))
        }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 {
            let w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
            return (b + (c - b) * w, (0, 1 - w, w))
        }
        let k = 1 / (va + vb + vc), v = vb * k, w = vc * k
        return (a + ab * v + ac * w, (1 - v - w, v, w))
    }
}
