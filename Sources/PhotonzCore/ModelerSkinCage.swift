import Foundation

// MARK: - A surface turned into a smooth object
//
// Surfaces made from curves become one cage: each is laid out in quads, its
// edges cut at the same places as its neighbours', and the cage's points are
// then moved until the smooth surface the cage describes passes through the
// surface's own points. A join's surfaces become one cage, creased where they
// meet at an angle and smooth where they do not.

extension ModelerSkinSolved {

    /// Quads over the surface, `n` along every edge (a multiple of 4), as
    /// places and faces. A trimmed surface has no such layout.
    func quads(_ n: Int) -> (places: [Vec3], faces: [[Int]], creases: [(Int, Int)]) {
        var places: [Vec3] = []
        var faces: [[Int]] = []
        var creases: [(Int, Int)] = []
        func side(_ i: Int, _ k: Int) -> Double { sides[i].read.s(atShare: Double(k) / Double(n)) }
        switch domain {
        case .square:
            func a(_ i: Int, low: Bool) -> Double {
                let s = sides[low ? 0 : 2]
                if s.collapsed { return Double(i) / Double(n) }
                return low ? side(0, i) : 1 - side(2, n - i)
            }
            func b(_ j: Int, left: Bool) -> Double {
                let s = sides[left ? 3 : 1]
                if s.collapsed { return Double(j) / Double(n) }
                return left ? 1 - side(3, n - j) : side(1, j)
            }
            for j in 0...n {
                for i in 0...n {
                    let (a0, a1, b0, b1) = (a(i, low: true), a(i, low: false), b(j, left: true), b(j, left: false))
                    var (x, y) = (a0, b0)
                    for _ in 0..<4 { (x, y) = (a0 + (a1 - a0) * y, b0 + (b1 - b0) * x) }
                    // On a crease when one falls between here and the next.
                    if i > 0, i < n, let c = creasesA.first(where: { abs($0 - x) < 0.5 / Double(n) }) { x = c }
                    if j > 0, j < n, let c = creasesB.first(where: { abs($0 - y) < 0.5 / Double(n) }) { y = c }
                    places.append(edgePoint(i, j, n) ?? jet(x, y).p)
                    if j > 0, i > 0, i < n, creasesA.contains(x) { creases.append(((j - 1) * (n + 1) + i, j * (n + 1) + i)) }
                    if i > 0, j > 0, j < n, creasesB.contains(y) { creases.append((j * (n + 1) + i - 1, j * (n + 1) + i)) }
                }
            }
            func at(_ i: Int, _ j: Int) -> Int { j * (n + 1) + i }
            for j in 0..<n { for i in 0..<n { faces.append([at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]) } }
        case .tube:
            for j in 0...n {
                for i in 0..<n {
                    let y = Double(j) / Double(n)
                    let low = side(0, i), high = 1 - side(2, n - i)
                    places.append(j == 0 ? sides[0].read.point(low) : j == n ? sides[2].read.point(1 - high)
                        : jet(low + (high - low) * y, y).p)
                }
            }
            for j in 0..<n { for i in 0..<n {
                let k = (i + 1) % n
                faces.append([j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i])
            } }
            for c in creasesA {
                let i = Int((c * Double(n)).rounded()) % n
                for j in 0..<n { creases.append((j * n + i, (j + 1) * n + i)) }
            }
        case .polygon(let m):
            // A quad from each corner to the middle.
            let h = n / 2
            for c in 0..<m {
                let before = (c + m - 1) % m
                let first = places.count
                let v = Self.corner(m, c)
                let e0 = Self.place(domain, side: c, 0.5).at, e1 = Self.place(domain, side: before, 0.5).at
                for j in 0...h {
                    for i in 0...h {
                        let x = Double(i) / Double(h), y = Double(j) / Double(h)
                        if j == 0 { places.append(sides[c].read.point(side(c, i))); continue }
                        if i == 0 { places.append(sides[before].read.point(side(before, n - j))); continue }
                        let p = (v.0 * (1 - x) * (1 - y) + e0.0 * x * (1 - y) + e1.0 * (1 - x) * y,
                                 v.1 * (1 - x) * (1 - y) + e0.1 * x * (1 - y) + e1.1 * (1 - x) * y)
                        places.append(jet(p.0, p.1).p)
                    }
                }
                func at(_ i: Int, _ j: Int) -> Int { first + j * (h + 1) + i }
                for j in 0..<h { for i in 0..<h { faces.append([at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]) } }
            }
        case .disk:
            // A square in the middle and rings round it out to the edge.
            let q = n / 4, rings = max(1, n / 8)
            func rim(_ k: Int) -> Double { 2 * .pi * side(0, k) }
            // The square's outline point level with rim place k.
            func inner(_ k: Int) -> (Double, Double) {
                let c = (k / q) % 4, f = Double(k % q) / Double(q)
                let a = rim(c * q), b = c == 3 ? rim(0) + 2 * .pi : rim((c + 1) * q)
                return (0.5 * (cos(a) * (1 - f) + cos(b) * f), 0.5 * (sin(a) * (1 - f) + sin(b) * f))
            }
            for r in 0...rings {
                for k in 0..<n {
                    if r == 0 { places.append(sides[0].read.point(side(0, k))); continue }
                    let f = Double(r) / Double(rings), w = rim(k), p = inner(k)
                    places.append(jet(cos(w) * (1 - f) + p.0 * f, sin(w) * (1 - f) + p.1 * f).p)
                }
            }
            for r in 0..<rings { for k in 0..<n {
                let l = (k + 1) % n
                faces.append([r * n + k, r * n + l, (r + 1) * n + l, (r + 1) * n + k])
            } }
            let c = (0..<4).map { inner($0 * q) }
            let first = places.count
            for j in 0...q {
                for i in 0...q {
                    let x = Double(i) / Double(q), y = Double(j) / Double(q)
                    let p = (c[0].0 * (1 - x) * (1 - y) + c[1].0 * x * (1 - y) + c[2].0 * x * y + c[3].0 * (1 - x) * y,
                             c[0].1 * (1 - x) * (1 - y) + c[1].1 * x * (1 - y) + c[2].1 * x * y + c[3].1 * (1 - x) * y)
                    places.append(jet(p.0, p.1).p)
                }
            }
            func at(_ i: Int, _ j: Int) -> Int { first + j * (q + 1) + i }
            for j in 0..<q { for i in 0..<q { faces.append([at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]) } }
        }
        return (places, faces, creases)
    }

    /// A grid's rim point read off its own curve, so neighbours meet there.
    private func edgePoint(_ i: Int, _ j: Int, _ n: Int) -> Vec3? {
        func on(_ side: Int, _ k: Int) -> Vec3? {
            sides[side].collapsed ? nil : sides[side].read.point(sides[side].read.s(atShare: Double(k) / Double(n)))
        }
        if j == 0 { return on(0, i) }
        if i == n { return on(1, j) }
        if j == n { return on(2, n - i) }
        if i == 0 { return on(3, n - j) }
        return nil
    }
}

extension SkinRead {
    /// The place whose curve is `x` of the way along this side's own part of
    /// it: the same point for every surface that shares the part.
    func s(atShare x: Double) -> Double {
        let y = flip ? 1 - x : x
        let pre = match?.inverse(y) ?? y
        return flip ? 1 - pre : pre
    }
}

extension ModelerBody {

    /// Turns surfaces into one smooth object, `density` faces along each
    /// edge (4 to 32, rounded to a multiple of 4), its smooth surface through
    /// theirs. The surfaces go; their curves stay. Returns the cage's id.
    @discardableResult
    public mutating func smoothSkins(_ ids: [Int], density: Int = 8) throws -> Int {
        var members = Set(ids)
        for m in (skinJoins ?? [:]).values where !members.isDisjoint(with: m) { members.formUnion(m) }
        guard !members.isEmpty else { throw skinRefusal("say which surfaces to make smooth") }
        let solved = try solvedSkins()
        let list = members.sorted()
        for id in list {
            guard let s = solved[id] else { throw skinRefusal("there is no surface \(id)") }
            guard s.region == nil else { throw skinRefusal("surface \(id) is trimmed, and a cut edge has no grid to follow; make it smooth before trimming it") }
        }
        let n = min(32, max(4, (density + 2) / 4 * 4))
        let size = list.compactMap { solved[$0]?.size }.max() ?? 1
        // Which way each faces, as the join turned it.
        let sewn = Dictionary(skinMeshes(detail: .coarse)) { a, _ in a }

        var points: [Vec3] = []
        var cell: [[Int]: [Int]] = [:]
        let near = 2e-4 * size
        func weld(_ p: Vec3) -> Int {
            let c = [p.x, p.y, p.z].map { Int(($0 / near).rounded(.down)) }
            for x in -1...1 { for y in -1...1 { for z in -1...1 {
                for i in cell[[c[0] + x, c[1] + y, c[2] + z]] ?? [] where (points[i] - p).length <= near { return i }
            } } }
            points.append(p)
            cell[c, default: []].append(points.count - 1)
            return points.count - 1
        }
        var faces: [[Int]] = []
        var sharp = Set<ModelerCage.EdgeKey>()
        for id in list {
            guard let s = solved[id], let m = sewn[id] else { continue }
            let q = s.quads(n)
            let to = q.places.map(weld)
            // The triangles' own facing says whether the join turned it over.
            let (ca, cb) = ModelerSkinSolved.centre(s.domain)
            let mid = s.jet(ca, cb)
            let close = m.positions.indices.min { (m.positions[$0] - mid.p).length < (m.positions[$1] - mid.p).length } ?? 0
            let over = m.normals.indices.contains(close) && m.normals[close].dot(mid.a.cross(mid.b)) < 0
            for f in q.faces {
                var row: [Int] = []
                for i in f.map({ to[$0] }) where row.last != i { row.append(i) }
                if row.count > 1, row.first == row.last { row.removeLast() }
                if row.count >= 3, Set(row).count == row.count { faces.append(over ? row.reversed() : row) }
            }
            for (a, b) in q.creases where to[a] != to[b] { sharp.insert(.init(to[a], to[b])) }
        }
        // Sharp where two faces meet at a seam that is an angle.
        var beside: [ModelerCage.EdgeKey: [Int]] = [:]
        for (k, f) in faces.enumerated() { for i in f.indices { beside[.init(f[i], f[(i + 1) % f.count]), default: []].append(k) } }
        let touching = skinSeams().filter { $0.angle > 2 && members.isSuperset(of: $0.surfaces) }
        for seam in touching {
            guard case .path(let p) = seam.curve, let path = paths?[p], let c = ModelerSkinCurve(path) else { continue }
            let line = (0...(n * 4)).map { c.point(Double($0) / Double(n * 4)) }
            let reach = c.length / Double(n) * 0.2
            func on(_ p: Vec3) -> Bool { zip(line, line.dropFirst()).contains { ModelerSkinCurve.gap(p, $0, $1) < min(reach, 1e-3 * size) } }
            for (e, f) in beside where f.count == 2 && on(points[e.a]) && on(points[e.b]) && (points[e.a] - points[e.b]).length < c.length / Double(n) * 1.6 {
                sharp.insert(e)
            }
        }
        // Points moved until the smooth surface lands on the surfaces.
        let rim = Set(beside.filter { $0.value.count == 1 }.keys)
        var lines = [[Int]](repeating: [], count: points.count), spokes = lines, across = lines, around = [Int](repeating: 0, count: points.count)
        // In one order every time: a point's neighbours are summed below, and
        // in a dictionary's own order the same surfaces came out a last
        // digit apart from one launch to the next.
        func inOrder(_ keys: some Sequence<ModelerCage.EdgeKey>) -> [ModelerCage.EdgeKey] {
            keys.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
        }
        for e in inOrder(beside.keys) {
            spokes[e.a].append(e.b)
            spokes[e.b].append(e.a)
            if rim.contains(e) || sharp.contains(e) {
                lines[e.a].append(e.b)
                lines[e.b].append(e.a)
            }
        }
        for f in faces { for (i, p) in f.enumerated() {
            around[p] += 1
            if f.count == 4 { across[p].append(f[(i + 2) % 4]) } else { across[p] += [f[(i + 1) % f.count], f[(i + 2) % f.count]] }
        } }
        let target = points
        for _ in 0..<60 {
            var next = points
            for i in points.indices {
                let p = points[i]
                let lands: Vec3
                if lines[i].count > 2 || around[i] == 1 {
                    lands = p
                } else if lines[i].count == 2 {
                    lands = (p * 4 + points[lines[i][0]] + points[lines[i][1]]) / 6
                } else {
                    let v = Double(spokes[i].count)
                    let e = spokes[i].reduce(Vec3.zero) { $0 + points[$1] } / v
                    let f = across[i].reduce(Vec3.zero) { $0 + points[$1] } / Double(max(1, across[i].count))
                    lands = (p * v + e * 4 + f) / (v + 5)
                }
                next[i] = p + (target[i] - lands) * 1.6
            }
            points = next
        }
        var cage = ModelerCage(points: points, faces: faces)
        for e in inOrder(sharp) { cage.setCrease(e, 1) }
        let saved = self
        do {
            // What they were cut along and how thick they were stay with it.
            let held = ((skinJoins ?? [:]).filter { !members.isDisjoint(with: $0.value) }.map(\.key) + list).sorted()
            if held.contains(where: { finishes?[$0]?.blends != nil }) { throw skinRefusal("an edge of these is softened between two surfaces, which a smooth object has no place for; take it off first") }
            moveFinish(from: held, to: -1)
            // Anything left made from them keeps them.
            var left = list
            while !left.isEmpty {
                guard let k = left.firstIndex(where: { id in !(skins ?? [:]).values.contains { $0.surfaces.contains(id) } }) else {
                    throw skinRefusal("another surface is made from one of these; make them smooth together")
                }
                try removeSkin(left.remove(at: k))
            }
            let made = try addCage(cage)
            moveFinish(from: [-1], to: made)
            return made
        } catch {
            self = saved
            throw error
        }
    }
}
