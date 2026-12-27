import Foundation

// MARK: - A solid you draw and push-pull
//
// The modeler's solid model: corners, edges and faces, held as a boundary
// representation. An edge is a true curve between two corners (a line, or an
// arc of a true circle); a face lies on a true surface (a plane or a cylinder)
// and is bounded by loops of edges, the first loop its outline and the rest
// its holes. Each loop walks anticlockwise seen from the side the face looks
// to, so in a closed solid every edge is walked once each way, by the two
// faces that meet there.
//
// Every operation either leaves a sound body or throws and leaves the body
// exactly as it was (`check` runs after each one), so a face never fails to
// form from a closed flat loop, nothing ends up inside out, and a push-pull
// never leaves an open or tangled solid.
//
// See docs/design/modeler.md for the kernel decision (an exact boundary model
// written here, with an exact distance form for blends) and what is next.

public struct ModelerBody: Hashable, Codable, Sendable {

    public struct Vertex: Hashable, Codable, Sendable {
        public var position: Vec3
    }

    public struct Edge: Hashable, Codable, Sendable {
        public var curve: ModelerCurve
        public var start: Int
        public var end: Int
    }

    /// One edge walked one way, as part of a face's loop.
    public struct Coedge: Hashable, Codable, Sendable {
        public var edge: Int
        public var forward: Bool
        public var reversed: Coedge { Coedge(edge: edge, forward: !forward) }
    }

    public struct Face: Hashable, Codable, Sendable {
        public var surface: ModelerSurface
        /// The outline first, then any holes.
        public var loops: [[Coedge]]
    }

    public internal(set) var vertices: [Int: Vertex] = [:]
    public internal(set) var edges: [Int: Edge] = [:]
    public internal(set) var faces: [Int: Face] = [:]
    /// Profiles swept along paths (Follow Path), kept as their curves so a
    /// sweep can be reshaped and drawn at any smoothness; nil is none.
    public internal(set) var sweeps: [Int: ModelerSweep]?
    /// Paths drawn on their own (the Path and Helix tools), waiting for a
    /// profile to follow them: lines, not solid, kept as their curves; nil
    /// is none.
    public internal(set) var paths: [Int: ModelerSweepPath]?
    /// Smooth objects: cages of points, edges and faces and the subdivision
    /// surface each describes (`ModelerCage`); nil is none.
    public internal(set) var cages: [Int: ModelerCage]?
    /// Surfaces made from drawn curves (`ModelerSkin`), kept as the curves
    /// they were made from; nil is none.
    public internal(set) var skins: [Int: ModelerSkin]?
    /// Sculpted surfaces: plain closed meshes, each with the skeleton of
    /// balls it was skinned from (`ModelerBody+Sculpt.swift`); nil is none.
    public internal(set) var sculpts: [Int: ModelerSculpt]?
    /// Surfaces sewn together along the curves they share, by the join's id;
    /// nil is none.
    public internal(set) var skinJoins: [Int: [Int]]?
    /// Cuts into panels, soft edges and thickness, by the surface, join,
    /// smooth object or sweep they are on (`ModelerFinish.swift`); nil is
    /// none.
    public internal(set) var finishes: [Int: ModelerFinish]?
    /// What drawn curves and surfaces were named, to call them by; nil is
    /// none.
    public internal(set) var names: [Int: String]?
    /// Points Divide left on edges (`ModelerDivide.swift`), snapped to as
    /// divisions while they still lie on an edge; nil is none.
    public internal(set) var divisions: [Vec3]?
    /// Edges made soft (Round or Bevel), by edge id, kept as settings: the
    /// round is built from the sharp edge each time it is drawn
    /// (`ModelerSoften.swift`); nil is none.
    public internal(set) var softenings: [Int: ModelerSoftening]?
    /// Edges kept though no face walks them: lines drawn that closed nothing
    /// yet (SketchUp's edges first, faces after), drawn, picked and snapped to
    /// like any edge until a later stroke closes them into a face
    /// (`ModelerCloseLoops.swift`); nil is none.
    var looseEdges: Set<Int>?
    var nextID = 1

    /// The edges no face walks that are kept all the same: loose lines.
    public var wires: Set<Int> { looseEdges ?? [] }

    /// Nothing but loose lines or paths so far, no face and no sweep: a new
    /// model the view holds until its first face, since there is nothing to
    /// draw on the picture yet.
    public var holdsOnlyLines: Bool {
        faces.isEmpty && (sweeps ?? [:]).isEmpty && (cages ?? [:]).isEmpty && (skins ?? [:]).isEmpty && (sculpts ?? [:]).isEmpty
            && (paths != nil || !wires.isEmpty)
    }

    /// Whether it holds anything drawn as a surface: a face, a sweep, a
    /// smooth object, a surface through curves or a sculpt. A part that is
    /// only a sculpt has no face and is drawn all the same.
    public var holdsSurfaces: Bool {
        !faces.isEmpty || !(sweeps ?? [:]).isEmpty || !(cages ?? [:]).isEmpty || !(skins ?? [:]).isEmpty || !(sculpts ?? [:]).isEmpty
    }

    /// Nothing at all in it, every line deleted included.
    public var isBlank: Bool {
        faces.isEmpty && edges.isEmpty && (sweeps ?? [:]).isEmpty && (paths ?? [:]).isEmpty && (cages ?? [:]).isEmpty && (skins ?? [:]).isEmpty
            && (sculpts ?? [:]).isEmpty
    }

    /// Sculpts and nothing else.
    public var isAllSculpt: Bool {
        var rest = self
        rest.sculpts = nil
        return rest.isBlank && !(sculpts ?? [:]).isEmpty
    }

    /// Two points closer than this are the same point (metres).
    public static let tolerance = 1e-7

    public init() {}

    // MARK: Building blocks

    mutating func newID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    mutating func addVertex(_ p: Vec3) -> Int {
        let id = newID()
        vertices[id] = Vertex(position: p)
        return id
    }

    mutating func addEdge(_ curve: ModelerCurve, _ s: Int, _ e: Int) -> Int {
        let id = newID()
        edges[id] = Edge(curve: curve, start: s, end: e)
        return id
    }

    /// Adds a sweep, refused unless it makes a sound solid; returns its id.
    public mutating func addSweep(_ sweep: ModelerSweep) throws -> Int {
        _ = try sweep.validated()
        let id = newID()
        sweeps = (sweeps ?? [:]).merging([id: sweep]) { $1 }
        return id
    }

    /// Reshapes a sweep (its profile, path, hold or ends), refused unless the
    /// new shape is a sound solid.
    public mutating func reshapeSweep(_ id: Int, to sweep: ModelerSweep, whileDragging: Bool = false) throws {
        guard let old = sweeps?[id] else { throw ModelerError.noSuchFace }
        if whileDragging {
            // Checked only where it changed; the full check runs where the
            // dragged point lands.
            try sweep.checkedWhileDragging(from: old)
        } else {
            _ = try sweep.validated()
        }
        sweeps?[id] = sweep
    }

    /// Adds a path drawn on its own, refused unless it has two distinct
    /// points; returns its id.
    public mutating func addPath(_ path: ModelerSweepPath) throws -> Int {
        guard path.joints(detail: .coarse).points.count >= 2 else { throw ModelerError.tooFewCorners }
        let id = newID()
        paths = (paths ?? [:]).merging([id: path]) { $1 }
        return id
    }

    /// Takes a path away.
    public mutating func removePath(_ id: Int) throws {
        guard paths?[id] != nil else { throw ModelerError.noSuchEdge }
        let needs = (skins ?? [:]).filter { $0.value.paths.contains(id) }.keys.sorted()
        guard needs.isEmpty else {
            throw ModelerError.wouldBreak("surface \(needs.map(String.init).joined(separator: ", ")) is made from it")
        }
        guard !finishPaths.contains(id) else { throw ModelerError.wouldBreak("a panel is cut along it; take the cut off first") }
        paths?[id] = nil
        names?[id] = nil
        if paths?.isEmpty == true { paths = nil }
    }

    /// Every sweep as triangles at `detail`, by id; a sweep that cannot be
    /// made at this detail is left out.
    func sweepMeshes(detail: ModelerDetail) -> [(Int, ModelerSweepMesh)] {
        (sweeps ?? [:]).keys.sorted().compactMap { id in
            guard let s = sweeps?[id], let m = try? s.cachedMesh(detail: detail) else { return nil }
            return (id, m)
        }
    }

    mutating func addFace(_ surface: ModelerSurface, _ loops: [[Coedge]]) -> Int {
        let id = newID()
        faces[id] = Face(surface: surface, loops: loops)
        return id
    }

    func position(_ v: Int) -> Vec3 { vertices[v]?.position ?? .zero }

    public func start(of c: Coedge) -> Int {
        guard let e = edges[c.edge] else { return -1 }
        return c.forward ? e.start : e.end
    }

    public func end(of c: Coedge) -> Int {
        guard let e = edges[c.edge] else { return -1 }
        return c.forward ? e.end : e.start
    }

    /// Every face's use of every edge: (face, loop, index in loop), the
    /// lowest face first whatever order the table is walked in, so the same
    /// steps always keep the same face when two are joined.
    func edgeUses() -> [Int: [(face: Int, loop: Int, index: Int, forward: Bool)]] {
        var uses: [Int: [(face: Int, loop: Int, index: Int, forward: Bool)]] = [:]
        for (fid, f) in faces {
            for (li, loop) in f.loops.enumerated() {
                for (ci, c) in loop.enumerated() {
                    let list = uses[c.edge]
                    let at = list?.firstIndex { $0.face > fid } ?? list?.count ?? 0
                    uses[c.edge, default: []].insert((fid, li, ci, c.forward), at: at)
                }
            }
        }
        return uses
    }

    // MARK: Curves

    /// The angle an arc edge turns through: a whole turn when it starts and
    /// ends on the same corner.
    func sweep(of edge: Edge) -> Double {
        guard case .arc(let c, let axis, _) = edge.curve else { return 0 }
        if edge.start == edge.end { return 2 * .pi }
        let a = position(edge.start) - c, b = position(edge.end) - c
        var angle = atan2(axis.dot(a.cross(b)), a.dot(b))
        if angle <= 0 { angle += 2 * .pi }
        return angle
    }

    /// Points along an edge from its start to its end, both included.
    func samples(of edgeID: Int, detail: ModelerDetail) -> [Vec3] {
        guard let edge = edges[edgeID] else { return [] }
        let p0 = position(edge.start), p1 = position(edge.end)
        switch edge.curve {
        case .line:
            return [p0, p1]
        case .arc(let c, let axis, let r):
            let sweep = sweep(of: edge)
            let n = detail.segments(radius: r, sweep: sweep)
            let d0 = p0 - c
            let other = axis.cross(d0)
            var out: [Vec3] = [p0]
            out.reserveCapacity(n + 1)
            for i in 1..<n {
                let t = sweep * Double(i) / Double(n)
                out.append(c + d0 * cos(t) + other * sin(t))
            }
            out.append(p1)
            return out
        }
    }

    /// Points along a coedge in the way it is walked, both ends included.
    func samples(of c: Coedge, detail: ModelerDetail) -> [Vec3] {
        let s = samples(of: c.edge, detail: detail)
        return c.forward ? s : s.reversed()
    }

    /// A loop as a closed run of points (the first not repeated at the end).
    func polygon(of loop: [Coedge], detail: ModelerDetail) -> [Vec3] {
        var out: [Vec3] = []
        for c in loop { out += samples(of: c, detail: detail).dropLast() }
        return out
    }

    /// The way along a coedge at its middle, and the point there.
    func middle(of c: Coedge) -> (point: Vec3, tangent: Vec3) {
        let s = samples(of: c, detail: .coarse)
        guard s.count >= 2 else { return (.zero, .zero) }
        if s.count == 2 { return ((s[0] + s[1]) * 0.5, (s[1] - s[0]).normalized) }
        let i = s.count / 2
        return (s[i], (s[min(s.count - 1, i + 1)] - s[max(0, i - 1)]).normalized)
    }

    // MARK: Drawing

    /// Draws a closed shape and makes it a face. On a plane (the ground) it is
    /// a face of its own; inside an existing face it is cut out of that face,
    /// ready to be pushed in or pulled out. With no target the shape's own best
    /// fitting plane is used. Corners a hair off the plane are put onto it.
    @discardableResult
    public mutating func draw(_ drawn: ModelerOutline, on target: ModelerTarget?) throws -> Int {
        let saved = self
        var outline = drawn
        if case .face(let host)? = target { outline = carriedUnderRounds(drawn, on: host) }
        do {
            let id = try drawUnchecked(outline, on: target)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return id
        } catch ModelerError.outsideFace {
            // Touching or crossing the face's edges: cut in where it overlaps.
            self = saved
            guard case .face(let host)? = target else { throw ModelerError.outsideFace }
            return try imprintOutline(outline, on: host)
        } catch {
            self = saved
            throw error
        }
    }

    private mutating func drawUnchecked(_ outline: ModelerOutline, on target: ModelerTarget?) throws -> Int {
        var host: Int?
        var plane: ModelerPlane
        switch target {
        case .plane(let p)?:
            plane = p
        case .face(let id)?:
            guard let f = faces[id] else { throw ModelerError.noSuchFace }
            guard case .plane(let p) = f.surface else { throw ModelerError.notAFlatFace }
            plane = p
            host = id
        case nil:
            switch outline {
            case .circle:
                plane = .ground
            case .polygon(let pts):
                guard let fit = Self.bestPlane(pts) else { throw ModelerError.tooFewCorners }
                plane = fit
            }
        }

        let loop: [Coedge]
        let samplesInPlane: [(Double, Double)]
        switch outline {
        case .circle(let centre, let radius):
            guard radius > Self.tolerance, radius.isFinite, centre.isFiniteVector else { throw ModelerError.tooFewCorners }
            guard abs(plane.distance(to: centre)) <= Self.flatness(size: radius) else { throw ModelerError.notFlat }
            let c = plane.project(centre)
            let v = addVertex(c + plane.u * radius)
            let e = addEdge(.arc(centre: c, axis: plane.normal, radius: radius), v, v)
            loop = [Coedge(edge: e, forward: true)]
            samplesInPlane = polygon(of: loop, detail: .coarse).map(plane.local)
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
            pts = pts.map(plane.project)
            var flat = pts.map(plane.local)
            let area = ModelerTriangulate.signedArea(flat)
            guard abs(area) > Self.tolerance * size else { throw ModelerError.tooFewCorners }
            if area < 0 {
                pts.reverse()
                flat.reverse()
            }
            if ModelerTriangulate.crossesItself(flat) { throw ModelerError.wouldBreak("the outline crosses itself") }
            let ids = pts.map { addVertex($0) }
            var l: [Coedge] = []
            for i in ids.indices {
                l.append(Coedge(edge: addEdge(.line, ids[i], ids[(i + 1) % ids.count]), forward: true))
            }
            loop = l
            samplesInPlane = flat
        }

        guard let hostID = host else {
            return addFace(.plane(plane), [loop])
        }
        return try place(loop, outline: samplesInPlane.map { plane.point($0.0, $0.1) }, in: hostID)
    }

    /// Puts a closed loop already built (anticlockwise round the host's
    /// normal) inside a flat face as a new face of its own, cut out of the
    /// host. `outline` is the loop as points, for the checks: every one inside
    /// the host and out of its holes, crossing none of its loops. Holes of the
    /// host the loop surrounds move to the new face. Returns the new face.
    mutating func place(_ loop: [Coedge], outline: [Vec3], in hostID: Int) throws -> Int {
        guard var hostFace = faces[hostID] else { throw ModelerError.noSuchFace }
        guard case .plane(let plane) = hostFace.surface else { throw ModelerError.notAFlatFace }
        let samplesInPlane = outline.map(plane.local)
        // Inside a face: every point of the new outline inside the face, and
        // no crossing with its outline or holes.
        let hostLoops = hostFace.loops.map { polygon(of: $0, detail: .coarse).map(plane.local) }
        guard let outer = hostLoops.first else { throw ModelerError.noSuchFace }
        for p in samplesInPlane {
            guard ModelerTriangulate.contains(outer, p, strictly: true) else { throw ModelerError.outsideFace }
            for hole in hostLoops.dropFirst() where ModelerTriangulate.contains(hole, p, strictly: false) {
                throw ModelerError.outsideFace
            }
        }
        for l in hostLoops where ModelerTriangulate.crosses(samplesInPlane, l) { throw ModelerError.outsideFace }
        // Holes of the host that the new outline surrounds move to the new face.
        var newLoops = [loop]
        var keep: [[Coedge]] = [hostFace.loops[0]]
        for (i, hole) in hostFace.loops.enumerated().dropFirst() {
            if let p = hostLoops[i].first, ModelerTriangulate.contains(samplesInPlane, p, strictly: true) {
                newLoops.append(hole)
            } else {
                keep.append(hole)
            }
        }
        keep.append(loop.reversed().map(\.reversed))
        hostFace.loops = keep
        faces[hostID] = hostFace
        return addFace(.plane(plane), newLoops)
    }

    static func size(of pts: [Vec3]) -> Double {
        guard let first = pts.first else { return 0 }
        var lo = first, hi = first
        for p in pts {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (hi - lo).length
    }

    /// How far off its plane a corner may be and still be put onto it.
    static func flatness(size: Double) -> Double { 1e-4 * size + 1e-6 }

    /// The plane that best fits a run of points (Newell's method).
    static func bestPlane(_ pts: [Vec3]) -> ModelerPlane? {
        guard pts.count >= 3 else { return nil }
        var n = Vec3.zero
        var centre = Vec3.zero
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            n = n + Vec3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
            centre = centre + a
        }
        guard n.length > 1e-15 else { return nil }
        centre = centre / Double(pts.count)
        return ModelerPlane(origin: centre, normal: n)
    }

    // MARK: Splitting

    /// Draws a straight line across a flat face from one point on its outline
    /// to another, splitting it in two. Returns the two halves (the first keeps
    /// the face's id).
    @discardableResult
    public mutating func split(_ faceID: Int, from a0: Vec3, to b0: Vec3) throws -> (Int, Int) {
        let saved = self
        let run = carriedUnderRounds([a0, b0], on: faceID)
        let a = run[0], b = run[run.count - 1]
        do {
            guard run.count == 2 else { throw ModelerError.outsideFace }
            let r = try splitUnchecked(faceID, from: a, to: b)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return r
        } catch ModelerError.outsideFace {
            // Running past the face's edges or across a hole: cut it in where
            // it lies on the face.
            self = saved
            let pieces = try drawLine(run, on: faceID)
            guard pieces.count >= 2 else { throw ModelerError.outsideFace }
            return (pieces[0], pieces[1])
        } catch {
            self = saved
            throw error
        }
    }

    private mutating func splitUnchecked(_ faceID: Int, from a0: Vec3, to b0: Vec3) throws -> (Int, Int) {
        guard let face = faces[faceID] else { throw ModelerError.noSuchFace }
        guard case .plane(let plane) = face.surface else { throw ModelerError.notAFlatFace }
        let a = plane.project(a0), b = plane.project(b0)
        guard (a - b).length > Self.tolerance * 10 else { throw ModelerError.tooFewCorners }
        // The line must run inside the face.
        let loops2D = face.loops.map { polygon(of: $0, detail: .coarse).map(plane.local) }
        guard let outer2D = loops2D.first else { throw ModelerError.noSuchFace }
        let la = plane.local(a), lb = plane.local(b)
        let mid = ((la.0 + lb.0) / 2, (la.1 + lb.1) / 2)
        guard ModelerTriangulate.contains(outer2D, mid, strictly: true) else { throw ModelerError.outsideFace }
        for hole in loops2D.dropFirst() where ModelerTriangulate.contains(hole, mid, strictly: false) {
            throw ModelerError.outsideFace
        }
        for l in loops2D where ModelerTriangulate.segmentCrossesInterior((la, lb), l) { throw ModelerError.outsideFace }

        guard let va = try cornerOnOutline(of: faceID, at: a),
              let vb = try cornerOnOutline(of: faceID, at: b), va != vb else { throw ModelerError.outsideFace }
        guard var f = faces[faceID], let loop = f.loops.first else { throw ModelerError.noSuchFace }
        guard let i = loop.firstIndex(where: { start(of: $0) == va }),
              let j = loop.firstIndex(where: { start(of: $0) == vb }) else { throw ModelerError.outsideFace }
        let n = loop.count
        func run(_ from: Int, _ to: Int) -> [Coedge] {
            var out: [Coedge] = []
            var k = from
            while k != to {
                out.append(loop[k])
                k = (k + 1) % n
            }
            return out
        }
        let e = addEdge(.line, va, vb)
        let first = run(i, j) + [Coedge(edge: e, forward: false)]
        let second = run(j, i) + [Coedge(edge: e, forward: true)]
        let first2D = polygon(of: first, detail: .coarse).map(plane.local)
        var firstLoops = [first], secondLoops = [second]
        for hole in f.loops.dropFirst() {
            if let p = polygon(of: hole, detail: .coarse).first.map(plane.local),
               ModelerTriangulate.contains(first2D, p, strictly: true) {
                firstLoops.append(hole)
            } else {
                secondLoops.append(hole)
            }
        }
        f.loops = firstLoops
        faces[faceID] = f
        let other = addFace(f.surface, secondLoops)
        return (faceID, other)
    }

    /// The corner at `p` on a face's outline, splitting the edge it lies on if
    /// it falls between corners. Nil when `p` is not on the outline.
    private mutating func cornerOnOutline(of faceID: Int, at p: Vec3) throws -> Int? {
        guard let loop = faces[faceID]?.loops.first else { return nil }
        let tol = Self.tolerance * 100
        for c in loop {
            let s = start(of: c)
            if (position(s) - p).length <= tol { return s }
        }
        for c in loop where onEdge(c.edge, p, tolerance: tol) {
            return splitEdge(c.edge, at: p)
        }
        return nil
    }

    func onEdge(_ edgeID: Int, _ p: Vec3, tolerance tol: Double) -> Bool {
        guard let edge = edges[edgeID] else { return false }
        let a = position(edge.start), b = position(edge.end)
        switch edge.curve {
        case .line:
            let ab = b - a
            let len2 = ab.dot(ab)
            guard len2 > 0 else { return false }
            let t = (p - a).dot(ab) / len2
            guard t > 0, t < 1 else { return false }
            return (a + ab * t - p).length <= tol
        case .arc(let c, let axis, let r):
            let d = p - c
            guard abs(d.dot(axis)) <= tol, abs((d - axis * d.dot(axis)).length - r) <= tol else { return false }
            if edge.start == edge.end { return true }
            let d0 = a - c
            var angle = atan2(axis.dot(d0.cross(d)), d0.dot(d))
            if angle < 0 { angle += 2 * .pi }
            return angle > 0 && angle < sweep(of: edge)
        }
    }

    /// How far along a straight edge `p` is, 0 its start and 1 its end.
    private func share(of edge: Edge, to p: Vec3) -> Double {
        let (x, y) = ((p - position(edge.start)).length, (position(edge.end) - p).length)
        return x + y > 0 ? x / (x + y) : 0.5
    }

    /// Splits an edge at a point on it into two edges meeting at a new corner,
    /// and every face walking it walks both.
    mutating func splitEdge(_ edgeID: Int, at p: Vec3) -> Int {
        guard var edge = edges[edgeID] else { return -1 }
        let v = addVertex(p)
        let oldEnd = edge.end
        let part = share(of: edge, to: p)
        edge.end = v
        edges[edgeID] = edge
        let second = addEdge(edge.curve, v, oldEnd)
        // Both halves keep the round the whole edge had.
        if let s = softenings?[edgeID] {
            softenings?[edgeID] = s.part(0, part)
            softenings?[second] = s.part(part, 1)
        }
        if looseEdges?.contains(edgeID) == true { looseEdges?.insert(second) }
        for (fid, var f) in faces {
            var changed = false
            for li in f.loops.indices {
                var out: [Coedge] = []
                for c in f.loops[li] {
                    if c.edge == edgeID {
                        changed = true
                        if c.forward {
                            out += [c, Coedge(edge: second, forward: true)]
                        } else {
                            out += [Coedge(edge: second, forward: false), c]
                        }
                    } else {
                        out.append(c)
                    }
                }
                f.loops[li] = out
            }
            if changed { faces[fid] = f }
        }
        return v
    }

    // MARK: Push-pull

    /// Pushes or pulls a flat face along the way it looks: a positive distance
    /// pulls it out, a negative one pushes it in. A face standing on its own
    /// becomes a solid; a face of a solid grows the solid or cuts into it, and
    /// sides that land in line with the faces beside them join those faces.
    /// With `newFace` the face is copied out instead of moved, leaving its old
    /// outline as a seam. Rounds on the face's outline move with it, rounds
    /// elsewhere stay, and the sides it stands up are sharp. Returns the moved
    /// face.
    @discardableResult
    public mutating func pushPull(_ faceID: Int, by distance: Double, newFace: Bool = false) throws -> Int {
        try pushPullSettling(faceID, by: distance, newFace: newFace).face
    }

    /// `pushPull`, also naming every round it had to take off because it
    /// could no longer be built (an edge too short for it, or no longer
    /// between two flat faces at an angle).
    public mutating func pushPullSettling(_ faceID: Int, by distance: Double,
                                          newFace: Bool = false) throws -> (face: Int, droppedRounds: [ModelerDroppedRound]) {
        let saved = self
        do {
            let r = try pushPullUnchecked(faceID, by: distance, newFace: newFace)
            if check(changedSince: saved).isEmpty {
                return (r, try settleSoftenings(since: saved))
            }
        } catch {
            self = saved
            throw error
        }
        // The full distance does not leave a sound solid: find how far it can
        // go cleanly, so the tool can stop there and say why.
        self = saved
        var lo = 0.0, hi = abs(distance)
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            var trial = saved
            if (try? trial.pushPullUnchecked(faceID, by: mid * (distance < 0 ? -1 : 1), newFace: newFace)) != nil,
               trial.check(changedSince: saved).isEmpty {
                lo = mid
            } else {
                hi = mid
            }
        }
        throw ModelerError.wouldCut(at: lo)
    }

    mutating func pushPullUnchecked(_ faceID: Int, by distance: Double, newFace: Bool) throws -> Int {
        guard let face = faces[faceID] else { throw ModelerError.noSuchFace }
        guard case .plane = face.surface else { throw ModelerError.notAFlatFace }
        guard abs(distance) > Self.tolerance * 10, distance.isFinite else { throw ModelerError.zeroDistance }
        let uses = edgeUses()
        let boundary = Set(face.loops.flatMap { $0.map(\.edge) })

        if standsAlone(faceID) {
            // A face that is not part of a closed solid becomes a solid of its
            // own, not stuck to the sheet it was drawn on (which keeps a hole
            // where it was, covered by the new solid's base).
            if boundary.contains(where: { (uses[$0]?.count ?? 0) > 1 }) { detach(faceID) }
            var d = distance
            if d < 0, var f = faces[faceID] {
                f.surface = f.surface.flipped
                f.loops = f.loops.map { $0.reversed().map(\.reversed) }
                faces[faceID] = f
                d = -d
            }
            guard let f = faces[faceID], case .plane(let plane) = f.surface else { throw ModelerError.noSuchFace }
            let free = freeTravel(faceID, along: plane.normal, within: d)
            let original = f.loops
            guard d < free - Self.tolerance * 10 else {
                // Landing exactly where it meets a solid (a face closed
                // across a notch, pushed down to the floor): the walls that
                // land on the solid's go, and the two are one solid.
                if abs(d - free) <= Self.tolerance * 100 {
                    var trial = self
                    _ = try trial.extrude(faceID, by: d)
                    _ = trial.addFace(.plane(plane.flipped), original.map { $0.reversed().map(\.reversed) })
                    if trial.fuseOnto(faceID) {
                        self = trial
                        return faces[faceID] != nil ? faceID : (faces.keys.max() ?? faceID)
                    }
                }
                throw ModelerError.blocked(at: free)
            }
            _ = try extrude(faceID, by: d)
            _ = addFace(.plane(plane.flipped), original.map { $0.reversed().map(\.reversed) })
            return faceID
        }

        guard case .plane(let plane) = face.surface else { throw ModelerError.notAFlatFace }
        let direction = distance > 0 ? plane.normal : -plane.normal
        let free = freeTravel(faceID, along: direction, within: abs(distance))
        guard abs(distance) < free - Self.tolerance * 10 else {
            // Stopping exactly on a face behind that it fits inside goes
            // through: SketchUp's push to the far side of a wall.
            if abs(abs(distance) - free) <= Self.tolerance * 10, !newFace,
               let far = landing(faceID, by: distance) {
                return try pushThrough(faceID, by: distance, into: far)
            }
            throw ModelerError.blocked(at: free)
        }
        let sides = try extrude(faceID, by: distance)
        // A round on the face's outline moves with the face: the edge it was
        // on is now the foot of a side (or gone, joined into the face beside
        // it), and the edge the face carries out is the corner it rounded.
        if let map = softenings, !map.isEmpty, let moved = faces[faceID] {
            // `extrude` swaps each edge of the loops for its moved copy in place.
            for (o, n) in zip(face.loops.flatMap { $0.map(\.edge) }, moved.loops.flatMap { $0.map(\.edge) }) {
                guard let s = map[o] else { continue }
                softenings?[n] = s
                softenings?[o] = nil
            }
        }
        if !newFace {
            for (side, oldEdge) in sides { joinIfInLine(side, across: oldEdge) }
            weldOverlaps()
            tidy()
        } else {
            // Keeping the face keeps a side that runs on from the face beside
            // it as a seam, but a side lying back over the face beside it (a
            // box's end pushed in, a pocket's floor pushed back up) joins it,
            // or the solid folds onto itself.
            let over = sides.filter { liesOver($0.0, across: $0.1) }
            for (side, oldEdge) in over { joinIfInLine(side, across: oldEdge) }
            if !over.isEmpty {
                weldOverlaps()
                tidy()
            }
            if let moved = faces[faceID] { roundOn(from: face, to: moved) }
        }
        pruneSoftenings()
        return faceID
    }

    /// Whether side face `sideID` lies in the surface of the face across
    /// `edgeID` and on the same side of that edge as it: lying over it,
    /// rather than running on from it.
    func liesOver(_ sideID: Int, across edgeID: Int) -> Bool {
        guard let side = faces[sideID], let uses = edgeUses()[edgeID], uses.count == 2,
              let su = uses.first(where: { $0.face == sideID }), let nu = uses.first(where: { $0.face != sideID }),
              let n = faces[nu.face],
              side.surface.coincidence(with: n.surface, tolerance: Self.tolerance * 100) != nil else { return false }
        // Each face lies to the left of the edge as its own loop walks it.
        func inside(_ f: Face, forward: Bool) -> Vec3 {
            let m = middle(of: Coedge(edge: edgeID, forward: forward))
            return f.surface.normal(at: m.point).cross(m.tangent)
        }
        return inside(side, forward: su.forward).dot(inside(n, forward: nu.forward)) > 0
    }

    /// After a push that leaves its face behind as a seam: a side standing
    /// up straight on from a rounded edge (a long edge of a rounded box,
    /// pushed further along) is rounded the same, so the round runs on to
    /// the moved face as it does when the push joins the sides, rather than
    /// stopping at the seam where nothing can close it.
    mutating func roundOn(from old: Face, to moved: Face) {
        guard let map = softenings, !map.isEmpty else { return }
        let outline = Set(old.loops.flatMap { $0.map(\.edge) })
        for (o, n) in zip(old.loops.flatMap { $0 }, moved.loops.flatMap { $0 }) {
            let v = start(of: o), w = start(of: n)
            guard v != w, let side = edges.first(where: { ($0.value.start == v && $0.value.end == w) || ($0.value.start == w && $0.value.end == v) })?.key,
                  softenings?[side] == nil else { continue }
            let up = (position(w) - position(v)).normalized
            for (id, e) in edges where map[id] != nil && !outline.contains(id) && (e.start == v || e.end == v) {
                guard case .line = e.curve else { continue }
                let far = e.start == v ? e.end : e.start
                // In line, and running in from the far side to v.
                if (position(v) - position(far)).normalized.dot(up) > 1 - 1e-9 {
                    softenings?[side] = map[id]
                    break
                }
            }
        }
    }

    /// The face a flat face lands on when moved `distance` along its normal,
    /// when it lands wholly inside it: a face of the same plane looking the
    /// other way, the moved outline strictly inside its outline, clear of its
    /// holes, and surrounding none of them. Nil when it lands anywhere else.
    func landing(_ faceID: Int, by distance: Double) -> Int? {
        guard let face = faces[faceID], face.loops.count == 1, let loop = face.loops.first,
              case .plane(let plane) = face.surface else { return nil }
        let shift = plane.normal * distance
        let moved = polygon(of: loop, detail: .coarse).map { $0 + shift }
        guard let probe = moved.first else { return nil }
        for (fid, f) in faces.sorted(by: { $0.key < $1.key }) where fid != faceID {
            guard case .plane(let p) = f.surface, p.normal.dot(plane.normal) < -1 + 1e-9,
                  abs(p.distance(to: probe)) <= 1e-6 else { continue }
            let flat = moved.map(p.local)
            let loops = f.loops.map { polygon(of: $0, detail: .coarse).map(p.local) }
            guard let outer = loops.first,
                  flat.allSatisfy({ ModelerTriangulate.contains(outer, $0, strictly: true) }) else { continue }
            if loops.contains(where: { ModelerTriangulate.crosses(flat, $0) }) { continue }
            let clearOfHoles = loops.dropFirst().allSatisfy { hole in
                !flat.contains { ModelerTriangulate.contains(hole, $0, strictly: false) }
                    && !(hole.first.map { ModelerTriangulate.contains(flat, $0, strictly: false) } ?? false)
            }
            if clearOfHoles { return fid }
        }
        return nil
    }

    /// Pushes a face onto the face it lands inside and cuts through: the
    /// pushed face goes, its moved outline becomes a hole in the far face, and
    /// the sides it stood up line the hole. Returns the far face.
    private mutating func pushThrough(_ faceID: Int, by distance: Double, into far: Int) throws -> Int {
        let sides = try extrude(faceID, by: distance)
        guard let moved = faces[faceID]?.loops.first, var back = faces[far] else { throw ModelerError.noSuchFace }
        // The moved outline turns anticlockwise about the pushed face's normal,
        // which is clockwise about the far face's: a hole as it stands.
        back.loops.append(moved)
        faces[far] = back
        faces[faceID] = nil
        for (side, oldEdge) in sides { joinIfInLine(side, across: oldEdge) }
        tidy()
        return far
    }

    /// Whether a face is not part of a closed solid: some edge of the faces
    /// joined to it is the edge of only one face.
    func standsAlone(_ faceID: Int) -> Bool {
        let uses = edgeUses()
        var seen: Set<Int> = [faceID]
        var stack = [faceID]
        while let f = stack.popLast() {
            for l in faces[f]?.loops ?? [] {
                for c in l {
                    let list = uses[c.edge] ?? []
                    if list.count < 2 { return true }
                    for u in list where seen.insert(u.face).inserted { stack.append(u.face) }
                }
            }
        }
        return false
    }

    /// Gives a face its own corners and edges, so moving it moves nothing else.
    private mutating func detach(_ faceID: Int) {
        guard var f = faces[faceID] else { return }
        var vmap: [Int: Int] = [:]
        var emap: [Int: Int] = [:]
        for loop in f.loops {
            for c in loop {
                guard let e = edges[c.edge] else { continue }
                for v in [e.start, e.end] where vmap[v] == nil { vmap[v] = addVertex(position(v)) }
            }
        }
        for loop in f.loops {
            for c in loop where emap[c.edge] == nil {
                guard let e = edges[c.edge] else { continue }
                emap[c.edge] = addEdge(e.curve, vmap[e.start] ?? e.start, vmap[e.end] ?? e.end)
            }
        }
        f.loops = f.loops.map { $0.map { Coedge(edge: emap[$0.edge] ?? $0.edge, forward: $0.forward) } }
        faces[faceID] = f
        removeUnused()
    }

    /// Moves a flat face `d` along its normal and stands a side face on each
    /// of its edges. Returns each side and the old edge it stands on.
    private mutating func extrude(_ faceID: Int, by d: Double) throws -> [(Int, Int)] {
        guard var f = faces[faceID], case .plane(let plane) = f.surface else { throw ModelerError.noSuchFace }
        let offset = plane.normal * d
        var vmap: [Int: Int] = [:]
        var vertical: [Int: Int] = [:]
        var emap: [Int: Int] = [:]
        for loop in f.loops {
            for c in loop {
                guard let e = edges[c.edge] else { throw ModelerError.wouldBreak("a loop names a missing edge") }
                for v in [e.start, e.end] where vmap[v] == nil {
                    let nv = addVertex(position(v) + offset)
                    vmap[v] = nv
                    vertical[v] = addEdge(.line, v, nv)
                }
            }
        }
        for loop in f.loops {
            for c in loop where emap[c.edge] == nil {
                guard let e = edges[c.edge], let s = vmap[e.start], let t = vmap[e.end] else { continue }
                emap[c.edge] = addEdge(e.curve.translated(by: offset), s, t)
            }
        }
        var sides: [(Int, Int)] = []
        for loop in f.loops {
            for c in loop {
                let p = start(of: c), q = end(of: c)
                guard let vq = vertical[q], let vp = vertical[p], let moved = emap[c.edge],
                      let edge = edges[c.edge] else { throw ModelerError.wouldBreak("a side has no edges") }
                let sideLoop = [c, Coedge(edge: vq, forward: true), Coedge(edge: moved, forward: !c.forward), Coedge(edge: vp, forward: false)]
                let surface: ModelerSurface
                switch edge.curve {
                case .line:
                    let along = (position(q) - position(p)).normalized
                    surface = .plane(ModelerPlane(origin: position(p), normal: along.cross(offset), u: along))
                case .arc(let centre, let axis, let r):
                    let mid = middle(of: c)
                    let sideNormal = mid.tangent.cross(offset)
                    let radial = mid.point - centre
                    surface = .cylinder(ModelerCylinder(origin: centre, axis: axis, radius: r,
                                                        outward: sideNormal.dot(radial) > 0,
                                                        reference: position(p) - centre))
                }
                sides.append((addFace(surface, [sideLoop]), c.edge))
            }
        }
        f.loops = f.loops.map { $0.map { Coedge(edge: emap[$0.edge] ?? $0.edge, forward: $0.forward) } }
        f.surface = .plane(plane.translated(by: offset))
        faces[faceID] = f
        return sides
    }

    /// When a new side lies on the same surface as the face across its old
    /// edge, the two become one face: the side is walked into that face's loop
    /// in place of the edge between them (which grows the face when they look
    /// the same way and cuts the side out of it when they look opposite ways).
    private mutating func joinIfInLine(_ sideID: Int, across edgeID: Int) {
        guard let side = faces[sideID], let sideLoop = side.loops.first else { return }
        guard let k = sideLoop.firstIndex(where: { $0.edge == edgeID }) else { return }
        var other: (face: Int, loop: Int, index: Int)?
        for (fid, f) in faces where fid != sideID {
            for (li, loop) in f.loops.enumerated() {
                if let ci = loop.firstIndex(where: { $0.edge == edgeID }) { other = (fid, li, ci) }
            }
        }
        guard let o = other, var n = faces[o.face],
              side.surface.coincidence(with: n.surface, tolerance: Self.tolerance * 100) != nil else { return }
        let rest = (1..<sideLoop.count).map { sideLoop[(k + $0) % sideLoop.count] }
        var loop = n.loops[o.loop]
        loop.replaceSubrange(o.index...o.index, with: rest)
        n.loops[o.loop] = loop
        faces[o.face] = n
        faces[sideID] = nil
        edges[edgeID] = nil
    }

    /// After a side joins the face it lies in: a corner lying part way along
    /// a straight edge splits that edge there, and two straight edges
    /// between the same two corners become one. A join that runs a side
    /// back along part of another edge (half a cylinder's base pushed in
    /// where the cut ends at the seam, a pocket's floor pushed back up)
    /// then walks one edge there and back, which `tidy` takes out, rather
    /// than leaving two edges lying over each other and a crack beside them.
    mutating func weldOverlaps() {
        var used = Set<Int>()
        for f in faces.values { for l in f.loops { for c in l { used.insert(start(of: c)) } } }
        let corners = ModelerCornerGrid(used.map { ($0, position($0)) })
        // Lowest edge first and, on it, lowest corner first. A split makes an
        // edge numbered after all the rest and moves no corner, so the edges
        // already passed need no second look.
        var line = edges.keys.sorted()
        var next = 0, splits = 0
        while next < line.count, splits < 256 {
            let eid = line[next]
            guard let e = edges[eid], case .line = e.curve else {
                next += 1
                continue
            }
            let a = position(e.start), ab = position(e.end) - a
            let len2 = ab.dot(ab)
            let reach = Self.tolerance / len2.squareRoot()
            let on = len2 > 0 ? corners.lowest(near: a, a + ab, within: Self.tolerance * 2) { v, p in
                guard v != e.start, v != e.end else { return false }
                let t = (p - a).dot(ab) / len2
                return t > reach && t < 1 - reach && (p - (a + ab * t)).length <= Self.tolerance
            } : nil
            guard let on else {
                next += 1
                continue
            }
            let had = Set(edges.keys)
            splitEdge(eid, atVertex: on)
            line += edges.keys.filter { !had.contains($0) }
            splits += 1
        }
        // The same two corners joined twice along one line: one edge.
        var byEnds: [SIMD2<Int>: Int] = [:]
        for eid in edges.keys.sorted() {
            guard let e = edges[eid], case .line = e.curve, e.start != e.end else { continue }
            let key = SIMD2(min(e.start, e.end), max(e.start, e.end))
            guard let keep = byEnds[key], let k = edges[keep] else {
                byEnds[key] = eid
                continue
            }
            let same = k.start == e.start
            for (fid, var f) in faces {
                var changed = false
                for li in f.loops.indices {
                    for ci in f.loops[li].indices where f.loops[li][ci].edge == eid {
                        f.loops[li][ci] = Coedge(edge: keep, forward: same ? f.loops[li][ci].forward : !f.loops[li][ci].forward)
                        changed = true
                    }
                }
                if changed { faces[fid] = f }
            }
            if softenings?[keep] == nil, let s = softenings?[eid] { softenings?[keep] = same ? s : s.turned }
            softenings?[eid] = nil
            edges[eid] = nil
        }
    }

    /// `splitEdge` at a corner the body already has.
    mutating func splitEdge(_ edgeID: Int, atVertex v: Int) {
        guard var edge = edges[edgeID] else { return }
        let oldEnd = edge.end, part = share(of: edge, to: position(v))
        edge.end = v
        edges[edgeID] = edge
        let second = addEdge(edge.curve, v, oldEnd)
        if let s = softenings?[edgeID] {
            softenings?[edgeID] = s.part(0, part)
            softenings?[second] = s.part(part, 1)
        }
        if looseEdges?.contains(edgeID) == true { looseEdges?.insert(second) }
        for (fid, var f) in faces {
            var changed = false
            for li in f.loops.indices {
                var out: [Coedge] = []
                for c in f.loops[li] {
                    if c.edge == edgeID {
                        changed = true
                        out += c.forward ? [c, Coedge(edge: second, forward: true)] : [Coedge(edge: second, forward: false), c]
                    } else {
                        out.append(c)
                    }
                }
                f.loops[li] = out
            }
            if changed { faces[fid] = f }
        }
    }

    /// Cleans up after faces join: a loop that runs along an edge and straight
    /// back drops both, an edge no face uses goes, and a corner where two
    /// straight edges meet in line goes, its edges becoming one.
    mutating func tidy() {
        for (fid, var f) in faces {
            var changed = false
            for li in f.loops.indices {
                var loop = f.loops[li]
                var removed = true
                while removed && loop.count >= 2 {
                    removed = false
                    for i in loop.indices {
                        let j = (i + 1) % loop.count
                        if loop[i].edge == loop[j].edge, loop[i].forward != loop[j].forward, i != j {
                            if j > i {
                                loop.remove(at: j)
                                loop.remove(at: i)
                            } else {
                                loop.remove(at: i)
                                loop.remove(at: j)
                            }
                            removed = true
                            changed = true
                            break
                        }
                    }
                }
                f.loops[li] = loop
            }
            if changed {
                f.loops = f.loops.enumerated().filter { $0.offset == 0 || !$0.element.isEmpty }.map(\.element)
                faces[fid] = f
            }
        }
        removeUnused()
        var incident: [Int: [Int]] = [:]
        for (eid, e) in edges {
            incident[e.start, default: []].append(eid)
            if e.end != e.start { incident[e.end, default: []].append(eid) }
        }
        // Lowest corner first, keeping the lower edge, so the same step on the
        // same body names its edges the same every time it runs.
        for v in incident.filter({ $0.value.count == 2 }).keys.sorted() {
            guard let pair = incident[v]?.sorted(), pair.count == 2,
                  mergeStraight(at: v, pair[0], pair[1]), let kept = edges[pair[0]] else { continue }
            for end in [kept.start, kept.end] {
                incident[end] = incident[end]?.map { $0 == pair[1] ? pair[0] : $0 }
            }
        }
    }

    /// Two straight edges meeting in line at `v` become one.
    private mutating func mergeStraight(at v: Int, _ e1: Int, _ e2: Int) -> Bool {
        guard let a = edges[e1], let b = edges[e2], case .line = a.curve, case .line = b.curve else { return false }
        let far1 = a.start == v ? a.end : a.start
        let far2 = b.start == v ? b.end : b.start
        guard far1 != v, far2 != v, far1 != far2 else { return false }
        let pv = position(v)
        let d1 = (position(far1) - pv), d2 = (position(far2) - pv)
        guard d1.length > 0, d2.length > 0, d1.normalized.cross(d2.normalized).length < 1e-9 else { return false }
        // Every face walking one must walk the other straight after it.
        var plan: [(face: Int, loop: Int, index: Int, forward: Bool)] = []
        for (fid, f) in faces {
            for (li, loop) in f.loops.enumerated() {
                let n = loop.count
                for i in loop.indices {
                    let c = loop[i], d = loop[(i + 1) % n]
                    let pair = Set([c.edge, d.edge])
                    if pair == Set([e1, e2]), n > 1, end(of: c) == v {
                        plan.append((fid, li, i, start(of: c) == far1))
                    }
                }
            }
        }
        let usesCount = faces.values.reduce(0) { sum, f in
            sum + f.loops.reduce(0) { $0 + $1.filter { $0.edge == e1 || $0.edge == e2 }.count }
        }
        guard usesCount == plan.count * 2 else { return false }
        edges[e1] = Edge(curve: .line, start: far1, end: far2)
        edges[e2] = nil
        // One edge now runs the length of both: it keeps the round either
        // had (an edge a push lengthened stays round its whole length).
        let first = softenings?[e1].map { a.start == v ? $0.turned : $0 }, then = softenings?[e2].map { b.start == v ? $0 : $0.turned }
        if let s = first ?? then {
            let (l1, l2) = (d1.length, d2.length)
            softenings?[e1] = first.flatMap { f in then.map { f.joined(to: $0, at: l1 / (l1 + l2)) } } ?? s
        }
        softenings?[e2] = nil
        looseEdges?.remove(e2)
        // Later positions first, so earlier ones in the same loop stay put.
        for step in plan.sorted(by: { $0.index > $1.index }) {
            guard var f = faces[step.face] else { continue }
            var loop = f.loops[step.loop]
            let n = loop.count
            let i = step.index, j = (step.index + 1) % n
            let merged = Coedge(edge: e1, forward: step.forward)
            if j > i {
                loop.replaceSubrange(i...j, with: [merged])
            } else {
                loop.remove(at: i)
                loop[0] = merged
            }
            f.loops[step.loop] = loop
            faces[step.face] = f
        }
        vertices[v] = nil
        return true
    }

    /// Drops edges no face walks and corners no edge touches.
    mutating func removeUnused() {
        var used = Set<Int>()
        for f in faces.values { for l in f.loops { for c in l { used.insert(c.edge) } } }
        // A loose edge a face has taken in is the face's edge from now on.
        if var loose = looseEdges {
            loose = loose.filter { edges[$0] != nil && !used.contains($0) }
            looseEdges = loose.isEmpty ? nil : loose
        }
        used.formUnion(looseEdges ?? [])
        for id in Array(edges.keys) where !used.contains(id) { edges[id] = nil }
        var touched = Set<Int>()
        for e in edges.values {
            touched.insert(e.start)
            touched.insert(e.end)
        }
        for id in Array(vertices.keys) where !touched.contains(id) { vertices[id] = nil }
    }

    /// How far a face can move along `direction` before it runs into other
    /// geometry: rays from the face along the way it moves, and from every
    /// other corner back toward it. Faces touching the face are left out, and
    /// so is anything outside the box the move sweeps through (`within` far).
    func freeTravel(_ faceID: Int, along direction: Vec3, within reach: Double) -> Double {
        guard let face = faces[faceID] else { return 0 }
        let dir = direction.normalized
        var touching = Set<Int>()
        for l in face.loops { for c in l { touching.insert(start(of: c)); touching.insert(end(of: c)) } }
        let moving = faceTriangles(faceID, face, detail: .coarse)
        guard let first = moving.first?.0 else { return .infinity }
        var lo = first, hi = first
        func grow(_ p: Vec3) {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        var origins: [Vec3] = []
        for t in moving {
            for p in [t.0, t.1, t.2] { grow(p) }
            origins.append((t.0 + t.1 + t.2) / 3)
        }
        for l in face.loops { origins += polygon(of: l, detail: .coarse) }
        let pad = Self.tolerance * 100
        let sweptLo = Vec3(min(lo.x, lo.x + dir.x * reach), min(lo.y, lo.y + dir.y * reach), min(lo.z, lo.z + dir.z * reach)) - Vec3(pad, pad, pad)
        let sweptHi = Vec3(max(hi.x, hi.x + dir.x * reach), max(hi.y, hi.y + dir.y * reach), max(hi.z, hi.z + dir.z * reach)) + Vec3(pad, pad, pad)
        var others: [(Vec3, Vec3, Vec3)] = []
        for (fid, f) in faces where fid != faceID {
            if f.loops.contains(where: { l in l.contains { touching.contains(start(of: $0)) } }) { continue }
            for t in faceTriangles(fid, f, detail: .coarse) {
                let tlo = Vec3(min(t.0.x, t.1.x, t.2.x), min(t.0.y, t.1.y, t.2.y), min(t.0.z, t.1.z, t.2.z))
                let thi = Vec3(max(t.0.x, t.1.x, t.2.x), max(t.0.y, t.1.y, t.2.y), max(t.0.z, t.1.z, t.2.z))
                if thi.x < sweptLo.x || thi.y < sweptLo.y || thi.z < sweptLo.z
                    || tlo.x > sweptHi.x || tlo.y > sweptHi.y || tlo.z > sweptHi.z { continue }
                others.append(t)
            }
        }
        guard !others.isEmpty else { return .infinity }
        var best = Double.infinity
        for o in origins {
            for t in others {
                if let h = Self.ray(o, dir, t.0, t.1, t.2), h > Self.tolerance { best = min(best, h) }
            }
        }
        var corners: [Vec3] = []
        for t in others { corners += [t.0, t.1, t.2] }
        for o in corners {
            for t in moving {
                if let h = Self.ray(o, -dir, t.0, t.1, t.2), h > Self.tolerance { best = min(best, h) }
            }
        }
        return best
    }

    /// Where a ray from `o` along `d` meets a triangle, as a distance along it.
    static func ray(_ o: Vec3, _ d: Vec3, _ a: Vec3, _ b: Vec3, _ c: Vec3) -> Double? {
        let e1 = b - a, e2 = c - a
        let p = d.cross(e2)
        let det = e1.dot(p)
        guard abs(det) > 1e-14 else { return nil }
        let inv = 1 / det
        let s = o - a
        let u = s.dot(p) * inv
        guard u >= -1e-9, u <= 1 + 1e-9 else { return nil }
        let q = s.cross(e1)
        let v = d.dot(q) * inv
        guard v >= -1e-9, u + v <= 1 + 1e-9 else { return nil }
        let t = e2.dot(q) * inv
        return t > 0 ? t : nil
    }

    // MARK: Checking

    /// Everything wrong with the body, in words; empty when it is sound.
    public func check() -> [String] { check(only: nil) }

    /// What is wrong with the parts of the body an operation changed: every
    /// face that is new or different from `old`, its edges, and the solids it
    /// belongs to.
    func check(changedSince old: ModelerBody) -> [String] {
        check(only: changedFaces(since: old))
    }

    /// Every face that is new or different from `old`, or whose corners moved.
    func changedFaces(since old: ModelerBody) -> Set<Int> {
        var touched = Set<Int>()
        for (fid, f) in faces where old.faces[fid] != f { touched.insert(fid) }
        // A face whose corners moved is changed too, though its loops are not.
        var movedVertices = Set<Int>()
        for (vid, v) in vertices where old.vertices[vid] != v { movedVertices.insert(vid) }
        if !movedVertices.isEmpty {
            for (fid, f) in faces where !touched.contains(fid) {
                if f.loops.contains(where: { l in l.contains { movedVertices.contains(start(of: $0)) } }) { touched.insert(fid) }
            }
        }
        return touched
    }

    func check(only: Set<Int>?) -> [String] {
        var problems: [String] = []
        let uses = edgeUses()
        var edgeSet: Set<Int>?
        if let only {
            var s = Set<Int>()
            for fid in only { for l in faces[fid]?.loops ?? [] { for c in l { s.insert(c.edge) } } }
            edgeSet = s
        }
        for (eid, e) in edges where edgeSet?.contains(eid) ?? true {
            guard vertices[e.start] != nil, vertices[e.end] != nil else {
                problems.append("edge \(eid) has a missing corner")
                continue
            }
            if case .line = e.curve, (position(e.start) - position(e.end)).length <= Self.tolerance {
                problems.append("edge \(eid) has no length")
            }
            if case .arc(let c, let axis, let r) = e.curve {
                for v in [e.start, e.end] {
                    let d = position(v) - c
                    if abs(d.dot(axis)) > 1e-6 || abs(d.length - r) > 1e-6 * max(1, r) {
                        problems.append("edge \(eid) is an arc whose corner is off its circle")
                    }
                }
            }
            let list = uses[eid] ?? []
            if list.count > 2 { problems.append("edge \(eid) is shared by \(list.count) faces") }
            if list.count == 2, list[0].forward == list[1].forward {
                problems.append("edge \(eid) is walked the same way by both its faces (a face is inside out)")
            }
        }
        for (fid, f) in faces where only?.contains(fid) ?? true {
            guard !f.loops.isEmpty, !(f.loops.first?.isEmpty ?? true) else {
                problems.append("face \(fid) has no outline")
                continue
            }
            for (li, loop) in f.loops.enumerated() {
                for (i, c) in loop.enumerated() {
                    guard edges[c.edge] != nil else {
                        problems.append("face \(fid) walks a missing edge")
                        continue
                    }
                    if end(of: c) != start(of: loop[(i + 1) % loop.count]) {
                        problems.append("face \(fid) loop \(li) is broken")
                    }
                }
                for c in loop {
                    for v in [start(of: c), end(of: c)] where abs(f.surface.distance(to: position(v))) > 1e-6 {
                        problems.append("face \(fid) has a corner off its surface")
                    }
                }
            }
            if !problems.isEmpty { continue }
            // A corner a hair inside a curve lies outside the few straight
            // segments that stand for it: a fault counts only when it is
            // there on the true curve too.
            if !checkWinding(fid, f).isEmpty { problems += checkWinding(fid, f, detail: .exact) }
        }
        if problems.isEmpty {
            for (component, volume) in closedVolumes(detail: .coarse, touching: only) where volume <= 0 {
                problems.append("the solid with face \(component) is inside out (volume \(volume))")
            }
        }
        return problems
    }

    /// The outline turns anticlockwise about the face's normal, holes the other
    /// way, and no loop crosses itself or another.
    private func checkWinding(_ fid: Int, _ f: Face, detail: ModelerDetail = .coarse) -> [String] {
        let flat: [[(Double, Double)]]
        switch f.surface {
        case .plane(let p):
            flat = f.loops.map { polygon(of: $0, detail: detail).map(p.local) }
        case .cylinder(let c):
            flat = f.loops.map { parameterPolygon(polygon(of: $0, detail: detail), on: c) }
        }
        var problems: [String] = []
        for (li, l) in flat.enumerated() {
            let area = ModelerTriangulate.signedArea(l)
            if li == 0, area <= 0 { problems.append("face \(fid) is inside out") }
            if li > 0, area >= 0 { problems.append("face \(fid) has a hole wound the wrong way") }
            if case .plane = f.surface, ModelerTriangulate.crossesItself(l) {
                problems.append("face \(fid) has a loop that crosses itself")
            }
        }
        if case .plane = f.surface {
            for i in flat.indices {
                for j in flat.indices where j > i && ModelerTriangulate.crosses(flat[i], flat[j]) {
                    problems.append("face \(fid) has loops that cross")
                }
            }
        }
        return problems
    }

    /// A loop on a cylinder unrolled flat: angle times radius across, height up.
    func parameterPolygon(_ pts: [Vec3], on c: ModelerCylinder) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        var last: Double?
        for p in pts {
            var (angle, h) = c.parameters(of: p)
            if let l = last {
                while angle - l > .pi { angle -= 2 * .pi }
                while angle - l < -.pi { angle += 2 * .pi }
            }
            last = angle
            out.append((angle * c.radius, h))
        }
        if !c.outward { out = out.map { (-$0.0, $0.1) } }
        return out
    }

    /// Faces grouped into connected pieces; a piece is closed when every edge
    /// in it is shared by two of its faces.
    func components() -> [(faces: [Int], closed: Bool)] {
        let uses = edgeUses()
        var seen = Set<Int>()
        var out: [(faces: [Int], closed: Bool)] = []
        for start in faces.keys.sorted() where !seen.contains(start) {
            var stack = [start]
            var members: [Int] = []
            var closed = true
            seen.insert(start)
            while let f = stack.popLast() {
                members.append(f)
                for l in faces[f]?.loops ?? [] {
                    for c in l {
                        let list = uses[c.edge] ?? []
                        if list.count != 2 { closed = false }
                        for u in list where !seen.contains(u.face) {
                            seen.insert(u.face)
                            stack.append(u.face)
                        }
                    }
                }
            }
            out.append((members, closed))
        }
        return out
    }

    /// The closed solids' volume, their softened edges rounded or cut.
    func softenedVolume(detail: ModelerDetail) -> Double {
        guard softenings?.isEmpty == false else { return closedVolumes(detail: detail).reduce(0) { $0 + $1.1 } }
        let closed = Set(components().filter(\.closed).flatMap(\.faces))
        return softened(detail: detail).triangles.reduce(0) { sum, t in
            closed.contains(t.owner.face) ? sum + t.p.0.dot(t.p.1.cross(t.p.2)) / 6 : sum
        }
    }

    func closedVolumes(detail: ModelerDetail, touching only: Set<Int>? = nil) -> [(Int, Double)] {
        components().filter { comp in
            comp.closed && (only.map { set in comp.faces.contains { set.contains($0) } } ?? true)
        }.map { comp in
            var v = 0.0
            for fid in comp.faces {
                guard let f = faces[fid] else { continue }
                for t in faceTriangles(fid, f, detail: detail) { v += t.0.dot(t.1.cross(t.2)) / 6 }
            }
            return (comp.faces.min() ?? 0, v)
        }
    }

    // MARK: Measuring

    /// The volume of every closed solid together.
    public func volume(detail: ModelerDetail = .standard) -> Double {
        let done = finishedPieces(detail: detail), finished = Set(done.map(\.target))
        return softenedVolume(detail: detail) + done.reduce(0) { $0 + $1.volume } + sweepMeshes(detail: detail).reduce(0) { sum, entry in
            let m = entry.1
            guard !finished.contains(entry.0) else { return sum }
            guard m.closed || (sweeps?[entry.0]?.capped ?? true) else { return sum }
            return sum + m.triangles.reduce(0) { $0 + m.positions[$1.0].dot(m.positions[$1.1].cross(m.positions[$1.2])) / 6 }
        } + cageVolume(leavingOut: finished) + skinVolume(detail: detail, leavingOut: finished) + sculptVolume
    }

    /// A face's area.
    public func area(of faceID: Int, detail: ModelerDetail = .standard) -> Double {
        guard let f = faces[faceID] else { return 0 }
        return faceTriangles(faceID, f, detail: detail).reduce(0) { sum, t in
            sum + (t.1 - t.0).cross(t.2 - t.0).length / 2
        }
    }
}

extension ModelerBody {
    /// A face and its neighbours in words, for working out what went wrong.
    func debugDescription(around faceID: Int) -> String {
        var ids: Set<Int> = [faceID]
        let uses = edgeUses()
        for l in faces[faceID]?.loops ?? [] { for c in l { for u in uses[c.edge] ?? [] { ids.insert(u.face) } } }
        func fmt(_ p: Vec3) -> String { String(format: "(%.3f,%.3f,%.3f)", p.x, p.y, p.z) }
        var out = ""
        for fid in ids.sorted() {
            guard let f = faces[fid] else { continue }
            let surf: String
            switch f.surface {
            case .plane(let p): surf = "plane n\(fmt(p.normal)) o\(fmt(p.origin))"
            case .cylinder(let c): surf = "cyl r\(c.radius) out \(c.outward)"
            }
            out += "  face \(fid) \(surf)\n"
            for l in f.loops {
                out += "    loop: " + l.map { "e\($0.edge)\($0.forward ? "+" : "-") \(fmt(position(start(of: $0))))" }.joined(separator: " ") + "\n"
            }
        }
        return out
    }
}
