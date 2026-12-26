import Foundation

// MARK: - Drawing across a face's edges, and erasing
//
// A shape or a line drawn on a flat face is cut into the face where it lies
// on it (an imprint): every edge of the face it touches or crosses is split
// there, the part of it that runs past the face or over one of its edges is
// dropped, a loose end that divides nothing is dropped with it, and the face
// re-forms into the pieces it now encloses. So a door drawn down to the floor
// splits its wall, a line drawn past both sides of a face splits it in two
// with no overshoot left behind, and a circle centred on an edge cuts a true
// half disc.
//
// The pieces are found the usual way for a planar arrangement: every edge
// walked each way it can be walked (the face's own edges only the way the face
// walks them, the new ones both ways), and from each, at its far corner, the
// next edge is the first one turning clockwise from straight back, which keeps
// the piece being traced on the left. Loops that come out anticlockwise are
// outlines, clockwise ones holes, each hole going to the smallest outline
// round it. Erasing a line between two pieces of one flat face traces the
// two faces' loops together the same way.
//
// Everything is checked afterwards like any other step: a sound body or no
// change at all.

extension ModelerBody {

    /// How close two points on a face may be and still be the same point while
    /// cutting lines into it (metres).
    static let imprintTolerance = 1e-5

    // MARK: Public steps

    /// Draws a run of straight lines on a flat face. Wherever the run crosses
    /// or touches the face's edges they are split, the parts past the face are
    /// dropped, and the pieces the face is divided into become faces of their
    /// own. Returns those pieces (the largest keeps the face's id). Throws
    /// `outsideFace` and changes nothing when the line divides nothing.
    @discardableResult
    public mutating func drawLine(_ points: [Vec3], on faceID: Int) throws -> [Int] {
        let saved = self
        do {
            guard let f = faces[faceID] else { throw ModelerError.noSuchFace }
            guard case .plane(let plane) = f.surface else { throw ModelerError.notAFlatFace }
            var pts: [Vec3] = []
            for p in points where p.isFiniteVector {
                if let last = pts.last, (last - p).length <= Self.imprintTolerance { continue }
                pts.append(p)
            }
            guard pts.count >= 2 else { throw ModelerError.tooFewCorners }
            let size = Self.size(of: pts + polygon(of: f.loops.first ?? [], detail: .coarse))
            for p in pts where abs(plane.distance(to: p)) > Self.flatness(size: size) { throw ModelerError.notFlat }
            let flat = pts.map { plane.local(plane.project($0)) }
            let curves = (0..<(flat.count - 1)).map { Curve2.line(flat[$0], flat[$0 + 1]) }
            let pieces = try imprintUnchecked(faceID, plane: plane, curves: curves)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return pieces.map(\.id)
        } catch {
            self = saved
            throw error
        }
    }

    /// A closed shape cut into a flat face where it overlaps it; the drawn
    /// face returned is the largest piece inside the shape.
    mutating func imprintOutline(_ outline: ModelerOutline, on faceID: Int) throws -> Int {
        let saved = self
        do {
            guard let f = faces[faceID] else { throw ModelerError.noSuchFace }
            guard case .plane(let plane) = f.surface else { throw ModelerError.notAFlatFace }
            let curves: [Curve2]
            let inside: ((Double, Double)) -> Bool
            switch outline {
            case .circle(let centre, let radius):
                guard radius > Self.tolerance, radius.isFinite, centre.isFiniteVector else { throw ModelerError.tooFewCorners }
                guard abs(plane.distance(to: centre)) <= Self.flatness(size: radius) else { throw ModelerError.notFlat }
                let c = plane.local(plane.project(centre))
                curves = [Curve2.arc(centre: c, radius: radius, start: 0, sweep: 2 * .pi)]
                inside = { q in hypot(q.0 - c.0, q.1 - c.1) < radius }
            case .polygon(let raw):
                var pts: [Vec3] = []
                for p in raw where p.isFiniteVector {
                    if let last = pts.last, (last - p).length <= Self.tolerance { continue }
                    pts.append(p)
                }
                while pts.count > 1, let first = pts.first, let last = pts.last, (first - last).length <= Self.tolerance {
                    pts.removeLast()
                }
                guard pts.count >= 3 else { throw ModelerError.tooFewCorners }
                let size = Self.size(of: pts)
                for p in pts where abs(plane.distance(to: p)) > Self.flatness(size: size) { throw ModelerError.notFlat }
                let flat = pts.map { plane.local(plane.project($0)) }
                guard abs(ModelerTriangulate.signedArea(flat)) > Self.tolerance * size else { throw ModelerError.tooFewCorners }
                if ModelerTriangulate.crossesItself(flat) { throw ModelerError.wouldBreak("the outline crosses itself") }
                curves = flat.indices.map { Curve2.line(flat[$0], flat[($0 + 1) % flat.count]) }
                inside = { q in ModelerTriangulate.contains(flat, q, strictly: true) }
            }
            let pieces = try imprintUnchecked(faceID, plane: plane, curves: curves)
            let drawn = pieces.filter { inside($0.interior) }.max { $0.area < $1.area }
            guard let drawn else { throw ModelerError.outsideFace }
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return drawn.id
        } catch {
            self = saved
            throw error
        }
    }

    /// Erases an edge. Between two pieces of one flat face it joins them into
    /// one, and any line left dangling inside goes too; the only edge of an
    /// open face takes that face away. An edge where two faces meet at an angle
    /// is refused (`wouldOpen`): erasing it would open the solid. Returns the
    /// joined face, nil when a face went.
    @discardableResult
    public mutating func erase(edge edgeID: Int) throws -> Int? {
        let saved = self
        do {
            let joined = try eraseUnchecked(edgeID)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return joined
        } catch {
            self = saved
            throw error
        }
    }

    /// Whether `erase` could take this edge away and leave every solid shut:
    /// a line on its own, on an open face, or across one flat face.
    public func canErase(_ edgeID: Int) -> Bool {
        guard edges[edgeID] != nil else { return false }
        let uses = edgeUses()[edgeID] ?? []
        guard uses.count == 2 else { return uses.count < 2 }
        guard let a = faces[uses[0].face], let b = faces[uses[1].face] else { return false }
        if uses[0].face == uses[1].face {
            if case .plane = a.surface { return true }
            return false
        }
        return a.surface.coincidence(with: b.surface, tolerance: Self.tolerance * 100) == 1
    }

    /// The edge passing nearest `p`, if any passes within `within`.
    public func edge(nearest p: Vec3, within: Double) -> Int? {
        var best: (Int, Double)?
        for eid in edges.keys.sorted() {
            let s = samples(of: eid, detail: .standard)
            for i in 0..<max(0, s.count - 1) {
                let d = Self.distance(from: p, toSegment: s[i], s[i + 1])
                if d <= within, d < (best?.1 ?? .infinity) { best = (eid, d) }
            }
        }
        return best?.0
    }

    static func distance(from p: Vec3, toSegment a: Vec3, _ b: Vec3) -> Double {
        let ab = b - a
        let len2 = ab.dot(ab)
        let t = len2 > 0 ? max(0, min(1, (p - a).dot(ab) / len2)) : 0
        return (a + ab * t - p).length
    }

    // MARK: Erasing

    mutating func eraseUnchecked(_ edgeID: Int) throws -> Int? {
        guard edges[edgeID] != nil else { throw ModelerError.noSuchEdge }
        let uses = edgeUses()[edgeID] ?? []
        switch uses.count {
        case 0:
            edges[edgeID] = nil
            looseEdges?.remove(edgeID)
            removeUnused()
            return nil
        case 1:
            faces[uses[0].face] = nil
            removeUnused()
            return nil
        case 2:
            let a = uses[0].face, b = uses[1].face
            guard let fa = faces[a], let fb = faces[b] else { throw ModelerError.noSuchFace }
            guard a == b || fa.surface.coincidence(with: fb.surface, tolerance: Self.tolerance * 100) == 1 else {
                throw ModelerError.wouldOpen
            }
            try joinFlat(across: edgeID)
            removeUnused()
            tidy()
            return faces[a] != nil ? a : nil
        default:
            throw ModelerError.wouldBreak("the edge is shared by \(uses.count) faces")
        }
    }

    /// Takes an edge out from between two pieces of one flat face (or out of
    /// the one face walking it both ways) and traces the face they make. The
    /// edges left walked by nothing are the caller's to tidy or keep.
    mutating func joinFlat(across edgeID: Int) throws {
        let uses = edgeUses()[edgeID] ?? []
        guard uses.count == 2, let fa = faces[uses[0].face], let fb = faces[uses[1].face] else { throw ModelerError.noSuchFace }
        let a = uses[0].face, b = uses[1].face
        guard case .plane(let plane) = fa.surface else { throw ModelerError.notAFlatFace }
        var halves: [Coedge] = []
        for f in a == b ? [fa] : [fa, fb] { for l in f.loops { halves += l.filter { $0.edge != edgeID } } }
        edges[edgeID] = nil
        // A line left joining a hole to the outline divides nothing once
        // the faces are one: it goes too.
        var pieces: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] = []
        for _ in 0..<(halves.count + 1) {
            do {
                pieces = try facesFromHalves(halves, plane: plane)
                break
            } catch let Bridge.edge(id) {
                halves.removeAll { $0.edge == id }
                edges[id] = nil
            }
        }
        guard !pieces.isEmpty else { throw ModelerError.wouldBreak("nothing left to join") }
        faces[a] = nil
        faces[b] = nil
        for (i, p) in pieces.enumerated() {
            if i == 0 {
                faces[a] = Face(surface: fa.surface, loops: p.loops)
            } else {
                _ = addFace(fa.surface, p.loops)
            }
        }
    }

    // MARK: Cutting lines into a face

    struct Piece {
        var id: Int
        var area: Double
        var interior: (Double, Double)
    }

    /// Cuts `curves` (in the face's plane's own two directions) into a flat
    /// face, re-forming it into the pieces they divide it into. Unchecked: the
    /// callers check and roll back.
    mutating func imprintUnchecked(_ faceID: Int, plane: ModelerPlane, curves: [Curve2]) throws -> [Piece] {
        let tol = Self.imprintTolerance
        guard let original = faces[faceID] else { throw ModelerError.noSuchFace }

        // 1. Split the face's own edges wherever a new curve meets them.
        var rounds = 0
        splitting: while rounds < 10_000 {
            rounds += 1
            guard let face = faces[faceID] else { throw ModelerError.noSuchFace }
            for eid in Self.edgeIDs(of: face) {
                guard let e = edges[eid] else { continue }
                let bc = curve2(eid, plane: plane)
                let a = plane.local(position(e.start)), b = plane.local(position(e.end))
                for nc in curves {
                    for p in Curve2.meetings(bc, nc, tol: tol) {
                        if Curve2.gap(p, a) <= tol || Curve2.gap(p, b) <= tol { continue }
                        guard bc.parameter(of: p, tol: tol) != nil else { continue }
                        _ = splitEdge(eid, at: point3D(bc.snapped(p), on: plane, edge: e))
                        continue splitting
                    }
                }
            }
            break
        }

        // 2. Cut each new curve into pieces at every corner of the face it
        // meets, and keep the pieces that run across the face.
        guard let face = faces[faceID] else { throw ModelerError.noSuchFace }
        let boundary = Self.edgeIDs(of: face)
        let boundaryCurves = boundary.map { curve2($0, plane: plane) }
        var boundaryCorners: [(id: Int, at: (Double, Double))] = []
        var seenCorner = Set<Int>()
        for eid in boundary {
            guard let e = edges[eid] else { continue }
            for v in [e.start, e.end] where seenCorner.insert(v).inserted {
                boundaryCorners.append((v, plane.local(position(v))))
            }
        }
        let fine = face.loops.map { polygon(of: $0, detail: .standard).map(plane.local) }
        guard let outer = fine.first else { throw ModelerError.noSuchFace }

        var newCorners: [(id: Int, at: (Double, Double))] = []
        func corner(_ p: (Double, Double), on c: Curve2) -> Int {
            if let hit = boundaryCorners.first(where: { Curve2.gap($0.at, p) <= tol }) { return hit.id }
            if let hit = newCorners.first(where: { Curve2.gap($0.at, p) <= tol }) { return hit.id }
            let id = addVertex(plane.point(p.0, p.1))
            newCorners.append((id, p))
            return id
        }

        struct Cut {
            var curve: Curve2
            var t0: Double
            var t1: Double
            var start: Int
            var end: Int
            var mid: (Double, Double)
        }
        var cuts: [Cut] = []
        for nc in curves {
            var ts: [Double] = nc.isClosed ? [] : [0, 1]
            for bc in boundaryCurves {
                for p in Curve2.meetings(bc, nc, tol: tol) {
                    if let t = nc.parameter(of: p, tol: tol) { ts.append(t) }
                }
            }
            for c in boundaryCorners {
                if let t = nc.parameter(of: c.at, tol: tol) { ts.append(t) }
            }
            ts.sort()
            var params: [Double] = []
            for t in ts {
                if let last = params.last, Curve2.gap(nc.point(at: t), nc.point(at: last)) <= tol { continue }
                params.append(t)
            }
            if nc.isClosed, params.count > 1, let first = params.first, let last = params.last,
               Curve2.gap(nc.point(at: first), nc.point(at: last)) <= tol {
                params.removeLast()
            }
            var spans: [(Double, Double)] = []
            if nc.isClosed {
                if params.isEmpty {
                    spans = [(0, 1)]
                } else {
                    for i in params.indices {
                        let t0 = params[i]
                        let t1 = i + 1 < params.count ? params[i + 1] : params[0] + 1
                        spans.append((t0, t1))
                    }
                }
            } else {
                for i in 0..<max(0, params.count - 1) { spans.append((params[i], params[i + 1])) }
            }
            for (t0, t1) in spans {
                guard nc.length(from: t0, to: t1) > tol * 2 else { continue }
                let mid = nc.point(at: (t0 + t1) / 2)
                // Running along one of the face's edges: that edge is already there.
                if boundaryCurves.contains(where: { $0.parameter(of: mid, tol: tol) != nil }) { continue }
                guard ModelerTriangulate.contains(outer, mid, strictly: true) else { continue }
                if fine.dropFirst().contains(where: { ModelerTriangulate.contains($0, mid, strictly: false) }) { continue }
                let whole = nc.isClosed && params.isEmpty
                let s = corner(nc.point(at: t0), on: nc)
                let e = whole ? s : corner(nc.point(at: t1), on: nc)
                cuts.append(Cut(curve: nc, t0: t0, t1: t1, start: s, end: e, mid: mid))
            }
        }

        // 3. A loose end divides nothing: drop it, and whatever it hung from.
        var degree: [Int: Int] = [:]
        for l in face.loops { for c in l { degree[start(of: c), default: 0] += 2 } }
        for c in cuts {
            degree[c.start, default: 0] += 1
            degree[c.end, default: 0] += 1
        }
        var pruned = true
        while pruned {
            pruned = false
            for i in cuts.indices.reversed() where degree[cuts[i].start] == 1 || degree[cuts[i].end] == 1 {
                degree[cuts[i].start, default: 0] -= 1
                degree[cuts[i].end, default: 0] -= 1
                cuts.remove(at: i)
                pruned = true
            }
        }
        guard !cuts.isEmpty else { throw ModelerError.outsideFace }

        // 4. The cuts become edges, and the face re-forms from its own edges
        // and the new ones walked both ways. A new edge a loop walks both
        // ways divides nothing (a bridge to a hole): it goes, and the loops
        // are traced again.
        var newEdges: [Int] = []
        for c in cuts {
            let curve: ModelerCurve
            switch c.curve {
            case .line:
                curve = .line
            case .arc(let centre, let r, _, let sweep):
                curve = .arc(centre: plane.point(centre.0, centre.1), axis: sweep > 0 ? plane.normal : -plane.normal, radius: r)
            }
            newEdges.append(addEdge(curve, c.start, c.end))
        }
        var own: [Coedge] = []
        for l in face.loops { own += l }
        var pieces: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] = []
        for _ in 0..<(newEdges.count + 1) {
            let halves = own + newEdges.flatMap { [Coedge(edge: $0, forward: true), Coedge(edge: $0, forward: false)] }
            do {
                pieces = try facesFromHalves(halves, plane: plane)
                break
            } catch let Bridge.edge(id) {
                newEdges.removeAll { $0 == id }
                edges[id] = nil
                guard !newEdges.isEmpty else { throw ModelerError.outsideFace }
            }
        }
        guard pieces.count >= 2 else { throw ModelerError.outsideFace }

        // 5. The largest piece keeps the face's id.
        var out: [Piece] = []
        for (i, p) in pieces.enumerated() {
            let id: Int
            if i == 0 {
                faces[faceID] = Face(surface: original.surface, loops: p.loops)
                id = faceID
            } else {
                id = addFace(original.surface, p.loops)
            }
            out.append(Piece(id: id, area: p.area, interior: p.interior))
        }
        removeUnused()
        return out
    }

    /// A new edge a traced loop walks both ways.
    enum Bridge: Error { case edge(Int) }

    /// Faces traced from half edges lying on one plane: each loop is followed
    /// by turning as far clockwise from straight back as it can at every
    /// corner. Returns each face's loops (outline first), its area and a point
    /// inside it, largest first.
    func facesFromHalves(_ halves: [Coedge], plane: ModelerPlane,
                         outerRims: Bool = false) throws -> [(loops: [[Coedge]], area: Double, interior: (Double, Double))] {
        var leaving: [Int: [Int]] = [:]
        for (i, h) in halves.enumerated() { leaving[start(of: h), default: []].append(i) }
        func direction(_ h: Coedge, atStart: Bool) -> (Double, Double) {
            guard let e = edges[h.edge] else { return (0, 0) }
            let v = atStart ? start(of: h) : end(of: h)
            let p = plane.local(position(v))
            var d: (Double, Double)
            switch e.curve {
            case .line:
                let a = plane.local(position(e.start)), b = plane.local(position(e.end))
                d = (b.0 - a.0, b.1 - a.1)
            case .arc(let c3, let axis, _):
                let c = plane.local(c3)
                d = (-(p.1 - c.1), p.0 - c.0)
                if axis.dot(plane.normal) < 0 { d = (-d.0, -d.1) }
            }
            if !h.forward { d = (-d.0, -d.1) }
            let len = hypot(d.0, d.1)
            return len > 0 ? (d.0 / len, d.1 / len) : (0, 0)
        }
        var used = Set<Int>()
        var cycles: [[Coedge]] = []
        for first in halves.indices where !used.contains(first) {
            var cycle: [Coedge] = []
            var cur = first
            var steps = 0
            while true {
                guard used.insert(cur).inserted else { throw ModelerError.wouldBreak("the lines cross over each other") }
                cycle.append(halves[cur])
                steps += 1
                if steps > halves.count + 1 { throw ModelerError.wouldBreak("a loop never closed") }
                let h = halves[cur]
                let back = direction(h, atStart: false)
                let r = (-back.0, -back.1)
                let rAngle = atan2(r.1, r.0)
                var best: (Int, Double)?
                for cand in leaving[end(of: h)] ?? [] {
                    let c = halves[cand]
                    let twin = c.edge == h.edge && c.forward != h.forward
                    let d = direction(c, atStart: true)
                    var cw = (rAngle - atan2(d.1, d.0)).truncatingRemainder(dividingBy: 2 * .pi)
                    if cw < 0 { cw += 2 * .pi }
                    if cw <= 1e-12 || twin { cw = 2 * .pi + (twin ? 1 : 0) }
                    if cw < (best?.1 ?? .infinity) { best = (cand, cw) }
                }
                guard let next = best?.0 else { throw ModelerError.wouldBreak("a line ends in the middle of the face") }
                if next == first { break }
                cur = next
            }
            cycles.append(cycle)
        }

        // A loop walking an edge there and back: the edge divides nothing.
        var loops: [[Coedge]] = []
        for var cycle in cycles {
            var removed = true
            while removed, cycle.count >= 2 {
                removed = false
                for i in cycle.indices {
                    let j = (i + 1) % cycle.count
                    if i != j, cycle[i].edge == cycle[j].edge, cycle[i].forward != cycle[j].forward {
                        if j > i {
                            cycle.remove(at: j)
                            cycle.remove(at: i)
                        } else {
                            cycle.remove(at: i)
                            cycle.remove(at: j)
                        }
                        removed = true
                        break
                    }
                }
            }
            if cycle.isEmpty { continue }
            var seen = Set<Int>()
            for c in cycle where !seen.insert(c.edge).inserted { throw Bridge.edge(c.edge) }
            // A loop that passes one corner twice is two loops meeting there.
            loops += splitPinched(cycle)
        }

        var outlines: [(loop: [Coedge], flat: [(Double, Double)], area: Double)] = []
        var holes: [(loop: [Coedge], flat: [(Double, Double)])] = []
        for l in loops {
            let flat = polygon(of: l, detail: .standard).map(plane.local)
            let area = ModelerTriangulate.signedArea(flat)
            // A sliver a shape cuts off past a corner is a real piece, however
            // thin: only a loop enclosing nothing at all is refused.
            if area > 1e-14 { outlines.append((l, flat, area)) }
            else if area < -1e-14 { holes.append((l, flat)) }
            else { throw ModelerError.wouldBreak("a loop with no area") }
        }
        var result: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] =
            outlines.map { ([$0.loop], $0.area, (0, 0)) }
        for h in holes {
            guard let c = h.loop.first else { continue }
            let m = plane.local(middle(of: c).point)
            var best: (Int, Double)?
            for (i, o) in outlines.enumerated() where o.area < (best?.1 ?? .infinity) {
                if ModelerTriangulate.contains(o.flat, m, strictly: true) { best = (i, o.area) }
            }
            // Walking every edge both ways, the rim round each separate
            // drawing is a loop round nothing: no face's hole.
            guard let b = best else {
                if outerRims { continue }
                throw ModelerError.wouldBreak("a hole outside every face")
            }
            result[b.0].loops.append(h.loop)
            result[b.0].area += ModelerTriangulate.signedArea(h.flat)
        }
        for i in result.indices {
            let flat = result[i].loops.map { polygon(of: $0, detail: .coarse).map(plane.local) }
            result[i].interior = Self.pointInside(flat)
        }
        return result.sorted { $0.area > $1.area }
    }

    /// A loop that visits a corner twice, split there into the loops it is.
    func splitPinched(_ cycle: [Coedge]) -> [[Coedge]] {
        var stack = [cycle]
        var out: [[Coedge]] = []
        while let c = stack.popLast() {
            var at: [Int: Int] = [:]
            var split = false
            for (i, ce) in c.enumerated() {
                let v = start(of: ce)
                if let j = at[v] {
                    stack.append(Array(c[j..<i]))
                    stack.append(Array(c[..<j] + c[i...]))
                    split = true
                    break
                }
                at[v] = i
            }
            if !split { out.append(c) }
        }
        return out
    }

    /// A point well inside a face given as loops (outline first): the middle
    /// of its biggest triangle.
    static func pointInside(_ loops: [[(Double, Double)]]) -> (Double, Double) {
        guard let outer = loops.first, !outer.isEmpty else { return (0, 0) }
        let holes = Array(loops.dropFirst())
        let all = outer + holes.flatMap { $0 }
        var best: ((Double, Double), Double)?
        for t in ModelerTriangulate.triangulate(outer: outer, holes: holes) {
            let a = all[t.0], b = all[t.1], c = all[t.2]
            let area = abs(ModelerTriangulate.cross(a, b, c))
            if area > (best?.1 ?? -1) { best = (((a.0 + b.0 + c.0) / 3, (a.1 + b.1 + c.1) / 3), area) }
        }
        return best?.0 ?? outer[0]
    }

    static func edgeIDs(of face: Face) -> [Int] {
        var seen = Set<Int>()
        var out: [Int] = []
        for l in face.loops { for c in l where seen.insert(c.edge).inserted { out.append(c.edge) } }
        return out
    }

    /// An edge as a curve in a plane's own two directions, from its start to
    /// its end.
    func curve2(_ edgeID: Int, plane: ModelerPlane) -> Curve2 {
        guard let e = edges[edgeID] else { return .line((0, 0), (0, 0)) }
        let a = plane.local(position(e.start)), b = plane.local(position(e.end))
        switch e.curve {
        case .line:
            return .line(a, b)
        case .arc(let c3, let axis, let r):
            let c = plane.local(c3)
            let s = axis.dot(plane.normal) >= 0 ? 1.0 : -1.0
            return .arc(centre: c, radius: r, start: atan2(a.1 - c.1, a.0 - c.0), sweep: s * sweep(of: e))
        }
    }

    /// A point found in the plane, put back in space exactly on the edge it
    /// splits.
    func point3D(_ p: (Double, Double), on plane: ModelerPlane, edge: Edge) -> Vec3 {
        let q = plane.point(p.0, p.1)
        if case .arc(let c, let axis, let r) = edge.curve {
            let d = q - c
            let flat = d - axis * d.dot(axis)
            if flat.length > 0 { return c + flat.normalized * r }
        }
        return q
    }
}

// MARK: - Curves in a plane

/// A line or an arc in a plane's own two directions, run from t = 0 to 1.
enum Curve2 {
    case line((Double, Double), (Double, Double))
    /// Angles in radians from the plane's first direction; a negative sweep
    /// runs clockwise. A sweep of a whole turn is a circle.
    case arc(centre: (Double, Double), radius: Double, start: Double, sweep: Double)

    var isClosed: Bool {
        if case .arc(_, _, _, let sweep) = self { return abs(abs(sweep) - 2 * .pi) < 1e-12 }
        return false
    }

    func point(at t: Double) -> (Double, Double) {
        switch self {
        case .line(let a, let b):
            return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
        case .arc(let c, let r, let a0, let sweep):
            let a = a0 + sweep * t
            return (c.0 + r * cos(a), c.1 + r * sin(a))
        }
    }

    func length(from t0: Double, to t1: Double) -> Double {
        switch self {
        case .line(let a, let b): return hypot(b.0 - a.0, b.1 - a.1) * abs(t1 - t0)
        case .arc(_, let r, _, let sweep): return r * abs(sweep) * abs(t1 - t0)
        }
    }

    static func gap(_ a: (Double, Double), _ b: (Double, Double)) -> Double { hypot(a.0 - b.0, a.1 - b.1) }

    /// Where `p` is along the curve, when it lies on it.
    func parameter(of p: (Double, Double), tol: Double) -> Double? {
        switch self {
        case .line(let a, let b):
            let dx = b.0 - a.0, dy = b.1 - a.1
            let len2 = dx * dx + dy * dy
            guard len2 > 0 else { return nil }
            let len = len2.squareRoot()
            let t = ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2
            guard t >= -tol / len, t <= 1 + tol / len else { return nil }
            let off = abs((p.0 - a.0) * dy - (p.1 - a.1) * dx) / len
            guard off <= tol else { return nil }
            return min(1, max(0, t))
        case .arc(let c, let r, let a0, let sweep):
            guard abs(Self.gap(p, c) - r) <= tol, r > 0 else { return nil }
            let tolAngle = tol / r
            var d = (atan2(p.1 - c.1, p.0 - c.0) - a0) * (sweep >= 0 ? 1 : -1)
            d = d.truncatingRemainder(dividingBy: 2 * .pi)
            if d < 0 { d += 2 * .pi }
            if isClosed { return d >= 2 * .pi - tolAngle ? 0 : d / abs(sweep) }
            if d > 2 * .pi - tolAngle { d -= 2 * .pi }
            let t = d / abs(sweep)
            guard t >= -tolAngle / abs(sweep), t <= 1 + tolAngle / abs(sweep) else { return nil }
            return min(1, max(0, t))
        }
    }

    /// `p` moved exactly onto the curve's line or circle.
    func snapped(_ p: (Double, Double)) -> (Double, Double) {
        switch self {
        case .line(let a, let b):
            let dx = b.0 - a.0, dy = b.1 - a.1
            let len2 = dx * dx + dy * dy
            guard len2 > 0 else { return a }
            let t = ((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2
            return (a.0 + dx * t, a.1 + dy * t)
        case .arc(let c, let r, _, _):
            let d = Self.gap(p, c)
            guard d > 0 else { return p }
            return (c.0 + (p.0 - c.0) / d * r, c.1 + (p.1 - c.1) / d * r)
        }
    }

    /// The points where two curves meet: crossings, touches, and the ends of
    /// one lying on the other where they run together.
    static func meetings(_ x: Curve2, _ y: Curve2, tol: Double) -> [(Double, Double)] {
        var candidates: [(Double, Double)] = []
        switch (x, y) {
        case (.line(let a, let b), .line(let c, let d)):
            let r = (b.0 - a.0, b.1 - a.1), s = (d.0 - c.0, d.1 - c.1)
            let den = r.0 * s.1 - r.1 * s.0
            let lr = hypot(r.0, r.1), ls = hypot(s.0, s.1)
            if abs(den) > 1e-12 * lr * ls {
                let t = ((c.0 - a.0) * s.1 - (c.1 - a.1) * s.0) / den
                candidates.append((a.0 + r.0 * t, a.1 + r.1 * t))
            }
        case (.line(let a, let b), .arc(let c, let rad, _, _)), (.arc(let c, let rad, _, _), .line(let a, let b)):
            let dx = b.0 - a.0, dy = b.1 - a.1
            let len = hypot(dx, dy)
            guard len > 0 else { break }
            let ux = dx / len, uy = dy / len
            let fx = a.0 - c.0, fy = a.1 - c.1
            let along = -(fx * ux + fy * uy)
            let foot = (a.0 + ux * along, a.1 + uy * along)
            let off = gap(foot, c)
            if off <= rad + tol {
                let h = off >= rad ? 0 : (rad * rad - off * off).squareRoot()
                candidates.append((foot.0 + ux * h, foot.1 + uy * h))
                if h > 0 { candidates.append((foot.0 - ux * h, foot.1 - uy * h)) }
            }
        case (.arc(let c1, let r1, _, _), .arc(let c2, let r2, _, _)):
            let d = gap(c1, c2)
            if d > 1e-12, d <= r1 + r2 + tol, d >= abs(r1 - r2) - tol {
                let a = (d * d + r1 * r1 - r2 * r2) / (2 * d)
                let h = max(0, r1 * r1 - a * a).squareRoot()
                let ex = (c2.0 - c1.0) / d, ey = (c2.1 - c1.1) / d
                let m = (c1.0 + ex * a, c1.1 + ey * a)
                candidates.append((m.0 - ey * h, m.1 + ex * h))
                if h > 0 { candidates.append((m.0 + ey * h, m.1 - ex * h)) }
            }
        }
        // Ends lying on the other curve (touching, or running together).
        for p in [x.point(at: 0), x.point(at: 1)] { candidates.append(p) }
        for p in [y.point(at: 0), y.point(at: 1)] { candidates.append(p) }
        var out: [(Double, Double)] = []
        for p in candidates where x.parameter(of: p, tol: tol) != nil && y.parameter(of: p, tol: tol) != nil {
            if out.contains(where: { gap($0, p) <= tol }) { continue }
            out.append(p)
        }
        return out
    }
}
