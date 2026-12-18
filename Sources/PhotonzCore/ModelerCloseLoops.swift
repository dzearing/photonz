import Foundation

// MARK: - Edges first, faces follow: a stroke that closes an area makes a face
//
// SketchUp's model, which the user asked for on 2026-12-17 ("I expect that
// when i draw an edge and complete a contained area, that becomes a plane.
// This can happen with a line or with a bezier curve"): a line or curve drawn
// on a plane is an edge from the moment it is drawn, and every flat area that
// edges close becomes a face, whether the edges are new strokes, the solid's
// own edges, or both (a line across an L's notch closes a triangle against the
// L's two inside edges).
//
// One pass, on the plane drawn on:
//
// 1. Every edge already lying in the plane is split where a new stroke meets
//    it, and the strokes are cut at every corner and crossing.
// 2. The plane's edges near the strokes (everything joined to them, and the
//    faces of the plane they run inside) are traced as a planar arrangement,
//    loose ends left out, the way `facesFromHalves` traces a face's pieces.
// 3. Each area traced is: a piece of a face of the plane it lies inside (that
//    face is rebuilt from its pieces, which is how a line across a face splits
//    it), under a face looking the other way (left alone), or open plane. An
//    open area a new stroke bounds becomes a face looking the plane's way.
// 4. A new face shares the edges it closes against when they are free (loose,
//    or the edge of one face looking the same way on the far side). An edge a
//    solid already uses twice cannot take a third face, so such a face gets
//    its own copy of every edge and corner, lying exactly on the solid's: a
//    sheet that push-pulls on its own, and fills into the solid where its
//    walls land on the solid's (`fuseOnto` in push-pull).
// 5. A stroke that made or split no face is kept whole as loose edges
//    (`looseEdges`), drawn and snapped to, to be closed by a later stroke; a
//    stroke that did make one drops its loose ends (the overshoot past a face
//    a line was drawn across, as before).
//
// Everything is checked afterwards like any other step: a sound body or no
// change at all. Tests: `ModelerCloseLoopTests`.

extension ModelerBody {

    /// Draws a run of straight lines on a plane (the ground, or a face's
    /// plane, inside the face or beyond it). The lines are edges from now on;
    /// every area they close with the plane's other edges becomes a face, and
    /// a face they divide splits. Returns the faces made or split, empty when
    /// the lines closed nothing and lie as loose edges.
    @discardableResult
    public mutating func drawEdges(_ points: [Vec3], on plane: ModelerPlane) throws -> [Int] {
        var pts: [Vec3] = []
        for p in points where p.isFiniteVector {
            if let last = pts.last, (last - p).length <= Self.imprintTolerance { continue }
            pts.append(p)
        }
        guard pts.count >= 2 else { throw ModelerError.tooFewCorners }
        let size = Self.size(of: pts)
        for p in pts where abs(plane.distance(to: p)) > Self.flatness(size: size) { throw ModelerError.notFlat }
        let flat = pts.map { plane.local(plane.project($0)) }
        let curves = (0..<(flat.count - 1)).map { Curve2.line(flat[$0], flat[$0 + 1]) }
        return try drawEdges(curves: curves, on: plane)
    }

    /// `drawEdges` for curves already in the plane's own two directions.
    mutating func drawEdges(curves: [Curve2], on plane: ModelerPlane) throws -> [Int] {
        let saved = self
        do {
            let (made, added) = try closeUnchecked(curves, on: plane)
            if made.isEmpty && added == 0 {
                // Nothing new: a stroke over edges that are already there.
                self = saved
                return []
            }
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return made
        } catch {
            self = saved
            throw error
        }
    }

    /// Whether edge `eid` lies in `plane`.
    func edgeLies(_ eid: Int, in plane: ModelerPlane, tol: Double) -> Bool {
        guard let e = edges[eid] else { return false }
        for v in [e.start, e.end] where abs(plane.distance(to: position(v))) > tol { return false }
        switch e.curve {
        case .line:
            return true
        case .arc(let c, let axis, _):
            return abs(axis.normalized.dot(plane.normal)) > 1 - 1e-9 && abs(plane.distance(to: c)) <= tol
        }
    }

    /// Whether face `fid` is flat and lies in `plane`; nil when not, else
    /// whether it looks the plane's way.
    func faceLies(_ fid: Int, in plane: ModelerPlane, tol: Double) -> Bool? {
        guard let f = faces[fid], case .plane(let p) = f.surface,
              abs(abs(p.normal.dot(plane.normal)) - 1) < 1e-9, abs(plane.distance(to: p.origin)) <= tol else { return nil }
        return p.normal.dot(plane.normal) > 0
    }

    /// The pass itself, unchecked: the faces made or split, and how many new
    /// edges were added.
    private mutating func closeUnchecked(_ curves: [Curve2], on plane: ModelerPlane) throws -> (made: [Int], added: Int) {
        let tol = Self.imprintTolerance

        // 1. Split the plane's edges wherever a stroke meets them.
        var rounds = 0
        splitting: while rounds < 10_000 {
            rounds += 1
            for eid in edges.keys.sorted() where edgeLies(eid, in: plane, tol: tol) {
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

        // 2. Cut the strokes at every corner of the plane they pass and
        // every crossing, and make edges of the pieces not already there.
        let planeEdges = edges.keys.sorted().filter { edgeLies($0, in: plane, tol: tol) }
        let planeCurves = planeEdges.map { curve2($0, plane: plane) }
        var corners: [(id: Int, at: (Double, Double))] = []
        var seenCorner = Set<Int>()
        for eid in planeEdges {
            guard let e = edges[eid] else { continue }
            for v in [e.start, e.end] where seenCorner.insert(v).inserted {
                corners.append((v, plane.local(position(v))))
            }
        }
        func corner(_ p: (Double, Double)) -> Int {
            if let hit = corners.first(where: { Curve2.gap($0.at, p) <= tol }) { return hit.id }
            let id = addVertex(plane.point(p.0, p.1))
            corners.append((id, p))
            return id
        }
        var newEdges: [Int] = []
        var newCurves: [Curve2] = []
        for (i, nc) in curves.enumerated() {
            var ts: [Double] = nc.isClosed ? [] : [0, 1]
            for bc in planeCurves {
                for p in Curve2.meetings(bc, nc, tol: tol) {
                    if let t = nc.parameter(of: p, tol: tol) { ts.append(t) }
                }
            }
            for (j, other) in curves.enumerated() where j != i {
                for p in Curve2.meetings(other, nc, tol: tol) {
                    if let t = nc.parameter(of: p, tol: tol) { ts.append(t) }
                }
            }
            for c in corners {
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
                    for k in params.indices {
                        spans.append((params[k], k + 1 < params.count ? params[k + 1] : params[0] + 1))
                    }
                }
            } else {
                for k in 0..<max(0, params.count - 1) { spans.append((params[k], params[k + 1])) }
            }
            for (t0, t1) in spans {
                guard nc.length(from: t0, to: t1) > tol * 2 else { continue }
                let mid = nc.point(at: (t0 + t1) / 2)
                // Running along an edge that is already there, or a piece
                // of this stroke already made: nothing new.
                if planeCurves.contains(where: { $0.parameter(of: mid, tol: tol) != nil }) { continue }
                if newCurves.contains(where: { $0.parameter(of: mid, tol: tol) != nil }) { continue }
                let whole = nc.isClosed && params.isEmpty
                let s = corner(nc.point(at: t0))
                let e = whole ? s : corner(nc.point(at: t1))
                let curve: ModelerCurve
                let piece: Curve2
                switch nc {
                case .line:
                    curve = .line
                    piece = .line(nc.point(at: t0), nc.point(at: t1))
                case .arc(let centre, let r, let a0, let sweep):
                    curve = .arc(centre: plane.point(centre.0, centre.1), axis: sweep > 0 ? plane.normal : -plane.normal, radius: r)
                    piece = .arc(centre: centre, radius: r, start: a0 + sweep * t0, sweep: sweep * (t1 - t0))
                }
                newEdges.append(addEdge(curve, s, e))
                newCurves.append(piece)
            }
        }
        guard !newEdges.isEmpty else { return ([], 0) }

        // 3. The edges to trace: everything joined to the strokes in the
        // plane, and every loop of a face of the plane they touch or run in.
        let allPlane = Set(planeEdges + newEdges)
        var byVertex: [Int: [Int]] = [:]
        for eid in allPlane {
            guard let e = edges[eid] else { continue }
            byVertex[e.start, default: []].append(eid)
            if e.end != e.start { byVertex[e.end, default: []].append(eid) }
        }
        let planeFaces = faces.keys.sorted().compactMap { fid in faceLies(fid, in: plane, tol: tol).map { (fid, $0) } }
        func flatLoops(_ fid: Int) -> [[(Double, Double)]] {
            (faces[fid]?.loops ?? []).map { polygon(of: $0, detail: .standard).map(plane.local) }
        }
        func inside(_ q: (Double, Double), _ loops: [[(Double, Double)]]) -> Bool {
            guard let outer = loops.first, ModelerTriangulate.contains(outer, q, strictly: true) else { return false }
            return !loops.dropFirst().contains { ModelerTriangulate.contains($0, q, strictly: false) }
        }
        let faceLoops = Dictionary(uniqueKeysWithValues: planeFaces.map { ($0.0, flatLoops($0.0)) })
        var traced = Set(newEdges)
        var stack: [Int] = newEdges.flatMap { eid -> [Int] in
            guard let e = edges[eid] else { return [] }
            return [e.start, e.end]
        }
        // Faces the strokes run inside, though no edge of theirs is touched.
        for eid in newEdges {
            let m = plane.local(middle(of: Coedge(edge: eid, forward: true)).point)
            for (fid, _) in planeFaces where inside(m, faceLoops[fid] ?? []) {
                for l in faces[fid]?.loops ?? [] { for c in l where traced.insert(c.edge).inserted { stack.append(start(of: c)) } }
            }
        }
        var seenV = Set<Int>()
        var facesTaken = Set<Int>()
        while let v = stack.popLast() {
            guard seenV.insert(v).inserted else { continue }
            for eid in byVertex[v] ?? [] {
                traced.insert(eid)
                guard let e = edges[eid] else { continue }
                stack.append(e.start)
                stack.append(e.end)
                // A face of the plane walking it brings all its loops.
                for (fid, _) in planeFaces where !facesTaken.contains(fid) {
                    guard faces[fid]?.loops.contains(where: { l in l.contains { $0.edge == eid } }) == true else { continue }
                    facesTaken.insert(fid)
                    for l in faces[fid]?.loops ?? [] { for c in l where traced.insert(c.edge).inserted { stack.append(start(of: c)) } }
                }
            }
        }

        // Loose ends close nothing: left out of the tracing (kept as edges).
        var degree: [Int: Int] = [:]
        for eid in traced {
            guard let e = edges[eid] else { continue }
            degree[e.start, default: 0] += 1
            degree[e.end, default: 0] += 1
        }
        var pruned = true
        while pruned {
            pruned = false
            for eid in traced.sorted() {
                guard let e = edges[eid], degree[e.start] == 1 || degree[e.end] == 1 else { continue }
                degree[e.start, default: 0] -= 1
                degree[e.end, default: 0] -= 1
                traced.remove(eid)
                pruned = true
            }
        }

        // 4. Trace the areas. An edge a loop walks both ways (a stroke
        // joining two loops) divides nothing and is left out of the tracing.
        var regions: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] = []
        var tracing = traced
        for _ in 0..<(tracing.count + 1) {
            let halves = tracing.sorted().flatMap { [Coedge(edge: $0, forward: true), Coedge(edge: $0, forward: false)] }
            guard !halves.isEmpty else { break }
            do {
                regions = try facesFromHalves(halves, plane: plane, outerRims: true)
                break
            } catch let Bridge.edge(id) {
                tracing.remove(id)
            } catch {
                // The plane's edges cross where they have no corner (drawn
                // over before loose edges were kept): nothing is closed.
                regions = []
                break
            }
        }

        let newSet = Set(newEdges)
        let wasLoose = looseEdges ?? []
        var hostPieces: [Int: [(loops: [[Coedge]], area: Double)]] = [:]
        var open: [(loops: [[Coedge]], area: Double)] = []
        for r in regions {
            let host = planeFaces.first { inside(r.interior, faceLoops[$0.0] ?? []) }
            if let host {
                // Under a face looking the other way (a solid's floor): left alone.
                guard host.1 else { continue }
                hostPieces[host.0, default: []].append((r.loops, r.area))
            } else if r.loops.contains(where: { l in l.contains { newSet.contains($0.edge) } }) {
                open.append((r.loops, r.area))
            }
        }

        // A face of the plane the strokes divided is rebuilt from its pieces.
        var made: [Int] = []
        for (fid, pieces) in hostPieces.sorted(by: { $0.key < $1.key }) {
            let touched = pieces.contains { p in p.loops.contains { l in l.contains { newSet.contains($0.edge) || wasLoose.contains($0.edge) } } }
            guard touched, let original = faces[fid] else { continue }
            let whole = area(of: fid)
            let sum = pieces.reduce(0) { $0 + $1.area }
            guard abs(sum - whole) <= max(1e-9, 1e-6 * whole) else {
                throw ModelerError.wouldBreak("the pieces of the face do not cover it")
            }
            for (i, p) in pieces.sorted(by: { $0.area > $1.area }).enumerated() {
                if i == 0 {
                    faces[fid] = Face(surface: original.surface, loops: p.loops)
                    made.append(fid)
                } else {
                    made.append(addFace(original.surface, p.loops))
                }
            }
        }

        // An open area a stroke closed becomes a face looking the plane's
        // way, sharing the edges it closes against where they are free.
        for r in open.sorted(by: { $0.area > $1.area }) {
            let uses = edgeUses()
            let free = r.loops.allSatisfy { l in
                l.allSatisfy { c in
                    let list = uses[c.edge] ?? []
                    return list.isEmpty || (list.count == 1 && list[0].forward != c.forward)
                }
            }
            if free {
                made.append(addFace(.plane(plane), r.loops))
            } else {
                // Its own copy: the loose lines it closed are its edges now.
                for l in r.loops { for c in l { looseEdges?.remove(c.edge) } }
                made.append(addFace(.plane(plane), ownCopy(of: r.loops)))
            }
        }

        // 5. Loose ends: kept whole when nothing closed, else trimmed.
        if made.isEmpty {
            looseEdges = (looseEdges ?? []).union(newEdges)
        }
        removeUnused()
        return (made, newEdges.count)
    }

    /// Loops given corners and edges of their own, lying where the given
    /// ones lie.
    mutating func ownCopy(of loops: [[Coedge]]) -> [[Coedge]] {
        var vmap: [Int: Int] = [:]
        var emap: [Int: Int] = [:]
        for l in loops {
            for c in l {
                guard let e = edges[c.edge] else { continue }
                for v in [e.start, e.end] where vmap[v] == nil { vmap[v] = addVertex(position(v)) }
            }
        }
        for l in loops {
            for c in l where emap[c.edge] == nil {
                guard let e = edges[c.edge] else { continue }
                emap[c.edge] = addEdge(e.curve, vmap[e.start] ?? e.start, vmap[e.end] ?? e.end)
            }
        }
        return loops.map { $0.map { Coedge(edge: emap[$0.edge] ?? $0.edge, forward: $0.forward) } }
    }

    // MARK: A curve closing an area

    /// When an open path lies flat and both its ends land on edges of its
    /// plane, the path drawn as edges (its curves as short straight runs, the
    /// way SketchUp draws a curve): returns the face it closes, or nil,
    /// changing nothing, when it closes none.
    mutating func closingFace(of path: ModelerSweepPath) throws -> Int? {
        let tol = Self.imprintTolerance
        guard !path.closed else { return nil }
        let pts = path.joints(detail: .standard).points
        guard pts.count >= 2, let first = pts.first, let last = pts.last, (first - last).length > tol * 10 else { return nil }
        var plane: ModelerPlane?
        if let fit = Self.bestPlane(pts) {
            plane = fit
        } else {
            // A straight path: the plane of a face both its ends lie in.
            for (_, f) in faces.sorted(by: { $0.key < $1.key }) {
                guard case .plane(let p) = f.surface, abs(p.distance(to: first)) <= tol, abs(p.distance(to: last)) <= tol else { continue }
                plane = p
                break
            }
        }
        guard var plane else { return nil }
        let size = Self.size(of: pts)
        guard pts.allSatisfy({ abs(plane.distance(to: $0)) <= Self.flatness(size: size) }) else { return nil }
        // It looks the way a face of its plane looks, else up.
        if let f = faces.keys.sorted().first(where: { faceLies($0, in: plane, tol: tol) != nil }) {
            if faceLies(f, in: plane, tol: tol) == false { plane = plane.flipped }
        } else if plane.normal.y < -1e-9 {
            plane = plane.flipped
        }
        let ends = [first, last]
        let landed = ends.allSatisfy { p in
            edges.keys.contains { eid in
                guard edgeLies(eid, in: plane, tol: tol), let e = edges[eid] else { return false }
                return onEdge(eid, p, tolerance: tol) || [e.start, e.end].contains { (position($0) - p).length <= tol }
            }
        }
        guard landed else { return nil }
        var trial = self
        guard let made = try? trial.drawEdges(pts, on: plane), let face = made.first else { return nil }
        self = trial
        return face
    }

    // MARK: A sheet filling into the solid it lies against

    /// After a lone face is pushed into a solid of its own: every face of
    /// the new solid lying exactly on a face of another solid, looking the
    /// other way, goes with that face, and the two solids become one (a
    /// triangle closed across an L's notch, pushed down to the floor, fills
    /// the notch). Faces of the two that then lie flat side by side join.
    /// Returns false, changing nothing, when no face lies on another.
    mutating func fuseOnto(_ faceID: Int) -> Bool {
        let tol = Self.tolerance * 100
        guard let mine = components().first(where: { $0.faces.contains(faceID) }) else { return false }
        let mineSet = Set(mine.faces)
        // Straight edges only: a corner welded a hair across would take an
        // arc's end off its circle (a round solid stays on its own).
        for f in mine.faces {
            guard let face = faces[f], case .plane = face.surface else { return false }
            for l in face.loops { for c in l { if case .arc? = edges[c.edge]?.curve { return false } } }
        }
        func corners(_ f: Face) -> [Vec3] { f.loops.first.map { polygon(of: $0, detail: .coarse) } ?? [] }
        func same(_ a: [Vec3], _ b: [Vec3]) -> Bool {
            a.count == b.count && a.allSatisfy { p in b.contains { ($0 - p).length <= tol } }
        }
        var pairs: [(Int, Int)] = []
        var taken = Set<Int>()
        for x in mine.faces.sorted() {
            guard let fx = faces[x], fx.loops.count == 1, case .plane(let px) = fx.surface else { continue }
            let cx = corners(fx)
            for (y, fy) in faces.sorted(by: { $0.key < $1.key }) where !mineSet.contains(y) && !taken.contains(y) {
                guard fy.loops.count == 1, case .plane(let py) = fy.surface, py.normal.dot(px.normal) < -1 + 1e-9,
                      abs(py.distance(to: px.origin)) <= tol, same(cx, corners(fy)) else { continue }
                pairs.append((x, y))
                taken.insert(y)
                break
            }
        }
        guard !pairs.isEmpty else { return false }

        // The new solid's corners lying on the other's become the other's.
        var myVerts = Set<Int>()
        for f in mine.faces { for l in faces[f]?.loops ?? [] { for c in l { myVerts.insert(start(of: c)); myVerts.insert(end(of: c)) } } }
        var grid: [String: [Int]] = [:]
        func key(_ p: Vec3) -> String { "\(Int((p.x / 1e-5).rounded())),\(Int((p.y / 1e-5).rounded())),\(Int((p.z / 1e-5).rounded()))" }
        for (vid, v) in vertices where !myVerts.contains(vid) { grid[key(v.position), default: []].append(vid) }
        var vmap: [Int: Int] = [:]
        for v in myVerts {
            let p = position(v)
            if let w = grid[key(p)]?.first(where: { (position($0) - p).length <= Self.tolerance * 10 }) { vmap[v] = w }
        }
        for (x, y) in pairs {
            faces[x] = nil
            faces[y] = nil
        }
        // The new solid's edges between welded corners become the other's
        // edge there, when it has one; otherwise they take its corners.
        var otherEdges: [[Int]: Int] = [:]
        for (eid, e) in edges where !myVerts.contains(e.start) && !myVerts.contains(e.end) {
            if case .line = e.curve { otherEdges[[min(e.start, e.end), max(e.start, e.end)]] = eid }
        }
        var emap: [Int: (Int, Bool)] = [:]
        for f in mine.faces where faces[f] != nil {
            for l in faces[f]?.loops ?? [] {
                for c in l where emap[c.edge] == nil {
                    guard var e = edges[c.edge] else { continue }
                    let s = vmap[e.start] ?? e.start, t = vmap[e.end] ?? e.end
                    if case .line = e.curve, let o = otherEdges[[min(s, t), max(s, t)]], let oe = edges[o] {
                        emap[c.edge] = (o, oe.start == s)
                    } else {
                        e.start = s
                        e.end = t
                        edges[c.edge] = e
                    }
                }
            }
        }
        for f in mine.faces {
            guard var face = faces[f] else { continue }
            face.loops = face.loops.map { l in
                l.map { c in
                    guard let (o, same) = emap[c.edge] else { return c }
                    return Coedge(edge: o, forward: same ? c.forward : !c.forward)
                }
            }
            faces[f] = face
        }
        removeUnused()
        // Flat faces side by side, looking the same way, one of each solid:
        // one face (only where the two met, never a seam drawn elsewhere).
        let uses = edgeUses()
        var seams: [Int] = []
        for eid in edges.keys.sorted() {
            guard let list = uses[eid], list.count == 2,
                  mineSet.contains(list[0].face) != mineSet.contains(list[1].face),
                  let a = faces[list[0].face], let b = faces[list[1].face],
                  case .plane = a.surface, a.surface.coincidence(with: b.surface, tolerance: tol) == 1 else { continue }
            seams.append(eid)
        }
        for eid in seams where edges[eid] != nil {
            let before = self
            if (try? eraseUnchecked(eid)) == nil { self = before }
        }
        tidy()
        return true
    }
}
