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
    var touched: [Int] = []
    private var isTouched: [Bool]
    /// How long the edges round each point were when this stroke first came
    /// to it; 0 where it has not been. A brush adds triangles where it needs
    /// them and never takes away finer ones: a wide brush over fine carving
    /// would wipe it out.
    private var grain: [Float]
    private var grained: [Int] = []
    /// What has moved or been remade since a view last took it; nil when
    /// nobody is watching (an agent's stroke).
    var log: SculptChangeLog?
    /// Marks used while reading, kept so a dab makes no sets of its own.
    let scratch = SculptScratch()
    /// How masked each point is; empty with no mask. What is wholly masked
    /// never moves and its triangles are left as they are.
    private(set) var mask: [UInt8]
    /// Points under skin or horns an earlier stroke laid, in this call or
    /// one long before (`SculptMesh.grown`): skin laid after it fills in
    /// round them. Empty until there is any.
    private(set) var skinned: [UInt8] = []
    /// Whether the mask holds: not while the mask itself is painted.
    var minds = true
    /// Points that stay exactly where they are whatever is mended round them:
    /// the edge a slice left.
    var fixed: Set<Int> = []
    /// How many triangles a turned edge may not leave its ends with fewer
    /// than; a flat patch's outline can have one.
    var fewest = 3
    /// Whether finer triangles than asked for are kept (`grain`).
    var keepsFiner = true
    /// No join makes an edge longer than this, however long the edges
    /// round it already were: half again the sculpt's coarsest detail.
    var ceiling = Float.infinity
    /// Places pieces taken away left, to be used again.
    private var spare: (points: [Int], triangles: [Int]) = ([], [])

    init(_ m: SculptMesh) {
        positions = m.positions
        triangles = m.triangles
        deadTriangle = [Bool](repeating: false, count: m.triangles.count)
        deadPoint = [Bool](repeating: false, count: m.positions.count)
        isTouched = deadPoint
        mask = m.mask ?? []
        skinned = m.grown ?? []
        grain = [Float](repeating: 0, count: m.positions.count)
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
        // A mask with nothing left in it is no mask.
        let isMasked = mask.contains { $0 > 0 }
        let isGrown = skinned.contains { $0 > 0 }
        var kept: [UInt8] = [], grown: [UInt8] = []
        for i in positions.indices where !deadPoint[i] && !around[i].isEmpty {
            newID[i] = UInt32(out.positions.count)
            out.positions.append(positions[i])
            if isMasked { kept.append(mask[i]) }
            if isGrown { grown.append(skinned[i]) }
        }
        if kept.contains(where: { $0 > 0 }) { out.mask = kept }
        if grown.contains(where: { $0 > 0 }) { out.grown = grown }
        out.triangles.reserveCapacity(triangles.count)
        for (i, t) in triangles.enumerated() where !deadTriangle[i] {
            out.triangles.append(SIMD3(newID[Int(t.x)], newID[Int(t.y)], newID[Int(t.z)]))
        }
        return out
    }

    // MARK: Pieces of their own

    /// A closed piece added to the sculpt: its points and triangles.
    struct Piece {
        var points: [Int]
        var triangles: [Int]
    }

    /// Adds `m`, a closed piece touching nothing else, in the places of
    /// pieces taken away first: a horn is grown again at every move of the
    /// hand, and the sculpt must not grow with it.
    @discardableResult
    mutating func append(_ m: SculptMesh) -> Piece {
        var piece = Piece(points: [], triangles: [])
        piece.points.reserveCapacity(m.positions.count)
        for q in m.positions {
            if let p = spare.points.popLast() {
                (positions[p], deadPoint[p], grain[p]) = (q, false, 0)
                if !mask.isEmpty { mask[p] = 0 }
                if !skinned.isEmpty { skinned[p] = 0 }
                piece.points.append(p)
            } else {
                piece.points.append(positions.count)
                positions.append(q)
                deadPoint.append(false)
                around.append([])
                if !mask.isEmpty { mask.append(0) }
                if !skinned.isEmpty { skinned.append(0) }
            }
        }
        isTouched += [Bool](repeating: false, count: max(0, positions.count - isTouched.count))
        grain += [Float](repeating: 0, count: max(0, positions.count - grain.count))
        piece.triangles.reserveCapacity(m.triangles.count)
        for t in m.triangles {
            let own = SIMD3(UInt32(piece.points[Int(t.x)]), UInt32(piece.points[Int(t.y)]), UInt32(piece.points[Int(t.z)]))
            let i: Int
            if let k = spare.triangles.popLast() {
                (triangles[k], deadTriangle[k], i) = (own, false, k)
            } else {
                i = triangles.count
                triangles.append(own)
                deadTriangle.append(false)
            }
            around[Int(own.x)].append(Int32(i))
            around[Int(own.y)].append(Int32(i))
            around[Int(own.z)].append(Int32(i))
            piece.triangles.append(i)
            log?.triangle(i)
        }
        if log != nil { for p in piece.points { log?.point(p) } }
        // It is as fine as it was made on purpose: the last mend would take
        // its short edges for crowding, and joining them presses hollows in it.
        readGrain(piece.points)
        return piece
    }

    /// Takes a piece nothing else has touched away again.
    mutating func remove(_ piece: Piece) {
        for t in piece.triangles where !deadTriangle[t] {
            deadTriangle[t] = true
            log?.triangle(t)
        }
        for p in piece.points {
            deadPoint[p] = true
            around[p] = []
        }
        spare.points += piece.points.reversed()
        spare.triangles += piece.triangles.reversed()
    }

    // MARK: Opening and sewing

    /// Takes one triangle out; its corners go with it when nothing else holds
    /// them. The surface is open there until it is sewn up.
    mutating func takeOut(_ t: Int) {
        guard !deadTriangle[t] else { return }
        deadTriangle[t] = true
        log?.triangle(t)
        let tri = triangles[t]
        for q in [Int(tri.x), Int(tri.y), Int(tri.z)] {
            remove(t, from: q)
            if around[q].isEmpty { deadPoint[q] = true }
        }
    }

    /// Puts a triangle between three points that are there.
    mutating func sew(_ a: Int, _ b: Int, _ c: Int) {
        let t = triangles.count
        triangles.append(SIMD3(UInt32(a), UInt32(b), UInt32(c)))
        deadTriangle.append(false)
        for q in [a, b, c] { around[q].append(Int32(t)) }
        log?.triangle(t)
    }

    // MARK: Watching

    /// The point goes to `to`, and whoever draws it is told.
    @inline(__always)
    mutating func move(_ p: Int, to: SIMD3<Float>) {
        let g = give(p)
        if g <= 0 { return }
        place(p, at: g >= 1 ? to : positions[p] + (to - positions[p]) * g)
    }

    /// The point goes to `at`, masked or not.
    @inline(__always)
    mutating func place(_ p: Int, at: SIMD3<Float>) {
        positions[p] = at
        log?.point(p)
    }

    func isSkinned(_ p: Int) -> Bool { !skinned.isEmpty && skinned[p] > 0 }

    /// A horn, a plate or a lid, that softer skin gathers against.
    func isFirm(_ p: Int) -> Bool { !skinned.isEmpty && skinned[p] > 1 }

    /// Whether it is the foot of something later skin climbs, and does not
    /// part from by a groove.
    func isClimbed(_ p: Int) -> Bool { !skinned.isEmpty && skinned[p] == 3 }

    mutating func keepSkin(_ points: [Int], firm: Bool, climbed: Bool = false) {
        if skinned.isEmpty { skinned = [UInt8](repeating: 0, count: positions.count) }
        for p in points { skinned[p] = max(skinned[p], climbed ? 3 : firm ? 2 : 1) }
    }

    /// Skin smoothed or flattened away is gone, and can be laid again. A
    /// horn or a plate is still one, however worn.
    mutating func wearSkin(_ p: Int) { if !skinned.isEmpty, skinned[p] == 1 { skinned[p] = 0 } }

    // MARK: The mask

    /// How far a point follows what is done to it: 1 free, 0 not at all.
    @inline(__always)
    func give(_ p: Int) -> Float {
        if !fixed.isEmpty, fixed.contains(p) { return 0 }
        return mask.isEmpty || !minds ? 1 : 1 - Float(mask[p]) / 255
    }

    /// Whether the triangles round it are mended round it, never it to them.
    @inline(__always)
    func isHeld(_ p: Int) -> Bool { give(p) < 0.5 }

    /// Whether the mask covers it, so the triangles there stay as they are.
    @inline(__always)
    private func isCovered(_ p: Int) -> Bool { !mask.isEmpty && minds && mask[p] >= 128 }

    /// How masked `p` is now, 0 to 255.
    mutating func setMask(_ p: Int, _ to: UInt8) {
        if mask.isEmpty {
            guard to > 0 else { return }
            mask = [UInt8](repeating: 0, count: positions.count)
        }
        guard mask[p] != to else { return }
        mask[p] = to
        log?.point(p)
    }

    /// The points joined to any of `points`, and those themselves, in order.
    func withRing(_ points: [Int]) -> [Int] {
        var out = points
        out.reserveCapacity(points.count * 5 / 4)
        scratch.ring.start(positions.count)
        for p in points { _ = scratch.ring.mark(p) }
        for p in points {
            for t in around[p] {
                let tri = triangles[Int(t)]
                for q in [Int(tri.x), Int(tri.y), Int(tri.z)] where scratch.ring.mark(q) { out.append(q) }
            }
        }
        return out.sorted()
    }

    private mutating func touch(_ points: [Int]) {
        if isTouched.count < positions.count {
            isTouched += [Bool](repeating: false, count: positions.count - isTouched.count)
        }
        for p in points where !isTouched[p] {
            isTouched[p] = true
            touched.append(p)
        }
    }

    /// A new stroke: nothing touched yet.
    mutating func startStroke() {
        for p in touched { isTouched[p] = false }
        touched = []
        for p in grained { grain[p] = 0 }
        grained = []
    }

    /// Reads how fine the surface is at the points the stroke is new to.
    private mutating func readGrain(_ points: [Int]) {
        for p in points where grain[p] == 0 && !deadPoint[p] {
            var sum: Float = 0
            // Each neighbour stands in two of the triangles round the point.
            for t in around[p] {
                let tri = triangles[Int(t)]
                for q in [Int(tri.x), Int(tri.y), Int(tri.z)] where q != p { sum += sculptLength(positions[q] - positions[p]) }
            }
            grain[p] = max(sum / Float(max(2 * around[p].count, 1)), .leastNormalMagnitude)
            grained.append(p)
        }
    }

    /// Whether the surface at `p` was already clearly finer than `detail`.
    @inline(__always)
    private func isFiner(_ p: Int, than detail: Float) -> Bool { keepsFiner && grain[p] > 0 && grain[p] < detail * 0.75 }

    /// The length under which the edge is joined: `short`, but on a surface
    /// this fine or finer already only what the stroke itself crowded. Its
    /// triangles are never all alike, and a wide brush set down on them would
    /// begin by joining thousands that were well as they were.
    @inline(__always)
    private func joins(_ a: Int, _ b: Int, short: Float) -> Float {
        guard keepsFiner else { return short }
        let ga = grain[a] > 0 ? grain[a] : .infinity, gb = grain[b] > 0 ? grain[b] : .infinity
        return min(short, min(ga, gb) * 0.55)
    }

    // MARK: Reading

    /// The middle of the points joined to `p`, on a closed surface: each
    /// neighbour stands in two of the triangles round it.
    @inline(__always)
    func neighbourMean(_ p: Int) -> SIMD3<Float>? {
        let ts = around[p]
        guard !ts.isEmpty else { return nil }
        var sum = SIMD3<Float>.zero
        for t in ts {
            let tri = triangles[Int(t)]
            sum += positions[Int(tri.x)] + positions[Int(tri.y)] + positions[Int(tri.z)]
        }
        let n = Float(ts.count)
        return (sum - positions[p] * n) / (2 * n)
    }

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

    /// Whether it stands on a hard edge, as `SculptMesh.hardPoints` has it.
    func isHard(_ p: Int, _ normal: SIMD3<Float>) -> Bool {
        guard around[p].contains(where: { t in
            let n = self.normal(ofTriangle: Int(t))
            return sculptDot(n, normal) < sculptLength(n) * SculptHardEdge.near
        }) else { return false }
        return SculptHardEdge.sides(of: UInt32(p), around: around[p].map(Int.init), triangles: triangles, positions: positions).count > 1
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
        scratch.seen.start(positions.count)
        _ = scratch.seen.mark(seed)
        var out = [seed]
        var k = 0
        while k < out.count {
            let p = out[k]
            k += 1
            for t in around[p] {
                let tri = triangles[Int(t)]
                let a = Int(tri.x), b = Int(tri.y), c = Int(tri.z)
                if scratch.seen.mark(a), inside(positions[a]) { out.append(a) }
                if scratch.seen.mark(b), inside(positions[b]) { out.append(b) }
                if scratch.seen.mark(c), inside(positions[c]) { out.append(c) }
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
    mutating func split(_ a: Int, _ b: Int, at place: SIMD3<Float>? = nil) -> Int? {
        let both = sharing(a, b)
        guard both.count == 2 else { return nil }
        let m = positions.count
        positions.append(place ?? (positions[a] + positions[b]) * 0.5)
        if !mask.isEmpty { mask.append(UInt8((Int(mask[a]) + Int(mask[b]) + 1) / 2)) }
        if !skinned.isEmpty { skinned.append(min(skinned[a], skinned[b])) }
        deadPoint.append(false)
        around.append([])
        let ga = grain[a], gb = grain[b]
        grain.append(ga == 0 ? gb : gb == 0 ? ga : min(ga, gb))
        if grain[m] > 0 { grained.append(m) }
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
            log?.triangle(t)
            log?.triangle(added)
        }
        log?.point(m)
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
        guard around[a].count > fewest, around[b].count > fewest, !neighbours(c).contains(d) else { return false }
        triangles[t1] = SIMD3(UInt32(a), UInt32(d), UInt32(c))
        triangles[t2] = SIMD3(UInt32(d), UInt32(b), UInt32(c))
        remove(t2, from: a)
        remove(t1, from: b)
        around[c].append(Int32(t2))
        around[d].append(Int32(t1))
        log?.triangle(t1)
        log?.triangle(t2)
        return true
    }

    /// Joins `a` into `b`, which moves to `to`. Refused (false) when it
    /// would tangle the surface, fold a triangle over, leave a corner with
    /// fewer than three edges, or make an edge longer than `longest`.
    @discardableResult
    mutating func collapse(_ a: Int, into b: Int, to: SIMD3<Float>, longest: Float) -> Bool {
        // What is held neither goes nor moves.
        if isHeld(a) || (isHeld(b) && to != positions[b]) { return false }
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
        let apart = positions[a] - positions[b], share = max(0, min(1, sculptDot(to - positions[b], apart) / max(sculptDot(apart, apart), 1e-20)))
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
            log?.triangle(t)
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
            log?.triangle(Int(t))
        }
        around[a] = []
        deadPoint[a] = true
        // As masked as the surface was where it now is: the darker of the two
        // would creep outward each time the rim is remade.
        if !mask.isEmpty { mask[b] = UInt8((Float(mask[b]) + (Float(mask[a]) - Float(mask[b])) * share).rounded()) }
        place(b, at: to)
        return true
    }

    // MARK: Dynamic detail

    /// Remakes the triangles round `points` to about `detail` across:
    /// splits, joins, flips and eases (unless `ease` is false: pinch and
    /// crease gather points across their line on purpose, and ease only
    /// along it, `easeAlong`, so points do not bunch on the line). Points in `pinned` never move (the
    /// leading edge of a pull: joining or easing them would drag it back).
    /// With `keeps`, two points joined stay where the one it scores lower
    /// was, not at their middle: pinch and crease keep the points nearest
    /// their line, or every join along a crest would lower it.
    /// `curved` puts new points on the curve the surface already has and not
    /// on its flat triangles, which fine skin would show as facets.
    /// Returns the points now in that patch (new ones included, dead ones
    /// left out).
    @discardableResult
    mutating func refine(_ points: [Int], detail: Float, pinned: Set<Int> = [], ease: Bool = true, easeAlong: SIMD3<Float>? = nil, curved: Bool = false,
                         keeps: ((SIMD3<Float>) -> Float)? = nil) -> [Int] {
        let long = detail * 4 / 3, short = detail * 4 / 5
        // In order, so the work goes the same way every run; a new point's
        // number is past every other, so the list stays in order as it grows.
        var patch = points.filter { !deadPoint[$0] }
        scratch.patch.start(positions.count)
        for p in patch { _ = scratch.patch.mark(p) }
        readGrain(patch)
        // Every edge with an end in the patch, once: a closed surface walks
        // each edge once each way, so the way that climbs in number is taken.
        // Only those round `some`: after the first look, what a round changed
        // is all that can need another.
        func edges(_ some: [Int], where wanted: (Float) -> Bool) -> [(Int, Int, Float)] {
            var out: [(Int, Int, Float)] = []
            scratch.triangles.start(triangles.count)
            for p in some where !deadPoint[p] {
                for t in around[p] where scratch.triangles.mark(Int(t)) {
                    let tri = triangles[Int(t)]
                    let x = Int(tri.x), y = Int(tri.y), z = Int(tri.z)
                    for (a, b) in [(x, y), (y, z), (z, x)] where a < b && (scratch.patch.has(a) || scratch.patch.has(b)) {
                        let d = positions[b] - positions[a]
                        let l2 = sculptDot(d, d)
                        if wanted(l2) { out.append((a, b, l2)) }
                    }
                }
            }
            return out
        }
        // Split what is too long, longest first, until nothing is.
        var fresh = patch
        for _ in 0..<12 {
            let todo = edges(fresh) { $0 > long * long }.sorted { $0.2 > $1.2 }
            if todo.isEmpty { break }
            fresh = []
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) > long, !(isCovered(a) && isCovered(b)) else { continue }
                // The long edge of a flat triangle (its far corner nearly on
                // the edge) is flipped, never split: its middle would land
                // on that corner.
                if widestOpposite(a, b) > 150 * Double.pi / 180 {
                    if flipBetter(a, b) { fresh += [a, b] }
                    continue
                }
                if let m = split(a, b, at: curved ? bowed(a, b) : nil) {
                    patch.append(m)
                    fresh.append(m)
                    scratch.patch.grow(positions.count)
                    _ = scratch.patch.mark(m)
                }
            }
        }
        // Join what is too short, shortest first.
        fresh = patch
        for _ in 0..<3 {
            let todo = edges(fresh) { $0 < short * short }.sorted { $0.2 < $1.2 }
            if todo.isEmpty { break }
            fresh = []
            var joined = false
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) < joins(a, b, short: short), !sharing(a, b).isEmpty else { continue }
                if let keeps {
                    let (stays, goes) = keeps(positions[a]) <= keeps(positions[b]) ? (a, b) : (b, a)
                    if !pinned.contains(goes), collapse(goes, into: stays, to: positions[stays], longest: long) {
                        joined = true
                        fresh.append(stays)
                    }
                    continue
                }
                if let stays = join(a, b, pinned: pinned, longest: long) {
                    joined = true
                    fresh.append(stays)
                }
            }
            if !joined { break }
        }
        // Flip any edge whose two triangles are nearly flat to each other
        // and would be fuller turned the other way (the opposite corners'
        // angles add to more than a half turn).
        fresh = patch
        for _ in 0..<3 {
            var flipped = false
            let todo = edges(fresh) { _ in true }
            fresh = []
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                if isCovered(a) && isCovered(b) { continue }
                guard let both = pair(a, b) else { continue }
                let t1 = both.0, t2 = both.1
                guard let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a) else { continue }
                let n1 = normal(ofTriangle: t1), n2 = normal(ofTriangle: t2)
                let l1 = sculptLength(n1), l2 = sculptLength(n2)
                guard l1 > 0, l2 > 0, sculptDot(n1, n2) / (l1 * l2) > 0.94 else { continue }
                let pa = positions[a], pb = positions[b], pc = positions[c], pd = positions[d]
                // The two corners' cotangents add to less than nothing just
                // when the angles add to more than a half turn.
                guard sculptDot(pa - pc, pb - pc) / l1 + sculptDot(pa - pd, pb - pd) / l2 < -0.01 else { continue }
                // On a curved surface that is not always fuller: the pair's
                // smallest corner must grow.
                let before = min(Self.smallestCorner(pa, pb, pc), Self.smallestCorner(pb, pa, pd))
                guard min(Self.smallestCorner(pa, pd, pc), Self.smallestCorner(pd, pb, pc)) > before else { continue }
                // The flipped pair must still face the same way.
                let m1 = sculptCross(pd - pa, pc - pa), m2 = sculptCross(pb - pd, pc - pd)
                guard sculptDot(m1, n1) > 0, sculptDot(m2, n1) > 0, sculptDot(m1, n2) > 0, sculptDot(m2, n2) > 0 else { continue }
                if flip(a, b) {
                    flipped = true
                    fresh += [a, b, c, d]
                }
            }
            if !flipped { break }
        }
        // Ease each point toward the middle of its neighbours, along the
        // surface only, so the shape stays and the spacing evens out.
        for _ in 0..<(ease || easeAlong != nil ? 2 : 0) {
            var moves: [(Int, SIMD3<Float>)] = []
            for p in patch where !deadPoint[p] && !pinned.contains(p) && !isFiner(p, than: detail) && !isHeld(p) {
                guard let mid = neighbourMean(p) else { continue }
                let n = normal(at: p)
                var step = mid - positions[p]
                step -= n * sculptDot(step, n)
                if !ease, let along = easeAlong { step = along * sculptDot(step, along) }
                moves.append((p, positions[p] + step * 0.5))
            }
            for (p, to) in moves { move(p, to: to) }
        }
        tidy(patch, detail: detail, pinned: pinned)
        touch(patch)
        return patch.filter { !deadPoint[$0] }
    }

    /// Where the middle of an edge lies on the curve its ends lie on: half
    /// way between where each end's own flat would have it. A sharp fold
    /// between them is a fold and stays one.
    private func bowed(_ a: Int, _ b: Int) -> SIMD3<Float> {
        let pa = positions[a], pb = positions[b], middle = (pa + pb) * 0.5, na = normal(at: a), nb = normal(at: b)
        guard sculptDot(na, nb) > 0.6 else { return middle }
        let off = (na * sculptDot(pa - middle, na) + nb * sculptDot(pb - middle, nb)) * 0.25
        let l = sculptLength(off), most = sculptLength(pb - pa) * 0.12
        return middle + (l > most ? off * (most / l) : off)
    }

    /// Joins the edge's ends: at its middle, or at the pinned end. Returns
    /// the point that stays; nil when refused or both are pinned.
    @discardableResult
    mutating func join(_ a: Int, _ b: Int, pinned: Set<Int>, longest: Float) -> Int? {
        let pa = pinned.contains(a) || isHeld(a), pb = pinned.contains(b) || isHeld(b)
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
    /// `everywhere` is false for a live stroke on an open sculpt, where only
    /// what the stroke came near is read: a big sculpt is not read whole
    /// each time the button comes up.
    mutating func mendTouched(detail: Float, everywhere: Bool = true) {
        var near = Set(withRing(withRing(touched.filter { !deadPoint[$0] })))
        let half = detail / 2
        for _ in 0..<3 {
            var joined = false
            for p in near.sorted() where !deadPoint[p] {
                for q in neighbours(p) where !deadPoint[q] && !deadPoint[p] {
                    if sculptLength(positions[q] - positions[p]) < joins(p, q, short: half), join(p, q, pinned: [], longest: detail * 4 / 3) != nil {
                        joined = true
                    }
                }
            }
            if !joined { break }
        }
        for round in 0..<40 {
            var mended = false
            for p in near.sorted() where !deadPoint[p] && around[p].count == 3 {
                let ns = neighbours(p).sorted { sculptLength(positions[$0] - positions[p]) < sculptLength(positions[$1] - positions[p]) }
                for q in ns where collapse(p, into: q, to: positions[q], longest: ceiling) {
                    mended = true
                    break
                }
            }
            var bad = Set<Int>()
            func look(_ t: Int) {
                guard !deadTriangle[t], isThin(t, 15) else { return }
                let tri = triangles[t]
                bad.formUnion([Int(tri.x), Int(tri.y), Int(tri.z)])
            }
            if everywhere {
                for t in triangles.indices { look(t) }
            } else {
                for p in near where !deadPoint[p] { for t in around[p] { look(Int(t)) } }
            }
            if bad.isEmpty && !mended { break }
            near.formUnion(bad)
            // A thin triangle is worse than a long edge: the last mend may
            // join up to the ceiling.
            let reach = ceiling.isFinite ? max(detail * 2, ceiling * 1.4) : detail * 2
            let tidied = tidy(bad.sorted(), detail: detail, pinned: [], rounds: 1, longest: reach)
            // On the wall of a deep groove every flip and join can be
            // refused, each folding the surface over. Those few corners give
            // way toward their neighbours until one is allowed.
            if (!tidied && !mended) || round >= 2 {
                // Joining at either end can be allowed where the middle is not.
                for p in bad.sorted() where !deadPoint[p] {
                    for t in around[p] where !deadTriangle[Int(t)] && isThin(Int(t), 15) {
                        let c = corners(Int(t))
                        let edges = [c[0].opposite, c[1].opposite]
                        if edges.contains(where: { a, b in
                            collapse(a, into: b, to: positions[b], longest: reach) || collapse(b, into: a, to: positions[a], longest: reach)
                        }) { break }
                    }
                }
                for p in bad.sorted() where !deadPoint[p] {
                    let ns = neighbours(p)
                    let middle = ns.reduce(SIMD3<Float>.zero) { $0 + positions[$1] } / Float(max(ns.count, 1))
                    move(p, to: positions[p] + (middle - positions[p]) * 0.4)
                }
            }
        }
    }

    /// A flat patch (every z alike, facing up) turned edge by edge until no
    /// triangle's circle holds the point across from it: the fullest
    /// triangles its points allow (Lawson's flips). `placing` are points
    /// still to go in, each in the triangle it lies in.
    mutating func fullest(placing: [SIMD3<Float>] = []) {
        func turn(_ u: SIMD3<Float>, _ v: SIMD3<Float>, _ w: SIMD3<Float>) -> Double {
            (Double(v.x) - Double(u.x)) * (Double(w.y) - Double(u.y)) - (Double(v.y) - Double(u.y)) * (Double(w.x) - Double(u.x))
        }
        func dot(_ u: SIMD3<Float>, _ v: SIMD3<Float>, _ w: SIMD3<Float>) -> Double {
            (Double(v.x) - Double(u.x)) * (Double(w.x) - Double(u.x)) + (Double(v.y) - Double(u.y)) * (Double(w.y) - Double(u.y))
        }
        // The points waiting in each triangle.
        var waiting: [[Int32]] = []
        func holds(_ t: Int, _ q: SIMD3<Float>) -> Bool {
            let tri = triangles[t]
            let a = positions[Int(tri.x)], b = positions[Int(tri.y)], c = positions[Int(tri.z)]
            return turn(a, b, q) >= 0 && turn(b, c, q) >= 0 && turn(c, a, q) >= 0
        }
        // Every edge once, then those round each edge turned.
        var todo: [(Int, Int)] = []
        func turnAll() {
            // Each turn makes the whole fuller, so it ends; the count is for
            // the rounding that could have two take turns.
            var left = todo.count * 40 + 1_000
            while let (a, b) = todo.popLast(), left > 0 {
                left -= 1
                guard let (t1, t2) = pair(a, b), let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a) else { continue }
                let pa = positions[a], pb = positions[b], pc = positions[c], pd = positions[d]
                // Both new triangles must face up.
                let all = abs(turn(pa, pb, pc)) + abs(turn(pb, pa, pd))
                guard turn(pa, pd, pc) > all * 1e-6, turn(pd, pb, pc) > all * 1e-6 else { continue }
                // The angles facing the edge add to more than a half turn.
                let c1 = dot(pc, pa, pb), s1 = turn(pc, pa, pb), c2 = dot(pd, pb, pa), s2 = turn(pd, pb, pa)
                guard s1 * c2 + c1 * s2 < -1e-9 * all * all, flip(a, b) else { continue }
                if !waiting.isEmpty, !waiting[t1].isEmpty || !waiting[t2].isEmpty {
                    let both = waiting[t1] + waiting[t2]
                    waiting[t1] = []
                    waiting[t2] = []
                    for q in both { waiting[holds(t1, placing[Int(q)]) ? t1 : t2].append(q) }
                }
                todo += [(a, c), (c, b), (b, d), (d, a)]
            }
            todo = []
        }
        for (t, tri) in triangles.enumerated() where !deadTriangle[t] {
            for (a, b) in [(Int(tri.x), Int(tri.y)), (Int(tri.y), Int(tri.z)), (Int(tri.z), Int(tri.x))] where a < b { todo.append((a, b)) }
        }
        turnAll()
        guard !placing.isEmpty else { return }

        // Rows of the points by height, so each triangle reads only its own.
        let order = placing.indices.sorted { placing[$0].y < placing[$1].y }
        var isTaken = [Bool](repeating: false, count: placing.count)
        waiting = [[Int32]](repeating: [], count: triangles.count)
        for (t, tri) in triangles.enumerated() where !deadTriangle[t] {
            let ys = [positions[Int(tri.x)].y, positions[Int(tri.y)].y, positions[Int(tri.z)].y]
            let xs = [positions[Int(tri.x)].x, positions[Int(tri.y)].x, positions[Int(tri.z)].x]
            let low = min(ys[0], ys[1], ys[2]), high = max(ys[0], ys[1], ys[2])
            let left = min(xs[0], xs[1], xs[2]), right = max(xs[0], xs[1], xs[2])
            var from = 0, to = order.count
            while from < to {
                let mid = (from + to) / 2
                if placing[order[mid]].y < low { from = mid + 1 } else { to = mid }
            }
            while from < order.count, placing[order[from]].y <= high {
                let q = order[from]
                from += 1
                guard !isTaken[q], placing[q].x >= left, placing[q].x <= right, holds(t, placing[q]) else { continue }
                isTaken[q] = true
                waiting[t].append(Int32(q))
            }
        }
        // The one nearest a triangle's middle goes in first, so the rest
        // are shared out evenly.
        var open = waiting.indices.filter { !waiting[$0].isEmpty }
        while let t = open.popLast() {
            guard !waiting[t].isEmpty else { continue }
            let tri = triangles[t]
            let a = Int(tri.x), b = Int(tri.y), c = Int(tri.z)
            let middle = (positions[a] + positions[b] + positions[c]) / 3
            var best = 0, least = Float.infinity
            for (k, q) in waiting[t].enumerated() {
                let d = placing[Int(q)] - middle, l = sculptDot(d, d)
                if l < least { (best, least) = (k, l) }
            }
            let q = Int(waiting[t].remove(at: best)), rest = waiting[t]
            waiting[t] = []
            let made = poke(t, at: placing[q])
            waiting += [[], []]
            for r in rest {
                let home = made.first { holds($0, placing[Int(r)]) } ?? t
                waiting[home].append(r)
            }
            todo = [(a, b), (b, c), (c, a)]
            let before = made + [a, b, c].flatMap { p in around[p].map(Int.init) }
            turnAll()
            for m in Set(before + around[positions.count - 1].map(Int.init)).sorted() where !waiting[m].isEmpty { open.append(m) }
        }
    }

    /// A point put inside a triangle, joined to its three corners. Returns
    /// the three triangles there now.
    private mutating func poke(_ t: Int, at place: SIMD3<Float>) -> [Int] {
        let tri = triangles[t], m = positions.count, t2 = triangles.count, t3 = t2 + 1
        positions.append(place)
        if !mask.isEmpty { mask.append(0) }
        if !skinned.isEmpty { skinned.append(0) }
        deadPoint.append(false)
        grain.append(0)
        triangles[t] = SIMD3(tri.x, tri.y, UInt32(m))
        triangles.append(SIMD3(tri.y, tri.z, UInt32(m)))
        triangles.append(SIMD3(tri.z, tri.x, UInt32(m)))
        deadTriangle += [false, false]
        around.append([Int32(t), Int32(t2), Int32(t3)])
        remove(t, from: Int(tri.z))
        around[Int(tri.x)].append(Int32(t3))
        around[Int(tri.y)].append(Int32(t2))
        around[Int(tri.z)] += [Int32(t2), Int32(t3)]
        return [t, t2, t3]
    }

    /// `mendTouched` round `points` only.
    mutating func mendRound(_ points: [Int], detail: Float) {
        touch(points)
        mendTouched(detail: detail, everywhere: false)
    }

    /// Evens the lumps a pull leaves in the surface it made. The points past
    /// `count` are the ones this stroke added; each split puts one on a
    /// straight edge and each join on a middle, a little under the curve they
    /// stand for, which shows as facets. They and the points joined to them
    /// (and the pull's `tip`) are eased in, then out by as much (Taubin's
    /// way), so the lumps go and the shape neither thins nor shrinks.
    mutating func settle(newerThan count: Int, tip: [Int] = [], rounds: Int = 10) {
        let made = Array(Set(touched.filter { $0 >= count } + tip)).filter { !deadPoint[$0] }
        guard !made.isEmpty else { return }
        let patch = withRing(withRing(made))
        for k in 0..<(rounds * 2) {
            let by: Float = k % 2 == 0 ? 0.5 : -0.52
            let moves = patch.compactMap { p in neighbourMean(p).map { (p, positions[p] + ($0 - positions[p]) * by) } }
            for (p, to) in moves { move(p, to: to) }
        }
        touch(patch)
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

    /// Whether a corner of the triangle is under `degrees` (up to 60), read
    /// from its cosines alone: every dab asks this of every triangle under it.
    @inline(__always)
    func isThin(_ t: Int, _ degrees: Double) -> Bool {
        let tri = triangles[t]
        let a = positions[Int(tri.x)], b = positions[Int(tri.y)], c = positions[Int(tri.z)]
        let ab = b - a, bc = c - b, ca = a - c
        let x = sculptDot(ab, ab), y = sculptDot(bc, bc), z = sculptDot(ca, ca)
        let k = Float(cos(degrees * .pi / 180))
        let k2 = k * k
        func thin(_ dot: Float, _ la: Float, _ lb: Float) -> Bool { dot > 0 && dot * dot > k2 * la * lb }
        guard x > 0, y > 0, z > 0 else { return true }
        return thin(-sculptDot(ab, ca), x, z) || thin(-sculptDot(bc, ab), y, x) || thin(-sculptDot(ca, bc), z, y)
    }

    /// The edge's two triangles: the one that walks a to b, then the other.
    @inline(__always)
    func pair(_ a: Int, _ b: Int) -> (Int, Int)? {
        var one: Int?, two: Int?
        for t in around[a] {
            let tri = triangles[Int(t)]
            let x = Int(tri.x), y = Int(tri.y), z = Int(tri.z)
            guard x == b || y == b || z == b else { continue }
            if (x == a && y == b) || (y == a && z == b) || (z == a && x == b) {
                if one != nil { return nil }
                one = Int(t)
            } else {
                if two != nil { return nil }
                two = Int(t)
            }
        }
        guard let one, let two else { return nil }
        return (one, two)
    }

    /// Whether every edge round what the stroke touched still has a triangle
    /// each side: a stroke that tore the surface is found without reading
    /// the whole sculpt.
    var isSoundWhereTouched: Bool {
        for p in touched where !deadPoint[p] {
            for t in around[p] {
                let tri = triangles[Int(t)]
                if deadTriangle[Int(t)] { return false }
                let a = Int(tri.x), b = Int(tri.y), c = Int(tri.z)
                guard a != b, b != c, c != a, pair(a, b) != nil, pair(b, c) != nil, pair(c, a) != nil else { return false }
            }
        }
        return true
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
    mutating func tidy(_ patch: [Int], detail: Float, pinned: Set<Int>, rounds: Int = 4, longest: Float? = nil) -> Bool {
        var any = false
        for _ in 0..<rounds {
            var tris: [Int] = []
            scratch.triangles.start(triangles.count)
            for p in patch where !deadPoint[p] {
                for t in around[p] where scratch.triangles.mark(Int(t)) && isThin(Int(t), 20) { tris.append(Int(t)) }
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

// MARK: - Marks and changes

/// A mark on each number, cleared at once: a dab asks "seen this one?" tens
/// of thousands of times.
struct SculptMarks {
    private var at: [UInt32] = []
    private var now: UInt32 = 0

    /// Clears every mark, with room for `count` numbers.
    mutating func start(_ count: Int) {
        now &+= 1
        if now == 0 {
            at = [UInt32](repeating: 0, count: max(count, at.count))
            now = 1
        }
        grow(count)
    }

    mutating func grow(_ count: Int) {
        if at.count < count { at += [UInt32](repeating: 0, count: max(count, at.count * 5 / 4) - at.count) }
    }

    /// Marks `i`; true when it was not marked yet.
    @inline(__always)
    mutating func mark(_ i: Int) -> Bool {
        if at[i] == now { return false }
        at[i] = now
        return true
    }

    @inline(__always)
    func has(_ i: Int) -> Bool { i < at.count && at[i] == now }
}

/// The marks an edit mesh reads with. A class so that reading (which changes
/// nothing of the mesh) can use them; each open mesh has its own, used by
/// whoever is working on that mesh and nobody else.
final class SculptScratch {
    var seen = SculptMarks()
    var ring = SculptMarks()
    var patch = SculptMarks()
    var triangles = SculptMarks()
}

/// The points that moved and the triangles that were remade, each once.
struct SculptChangeLog {
    private(set) var points: [Int] = [], triangles: [Int] = []
    private var pointMarks = SculptMarks(), triangleMarks = SculptMarks()

    init() { clear() }

    @inline(__always)
    mutating func point(_ p: Int) {
        pointMarks.grow(p + 1)
        if pointMarks.mark(p) { points.append(p) }
    }

    @inline(__always)
    mutating func triangle(_ t: Int) {
        triangleMarks.grow(t + 1)
        if triangleMarks.mark(t) { triangles.append(t) }
    }

    mutating func clear() {
        points.removeAll(keepingCapacity: true)
        triangles.removeAll(keepingCapacity: true)
        pointMarks.start(0)
        triangleMarks.start(0)
    }
}
