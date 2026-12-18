import Foundation

// MARK: - A cage you shape, and the smooth surface it describes
//
// The way car bodies are modelled in Blender: a coarse cage of points, edges
// and faces (quads mostly, triangles and ngons allowed) stands for the smooth
// surface Catmull-Clark subdivision makes of it. Every level of subdivision
// splits each face of n sides into n quads and moves every point toward the
// average of its neighbours, so a box becomes a rounded pebble and the cage
// stays the handle a person pulls.
//
// An edge can keep its crease: a weight from 0 (smooth) to 1 (fully sharp),
// as Blender's crease. Under 1 the edge is sharp for a few levels and then
// rounds (semi-sharp creases, DeRose, Kass and Truong 1998, the rules
// OpenSubdiv uses); at 1 it is a true hard edge at every level, and the
// surface's shading breaks along it. A point can be creased the same way, and
// then it stays a sharp corner. An open edge (one face only) is always sharp.
//
// Everything here is pure and tested (`ModelerCageTests`). The plan that turns
// cage points into surface points (`ModelerSubdivision`) is made once per
// shape of the cage (its faces and creases) and then run again for every new
// set of point positions, so dragging a point redoes only weighted sums.

public struct ModelerCage: Hashable, Codable, Sendable {

    /// An edge between two points, kept with its lower point first.
    public struct EdgeKey: Hashable, Codable, Sendable, Comparable {
        public var a: Int
        public var b: Int
        public init(_ a: Int, _ b: Int) {
            self.a = min(a, b)
            self.b = max(a, b)
        }
        public static func < (l: EdgeKey, r: EdgeKey) -> Bool { (l.a, l.b) < (r.a, r.b) }
    }

    /// A creased edge: `weight` 0 is smooth, 1 is fully sharp.
    public struct Crease: Hashable, Codable, Sendable {
        public var edge: EdgeKey
        public var weight: Double
    }

    /// A creased point: `weight` 0 is smooth, 1 a fully sharp corner.
    public struct CornerCrease: Hashable, Codable, Sendable {
        public var point: Int
        public var weight: Double
    }

    public var points: [Vec3]
    /// Each face as its points in order, anticlockwise seen from outside.
    public var faces: [[Int]]
    /// Creased edges, sorted by edge; an edge left out is smooth.
    public internal(set) var creases: [Crease] = []
    /// Creased points, sorted by point; a point left out is smooth.
    public internal(set) var cornerCreases: [CornerCrease] = []
    /// Levels of subdivision in the modelling view, 0 to 4.
    public var viewLevel: Int = 2
    /// Levels of subdivision when rendered and exported, 0 to 4.
    public var renderLevel: Int = 3

    public static let maxLevel = 4

    public init(points: [Vec3], faces: [[Int]]) {
        self.points = points
        self.faces = faces
    }

    // MARK: Creases

    public func crease(of e: EdgeKey) -> Double {
        creaseIndex(e).map { creases[$0].weight } ?? 0
    }

    public func crease(ofPoint p: Int) -> Double {
        cornerCreases.first { $0.point == p }?.weight ?? 0
    }

    private func creaseIndex(_ e: EdgeKey) -> Int? {
        var lo = 0, hi = creases.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if creases[mid].edge < e { lo = mid + 1 } else { hi = mid }
        }
        return lo < creases.count && creases[lo].edge == e ? lo : nil
    }

    /// Sets an edge's crease, 0 (smooth, removes it) to 1 (fully sharp).
    public mutating func setCrease(_ e: EdgeKey, _ weight: Double) {
        let w = min(max(weight, 0), 1)
        if let i = creaseIndex(e) {
            if w == 0 { creases.remove(at: i) } else { creases[i].weight = w }
        } else if w > 0 {
            creases.append(Crease(edge: e, weight: w))
            creases.sort { $0.edge < $1.edge }
        }
    }

    /// Sets a point's crease, 0 (smooth) to 1 (a sharp corner).
    public mutating func setCrease(point p: Int, _ weight: Double) {
        let w = min(max(weight, 0), 1)
        cornerCreases.removeAll { $0.point == p }
        if w > 0 {
            cornerCreases.append(CornerCrease(point: p, weight: w))
            cornerCreases.sort { $0.point < $1.point }
        }
    }

    /// The sharpness the subdivision rules use for a crease weight: none at
    /// 0, infinite at 1, `10 w²` between (Blender's mapping), so the soft end
    /// of the range is where the fine control is.
    public static func sharpness(forWeight w: Double) -> Double {
        if w >= 1 { return .infinity }
        if w <= 0 { return 0 }
        return 10 * w * w
    }

    // MARK: Shape

    /// Every edge, each once, in order of first use.
    public var edges: [EdgeKey] {
        var seen = Set<EdgeKey>()
        var out: [EdgeKey] = []
        for f in faces {
            for i in f.indices {
                let e = EdgeKey(f[i], f[(i + 1) % f.count])
                if seen.insert(e).inserted { out.append(e) }
            }
        }
        return out
    }

    /// How many faces use each edge.
    public func edgeUse() -> [EdgeKey: Int] {
        var use: [EdgeKey: Int] = [:]
        for f in faces {
            for i in f.indices { use[EdgeKey(f[i], f[(i + 1) % f.count]), default: 0] += 1 }
        }
        return use
    }

    /// Edges used by one face only: the cage's open border.
    public var openEdges: [EdgeKey] { edgeUse().filter { $0.value == 1 }.map(\.key).sorted() }

    public var isClosed: Bool { !faces.isEmpty && openEdges.isEmpty }

    /// What is wrong with the cage, if anything: a face with fewer than three
    /// different points or a point that does not exist, an edge with more
    /// than two faces, two faces walking an edge the same way (one of them
    /// inside out), a point used by no face, or a point where the faces round
    /// it do not make one fan (two pieces of surface touching at a point).
    public func problems() -> [String] {
        var out: [String] = []
        var used = Set<Int>()
        var directed = Set<[Int]>()
        for (fi, f) in faces.enumerated() {
            if f.count < 3 { out.append("face \(fi) has \(f.count) points"); continue }
            if Set(f).count != f.count { out.append("face \(fi) uses a point twice") }
            for p in f where p < 0 || p >= points.count { out.append("face \(fi) uses point \(p), which does not exist") }
            for i in f.indices {
                let a = f[i], b = f[(i + 1) % f.count]
                if !directed.insert([a, b]).inserted { out.append("edge \(a)-\(b) walked the same way twice (face \(fi) inside out)") }
                used.insert(a)
            }
        }
        for (e, n) in edgeUse() where n > 2 { out.append("edge \(e.a)-\(e.b) has \(n) faces") }
        if used.count != points.count {
            for p in points.indices where !used.contains(p) { out.append("point \(p) is used by no face"); break }
        }
        guard out.isEmpty else { return out }
        // One fan round every point: the faces at a point, joined across the
        // edges they share, are one piece.
        var facesAt = [[Int]](repeating: [], count: points.count)
        for (fi, f) in faces.enumerated() { for p in f { facesAt[p].append(fi) } }
        for p in points.indices where facesAt[p].count > 1 {
            let fs = facesAt[p]
            var parent = Array(fs.indices)
            func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
            var byNeighbour: [Int: Int] = [:]
            for (k, fi) in fs.enumerated() {
                let f = faces[fi]
                guard let i = f.firstIndex(of: p) else { continue }
                for q in [f[(i + 1) % f.count], f[(i + f.count - 1) % f.count]] {
                    if let other = byNeighbour[q] { parent[find(k)] = find(other) } else { byNeighbour[q] = k }
                }
            }
            if Set(fs.indices.map(find)).count > 1 { out.append("point \(p) joins two pieces of surface"); break }
        }
        return out
    }

    /// Throws unless the cage is sound (`problems()` is empty).
    public func validated() throws -> ModelerCage {
        if let first = problems().first { throw ModelerCageError.unsound(first) }
        return self
    }

    /// The middle of a face.
    public func centre(of face: Int) -> Vec3 {
        let f = faces[face]
        return f.reduce(Vec3.zero) { $0 + points[$1] } * (1 / Double(f.count))
    }

    /// A face's facing, by Newell's method (a bent face's average facing).
    public func normal(of face: Int) -> Vec3 {
        Self.newell(faces[face].map { points[$0] })
    }

    static func newell(_ p: [Vec3]) -> Vec3 {
        var n = Vec3.zero
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            n = n + Vec3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        return n.normalized
    }

    /// The cage's own volume, its faces taken flat (fanned from their middles).
    public var cageVolume: Double {
        var v = 0.0
        for fi in faces.indices {
            let c = centre(of: fi), f = faces[fi]
            for i in f.indices {
                let a = points[f[i]], b = points[f[(i + 1) % f.count]]
                v += c.dot(a.cross(b)) / 6
            }
        }
        return v
    }

    /// The cage's box.
    public var bounds: (Vec3, Vec3)? {
        guard var lo = points.first else { return nil }
        var hi = lo
        for p in points {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (lo, hi)
    }

    /// A box cage: eight points, six quads looking out.
    public static func box(centre c: Vec3 = .zero, size s: Vec3 = Vec3(2, 2, 2)) -> ModelerCage {
        let h = s * 0.5
        var pts: [Vec3] = []
        for z in [-1.0, 1] { for y in [-1.0, 1] { for x in [-1.0, 1] { pts.append(c + Vec3(x * h.x, y * h.y, z * h.z)) } } }
        // index = x + 2y + 4z, each 0 or 1
        let faces = [
            [0, 2, 3, 1], // z-
            [4, 5, 7, 6], // z+
            [0, 1, 5, 4], // y-
            [2, 6, 7, 3], // y+
            [0, 4, 6, 2], // x-
            [1, 3, 7, 5], // x+
        ]
        return ModelerCage(points: pts, faces: faces)
    }

    // MARK: The smooth surface

    /// The surface at `level` (0 is the cage itself, its faces cut into
    /// triangles), as triangles with normals, broken along fully creased
    /// edges and open borders.
    public func mesh(level: Int) throws -> ModelerCageMesh {
        // A kept plan, and only what moved worked out again
        // (`ModelerCageLive.swift`); level 0 costs nothing.
        try ModelerCagePlanCache.shared.mesh(self, level: level)
    }
}

public enum ModelerCageError: Error, Equatable, CustomStringConvertible {
    case unsound(String)
    case refused(String)

    public var description: String {
        switch self {
        case .unsound(let why): "the cage would not be sound: \(why)"
        case .refused(let why): why
        }
    }
}

/// The smooth surface as triangles: positions and normals per corner, and
/// for every triangle the cage face it came from.
public struct ModelerCageMesh: Sendable {
    public var positions: [Vec3] = []
    public var normals: [Vec3] = []
    /// Wound anticlockwise seen from outside.
    public var triangles: [(Int, Int, Int)] = []
    /// The cage face each triangle is part of.
    public var triangleFace: [Int] = []
    /// The surface's own points (before any are doubled to break shading),
    /// and its quads' edges, for a wireframe of the surface.
    public var surfacePoints: [Vec3] = []
    /// Which plan made it (-1: one not kept): two surfaces of one plan have
    /// the same triangles, and differ only in where their corners are.
    public internal(set) var plan = -1
    /// Which state of its plan's kept surface this is, and the state it was
    /// changed from: `changed` is every corner that differs from that one.
    /// What draws state `basis` need only take those.
    public internal(set) var revision = -1
    public internal(set) var basis = -1
    public internal(set) var changed: [Int32] = []

    public var corners: [(Vec3, Vec3, Vec3)] {
        triangles.map { (positions[$0.0], positions[$0.1], positions[$0.2]) }
    }
}

// MARK: - The plan: cage points in, surface points out

/// The subdivision of one cage shape (its faces and creases) to one level,
/// worked out once: each surface point as a weighted sum of cage points,
/// level by level, and how the surface's corners share normals.
public struct ModelerSubdivision: Sendable {

    /// One level's rule: fine point i is the sum over
    /// `starts[i]..<starts[i+1]` of `weights[k] * coarse[sources[k]]`.
    struct Stencils: Sendable {
        var starts: [Int32] = [0]
        var sources: [Int32] = []
        var weights: [Double] = []

        func apply(_ coarse: [Vec3]) -> [Vec3] {
            var out = [Vec3](repeating: .zero, count: starts.count - 1)
            sources.withUnsafeBufferPointer { src in
                weights.withUnsafeBufferPointer { w in
                    coarse.withUnsafeBufferPointer { c in
                        for i in 0..<(starts.count - 1) {
                            var x = 0.0, y = 0.0, z = 0.0
                            for k in Int(starts[i])..<Int(starts[i + 1]) {
                                let p = c[Int(src[k])], wk = w[k]
                                x += p.x * wk; y += p.y * wk; z += p.z * wk
                            }
                            out[i] = Vec3(x, y, z)
                        }
                    }
                }
            }
            return out
        }
    }

    public let level: Int
    let levels: [Stencils]
    /// The finest level's faces (quads above level 0) and the cage face each
    /// came from.
    let faces: [[Int]]
    let faceOrigin: [Int]
    /// Every corner of every fine face (`cornerStart[f] + i`) and the normal
    /// it shares; `groupPoint[g]` is the fine point a normal group sits at.
    let cornerStart: [Int]
    let cornerGroup: [Int]
    let groupPoint: [Int]
    /// The triangles, as normal groups, and the fine face each is from.
    let triangles: [(Int, Int, Int)]
    let triangleFineFace: [Int]
    /// The cage face each triangle is part of.
    let triangleCageFace: [Int]
    /// The surface's edges as fine point pairs (for a wireframe).
    public let edges: [(Int, Int)]

    public var faceCount: Int { faces.count }

    public init(_ cage: ModelerCage, level requested: Int) throws {
        _ = try cage.validated()
        let lvl = min(max(requested, 0), ModelerCage.maxLevel)
        level = lvl
        var topo = Topology(cage: cage)
        var origin = Array(cage.faces.indices)
        var built: [Stencils] = []
        for _ in 0..<lvl {
            let (fine, stencils) = topo.refined()
            built.append(stencils)
            var o: [Int] = []
            o.reserveCapacity(fine.faces.count)
            for (f, face) in topo.faces.enumerated() { for _ in face { o.append(origin[f]) } }
            origin = o
            topo = fine
        }
        levels = built
        faces = topo.faces
        faceOrigin = origin
        edges = topo.edges.map { ($0.0, $0.1) }

        // Normal groups: corners at a point share a normal unless a hard
        // edge (fully sharp, or open) lies between their faces.
        var starts: [Int] = []
        starts.reserveCapacity(topo.faces.count)
        var total = 0
        for f in topo.faces { starts.append(total); total += f.count }
        cornerStart = starts
        var parent = Array(0..<total)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        for (e, fs) in topo.edgeFaces.enumerated() where fs.count == 2 && !topo.isHard(e) {
            let (a, b) = topo.edges[e]
            let f0 = fs[0], f1 = fs[1]
            func corner(_ f: Int, _ p: Int) -> Int? {
                topo.faces[f].firstIndex(of: p).map { starts[f] + $0 }
            }
            for p in [a, b] {
                if let c0 = corner(f0, p), let c1 = corner(f1, p) {
                    let r0 = find(c0), r1 = find(c1)
                    if r0 != r1 { parent[r0] = r1 }
                }
            }
        }
        var groupOf: [Int: Int] = [:]
        var cg = [Int](repeating: 0, count: total)
        var gp: [Int] = []
        for (f, face) in topo.faces.enumerated() {
            for (i, p) in face.enumerated() {
                let r = find(starts[f] + i)
                if let g = groupOf[r] {
                    cg[starts[f] + i] = g
                } else {
                    groupOf[r] = gp.count
                    cg[starts[f] + i] = gp.count
                    gp.append(p)
                }
            }
        }
        cornerGroup = cg
        groupPoint = gp

        // Triangles: quads cut corner 0 to 2; a cage face at level 0 cut
        // flat in its own plane so a concave ngon is cut right.
        var tris: [(Int, Int, Int)] = []
        var triFace: [Int] = []
        for (f, face) in topo.faces.enumerated() {
            let g = { (i: Int) in cg[starts[f] + i] }
            if face.count == 3 || face.count == 4 {
                tris.append((g(0), g(1), g(2))); triFace.append(f)
                if face.count == 4 { tris.append((g(0), g(2), g(3))); triFace.append(f) }
            } else {
                let pts = face.map { cage.points[$0] }
                let n = ModelerCage.newell(pts)
                let plane = ModelerPlane(origin: pts[0], normal: n.length > 0 ? n : Vec3(0, 0, 1))
                let cut = ModelerTriangulate.triangulate(outer: pts.map(plane.local))
                if cut.isEmpty {
                    for i in 1..<(face.count - 1) { tris.append((g(0), g(i), g(i + 1))); triFace.append(f) }
                } else {
                    for t in cut { tris.append((g(t.0), g(t.1), g(t.2))); triFace.append(f) }
                }
            }
        }
        triangles = tris
        triangleFineFace = triFace
        triangleCageFace = triFace.map { origin[$0] }
    }

    /// The surface's points for these cage points.
    public func surfacePoints(_ cagePoints: [Vec3]) -> [Vec3] {
        var p = cagePoints
        for s in levels { p = s.apply(p) }
        return p
    }

    /// The surface for these cage points (the cage's own, or ones being
    /// dragged): only weighted sums and normals, no topology work.
    public func mesh(_ cagePoints: [Vec3]) -> ModelerCageMesh {
        let p = surfacePoints(cagePoints)
        var n = [Vec3](repeating: .zero, count: groupPoint.count)
        for (f, face) in faces.enumerated() {
            let fn = faceNormal(f, p)
            let s = cornerStart[f]
            for i in face.indices { n[cornerGroup[s + i]] = n[cornerGroup[s + i]] + fn }
        }
        var m = ModelerCageMesh()
        m.positions = groupPoint.map { p[$0] }
        m.normals = n.map { $0.normalized }
        m.triangles = triangles
        m.triangleFace = triangleCageFace
        m.surfacePoints = p
        return m
    }

    // MARK: Topology, one level at a time

    struct Topology {
        var pointCount: Int
        var faces: [[Int]]
        var edges: [(Int, Int)]
        /// Edge i of face f runs from point i to point i+1.
        var faceEdges: [[Int]]
        var edgeFaces: [[Int]]
        var pointEdges: [[Int]]
        var pointFaces: [[Int]]
        /// Sharpness per edge and per point (0 smooth, .infinity hard).
        var edgeSharp: [Double]
        var pointSharp: [Double]

        func isHard(_ e: Int) -> Bool { edgeFaces[e].count != 2 || edgeSharp[e] >= 1 }

        init(cage: ModelerCage) {
            pointCount = cage.points.count
            faces = cage.faces
            var index: [ModelerCage.EdgeKey: Int] = [:]
            var es: [(Int, Int)] = []
            var fe: [[Int]] = []
            for f in cage.faces {
                var row: [Int] = []
                for i in f.indices {
                    let k = ModelerCage.EdgeKey(f[i], f[(i + 1) % f.count])
                    if let e = index[k] {
                        row.append(e)
                    } else {
                        index[k] = es.count
                        row.append(es.count)
                        es.append((k.a, k.b))
                    }
                }
                fe.append(row)
            }
            edges = es
            faceEdges = fe
            edgeSharp = es.map { ModelerCage.sharpness(forWeight: cage.crease(of: ModelerCage.EdgeKey($0.0, $0.1))) }
            pointSharp = (0..<cage.points.count).map { ModelerCage.sharpness(forWeight: cage.crease(ofPoint: $0)) }
            edgeFaces = []
            pointEdges = []
            pointFaces = []
            link()
        }

        init(pointCount: Int, faces: [[Int]], edges: [(Int, Int)], faceEdges: [[Int]], edgeSharp: [Double], pointSharp: [Double]) {
            self.pointCount = pointCount
            self.faces = faces
            self.edges = edges
            self.faceEdges = faceEdges
            self.edgeSharp = edgeSharp
            self.pointSharp = pointSharp
            edgeFaces = []
            pointEdges = []
            pointFaces = []
            link()
        }

        mutating func link() {
            edgeFaces = Array(repeating: [], count: edges.count)
            pointEdges = Array(repeating: [], count: pointCount)
            pointFaces = Array(repeating: [], count: pointCount)
            for (f, row) in faceEdges.enumerated() { for e in row { edgeFaces[e].append(f) } }
            for (e, ab) in edges.enumerated() { pointEdges[ab.0].append(e); pointEdges[ab.1].append(e) }
            for (f, face) in faces.enumerated() { for p in face { pointFaces[p].append(f) } }
        }

        /// Sharpness the rules see: open and over-used edges are hard.
        func sharpness(_ e: Int) -> Double { edgeFaces[e].count == 2 ? edgeSharp[e] : .infinity }

        enum Rule: Equatable { case smooth, crease, corner }

        func rule(_ p: Int, child: Bool) -> Rule {
            let pe = pointEdges[p]
            let ps = pointSharp[p] - (child ? 1 : 0)
            if ps > 0 { return .corner }
            var sharp = 0
            for e in pe where sharpness(e) - (child ? 1 : 0) > 0 { sharp += 1 }
            if sharp > 2 { return .corner }
            if sharp == 2 {
                // An open border's corner (one face) stays put.
                if pointFaces[p].count == 1 { return .corner }
                return .crease
            }
            return pointFaces[p].count == pe.count ? .smooth : .corner
        }

        /// The next level and the stencils that make its points.
        func refined() -> (Topology, Stencils) {
            let V = pointCount, E = edges.count, F = faces.count
            func ep(_ e: Int) -> Int { V + e }
            func fp(_ f: Int) -> Int { V + E + f }
            var st = Stencils()
            st.starts.reserveCapacity(V + E + F + 1)
            var acc = [Double](repeating: 0, count: V)
            var listed = [Bool](repeating: false, count: V)
            var touched: [Int] = []
            func add(_ i: Int, _ w: Double) {
                if !listed[i] { listed[i] = true; touched.append(i) }
                acc[i] += w
            }
            func addFace(_ f: Int, _ w: Double) {
                let face = faces[f], k = w / Double(face.count)
                for q in face { add(q, k) }
            }
            func flush() {
                touched.sort()
                for i in touched {
                    st.sources.append(Int32(i))
                    st.weights.append(acc[i])
                    acc[i] = 0
                    listed[i] = false
                }
                touched.removeAll(keepingCapacity: true)
                st.starts.append(Int32(st.sources.count))
            }

            // Points.
            for p in 0..<V {
                let parent = rule(p, child: false)
                let child = rule(p, child: true)
                func write(_ r: Rule, _ w: Double, child: Bool) {
                    switch r {
                    case .corner:
                        add(p, w)
                    case .crease:
                        let sharpEdges = pointEdges[p].filter { sharpness($0) - (child ? 1 : 0) > 0 }
                        add(p, 0.75 * w)
                        for e in sharpEdges.prefix(2) {
                            let (a, b) = edges[e]
                            add(a == p ? b : a, 0.125 * w)
                        }
                    case .smooth:
                        let n = Double(pointEdges[p].count)
                        // (Q + 2R + (n-3)S) / n
                        for f in pointFaces[p] { addFace(f, w / (n * n)) }
                        for e in pointEdges[p] {
                            let (a, b) = edges[e]
                            add(a, w / (n * n)); add(b, w / (n * n))
                        }
                        add(p, w * (n - 3) / n)
                    }
                }
                if parent == child {
                    write(parent, 1, child: false)
                } else {
                    // A crease running out this level: blend by how much of
                    // a level of sharpness is left (OpenSubdiv's fractional
                    // weight).
                    var sum = 0.0, count = 0.0
                    if pointSharp[p] > 0 && pointSharp[p] < 1 { sum += pointSharp[p]; count += 1 }
                    for e in pointEdges[p] {
                        let s = sharpness(e)
                        if s > 0 && s < 1 { sum += s; count += 1 }
                    }
                    let w = count > 0 ? min(max(sum / count, 0), 1) : 1
                    write(parent, w, child: false)
                    write(child, 1 - w, child: true)
                }
                flush()
            }
            // Edges.
            for e in 0..<E {
                let (a, b) = edges[e]
                let s = sharpness(e)
                let sharpW = min(max(s, 0), 1)
                if sharpW > 0 { add(a, 0.5 * sharpW); add(b, 0.5 * sharpW) }
                if sharpW < 1 {
                    let w = 1 - sharpW
                    add(a, 0.25 * w); add(b, 0.25 * w)
                    for f in edgeFaces[e] { addFace(f, 0.25 * w) }
                }
                flush()
            }
            // Faces.
            for f in 0..<F {
                addFace(f, 1)
                flush()
            }

            // Fine shape. Edge e's children: 2e (from a) and 2e+1 (to b);
            // face f's spokes follow, one per side.
            var fineEdges: [(Int, Int)] = []
            fineEdges.reserveCapacity(2 * E + faceEdges.reduce(0) { $0 + $1.count })
            var fineSharp: [Double] = []
            for e in 0..<E {
                let (a, b) = edges[e]
                fineEdges.append((a, ep(e)))
                fineEdges.append((ep(e), b))
                let s = edgeSharp[e] == .infinity ? .infinity : max(edgeSharp[e] - 1, 0)
                fineSharp.append(s); fineSharp.append(s)
            }
            var spokeStart: [Int] = []
            for f in 0..<F {
                spokeStart.append(fineEdges.count)
                for e in faceEdges[f] {
                    fineEdges.append((ep(e), fp(f)))
                    fineSharp.append(0)
                }
            }
            func child(_ e: Int, at p: Int) -> Int { edges[e].0 == p ? 2 * e : 2 * e + 1 }
            var fineFaces: [[Int]] = []
            var fineFaceEdges: [[Int]] = []
            fineFaces.reserveCapacity(faceEdges.reduce(0) { $0 + $1.count })
            for f in 0..<F {
                let face = faces[f], fe = faceEdges[f], n = face.count
                for i in 0..<n {
                    let prev = (i + n - 1) % n
                    let v = face[i]
                    fineFaces.append([v, ep(fe[i]), fp(f), ep(fe[prev])])
                    fineFaceEdges.append([child(fe[i], at: v), spokeStart[f] + i, spokeStart[f] + prev, child(fe[prev], at: v)])
                }
            }
            let fineP = pointSharp.map { $0 == .infinity ? .infinity : max($0 - 1, 0) }
                + [Double](repeating: 0, count: E + F)
            let fine = Topology(pointCount: V + E + F, faces: fineFaces, edges: fineEdges, faceEdges: fineFaceEdges,
                                edgeSharp: fineSharp, pointSharp: fineP)
            return (fine, st)
        }
    }
}
