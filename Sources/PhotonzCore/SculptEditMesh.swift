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
    var around: SculptFans
    /// Every point a refine has worked on this stroke, for the last mend.
    var touched: [Int] = []
    private var isTouched: [Bool]
    /// How long the edges round each point were when this stroke first came
    /// to it; 0 where it has not been. A brush adds triangles where it needs
    /// them and never takes away finer ones: a wide brush over fine carving
    /// would wipe it out.
    private(set) var grain: [Float]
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
    /// The region each point is in; empty with none. `hides` says which are
    /// out of sight, by number, and is empty when none is: no brush moves
    /// what is hidden, the mask's and the regions' own included.
    private(set) var region: [UInt8]
    private let hides: [Bool]
    private let hidden: [UInt8]?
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
        region = m.region ?? []
        hidden = m.region == nil ? nil : m.hidden
        var hides: [Bool] = []
        if let gone = hidden, !gone.isEmpty {
            hides = [Bool](repeating: false, count: 256)
            for r in gone { hides[Int(r)] = true }
        }
        self.hides = hides
        grain = [Float](repeating: 0, count: m.positions.count)
        around = SculptFans(points: m.positions.count, triangles: m.triangles)
    }

    /// The live points and triangles, renumbered.
    var mesh: SculptMesh {
        // Numbered first, then every core packs its own stretch: the hand
        // waits for this at the end of a stroke.
        var newID = [UInt32](repeating: .max, count: positions.count)
        var points: UInt32 = 0
        for i in positions.indices where !deadPoint[i] && around.count(i) > 0 {
            newID[i] = points
            points += 1
        }
        // A mask with nothing left in it is no mask.
        let isMasked = mask.contains { $0 > 0 }
        let isGrown = skinned.contains { $0 > 0 }
        var out = SculptMesh()
        out.positions = Self.packed(positions, newID, Int(points))
        if isMasked {
            let kept = Self.packed(mask, newID, Int(points))
            if kept.contains(where: { $0 > 0 }) { out.mask = kept }
        }
        if isGrown {
            let grown = Self.packed(skinned, newID, Int(points))
            if grown.contains(where: { $0 > 0 }) { out.grown = grown }
        }
        if region.contains(where: { $0 > 0 }) {
            let parts = Self.packed(region, newID, Int(points))
            if parts.contains(where: { $0 > 0 }) { (out.region, out.hidden) = (parts, hidden) }
        }
        out.triangles = triangles.withUnsafeBufferPointer { triangles in
            deadTriangle.withUnsafeBufferPointer { dead in
                newID.withUnsafeBufferPointer { newID in
                    sculptGather(triangles.count, least: 65_536) { part, own in
                        own.reserveCapacity(part.count)
                        for i in part where !dead[i] {
                            let t = triangles[i]
                            own.append(SIMD3(newID[Int(t.x)], newID[Int(t.y)], newID[Int(t.z)]))
                        }
                    }
                }
            }
        }
        return out
    }

    /// The values of the points that are kept, each at its new number.
    private static func packed<T>(_ all: [T], _ newID: [UInt32], _ count: Int) -> [T] {
        [T](unsafeUninitializedCapacity: count) { out, made in
            let to = out
            all.withUnsafeBufferPointer { all in
                newID.withUnsafeBufferPointer { newID in
                    sculptSpread(all.count, least: 65_536) { part in
                        for i in part where newID[i] != .max { to.initializeElement(at: Int(newID[i]), to: all[i]) }
                    }
                }
            }
            made = count
        }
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
                if !region.isEmpty { region[p] = 0 }
                piece.points.append(p)
            } else {
                piece.points.append(positions.count)
                positions.append(q)
                deadPoint.append(false)
                around.add()
                if !mask.isEmpty { mask.append(0) }
                if !skinned.isEmpty { skinned.append(0) }
                if !region.isEmpty { region.append(0) }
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
            around.append(Int32(i), to: Int(own.x))
            around.append(Int32(i), to: Int(own.y))
            around.append(Int32(i), to: Int(own.z))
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
            around.clear(p)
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
            if around.count(q) == 0 { deadPoint[q] = true }
        }
    }

    /// Puts a triangle between three points that are there.
    mutating func sew(_ a: Int, _ b: Int, _ c: Int) {
        let t = triangles.count
        triangles.append(SIMD3(UInt32(a), UInt32(b), UInt32(c)))
        deadTriangle.append(false)
        around.append(Int32(t), to: a)
        around.append(Int32(t), to: b)
        around.append(Int32(t), to: c)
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
        if !hides.isEmpty, isHidden(p) { return 0 }
        return mask.isEmpty || !minds ? 1 : 1 - Float(mask[p]) / 255
    }

    /// Whether the triangles round it are mended round it, never it to them.
    @inline(__always)
    func isHeld(_ p: Int) -> Bool { give(p) < 0.5 }

    /// Whether the mask covers it, so the triangles there stay as they are.
    @inline(__always)
    private func isCovered(_ p: Int) -> Bool { (!mask.isEmpty && minds && mask[p] >= 128) || isHidden(p) }

    // MARK: Regions

    /// Whether it is in a region that is out of sight.
    @inline(__always)
    func isHidden(_ p: Int) -> Bool { !hides.isEmpty && !region.isEmpty && hides[Int(region[p])] }

    /// Whether anything is.
    var hidesSome: Bool { !hides.isEmpty && !region.isEmpty }

    /// Whether every corner of triangle `t` is: it is not drawn, and a ray
    /// goes through it.
    func isOut(_ t: Int) -> Bool {
        let tri = triangles[t]
        return isHidden(Int(tri.x)) && isHidden(Int(tri.y)) && isHidden(Int(tri.z))
    }

    /// Each triangle, whether a ray goes through it: gone, or hidden.
    var unseen: [Bool] {
        guard hidesSome else { return deadTriangle }
        return triangles.indices.map { deadTriangle[$0] || isOut($0) }
    }

    /// The number a new region takes; nil when all are used.
    var nextRegion: Int? {
        var used = [Bool](repeating: false, count: 256)
        for (p, r) in region.enumerated() where !deadPoint[p] { used[Int(r)] = true }
        return (1..<256).first { !used[$0] }
    }

    mutating func setRegion(_ p: Int, _ to: UInt8) {
        if region.isEmpty {
            guard to > 0 else { return }
            region = [UInt8](repeating: 0, count: positions.count)
        }
        guard region[p] != to else { return }
        region[p] = to
        log?.point(p)
    }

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
        let ring = scratch.ring
        ring.start(positions.count)
        for p in points { _ = ring.mark(p) }
        reading { r in
            for p in points {
                for k in r.range(p) {
                    let tri = r.corners(k)
                    if ring.mark(Int(tri.x)) { out.append(Int(tri.x)) }
                    if ring.mark(Int(tri.y)) { out.append(Int(tri.y)) }
                    if ring.mark(Int(tri.z)) { out.append(Int(tri.z)) }
                }
            }
        }
        return sculptSorted(out)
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

    /// What the stroke has worked on that is still there.
    var touchedAlive: [Int] { touched.filter { !deadPoint[$0] } }

    /// A new stroke: nothing touched yet.
    mutating func startStroke() {
        for p in touched { isTouched[p] = false }
        touched = []
        forgetGrain()
    }

    /// How fine the surface is will be read again: it has been remade.
    mutating func forgetGrain() {
        for p in grained { grain[p] = 0 }
        grained = []
    }

    /// Reads how fine the surface is at the points the stroke is new to.
    private mutating func readGrain(_ points: [Int]) {
        let new = points.filter { grain[$0] == 0 && !deadPoint[$0] }
        guard !new.isEmpty else { return }
        let long = reading { r in
            sculptMap(new.count) { i -> Float in
                let p = new[i], at = r.positions[p]
                var sum: Float = 0
                // Each neighbour stands in two of the triangles round the point.
                for k in r.range(p) {
                    let tri = r.corners(k)
                    if Int(tri.x) != p { sum += sculptLength(r.positions[Int(tri.x)] - at) }
                    if Int(tri.y) != p { sum += sculptLength(r.positions[Int(tri.y)] - at) }
                    if Int(tri.z) != p { sum += sculptLength(r.positions[Int(tri.z)] - at) }
                }
                return max(sum / Float(max(2 * r.range(p).count, 1)), .leastNormalMagnitude)
            }
        }
        for (i, p) in new.enumerated() { grain[p] = long[i] }
        grained += new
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
        keepsFiner ? Self.joins(grain[a], grain[b], short: short) : short
    }

    @inline(__always)
    private static func joins(_ a: Float, _ b: Float, short: Float) -> Float {
        min(short, min(a > 0 ? a : .infinity, b > 0 ? b : .infinity) * 0.55)
    }

    // MARK: Reading

    /// The middle of the points joined to `p`, on a closed surface: each
    /// neighbour stands in two of the triangles round it.
    @inline(__always)
    func neighbourMean(_ p: Int) -> SIMD3<Float>? {
        let all = around.range(p)
        guard !all.isEmpty else { return nil }
        var sum = SIMD3<Float>.zero
        for k in all {
            let tri = triangles[Int(around.list[k])]
            sum += positions[Int(tri.x)] + positions[Int(tri.y)] + positions[Int(tri.z)]
        }
        let n = Float(all.count)
        return (sum - positions[p] * n) / (2 * n)
    }

    /// The points joined to `p` by an edge.
    func neighbours(_ p: Int) -> [Int] {
        var out: [Int] = []
        out.reserveCapacity(around.count(p) + 1)
        for k in around.range(p) {
            let tri = triangles[Int(around.list[k])]
            for c in 0..<3 {
                let q = Int(tri[c])
                if q != p, !out.contains(q) { out.append(q) }
            }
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
        for k in around.range(p) { n += normal(ofTriangle: Int(around.list[k])) }
        let l = sculptLength(n)
        return l > 0 ? n / l : SIMD3(0, 1, 0)
    }

    /// The point nearest `q`, every point read.
    func nearest(to q: SIMD3<Float>) -> Int? {
        let found = reading { r in
            deadPoint.withUnsafeBufferPointer { dead in
                sculptGather(r.positions.count, least: 65_536) { part, own in
                    var best = -1, bestD = Float.infinity
                    for i in part where !dead[i] {
                        let v = r.positions[i] - q, d = sculptDot(v, v)
                        if d < bestD, r.slots[i].count > 0 { (best, bestD) = (i, d) }
                    }
                    if best >= 0 { own.append((best, bestD)) }
                }
            }
        }
        return found.min { $0.1 < $1.1 }?.0
    }

    /// The point nearest `q` found by walking edges from `start`: quick
    /// when `q` is near where the last dab was.
    func walk(from start: Int, toward q: SIMD3<Float>) -> Int {
        var at = start
        var d = sculptDot(positions[at] - q, positions[at] - q)
        for _ in 0..<10_000 {
            var moved = false
            for k in around.range(at) {
                let tri = triangles[Int(around.list[k])]
                for c in 0..<3 {
                    let n = Int(tri[c]), dn = sculptDot(positions[n] - q, positions[n] - q)
                    if dn < d {
                        d = dn
                        at = n
                        moved = true
                    }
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
    @inline(__always)
    func within(from seed: Int, _ inside: (SIMD3<Float>) -> Bool) -> [Int] {
        let seen = scratch.seen
        seen.start(positions.count)
        _ = seen.mark(seed)
        var out = [seed]
        reading { r in
            var next = 0
            while next < out.count {
                let p = out[next]
                next += 1
                for k in r.range(p) {
                    let tri = r.corners(k)
                    let a = Int(tri.x), b = Int(tri.y), c = Int(tri.z)
                    if seen.mark(a), inside(r.positions[a]) { out.append(a) }
                    if seen.mark(b), inside(r.positions[b]) { out.append(b) }
                    if seen.mark(c), inside(r.positions[c]) { out.append(c) }
                }
            }
        }
        return out
    }

    // MARK: Changing

    /// The triangles that have both `a` and `b`.
    func sharing(_ a: Int, _ b: Int) -> [Int] {
        var out: [Int] = []
        for k in around.range(a) {
            let t = Int(around.list[k])
            if holds(t, b) { out.append(t) }
        }
        return out
    }

    /// Whether `p` is a corner of the triangle.
    @inline(__always)
    private func holds(_ t: Int, _ p: Int) -> Bool {
        let tri = triangles[t], u = UInt32(truncatingIfNeeded: p)
        return tri.x == u || tri.y == u || tri.z == u
    }

    /// The two triangles that have both ends, in the order they stand round
    /// `a`; nil when there are not exactly two.
    @inline(__always)
    private func both(_ a: Int, _ b: Int) -> (Int, Int)? {
        var one = -1, two = -1
        for k in around.range(a) {
            let t = Int(around.list[k])
            guard holds(t, b) else { continue }
            if one < 0 { one = t } else if two < 0 { two = t } else { return nil }
        }
        return two >= 0 ? (one, two) : nil
    }

    /// Whether an edge joins the two.
    @inline(__always)
    private func isJoined(_ a: Int, _ b: Int) -> Bool {
        guard a != b else { return false }
        for k in around.range(a) where holds(Int(around.list[k]), b) { return true }
        return false
    }

    /// The triangle's corners turned so they read `(a, b, other)`, or nil
    /// when it does not walk from `a` to `b`.
    @inline(__always)
    func reading(_ t: Int, from a: Int, to b: Int) -> Int? {
        let tri = triangles[t], ua = UInt32(truncatingIfNeeded: a), ub = UInt32(truncatingIfNeeded: b)
        if tri.x == ua && tri.y == ub { return Int(tri.z) }
        if tri.y == ua && tri.z == ub { return Int(tri.x) }
        if tri.z == ua && tri.x == ub { return Int(tri.y) }
        return nil
    }

    /// The corner of the triangle that is neither.
    @inline(__always)
    private func across(_ t: Int, _ a: Int, _ b: Int) -> Int {
        let tri = triangles[t], x = Int(tri.x), y = Int(tri.y)
        return x != a && x != b ? x : y != a && y != b ? y : Int(tri.z)
    }

    @inline(__always)
    private mutating func remove(_ t: Int, from p: Int) { around.remove(Int32(t), from: p) }

    /// Splits the edge at its middle; returns the new point. Nil when the
    /// edge is not between exactly two triangles.
    @discardableResult
    mutating func split(_ a: Int, _ b: Int, at place: SIMD3<Float>? = nil) -> Int? {
        guard let both = both(a, b) else { return nil }
        let m = positions.count
        positions.append(place ?? (positions[a] + positions[b]) * 0.5)
        if !mask.isEmpty { mask.append(UInt8((Int(mask[a]) + Int(mask[b]) + 1) / 2)) }
        if !skinned.isEmpty { skinned.append(min(skinned[a], skinned[b])) }
        if !region.isEmpty { region.append(region[a]) }
        deadPoint.append(false)
        around.add()
        let ga = grain[a], gb = grain[b]
        grain.append(ga == 0 ? gb : gb == 0 ? ga : min(ga, gb))
        if grain[m] > 0 { grained.append(m) }
        for t in [both.0, both.1] {
            // Read the triangle as u -> v -> w with {u, v} = {a, b}.
            let (u, v): (Int, Int) = reading(t, from: a, to: b) != nil ? (a, b) : (b, a)
            guard let w = reading(t, from: u, to: v) else { return nil }
            triangles[t] = SIMD3(UInt32(u), UInt32(m), UInt32(w))
            let added = triangles.count
            triangles.append(SIMD3(UInt32(m), UInt32(v), UInt32(w)))
            deadTriangle.append(false)
            remove(t, from: v)
            around.append(Int32(added), to: v)
            around.append(Int32(added), to: w)
            around.append(Int32(t), to: m)
            around.append(Int32(added), to: m)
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
        guard let both = both(a, b) else { return false }
        let t1: Int, t2: Int
        if reading(both.0, from: a, to: b) != nil { (t1, t2) = both } else { (t2, t1) = both }
        guard let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a), c != d else { return false }
        guard around.count(a) > fewest, around.count(b) > fewest, !isJoined(c, d) else { return false }
        triangles[t1] = SIMD3(UInt32(a), UInt32(d), UInt32(c))
        triangles[t2] = SIMD3(UInt32(d), UInt32(b), UInt32(c))
        remove(t2, from: a)
        remove(t1, from: b)
        around.append(Int32(t2), to: c)
        around.append(Int32(t1), to: d)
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
        guard let both = both(a, b) else { return false }
        let one = across(both.0, a, b), two = across(both.1, a, b)
        // The two ends share exactly the two opposite corners: otherwise
        // joining them pinches the surface.
        let near = scratch.near
        near.start(positions.count)
        for k in around.range(a) {
            let tri = triangles[Int(around.list[k])]
            for c in 0..<3 where Int(tri[c]) != a { _ = near.mark(Int(tri[c])) }
        }
        var sharesOne = false, sharesTwo = false
        for k in around.range(b) {
            let tri = triangles[Int(around.list[k])]
            for c in 0..<3 {
                let q = Int(tri[c])
                guard q != b, near.has(q) else { continue }
                if q == one { sharesOne = true }
                if q == two { sharesTwo = true }
                if q != one && q != two { return false }
            }
        }
        guard sharesOne, sharesTwo else { return false }
        guard around.count(one) > 3, around.count(two) > 3, around.count(a) + around.count(b) - 4 >= 3 else { return false }
        let l2 = longest * longest
        let give = sculptLength(positions[a] - positions[b]) / 2
        let apart = positions[a] - positions[b], share = max(0, min(1, sculptDot(to - positions[b], apart) / max(sculptDot(apart, apart), 1e-20)))
        // No triangle that stays may fold over or grow an edge too long.
        for p in [a, b] {
            for k in around.range(p) {
                let t = Int(around.list[k])
                if t == both.0 || t == both.1 { continue }
                let tri = triangles[t]
                // Its corners from the one that moves on.
                let turn = Int(tri.x) == p ? 0 : Int(tri.y) == p ? 1 : 2
                let q = positions[Int(tri[(turn + 1) % 3])], r = positions[Int(tri[(turn + 2) % 3])], was = positions[p]
                let before = normal(ofTriangle: t)
                let new = (turn == 0 ? to : turn == 1 ? r : q, turn == 1 ? to : turn == 2 ? r : q, turn == 2 ? to : turn == 0 ? r : q)
                let after = sculptCross(new.1 - new.0, new.2 - new.0)
                let lb = sculptLength(before), la = sculptLength(after)
                guard la > 0 else { return false }
                // A triangle with no area has no way it faces: judge it by
                // the way the surface faces round the point that stays.
                let facing = lb > 1e-12 ? before / lb : normal(at: b)
                guard sculptDot(facing, after) / la > 0.2 else { return false }
                // Never leave a triangle nearly flat (a corner under 3
                // degrees) unless it was already that thin.
                if !Self.isFull(new.0, new.1, new.2) {
                    let old = (turn == 0 ? was : turn == 1 ? r : q, turn == 1 ? was : turn == 2 ? r : q, turn == 2 ? was : turn == 0 ? r : q)
                    guard Self.smallestCorner(new.0, new.1, new.2) >= min(Self.smallestCorner(old.0, old.1, old.2), 0.05) else { return false }
                }
                // An edge may not grow past `longest`, unless it was already
                // longer (the coarser surface round a finer patch): then by
                // no more than half the edge being joined.
                for far in [q, r] {
                    let e = far - to
                    let old = min(sculptLength(far - was) + give, ceiling)
                    if sculptDot(e, e) > max(l2, old * old) { return false }
                }
            }
        }
        for t in [both.0, both.1] {
            deadTriangle[t] = true
            log?.triangle(t)
            let tri = triangles[t]
            remove(t, from: Int(tri.x))
            remove(t, from: Int(tri.y))
            remove(t, from: Int(tri.z))
        }
        for k in around.range(a) {
            let t = Int(around.list[k])
            var tri = triangles[t]
            if Int(tri.x) == a { tri.x = UInt32(b) }
            if Int(tri.y) == a { tri.y = UInt32(b) }
            if Int(tri.z) == a { tri.z = UInt32(b) }
            triangles[t] = tri
            around.append(Int32(t), to: b)
            log?.triangle(t)
        }
        around.clear(a)
        deadPoint[a] = true
        // As masked as the surface was where it now is: the darker of the two
        // would creep outward each time the rim is remade.
        if !mask.isEmpty { mask[b] = UInt8((Float(mask[b]) + (Float(mask[a]) - Float(mask[b])) * share).rounded()) }
        if !region.isEmpty, share > 0.5 { region[b] = region[a] }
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
        let inPatch = scratch.patch
        inPatch.start(positions.count)
        for p in patch { _ = inPatch.mark(p) }
        readGrain(patch)
        // Every edge with an end in the patch, once: a closed surface walks
        // each edge once each way, so the way that climbs in number is taken.
        // Only those round `some`: after the first look, what a round changed
        // is all that can need another.
        // The lengths wanted, squared: over `over`, or under `under`.
        func edges(_ some: [Int], over: Float = .infinity, under: Float = -1) -> [(Int, Int, Float)] {
            reading { r in
                @inline(__always)
                func look(_ tri: SIMD3<UInt32>, _ out: inout [(Int, Int, Float)]) {
                    for c in 0..<3 {
                        let a = Int(tri[c]), b = Int(tri[c == 2 ? 0 : c + 1])
                        guard a < b, inPatch.has(a) || inPatch.has(b) else { continue }
                        let d = r.positions[b] - r.positions[a]
                        let l2 = sculptDot(d, d)
                        if l2 > over || l2 < under { out.append((a, b, l2)) }
                    }
                }
                // The whole patch, in order: each triangle is read with the
                // lowest of its corners there, which is where it would first
                // be come to, so the pieces can be read at once.
                // Only then: an opening's patch comes in the order it was
                // walked, and which of two equal edges goes first shows.
                if some.count > 1_024, some == patch, zip(some, some.dropFirst()).allSatisfy(<) {
                    return sculptGather(some.count) { part, out in
                        for i in part where !deadPoint[some[i]] {
                            let p = some[i]
                            for k in r.range(p) {
                                let tri = r.corners(k)
                                let isFirst = !(Int(tri.x) < p && inPatch.has(Int(tri.x))) && !(Int(tri.y) < p && inPatch.has(Int(tri.y)))
                                    && !(Int(tri.z) < p && inPatch.has(Int(tri.z)))
                                if isFirst { look(tri, &out) }
                            }
                        }
                    }
                }
                var out: [(Int, Int, Float)] = []
                let seen = scratch.triangles
                seen.start(triangles.count)
                for p in some where !deadPoint[p] {
                    for k in r.range(p) where seen.mark(Int(r.list[k])) { look(r.corners(k), &out) }
                }
                return out
            }
        }
        // Split what is too long, longest first, until nothing is.
        var fresh = patch
        for _ in 0..<12 {
            let todo = sculptSorted(edges(fresh, over: long * long), longestFirst: true)
            if todo.isEmpty { break }
            fresh = []
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) > long, !(isCovered(a) && isCovered(b)) else { continue }
                // The long edge of a flat triangle (its far corner nearly on
                // the edge) is flipped, never split: its middle would land
                // on that corner.
                if isWideOpposite(a, b) {
                    if flipBetter(a, b) { fresh += [a, b] }
                    continue
                }
                if let m = split(a, b, at: curved ? bowed(a, b) : nil) {
                    patch.append(m)
                    fresh.append(m)
                    inPatch.grow(positions.count)
                    _ = inPatch.mark(m)
                }
            }
        }
        // Join what is too short, shortest first.
        fresh = patch
        for _ in 0..<3 {
            var todo = edges(fresh, under: short * short)
            // On a surface this fine already they are all short and hardly any
            // is to be joined: with none at all there is nothing to put in order.
            let isAny = !reading { r in
                sculptGather(todo.count) { part, out in
                    for i in part where todo[i].2.squareRoot() < (keepsFiner ? Self.joins(r.grain[todo[i].0], r.grain[todo[i].1], short: short) : short) * 1.0001 {
                        out.append(i)
                        return
                    }
                }
            }.isEmpty
            guard isAny else { break }
            todo = sculptSorted(todo, longestFirst: false)
            fresh = []
            var joined = false
            for (a, b, _) in todo where !deadPoint[a] && !deadPoint[b] {
                guard sculptLength(positions[b] - positions[a]) < joins(a, b, short: short), isJoined(a, b) else { continue }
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
        let turned = scratch.near
        for _ in 0..<3 {
            var flipped = false
            let todo = edges(fresh, over: -1)
            fresh = []
            // Hardly any edge wants turning: which do is read on every core,
            // and an edge is read again in its turn only when one of its
            // triangles was turned meanwhile.
            let wants = reading { r in sculptMap(todo.count) { i in Self.wantsTurn(r, todo[i].0, todo[i].1) } }
            turned.start(positions.count)
            for (i, (a, b, _)) in todo.enumerated() {
                if !wants[i], !(turned.has(a) && turned.has(b)) { continue }
                if deadPoint[a] || deadPoint[b] || (isCovered(a) && isCovered(b)) { continue }
                guard reading({ r in Self.wantsTurn(r, a, b) }), let (t1, t2) = pair(a, b),
                      let c = reading(t1, from: a, to: b), let d = reading(t2, from: b, to: a) else { continue }
                if flip(a, b) {
                    flipped = true
                    fresh += [a, b, c, d]
                    for q in [a, b, c, d] { _ = turned.mark(q) }
                }
            }
            if !flipped { break }
        }
        // Ease each point toward the middle of its neighbours, along the
        // surface only, so the shape stays and the spacing evens out.
        for _ in 0..<(ease || easeAlong != nil ? 2 : 0) {
            let loose = patch.filter { !deadPoint[$0] && (pinned.isEmpty || !pinned.contains($0)) && !isFiner($0, than: detail) && !isHeld($0) }
            let moves = reading { r in
                sculptMap(loose.count) { i -> SIMD3<Float> in
                    let p = loose[i], at = r.positions[p]
                    guard let mid = r.neighbourMean(p) else { return at }
                    let n = r.normal(at: p)
                    var step = mid - at
                    step -= n * sculptDot(step, n)
                    if !ease, let along = easeAlong { step = along * sculptDot(step, along) }
                    return at + step * 0.5
                }
            }
            for (i, p) in loose.enumerated() { move(p, to: moves[i]) }
        }
        tidy(patch, detail: detail, pinned: pinned)
        touch(patch)
        return patch.filter { !deadPoint[$0] }
    }

    /// Whether the edge's two triangles lie nearly flat to each other and
    /// would be fuller with the edge turned to join their other corners.
    @inline(__always)
    private static func wantsTurn(_ r: SculptReader, _ a: Int, _ b: Int) -> Bool {
        guard let (t1, t2) = r.pair(a, b) else { return false }
        let one = r.triangles[t1], two = r.triangles[t2]
        // The corner of each across from the edge.
        let c = Int(one.x) == a ? Int(one.z) : Int(one.y) == a ? Int(one.x) : Int(one.y)
        let d = Int(two.x) == b ? Int(two.z) : Int(two.y) == b ? Int(two.x) : Int(two.y)
        let n1 = r.normal(one), n2 = r.normal(two)
        let l1 = sculptLength(n1), l2 = sculptLength(n2)
        guard l1 > 0, l2 > 0, sculptDot(n1, n2) / (l1 * l2) > 0.94 else { return false }
        let pa = r.positions[a], pb = r.positions[b], pc = r.positions[c], pd = r.positions[d]
        // The two corners' cotangents add to less than nothing just when the
        // angles add to more than a half turn.
        guard sculptDot(pa - pc, pb - pc) / l1 + sculptDot(pa - pd, pb - pd) / l2 < -0.01 else { return false }
        // On a curved surface that is not always fuller: the pair's smallest
        // corner must grow.
        let before = min(smallestCorner(pa, pb, pc), smallestCorner(pb, pa, pd))
        guard min(smallestCorner(pa, pd, pc), smallestCorner(pd, pb, pc)) > before else { return false }
        // The turned pair must still face the same way.
        let m1 = sculptCross(pd - pa, pc - pa), m2 = sculptCross(pb - pd, pc - pd)
        return sculptDot(m1, n1) > 0 && sculptDot(m2, n1) > 0 && sculptDot(m1, n2) > 0 && sculptDot(m2, n2) > 0
    }

    /// Where the middle of an edge lies on the curve its ends lie on: half
    /// way between where each end's own flat would have it. A sharp fold
    /// between them is a fold and stays one.
    func bowed(_ a: Int, _ b: Int) -> SIMD3<Float> {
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
        // In order, and which they are.
        var near = withRing(withRing(touched.filter { !deadPoint[$0] }))
        let isNear = scratch.mend
        isNear.start(positions.count)
        for p in near { _ = isNear.mark(p) }
        let half = detail / 2
        // What a join at the edge of them reached past it: its triangles there
        // are looked over too, or one was left with a corner of 8 degrees.
        var reached: [Int] = []
        for _ in 0..<3 {
            var joined = false
            // Which points have so short an edge is read on every core; one
            // beside a join made meanwhile is read again in its turn.
            let short = reading { r in
                sculptMap(near.count) { i -> Bool in
                    let p = near[i], at = r.positions[p]
                    return r.anyNeighbour(p) { q in
                        sculptLength(r.positions[q] - at) < (keepsFiner ? Self.joins(r.grain[p], r.grain[q], short: half) : half)
                    }
                }
            }
            scratch.joined.start(positions.count)
            for (i, p) in near.enumerated() where !deadPoint[p] && (short[i] || scratch.joined.has(p)) {
                for q in neighbours(p) where !deadPoint[q] && !deadPoint[p] {
                    if sculptLength(positions[q] - positions[p]) < joins(p, q, short: half), let stays = join(p, q, pinned: [], longest: detail * 4 / 3) {
                        joined = true
                        _ = scratch.joined.mark(stays)
                        reached.append(stays)
                        for n in neighbours(stays) { _ = scratch.joined.mark(n) }
                    }
                }
            }
            if !joined { break }
        }
        reached = reached.filter { !deadPoint[$0] && isNear.mark($0) }
        if !reached.isEmpty { near = sculptSorted(near + reached) }
        for round in 0..<40 {
            var mended = false
            for p in near where !deadPoint[p] && around.count(p) == 3 {
                let ns = neighbours(p).sorted { sculptLength(positions[$0] - positions[p]) < sculptLength(positions[$1] - positions[p]) }
                for q in ns where collapse(p, into: q, to: positions[q], longest: ceiling) {
                    mended = true
                    break
                }
            }
            let k2 = Self.squaredCosine(15)
            let thin = reading { r in
                everywhere
                    ? sculptGather(r.triangles.count, least: 65_536) { part, out in
                        for t in part where !deadTriangle[t] && r.isThin(r.triangles[t], k2) { out.append(t) }
                    }
                    : sculptGather(near.count) { part, out in
                        for i in part where !deadPoint[near[i]] {
                            for k in r.range(near[i]) where r.isThin(r.corners(k), k2) { out.append(Int(r.list[k])) }
                        }
                    }
            }
            var bad = Set<Int>()
            for t in thin {
                let tri = triangles[t]
                bad.insert(Int(tri.x))
                bad.insert(Int(tri.y))
                bad.insert(Int(tri.z))
            }
            if bad.isEmpty && !mended { break }
            let more = bad.filter { isNear.mark($0) }
            if !more.isEmpty { near = sculptSorted(near + more) }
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
        if !region.isEmpty { region.append(region[Int(tri.x)]) }
        deadPoint.append(false)
        grain.append(0)
        triangles[t] = SIMD3(tri.x, tri.y, UInt32(m))
        triangles.append(SIMD3(tri.y, tri.z, UInt32(m)))
        triangles.append(SIMD3(tri.z, tri.x, UInt32(m)))
        deadTriangle += [false, false]
        around.add([Int32(t), Int32(t2), Int32(t3)])
        remove(t, from: Int(tri.z))
        around.append(Int32(t3), to: Int(tri.x))
        around.append(Int32(t2), to: Int(tri.y))
        around.append(Int32(t2), to: Int(tri.z))
        around.append(Int32(t3), to: Int(tri.z))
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
            let moves = reading { r in
                sculptMap(patch.count) { i in r.positions[patch[i]] + ((r.neighbourMean(patch[i]) ?? r.positions[patch[i]]) - r.positions[patch[i]]) * by }
            }
            for (i, p) in patch.enumerated() { move(p, to: moves[i]) }
        }
        touch(patch)
    }

    /// Eases each point toward the middle of its neighbours by its own share,
    /// `times` over: every one read before any moves, as one goes after
    /// another.
    mutating func ease(_ points: [(Int, Float)], times: Int) {
        guard times > 0, !points.isEmpty else { return }
        // What holds a point does not change while it is eased.
        let give = points.map { self.give($0.0) }
        for (p, _) in points { log?.point(p) }
        for _ in 0..<times {
            let to = reading { r in
                sculptMap(points.count) { i -> SIMD3<Float> in
                    let (p, w) = points[i], at = r.positions[p], g = give[i]
                    guard g > 0, let mid = r.neighbourMean(p) else { return at }
                    let next = at + (mid - at) * w
                    return g >= 1 ? next : at + (next - at) * g
                }
            }
            positions.withUnsafeMutableBufferPointer { positions in
                for (i, (p, _)) in points.enumerated() { positions[p] = to[i] }
            }
        }
    }

    /// Whether either corner facing the edge a b is wider than 150 degrees.
    private func isWideOpposite(_ a: Int, _ b: Int) -> Bool {
        for k in around.range(a) {
            let t = Int(around.list[k])
            guard holds(t, b) else { continue }
            let q = across(t, a, b), u = positions[a] - positions[q], v = positions[b] - positions[q]
            // Far from it by the cosine alone, which is nearly always.
            let dot = sculptDot(u, v)
            if dot > 0 || dot * dot < 0.7 * sculptDot(u, u) * sculptDot(v, v) { continue }
            if sculptAngle(u, v) > 150 * Double.pi / 180 { return true }
        }
        return false
    }

    /// Whether a corner of the triangle is under `degrees` (up to 60), read
    /// from its cosines alone: every dab asks this of every triangle under it.
    @inline(__always)
    func isThin(_ t: Int, _ degrees: Double) -> Bool {
        let tri = triangles[t]
        return Self.isThin(positions[Int(tri.x)], positions[Int(tri.y)], positions[Int(tri.z)], Self.squaredCosine(degrees))
    }

    @inline(__always)
    static func squaredCosine(_ degrees: Double) -> Float {
        let k = Float(cos(degrees * .pi / 180))
        return k * k
    }

    @inline(__always)
    static func isThin(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ k2: Float) -> Bool {
        let ab = b - a, bc = c - b, ca = a - c
        let x = sculptDot(ab, ab), y = sculptDot(bc, bc), z = sculptDot(ca, ca)
        @inline(__always)
        func thin(_ dot: Float, _ la: Float, _ lb: Float) -> Bool { dot > 0 && dot * dot > k2 * la * lb }
        guard x > 0, y > 0, z > 0 else { return true }
        return thin(-sculptDot(ab, ca), x, z) || thin(-sculptDot(bc, ab), y, x) || thin(-sculptDot(ca, bc), z, y)
    }

    /// Whether every corner is clearly over 3 degrees, the squared cosine of
    /// 3.2: what is not is measured.
    @inline(__always)
    private static func isFull(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Bool { !isThin(a, b, c, 0.99688) }

    /// The edge's two triangles: the one that walks a to b, then the other.
    @inline(__always)
    func pair(_ a: Int, _ b: Int) -> (Int, Int)? { reading { $0.pair(a, b) } }

    /// Whether every edge round what the stroke touched still has a triangle
    /// each side: a stroke that tore the surface is found without reading
    /// the whole sculpt.
    var isSoundWhereTouched: Bool {
        let torn = reading { r in
            sculptGather(touched.count) { part, out in
                for i in part where !deadPoint[touched[i]] {
                    for k in r.range(touched[i]) {
                        let tri = r.corners(k), a = Int(tri.x), b = Int(tri.y), c = Int(tri.z)
                        guard !deadTriangle[Int(r.list[k])], a != b, b != c, c != a, r.pair(a, b) != nil, r.pair(b, c) != nil, r.pair(c, a) != nil else {
                            out.append(i)
                            return
                        }
                    }
                }
            }
        }
        return torn.isEmpty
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
            let k2 = Self.squaredCosine(20)
            var tris = reading { r in
                sculptGather(patch.count) { part, out in
                    for i in part where !deadPoint[patch[i]] {
                        for k in r.range(patch[i]) where r.isThin(r.corners(k), k2) { out.append(Int(r.list[k])) }
                    }
                }
            }
            let seen = scratch.triangles
            seen.start(triangles.count)
            tris = sculptSorted(tris.filter { seen.mark($0) })
            var mended = false
            for t in tris where !deadTriangle[t] {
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

    /// The last try at one thin triangle: its longest edge flipped, or either
    /// of its shorter two joined at whichever end the surface allows.
    mutating func mendThin(_ t: Int, longest: Float) -> Bool {
        let c = corners(t)
        if flipBetter(c[2].opposite.0, c[2].opposite.1) { return true }
        for (a, b) in [c[0].opposite, c[1].opposite] {
            if collapse(a, into: b, to: positions[b], longest: longest) || collapse(b, into: a, to: positions[a], longest: longest) { return true }
        }
        return false
    }

    /// Flips the edge when its two triangles lie nearly flat to each other
    /// and the smallest corner of the pair grows.
    mutating func flipBetter(_ a: Int, _ b: Int) -> Bool {
        guard let both = both(a, b) else { return false }
        let t1 = reading(both.0, from: a, to: b) != nil ? both.0 : both.1
        let t2 = t1 == both.0 ? both.1 : both.0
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
/// of thousands of times. Read by many cores at once, marked by one.
final class SculptMarks: @unchecked Sendable {
    private var at = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 0)
    private var now: UInt32 = 0

    init() {}
    deinit { at.deallocate() }

    /// Clears every mark, with room for `count` numbers.
    func start(_ count: Int) {
        now &+= 1
        if now == 0 {
            at.update(repeating: 0)
            now = 1
        }
        grow(count)
    }

    func grow(_ count: Int) {
        guard at.count < count else { return }
        let more = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: max(count, at.count * 5 / 4))
        more.initialize(repeating: 0)
        for i in at.indices { more[i] = at[i] }
        at.deallocate()
        at = more
    }

    /// Marks `i`; true when it was not marked yet.
    @inline(__always)
    func mark(_ i: Int) -> Bool {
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
    let seen = SculptMarks()
    let ring = SculptMarks()
    let patch = SculptMarks()
    let triangles = SculptMarks()
    /// Used within one call and gone.
    let near = SculptMarks()
    let joined = SculptMarks()
    let mend = SculptMarks()
}

/// The points that moved and the triangles that were remade, each once.
struct SculptChangeLog {
    private(set) var points: [Int] = [], triangles: [Int] = []
    private let pointMarks = SculptMarks(), triangleMarks = SculptMarks()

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
