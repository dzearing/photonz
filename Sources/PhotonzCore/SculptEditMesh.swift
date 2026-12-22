import Foundation

// MARK: - A sculpt opened for a stroke
//
// While a brush works, the mesh needs to know which triangles meet at each
// point, so that points can move and the triangles under the brush can be
// remade as they go: an edge grown longer than the detail is split, one
// shrunk shorter is joined away, a pair whose shared edge is the wrong
// diagonal is flipped, and the points are eased toward even spacing. That is
// dynamic detail: however far a stroke pulls the surface, the triangles
// under it stay about the detail size (Botsch and Kobbelt's isotropic
// remeshing, done only where the brush is).
//
// Points and triangles that go away are marked dead, not removed, so every
// id stays good for the whole stroke; `mesh` packs what is left.

struct SculptEditMesh {
    var positions: [SIMD3<Float>]
    var triangles: [SIMD3<UInt32>]
    var deadTriangle: [Bool]
    var deadPoint: [Bool]
    /// The live triangles round each point.
    var around: [[Int32]]
    /// Every point a refine has worked on this stroke, for the last mend.
    var touched = Set<Int>()
    /// No join makes an edge longer than this, however long the edges
    /// round it already were: half again the sculpt's coarsest detail.
    var ceiling = Float.infinity

    init(_ m: SculptMesh) {
        positions = m.positions
        triangles = m.triangles
        deadTriangle = [Bool](repeating: false, count: m.triangles.count)
        deadPoint = [Bool](repeating: false, count: m.positions.count)
        var counts = [Int](repeating: 0, count: m.positions.count)
        for t in m.triangles {
            counts[Int(t.x)] += 1
            counts[Int(t.y)] += 1
            counts[Int(t.z)] += 1
        }
        around = counts.map { c in
            var a: [Int32] = []
            a.reserveCapacity(c)
            return a
        }
        for (i, t) in m.triangles.enumerated() {
            around[Int(t.x)].append(Int32(i))
            around[Int(t.y)].append(Int32(i))
            around[Int(t.z)].append(Int32(i))
        }
    }

    /// The live points and triangles, renumbered.
    var mesh: SculptMesh {
        var newID = [UInt32](repeating: .max, count: positions.count)
        var out = SculptMesh()
        out.positions.reserveCapacity(positions.count)
        for i in positions.indices where !deadPoint[i] && !around[i].isEmpty {
            newID[i] = UInt32(out.positions.count)
            out.positions.append(positions[i])
        }
        out.triangles.reserveCapacity(triangles.count)
        for (i, t) in triangles.enumerated() where !deadTriangle[i] {
            out.triangles.append(SIMD3(newID[Int(t.x)], newID[Int(t.y)], newID[Int(t.z)]))
        }
        return out
    }

    // MARK: Reading

    /// The points joined to `p` by an edge.
    func neighbours(_ p: Int) -> [Int] {
        var out: [Int] = []
        out.reserveCapacity(around[p].count + 1)
        for t in around[p] {
            let tri = triangles[Int(t)]
            for q in [Int(tri.x), Int(tri.y), Int(tri.z)] where q != p && !out.contains(q) { out.append(q) }
        }
        return out
    }

    func normal(ofTriangle t: Int) -> SIMD3<Float> {
        let tri = triangles[t]
        let a = positions[Int(tri.x)], b = positions[Int(tri.y)], c = positions[Int(tri.z)]
        return sculptCross(b - a, c - a)
    }

    /// The point's normal, from the triangles round it weighted by area.
    func normal(at p: Int) -> SIMD3<Float> {
        var n = SIMD3<Float>.zero
        for t in around[p] { n += normal(ofTriangle: Int(t)) }
        let l = sculptLength(n)
        return l > 0 ? n / l : SIMD3(0, 1, 0)
    }

    /// The point nearest `q`, every point read.
    func nearest(to q: SIMD3<Float>) -> Int? {
        var best: Int?, bestD = Float.infinity
        for i in positions.indices where !deadPoint[i] && !around[i].isEmpty {
            let d = sculptDot(positions[i] - q, positions[i] - q)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    /// The point nearest `q` found by walking edges from `start`: quick
    /// when `q` is near where the last dab was.
    func walk(from start: Int, toward q: SIMD3<Float>) -> Int {
        var at = start
        var d = sculptDot(positions[at] - q, positions[at] - q)
        for _ in 0..<10_000 {
            var moved = false
            for n in neighbours(at) {
                let dn = sculptDot(positions[n] - q, positions[n] - q)
                if dn < d {
                    d = dn
                    at = n
                    moved = true
                }
            }
            if !moved { break }
        }
        return at
    }

    /// Every point within `radius` of `center` joined to `seed` through
    /// points that are too: the surface the brush touches, never the far
    /// side of a thin part the ball of the brush happens to reach.
    func within(_ radius: Float, of center: SIMD3<Float>, from seed: Int) -> [Int] {
        let r2 = radius * radius
        return within(from: seed) { p in
            let d = p - center
            return sculptDot(d, d) <= r2
        }
    }

    /// Every point `inside` says yes to, joined to `seed` through points it
    /// says yes to as well.
    func within(from seed: Int, _ inside: (SIMD3<Float>) -> Bool) -> [Int] {
        var seen: Set<Int> = [seed]
        var out = [seed]
        var k = 0
        while k < out.count {
            let p = out[k]
            k += 1
            for n in neighbours(p) where !seen.contains(n) {
                seen.insert(n)
                if inside(positions[n]) { out.append(n) }
            }
        }
        return out
    }

    // MARK: Changing

    /// The triangles that have both `a` and `b`.
    func sharing(_ a: Int, _ b: Int) -> [Int] {
        around[a].compactMap { t in
            let tri = triangles[Int(t)]
            return (Int(tri.x) == b || Int(tri.y) == b || Int(tri.z) == b) ? Int(t) : nil
        }
    }

    /// The triangle's corners turned so they read `(a, b, other)`, or nil
    /// when it does not walk from `a` to `b`.
    func reading(_ t: Int, from a: Int, to b: Int) -> Int? {
        let tri = triangles[t]
        let c = [Int(tri.x), Int(tri.y), Int(tri.z)]
        for k in 0..<3 where c[k] == a && c[(k + 1) % 3] == b { return c[(k + 2) % 3] }
        return nil
    }

    private mutating func remove(_ t: Int, from p: Int) {
        if let i = around[p].firstIndex(of: Int32(t)) { around[p].remove(at: i) }
    }

    /// Splits the edge at its middle; returns the new point. Nil when the
    /// edge is not between exactly two triangles.
    @discardableResult
    mutating func split(_ a: Int, _ b: Int) -> Int? {
        let both = sharing(a, b)
        guard both.count == 2 else { return nil }
        let m = positions.count
        positions.append((positions[a] + positions[b]) * 0.5)
        deadPoint.append(false)
        around.append([])
        for t in both {
            // Read the triangle as u -> v -> w with {u, v} = {a, b}.
            let (u, v): (Int, Int) = reading(t, from: a, to: b) != nil ? (a, b) : (b, a)
            guard let w = reading(t, from: u, to: v) else { return nil }
            triangles[t] = SIMD3(UInt32(u), UInt32(m), UInt32(w))
            let added = triangles.count
            triangles.append(SIMD3(UInt32(m), UInt32(v), UInt32(w)))
            deadTriangle.append(false)
            remove(t, from: v)
            around[v].append(Int32(added))
            around[w].append(Int32(added))
            around[m].append(Int32(t))
            around[m].append(Int32(added))
        }
        return m
    }

    /// Turns the edge between two triangles to join their other corners
    /// instead. Refused when those are already joined or a corner would be
    /// left with fewer than three edges.
    @discardableResult
    mutating func flip(_ a: Int, _ b: Int) -> Bool {
        let both = sharing(a, b)
        guard both.count == 2 else { return false }
        let t1: Int, t2: Int
        if reading(both[0], from: a, to: b) != nil { (t1, t2) = (both[0], both[1]) } else { (t1, t2) = (both[1], both[0]) }
        guard let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a), c != d else { return false }
        guard around[a].count > 3, around[b].count > 3, !neighbours(c).contains(d) else { return false }
        triangles[t1] = SIMD3(UInt32(a), UInt32(d), UInt32(c))
        triangles[t2] = SIMD3(UInt32(d), UInt32(b), UInt32(c))
        remove(t2, from: a)
        remove(t1, from: b)
        around[c].append(Int32(t2))
        around[d].append(Int32(t1))
        return true
    }

    /// Joins `a` into `b`, which moves to `to`. Refused (false) when it
    /// would tangle the surface, fold a triangle over, leave a corner with
    /// fewer than three edges, or make an edge longer than `longest`.
    @discardableResult
    mutating func collapse(_ a: Int, into b: Int, to: SIMD3<Float>, longest: Float) -> Bool {
        let both = sharing(a, b)
        guard both.count == 2 else { return false }
        var opposite: [Int] = []
        for t in both {
            let tri = triangles[t]
            for q in [Int(tri.x), Int(tri.y), Int(tri.z)] where q != a && q != b { opposite.append(q) }
        }
        // The two ends share exactly the two opposite corners: otherwise
        // joining them pinches the surface.
        let na = Set(neighbours(a)), nb = Set(neighbours(b))
        guard na.intersection(nb) == Set(opposite), opposite.count == 2 else { return false }
        guard opposite.allSatisfy({ around[$0].count > 3 }), around[a].count + around[b].count - 4 >= 3 else { return false }
        let l2 = longest * longest
        let give = sculptLength(positions[a] - positions[b]) / 2
        // No triangle that stays may fold over or grow an edge too long.
        for p in [a, b] {
            for t in around[p] where !both.contains(Int(t)) {
                let tri = triangles[Int(t)]
                var c = [Int(tri.x), Int(tri.y), Int(tri.z)]
                let before = normal(ofTriangle: Int(t))
                let was = c.map { positions[$0] }
                var pts = was
                for k in 0..<3 where c[k] == a || c[k] == b {
                    pts[k] = to
                    c[k] = b
                }
                let after = sculptCross(pts[1] - pts[0], pts[2] - pts[0])
                let lb = sculptLength(before), la = sculptLength(after)
                guard la > 0 else { return false }
                // A triangle with no area has no way it faces: judge it by
                // the way the surface faces round the point that stays.
                let facing = lb > 1e-12 ? before / lb : normal(at: b)
                guard sculptDot(facing, after) / la > 0.2 else { return false }
                // Never leave a triangle nearly flat (a corner under 3
                // degrees) unless it was already that thin.
                let was0 = SculptEditMesh.smallestCorner(was[0], was[1], was[2])
                guard SculptEditMesh.smallestCorner(pts[0], pts[1], pts[2]) >= min(was0, 0.05) else { return false }
                // An edge may not grow past `longest`, unless it was already
                // longer (the coarser surface round a finer patch): then by
                // no more than half the edge being joined.
                for k in 0..<3 where c[k] == b {
                    for j in 0..<3 where j != k {
                        let e = pts[j] - to
                        let old = min(sculptLength(was[j] - was[k]) + give, ceiling)
                        if sculptDot(e, e) > max(l2, old * old) { return false }
                    }
                }
            }
        }
        for t in both {
            deadTriangle[t] = true
            let tri = triangles[t]
            for q in [Int(tri.x), Int(tri.y), Int(tri.z)] { remove(t, from: q) }
        }
        for t in around[a] {
            var tri = triangles[Int(t)]
            if Int(tri.x) == a { tri.x = UInt32(b) }
            if Int(tri.y) == a { tri.y = UInt32(b) }
            if Int(tri.z) == a { tri.z = UInt32(b) }
            triangles[Int(t)] = tri
            around[b].append(t)
        }
        around[a] = []
        deadPoint[a] = true
        positions[b] = to
        return true
    }

    // MARK: Dynamic detail

    /// Remakes the triangles round `points` to about `detail` across:
    /// splits, joins, flips and eases (unless `ease` is false: pinch and
    /// crease gather points across their line on purpose, and ease only
    /// along it, `easeAlong`, so points do not bunch on the line). Points in `pinned` never move (the
    /// leading edge of a pull: joining or easing them would drag it back).
    /// Returns the points now in that patch (new ones included, dead ones
    /// left out).
    @discardableResult
    mutating func refine(_ points: [Int], detail: Float, pinned: Set<Int> = [], ease: Bool = true, easeAlong: SIMD3<Float>? = nil) -> [Int] {
        let long = detail * 4 / 3, short = detail * 4 / 5
        var patch = Set(points.filter { !deadPoint[$0] })
        func edges() -> [(Int, Int, Float)] {
            var out: [(Int, Int, Float)] = []
            var seen = Set<UInt64>()
            for p in patch.sorted() where !deadPoint[p] {
                for q in neighbours(p) {
                    let key = p < q ? UInt64(p) << 32 | UInt64(q) : UInt64(q) << 32 | UInt64(p)
                    guard seen.insert(key).inserted else { continue }
                    out.append((p, q, sculptLength(positions[q] - positions[p])))
                }
            }
            return out
        }
        // Split what is too long, longest first, until nothing is.
        for _ in 0..<12 {
            let todo = edges().filter { $0.2 > long }.sorted { $0.2 > $1.2 }
            if todo.isEmpty { break }
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) > long else { continue }
                // The long edge of a flat triangle (its far corner nearly on
                // the edge) is flipped, never split: its middle would land
                // on that corner.
                if widestOpposite(a, b) > 150 * Double.pi / 180 {
                    _ = flipBetter(a, b)
                    continue
                }
                if let m = split(a, b) { patch.insert(m) }
            }
        }
        // Join what is too short, shortest first.
        for _ in 0..<3 {
            let todo = edges().filter { $0.2 < short }.sorted { $0.2 < $1.2 }
            if todo.isEmpty { break }
            var joined = false
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) < short, !sharing(a, b).isEmpty else { continue }
                if join(a, b, pinned: pinned, longest: long) != nil { joined = true }
            }
            if !joined { break }
        }
        // Flip any edge whose two triangles are nearly flat to each other
        // and would be fuller turned the other way (the opposite corners'
        // angles add to more than a half turn).
        for _ in 0..<3 {
            var flipped = false
            for (a, b, _) in edges() where !deadPoint[a] && !deadPoint[b] {
                let both = sharing(a, b)
                guard both.count == 2 else { continue }
                let t1 = reading(both[0], from: a, to: b) != nil ? both[0] : both[1]
                let t2 = t1 == both[0] ? both[1] : both[0]
                guard let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a) else { continue }
                let n1 = normal(ofTriangle: t1), n2 = normal(ofTriangle: t2)
                let l1 = sculptLength(n1), l2 = sculptLength(n2)
                guard l1 > 0, l2 > 0, sculptDot(n1, n2) / (l1 * l2) > 0.94 else { continue }
                let pa = positions[a], pb = positions[b], pc = positions[c], pd = positions[d]
                let opposite = sculptAngle(pa - pc, pb - pc) + sculptAngle(pa - pd, pb - pd)
                guard opposite > Double.pi + 0.01 else { continue }
                // On a curved surface that is not always fuller: the pair's
                // smallest corner must grow.
                let before = min(Self.smallestCorner(pa, pb, pc), Self.smallestCorner(pb, pa, pd))
                guard min(Self.smallestCorner(pa, pd, pc), Self.smallestCorner(pd, pb, pc)) > before else { continue }
                // The flipped pair must still face the same way.
                let m1 = sculptCross(pd - pa, pc - pa), m2 = sculptCross(pb - pd, pc - pd)
                guard sculptDot(m1, n1) > 0, sculptDot(m2, n1) > 0, sculptDot(m1, n2) > 0, sculptDot(m2, n2) > 0 else { continue }
                if flip(a, b) { flipped = true }
            }
            if !flipped { break }
        }
        // Ease each point toward the middle of its neighbours, along the
        // surface only, so the shape stays and the spacing evens out.
        for _ in 0..<(ease || easeAlong != nil ? 2 : 0) {
            var moves: [(Int, SIMD3<Float>)] = []
            for p in patch.sorted() where !deadPoint[p] && !pinned.contains(p) {
                let ns = neighbours(p)
                guard !ns.isEmpty else { continue }
                var mid = SIMD3<Float>.zero
                for n in ns { mid += positions[n] }
                mid /= Float(ns.count)
                let n = normal(at: p)
                var step = mid - positions[p]
                step -= n * sculptDot(step, n)
                if !ease, let along = easeAlong { step = along * sculptDot(step, along) }
                moves.append((p, positions[p] + step * 0.5))
            }
            for (p, to) in moves { positions[p] = to }
        }
        tidy(patch, detail: detail, pinned: pinned)
        touched.formUnion(patch)
        return patch.filter { !deadPoint[$0] }.sorted()
    }

    /// Joins the edge's ends: at its middle, or at the pinned end. Returns
    /// the point that stays; nil when refused or both are pinned.
    @discardableResult
    mutating func join(_ a: Int, _ b: Int, pinned: Set<Int>, longest: Float) -> Int? {
        let pa = pinned.contains(a), pb = pinned.contains(b)
        if pa && pb { return nil }
        if pa { return collapse(b, into: a, to: positions[a], longest: longest) ? a : nil }
        if pb { return collapse(a, into: b, to: positions[b], longest: longest) ? b : nil }
        return collapse(a, into: b, to: (positions[a] + positions[b]) * 0.5, longest: longest) ? b : nil
    }

    /// The last mend of a stroke. Edges under half the detail near what
    /// the stroke worked on (the tip of a pull, held still while it moved)
    /// are joined now nothing is pinned; then every thin triangle anywhere
    /// is mended (a join inside the brush moves a point on its rim, and the
    /// triangles past the rim with it), and every point with only three
    /// edges, the sharp tip of a little pyramid that makes thin triangles
    /// round it, is joined into a neighbour.
    mutating func mendTouched(detail: Float) {
        var near = touched.filter { !deadPoint[$0] }
        for _ in 0..<2 {
            var ring = near
            for p in near { ring.formUnion(neighbours(p)) }
            near = ring
        }
        let half = detail / 2
        for _ in 0..<3 {
            var joined = false
            for p in near.sorted() where !deadPoint[p] {
                for q in neighbours(p) where !deadPoint[q] && !deadPoint[p] {
                    if sculptLength(positions[q] - positions[p]) < half, join(p, q, pinned: [], longest: detail * 4 / 3) != nil {
                        joined = true
                    }
                }
            }
            if !joined { break }
        }
        for _ in 0..<8 {
            var mended = false
            for p in near.sorted() where !deadPoint[p] && around[p].count == 3 {
                let ns = neighbours(p).sorted { sculptLength(positions[$0] - positions[p]) < sculptLength(positions[$1] - positions[p]) }
                for q in ns where collapse(p, into: q, to: positions[q], longest: ceiling) {
                    mended = true
                    break
                }
            }
            var bad = Set<Int>()
            for t in triangles.indices where !deadTriangle[t] && smallestCorner(t) < 15 * Double.pi / 180 {
                let tri = triangles[t]
                bad.formUnion([Int(tri.x), Int(tri.y), Int(tri.z)])
            }
            if bad.isEmpty && !mended { break }
            near.formUnion(bad)
            // A thin triangle is worse than a long edge: the last mend may
            // join up to the ceiling.
            let reach = ceiling.isFinite ? max(detail * 2, ceiling * 1.4) : detail * 2
            if !tidy(bad, detail: detail, pinned: [], rounds: 1, longest: reach) && !mended { break }
        }
    }

    /// The wider of the two corners facing the edge a b.
    func widestOpposite(_ a: Int, _ b: Int) -> Double {
        var widest = 0.0
        for t in sharing(a, b) {
            let tri = triangles[t]
            for q in [Int(tri.x), Int(tri.y), Int(tri.z)] where q != a && q != b {
                widest = max(widest, sculptAngle(positions[a] - positions[q], positions[b] - positions[q]))
            }
        }
        return widest
    }

    func smallestCorner(_ t: Int) -> Double {
        let tri = triangles[t]
        return Self.smallestCorner(positions[Int(tri.x)], positions[Int(tri.y)], positions[Int(tri.z)])
    }

    /// The smallest corner of the triangle a b c, radians.
    static func smallestCorner(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Double {
        min(sculptAngle(b - a, c - a), sculptAngle(a - b, c - b), sculptAngle(a - c, b - c))
    }

    /// The corners of a triangle, smallest first, with the edge opposite.
    private func corners(_ t: Int) -> [(angle: Double, opposite: (Int, Int))] {
        let tri = triangles[t]
        let c = [Int(tri.x), Int(tri.y), Int(tri.z)]
        return (0..<3).map { k in
            let p = c[k], q = c[(k + 1) % 3], r = c[(k + 2) % 3]
            return (sculptAngle(positions[q] - positions[p], positions[r] - positions[p]), (q, r))
        }.sorted { $0.angle < $1.angle }
    }

    /// Mends thin triangles round the patch's points where a fine detail meets
    /// a coarser one: a needle (one edge much shorter than the others) has
    /// that edge joined away, a flat cap (one corner wide open) has the
    /// edge across that corner flipped when the pair lies flat enough.
    @discardableResult
    mutating func tidy(_ patch: Set<Int>, detail: Float, pinned: Set<Int>, rounds: Int = 4, longest: Float? = nil) -> Bool {
        var any = false
        for _ in 0..<rounds {
            var tris = Set<Int>()
            for p in patch where !deadPoint[p] {
                for t in around[p] { tris.insert(Int(t)) }
            }
            var mended = false
            for t in tris.sorted() where !deadTriangle[t] {
                let cs = corners(t)
                guard cs[0].angle < 20 * Double.pi / 180 else { continue }
                if cs[2].angle > 110 * Double.pi / 180 {
                    // A cap: flip the edge across the wide corner.
                    let (a, b) = cs[2].opposite
                    if flipBetter(a, b) {
                        mended = true
                        continue
                    }
                }
                // A needle: join its shortest edge (across the smallest corner).
                let (a, b) = cs[0].opposite
                if join(a, b, pinned: pinned, longest: longest ?? detail * 2) != nil { mended = true }
            }
            if !mended { break }
            any = true
        }
        return any
    }

    /// Flips the edge when its two triangles lie nearly flat to each other
    /// and the smallest corner of the pair grows.
    mutating func flipBetter(_ a: Int, _ b: Int) -> Bool {
        let both = sharing(a, b)
        guard both.count == 2 else { return false }
        let t1 = reading(both[0], from: a, to: b) != nil ? both[0] : both[1]
        let t2 = t1 == both[0] ? both[1] : both[0]
        guard let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a) else { return false }
        let n1 = normal(ofTriangle: t1), n2 = normal(ofTriangle: t2)
        let l1 = sculptLength(n1), l2 = sculptLength(n2)
        guard l1 > 0 || l2 > 0 else { return false }
        // Nearly flat to each other; a triangle with no area (its corners
        // on one line) lies flat to anything and is the one to flip away.
        if l1 > 1e-12 && l2 > 1e-12 {
            guard sculptDot(n1, n2) / (l1 * l2) > 0.85 else { return false }
        }
        let pa = positions[a], pb = positions[b], pc = positions[c], pd = positions[d]
        let smallest = Self.smallestCorner
        let before = min(smallest(pa, pb, pc), smallest(pb, pa, pd))
        let after = min(smallest(pa, pd, pc), smallest(pd, pb, pc))
        guard after > before + 0.01 else { return false }
        let m1 = sculptCross(pd - pa, pc - pa), m2 = sculptCross(pb - pd, pc - pd)
        guard sculptDot(m1, n1 + n2) > 0, sculptDot(m2, n1 + n2) > 0 else { return false }
        return flip(a, b)
    }
}
