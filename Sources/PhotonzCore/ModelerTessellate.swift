import Foundation

// MARK: - The modeler's faces as triangles
//
// The only place exact geometry becomes triangles: for drawing, export, the
// real-light renderer and the body's own measuring. Every edge is cut the same
// way for both faces that share it, so neighbouring faces meet without cracks;
// a cylinder is cut into strips round its axis, each strip running the length
// of the face, so its outline is as smooth as `ModelerDetail` asks and its
// shading is smooth at any detail because every corner carries the true normal.

public struct ModelerTriangle: Hashable, Sendable {
    public var face: Int
    public var a: Vec3
    public var b: Vec3
    public var c: Vec3
    /// On a softened edge's round or bevel: that edge.
    public var edge: Int?
    /// On the patch where softened edges meet at a corner: that corner.
    public var corner: Int?

    public init(face: Int, a: Vec3, b: Vec3, c: Vec3, edge: Int? = nil, corner: Int? = nil) {
        self.face = face
        self.a = a
        self.b = b
        self.c = c
        self.edge = edge
        self.corner = corner
    }
}

extension ModelerBody {

    /// Every face cut into triangles, each wound anticlockwise seen from the
    /// side its face looks to.
    public func triangles(detail: ModelerDetail) -> [ModelerTriangle] {
        if softenings?.isEmpty == false { return Self.triangles(of: softened(detail: detail)) }
        var out: [ModelerTriangle] = []
        for fid in faces.keys.sorted() {
            guard let f = faces[fid] else { continue }
            out += faceTriangles(fid, f, detail: detail).map { ModelerTriangle(face: fid, a: $0.0, b: $0.1, c: $0.2) }
        }
        return out
    }

    /// A softened body's triangles, each saying the round or corner patch
    /// it lies on.
    static func triangles(of soft: ModelerSoftened) -> [ModelerTriangle] {
        soft.triangles.map { t in
            var edge: Int?, corner: Int?
            switch t.owner {
            case .round(let e, _): edge = e
            case .corner(let v, _): corner = v
            case .face: break
            }
            return ModelerTriangle(face: t.owner.face, a: t.p.0, b: t.p.1, c: t.p.2, edge: edge, corner: corner)
        }
    }

    func faceTriangles(_ fid: Int, _ f: Face, detail: ModelerDetail) -> [(Vec3, Vec3, Vec3)] {
        let loops3D = f.loops.map { polygon(of: $0, detail: detail) }
        guard let outer = loops3D.first, outer.count >= 3 else { return [] }
        switch f.surface {
        case .plane(let plane):
            let flat = loops3D.map { $0.map(plane.local) }
            let all = loops3D.flatMap { $0 }
            return ModelerTriangulate.triangulate(outer: flat[0], holes: Array(flat.dropFirst())).map {
                (all[$0.0], all[$0.1], all[$0.2])
            }
        case .cylinder(let c):
            return cylinderTriangles(outer, on: c)
        }
    }

    /// A face on a cylinder: unrolled, cut into strips at every angle a corner
    /// of its outline sits at, each strip clipped and cut flat, then rolled
    /// back up.
    func cylinderTriangles(_ loop: [Vec3], on c: ModelerCylinder) -> [(Vec3, Vec3, Vec3)] {
        var flat: [(Double, Double)] = []
        var last: Double?
        for p in loop {
            var (angle, h) = c.parameters(of: p)
            if let l = last {
                while angle - l > .pi { angle -= 2 * .pi }
                while angle - l < -.pi { angle += 2 * .pi }
            }
            last = angle
            flat.append((angle, h))
        }
        var out: [(Vec3, Vec3, Vec3)] = []
        func add(_ p: [Vec3]) {
            let centre = (p[0] + p[1] + p[2]) / 3
            let n = (p[1] - p[0]).cross(p[2] - p[0])
            out.append(n.dot(c.normal(at: centre)) >= 0 ? (p[0], p[1], p[2]) : (p[0], p[2], p[1]))
        }
        if let ladder = Self.ladder(flat) {
            for t in ladder { add([t.0, t.1, t.2].map { loop[$0] }) }
            return out
        }
        var cuts: [Double] = []
        for a in flat.map(\.0).sorted() where cuts.last.map({ a - $0 > 1e-9 }) ?? true { cuts.append(a) }
        guard cuts.count >= 2 else { return [] }
        for k in 0..<(cuts.count - 1) {
            let lo = cuts[k], hi = cuts[k + 1]
            var piece = Self.clip(flat, keep: { $0.0 >= lo - 1e-12 }, at: { a, b in Self.cut(a, b, angle: lo) })
            piece = Self.clip(piece, keep: { $0.0 <= hi + 1e-12 }, at: { a, b in Self.cut(a, b, angle: hi) })
            guard piece.count >= 3 else { continue }
            for t in ModelerTriangulate.triangulate(outer: piece) {
                let p = [t.0, t.1, t.2].map { c.point(angle: piece[$0].0, height: piece[$0].1) }
                let centre = (p[0] + p[1] + p[2]) / 3
                let n = (p[1] - p[0]).cross(p[2] - p[0])
                if n.dot(c.normal(at: centre)) >= 0 {
                    out.append((p[0], p[1], p[2]))
                } else {
                    out.append((p[0], p[2], p[1]))
                }
            }
        }
        return out
    }

    /// A face on a cylinder that is a band between two rims (its unrolled
    /// outline two runs, each going one way round, joined at each end by a
    /// side straight along the cylinder or a point), as rungs between the
    /// rims' own corners: no corner is added, so the faces beside the rims
    /// (a top cut by a line, the bottom's whole circle) meet it with no
    /// crack, and no rung reaches further round than one step of either
    /// rim. Nil for any other outline (cut into strips instead).
    static func ladder(_ flat: [(Double, Double)]) -> [(Int, Int, Int)]? {
        let n = flat.count
        guard n >= 3, let lo = flat.map(\.0).min(), let hi = flat.map(\.0).max(), hi - lo > 1e-9 else { return nil }
        let eps = 1e-9
        // Each end: one run of corners in a row, straight along the
        // cylinder (a seam, and a pushed part of the rim starting at it).
        func run(_ at: (Int) -> Bool) -> [Int]? {
            let ids = Set((0..<n).filter(at))
            guard !ids.isEmpty, ids.count < n else { return nil }
            guard let first = ids.first(where: { !ids.contains(($0 + n - 1) % n) }) else { return nil }
            var out = [first]
            while ids.contains((out[out.count - 1] + 1) % n), out.count < ids.count { out.append((out[out.count - 1] + 1) % n) }
            guard out.count == ids.count else { return nil }
            if out.count > 2 {
                let rising = flat[out[1]].1 > flat[out[0]].1
                for k in 1..<out.count where (flat[out[k]].1 > flat[out[k - 1]].1) != rising { return nil }
            }
            return out
        }
        guard let left = run({ abs(flat[$0].0 - lo) <= eps }), let right = run({ abs(flat[$0].0 - hi) <= eps }),
              let leftLast = left.last, let rightFirst = right.first, let rightLast = right.last, let leftFirst = left.first else { return nil }
        func chain(from a: Int, to b: Int) -> [Int] {
            var out = [a]
            var k = a
            while k != b {
                k = (k + 1) % n
                out.append(k)
            }
            return out
        }
        // One rim takes the right end's run up to its last corner, the other
        // the left end's run after its last: every corner of both ends is on
        // a rim, the rims starting and ending side by side.
        let one = chain(from: leftLast, to: right.count > 1 ? right[right.count - 2] : rightFirst)
        let two = Array(chain(from: rightLast, to: left.count > 1 ? left[left.count - 2] : leftFirst).reversed())
        // Each rim runs one way round in short steps (a drawn arc's): a long
        // straight side across the cylinder (a seam turned off the axis when
        // a cap was spun) is cut into strips instead, which follow it round.
        for c in [one, two] {
            for k in 1..<c.count {
                let step = flat[c[k]].0 - flat[c[k - 1]].0
                if step < -eps || step > .pi / 8 { return nil }
            }
        }
        let span = max(hi - lo, (flat.map(\.1).max() ?? 0) - (flat.map(\.1).min() ?? 0))
        let flatArea = 1e-12 * span * span
        func area(_ t: (Int, Int, Int)) -> Double {
            let a = flat[t.0], b = flat[t.1], c = flat[t.2]
            return abs((b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0))
        }
        // Which run is the upper rim, and where a rim steps straight up or
        // down (a pushed part of a cut top): the face lies on one side of
        // such a step only, so its rung must reach a corner on that side.
        let oneIsUpper = one.map { flat[$0].1 }.reduce(0, +) / Double(one.count)
            > two.map { flat[$0].1 }.reduce(0, +) / Double(two.count)
        func step(_ c: [Int], _ k: Int, upper: Bool) -> (angle: Double, insideRight: Bool)? {
            guard k + 1 < c.count else { return nil }
            let p = flat[c[k]], q = flat[c[k + 1]]
            guard abs(q.0 - p.0) <= eps else { return nil }
            let rising = q.1 > p.1
            return (p.0, upper ? rising : !rising)
        }
        func reaches(_ s: (angle: Double, insideRight: Bool), _ third: Int) -> Bool {
            s.insideRight ? flat[third].0 > s.angle + eps : flat[third].0 < s.angle - eps
        }
        var tris: [(Int, Int, Int)] = []
        var i = 0, j = 0
        while i < one.count - 1 || j < two.count - 1 {
            let canOne = i < one.count - 1, canTwo = j < two.count - 1
            var alongOne = !canTwo || (canOne && flat[one[i + 1]].0 <= flat[two[j + 1]].0)
            if canOne, canTwo {
                let sOne = step(one, i, upper: oneIsUpper), sTwo = step(two, j, upper: !oneIsUpper)
                if let s = sOne, reaches(s, two[j]) {
                    alongOne = true
                } else if let s = sTwo, reaches(s, one[i]) {
                    alongOne = false
                } else if sOne != nil {
                    alongOne = false
                } else if sTwo != nil {
                    alongOne = true
                } else if abs(flat[one[i + 1]].0 - flat[two[j + 1]].0) <= eps {
                    // Both rims reach the same angle next: a rim about to step
                    // with the face on its left goes first, while the other
                    // rim's corner is still to the left.
                    if let s = step(one, i + 1, upper: oneIsUpper), !s.insideRight {
                        alongOne = true
                    } else if let s = step(two, j + 1, upper: !oneIsUpper), !s.insideRight {
                        alongOne = false
                    }
                }
            }
            let t = alongOne ? (one[i], one[i + 1], two[j]) : (two[j], two[j + 1], one[i])
            if alongOne { i += 1 } else { j += 1 }
            if t.0 != t.1, t.1 != t.2, t.0 != t.2, area(t) > flatArea { tris.append(t) }
        }
        // Rungs fanned over a thin part standing up from a rim cover ground
        // outside the outline: the rungs then add up to more than it holds,
        // and the strips cut the face instead.
        let covered = tris.map(area).reduce(0, +), holds = 2 * abs(ModelerTriangulate.signedArea(flat))
        guard abs(covered - holds) <= 1e-6 * max(holds, flatArea) else { return nil }
        return tris
    }

    static func cut(_ a: (Double, Double), _ b: (Double, Double), angle: Double) -> (Double, Double) {
        // The same edge cut from either strip gives the same point.
        let (p, q) = a.0 < b.0 || (a.0 == b.0 && a.1 < b.1) ? (a, b) : (b, a)
        let span = q.0 - p.0
        guard abs(span) > 0 else { return (angle, p.1) }
        let t = (angle - p.0) / span
        return (angle, p.1 + (q.1 - p.1) * t)
    }

    /// One side of a Sutherland-Hodgman clip.
    static func clip(_ poly: [(Double, Double)], keep: ((Double, Double)) -> Bool,
                     at cut: ((Double, Double), (Double, Double)) -> (Double, Double)) -> [(Double, Double)] {
        guard !poly.isEmpty else { return [] }
        var out: [(Double, Double)] = []
        for i in poly.indices {
            let cur = poly[i], prev = poly[(i + poly.count - 1) % poly.count]
            let ci = keep(cur), pi = keep(prev)
            if ci {
                if !pi { out.append(cut(prev, cur)) }
                out.append(cur)
            } else if pi {
                out.append(cut(prev, cur))
            }
        }
        return out
    }

    /// The body as a mesh the renderer draws: one named surface per face
    /// ("Face<id>", a name the USDZ file keeps as it is), true normals at every corner, and texture coordinates
    /// in metres across each face.
    /// `sweepDetail` cuts sweeps at another detail than the faces: the view
    /// draws a sweep whose path point is being dragged at the coarse cut its
    /// check already made, and at `detail` again where the point lands.
    public func mesh(detail: ModelerDetail = .standard, cageLevel: ModelerCageLevel = .render,
                     sweepDetail: ModelerDetail? = nil) -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        // Where each surface is in the mesh, by name.
        var places: [String: Int] = [:]
        if softenings?.isEmpty == false {
            for t in softened(detail: detail).triangles {
                let name: String
                switch t.owner {
                case .face(let f): name = "Face\(f)"
                case .round(let e, _): name = "Round\(e)"
                case .corner(let v, _): name = "Corner\(v)"
                }
                let ids = [(t.p.0, t.n.0), (t.p.1, t.n.1), (t.p.2, t.n.2)].map { p, n -> UInt32 in
                    let uv = SIMD2(Float(p.x + p.z), Float(p.y))
                    return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)), uv)
                }
                mesh.triangle(name, ids[0], ids[1], ids[2], places: &places)
            }
        }
        for fid in faces.keys.sorted() where softenings?.isEmpty != false {
            guard let f = faces[fid] else { continue }
            let name = "Face\(fid)"
            for t in faceTriangles(fid, f, detail: detail) {
                var ids: [UInt32] = []
                for p in [t.0, t.1, t.2] {
                    let n = f.surface.normal(at: p)
                    let uv: SIMD2<Float>
                    switch f.surface {
                    case .plane(let plane):
                        let (a, b) = plane.local(p)
                        uv = SIMD2(Float(a), Float(b))
                    case .cylinder(let c):
                        let (angle, h) = c.parameters(of: p)
                        uv = SIMD2(Float(angle * c.radius), Float(h))
                    }
                    ids.append(mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)),
                                           SIMD3(Float(n.x), Float(n.y), Float(n.z)), uv))
                }
                mesh.triangle(name, ids[0], ids[1], ids[2], places: &places)
            }
        }
        // What is cut into panels or given a thickness, each panel a named
        // surface of its own ("Panel<id>") and the rest under the name it has
        // whole.
        let done = finishedPieces(detail: sweepDetail ?? detail, cageLevel: cageLevel)
        let finished = Set(done.map(\.target)), apart = finishedMembers(finished)
        for piece in done {
            let m = piece.mesh
            let ids = m.positions.indices.map { i -> UInt32 in
                let p = m.positions[i], n = m.normals[i], uv = m.uvs[i]
                return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)),
                                   SIMD2(Float(uv.0), Float(uv.1)))
            }
            for (t, o) in zip(m.triangles, piece.owner) { mesh.triangle(surfaceName(piece, o), ids[t.0], ids[t.1], ids[t.2], places: &places) }
        }
        // Sweeps, one named surface each ("Sweep<id>"), smooth where the
        // profile and path are smooth.
        for (id, m) in sweepMeshes(detail: sweepDetail ?? detail) where !finished.contains(id) {
            let ids = m.positions.indices.map { i -> UInt32 in
                let p = m.positions[i], n = m.normals[i], uv = m.uvs[i]
                return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)),
                                   SIMD2(Float(uv.0), Float(uv.1)))
            }
            for t in m.triangles { mesh.triangle("Sweep\(id)", ids[t.0], ids[t.1], ids[t.2], places: &places) }
        }
        // Smooth objects, one named surface each ("Cage<id>"), at the
        // level asked for: the view's while modelling, the render's for the
        // canvas, the real-light render and export.
        for (id, m) in cageMeshes(cageLevel) where !finished.contains(id) {
            let ids = m.positions.indices.map { i -> UInt32 in
                let p = m.positions[i], n = m.normals[i]
                return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)),
                                   SIMD2(Float(p.x + p.z), Float(p.y)))
            }
            for t in m.triangles { mesh.triangle("Cage\(id)", ids[t.0], ids[t.1], ids[t.2], places: &places) }
        }
        // Sculpts, one named surface each ("Sculpt<id>"), shaded smooth.
        for id in (sculpts ?? [:]).keys.sorted() {
            guard let m = sculpts?[id]?.mesh else { continue }
            mesh.append("Sculpt\(id)", m)
        }
        // Surfaces made from curves, one named surface each ("Surface<id>"),
        // lit by the surface's own facing.
        for (id, m) in skinMeshes(detail: sweepDetail ?? detail) where !apart.contains(id) {
            let ids = m.positions.indices.map { i -> UInt32 in
                let p = m.positions[i], n = m.normals[i], uv = m.uvs[i]
                return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)),
                                   SIMD2(Float(uv.0), Float(uv.1)))
            }
            for t in m.triangles { mesh.triangle("Surface\(id)", ids[t.0], ids[t.1], ids[t.2], places: &places) }
        }
        // Shapes (closed flat paths drawn with the Pen), filled as a face is
        // ("Shape<id>").
        let madeInto = skinPaths
        for id in (paths ?? [:]).keys.sorted() where !madeInto.contains(id) {
            guard let (n, tris) = shapeTriangles(id, detail: detail) else { continue }
            let plane = ModelerPlane(origin: paths?[id]?.start ?? .zero, normal: n)
            for t in tris {
                let ids = [t.0, t.1, t.2].map { p -> UInt32 in
                    let (a, b) = plane.local(p)
                    return mesh.vertex(SIMD3(Float(p.x), Float(p.y), Float(p.z)), SIMD3(Float(n.x), Float(n.y), Float(n.z)),
                                       SIMD2(Float(a), Float(b)))
                }
                mesh.triangle("Shape\(id)", ids[0], ids[1], ids[2], places: &places)
            }
        }
        let (lo, hi) = mesh.bounds
        mesh.extent = hi - lo
        return mesh
    }
}

// MARK: - What is lit with a pick

extension ModelerBody {
    /// The surfaces a mesh names that `faces` stand for when they are picked:
    /// each face, and every round and rounded corner lying wholly between
    /// them, so a rounded solid picked whole is lit whole.
    public func surfaces(ofFaces faces: Set<Int>) -> Set<String> {
        var out = Set(faces.map { "Face\($0)" })
        guard faces.count > 1, let softenings, !softenings.isEmpty else { return out }
        let uses = edgeUses()
        var bare: Set<Int> = [], held: Set<Int> = []
        for id in softenings.keys {
            guard let edge = edges[id] else { continue }
            if (uses[id] ?? []).allSatisfy({ faces.contains($0.face) }) {
                out.insert("Round\(id)")
                held.formUnion([edge.start, edge.end])
            } else {
                bare.formUnion([edge.start, edge.end])
            }
        }
        for v in held.subtracting(bare) { out.insert("Corner\(v)") }
        return out
    }

    /// `edges` without the lines round faces are closed along: each is walked
    /// both ways by one curved face, never drawn, and nothing a person picks.
    public func withoutSeams(_ edges: some Sequence<Int>) -> [Int] {
        let uses = edgeUses()
        return edges.filter { id in
            guard let on = uses[id], on.count == 2, on[0].face == on[1].face else { return true }
            if case .plane? = faces[on[0].face]?.surface { return true }
            return false
        }
    }
}
