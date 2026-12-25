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
// In order, on the plane drawn on:
//
// 1. Every edge already lying in the plane is split where a new stroke meets
//    it, and the strokes are cut at every corner and crossing.
// 2. The plane's edges near the strokes are gathered: everything joined to
//    them, and the faces of the plane they run inside.
// 3. Each face of the plane the strokes run inside is divided on its own
//    (`divide`), from its own outline and the strokes in it and nothing else.
//    Two solids standing against each other leave two edges lying on one
//    another in the plane; tracing the whole plane at once met them, gave up,
//    and left every line across the wall loose (the user's, 2026-12-17).
// 4. Areas no face covers that a stroke bounds become faces looking the
//    plane's way (`closeOpenAreas`), traced on a copy in which corners in one
//    place are one corner and edges in one place one edge. A new face shares
//    the edges it closes against when they are free (loose, or the edge of one
//    face looking the same way on the far side). An edge a solid already uses
//    twice cannot take a third face, so such a face gets its own copy of every
//    edge and corner, lying exactly on the solid's: a sheet that push-pulls on
//    its own, and fills into the solid where its walls land on the solid's
//    (`fuseOnto` in push-pull).
// 5. A stroke that made or split no face is kept whole as loose edges
//    (`looseEdges`), drawn and snapped to, to be closed by a later stroke; a
//    stroke that did make one drops its loose ends (the overshoot past a face
//    a line was drawn across, as before).
//
// A stroke run over an edge already there draws nothing new, but when that
// edge has room for a face it closes the area beside it: how an opening left
// by Delete is closed again (`ModelerDelete.swift`).
//
// Everything is checked afterwards like any other step: a sound body or no
// change at all. Tests: `ModelerCloseLoopTests`, `ModelerLineSplitTests`.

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
        func curves(_ pts: [Vec3]) -> [Curve2] {
            let flat = pts.map { plane.local(plane.project($0)) }
            return (0..<(flat.count - 1)).map { Curve2.line(flat[$0], flat[$0 + 1]) }
        }
        // Ending on the edge a rounded face shows: carried on under the
        // round to the edge it stands for, when that closes something. When
        // it does not, the line lies as it was drawn.
        if softenings?.isEmpty == false {
            var trial = self
            var run = pts
            let soft = seenSoft()
            for fid in faces.keys.sorted() where faceLies(fid, in: plane, tol: Self.imprintTolerance) == true {
                run = carriedUnderRounds(run, on: fid, soft: soft)
            }
            let wired = trial.carryWiresUnderRounds(joinedTo: pts, on: plane, soft: soft)
            if wired || run != pts, let made = try? trial.drawEdges(curves: curves(run), on: plane), !made.isEmpty {
                self = trial
                return made
            }
        }
        return try drawEdges(curves: curves(pts), on: plane)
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
        // Edges already there that a stroke runs over.
        var redrawn = Set<Int>()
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
                let under = planeCurves.indices.filter { planeCurves[$0].parameter(of: mid, tol: tol) != nil }
                if !under.isEmpty {
                    redrawn.formUnion(under.map { planeEdges[$0] })
                    continue
                }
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
        // Drawing over an edge of an opening closes it, as in SketchUp: an
        // edge with room for a face counts as a stroke drawn again.
        if !redrawn.isEmpty {
            let uses = edgeUses()
            redrawn = redrawn.filter { (uses[$0]?.count ?? 0) < 2 }
        }
        guard !newEdges.isEmpty || !redrawn.isEmpty else { return ([], 0) }

        // 3. Every face the strokes run inside is divided on its own outline.
        // What stands beside it or lies against it (another solid's edges
        // along the same seam, a wall run through it) has no say in it.
        let planeFaces = faces.keys.sorted().compactMap { fid in faceLies(fid, in: plane, tol: tol).map { (fid, $0) } }
        func inside(_ q: (Double, Double), _ loops: [[(Double, Double)]]) -> Bool {
            guard let outer = loops.first, ModelerTriangulate.contains(outer, q, strictly: true) else { return false }
            return !loops.dropFirst().contains { ModelerTriangulate.contains($0, q, strictly: false) }
        }
        let faceLoops = Dictionary(uniqueKeysWithValues: planeFaces.map { fid, _ in
            (fid, (faces[fid]?.loops ?? []).map { polygon(of: $0, detail: .standard).map(plane.local) })
        })
        let newSet = Set(newEdges)
        let lines = newEdges + (looseEdges ?? []).sorted().filter { !newSet.contains($0) && edgeLies($0, in: plane, tol: tol) }
        let mids = lines.map { plane.local(middle(of: Coedge(edge: $0, forward: true)).point) }
        var made: [Int] = []
        var taken = Set<Int>()
        for (fid, sameWay) in planeFaces where sameWay {
            let loops = faceLoops[fid] ?? []
            let inner = lines.indices.filter { inside(mids[$0], loops) }.map { lines[$0] }
            guard inner.contains(where: newSet.contains) else { continue }
            made += divide(fid, by: inner, taken: &taken)
        }

        // 4. An open area a stroke closed becomes a face looking the plane's
        // way. An area under a face looking the other way (a solid's floor)
        // is left alone.
        let covered = { (q: (Double, Double)) in planeFaces.contains { inside(q, faceLoops[$0.0] ?? []) } }
        if !redrawn.isEmpty || newEdges.indices.contains(where: { !covered(mids[$0]) }) {
            made += closeOpenAreas(strokes: newSet.union(redrawn), on: plane, covered: covered)
        }

        // 5. Loose ends: kept whole when nothing closed, else trimmed.
        if made.isEmpty {
            looseEdges = (looseEdges ?? []).union(newEdges)
        }
        removeUnused()
        return (made, newEdges.count)
    }

    /// Divides flat face `fid` by `lines`, edges running inside it, whose
    /// ends are taken to the face's own corners where they lie on them (a
    /// corner of another solid can be in the same place). A line used by a
    /// face before this one (`taken`) is copied. Returns the pieces, the
    /// largest keeping the face's number, or none, changing nothing, when the
    /// lines divide nothing.
    private mutating func divide(_ fid: Int, by lines: [Int], taken: inout Set<Int>) -> [Int] {
        guard let face = faces[fid], case .plane(let plane) = face.surface else { return [] }
        let saved = self
        let tol = Self.imprintTolerance
        let own = face.loops.flatMap { $0 }
        let corners = Set(own.map(start(of:))).sorted()
        func home(_ v: Int) -> Int {
            if corners.contains(v) { return v }
            let p = position(v)
            return corners.first { (position($0) - p).length <= tol } ?? v
        }
        var cuts: [Int] = []
        for id in lines {
            guard var e = edges[id] else { continue }
            e.start = home(e.start)
            e.end = home(e.end)
            if taken.contains(id) {
                cuts.append(addEdge(e.curve, e.start, e.end))
            } else {
                edges[id] = e
                cuts.append(id)
            }
        }
        // A loose end divides nothing, and neither does what it hangs from.
        var degree: [Int: Int] = [:]
        for v in corners { degree[v] = 2 }
        for id in cuts { if let e = edges[id] { degree[e.start, default: 0] += 1; degree[e.end, default: 0] += 1 } }
        var pruned = true
        while pruned {
            pruned = false
            for (i, id) in cuts.enumerated().reversed() {
                guard let e = edges[id], degree[e.start] == 1 || degree[e.end] == 1 else { continue }
                degree[e.start, default: 0] -= 1
                degree[e.end, default: 0] -= 1
                cuts.remove(at: i)
                pruned = true
            }
        }
        // A line the tracing walks both ways (joining a hole to the outline)
        // divides nothing either: it is left out and the pieces traced again.
        var pieces: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] = []
        while !cuts.isEmpty {
            do {
                pieces = try facesFromHalves(own + cuts.flatMap { [Coedge(edge: $0, forward: true), Coedge(edge: $0, forward: false)] }, plane: plane)
                break
            } catch let Bridge.edge(id) {
                guard let i = cuts.firstIndex(of: id) else { break }
                cuts.remove(at: i)
            } catch {
                break
            }
        }
        let flat = face.loops.map { ModelerTriangulate.signedArea(polygon(of: $0, detail: .standard).map(plane.local)) }
        let whole = flat.reduce(0, +)
        guard pieces.count >= 2, abs(pieces.reduce(0) { $0 + $1.area } - whole) <= max(1e-9, 1e-6 * whole) else {
            self = saved
            return []
        }
        taken.formUnion(cuts)
        var made: [Int] = []
        for (i, p) in pieces.enumerated() {
            if i == 0 {
                faces[fid] = Face(surface: face.surface, loops: p.loops)
                made.append(fid)
            } else {
                made.append(addFace(face.surface, p.loops))
            }
        }
        return made
    }

    /// Makes a face of every area of `plane` no face covers that the new
    /// `strokes` bound, sharing the edges it closes against where they are
    /// free. Traced on a copy where corners in one place are one corner,
    /// edges lying on each other are one edge, and edges are cut where others
    /// meet them: two solids touching or run into each other have edges that
    /// share a line and not a corner.
    private mutating func closeOpenAreas(strokes: Set<Int>, on plane: ModelerPlane,
                                         covered: ((Double, Double)) -> Bool) -> [Int] {
        let tol = Self.imprintTolerance
        let uses = edgeUses()
        // A free edge stands for those lying on it.
        let ids = edges.keys.filter { edgeLies($0, in: plane, tol: tol) }.sorted {
            let a = uses[$0]?.count ?? 0, b = uses[$1]?.count ?? 0
            return a != b ? a < b : $0 < $1
        }
        struct Run {
            var id: Int
            var curve: Curve2
            var lo: (Double, Double)
            var hi: (Double, Double)
        }
        let runs = ids.map { id -> Run in
            let c = curve2(id, plane: plane)
            var lo: (Double, Double), hi: (Double, Double)
            switch c {
            case .line(let a, let b):
                lo = (min(a.0, b.0), min(a.1, b.1))
                hi = (max(a.0, b.0), max(a.1, b.1))
            case .arc(let o, let r, _, _):
                lo = (o.0 - r, o.1 - r)
                hi = (o.0 + r, o.1 + r)
            }
            return Run(id: id, curve: c, lo: (lo.0 - tol, lo.1 - tol), hi: (hi.0 + tol, hi.1 + tol))
        }

        // Corners in one place are one, the lowest numbered.
        var t = self
        var spots: [(id: Int, at: (Double, Double))] = []
        var spotOf: [Int: Int] = [:]
        for v in Set(ids.flatMap { id in edges[id].map { [$0.start, $0.end] } ?? [] }).sorted() {
            let p = plane.local(position(v))
            if let hit = spots.first(where: { Curve2.gap($0.at, p) <= tol }) {
                spotOf[v] = hit.id
            } else {
                spots.append((v, p))
                spotOf[v] = v
            }
        }
        // Where two edges cross there is a corner too.
        let byLeft = runs.indices.sorted { runs[$0].lo.0 < runs[$1].lo.0 }
        for (k, i) in byLeft.enumerated() {
            for j in byLeft[(k + 1)...] {
                if runs[j].lo.0 > runs[i].hi.0 { break }
                guard runs[j].lo.1 <= runs[i].hi.1, runs[i].lo.1 <= runs[j].hi.1 else { continue }
                for p in Curve2.meetings(runs[i].curve, runs[j].curve, tol: tol) where !spots.contains(where: { Curve2.gap($0.at, p) <= tol }) {
                    spots.append((t.addVertex(plane.point(p.0, p.1)), p))
                }
            }
        }

        // Each edge between those corners, once. `real` says which edge of
        // the body a traced one is, when it is a whole one.
        var real: [Int: Int] = [:]
        var stroke = Set<Int>()
        var pieces: [Int] = []
        var between: [[Int]: [(Double, Double)]] = [:]
        for r in runs {
            guard let e = edges[r.id] else { continue }
            var ts: [(t: Double, spot: Int)] = []
            for s in spots where s.at.0 >= r.lo.0 && s.at.0 <= r.hi.0 && s.at.1 >= r.lo.1 && s.at.1 <= r.hi.1 {
                if let u = r.curve.parameter(of: s.at, tol: tol) { ts.append((u, s.id)) }
            }
            ts.sort { $0.t < $1.t }
            var spans: [(Double, Double, Int, Int)] = zip(ts, ts.dropFirst()).map { ($0.t, $1.t, $0.spot, $1.spot) }
            if r.curve.isClosed, let first = ts.first, let last = ts.last { spans.append((last.t, first.t + 1, last.spot, first.spot)) }
            let whole = spans.count == 1
            for (t0, t1, a, b) in spans where r.curve.length(from: t0, to: t1) > tol * 2 {
                let mid = r.curve.point(at: (t0 + t1) / 2)
                let key = [min(a, b), max(a, b)]
                if between[key]?.contains(where: { Curve2.gap($0, mid) <= tol }) == true { continue }
                between[key, default: []].append(mid)
                let id: Int
                if whole {
                    id = r.id
                    t.edges[id]?.start = spotOf[e.start] ?? e.start
                    t.edges[id]?.end = spotOf[e.end] ?? e.end
                    real[id] = id
                } else if case .arc(let c, let axis, let radius) = e.curve {
                    // A plane curve turns the way its axis says, as its
                    // edge runs.
                    id = t.addEdge(.arc(centre: c, axis: axis, radius: radius), a, b)
                } else {
                    id = t.addEdge(.line, a, b)
                }
                pieces.append(id)
                if strokes.contains(r.id) { stroke.insert(id) }
            }
        }

        // What is joined to the strokes, with all the loops of a face it
        // walks, less the loose ends.
        var at: [Int: [Int]] = [:]
        for id in pieces {
            guard let e = t.edges[id] else { continue }
            at[e.start, default: []].append(id)
            if e.end != e.start { at[e.end, default: []].append(id) }
        }
        var traced = stroke
        var stack = stroke.flatMap { id in t.edges[id].map { [$0.start, $0.end] } ?? [] }
        var seen = Set<Int>()
        var walked = Set<Int>()
        while let v = stack.popLast() {
            guard seen.insert(v).inserted else { continue }
            for id in at[v] ?? [] {
                traced.insert(id)
                guard let e = t.edges[id] else { continue }
                stack += [e.start, e.end]
                for use in real[id].flatMap({ uses[$0] }) ?? [] where walked.insert(use.face).inserted {
                    guard faceLies(use.face, in: plane, tol: tol) != nil else { continue }
                    for c in faces[use.face]?.loops.flatMap({ $0 }) ?? [] { stack.append(spotOf[start(of: c)] ?? start(of: c)) }
                }
            }
        }
        var degree: [Int: Int] = [:]
        for id in traced { if let e = t.edges[id] { degree[e.start, default: 0] += 1; degree[e.end, default: 0] += 1 } }
        var pruned = true
        while pruned {
            pruned = false
            for id in traced.sorted() {
                guard let e = t.edges[id], degree[e.start] == 1 || degree[e.end] == 1 else { continue }
                degree[e.start, default: 0] -= 1
                degree[e.end, default: 0] -= 1
                traced.remove(id)
                pruned = true
            }
        }

        // An edge a loop walks both ways (a stroke joining two loops)
        // divides nothing and is left out of the tracing.
        var areas: [(loops: [[Coedge]], area: Double, interior: (Double, Double))] = []
        while !traced.isEmpty {
            let halves = traced.sorted().flatMap { [Coedge(edge: $0, forward: true), Coedge(edge: $0, forward: false)] }
            do {
                areas = try t.facesFromHalves(halves, plane: plane, outerRims: true)
                break
            } catch let Bridge.edge(id) {
                guard traced.remove(id) != nil else { break }
            } catch {
                break
            }
        }

        var made: [Int] = []
        for r in areas where !covered(r.interior) && r.loops.contains(where: { l in l.contains { stroke.contains($0.edge) } }) {
            let now = edgeUses()
            // Its edges as they are in the body, when they are whole, meet
            // at the body's own corners, and have room for this face.
            let shared = r.loops.allSatisfy { l in
                l.indices.allSatisfy { i in
                    let c = l[i], n = l[(i + 1) % l.count]
                    guard real[c.edge] != nil, real[n.edge] != nil, end(of: c) == start(of: n) else { return false }
                    let list = now[c.edge] ?? []
                    return list.isEmpty || (list.count == 1 && list[0].forward != c.forward)
                }
            }
            // Looking the plane's way it may not fit, and turned over it may:
            // the side of an open solid, closed from inside the plane.
            let fitsTurned = !shared && r.loops.allSatisfy { l in
                l.indices.allSatisfy { i in
                    let c = l[i], n = l[(i + 1) % l.count]
                    guard real[c.edge] != nil, real[n.edge] != nil, end(of: c) == start(of: n) else { return false }
                    let list = now[c.edge] ?? []
                    return list.isEmpty || (list.count == 1 && list[0].forward == c.forward)
                }
            }
            if shared {
                made.append(addFace(.plane(plane), r.loops))
            } else if fitsTurned {
                made.append(addFace(.plane(plane.flipped), r.loops.map { $0.reversed().map(\.reversed) }))
            } else {
                // Its own copy: the loose lines it closed are its edges now.
                for l in r.loops { for c in l { looseEdges?.remove(c.edge) } }
                made.append(addFace(.plane(plane), ownCopy(of: r.loops, in: t)))
            }
        }
        return made
    }

    /// Loops of `body` (this one, or one like it) given corners and edges of
    /// their own here, lying where the given ones lie.
    mutating func ownCopy(of loops: [[Coedge]], in body: ModelerBody) -> [[Coedge]] {
        var vmap: [Int: Int] = [:]
        var emap: [Int: Int] = [:]
        for l in loops {
            for c in l where emap[c.edge] == nil {
                guard let e = body.edges[c.edge] else { continue }
                for v in [e.start, e.end] where vmap[v] == nil { vmap[v] = addVertex(body.position(v)) }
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
        // An edge a rounded face shows is an edge to land on as well.
        let soft = seenSoft()
        let shown = soft == nil ? [] : faces.keys.sorted().filter { faceLies($0, in: plane, tol: tol) == true }.compactMap { seenRim($0, soft: soft) }
        let landed = ends.allSatisfy { p in
            shown.contains { $0.shows(p) } ||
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
