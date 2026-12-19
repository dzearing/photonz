import Foundation

// MARK: - Shell: a solid made hollow
//
// A solid of flat and round faces becomes a wall of one thickness, open where
// it is told to be. The result is faces, edges and corners like any other
// solid's, so it is drawn on, pushed, cut and rounded after: every face that
// stays gets a second face behind it, exactly the thickness away (a plane
// moved, a cylinder of another radius), each corner of which is where the
// moved faces meet, and every open face becomes the rim between the two.

extension ModelerBody {

    /// Hollows the solid `open` are faces of, leaving a wall `thickness`
    /// thick: in from the outside, or out from it when below 0. The faces
    /// named are open. Returns the faces inside, then the rims.
    @discardableResult
    public mutating func shell(open: [Int], thickness: Double) throws -> (inside: [Int], rims: [Int]) {
        let saved = self
        do { return try shellUnchecked(Set(open), thickness) } catch {
            self = saved
            throw error
        }
    }

    private mutating func shellUnchecked(_ open: Set<Int>, _ thickness: Double) throws -> (inside: [Int], rims: [Int]) {
        guard thickness.isFinite, abs(thickness) > Self.tolerance * 10 else { throw ModelerError.zeroDistance }
        guard let first = open.min() else { throw skinRefusal("name the face or faces to leave open: a hollow with no way in looks the same as a solid") }
        for f in open where faces[f] == nil { throw skinRefusal("there is no face \(f)") }
        let solid = Set(connectedFaces(from: first))
        guard open.isSubset(of: solid) else { throw skinRefusal("faces \(list(open)) are not all on one solid: shell one solid at a time") }
        guard open.count < solid.count else { throw skinRefusal("every face is open, so there is no wall left") }
        let uses = edgeUses()
        let mine = Set(solid.flatMap { (faces[$0]?.loops ?? []).flatMap { $0.map(\.edge) } })
        guard mine.allSatisfy({ uses[$0]?.count == 2 }) else {
            throw skinRefusal("face \(first) is on an open sheet, not a solid: push-pull a flat face to give it a thickness")
        }
        for f in open { if case .cylinder? = faces[f]?.surface { throw skinRefusal("face \(f) is round: open a flat face") } }
        let t = abs(thickness), outward = thickness < 0
        func mm(_ v: Double) -> String { ModelerFinisher.Builder.mm(v) }
        let before = self

        // Every face moved `t` the way the wall grows; open ones stay.
        func offset(_ f: Int) -> Double { open.contains(f) ? 0 : outward ? t : -t }
        func moved(_ f: Int) throws -> ModelerSurface {
            guard let s = faces[f]?.surface else { throw ModelerError.noSuchFace }
            let d = offset(f)
            switch s {
            case .plane(let p): return .plane(p.translated(by: p.normal * d))
            case .cylinder(var c):
                c.radius += c.outward ? d : -d
                guard c.radius > 1e-6 else { throw skinRefusal("\(mm(t)) is too thick: face \(f) is round with a radius of \(mm(abs(c.radius) + t)), so a wall there is less than that") }
                return .cylinder(c)
            }
        }
        var surfaces: [Int: ModelerSurface] = [:]
        for f in solid { surfaces[f] = try moved(f) }

        // Every corner, where the moved faces round it meet.
        var round: [Int: Set<Int>] = [:]
        for f in solid { for l in faces[f]?.loops ?? [] { for c in l { round[start(of: c), default: []].insert(f) } } }
        var other: [Int: Vec3] = [:]
        for (v, around) in round where !around.isSubset(of: open) {
            let walls = around.sorted().compactMap { surfaces[$0] }
            guard let p = Self.meeting(walls, near: position(v)) else {
                let q = position(v)
                throw skinRefusal(String(format: "the %d faces meeting at %.4g, %.4g, %.4g do not meet again %@ away, so there is no one corner for the wall there", around.count, q.x, q.y, q.z, mm(t)))
            }
            other[v] = p
        }

        // Every edge again, beside itself.
        let walled = mine.filter { e in (uses[e] ?? []).contains { !open.contains($0.face) } }
        var copyV: [Int: Int] = [:], copyE: [Int: Int] = [:]
        for v in other.keys.sorted() { copyV[v] = addVertex(other[v] ?? .zero) }
        for e in walled.sorted() {
            guard let edge = edges[e], let a = copyV[edge.start], let b = copyV[edge.end] else { throw ModelerError.noSuchEdge }
            var curve = edge.curve
            if case .arc(let centre, let axis, var radius) = edge.curve {
                var c = centre
                for u in uses[e] ?? [] {
                    switch faces[u.face]?.surface {
                    case .plane(let p)?: if abs(abs(p.normal.dot(axis)) - 1) < 1e-6 { c = c + p.normal * offset(u.face) }
                    case .cylinder(let s)?: if abs(s.radius - radius) < 1e-6 * max(1, radius), case .cylinder(let m)? = surfaces[u.face] { radius = m.radius }
                    case nil: break
                    }
                }
                // Two flat faces that are one plane move it once.
                if let p = other[edge.start] { c = c + axis * (p - c).dot(axis) }
                curve = .arc(centre: c, axis: axis, radius: radius)
            }
            let made = addEdge(curve, a, b)
            let now = Edge(curve: curve, start: a, end: b)
            let gone: Bool = if case .line = curve {
                (position(b) - position(a)).dot(position(edge.end) - position(edge.start)) <= Self.tolerance * t
            } else { abs(sweep(of: now) - sweep(of: edge)) > .pi }
            guard !gone else {
                let long = samples(of: e, detail: .coarse)
                let l = zip(long, long.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
                throw skinRefusal("\(mm(t)) is too thick: edge \(e) is \(mm(l)) long and has no room beside it")
            }
            copyE[e] = made
        }

        // The second side of the wall: each face that stays, turned over.
        var inside: [Int] = []
        for f in solid.subtracting(open).sorted() {
            guard let face = faces[f], let surface = surfaces[f] else { continue }
            let loops = face.loops.map { l in l.reversed().compactMap { c in copyE[c.edge].map { Coedge(edge: $0, forward: !c.forward) } } }
            // What is named stays outside: grown outward, it is the copy
            // that moves behind.
            inside.append(addFace(surface.flipped, loops))
        }

        // The rims.
        var rims: [Int] = [], across: [Int: Int] = [:]
        func bridge(_ v: Int) throws -> Int {
            if let e = across[v] { return e }
            guard let w = copyV[v] else { throw ModelerError.noSuchEdge }
            let e = addEdge(.line, v, w)
            across[v] = e
            return e
        }
        for f in open.sorted() {
            guard let face = faces[f] else { continue }
            faces[f] = nil
            var made: [[[Coedge]]] = []
            for (k, loop) in face.loops.enumerated() {
                let solidSide = loop.map { walled.contains($0.edge) }
                func behind(_ run: [Coedge]) -> [Coedge] { run.reversed().compactMap { c in copyE[c.edge].map { Coedge(edge: $0, forward: !c.forward) } } }
                if solidSide.allSatisfy({ $0 }) {
                    // Grown out, the wall lies on the other side of the loop.
                    let turned = (k == 0) == !outward
                    made.append(turned ? [loop, behind(loop)] : [behind(loop), loop])
                    continue
                }
                guard let from = loop.indices.first(where: { solidSide[$0] && !solidSide[($0 + loop.count - 1) % loop.count] }) else { continue }
                var run: [Coedge] = []
                for i in 0...loop.count {
                    let c = loop[(from + i) % loop.count]
                    if i < loop.count, solidSide[(from + i) % loop.count] { run.append(c); continue }
                    guard let a = run.first, let z = run.last else { continue }
                    for x in [loop[(from + i) % loop.count]] where !solidSide[(from + i) % loop.count] {
                        if case .arc? = edges[x.edge]?.curve { throw skinRefusal("two open faces meet along a curve: open one of them") }
                    }
                    let out = try bridge(end(of: z)), back = try bridge(start(of: a))
                    made.append([run + [Coedge(edge: out, forward: true)] + behind(run) + [Coedge(edge: back, forward: false)]])
                    run = []
                }
            }
            for (k, loops) in made.enumerated() {
                if k == 0 { faces[f] = Face(surface: face.surface, loops: loops); rims.append(f) } else { rims.append(addFace(face.surface, loops)) }
            }
        }
        if outward {
            // Grown out, the copies are the outside: every face keeps its id
            // and takes the place outside, and what was there is the hollow.
            for f in faces.keys.sorted() where solid.contains(f) || inside.contains(f) || rims.contains(f) {
                let turned = (faces[f]?.loops ?? []).map { $0.reversed().map(\.reversed) }
                faces[f]?.loops = turned
            }
            let kept = solid.subtracting(open).sorted()
            for (f, g) in zip(kept, inside) {
                guard let x = faces[f], let y = faces[g] else { continue }
                faces[f] = Face(surface: y.surface.flipped, loops: y.loops)
                faces[g] = Face(surface: x.surface.flipped, loops: x.loops)
            }
        }
        removeUnused()
        // Places along every new edge, to hold against the walls it had.
        var along: [Vec3] = []
        for e in copyE.values.sorted() where edges[e] != nil {
            let p = samples(of: e, detail: .coarse)
            for (a, b) in zip(p, p.dropFirst()) { for k in 0..<(p.count > 2 ? 1 : 12) { along.append(a + (b - a) * (Double(k) / 12)) } }
        }
        let wrong = check()
        guard wrong.isEmpty else {
            throw skinRefusal("\(mm(t)) is too thick here: the two sides of the wall run into each other")
        }
        try checkWall(since: before, solid.subtracting(open), along, t)
        pruneSoftenings()
        _ = try settleSoftenings(since: before)
        return (inside, rims)
    }

    private func list(_ ids: Set<Int>) -> String { ids.sorted().map(String.init).joined(separator: ", ") }

    /// Every new edge is a whole wall from every face of the old solid, so
    /// two walls never run into each other across a thin part of it.
    private func checkWall(since old: ModelerBody, _ walls: Set<Int>, _ places: [Vec3], _ t: Double) throws {
        let detail = ModelerDetail.standard
        for f in walls.sorted() {
            guard let face = old.faces[f] else { continue }
            let tris = old.faceTriangles(f, face, detail: detail)
            for p in places {
                for tri in tris where (ModelerSheet.closest(p, tri.0, tri.1, tri.2).0 - p).length < t - detail.chord * 2 - 1e-7 {
                    throw skinRefusal("\(ModelerFinisher.Builder.mm(t)) is too thick: the wall of face \(f) runs into another there")
                }
            }
        }
    }

    /// Where surfaces meet, starting from `near`; nil when they have no one
    /// place in common.
    static func meeting(_ walls: [ModelerSurface], near: Vec3) -> Vec3? {
        var p = near
        func miss(_ p: Vec3) -> Double { walls.reduce(0) { max($0, abs($1.distance(to: p))) } }
        for _ in 0..<60 {
            if miss(p) < 1e-12 { break }
            // The least step that closes every distance at once.
            var m = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3), r = [0.0, 0.0, 0.0]
            for w in walls {
                let n = w.normal(at: p), d = w.distance(to: p), c = [n.x, n.y, n.z]
                for i in 0..<3 { r[i] -= c[i] * d; for j in 0..<3 { m[i][j] += c[i] * c[j] } }
            }
            for i in 0..<3 { m[i][i] += 1e-8 }
            let (a, b, c) = (Vec3(m[0][0], m[1][0], m[2][0]), Vec3(m[0][1], m[1][1], m[2][1]), Vec3(m[0][2], m[1][2], m[2][2]))
            let det = a.dot(b.cross(c)), q = Vec3(r[0], r[1], r[2])
            guard abs(det) > 1e-30 else { return nil }
            p = p + Vec3(q.dot(b.cross(c)), a.dot(q.cross(c)), a.dot(b.cross(q))) * (1 / det)
        }
        return miss(p) < 1e-7 ? p : nil
    }
}
