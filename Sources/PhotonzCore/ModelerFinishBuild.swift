import Foundation

// MARK: - A cut piece drawn: its face, its rolled edges and its thickness
//
// The face is the sheet as it is. Along a cut the edge rolls from the face
// down into the gap, and the wall of the gap stands square to the surface at
// the curve, half the gap from it: that is what makes the gap one width from
// end to end and from top to bottom, however the body bends. With a thickness
// the same face is drawn again behind, the other way round, and every open
// edge is closed between the two.

extension ModelerFinisher {

    struct Builder {
        /// The top of one gap wall, between two places on it.
        struct Wall { var a: Vec3, b: Vec3, facing: Vec3, cut: Int, onLeft: Bool, piece = 0 }
        struct Made {
            var mesh = ModelerSkinMesh()
            var owner: [Int] = []
            var closed = false
            var walls: [Wall] = []
        }
        typealias Corner = (p: Vec3, n: Vec3)

        let sheet: ModelerSheet
        let cuts: [Int: ModelerFinish.Cut]
        let thickness: Double?
        let detail: ModelerDetail

        func build(_ piece: [Int]) throws -> Made {
            var out = Made()
            let thick = abs(thickness ?? 0), outward = (thickness ?? 0) < 0
            let tris = piece.map { sheet.triangles[$0] }
            let size = max(sheet.extent, 1e-9)

            // Which way each place is carried to lie `1` off every face there.
            var lit: [Int: [Vec3]] = [:]
            for t in tris { for c in [t.0, t.1, t.2] {
                let p = sheet.place[c], n = sheet.normals[c]
                if lit[p]?.contains(where: { $0.dot(n) > 0.99995 }) != true { lit[p, default: []].append(n) }
            } }
            let off = lit.mapValues(Self.offset)
            if thick > 0 { try check(tris, off, thick, outward: outward, size: size) }
            func front(_ p: Int) -> Vec3 { outward ? sheet.at[p] + (off[p] ?? .zero) * thick : sheet.at[p] }
            func back(_ p: Int) -> Vec3 { outward ? sheet.at[p] : sheet.at[p] - (off[p] ?? .zero) * thick }

            func add(_ p: Vec3, _ n: Vec3, _ uv: (Double, Double)) -> Int {
                out.mesh.positions.append(p)
                out.mesh.normals.append(n)
                out.mesh.uvs.append(uv)
                return out.mesh.positions.count - 1
            }
            func tri(_ a: Int, _ b: Int, _ c: Int, _ o: Int) {
                let m = out.mesh.positions
                guard m[a] != m[b], m[b] != m[c], m[c] != m[a] else { return }
                out.mesh.triangles.append((a, b, c))
                out.owner.append(o)
            }

            // The face, and behind it its back.
            var faces: [Int: Int] = [:], backs: [Int: Int] = [:]
            for (i, t) in zip(piece, tris) {
                func corner(_ c: Int) -> Int {
                    if let k = faces[c] { return k }
                    let k = add(front(sheet.place[c]), sheet.normals[c], sheet.uvs[c])
                    faces[c] = k
                    return k
                }
                tri(corner(t.0), corner(t.1), corner(t.2), sheet.owner[i])
                guard thick > 0 else { continue }
                func behind(_ c: Int) -> Int {
                    if let k = backs[c] { return k }
                    let k = add(back(sheet.place[c]), sheet.normals[c] * -1, sheet.uvs[c])
                    backs[c] = k
                    return k
                }
                tri(behind(t.0), behind(t.2), behind(t.1), sheet.owner[i])
            }

            // Its open edges.
            var open: [UInt64: (Int, Int, Int)] = [:]
            for (i, t) in zip(piece, tris) { for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
                let k = ModelerSheet.key(sheet.place[a], sheet.place[b])
                if open[k] != nil { open[k] = nil } else { open[k] = (a, b, i) }
            } }
            let sides = open.sorted { $0.key < $1.key }
            func isCut(_ k: UInt64) -> Bool { sheet.cutSides.contains(k) }
            func facing(_ p: Int) -> Vec3 { (lit[p] ?? []).reduce(Vec3.zero) { $0 + $1 }.normalized }

            // A column of corners at each place on a cut, from the face down
            // the roll and the wall (and back to the sheet's back).
            var columns: [Int: [[Int]]] = [:]
            var walls: [Int: Vec3] = [:]
            func column(_ p: Int, _ c: Int) throws -> [[Int]] {
                if let k = columns[p] { return k }
                guard let r = sheet.rim[p], let cut = cuts[r.cut] else { return [] }
                let made = try section(front(p), facing(p), r, cut, back: thick > 0 ? back(p) : nil, thick,
                                       // A roll far finer than the body is seen at needs few steps.
                                       steps: detail.maxAngle > 0.1 || cut.roll < 1e-3 * size ? 4 : 8)
                walls[p] = made.top
                let uv = sheet.uvs[c]
                let k = made.spans.map { span in span.map { add($0.p, $0.n, uv) } }
                columns[p] = k
                return k
            }
            func strip(_ a: [[Int]], _ b: [[Int]], _ o: Int) {
                for (x, y) in zip(a, b) {
                    for k in 0..<max(0, min(x.count, y.count) - 1) {
                        tri(y[k], x[k], x[k + 1], o)
                        tri(y[k], x[k + 1], y[k + 1], o)
                    }
                }
            }
            var starts: [Int: Int] = [:], ends: [Int: Int] = [:]
            for (k, e) in sides where isCut(k) {
                let (p, q) = (sheet.place[e.0], sheet.place[e.1]), o = sheet.owner[e.2]
                let (x, y) = (try column(p, e.0), try column(q, e.1))
                strip(x, y, o)
                starts[p] = o
                ends[q] = o
                if let a = walls[p], let b = walls[q], let r = sheet.rim[p], let s = sheet.rim[q], r.cut == s.cut {
                    out.walls.append(Wall(a: a, b: b, facing: r.facing, cut: r.cut, onLeft: r.onLeft))
                    out.mesh.edgeLines.append([a, b])
                }
            }
            if thick > 0 {
                // Where a cut runs out at the body's own edge, its section is
                // filled across.
                func cap(_ p: Int, _ o: Int, flip: Bool) {
                    guard let spans = columns[p] else { return }
                    let ring = spans.flatMap { $0 }.map { out.mesh.positions[$0] }
                    guard let hub = ring.last, ring.count > 2 else { return }
                    for (a, b) in zip(ring, ring.dropFirst()) {
                        let n = (b - a).cross(hub - a) * (flip ? -1 : 1)
                        guard n.length > 0 else { continue }
                        let ids = [a, b, hub].map { add($0, n.normalized, (0, 0)) }
                        if flip { tri(ids[1], ids[0], ids[2], o) } else { tri(ids[0], ids[1], ids[2], o) }
                    }
                }
                for p in ends.keys.sorted() where starts[p] == nil { cap(p, ends[p] ?? 0, flip: false) }
                for p in starts.keys.sorted() where ends[p] == nil { cap(p, starts[p] ?? 0, flip: true) }
                // The body's own edges: a straight band front to back.
                var out2: [Int: [Vec3]] = [:]
                func outside(_ a: Int, _ b: Int) -> Vec3 {
                    let (p, q) = (sheet.place[a], sheet.place[b])
                    return (sheet.at[q] - sheet.at[p]).cross(sheet.normals[a] + sheet.normals[b]).normalized
                }
                for (k, e) in sides where !isCut(k) {
                    let n = outside(e.0, e.1)
                    out2[sheet.place[e.0], default: []].append(n)
                    out2[sheet.place[e.1], default: []].append(n)
                }
                for (k, e) in sides where !isCut(k) {
                    let n = outside(e.0, e.1)
                    func band(_ c: Int) -> [[Int]] {
                        let p = sheet.place[c]
                        let all = (out2[p] ?? []).reduce(Vec3.zero) { $0 + $1 }.normalized
                        let m = all.dot(n) > 0.86 ? all : n
                        return [[add(front(p), m, (0, 0)), add(back(p), m, (0, 0))]]
                    }
                    strip(band(e.0), band(e.1), sheet.owner[e.2])
                    out.mesh.edgeLines.append([back(sheet.place[e.0]), back(sheet.place[e.1])])
                }
            }
            out.closed = ModelerBody.measured(0, [0], [0: out.mesh]).closed
            out.mesh.edgeLines = Self.joined(out.mesh.edgeLines)
            return out
        }

        // MARK: The edge of a gap

        /// The edge at one place on a cut: the roll, the wall, and (with a
        /// thickness) the way back behind it.
        private func section(_ q: Vec3, _ m: Vec3, _ r: ModelerSheet.Rim, _ cut: ModelerFinish.Cut, back: Vec3?, _ thick: Double, steps: Int) throws
            -> (spans: [[Corner]], top: Vec3) {
            let n = r.facing, long = max(r.toward.length, 1e-9), b = r.toward * (1 / long)
            let w = q - r.curve
            var u = w - n * w.dot(n)
            u = u.length > 1e-12 ? u.normalized : b * -1
            let half = cut.gap / 2 * long
            let depth = back == nil ? cut.depth : thick
            var arc: [Corner] = []
            var apex = q, end = q
            let bx = -b.dot(u), s = bx > 1e-6 ? (w.dot(u) - half) / bx : 0
            if cut.roll > 0, s > 1e-9 {
                apex = q + b * s
                end = apex - n * (s / long)
                let turn = ModelerCurveSampler.angle(b, n * -1), k = cos(turn / 2)
                for i in 0...steps {
                    let t = Double(i) / Double(steps)
                    let (x, y, z) = ((1 - t) * (1 - t), 2 * t * (1 - t) * k, t * t)
                    let p = (q * x + apex * y + end * z) * (1 / (x + y + z))
                    let d = ((apex - q) * ((1 - t) * (1 - t) * k) + (end - q) * (t * (1 - t)) + (end - apex) * (t * t * k)).normalized
                    let f = i == 0 ? m : (u * d.dot(n) - n * d.dot(u)).normalized
                    arc.append((i == 0 ? q : i == steps ? end : p, f))
                }
            } else {
                arc = [Corner](repeating: (q, m), count: steps + 1)
            }
            let turned = (apex - end).length
            if let back {
                guard turned <= thick * (1 + 1e-9) else {
                    throw skinRefusal("the edges roll \(Self.mm(cut.roll)) but the sheet is \(Self.mm(thick)) thick: roll them less, or make it thicker")
                }
                let foot = apex - n * thick
                return ([arc, [(end, u * -1), (foot, u * -1)], [(foot, m * -1), (back, m * -1)]], end)
            }
            let foot = depth > turned ? apex - n * depth : end
            return ([arc, [(end, u * -1), (foot, u * -1)]], end)
        }

        static func mm(_ v: Double) -> String { String(format: "%g mm", (v * 100_000).rounded() / 100) }

        // MARK: Thickness

        /// The way that lies 1 off every face meeting at a place.
        static func offset(_ lit: [Vec3]) -> Vec3 {
            guard lit.count > 1 else { return lit.first ?? .zero }
            var x = Vec3.zero
            for _ in 0..<200 { for n in lit { x = x + n * (1 - n.dot(x)) } }
            // A crease folded nearly shut would throw its corner far out.
            return x.length > 4 ? x.normalized * 4 : x
        }

        /// Refuses a thickness the body bends too tightly for, saying where.
        private func check(_ tris: [(Int, Int, Int)], _ off: [Int: Vec3], _ thick: Double, outward: Bool, size: Double) throws {
            var worst = (0.0, Vec3.zero)
            for t in tris { for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
                let (p, q) = (sheet.place[a], sheet.place[b]), d = sheet.at[q] - sheet.at[p], l = d.length
                guard l > 1e-4 * size else { continue }
                let bend = ((off[q] ?? .zero) - (off[p] ?? .zero)).dot(d) / (l * l) * (outward ? -1 : 1)
                if bend > worst.0 { worst = (bend, (sheet.at[p] + sheet.at[q]) * 0.5) }
            } }
            guard worst.0 * thick < 1 else {
                let at = worst.1
                let place = String(format: "%.3g, %.3g, %.3g", at.x, at.y, at.z)
                throw skinRefusal("\(Self.mm(thick)) is thicker than the body bends: at \(place) it turns within \(Self.mm(1 / worst.0)), so it takes less than that \(outward ? "outward" : "inward")")
            }
        }

        /// Short lines that meet end to end, as long ones.
        static func joined(_ lines: [[Vec3]]) -> [[Vec3]] {
            var starts: [Vec3: Int] = [:]
            for (i, l) in lines.enumerated() where l.count > 1 { if let a = l.first { starts[a] = i } }
            let ends = Set(lines.compactMap(\.last))
            var used = [Bool](repeating: false, count: lines.count)
            var out: [[Vec3]] = []
            let order = lines.indices.sorted { a, b in
                let (x, y) = (lines[a].first.map(ends.contains) ?? false, lines[b].first.map(ends.contains) ?? false)
                return x == y ? a < b : !x
            }
            for i in order where !used[i] && lines[i].count > 1 {
                used[i] = true
                var run = lines[i]
                while let e = run.last, let k = starts[e], !used[k] {
                    used[k] = true
                    run += lines[k].dropFirst()
                }
                out.append(run)
            }
            return out
        }
    }
}
