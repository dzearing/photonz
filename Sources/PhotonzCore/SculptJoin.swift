import Foundation

// MARK: - One lump of clay blended into another
//
// Two closed surfaces that cross made into one, only where they meet: what
// each has inside the other is taken out, the two edges sewn together, and
// the strip between drawn out into a hollow curve as wide as the join is soft.
// Everything further off keeps the points it had, so fine work already done
// is never lost to a new lump, as a Remesh would lose it.
//
// The curve is the smooth union of the two as distances (Quilez's polynomial
// smooth minimum, the one a skeleton's skin has), so it is the same all the
// way round. Where the edges are no clean pairs of rings, the whole is
// remeshed instead, at the finer of the two.

extension SculptMesh {

    /// A ball of clay, even triangles `detail` across.
    static func ball(at center: Vec3, radius: Double, detail: Double) throws -> SculptMesh {
        try SculptSkeleton(balls: [SculptBall(center: center, radius: radius)], mirror: false).skin(detail: min(detail, radius / 4))
    }

    /// This and `other` as one surface, the hollow between them reaching
    /// about `blend` metres to each side of where they meet. Nil when they do
    /// not touch; itself when `other` is all inside it.
    public func joined(with other: SculptMesh, blend: Double, detail: Double) throws -> SculptMesh? {
        guard hidden == nil, other.hidden == nil else { throw SculptError("part of the sculpt is hidden and would be changed unseen; show it all first") }
        guard !triangles.isEmpty, !other.triangles.isEmpty else { return nil }
        guard let (lo, hi) = bounds, let (low, high) = other.bounds else { return nil }
        guard lo.x < high.x, low.x < hi.x, lo.y < high.y, low.y < hi.y, lo.z < high.z, low.z < hi.z else { return nil }
        guard var work = SculptJoin(self, other, blend: blend, detail: detail) else {
            // Neither surface is near the other: apart, or one deep in the other.
            return holds(other.positions[0]) ? self : other.holds(positions[0]) ? other : nil
        }
        switch work.meeting {
        case .apart: return nil
        case .inside: return self
        case .around: return other
        case .crossing: break
        }
        if let made = work.sewn() { return made }
        var points = positions, corners = triangles.flatMap { [$0.x, $0.y, $0.z] }
        let base = UInt32(points.count)
        points += other.positions
        corners += other.triangles.flatMap { [$0.x + base, $0.y + base, $0.z + base] }
        var made = try SculptRemesher.remesh(positions: points, indices: corners, detail: detail)
        guard made.quality.closed else { throw SculptError("the two could not be joined there; move it a little") }
        if isMasked { made.mask = nil }
        return made
    }
}

/// How far a point is from a surface: below 0 inside it, and which way is out.
/// The triangles are kept in cells about as big as they are, looked through
/// from the point outwards, so asking costs the same however far it reaches.
private struct SculptOff: Sendable {
    private var corners: [Vec3] = []
    private var normals: [Vec3] = []
    private let size: Double
    private let origin: Vec3
    private let nx: Int, ny: Int, nz: Int
    private var start: [Int32] = []
    private var members: [Int32] = []
    /// For each cell, a triangle about as near to it as any.
    private var seeds: [Int32] = []
    /// The triangles round each point: point `v`'s are `fans[fan[v]..<fan[v + 1]]`.
    private var ids: [Int32] = []
    private var fan: [Int32] = []
    private var fans: [Int32] = []
    let reach: Double

    /// The triangles of `m`, about `edge` across, near the box `lo` to `hi`;
    /// nil when there are none.
    init?(_ m: SculptMesh, lo: Vec3, hi: Vec3, reach: Double, edge: Double) {
        self.reach = reach
        let l = SculptMesh.float(lo - Vec3(reach, reach, reach)), h = SculptMesh.float(hi + Vec3(reach, reach, reach))
        let normal = m.normals
        var low = Vec3(.infinity, .infinity, .infinity), high = low * -1
        var own = [Int32](repeating: -1, count: m.positions.count), points: Int32 = 0
        for t in m.triangles {
            let a = m.positions[Int(t.x)], b = m.positions[Int(t.y)], c = m.positions[Int(t.z)]
            let least = SIMD3(Swift.min(a.x, b.x, c.x), Swift.min(a.y, b.y, c.y), Swift.min(a.z, b.z, c.z))
            let most = SIMD3(Swift.max(a.x, b.x, c.x), Swift.max(a.y, b.y, c.y), Swift.max(a.z, b.z, c.z))
            guard all(least .<= h), all(most .>= l) else { continue }
            corners += [SculptMesh.vec(a), SculptMesh.vec(b), SculptMesh.vec(c)]
            for p in [Int(t.x), Int(t.y), Int(t.z)] {
                normals.append(SculptMesh.vec(normal[p]))
                if own[p] < 0 {
                    own[p] = points
                    points += 1
                }
                ids.append(own[p])
            }
            low = Vec3(Swift.min(low.x, Double(least.x)), Swift.min(low.y, Double(least.y)), Swift.min(low.z, Double(least.z)))
            high = Vec3(Swift.max(high.x, Double(most.x)), Swift.max(high.y, Double(most.y)), Swift.max(high.z, Double(most.z)))
        }
        guard !corners.isEmpty else { return nil }
        var size = edge * 1.5
        let span = high - low
        while (span.x / size + 1) * (span.y / size + 1) * (span.z / size + 1) > 4_000_000 { size *= 1.25 }
        (self.size, origin) = (size, low)
        (nx, ny, nz) = (Int(span.x / size) + 1, Int(span.y / size) + 1, Int(span.z / size) + 1)
        // Counted, then put down cell by cell.
        var count = [Int32](repeating: 0, count: nx * ny * nz + 1)
        for t in 0..<(corners.count / 3) { cells(t) { count[$0 + 1] += 1 } }
        for c in 0..<(count.count - 1) { count[c + 1] += count[c] }
        start = count
        members = [Int32](repeating: 0, count: Int(count[count.count - 1]))
        for t in 0..<(corners.count / 3) {
            var own: [Int] = []
            cells(t) { own.append($0) }
            for c in own {
                members[Int(count[c])] = Int32(t)
                count[c] += 1
            }
        }
        fan = [Int32](repeating: 0, count: Int(points) + 1)
        for v in ids { fan[Int(v) + 1] += 1 }
        for v in 0..<Int(points) { fan[v + 1] += fan[v] }
        var fill = fan
        fans = [Int32](repeating: 0, count: ids.count)
        for (k, v) in ids.enumerated() {
            fans[Int(fill[Int(v)])] = Int32(k / 3)
            fill[Int(v)] += 1
        }
        // Spread from the cells that hold some to the ones that hold none.
        seeds = (0..<(start.count - 1)).map { start[$0] < start[$0 + 1] ? members[Int(start[$0])] : -1 }
        var open = seeds.indices.filter { seeds[$0] >= 0 }, k = 0
        while k < open.count {
            let c = open[k], x = c % nx, y = (c / nx) % ny, z = c / (nx * ny)
            k += 1
            for (dx, dy, dz) in [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)] {
                let i = x + dx, j = y + dy, l = z + dz
                guard i >= 0, i < nx, j >= 0, j < ny, l >= 0, l < nz else { continue }
                let next = (l * ny + j) * nx + i
                if seeds[next] < 0 {
                    seeds[next] = seeds[c]
                    open.append(next)
                }
            }
        }
    }

    private func cell(_ v: Double, _ o: Double) -> Int { Int(((v - o) / size).rounded(.down)) }

    private func cells(_ t: Int, _ work: (Int) -> Void) {
        let a = corners[3 * t], b = corners[3 * t + 1], c = corners[3 * t + 2]
        func run(_ a: Double, _ b: Double, _ c: Double, _ o: Double, _ n: Int) -> ClosedRange<Int> {
            Swift.max(0, cell(Swift.min(a, b, c), o))...Swift.min(n - 1, Swift.max(0, cell(Swift.max(a, b, c), o)))
        }
        for z in run(a.z, b.z, c.z, origin.z, nz) { for y in run(a.y, b.y, c.y, origin.y, ny) { for x in run(a.x, b.x, c.x, origin.x, nx) { work((z * ny + y) * nx + x) } } }
    }

    /// Nil further off than the reach.
    func at(_ p: Vec3) -> (off: Double, out: Vec3)? {
        let x = cell(p.x, origin.x), y = cell(p.y, origin.y), z = cell(p.z, origin.z)
        var best = Vec3.zero, least = Double.infinity, which = -1
        func look(_ t: Int) -> Bool {
            let q = SculptRemesher.NearestTriangle.closest(p, corners[3 * t], corners[3 * t + 1], corners[3 * t + 2])
            let d = (q - p).dot(q - p)
            guard d < least else { return false }
            (least, best, which) = (d, q, t)
            return true
        }
        // From the one its cell knows, on to whichever beside it is nearer.
        let home = (Swift.max(0, Swift.min(nz - 1, z)) * ny + Swift.max(0, Swift.min(ny - 1, y))) * nx + Swift.max(0, Swift.min(nx - 1, x))
        _ = look(Int(seeds[home]))
        var isNearer = true
        while isNearer {
            isNearer = false
            let from = which
            for c in 0..<3 {
                let v = Int(ids[3 * from + c])
                for k in Int(fan[v])..<Int(fan[v + 1]) where look(Int(fans[k])) { isNearer = true }
            }
        }
        // Close by, another sheet may be nearer still: every cell is read.
        for k in stride(from: Swift.max(0, z - 1), through: Swift.min(nz - 1, z + 1), by: 1) {
            for j in stride(from: Swift.max(0, y - 1), through: Swift.min(ny - 1, y + 1), by: 1) {
                for i in stride(from: Swift.max(0, x - 1), through: Swift.min(nx - 1, x + 1), by: 1) {
                    let c = (k * ny + j) * nx + i
                    for m in Int(start[c])..<Int(start[c + 1]) { _ = look(Int(members[m])) }
                }
            }
        }
        guard least <= reach * reach else { return nil }
        guard which >= 0 else { return nil }
        let t = which, d = p - best, far = d.length
        // The way the surface faces there, between its three corners'.
        let a = corners[3 * t], b = corners[3 * t + 1], c = corners[3 * t + 2]
        let n = (b - a).cross(c - a), whole = Swift.max(n.dot(n), 1e-300)
        let u = (c - b).cross(best - b).dot(n) / whole, v = (a - c).cross(best - c).dot(n) / whole
        let way = normals[3 * t] * u + normals[3 * t + 1] * v + normals[3 * t + 2] * (1 - u - v)
        let side = d.dot(way) < 0 ? -1.0 : 1.0
        return (side * far, far > reach * 1e-5 ? d * (side / far) : way.normalized)
    }
}

private struct SculptJoin {
    enum Meeting { case apart, inside, around, crossing }

    private let ours: SculptOff, theirs: SculptOff
    private let blend: Double
    private let fine: Double
    private let coarsest: Double
    private let first: SculptMesh, second: SculptMesh
    /// How far each point is from the other surface; far outside it or in it
    /// they say only which.
    private let firstOff: [Double], secondOff: [Double]
    let meeting: Meeting

    init?(_ a: SculptMesh, _ b: SculptMesh, blend: Double, detail: Double) {
        guard let (la, ha) = a.bounds, let (lb, hb) = b.bounds else { return nil }
        let blend = Swift.max(blend, 0)
        fine = blend > 0 ? Swift.max(Swift.min(detail, blend / 2.5), detail / 3) : detail
        (self.blend, coarsest) = (blend, detail)
        let reach = Swift.max(blend * 1.4, detail * 4)
        guard let ours = SculptOff(a, lo: lb, hi: hb, reach: reach, edge: detail), let theirs = SculptOff(b, lo: la, hi: ha, reach: reach, edge: detail) else { return nil }
        (self.ours, self.theirs, first, second) = (ours, theirs, a, b)
        firstOff = Self.offs(a, from: theirs, of: b)
        secondOff = Self.offs(b, from: ours, of: a)
        let aIn = firstOff.contains { $0 < 0 }, aOut = firstOff.contains { $0 > 0 }
        let bIn = secondOff.contains { $0 < 0 }, bOut = secondOff.contains { $0 > 0 }
        meeting = !bOut ? .inside : !aOut ? .around : (aIn || bIn) ? .crossing : .apart
    }

    /// Every point of `m` from the surface of `other`. Those further than it
    /// reaches are on the side their neighbours are, or are asked of a ray.
    private static func offs(_ m: SculptMesh, from surface: SculptOff, of other: SculptMesh) -> [Double] {
        let far = surface.reach
        let known = sculptMap(m.positions.count) { surface.at(SculptMesh.vec(m.positions[$0]))?.off ?? .nan }
        guard known.contains(where: \.isNaN) else { return known }
        var out = known
        let fans = SculptEditMesh(m)
        var open = known.indices.filter { !known[$0].isNaN && fans.neighbours($0).contains { known[$0].isNaN } }
        func flood() {
            while let p = open.popLast() {
                for q in fans.neighbours(p) where out[q].isNaN {
                    out[q] = out[p] < 0 ? -far : far
                    open.append(q)
                }
            }
        }
        flood()
        for p in out.indices where out[p].isNaN {
            out[p] = other.holds(m.positions[p]) ? -far : far
            open = [p]
            flood()
        }
        return out
    }

    private func smooth(_ p: Vec3) -> (off: Double, out: Vec3)? {
        let a = ours.at(p), b = theirs.at(p)
        guard let a else { return b }
        guard let b else { return a }
        guard blend > 0 else { return a.off < b.off ? a : b }
        let h = Swift.max(0, Swift.min(1, 0.5 + 0.5 * (b.off - a.off) / blend))
        let out = a.out * h + b.out * (1 - h), l = out.length
        guard l > 1e-6 else { return nil }
        return ((b.off * (1 - h) + a.off * h - blend * h * (1 - h)) / Swift.max(l, 0.35), out * (1 / l))
    }

    /// The two cut and sewn; nil when their edges are no pairs of clean rings
    /// or the seam did not come out sound.
    mutating func sewn() -> SculptMesh? {
        var edit = SculptEditMesh(first)
        edit.minds = false
        edit.ceiling = Float(coarsest) * 1.5
        edit.startStroke()
        let piece = edit.append(second)
        let count = first.positions.count
        var isTheirs = [Bool](repeating: false, count: edit.positions.count)
        for p in piece.points { isTheirs[p] = true }
        // Fine enough for the curve before anything is cut.
        let near = Swift.max(blend, fine * 3)
        let coarse = (0..<count).filter { abs(firstOff[$0]) < near } + piece.points.indices.filter { abs(secondOff[$0]) < near }.map { piece.points[$0] }
        guard !coarse.isEmpty else { return nil }
        let was = edit.positions.count
        edit.refine(edit.withRing(coarse), detail: Float(fine), ease: false, curved: true)
        isTheirs += [Bool](repeating: false, count: edit.positions.count - was)
        // A new point is on the surface its neighbours are on.
        if was < edit.positions.count {
            for p in was..<edit.positions.count where !edit.deadPoint[p] {
                isTheirs[p] = edit.neighbours(p).first { $0 < p }.map { isTheirs[$0] } ?? false
            }
        }
        let cut = Swift.max(blend * 0.35, fine * 0.6)
        var eaten = Set<Int>(), kept = 0
        for p in edit.positions.indices where !edit.deadPoint[p] {
            let mine = isTheirs[p]
            let known = p < count ? firstOff[p] : p < was ? secondOff[p - count] : 0
            let off = abs(known) >= ours.reach ? known : (mine ? ours : theirs).at(SculptMesh.vec(edit.positions[p]))?.off ?? (known < 0 ? -ours.reach : ours.reach)
            if off < cut { eaten.insert(p) } else { kept += 1 }
        }
        guard kept > 0, let hole = Self.opening(edit, eaten) else { return nil }
        let a = hole.rings.filter { !isTheirs[$0[0]] }, b = hole.rings.filter { isTheirs[$0[0]] }
        guard !a.isEmpty, a.count == b.count, let pairs = Self.pairs(edit, a, b, within: Float(blend * 3 + fine * 10)) else { return nil }
        for t in hole.triangles { edit.takeOut(t) }
        for (x, y) in pairs { SculptRoot.sew(&edit, a[x], b[y].reversed()) }
        let rim = pairs.flatMap { a[$0.0] + b[$0.1] }

        // Drawn out onto the curve, the triangles kept even as it goes.
        var band = edit.withRing(rim)
        // What the curve reaches: a ring further out each time, all at once.
        func grown(_ from: [Int]) -> [Int] {
            var out = from.filter { !edit.deadPoint[$0] }, seen = Set(out), rim = out
            while !rim.isEmpty {
                var next: [Int] = []
                for p in rim { for q in edit.neighbours(p) where seen.insert(q).inserted { next.append(q) } }
                let isIn = sculptMap(next.count) { i -> Bool in
                    let at = SculptMesh.vec(edit.positions[next[i]])
                    guard let x = ours.at(at)?.off, let y = theirs.at(at)?.off else { return false }
                    return abs(x) < near * 1.1 && abs(y) < near * 1.1
                }
                rim = next.indices.filter { isIn[$0] }.map { next[$0] }
                out += rim
            }
            return out.sorted()
        }
        for round in 0..<5 {
            edit.refine(edit.withRing(band), detail: Float(fine), ease: false)
            band = grown(edit.withRing(band.filter { !edit.deadPoint[$0] }))
            for _ in 0..<(round < 4 ? 2 : 3) {
                let to = sculptMap(band.count) { i -> SIMD3<Float> in
                    let at = edit.positions[band[i]]
                    guard let mid = edit.neighbourMean(band[i]) else { return at }
                    let p = SculptMesh.vec(at + (mid - at) * 0.6)
                    guard let s = smooth(p) else { return SculptMesh.float(p) }
                    return SculptMesh.float(p - s.out * Swift.max(-near, Swift.min(near, s.off)))
                }
                for (i, p) in band.enumerated() { edit.move(p, to: to[i]) }
            }
        }
        // The few thin corners left are mended and the seam eased round them.
        for _ in 0..<4 {
            let patch = edit.withRing(edit.withRing(band.filter { !edit.deadPoint[$0] }))
            edit.tidy(patch, detail: Float(fine), pinned: [], rounds: 6)
            edit.mendRound(patch, detail: Float(fine))
            let k2 = SculptEditMesh.squaredCosine(16)
            let thin = edit.withRing(patch.filter { p in
                !edit.deadPoint[p] && edit.around[p].contains { t in
                    let c = edit.triangles[Int(t)]
                    return SculptEditMesh.isThin(edit.positions[Int(c.x)], edit.positions[Int(c.y)], edit.positions[Int(c.z)], k2)
                }
            }.filter { ours.at(SculptMesh.vec(edit.positions[$0])) != nil && theirs.at(SculptMesh.vec(edit.positions[$0])) != nil })
            guard !thin.isEmpty else { break }
            for _ in 0..<3 {
                let to = thin.map { p -> SIMD3<Float> in
                    let at = edit.positions[p]
                    guard let mid = edit.neighbourMean(p), let s = smooth(SculptMesh.vec(at + (mid - at) * 0.5)) else { return at }
                    return SculptMesh.float(SculptMesh.vec(at + (mid - at) * 0.5) - s.out * Swift.max(-near, Swift.min(near, s.off)))
                }
                for (i, p) in thin.enumerated() { edit.move(p, to: to[i]) }
            }
        }
        // A corner still thin where the seam runs by clay much finer than the
        // lump: every edge short enough was refused, so a longer one will do,
        // and either end may be the one that stays.
        for _ in 0..<4 {
            let thin = edit.triangles.indices.filter { !edit.deadTriangle[$0] && edit.isThin($0, 12) }
            var mended = false
            for t in thin where !edit.deadTriangle[t] && edit.isThin(t, 12) {
                if edit.mendThin(t, longest: Float(fine) * 4) { mended = true }
            }
            if !mended { break }
        }
        guard edit.isSoundWhereTouched else { return nil }
        let made = edit.mesh
        let q = made.quality
        return q.closed && q.smallestAngle > 1 ? made : nil
    }

    /// The triangles to take out so that all of `eaten` goes, and every ring
    /// round them. Nil when they cannot be had clean.
    private static func opening(_ edit: SculptEditMesh, _ eaten: Set<Int>) -> (triangles: [Int], rings: [[Int]])? {
        guard !eaten.isEmpty else { return nil }
        var gone = eaten
        for _ in 0..<60 {
            var out: Set<Int> = []
            for p in gone { for t in edit.around[p] { out.insert(Int(t)) } }
            var next: [Int: Int] = [:], pinched: [Int] = []
            for t in out.sorted() {
                let c = edit.triangles[t], k = [Int(c.x), Int(c.y), Int(c.z)]
                for i in 0..<3 {
                    let a = k[i], b = k[(i + 1) % 3]
                    guard edit.sharing(a, b).contains(where: { !out.contains($0) }) else { continue }
                    if next[b] != nil { pinched.append(b) }
                    next[b] = a
                }
            }
            guard pinched.isEmpty else {
                gone.formUnion(pinched)
                continue
            }
            var rings: [[Int]] = [], seen: Set<Int> = []
            for a in next.keys.sorted() where !seen.contains(a) {
                var ring: [Int] = [], at = a
                while seen.insert(at).inserted {
                    ring.append(at)
                    guard let n = next[at] else { return nil }
                    at = n
                }
                rings.append(ring)
            }
            // A scrap left standing in a hole goes with it.
            let small = rings.filter { $0.count < 6 }
            if small.isEmpty { return rings.isEmpty ? nil : (out.sorted(), rings) }
            gone.formUnion(small.joined())
        }
        return nil
    }

    /// Which ring of `a` each of `b` lies along; nil when it is not plain.
    private static func pairs(_ edit: SculptEditMesh, _ a: [[Int]], _ b: [[Int]], within: Float) -> [(Int, Int)]? {
        var taken = Set<Int>(), out: [(Int, Int)] = []
        for (i, ring) in a.enumerated() {
            var best: (off: Float, ring: Int)?
            for (j, other) in b.enumerated() {
                var most: Float = 0
                for p in stride(from: 0, to: ring.count, by: Swift.max(1, ring.count / 40)) {
                    var least = Float.infinity
                    for q in other { least = Swift.min(least, sculptLength(edit.positions[ring[p]] - edit.positions[q])) }
                    most = Swift.max(most, least)
                }
                if most < best?.off ?? .infinity { best = (most, j) }
            }
            guard let best, best.off < within, taken.insert(best.ring).inserted else { return nil }
            out.append((i, best.ring))
        }
        return out
    }
}

extension SculptMesh {
    /// Whether `p` is inside: a ray out of it crosses the surface an odd
    /// number of times, asked three ways, the most votes taken.
    func holds(_ p: SIMD3<Float>) -> Bool {
        let ways = [SIMD3<Float>(0.8017, 0.2673, 0.5345), SIMD3<Float>(-0.3015, 0.9045, -0.3015), SIMD3<Float>(0.1374, -0.5494, -0.8242)]
        let votes = ways.filter { d in
            var crossed = 0
            for t in triangles {
                let a = positions[Int(t.x)], e1 = positions[Int(t.y)] - a, e2 = positions[Int(t.z)] - a
                let q = sculptCross(d, e2), det = sculptDot(e1, q)
                guard abs(det) > 1e-20 else { continue }
                let s = p - a, u = sculptDot(s, q) / det
                guard u >= 0, u <= 1 else { continue }
                let r = sculptCross(s, e1), v = sculptDot(d, r) / det
                if v >= 0, u + v <= 1, sculptDot(e2, r) / det > 0 { crossed += 1 }
            }
            return crossed % 2 == 1
        }
        return votes.count >= 2
    }
}
