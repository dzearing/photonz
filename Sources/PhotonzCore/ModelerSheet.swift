import Foundation

// MARK: - A drawn surface that can be cut
//
// Every smooth thing the modeler draws (a surface from curves, a smooth
// object, a swept body) ends as triangles lit by the surface's own facing. A
// sheet is those triangles ready to be cut: corners at one place known to be
// one place, so a cut stays closed across a crease, made finer near a curve
// without moving the surface, and clipped where the distance to the curve is
// what was asked. The distance is measured to the curve itself, never to the
// triangles, so a gap is as wide as it was typed however the body was cut
// into triangles.

struct ModelerSheet: Sendable {
    var positions: [Vec3] = []
    var normals: [Vec3] = []
    var uvs: [(Double, Double)] = []
    /// Which place each corner is at; a crease has several corners there.
    var place: [Int] = []
    var triangles: [(Int, Int, Int)] = []
    /// What each triangle was drawn as part of (a surface's id in a join).
    var owner: [Int] = []
    /// Where each place is.
    var at: [Vec3] = []
    /// Places a cut left on its edge: which cut, and the way from it to the
    /// curve (longer than one at a corner, where two edges meet in a mitre).
    var rim: [Int: Rim] = [:]
    /// The edges along those cuts, by their two places: an edge of the body's
    /// own may run between two cuts as well.
    var cutSides = Set<UInt64>()

    struct Rim: Sendable {
        var cut: Int
        var toward: Vec3
        /// The curve's own nearest place, and the surface's facing there.
        var curve: Vec3
        var facing: Vec3
        /// How far along its curve, and on which side of it.
        var t: Double
        var onLeft: Bool
    }

    var isEmpty: Bool { triangles.isEmpty }

    // MARK: Making one

    mutating func add(positions p: [Vec3], normals n: [Vec3], uvs u: [(Double, Double)], triangles t: [(Int, Int, Int)], owner id: Int) {
        let base = positions.count
        positions += p
        normals += n
        uvs += u.isEmpty ? p.map { ($0.x + $0.z, $0.y) } : u
        triangles += t.map { (base + $0.0, base + $0.1, base + $0.2) }
        owner += [Int](repeating: id, count: t.count)
    }

    /// Corners at one place found to be one place.
    mutating func weld() {
        let size = max(extent, 1e-9), near = 1e-8 * size
        var found: [Cell: [Int]] = [:]
        place = []
        place.reserveCapacity(positions.count)
        at = []
        for p in positions {
            let c = Cell(p, near * 4)
            var hit: Int?
            search: for x in -1...1 { for y in -1...1 { for z in -1...1 {
                for i in found[Cell(x: c.x + x, y: c.y + y, z: c.z + z)] ?? [] where (at[i] - p).length <= near {
                    hit = i
                    break search
                }
            } } }
            if let hit { place.append(hit); continue }
            found[c, default: []].append(at.count)
            place.append(at.count)
            at.append(p)
        }
        // A triangle drawn to a point is none.
        var kept: [(Int, Int, Int)] = [], whose: [Int] = []
        for (i, t) in triangles.enumerated() where place[t.0] != place[t.1] && place[t.1] != place[t.2] && place[t.2] != place[t.0] {
            kept.append(t)
            whose.append(owner[i])
        }
        (triangles, owner) = (kept, whose)
    }

    struct Cell: Hashable {
        var x: Int, y: Int, z: Int
        init(x: Int, y: Int, z: Int) { (self.x, self.y, self.z) = (x, y, z) }
        init(_ p: Vec3, _ size: Double) {
            self.init(x: Int((p.x / size).rounded(.down)), y: Int((p.y / size).rounded(.down)), z: Int((p.z / size).rounded(.down)))
        }
    }

    var box: (lo: Vec3, hi: Vec3) {
        var lo = positions.first ?? .zero, hi = lo
        for p in positions {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (lo, hi)
    }
    var extent: Double { let b = box; return (b.hi - b.lo).length }

    static func key(_ a: Int, _ b: Int) -> UInt64 {
        a < b ? UInt64(a) << 32 | UInt64(b) : UInt64(b) << 32 | UInt64(a)
    }

    private func edges(_ t: (Int, Int, Int)) -> [(Int, Int)] { [(t.0, t.1), (t.1, t.2), (t.2, t.0)] }

    // MARK: Finer near a curve

    /// Triangles near `field` halved until none there is longer than `step`,
    /// growing back to the surface's own with distance. New corners lie on
    /// the curve the surface's facing describes between the two they halve,
    /// so a finer sheet is a truer one, never a different one.
    mutating func refine(near field: ModelerCutField, step: Double) {
        // Distances are only wanted near it: a triangle further off than it is
        // long is left as it is, so no place looks further than that. Places
        // already made fine beside other cuts are then asked next to nothing.
        var far: [Double] = [], long = [Double](repeating: 0, count: at.count)
        for t in triangles {
            let (a, b, c) = (place[t.0], place[t.1], place[t.2])
            let l = max((at[a] - at[b]).length, (at[b] - at[c]).length, (at[c] - at[a]).length)
            for p in [a, b, c] where l > long[p] { long[p] = l }
        }
        func reach(_ i: Int, _ l: Double) -> Double {
            guard field.oneSided || l > step else { return .infinity }
            let h = field.nearest(at[i], facing: nil, within: field.oneSided ? .infinity : l / 0.6)
            return (field.oneSided ? h?.d : h?.f) ?? .infinity
        }
        far = at.indices.map { reach($0, long[$0]) }
        for _ in 0..<28 {
            var middle: [UInt64: (Int, Int)] = [:]   // the edge, by places, and its corners
            var longest = 0.0
            for t in triangles {
                let (a, b, c) = (place[t.0], place[t.1], place[t.2])
                let (x, y, z) = ((at[a] - at[b]).length, (at[b] - at[c]).length, (at[c] - at[a]).length)
                let side = x >= y && x >= z ? (t.0, t.1, x) : y >= z ? (t.1, t.2, y) : (t.2, t.0, z)
                guard side.2 > step * 1.0001, side.2 > 0.6 * min(far[a], far[b], far[c]) * 1.0001 else { continue }
                middle[Self.key(place[side.0], place[side.1])] = (side.0, side.1)
                longest = max(longest, side.2)
            }
            if middle.isEmpty { return }
            halve(middle.mapValues { _ in 0 })
            // No side beside a new place is longer than the longest halved
            // triangle's.
            for i in far.count..<at.count { far.append(reach(i, longest)) }
        }
    }

    /// Halves every edge named (by its places).
    private mutating func halve(_ marked: [UInt64: Int]) {
        // An edge whose two sides are lit alike is bent as the facing says;
        // one along a crease is halved straight, so both sides agree.
        var lit: [UInt64: (Int, Int)] = [:]
        var creased = Set<UInt64>()
        for t in triangles {
            for (a, b) in edges(t) {
                let k = Self.key(place[a], place[b])
                guard marked[k] != nil else { continue }
                let (x, y) = place[a] < place[b] ? (a, b) : (b, a)
                if let o = lit[k] {
                    if (normals[o.0] - normals[x]).length > 1e-3 || (normals[o.1] - normals[y]).length > 1e-3 { creased.insert(k) }
                } else { lit[k] = (x, y) }
            }
        }
        var spot: [UInt64: Int] = [:]
        for k in lit.keys.sorted() {
            guard let (x, y) = lit[k] else { continue }
            let p = positions[x], q = positions[y], d = q - p
            var m = (p + q) * 0.5
            if !creased.contains(k) {
                let tp = d - normals[x] * d.dot(normals[x]), tq = d - normals[y] * d.dot(normals[y])
                let bow = (tp - tq) * 0.125
                if bow.length < 0.12 * d.length { m = m + bow }
            }
            spot[k] = at.count
            at.append(m)
        }
        struct Pair: Hashable { var a: Int, b: Int }
        var corner: [Pair: Int] = [:]
        func mid(_ a: Int, _ b: Int, _ s: Int) -> Int {
            let key = a < b ? Pair(a: a, b: b) : Pair(a: b, b: a)
            if let c = corner[key] { return c }
            positions.append(at[s])
            normals.append((normals[a] + normals[b]).normalized)
            uvs.append(((uvs[a].0 + uvs[b].0) / 2, (uvs[a].1 + uvs[b].1) / 2))
            place.append(s)
            corner[key] = positions.count - 1
            return positions.count - 1
        }
        var out: [(Int, Int, Int)] = [], whose: [Int] = []
        out.reserveCapacity(triangles.count + marked.count * 2)
        func split(_ t: (Int, Int, Int), _ o: Int) {
            // The longest marked side first, so what is left stays fat.
            var best: (Int, Int, Int, Int, Double)?
            for (a, b, c) in [(t.0, t.1, t.2), (t.1, t.2, t.0), (t.2, t.0, t.1)] {
                guard let s = spot[Self.key(place[a], place[b])] else { continue }
                let l = (at[place[a]] - at[place[b]]).length
                if best.map({ l > $0.4 }) ?? true { best = (a, b, c, s, l) }
            }
            guard let (a, b, c, s, _) = best else {
                out.append(t)
                whose.append(o)
                return
            }
            let m = mid(a, b, s)
            split((a, m, c), o)
            split((m, b, c), o)
        }
        for (i, t) in triangles.enumerated() { split(t, owner[i]) }
        (triangles, owner) = (out, whose)
    }

    // MARK: Clipping

    /// What is left where `field` is farther than its width, the new edge
    /// exactly that far from the curve.
    mutating func clip(by field: ModelerCutField, step: Double) {
        let wide = field.oneSided ? .infinity : step * 4 + field.widest
        var f = at.map { _ in Double.infinity }
        var hit = [Int: ModelerCutField.Hit]()
        // Read with each place's own facing, so the far side of something
        // thin is not cut by a curve on the near side.
        var facing = [Vec3](repeating: .zero, count: at.count)
        for i in positions.indices { facing[place[i]] = facing[place[i]] + normals[i] }
        for i in at.indices {
            guard let h = field.nearest(at[i], facing: facing[i].normalized, within: wide) else { continue }
            f[i] = h.f
            hit[i] = h
        }
        // A corner all but on the edge is put on it: no slivers.
        for i in at.indices where abs(f[i]) < 0.12 * step {
            guard let h = hit[i], h.way.length > 0 else { continue }
            at[i] = field.oneSided ? at[i] + h.way : at[i] + h.way.normalized * f[i]
            f[i] = 0
        }
        for i in positions.indices where f[place[i]] == 0 { positions[i] = at[place[i]] }

        var crossing: [UInt64: (Int, Double)] = [:]
        func cross(_ a: Int, _ b: Int) -> (Int, Double) {
            // From the lower place, so both sides find the same point.
            let (x, y) = a < b ? (a, b) : (b, a)
            if let c = crossing[Self.key(a, b)] { return c }
            let n = (facing[x] + facing[y]).normalized
            var (lo, hi) = (0.0, 1.0)
            let rising = f[y] > f[x]
            for _ in 0..<26 {
                let m = (lo + hi) / 2
                let v = field.nearest(at[x] + (at[y] - at[x]) * m, facing: n, within: .infinity)?.f ?? .infinity
                if (v > 0) == rising { hi = m } else { lo = m }
            }
            let s = (lo + hi) / 2
            at.append(at[x] + (at[y] - at[x]) * s)
            facing.append(n)
            f.append(0)
            crossing[Self.key(a, b)] = (at.count - 1, s)
            return (at.count - 1, s)
        }
        struct Pair: Hashable { var a: Int, b: Int }
        var corner: [Pair: Int] = [:]
        func cut(_ a: Int, _ b: Int) -> Int {
            let (x, y) = place[a] < place[b] ? (a, b) : (b, a)
            if let c = corner[Pair(a: x, b: y)] { return c }
            let (p, s) = cross(place[a], place[b])
            positions.append(at[p])
            normals.append((normals[x] * (1 - s) + normals[y] * s).normalized)
            uvs.append((uvs[x].0 * (1 - s) + uvs[y].0 * s, uvs[x].1 * (1 - s) + uvs[y].1 * s))
            place.append(p)
            corner[Pair(a: x, b: y)] = positions.count - 1
            return positions.count - 1
        }
        var out: [(Int, Int, Int)] = [], whose: [Int] = []
        for (i, t) in triangles.enumerated() {
            let v = [t.0, t.1, t.2], s = v.map { f[place[$0]] }
            if s.allSatisfy({ $0 >= 0 }) {
                // Lying wholly on the edge with the gap inside it: gone.
                if s.allSatisfy({ $0 == 0 }) {
                    let m = (at[place[v[0]]] + at[place[v[1]]] + at[place[v[2]]]) * (1.0 / 3)
                    if (field.nearest(m, facing: nil, within: .infinity)?.f ?? 1) < 0 { continue }
                }
                out.append(t)
                whose.append(owner[i])
                continue
            }
            if s.allSatisfy({ $0 <= 0 }) { continue }
            var poly: [Int] = []
            for k in 0..<3 {
                let (a, b) = (v[k], v[(k + 1) % 3]), (fa, fb) = (s[k], s[(k + 1) % 3])
                if fa >= 0 { poly.append(a) }
                if (fa > 0 && fb < 0) || (fa < 0 && fb > 0) { poly.append(cut(a, b)) }
            }
            guard poly.count >= 3 else { continue }
            if poly.count == 4, (positions[poly[0]] - positions[poly[2]]).length > (positions[poly[1]] - positions[poly[3]]).length {
                poly = [poly[1], poly[2], poly[3], poly[0]]
            }
            for k in 1..<(poly.count - 1) {
                out.append((poly[0], poly[k], poly[k + 1]))
                whose.append(owner[i])
            }
        }
        (triangles, owner) = (out, whose)
        for i in at.indices where f[i] == 0 {
            guard let h = field.nearest(at[i], facing: facing[i].normalized, within: .infinity) else { continue }
            let n = facing[i].normalized
            rim[i] = Rim(cut: h.cut, toward: field.oneSided ? h.left : (h.way - n * n.dot(h.way)).normalized, curve: at[i] + h.way, facing: h.facing, t: h.t, onLeft: h.onLeft)
        }
        for (k, (a, b, _)) in openSides() where rim[place[a]] != nil && rim[place[b]] != nil {
            let m = (at[place[a]] + at[place[b]]) * 0.5
            if abs(field.nearest(m, facing: nil, within: .infinity)?.f ?? .infinity) < 0.3 * step { cutSides.insert(k) }
        }
        squareCorners(field)
    }

    /// Where the edge turns a sharp corner the clip cut it short between two
    /// corners of a triangle: a place is put at the corner itself.
    private mutating func squareCorners(_ field: ModelerCutField) {
        var facing = [Vec3](repeating: .zero, count: at.count)
        for i in positions.indices { facing[place[i]] = facing[place[i]] + normals[i] }
        let sides = openSides()
        var fix: [UInt64: Vec3] = [:]
        var toward: [UInt64: Vec3] = [:]
        for (k, (a, b, _)) in sides where cutSides.contains(k) {
            guard let x = rim[place[a]], let y = rim[place[b]], x.cut == y.cut else { continue }
            let turn = x.toward.dot(y.toward)
            guard turn < 0.94, turn > -0.8 else { continue }
            let p = at[place[a]], q = at[place[b]], n = (facing[place[a]] + facing[place[b]]).normalized
            // Where the two straight edges meet, in the surface.
            let dx = n.cross(x.toward).normalized, dy = n.cross(y.toward).normalized
            let den = dx.cross(dy).dot(n)
            guard abs(den) > 0.1 else { continue }
            let s = (q - p).cross(dy).dot(n) / den
            let m = p + dx * s
            guard (m - p).length < 2 * (q - p).length, (m - q).length < 2 * (q - p).length,
                  abs(field.nearest(m, facing: nil, within: .infinity)?.f ?? 1) < 0.05 * (q - p).length else { continue }
            fix[k] = m
            toward[k] = (x.toward + y.toward) * (1 / (1 + turn))
        }
        guard !fix.isEmpty else { return }
        var out: [(Int, Int, Int)] = [], whose: [Int] = []
        for (i, t) in triangles.enumerated() {
            guard let e = edges(t).first(where: { fix[Self.key(place[$0.0], place[$0.1])] != nil }) else {
                out.append(t)
                whose.append(owner[i])
                continue
            }
            let k = Self.key(place[e.0], place[e.1]), c = [t.0, t.1, t.2].first { $0 != e.0 && $0 != e.1 } ?? t.0
            guard let m = fix[k] else { continue }
            at.append(m)
            positions.append(m)
            normals.append((normals[e.0] + normals[e.1]).normalized)
            uvs.append(((uvs[e.0].0 + uvs[e.1].0) / 2, (uvs[e.0].1 + uvs[e.1].1) / 2))
            place.append(at.count - 1)
            if let x = rim[place[e.0]], let y = rim[place[e.1]], let way = toward[k] {
                let far = field.nearest(m, facing: nil, within: .infinity)?.d ?? 0
                rim[at.count - 1] = Rim(cut: x.cut, toward: way, curve: m + way * far, facing: (x.facing + y.facing).normalized,
                                        t: (x.t + y.t) / 2, onLeft: x.onLeft)
            }
            let mid = positions.count - 1
            cutSides.remove(k)
            cutSides.insert(Self.key(place[e.0], place[mid]))
            cutSides.insert(Self.key(place[mid], place[e.1]))
            out.append((e.0, mid, c))
            out.append((mid, e.1, c))
            whose += [owner[i], owner[i]]
        }
        (triangles, owner) = (out, whose)
    }

    /// Edges only one triangle walks: by places, its corners and triangle.
    func openSides() -> [UInt64: (Int, Int, Int)] {
        var out: [UInt64: (Int, Int, Int)] = [:]
        for (i, t) in triangles.enumerated() {
            for (a, b) in edges(t) {
                let k = Self.key(place[a], place[b])
                if out[k] != nil { out[k] = nil } else { out[k] = (a, b, i) }
            }
        }
        return out
    }

    // MARK: Fewer again

    /// Corners a cut added that say nothing the ones round them do not are
    /// taken out again, so a straight gap costs a few long triangles rather
    /// than thousands of small ones. Those numbered below `first` are the
    /// surface's own and stay. `edges`: points on a cut's edge go however few
    /// triangles meet there (a round's two edges are matched to each other
    /// point by point, and keep theirs).
    mutating func thin(keeping first: Int, offBy far: Double, turning: Double, edges: Bool = true) {
        var corners = [[Int]](repeating: [], count: at.count)
        for i in positions.indices { corners[place[i]].append(i) }
        var round = [[Int]](repeating: [], count: at.count)
        for (i, t) in triangles.enumerated() { for v in [t.0, t.1, t.2] { round[place[v]].append(i) } }
        var alive = [Bool](repeating: true, count: triangles.count)
        let least = cos(turning)
        func normal(_ t: (Int, Int, Int)) -> Vec3 {
            (positions[t.1] - positions[t.0]).cross(positions[t.2] - positions[t.0])
        }
        func v(_ t: (Int, Int, Int)) -> [Int] { [t.0, t.1, t.2] }
        for pass in 0..<6 {
            var took = 0
            for p in first..<at.count {
                // Every other one each time, so what stays is spread evenly.
                guard pass > 3 || (p ^ pass) & 1 == 0 else { continue }
                let mine = round[p].filter { alive[$0] }
                let used = Set(mine.flatMap { v(triangles[$0]) }.filter { place[$0] == p })
                // One on an edge often has only a triangle or two to its name.
                guard used.count == 1, let c = used.first, mine.count > (edges && rim[p] != nil ? 0 : 2) else { continue }
                // Its neighbours, and whether it is on an open edge.
                var seen: [Int: Int] = [:]
                for i in mine { for q in v(triangles[i]) where q != c { seen[q, default: 0] += 1 } }
                let open = seen.filter { $0.value == 1 }.map(\.key).sorted()
                let onRim = rim[p] != nil
                guard open.isEmpty != onRim, open.count == 0 || open.count == 2 else { continue }
                var to: [Int] = seen.keys.sorted()
                if onRim {
                    let (a, b) = (positions[open[0]], positions[open[1]]), d = b - a, l = d.dot(d)
                    guard l > 0, cutSides.contains(Self.key(p, place[open[0]])), cutSides.contains(Self.key(p, place[open[1]])), let ra = rim[place[open[0]]], let rb = rim[place[open[1]]], let r = rim[p],
                          ra.cut == r.cut, rb.cut == r.cut else { continue }
                    // One a hair from its neighbour may have stepped back past
                    // it, and goes whichever side it is on.
                    let hair = min((positions[c] - a).length, (positions[c] - b).length) < far
                    let s = min(max((positions[c] - a).dot(d) / l, 0), 1)
                    guard hair || (s > 0.02 && s < 0.98), (a + d * s - positions[c]).length < far,
                          (normals[open[0]] * (1 - s) + normals[open[1]] * s).normalized.dot(normals[c]) > least,
                          (ra.toward * (1 - s) + rb.toward * s).normalized.dot(r.toward.normalized) > least,
                          abs((ra.toward * (1 - s) + rb.toward * s).length - r.toward.length) < 0.02 else { continue }
                    to = open
                }
                to.sort { (positions[$0] - positions[c]).length < (positions[$1] - positions[c]).length }
                for q in to {
                    guard normals[q].dot(normals[c]) > cos(turning * 3) else { continue }
                    var good = true
                    var covers = false
                    var new: [(Int, (Int, Int, Int))] = []
                    for i in mine {
                        let t = triangles[i]
                        if v(t).contains(q) { continue }
                        let u = (t.0 == c ? q : t.0, t.1 == c ? q : t.1, t.2 == c ? q : t.2)
                        let n = normal(u), l = n.length
                        let longest = max((positions[u.0] - positions[u.1]).length, (positions[u.1] - positions[u.2]).length, (positions[u.2] - positions[u.0]).length)
                        guard l > 0.02 * longest * longest else { good = false; break }
                        let flat = n * (1 / l)
                        guard flat.dot(normals[c]) > 0.9, abs((positions[c] - positions[u.0]).dot(flat)) < far else { good = false; break }
                        // What is drawn there after is lit as it was.
                        let (a, b, e) = (positions[u.0], positions[u.1], positions[u.2]), x = positions[c]
                        let wa = (b - x).cross(e - x).dot(flat) / l, wb = (e - x).cross(a - x).dot(flat) / l, we = 1 - wa - wb
                        if wa > -1e-6, wb > -1e-6, we > -1e-6 {
                            covers = true
                            guard (normals[u.0] * wa + normals[u.1] * wb + normals[u.2] * we).normalized.dot(normals[c]) > least else { good = false; break }
                        }
                        new.append((i, u))
                    }
                    // Two triangles already sharing more than the one edge
                    // would be folded onto each other.
                    guard good, covers || onRim, !new.isEmpty || mine.count == 1 else { continue }
                    let ring = Set(seen.keys.map { place[$0] })
                    let shared = Set(round[place[q]].filter { alive[$0] }.flatMap { v(triangles[$0]) }.map { place[$0] }).intersection(ring).subtracting([place[q], p])
                    guard shared.count == (onRim ? 1 : 2) else { continue }
                    for i in mine where v(triangles[i]).contains(q) { alive[i] = false }
                    for (i, u) in new {
                        triangles[i] = u
                        round[place[q]].append(i)
                    }
                    if onRim { cutSides.insert(Self.key(place[open[0]], place[open[1]])) }
                    rim[p] = nil
                    took += 1
                    break
                }
            }
            if took == 0, pass > 1 { break }
        }
        var out: [(Int, Int, Int)] = [], whose: [Int] = []
        for i in triangles.indices where alive[i] { out.append(triangles[i]); whose.append(owner[i]) }
        (triangles, owner) = (out, whose)
    }

    // MARK: Pieces

    /// The sheet's separate pieces, as lists of its triangles, the biggest
    /// first.
    func pieces() -> [[Int]] {
        // Joined across an edge: two that touch at one point are apart.
        var first: [UInt64: Int] = [:]
        var tri = Array(triangles.indices)
        func top(_ i: Int) -> Int {
            var i = i
            while tri[i] != i { tri[i] = tri[tri[i]]; i = tri[i] }
            return i
        }
        for (i, t) in triangles.enumerated() {
            for (a, b) in edges(t) {
                let k = Self.key(place[a], place[b])
                if let f = first[k] { tri[top(i)] = top(f) } else { first[k] = i }
            }
        }
        var lists: [Int: [Int]] = [:]
        for i in triangles.indices { lists[top(i), default: []].append(i) }
        let sized = lists.values.map { list in (list, list.reduce(0.0) { $0 + area($1) }) }
        return sized.sorted { $0.1 == $1.1 ? $0.0[0] < $1.0[0] : $0.1 > $1.1 }.map(\.0)
    }

    func area(_ i: Int) -> Double {
        let t = triangles[i]
        return (positions[t.1] - positions[t.0]).cross(positions[t.2] - positions[t.0]).length / 2
    }
}
