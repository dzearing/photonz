import Foundation

// MARK: - Clay matched to pictures
//
// Pictures of a subject from known sides (`ClayPicture`), and one closed
// surface that agrees with all of them at once:
//
// 1. Start: where every picture's outline allows clay to be, rounded.
// 2. Turn: each triangle is told which way to face by the pictures that see
//    it, and one solve over the whole surface finds the points whose triangles
//    come nearest to that while its outlines lie on the pictures' outlines.
// 3. The same again on finer triangles, coarse to fine.
//
// A solve moves what is there and never cuts or joins, so what comes out is
// one skin that brushes work on like any other.

public struct ClayMatcher: Sendable {
    struct Level: Sendable {
        var view: ClayPicture
        var inside: [Float]
        /// One of the pictures given, not another taken as its other half.
        var isOwn: Bool
    }
    /// Where a subject runs off its pictures: the clay ends flat there.
    struct Cut: Sendable { var out: SIMD3<Float>, at: Float }

    private var pyramid: [[Level]] = []
    let cuts: [Cut]
    /// How much too shallow each picture's slopes were read (1 not at all),
    /// settled while matching: slopes read too shallow make a shape too flat
    /// for the outline another picture gives it.
    private var steepness: [Float]
    /// The x its two sides meet at; nil when they are not to be alike.
    public let middle: Float?
    /// The subject's longest side, metres.
    public let size: Float

    // What pulls against what: the outlines, staying put, what no picture
    // shows, and points sliding along the surface to stay even.
    private let outlinePull: Float = 2, still: Float = 0.002, unseen: Float = 0.15, slide: Float = 0.35

    /// `symmetric`: alike on both sides, so each picture also says what the
    /// other side looks like.
    public init(pictures: [ClayPicture], symmetric: Bool) {
        let middle = symmetric ? Self.middle(pictures) : nil
        var both = pictures.map { ($0, true) }
        if let middle { both += pictures.map { ($0.mirrored(middle: middle), false) } }
        var made = [[Level]](repeating: [], count: both.count)
        made.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            let both = both
            DispatchQueue.concurrentPerform(iterations: both.count) { i in
                var now = both[i].0
                while true {
                    out[i].append(Level(view: now, inside: now.inside(), isOwn: both[i].1))
                    if min(now.width, now.height) < 100 { break }
                    now = now.halved
                }
            }
        }
        pyramid = made
        steepness = [Float](repeating: 1, count: made.count)
        cuts = Self.cuts(pictures)
        self.middle = middle
        let box = Self.box(made.map { $0[min(1, $0.count - 1)] })
        size = max(box.hi.x - box.lo.x, box.hi.y - box.lo.y, box.hi.z - box.lo.z)
    }

    /// The clay that matches the pictures. `from`: clay that nearly does
    /// already, to go on from. `detail`: the finest triangles, a share of the
    /// subject's longest side.
    public mutating func match(from: SculptMesh? = nil, detail: Float = 0.0045, isDraft: Bool = false) throws -> SculptMesh {
        var mesh = try from ?? start(cells: 96)
        let finest = max(detail, 0.0015) * size
        // Coarse to fine: how big the triangles, and how many solves.
        var steps: [(Float, Int)] = from == nil ? [(6.2, 16), (3.1, 10), (1.5, 6), (1, 4)] : [(1.5, 6), (1, 4)]
        steps = steps.map { ($0.0 * finest, $0.1) }
        for (edge, turns) in steps {
            mesh = try SculptRemesher.remesh(positions: mesh.positions, indices: mesh.triangles.flatMap { [$0.x, $0.y, $0.z] }, detail: Double(edge))
            for _ in 0..<turns {
                try Task.checkCancellation()
                turn(&mesh, edge: edge)
            }
        }
        // Its triangles made even once more, for the brushes, and exactly
        // alike on both sides when asked.
        mesh = try Self.whole(mesh, finest)
        if let middle, !isDraft { mesh = try Self.alike(mesh, middle, finest) }
        return mesh
    }

    /// One closed skin of even triangles. A thin edge can come out pinched,
    /// its two sides sharing a line: another size of triangle, or the surface
    /// a little evened out, and it does not.
    private static func whole(_ mesh: SculptMesh, _ detail: Float) throws -> SculptMesh {
        var mesh = mesh.largest
        for turn in 0..<8 {
            let size = Double(detail) * [1, 1.05, 0.95, 1.1][turn % 4]
            let made = try SculptRemesher.remesh(positions: mesh.positions, indices: mesh.triangles.flatMap { [$0.x, $0.y, $0.z] }, detail: size).largest
            if made.quality.closed { return made }
            if turn % 2 == 1 { mesh = made.evened { _ in true } }
        }
        throw SculptError("the clay could not be made one closed surface; try a larger detail")
    }

    /// One side put on the other. Where the skin runs along the middle the
    /// two may not meet in a line; evened out there a little, they do.
    private static func alike(_ mesh: SculptMesh, _ middle: Float, _ detail: Float) throws -> SculptMesh {
        var mesh = mesh
        let plane = SculptMiddle(x: Double(middle))
        for _ in 0..<6 {
            for right in [true, false] {
                if let made = try? mesh.copied(right: right, across: plane, detail: Double(detail)) { return made }
            }
            for _ in 0..<3 { mesh = mesh.evened { abs(mesh.positions[$0].x - middle) < 3 * detail } }
        }
        return try mesh.copied(right: true, across: plane, detail: Double(detail))
    }

    // MARK: What the pictures say of the whole

    /// The x that parts the subject into two halves most alike, from a
    /// picture that looks straight along z.
    static func middle(_ pictures: [ClayPicture]) -> Float {
        guard let v = pictures.first(where: { abs($0.toward.z) > 0.98 }) else { return 0 }
        let w = v.width, rows = stride(from: 0, to: v.height, by: 3)
        var best = (score: Float(-1), twice: w - 1)
        for twice in (w / 2)...(3 * w / 2) {
            var both: Float = 0, any: Float = 1
            for y in rows {
                for x in stride(from: 0, to: w, by: 2) {
                    let a = y * w + x, on = v.mask[a] >= 0.5
                    guard twice - x >= 0, twice - x < w else {
                        if on { any += 1 }
                        continue
                    }
                    let b = y * w + twice - x, isAcross = v.mask[b] >= 0.5
                    if on && isAcross { both += 1 }
                    // The way it faces says as much as the outline.
                    if on || isAcross { any += 1 + min(1, abs(v.normals[a].x + v.normals[b].x) + abs(v.normals[a].y - v.normals[b].y)) }
                }
            }
            if both / any > best.score { best = (both / any, twice) }
        }
        return ((Float(best.twice) + 1) / 2 - v.origin.x) / v.scale * v.right.x
    }

    /// Where the pictures that see the subject run into their own edge.
    static func cuts(_ pictures: [ClayPicture]) -> [Cut] {
        var all: [(cut: Cut, isLevel: Bool)] = []
        for v in pictures {
            let w = v.width, h = v.height, isLevel = abs(v.toward.y) < 0.02
            func on(_ n: Int, _ k: (Int) -> Int) -> Bool { (0..<n).reduce(0) { $0 + (v.mask[k($1)] >= 0.5 ? 1 : 0) } > max(4, n / 40) }
            guard w > 4, h > 4 else { continue }
            if on(w, { (h - 2) * w + $0 }) { all.append((Cut(out: -v.up, at: (Float(h) - v.origin.y) / v.scale), isLevel)) }
            if on(w, { w + $0 }) { all.append((Cut(out: v.up, at: v.origin.y / v.scale), isLevel)) }
            if on(h, { $0 * w + w - 2 }) { all.append((Cut(out: v.right, at: (Float(w) - v.origin.x) / v.scale), isLevel)) }
            if on(h, { $0 * w + 1 }) { all.append((Cut(out: -v.right, at: v.origin.x / v.scale), isLevel)) }
        }
        // Of cuts that face nearly the same way one is kept. A tilted
        // picture's edge is no guide where a level one shows the whole.
        var kept: [Cut] = []
        let hasLevel = pictures.contains { abs($0.toward.y) < 0.02 }
        for c in all.sorted(by: { $0.isLevel != $1.isLevel ? $0.isLevel : $0.cut.at < $1.cut.at }) where c.isLevel || !hasLevel {
            if !kept.contains(where: { sculptDot($0.out, c.cut.out) > 0.8 }) { kept.append(c.cut) }
        }
        return kept
    }

    /// The box the outlines allow. A side no picture shows is as deep as the
    /// subject is wide.
    static func box(_ levels: [Level]) -> (lo: SIMD3<Float>, hi: SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for l in levels {
            let v = l.view
            guard let b = v.bounds else { continue }
            for axis in 0..<3 {
                let r = v.right[axis], u = v.up[axis]
                let ends: [Float]
                if abs(r) > 0.95 {
                    ends = [Float(b.x.lowerBound), Float(b.x.upperBound + 1)].map { ($0 - v.origin.x) / v.scale * (r > 0 ? 1 : -1) }
                } else if abs(u) > 0.95 {
                    ends = [Float(b.y.lowerBound), Float(b.y.upperBound + 1)].map { (v.origin.y - $0) / v.scale * (u > 0 ? 1 : -1) }
                } else { continue }
                // Every outline has to allow it, but pictures disagree by a
                // little, and the fuller one is not wrong.
                for e in ends { (lo[axis], hi[axis]) = (min(lo[axis], e), max(hi[axis], e)) }
            }
        }
        let known = (0..<3).filter { hi[$0] > lo[$0] }.map { hi[$0] - lo[$0] }.max() ?? 1
        for a in 0..<3 where hi[a] <= lo[a] { (lo[a], hi[a]) = (-known / 2, known / 2) }
        return (lo, hi)
    }

    // MARK: 1. The start

    /// Where every outline allows clay, its corners rounded.
    func start(cells: Int) throws -> SculptMesh {
        let levels = pyramid.map { $0[min(1, $0.count - 1)] }
        guard levels.allSatisfy({ $0.view.bounds != nil }) else { throw SculptError("one of the pictures shows nothing to match") }
        var (lo, hi) = Self.box(levels)
        let h = size / Float(cells)
        lo -= SIMD3(repeating: 4.3 * h)
        hi += SIMD3(repeating: 5.3 * h)
        let nx = Int((hi.x - lo.x) / h) + 1, ny = Int((hi.y - lo.y) / h) + 1, nz = Int((hi.z - lo.z) / h) + 1
        var f = [Float](repeating: 0, count: nx * ny * nz), least = [Float](repeating: .infinity, count: nx * ny * nz)
        let round = 1.5 * h, cuts = cuts, corner = lo
        f.withUnsafeMutableBufferPointer { out in
            least.withUnsafeMutableBufferPointer { low in
                nonisolated(unsafe) let f = out, least = low
                DispatchQueue.concurrentPerform(iterations: nz) { k in
                    for l in levels {
                        l.inside.withUnsafeBufferPointer { d in
                            let v = l.view
                            for j in 0..<ny {
                                for i in 0..<nx {
                                    let q = v.at(corner + SIMD3(Float(i), Float(j), Float(k)) * h), c = (k * ny + j) * nx + i
                                    let s = ClayPicture.sample(d, v.width, v.height, q.x, q.y) / v.scale
                                    f[c] += exp(min(-s / round, 40))
                                    least[c] = min(least[c], s)
                                }
                            }
                        }
                    }
                    let share = Float(levels.count)
                    for j in 0..<ny {
                        for i in 0..<nx {
                            let c = (k * ny + j) * nx + i, p = corner + SIMD3(Float(i), Float(j), Float(k)) * h
                            f[c] = min(-round * log(f[c] / share), least[c] + 0.25 * h)
                            for cut in cuts { f[c] = min(f[c], cut.at - sculptDot(p, cut.out)) }
                        }
                    }
                }
            }
        }
        let mesh = Self.nets(f, nx, ny, nz, lo, h)
        guard !mesh.triangles.isEmpty else { throw SculptError("the pictures' outlines have nothing in common: check which side each was taken from") }
        return mesh
    }

    /// A closed surface where `f` crosses 0, inside where it is above.
    static func nets(_ f: [Float], _ nx: Int, _ ny: Int, _ nz: Int, _ lo: SIMD3<Float>, _ h: Float) -> SculptMesh {
        var id = [Int32](repeating: -1, count: nx * ny * nz), P: [SIMD3<Float>] = [], T: [SIMD3<UInt32>] = []
        @inline(__always) func c(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        for k in 0..<nz - 1 { for j in 0..<ny - 1 { for i in 0..<nx - 1 {
            var s = SIMD3<Float>.zero, n: Float = 0
            for (a, b) in cellEdges {
                let fa = f[c(i + a.0, j + a.1, k + a.2)], fb = f[c(i + b.0, j + b.1, k + b.2)]
                guard (fa > 0) != (fb > 0) else { continue }
                let t = fa / (fa - fb), pa = SIMD3(Float(a.0), Float(a.1), Float(a.2)), pb = SIMD3(Float(b.0), Float(b.1), Float(b.2))
                s += pa + (pb - pa) * t; n += 1
            }
            if n > 0 { id[c(i, j, k)] = Int32(P.count); P.append(lo + (SIMD3(Float(i), Float(j), Float(k)) + s / n) * h) }
        } } }
        func quad(_ a: Int, _ b: Int, _ d: Int, _ e: Int, _ flip: Bool) {
            let q = [a, b, d, e].map { UInt32(id[$0]) }
            if flip { T.append(SIMD3(q[0], q[2], q[1])); T.append(SIMD3(q[0], q[3], q[2])) }
            else { T.append(SIMD3(q[0], q[1], q[2])); T.append(SIMD3(q[0], q[2], q[3])) }
        }
        for k in 1..<nz - 1 { for j in 1..<ny - 1 { for i in 1..<nx - 1 {
            let on = f[c(i, j, k)] > 0
            if on != (f[c(i + 1, j, k)] > 0) { quad(c(i, j - 1, k - 1), c(i, j, k - 1), c(i, j, k), c(i, j - 1, k), !on) }
            if on != (f[c(i, j + 1, k)] > 0) { quad(c(i - 1, j, k - 1), c(i - 1, j, k), c(i, j, k), c(i, j, k - 1), !on) }
            if on != (f[c(i, j, k + 1)] > 0) { quad(c(i - 1, j - 1, k), c(i, j - 1, k), c(i, j, k), c(i - 1, j, k), !on) }
        } } }
        return SculptMesh(positions: P, triangles: T)
    }
    private static let cellEdges: [((Int, Int, Int), (Int, Int, Int))] = [
        ((0,0,0),(1,0,0)),((0,1,0),(1,1,0)),((0,0,1),(1,0,1)),((0,1,1),(1,1,1)),((0,0,0),(0,1,0)),((1,0,0),(1,1,0)),
        ((0,0,1),(0,1,1)),((1,0,1),(1,1,1)),((0,0,0),(0,0,1)),((1,0,0),(1,0,1)),((0,1,0),(0,1,1)),((1,1,0),(1,1,1))]

    // MARK: 2. Turning it to face as the pictures say

    /// A slope made `a` times steeper where it is gentle and less so as it
    /// nears edge on.
    @inline(__always) static func steeper(_ m: SIMD3<Float>, _ a: Float) -> SIMD3<Float> {
        let z = min(max(m.z, 0), 1), r = (m.x * m.x + m.y * m.y).squareRoot()
        guard r > 1e-4 else { return m }
        let t = Float.pi / 2 * (1 - pow(max(1 - acos(z) / (Float.pi / 2), 0), a)), k = sin(t) / r
        return SIMD3(m.x * k, m.y * k, cos(t))
    }

    /// What one picture sees of the mesh: how near it is at each pixel, and
    /// how far each pixel is inside the mesh's own outline.
    private struct Sight { var near: [Float], inside: [Float] }

    /// A pull that holds a point along one way.
    private struct Hold { var way: SIMD3<Float>, goal: Float, weight: Float }

    /// What each triangle is asked to face, and how surely.
    private struct Wants {
        var facing: [SIMD3<Float>]
        var sure: [Float]
        /// For every picture, how much steeper than read the mesh stands.
        var steeper: [Float?]
    }

    /// One solve over the whole surface.
    private mutating func turn(_ mesh: inout SculptMesh, edge: Float) {
        // Pixels about the triangles' own size.
        let levels = pyramid.compactMap { all in all.last { $0.view.scale * edge >= 1 } ?? all.first }
        var sights = [Sight?](repeating: nil, count: levels.count)
        sights.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            let mesh = mesh
            DispatchQueue.concurrentPerform(iterations: levels.count) { i in
                let near = mesh.nearness(from: levels[i].view)
                var own = levels[i].view
                own.mask = near.map { $0 > -.infinity ? 1 : 0 }
                out[i] = Sight(near: near, inside: own.inside())
            }
        }
        let seen = sights.compactMap { $0 }
        var wants = wants(mesh, levels, seen, edge)
        for (v, says) in wants.steeper.enumerated() {
            if let says { steepness[v] += (min(max(says, 1), 2.4) - steepness[v]) * 0.5 }
        }
        Self.bend(&wants, mesh)
        let moved = solve(mesh, wants, levels, seen, edge)
        // Points slide along the surface so the triangles stay even.
        var out = SculptMesh(positions: moved, triangles: mesh.triangles)
        let N = out.normals
        var sum = [SIMD3<Float>](repeating: .zero, count: moved.count), count = [Float](repeating: 0, count: moved.count)
        for t in mesh.triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                sum[Int(a)] += moved[Int(b)]
                count[Int(a)] += 1
            }
        }
        for p in moved.indices where count[p] > 0 {
            let d = sum[p] / count[p] - moved[p]
            out.positions[p] = moved[p] + (d - N[p] * sculptDot(d, N[p])) * slide
        }
        mesh = out
    }

    /// What the pictures that see each triangle say it should face.
    private func wants(_ mesh: SculptMesh, _ levels: [Level], _ sights: [Sight], _ edge: Float) -> Wants {
        let P = mesh.positions, T = mesh.triangles, N = mesh.normals, nt = T.count, views = levels.count
        let cuts = cuts, steep = steepness, lanes = 32
        var facing = [SIMD3<Float>](repeating: .zero, count: nt), sure = [Float](repeating: 0, count: nt)
        var asked = [[Float]](repeating: [], count: lanes * views)
        facing.withUnsafeMutableBufferPointer { fp in
            sure.withUnsafeMutableBufferPointer { sp in
                asked.withUnsafeMutableBufferPointer { ap in
                    nonisolated(unsafe) let facing = fp, sure = sp, asked = ap
                    DispatchQueue.concurrentPerform(iterations: lanes) { lane in
                        for t in (nt * lane / lanes)..<(nt * (lane + 1) / lanes) {
                            let c = T[t], a = P[Int(c.x)], b = P[Int(c.y)], d = P[Int(c.z)]
                            let cross = sculptCross(b - a, d - a), n = cross / max(sculptLength(cross), 1e-20), mid = (a + b + d) / 3
                            if let cut = cuts.first(where: { $0.at - sculptDot(mid, $0.out) < 0.4 * edge && sculptDot(n, $0.out) > 0.7 }) {
                                (facing[t], sure[t]) = (cut.out, 1)
                                continue
                            }
                            var sum = SIMD3<Float>.zero, all: Float = 0
                            for i in 0..<views {
                                let v = levels[i].view, face = sculptDot(n, v.toward)
                                guard face > 0.02 else { continue }
                                let q = v.at(mid)
                                guard q.x >= 1, q.y >= 1, q.x < Float(v.width - 1), q.y < Float(v.height - 1) else { continue }
                                let k = Int(q.y) * v.width + Int(q.x)
                                guard v.mask[k] > 0.5, q.z > sights[i].near[k] - 1.2 * edge * (1 + 1.5 * (1 - face)) else { continue }
                                guard var m = Self.normal(v, q.x, q.y) else { continue }
                                // What this triangle says of how steep the picture was read.
                                let read = acos(min(max(m.z, 0), 1)) / (Float.pi / 2)
                                if read > 0.1, read < 0.65 {
                                    let stands = min(acos(min(max(face, 0), 1)) / (Float.pi / 2), 0.98)
                                    asked[lane * views + i].append(log(1 - stands) / log(1 - read))
                                }
                                m = Self.steeper(m, steep[i])
                                let w = face * face * max(0.05, m.z)
                                sum += (v.right * m.x + v.up * m.y + v.toward * m.z) * w
                                all += w
                            }
                            let l = sculptLength(sum)
                            if l > 1e-6 {
                                (facing[t], sure[t]) = (sum / l, min(1, all * 3))
                            } else {
                                let m = N[Int(c.x)] + N[Int(c.y)] + N[Int(c.z)]
                                facing[t] = m / max(sculptLength(m), 1e-9)
                            }
                        }
                    }
                }
            }
        }
        let steeper = (0..<views).map { v -> Float? in
            let all = (0..<lanes).flatMap { asked[$0 * views + v] }.sorted()
            return all.count > 200 ? all[all.count / 2] : nil
        }
        return Wants(facing: facing, sure: sure, steeper: steeper)
    }

    /// The picture's normal between its pixels, only from those on the subject.
    @inline(__always) private static func normal(_ v: ClayPicture, _ x: Float, _ y: Float) -> SIMD3<Float>? {
        let X = x - 0.5, Y = y - 0.5, i = Int(X), j = Int(Y), a = X - Float(i), b = Y - Float(j), o = j * v.width + i, w = v.width
        let top = v.normals[o] * (v.mask[o] * (1 - a) * (1 - b)) + v.normals[o + 1] * (v.mask[o + 1] * a * (1 - b))
        let bottom = v.normals[o + w] * (v.mask[o + w] * (1 - a) * b) + v.normals[o + w + 1] * (v.mask[o + w + 1] * a * b)
        let m = top + bottom, l = sculptLength(m)
        return l > 1e-4 ? m / l : nil
    }

    /// What no picture shows bends evenly between what they do.
    private static func bend(_ wants: inout Wants, _ mesh: SculptMesh) {
        let T = mesh.triangles, unseen = T.indices.filter { wants.sure[$0] < 0.02 }
        guard !unseen.isEmpty else { return }
        var at = [SIMD3<Float>](repeating: .zero, count: mesh.positions.count)
        for _ in 0..<40 {
            for t in unseen { (at[Int(T[t].x)], at[Int(T[t].y)], at[Int(T[t].z)]) = (.zero, .zero, .zero) }
            for t in T.indices {
                let c = T[t], n = wants.facing[t]
                at[Int(c.x)] += n
                at[Int(c.y)] += n
                at[Int(c.z)] += n
            }
            for t in unseen {
                let c = T[t], n = at[Int(c.x)] + at[Int(c.y)] + at[Int(c.z)], l = sculptLength(n)
                if l > 1e-6 { wants.facing[t] = n / l }
            }
            for t in T.indices where wants.sure[t] >= 0.02 { (at[Int(T[t].x)], at[Int(T[t].y)], at[Int(T[t].z)]) = (.zero, .zero, .zero) }
        }
    }

    /// Where the points go so each triangle lies as near as it can to the way
    /// it is asked to face, and the outlines on the outlines.
    private func solve(_ mesh: SculptMesh, _ wants: Wants, _ levels: [Level], _ sights: [Sight], _ edge: Float) -> [SIMD3<Float>] {
        let P = mesh.positions, T = mesh.triangles
        var diagonal = [Float](repeating: still, count: P.count), goal = P.map { $0 * still }
        // How stiff the side across from each corner is.
        var weights = [SIMD3<Float>](repeating: .zero, count: T.count)
        for t in T.indices {
            let c = T[t], i = (Int(c.x), Int(c.y), Int(c.z)), n = wants.facing[t], w = unseen + wants.sure[t]
            func side(_ e: Int, _ a: Int, _ b: Int) -> Float {
                let u = P[a] - P[e], v = P[b] - P[e], cot = sculptDot(u, v) / max(sculptLength(sculptCross(u, v)), 1e-12)
                let k = min(max(cot, 0.05), 4) * w
                // The side as it is, laid into the plane that is wanted.
                var d = P[b] - P[a]
                let was = sculptLength(d)
                d -= n * sculptDot(d, n)
                let l = sculptLength(d)
                if l > 0.3 * was { d *= min(was / l, 1.15) }
                goal[b] += d * k
                goal[a] -= d * k
                diagonal[a] += k
                diagonal[b] += k
                return k
            }
            weights[t] = SIMD3(side(i.0, i.1, i.2), side(i.1, i.2, i.0), side(i.2, i.0, i.1))
        }
        let holds = holds(mesh, levels, sights, diagonal, edge)
        for p in P.indices { for h in holds[p] { goal[p] += h.way * (h.goal * h.weight) } }
        return Self.settle(P, T, weights, diagonal, holds, goal)
    }

    /// Outlines onto outlines, and flat ends onto the pictures' edges.
    private func holds(_ mesh: SculptMesh, _ levels: [Level], _ sights: [Sight], _ diagonal: [Float], _ edge: Float) -> [[Hold]] {
        let P = mesh.positions, T = mesh.triangles, cuts = cuts
        // Fine triangles have the outline already: held hard there, the line
        // along it would show as a crease.
        let pull = outlinePull * min(1, edge / size / 0.03)
        // Evened out, so a rough patch does not turn away from the eye and back.
        var N = mesh.normals
        for _ in 0..<3 {
            var sum = N
            for t in T {
                let n = N[Int(t.x)] + N[Int(t.y)] + N[Int(t.z)]
                sum[Int(t.x)] += n
                sum[Int(t.y)] += n
                sum[Int(t.z)] += n
            }
            N = sum.map { ClayReading.unit3($0) }
        }
        let smooth = N
        var all = [[Hold]](repeating: [], count: P.count)
        var made = [[(Int, Hold)]](repeating: [], count: levels.count)
        made.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: levels.count) { i in
                let v = levels[i].view
                // The line along which the surface turns away from the eye.
                var turns = [Bool](repeating: false, count: P.count)
                for t in T {
                    let s = SIMD3(sculptDot(smooth[Int(t.x)], v.toward), sculptDot(smooth[Int(t.y)], v.toward), sculptDot(smooth[Int(t.z)], v.toward))
                    if s.min() < 0, s.max() >= 0 { (turns[Int(t.x)], turns[Int(t.y)], turns[Int(t.z)]) = (true, true, true) }
                }
                levels[i].inside.withUnsafeBufferPointer { D in
                    sights[i].inside.withUnsafeBufferPointer { M in
                        func deep(_ x: Float, _ y: Float) -> Float { ClayPicture.sample(D, v.width, v.height, x, y) }
                        for p in P.indices {
                            let q = v.at(P[p])
                            guard q.x > 2, q.y > 2, q.x < Float(v.width) - 2, q.y < Float(v.height) - 2 else { continue }
                            let d = deep(q.x, q.y)
                            let rim = turns[p] ? min(max(2 - ClayPicture.sample(M, v.width, v.height, q.x, q.y), 0), 1) : 0
                            let hold = max(rim, min(max(-d, 0), 1))
                            guard hold > 0.02 else { continue }
                            let gx = deep(q.x + 1, q.y) - deep(q.x - 1, q.y), gy = deep(q.x, q.y + 1) - deep(q.x, q.y - 1)
                            let g = (gx * gx + gy * gy).squareRoot()
                            guard g > 0.6 else { continue }
                            // Straight across the outline, in the model.
                            let way = v.right * (gx / g) - v.up * (gy / g)
                            if cuts.contains(where: { $0.at - sculptDot(P[p], $0.out) < 2.5 * edge && abs(sculptDot($0.out, way)) > 0.4 }) { continue }
                            let far = min(max(-d / v.scale, -3 * edge), 3 * edge)
                            out[i].append((p, Hold(way: way, goal: sculptDot(P[p], way) + far, weight: hold * pull * diagonal[p] / 4)))
                        }
                    }
                }
            }
        }
        for list in made { for (p, h) in list { all[p].append(h) } }
        for cut in cuts {
            for p in P.indices where cut.at - sculptDot(P[p], cut.out) < 0.5 * edge {
                all[p].append(Hold(way: cut.out, goal: cut.at, weight: diagonal[p] * 4))
            }
        }
        return all
    }

    /// Conjugate gradients on every core.
    private static func settle(_ start: [SIMD3<Float>], _ T: [SIMD3<UInt32>], _ W: [SIMD3<Float>], _ diagonal: [Float],
                               _ holds: [[Hold]], _ goal: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let n = start.count
        // Neighbours and their weights, a row a point.
        var head = [Int32](repeating: 0, count: n + 1)
        for t in T { for c in [t.x, t.y, t.z] { head[Int(c) + 1] += 2 } }
        for i in 0..<n { head[i + 1] += head[i] }
        var next = head, to = [UInt32](repeating: 0, count: Int(head[n])), by = [Float](repeating: 0, count: Int(head[n]))
        for (t, w) in zip(T, W) {
            func put(_ a: UInt32, _ b: UInt32, _ k: Float) {
                let i = Int(next[Int(a)])
                (to[i], by[i]) = (b, k)
                next[Int(a)] += 1
            }
            put(t.x, t.y, w.z)
            put(t.y, t.x, w.z)
            put(t.y, t.z, w.x)
            put(t.z, t.y, w.x)
            put(t.z, t.x, w.y)
            put(t.x, t.z, w.y)
        }
        let stiff = (0..<n).map { p in diagonal[p] + holds[p].reduce(0) { $0 + $1.weight / 3 } }
        var x = start, r = goal, p = goal, q = goal, z = goal
        let lanes = 24
        @Sendable func everywhere(_ body: @Sendable (Range<Int>) -> Double) -> Double {
            var part = [Double](repeating: 0, count: lanes)
            part.withUnsafeMutableBufferPointer { o in
                nonisolated(unsafe) let o = o
                DispatchQueue.concurrentPerform(iterations: lanes) { o[$0] = body((n * $0 / lanes)..<(n * ($0 + 1) / lanes)) }
            }
            return part.reduce(0, +)
        }
        x.withUnsafeMutableBufferPointer { xb in r.withUnsafeMutableBufferPointer { rb in p.withUnsafeMutableBufferPointer { pb in
        q.withUnsafeMutableBufferPointer { qb in z.withUnsafeMutableBufferPointer { zb in
        head.withUnsafeBufferPointer { hb in to.withUnsafeBufferPointer { tb in by.withUnsafeBufferPointer { bb in
            nonisolated(unsafe) let x = xb, r = rb, p = pb, q = qb, z = zb, head = hb, to = tb, by = bb
            @Sendable func times(_ u: UnsafeMutableBufferPointer<SIMD3<Float>>, _ i: Int) -> SIMD3<Float> {
                var s = u[i] * diagonal[i]
                for k in Int(head[i])..<Int(head[i + 1]) { s -= u[Int(to[k])] * by[k] }
                for h in holds[i] { s += h.way * (sculptDot(h.way, u[i]) * h.weight) }
                return s
            }
            var rz = everywhere { R in
                var s = 0.0
                for i in R {
                    r[i] = goal[i] - times(x, i)
                    z[i] = r[i] / stiff[i]
                    p[i] = z[i]
                    s += Double(sculptDot(r[i], z[i]))
                }
                return s
            }
            let first = rz
            for _ in 0..<80 where rz > first * 1e-7 {
                let pq = everywhere { R in
                    var s = 0.0
                    for i in R {
                        q[i] = times(p, i)
                        s += Double(sculptDot(p[i], q[i]))
                    }
                    return s
                }
                guard pq > 0 else { break }
                let a = Float(rz / pq)
                let now = everywhere { R in
                    var s = 0.0
                    for i in R {
                        x[i] += p[i] * a
                        r[i] -= q[i] * a
                        z[i] = r[i] / stiff[i]
                        s += Double(sculptDot(r[i], z[i]))
                    }
                    return s
                }
                let b = Float(now / rz)
                rz = now
                _ = everywhere { R in
                    for i in R { p[i] = z[i] + p[i] * b }
                    return 0
                }
            }
        } } } } } } } }
        return x
    }
}

extension SculptMesh {
    /// Its largest piece alone.
    var largest: SculptMesh {
        var root = Array(positions.indices)
        func top(_ i: Int) -> Int {
            var i = i
            while root[i] != i {
                root[i] = root[root[i]]
                i = root[i]
            }
            return i
        }
        for t in triangles {
            root[top(Int(t.x))] = top(Int(t.y))
            root[top(Int(t.y))] = top(Int(t.z))
        }
        var size: [Int: Int] = [:]
        for t in triangles { size[top(Int(t.x)), default: 0] += 1 }
        guard size.count > 1, let best = size.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return self }
        var now = [Int](repeating: -1, count: positions.count), out = SculptMesh()
        for t in triangles where top(Int(t.x)) == best {
            for c in [t.x, t.y, t.z] where now[Int(c)] < 0 {
                now[Int(c)] = out.positions.count
                out.positions.append(positions[Int(c)])
            }
            out.triangles.append(SIMD3(UInt32(now[Int(t.x)]), UInt32(now[Int(t.y)]), UInt32(now[Int(t.z)])))
        }
        return out
    }

    /// The points `which` says each put amid its neighbours.
    func evened(_ which: (Int) -> Bool) -> SculptMesh {
        var sum = [SIMD3<Float>](repeating: .zero, count: positions.count), count = [Float](repeating: 0, count: positions.count), out = self
        for t in triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                sum[Int(a)] += positions[Int(b)]
                count[Int(a)] += 1
            }
        }
        for p in positions.indices where count[p] > 0 && which(p) { out.positions[p] = sum[p] / count[p] }
        return out
    }
}
