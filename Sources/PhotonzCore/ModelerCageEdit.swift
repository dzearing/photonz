import Foundation

// MARK: - Shaping the cage
//
// The edits a person makes to a cage, Blender's names in brackets: move
// points (grab), pull faces out as one piece (extrude region), grow a face
// off an open edge (extrude edges), a smaller face inside a face (inset,
// face by face), a ring of edges round the body (loop cut, any count), a loop
// moved along the edges either side of it (edge slide), two faces joined by a
// tube (bridge), points merged into one (merge at centre), and edges or
// points taken out with their faces joined (dissolve).
//
// Every edit leaves a sound cage (`problems()` empty) or throws and leaves
// the cage exactly as it was. A crease rides with its edge: the halves of a
// split edge keep it, an edge that moves keeps it, an edge that goes takes
// it with it.

extension ModelerCage {

    /// Runs `change` on a copy and keeps it only if the cage is sound after.
    mutating func transaction<T>(_ change: (inout ModelerCage) throws -> T) throws -> T {
        var copy = self
        let out = try change(&copy)
        copy.tidyCreases()
        if let why = copy.problems().first { throw ModelerCageError.unsound(why) }
        self = copy
        return out
    }

    /// Creases on edges and points that no longer exist are dropped.
    mutating func tidyCreases() {
        guard !creases.isEmpty || !cornerCreases.isEmpty else { return }
        let live = Set(edges)
        creases.removeAll { !live.contains($0.edge) }
        cornerCreases.removeAll { $0.point >= points.count }
    }

    /// Points used by no face are taken out and everything renumbered.
    mutating func compact() {
        var used = [Bool](repeating: false, count: points.count)
        for f in faces { for p in f { used[p] = true } }
        guard used.contains(false) else { return }
        var map = [Int](repeating: -1, count: points.count)
        var kept: [Vec3] = []
        for (i, p) in points.enumerated() where used[i] {
            map[i] = kept.count
            kept.append(p)
        }
        points = kept
        faces = faces.map { $0.map { map[$0] } }
        creases = creases.compactMap { c in
            let a = map[c.edge.a], b = map[c.edge.b]
            return a < 0 || b < 0 ? nil : Crease(edge: EdgeKey(a, b), weight: c.weight)
        }.sorted { $0.edge < $1.edge }
        cornerCreases = cornerCreases.compactMap { c in
            map[c.point] < 0 ? nil : CornerCrease(point: map[c.point], weight: c.weight)
        }.sorted { $0.point < $1.point }
    }

    /// Faces using each edge, as (face, index of the edge's first point in it).
    func edgeFaces() -> [EdgeKey: [(face: Int, at: Int)]] {
        var out: [EdgeKey: [(face: Int, at: Int)]] = [:]
        for (fi, f) in faces.enumerated() {
            for i in f.indices { out[EdgeKey(f[i], f[(i + 1) % f.count]), default: []].append((fi, i)) }
        }
        return out
    }

    /// Whether face `f` walks from `a` to `b`.
    func walks(_ f: Int, _ a: Int, _ b: Int) -> Bool {
        let face = faces[f]
        guard let i = face.firstIndex(of: a) else { return false }
        return face[(i + 1) % face.count] == b
    }

    func checkFaces(_ ids: Set<Int>) throws {
        guard !ids.isEmpty else { throw ModelerCageError.refused("pick at least one face") }
        for f in ids where f < 0 || f >= faces.count { throw ModelerCageError.refused("there is no face \(f)") }
    }

    func checkEdge(_ e: EdgeKey, in faceMap: [EdgeKey: [(face: Int, at: Int)]]) throws {
        if faceMap[e] == nil { throw ModelerCageError.refused("there is no edge \(e.a)-\(e.b)") }
    }

    /// The points of these faces, each once.
    public func points(ofFaces ids: Set<Int>) -> Set<Int> {
        Set(ids.filter { $0 >= 0 && $0 < faces.count }.flatMap { faces[$0] })
    }

    // MARK: Move

    /// Points moved by an offset.
    public mutating func move(points ids: Set<Int>, by d: Vec3) throws {
        try transform(points: ids) { $0 + d }
    }

    /// Points moved, turned or sized by any map (the Move, Rotate and Scale
    /// tools give it).
    public mutating func transform(points ids: Set<Int>, _ f: (Vec3) -> Vec3) throws {
        for p in ids where p < 0 || p >= points.count { throw ModelerCageError.refused("there is no point \(p)") }
        for p in ids { points[p] = f(points[p]) }
    }

    // MARK: Extrude

    /// Faces pulled out `distance` along their shared facing as one piece:
    /// a wall of quads round the piece's outline, the faces themselves moved.
    /// Returns the moved faces (their numbers do not change).
    public mutating func extrude(faces ids: Set<Int>, by distance: Double) throws -> [Int] {
        try checkFaces(ids)
        return try transaction { c in
            let region = ids
            // Each piece of the pick (faces joined by edges) moves along its
            // own facing, as Blender's: the two sides of a car pulled at once
            // go out both ways.
            let pieces = c.pieces(of: region)
            var dirOf: [Int: Vec3] = [:]
            for piece in pieces {
                var facing = Vec3.zero
                for f in piece {
                    let pts = c.faces[f].map { c.points[$0] }
                    facing = facing + ModelerCage.newell(pts) * max(ModelerCage.area(pts), 1e-12)
                }
                let dir = facing.normalized
                guard dir.length > 0 else { throw ModelerCageError.refused("those faces face every way at once") }
                for f in piece { for p in c.faces[f] { dirOf[p] = dir } }
            }
            // A point inside the piece moves with it; one on its outline (an
            // edge it shares with the rest, or an open edge) is copied.
            let use = c.edgeFaces()
            var outline = Set<Int>()
            for f in region {
                let face = c.faces[f]
                for i in face.indices {
                    let a = face[i], b = face[(i + 1) % face.count]
                    let others = use[EdgeKey(a, b)] ?? []
                    if !others.contains(where: { $0.face != f && region.contains($0.face) }) {
                        outline.insert(a); outline.insert(b)
                    }
                }
            }
            var map: [Int: Int] = [:]
            for p in c.points(ofFaces: region).sorted() {
                if outline.contains(p) {
                    map[p] = c.points.count
                    c.points.append(c.points[p])
                } else {
                    map[p] = p
                }
            }
            var walls: [[Int]] = []
            for f in region.sorted() {
                let face = c.faces[f]
                for i in face.indices {
                    let a = face[i], b = face[(i + 1) % face.count]
                    let others = use[EdgeKey(a, b)] ?? []
                    let shared = others.contains { $0.face != f && region.contains($0.face) }
                    if !shared, let a2 = map[a], let b2 = map[b] { walls.append([a, b, b2, a2]) }
                }
            }
            // Creases on the piece's own edges move with them.
            var carried: [(EdgeKey, Double)] = []
            for f in region {
                let face = c.faces[f]
                for i in face.indices {
                    let a = face[i], b = face[(i + 1) % face.count]
                    let w = c.crease(of: EdgeKey(a, b))
                    if w > 0, let a2 = map[a], let b2 = map[b] { carried.append((EdgeKey(a2, b2), w)) }
                }
            }
            for f in region { c.faces[f] = c.faces[f].map { map[$0] ?? $0 } }
            c.faces += walls
            for (e, w) in carried { c.setCrease(e, w) }
            for (p, q) in map { c.points[q] = c.points[q] + (dirOf[p] ?? .zero) * distance }
            return region.sorted()
        }
    }

    /// Open edges (on the cage's border) grown into new faces, each new edge
    /// `offset` from its old one. Returns the new border edges.
    public mutating func extrude(edges ids: [EdgeKey], by offset: Vec3) throws -> [EdgeKey] {
        guard !ids.isEmpty else { throw ModelerCageError.refused("pick at least one edge") }
        return try transaction { c in
            let use = c.edgeFaces()
            var map: [Int: Int] = [:]
            func copy(_ p: Int) -> Int {
                if let q = map[p] { return q }
                map[p] = c.points.count
                c.points.append(c.points[p] + offset)
                return c.points.count - 1
            }
            var made: [EdgeKey] = []
            for e in Set(ids).sorted() {
                guard let on = use[e] else { throw ModelerCageError.refused("there is no edge \(e.a)-\(e.b)") }
                guard on.count == 1, let only = on.first else {
                    throw ModelerCageError.refused("only an open edge, on the border, can be pulled into a new face")
                }
                let face = c.faces[only.face]
                let a = face[only.at], b = face[(only.at + 1) % face.count]
                let a2 = copy(a), b2 = copy(b)
                c.faces.append([b, a, a2, b2])
                made.append(EdgeKey(a2, b2))
            }
            return made
        }
    }

    /// The faces split into pieces joined by shared edges.
    func pieces(of ids: Set<Int>) -> [[Int]] {
        let use = edgeFaces()
        var seen = Set<Int>()
        var out: [[Int]] = []
        for start in ids.sorted() where !seen.contains(start) {
            var stack = [start], piece: [Int] = []
            seen.insert(start)
            while let f = stack.popLast() {
                piece.append(f)
                let face = faces[f]
                for i in face.indices {
                    for o in use[EdgeKey(face[i], face[(i + 1) % face.count])] ?? [] where ids.contains(o.face) && !seen.contains(o.face) {
                        seen.insert(o.face)
                        stack.append(o.face)
                    }
                }
            }
            out.append(piece)
        }
        return out
    }

    static func area(_ p: [Vec3]) -> Double {
        var n = Vec3.zero
        for i in p.indices { n = n + p[i].cross(p[(i + 1) % p.count]) }
        return n.length / 2
    }

    // MARK: Inset

    /// Each face given a smaller face inside it, `amount` in from every side,
    /// and a rim of quads between. Returns the inner faces (they keep the
    /// faces' numbers).
    public mutating func inset(faces ids: Set<Int>, by amount: Double) throws -> [Int] {
        try checkFaces(ids)
        guard amount > 0 else { throw ModelerCageError.refused("an inset needs a distance in from the sides") }
        return try transaction { c in
            var rims: [[Int]] = []
            for f in ids.sorted() {
                let face = c.faces[f]
                let pts = face.map { c.points[$0] }
                let n = ModelerCage.newell(pts)
                let centre = pts.reduce(Vec3.zero, +) * (1 / Double(pts.count))
                var inner: [Int] = []
                for i in face.indices {
                    let p = pts[i], prev = pts[(i + pts.count - 1) % pts.count], next = pts[(i + 1) % pts.count]
                    let u = (prev - p).normalized, v = (next - p).normalized
                    var bis = (u + v).normalized
                    if bis.length == 0 { bis = n.cross(v).normalized }
                    let convex = (p - prev).cross(next - p).dot(n) >= 0
                    if !convex { bis = -bis }
                    let half = max((1 - ((u + v).length / 2) * ((u + v).length / 2)).squareRoot(), 1e-3)
                    let shift = min(amount / half, 0.95 * (centre - p).length)
                    inner.append(c.points.count)
                    c.points.append(p + bis * shift)
                }
                for i in face.indices {
                    let j = (i + 1) % face.count
                    rims.append([face[i], face[j], inner[j], inner[i]])
                }
                c.faces[f] = inner
            }
            c.faces += rims
            return ids.sorted()
        }
    }

    // MARK: Loop cut

    /// The ring of edges across quads from `edge`, each with the point on
    /// one side first, the faces between them, and whether it closes.
    func edgeRing(from edge: EdgeKey) throws -> (edges: [(Int, Int)], faces: [Int], closed: Bool) {
        let use = edgeFaces()
        guard let start = use[edge] else { throw ModelerCageError.refused("there is no edge \(edge.a)-\(edge.b)") }
        /// Across quad `f` from the edge (u, v): the opposite edge, u's side first.
        func across(_ f: Int, _ u: Int, _ v: Int) -> (Int, Int)? {
            let w = faces[f]
            guard w.count == 4, let i = w.firstIndex(of: u) else { return nil }
            if w[(i + 1) % 4] == v { return (w[(i + 3) % 4], w[(i + 2) % 4]) }
            if w[(i + 3) % 4] == v { return (w[(i + 1) % 4], w[(i + 2) % 4]) }
            return nil
        }
        func walk(_ u: Int, _ v: Int, into f: Int) -> (edges: [(Int, Int)], faces: [Int], closed: Bool) {
            var es: [(Int, Int)] = []
            var fs: [Int] = []
            var (cu, cv, cf) = (u, v, f)
            var seen: Set<EdgeKey> = [EdgeKey(u, v)]
            while let (nu, nv) = across(cf, cu, cv) {
                fs.append(cf)
                let k = EdgeKey(nu, nv)
                if k == EdgeKey(u, v) { return (es, fs, true) }
                if !seen.insert(k).inserted { break }
                es.append((nu, nv))
                guard let next = use[k]?.first(where: { $0.face != cf }), (use[k]?.count ?? 0) == 2 else { break }
                (cu, cv, cf) = (nu, nv, next.face)
            }
            return (es, fs, false)
        }
        let (u, v) = (edge.a, edge.b)
        let forward = walk(u, v, into: start[0].face)
        if forward.closed { return ([(u, v)] + forward.edges, forward.faces, true) }
        var back: (edges: [(Int, Int)], faces: [Int], closed: Bool) = ([], [], false)
        if start.count == 2 { back = walk(u, v, into: start[1].face) }
        let edges = back.edges.reversed() + [(u, v)] + forward.edges
        let fs = back.faces.reversed() + forward.faces
        return (edges, fs, false)
    }

    /// `count` rings of edges cut round the body across `edge`, evenly
    /// spaced, through every quad in its ring; the ring stops at a face that
    /// is not a quad (that face gains the new points on its edge) or at the
    /// border. Returns the new edges.
    public mutating func loopCut(through edge: EdgeKey, count: Int) throws -> [EdgeKey] {
        guard count >= 1 else { throw ModelerCageError.refused("a loop cut needs at least one cut") }
        guard count <= 64 else { throw ModelerCageError.refused("at most 64 cuts at once") }
        let ring = try edgeRing(from: edge)
        guard !ring.faces.isEmpty else { throw ModelerCageError.refused("no ring of quads runs across that edge") }
        guard Set(ring.faces).count == ring.faces.count else {
            throw ModelerCageError.refused("that ring crosses itself")
        }
        return try transaction { c in
            // New points along every ring edge, from its first point.
            var along: [[Int]] = []
            for (u, v) in ring.edges {
                var row = [u]
                for j in 1...count {
                    row.append(c.points.count)
                    c.points.append(c.points[u].mixed(with: c.points[v], by: Double(j) / Double(count + 1)))
                }
                row.append(v)
                along.append(row)
                let w = c.crease(of: EdgeKey(u, v))
                if w > 0 {
                    c.setCrease(EdgeKey(u, v), 0)
                    for j in 0...count { c.setCrease(EdgeKey(row[j], row[j + 1]), w) }
                }
            }
            let n = ring.edges.count
            var made: [EdgeKey] = []
            var strips: [Int: [[Int]]] = [:]
            for (k, f) in ring.faces.enumerated() {
                let a = along[k], b = along[(k + 1) % n]
                let (u, v) = ring.edges[k]
                let sameWay = c.walks(f, u, v)
                var quads: [[Int]] = []
                for j in 0...count {
                    let q = [a[j], a[j + 1], b[j + 1], b[j]]
                    quads.append(sameWay ? q : q.reversed())
                }
                strips[f] = quads
                for j in 1...count { made.append(EdgeKey(a[j], b[j])) }
            }
            // The ends of an open ring: the faces beyond gain the new points.
            if !ring.closed {
                for k in [0, n - 1] {
                    let use = c.edgeFaces()
                    let (u, v) = ring.edges[k]
                    for on in use[EdgeKey(u, v)] ?? [] where strips[on.face] == nil {
                        var face = c.faces[on.face]
                        let mids = Array(along[k][1...count])
                        let i = on.at
                        let fromU = face[i] == u
                        face.insert(contentsOf: fromU ? mids : mids.reversed(), at: i + 1)
                        c.faces[on.face] = face
                    }
                    if k == n - 1 && n == 1 { break }
                }
            }
            var out: [[Int]] = []
            for (fi, f) in c.faces.enumerated() {
                if let qs = strips[fi] { out += qs } else { out.append(f) }
            }
            c.faces = out
            return made
        }
    }

    // MARK: Slide

    /// The edges put in walking order, one chain or loop; throws for edges
    /// that branch or fall apart. The same edges always walk the same way, by
    /// their numbers: a set hands its members out in a new order each time
    /// one is made, and a slide whose two sides swapped between one frame and
    /// the next went the wrong way under the pointer.
    func chain(_ ids: [EdgeKey]) throws -> [(Int, Int)] {
        let set = Set(ids).sorted()
        guard !set.isEmpty else { throw ModelerCageError.refused("pick a loop of edges") }
        var at: [Int: [EdgeKey]] = [:]
        for e in set { at[e.a, default: []].append(e); at[e.b, default: []].append(e) }
        if at.values.contains(where: { $0.count > 2 }) { throw ModelerCageError.refused("those edges branch: pick one loop") }
        let start = at.filter { $0.value.count == 1 }.keys.min() ?? set[0].a
        var out: [(Int, Int)] = []
        var used = Set<EdgeKey>()
        var p = start
        while let e = at[p]?.first(where: { !used.contains($0) }) {
            used.insert(e)
            let q = e.a == p ? e.b : e.a
            out.append((p, q))
            p = q
        }
        guard used.count == set.count else { throw ModelerCageError.refused("those edges are not one loop") }
        return out
    }

    /// Where each point of a loop of edges can slide: the point at the far
    /// end of the edge on one side of it and on the other.
    func slideTracks(of ids: [EdgeKey]) throws -> [Int: (left: Int?, right: Int?)] {
        let use = edgeFaces()
        for e in ids { try checkEdge(e, in: use) }
        let order = try chain(ids)
        var target: [Int: (left: Int?, right: Int?)] = [:]
        for (a, b) in order {
            guard let on = use[EdgeKey(a, b)] else { continue }
            var left: Int?, right: Int?
            for x in on { if walks(x.face, a, b) { left = x.face } else { right = x.face } }
            func neighbour(_ face: Int?, of p: Int, after: Bool) -> Int? {
                guard let face, let i = faces[face].firstIndex(of: p) else { return nil }
                let w = faces[face]
                return w[(i + (after ? 1 : w.count - 1)) % w.count]
            }
            // Left face walks x -> a -> b -> y; right walks w -> b -> a -> z.
            let la = neighbour(left, of: a, after: false), lb = neighbour(left, of: b, after: true)
            let ra = neighbour(right, of: a, after: true), rb = neighbour(right, of: b, after: false)
            if target[a] == nil { target[a] = (la, ra) }
            if target[b] == nil { target[b] = (lb, rb) }
        }
        return target
    }

    /// A loop of edges slid along the edges either side of it: `factor` 1
    /// takes it all the way to one side's next points, -1 to the other's.
    public mutating func slide(edges ids: [EdgeKey], by factor: Double) throws {
        let target = try slideTracks(of: ids)
        let f = min(max(factor, -1), 1)
        try transaction { c in
            let start = c.points
            for (p, t) in target {
                guard let to = f >= 0 ? t.left : t.right else { continue }
                c.points[p] = start[p].mixed(with: start[to], by: abs(f))
            }
        }
    }

    // MARK: Bridge

    /// Two faces with the same number of sides taken out and their outlines
    /// joined by a tube of quads, each point to the one across from it.
    /// Returns the new faces.
    public mutating func bridge(_ fa: Int, _ fb: Int) throws -> [Int] {
        try checkFaces([fa, fb])
        guard fa != fb else { throw ModelerCageError.refused("pick two different faces to bridge") }
        return try join(BridgeEnd(points: faces[fa], closed: true, face: fa),
                        BridgeEnd(points: faces[fb], closed: true, face: fb), words: "faces", of: "sides")
    }

    /// Two loops of edges joined by a band of quads: each the rim of an
    /// opening or the side of a sheet (edges with one face), or the outline of
    /// one face, which is taken out first. Returns the new faces.
    public mutating func bridge(edges ids: [EdgeKey]) throws -> [Int] {
        let use = edgeFaces()
        for e in ids { try checkEdge(e, in: use) }
        let runs = Self.runs(of: ids)
        guard runs.count == 2 else {
            throw ModelerCageError.refused("pick two loops of edges to bridge (\(runs.count) picked)")
        }
        let ends = try runs.map { try bridgeEnd($0, use) }
        return try join(ends[0], ends[1], words: "loops", of: "edges")
    }

    /// What a bridge starts from: the points as the face to be taken out, or
    /// the one missing from an opening, would walk them.
    struct BridgeEnd {
        var points: [Int]
        var closed: Bool
        var face: Int?
    }

    /// Edges sorted into the pieces they fall into, each joined by its points.
    static func runs(of ids: [EdgeKey]) -> [[EdgeKey]] {
        var left = Set(ids)
        var out: [[EdgeKey]] = []
        while let first = left.min() {
            left.remove(first)
            var run = [first], seen: Set<Int> = [first.a, first.b]
            while let e = left.filter({ seen.contains($0.a) || seen.contains($0.b) }).min() {
                left.remove(e)
                run.append(e)
                seen.formUnion([e.a, e.b])
            }
            out.append(run)
        }
        return out
    }

    private func bridgeEnd(_ run: [EdgeKey], _ use: [EdgeKey: [(face: Int, at: Int)]]) throws -> BridgeEnd {
        let order = try chain(run)
        let closed = run.count > 2 && order.first?.0 == order.last?.1
        let set = Set(run)
        if closed, let around = use[run[0]]?.map(\.face).first(where: { f in
            faces[f].count == set.count && faces[f].indices.allSatisfy { i in
                set.contains(EdgeKey(faces[f][i], faces[f][(i + 1) % faces[f].count]))
            }
        }), run.allSatisfy({ (use[$0]?.count ?? 0) == 2 }) {
            return BridgeEnd(points: faces[around], closed: true, face: around)
        }
        guard run.allSatisfy({ use[$0]?.count == 1 }) else {
            throw ModelerCageError.refused("bridge joins the rims of openings, or the outlines of two faces")
        }
        var points = order.map(\.0)
        if !closed, let last = order.last { points.append(last.1) }
        // The face that is there walks the rim one way; the one missing from
        // the opening walks it the other.
        let along = order.map { a, b in use[EdgeKey(a, b)]?.first.map { walks($0.face, a, b) } ?? false }
        guard Set(along).count == 1 else { throw ModelerCageError.refused("the faces along that loop face both ways") }
        if along[0] { points.reverse() }
        return BridgeEnd(points: points, closed: closed, face: nil)
    }

    private mutating func join(_ ea: BridgeEnd, _ eb: BridgeEnd, words: String, of parts: String) throws -> [Int] {
        let a = ea.points, b = eb.points
        func count(_ e: BridgeEnd) -> Int { e.closed ? e.points.count : e.points.count - 1 }
        guard ea.closed == eb.closed else { throw ModelerCageError.refused("one loop closes and the other does not") }
        guard a.count == b.count else {
            throw ModelerCageError.refused("the \(words) need the same number of \(parts) (\(count(ea)) and \(count(eb)))")
        }
        guard Set(a).isDisjoint(with: b) else { throw ModelerCageError.refused("the \(words) touch: bridge two \(words) apart") }
        let n = a.count
        // Pair a[i] with b[(s - i) mod n], the offset that brings them
        // closest; two open rims pair end to end.
        var best = n - 1, bestCost = Double.infinity
        for s in 0..<n where ea.closed {
            var cost = 0.0
            for i in 0..<n {
                let d = points[a[i]] - points[b[((s - i) % n + n) % n]]
                cost += d.dot(d)
            }
            if cost < bestCost { bestCost = cost; best = s }
        }
        let gone = [ea.face, eb.face].compactMap { $0 }
        return try transaction { c in
            var tube: [[Int]] = []
            for i in 0..<(ea.closed ? n : n - 1) {
                let j = (i + 1) % n
                let bi = b[((best - i) % n + n) % n], bj = b[((best - j) % n + n) % n]
                tube.append([a[i], a[j], bj, bi])
            }
            c.faces = c.faces.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            let first = c.faces.count
            c.faces += tube
            return Array(first..<c.faces.count)
        }
    }

    // MARK: Loops

    /// The loop of edges `edge` is part of: on from each end to the edge
    /// straight across every point where four edges meet, or along the rim
    /// of an opening, until it closes or comes to a point of any other kind.
    public func edgeLoop(through edge: EdgeKey) -> [EdgeKey] {
        let use = edgeFaces()
        guard let first = use[edge] else { return [] }
        var at: [Int: [EdgeKey]] = [:]
        for e in use.keys { at[e.a, default: []].append(e); at[e.b, default: []].append(e) }
        let rim = first.count == 1
        var loop: Set<EdgeKey> = [edge]
        for start in [edge.a, edge.b] {
            var p = start, e = edge
            while true {
                let others = (at[p] ?? []).filter { $0 != e }
                let next: [EdgeKey]
                if rim {
                    next = others.filter { use[$0]?.count == 1 }
                } else {
                    guard others.count == 3 else { break }
                    let beside = Set((use[e] ?? []).map(\.face))
                    next = others.filter { o in (use[o] ?? []).allSatisfy { !beside.contains($0.face) } }
                }
                guard next.count == 1, let n = next.first, loop.insert(n).inserted else { break }
                p = n.a == p ? n.b : n.a
                e = n
            }
        }
        return loop.sorted()
    }

    // MARK: Merge

    /// Points merged into one at their middle; faces that lose all but two
    /// points go. Returns the merged point's number.
    public mutating func merge(points ids: Set<Int>) throws -> Int {
        guard ids.count >= 2 else { throw ModelerCageError.refused("pick two or more points to merge") }
        for p in ids where p < 0 || p >= points.count { throw ModelerCageError.refused("there is no point \(p)") }
        return try transaction { c in
            let keep = ids.min() ?? 0
            let middle = ids.sorted().reduce(Vec3.zero) { $0 + c.points[$1] } * (1 / Double(ids.count))
            c.points[keep] = middle
            var creaseOf: [EdgeKey: Double] = [:]
            for cr in c.creases {
                let a = ids.contains(cr.edge.a) ? keep : cr.edge.a, b = ids.contains(cr.edge.b) ? keep : cr.edge.b
                if a != b { creaseOf[EdgeKey(a, b)] = max(creaseOf[EdgeKey(a, b)] ?? 0, cr.weight) }
            }
            let corner = ids.map { c.crease(ofPoint: $0) }.max() ?? 0
            c.faces = c.faces.compactMap { f in
                var g: [Int] = []
                for p in f.map({ ids.contains($0) ? keep : $0 }) where g.last != p { g.append(p) }
                while g.count > 1 && g.first == g.last { g.removeLast() }
                return g.count >= 3 ? g : nil
            }
            c.creases = creaseOf.map { Crease(edge: $0.key, weight: $0.value) }.sorted { $0.edge < $1.edge }
            c.cornerCreases.removeAll { ids.contains($0.point) }
            c.setCrease(point: keep, corner)
            // Every merged point but `keep` (the lowest) goes, so `keep`'s
            // number does not change.
            c.compact()
            return keep
        }
    }

    // MARK: Delete

    /// Faces taken out, leaving an opening whose rim is open edges: to bridge
    /// to another, or to extrude. Points no face uses any more go with them.
    /// Never the last face (that is the object deleted), nor one that would
    /// leave two pieces of surface held together by a point.
    public mutating func delete(faces ids: Set<Int>) throws {
        try checkFaces(ids)
        guard ids.count < faces.count else { throw ModelerCageError.refused("those are all its faces: delete the object instead") }
        try transaction { c in
            c.faces = c.faces.enumerated().filter { !ids.contains($0.offset) }.map(\.element)
            c.tidyCreases()
            c.compact()
        }
    }

    // MARK: Dissolve

    /// Edges taken out, the two faces either side of each joined into one;
    /// points left in the middle of a straight run of two edges go too.
    public mutating func dissolve(edges ids: [EdgeKey]) throws {
        guard !ids.isEmpty else { throw ModelerCageError.refused("pick at least one edge") }
        try transaction { c in
            var ends = Set<Int>()
            for e in Set(ids).sorted() {
                let use = c.edgeFaces()
                guard let on = use[e] else { continue } // already gone with an earlier join
                guard on.count == 2 else { throw ModelerCageError.refused("only an edge between two faces can be dissolved") }
                let (f, g) = c.walks(on[0].face, e.a, e.b) ? (on[0].face, on[1].face) : (on[1].face, on[0].face)
                guard f != g else { throw ModelerCageError.refused("that edge has the same face either side") }
                // f walks a -> b, g walks b -> a. Joined: f from b round to a,
                // then g from a round to b, its ends left out.
                let fw = c.faces[f], gw = c.faces[g]
                guard let fb = fw.firstIndex(of: e.b), let ga = gw.firstIndex(of: e.a) else { continue }
                var joined: [Int] = []
                for k in 0..<fw.count { joined.append(fw[(fb + k) % fw.count]) }      // b ... a
                for k in 1..<(gw.count - 1) { joined.append(gw[(ga + k) % gw.count]) } // between a and b
                c.faces[f] = joined
                c.faces.remove(at: g)
                c.setCrease(e, 0)
                ends.insert(e.a); ends.insert(e.b)
            }
            for p in ends.sorted(by: >) { c.removeIfInRun(p) }
            c.compact()
        }
    }

    /// A point with exactly two edges is taken out of its faces, its two
    /// edges becoming one (if that leaves every face three points or more).
    mutating func removeIfInRun(_ p: Int) {
        let around = faces.enumerated().filter { $0.element.contains(p) }
        var neighbours = Set<Int>()
        for (_, f) in around {
            guard let i = f.firstIndex(of: p) else { continue }
            neighbours.insert(f[(i + 1) % f.count]); neighbours.insert(f[(i + f.count - 1) % f.count])
        }
        guard neighbours.count == 2, around.allSatisfy({ $0.element.count > 3 }) else { return }
        let ns = Array(neighbours)
        if edgeUse()[EdgeKey(ns[0], ns[1])] != nil { return }
        let w = max(crease(of: EdgeKey(p, ns[0])), crease(of: EdgeKey(p, ns[1])))
        for (fi, _) in around { faces[fi].removeAll { $0 == p } }
        setCrease(EdgeKey(ns[0], ns[1]), w)
    }

    /// Points taken out: a point between two edges joins them; a point
    /// inside the surface joins all the faces round it into one.
    public mutating func dissolve(points ids: Set<Int>) throws {
        guard !ids.isEmpty else { throw ModelerCageError.refused("pick at least one point") }
        for p in ids where p < 0 || p >= points.count { throw ModelerCageError.refused("there is no point \(p)") }
        try transaction { c in
            for p in ids.sorted(by: >) {
                let around = c.faces.indices.filter { c.faces[$0].contains(p) }
                guard !around.isEmpty else { continue }
                var neighbours = Set<Int>()
                for f in around {
                    let w = c.faces[f]
                    guard let i = w.firstIndex(of: p) else { continue }
                    neighbours.insert(w[(i + 1) % w.count]); neighbours.insert(w[(i + w.count - 1) % w.count])
                }
                if neighbours.count == 2 {
                    let before = c.faces
                    c.removeIfInRun(p)
                    if c.faces == before { throw ModelerCageError.refused("point \(p) cannot go without leaving a face of two sides") }
                    continue
                }
                // The fan round p: each face walks x -> p -> y; the face after
                // it round the outline is the one whose y is this x.
                var byY: [Int: (face: Int, x: Int)] = [:]
                for f in around {
                    let w = c.faces[f]
                    guard let i = w.firstIndex(of: p) else { continue }
                    byY[w[(i + 1) % w.count]] = (f, w[(i + w.count - 1) % w.count])
                }
                guard byY.count == around.count, let first = around.first else {
                    throw ModelerCageError.refused("point \(p) is on the border; only a point inside the surface dissolves")
                }
                var ring: [Int] = []
                var f = first
                var visited = Set<Int>()
                repeat {
                    guard visited.insert(f).inserted else { throw ModelerCageError.refused("the faces round point \(p) do not make one fan") }
                    let w = c.faces[f]
                    guard let i = w.firstIndex(of: p) else { break }
                    // y ... x, leaving p out.
                    for k in 1..<w.count { ring.append(w[(i + k) % w.count]) }
                    ring.removeLast() // x starts the next face's run as its y
                    let x = w[(i + w.count - 1) % w.count]
                    guard let nextFace = byY[x]?.face else {
                        throw ModelerCageError.refused("point \(p) is on the border; only a point inside the surface dissolves")
                    }
                    f = nextFace
                } while f != first
                guard visited.count == around.count else { throw ModelerCageError.refused("the faces round point \(p) do not make one fan") }
                guard ring.count >= 3, Set(ring).count == ring.count else {
                    throw ModelerCageError.refused("dissolving point \(p) would leave a face that touches itself")
                }
                let keepAt = around.min() ?? 0
                c.faces[keepAt] = ring
                for g in around.sorted(by: >) where g != keepAt { c.faces.remove(at: g) }
            }
            c.compact()
        }
    }
}
