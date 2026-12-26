import Foundation

// MARK: - Soft edges: Round and Bevel
//
// A hard edge made soft, the way a modeller rounds or chamfers it. The body
// keeps its sharp edges as they were drawn and remembers, per edge, how soft
// each is (`softenings`); the round itself is made only when the body is cut
// into triangles (`softened(detail:)`). So softening one more edge later, or
// changing the size of one softened before, always rebuilds from the sharp
// edges: sizes never drift and the result of softening two edges one at a
// time is the result of softening both at once.
//
// What is built, for straight edges between flat faces (a box's edges, the
// ridge between two planes, the edges of a hole through a wall):
//
// * each face is cut back from a softened edge by the round's setback, along
//   a line parallel to the edge (the line the round meets the face on);
// * the round between those two lines is a strip swept along the edge: a
//   true circular arc in section (a rational quadratic curve, exact for the
//   round and fuller or flatter with the profile), smooth for Round and
//   faceted for Bevel;
// * at a corner every face meeting there has a corner point (where its own
//   cut-back lines meet), the strips end on the curve between those points,
//   and what is left is filled: by the face itself when it is flat (a round
//   ending on the face at its end), not at all when nothing is left (two
//   rounds of one size meeting in a mitre), and otherwise by a patch rolled
//   round the balls' centres (a true piece of sphere where three rounds of
//   one size meet, flat facets for bevels).
//
// Curved edges, and edges beside a curved face, are not softened yet: the
// edge is refused with the reason, never built wrongly.

/// How one edge is softened.
public struct ModelerSoftening: Hashable, Codable, Sendable {
    public enum Shape: String, Hashable, Codable, Sendable, CaseIterable {
        /// A smooth arc.
        case round
        /// A flat cut, one or more steps.
        case bevel

        public var title: String { self == .round ? "Round" : "Bevel" }
    }

    public var shape: Shape
    /// Round: the arc's radius. Bevel: how far the cut runs back along each
    /// face. Metres.
    public var size: Double
    /// Bevel: its flat steps (1 when nil). Round: its facets when set; nil
    /// keeps it a true curve, cut as finely as the drawing asks.
    public var segments: Int?
    /// 0.5 is a true circular round; toward 0 flatter (0 a straight cut),
    /// toward 1 fuller (toward the sharp edge).
    public var profile: Double
    /// Round: radii typed at places along the edge, 0 its start and 1 its
    /// end, changing smoothly between them; `size` is the largest. Nil is one
    /// radius all along.
    public var radii: [ModelerRadius]?
    /// Round: it leaves each face already as flat as the face is, so a
    /// reflection runs across with no kink, rather than as a plain arc.
    public var matchesBend: Bool?

    public init(_ shape: Shape = .round, size: Double, segments: Int? = nil, profile: Double = 0.5,
                radii: [ModelerRadius]? = nil, matchesBend: Bool? = nil) {
        self.shape = shape
        self.size = size
        self.segments = segments
        self.profile = profile
        self.radii = radii
        self.matchesBend = matchesBend
    }

    /// The radii, each as a part of `size`, so one clamped is clamped along
    /// its whole length.
    var along: [ModelerRadius]? {
        guard shape == .round, let r = radii, let most = r.map(\.radius).max(), most > 0, r.contains(where: { abs($0.radius - most) > 1e-12 }) else { return nil }
        return r.map { ModelerRadius(at: $0.at, radius: $0.radius / most) }
    }
    /// The radius at each place it was typed at, as built.
    public var radiiBuilt: [ModelerRadius]? { along.map { $0.map { ModelerRadius(at: $0.at, radius: $0.radius * size) } } }

    public static let defaultProfile = 0.5

    /// "round" or "bevel", as a sentence says it.
    var word: String { shape == .round ? "round" : "bevel" }

    /// The round on one part of its edge, from `lo` to `hi` along it, when
    /// the edge is cut in two: its radii there, read off the whole.
    func part(_ lo: Double, _ hi: Double) -> ModelerSoftening {
        guard let built = radiiBuilt, hi - lo > 1e-9 else { return self }
        var ts = built.map(\.at).filter { $0 > lo + 1e-9 && $0 < hi - 1e-9 }
        for k in 0...8 { let t = lo + (hi - lo) * Double(k) / 8; if !ts.contains(where: { abs($0 - t) < 1e-6 }) { ts.append(t) } }
        return with(ts.sorted().map { ModelerRadius(at: min(max(($0 - lo) / (hi - lo), 0), 1), radius: ModelerRadius.read(built, at: $0)) })
    }

    /// The same round on a solid `k` times the size.
    func sized(by k: Double) -> ModelerSoftening {
        var out = self
        out.size *= k
        out.radii = radii.map { $0.map { ModelerRadius(at: $0.at, radius: $0.radius * k) } }
        return out
    }

    /// The same round on its edge walked the other way.
    var turned: ModelerSoftening {
        radiiBuilt.map { with($0.reversed().map { ModelerRadius(at: 1 - $0.at, radius: $0.radius) }) } ?? self
    }

    /// The round on an edge and the one straight after it, as one round on
    /// both, the first as far as `t`.
    func joined(to next: ModelerSoftening, at t: Double) -> ModelerSoftening {
        guard radiiBuilt != nil || next.radiiBuilt != nil else { return self }
        let a = radiiBuilt ?? [ModelerRadius(at: 0, radius: size), ModelerRadius(at: 1, radius: size)]
        let b = next.radiiBuilt ?? [ModelerRadius(at: 0, radius: next.size), ModelerRadius(at: 1, radius: next.size)]
        return with(a.map { ModelerRadius(at: $0.at * t, radius: $0.radius) }
            + b.filter { $0.at > 1e-6 }.map { ModelerRadius(at: t + $0.at * (1 - t), radius: $0.radius) })
    }

    private func with(_ r: [ModelerRadius]) -> ModelerSoftening {
        var out = self
        out.radii = r
        out.size = r.map(\.radius).max() ?? size
        return out
    }
}

/// A round an edit took off because it could no longer be built: the edge it
/// was on, how it was softened, and why, in a person's words.
public struct ModelerDroppedRound: Hashable, Sendable {
    public var edge: Int
    public var softening: ModelerSoftening
    /// Why, as a sentence's end ("its edge is now too short for it").
    public var why: String
    /// Why, in a word or two for a toast ("too short").
    public var label: String
}

/// What a soften step did: the edges softened, and any whose size was too
/// big for the faces beside it, with the size each was clamped to.
public struct ModelerSoftenResult: Hashable, Sendable {
    public var edges: [Int]
    public var clamped: [Int: Double]
}

extension ModelerBody {

    // MARK: Which edges

    /// Why `edge` cannot be softened, in a person's words; nil when it can.
    public func softenProblem(_ edge: Int) -> String? {
        guard let e = edges[edge] else { return "there is no such edge" }
        guard case .line = e.curve else { return "curved edges are not softened yet" }
        let uses = edgeUses()[edge] ?? []
        guard uses.count == 2, uses[0].face != uses[1].face else {
            if uses.count == 2 { return "that is the seam of a round face, not an edge" }
            return uses.count < 2 ? "an edge with a face on one side only has nothing to round" : "that edge is not between two faces"
        }
        for u in uses {
            guard case .plane? = faces[u.face]?.surface else { return "edges beside a curved face are not softened yet" }
        }
        guard let geo = softGeometry(edge, ModelerSoftening(size: 0)) else { return "the faces there are flat, so there is no edge to soften" }
        _ = geo
        return nil
    }

    /// Every edge of `face` that can be softened.
    public func softenableEdges(ofFace face: Int) -> [Int] {
        guard let f = faces[face] else { return [] }
        return f.loops.flatMap { $0.map(\.edge) }.filter { softenProblem($0) == nil }
    }

    /// Every edge of the solid holding `face` (or of the whole body) that
    /// can be softened.
    public func softenableEdges(ofSolidWith face: Int? = nil) -> [Int] {
        let ids: Set<Int>
        if let face { ids = Set(connectedFaces(from: face)) } else { ids = Set(faces.keys) }
        var out = Set<Int>()
        for id in ids { for loop in faces[id]?.loops ?? [] { for c in loop { out.insert(c.edge) } } }
        return out.sorted().filter { softenProblem($0) == nil }
    }

    /// The faces joined to `face` across edges.
    func connectedFaces(from face: Int) -> [Int] {
        let uses = edgeUses()
        var seen: Set<Int> = [face], queue = [face]
        while let f = queue.popLast() {
            for loop in faces[f]?.loops ?? [] {
                for c in loop {
                    for u in uses[c.edge] ?? [] where !seen.contains(u.face) {
                        seen.insert(u.face)
                        queue.append(u.face)
                    }
                }
            }
        }
        return seen.sorted()
    }

    /// The biggest size `edge` takes as `shape` before its round would run
    /// past the faces beside it.
    ///
    /// `together` are the edges softened in the same step; with `fitting` it
    /// is the largest that fits what is there now (`softRoom`).
    public func largestSoftSize(_ edge: Int, shape: ModelerSoftening.Shape, together: Set<Int> = [],
                                fitting: Bool = false) -> Double? {
        guard softenProblem(edge) == nil, let geo = softGeometry(edge, ModelerSoftening(shape, size: 1)) else { return nil }
        let reach = softRoom(edge, together: together, fitting: fitting)
        // Setback per unit size: 1 for a bevel, 1 / tan(theta/2) for a round.
        let perSize = geo.setback
        guard perSize > 0 else { return nil }
        return reach / perSize
    }

    /// How far a face beside `edge` reaches away from it: half of it, so the
    /// edge opposite can be softened as far.
    func softReach(_ edge: Int) -> Double {
        guard let e = edges[edge] else { return 0 }
        let a = position(e.start), d = (position(e.end) - a).normalized
        var reach = Double.infinity
        for u in edgeUses()[edge] ?? [] {
            guard let f = faces[u.face] else { continue }
            for loop in f.loops {
                for p in polygon(of: loop, detail: .coarse) {
                    let off = p - a
                    let across = (off - d * off.dot(d)).length
                    if across > 1e-9 { reach = min(reach, across) }
                }
            }
        }
        return reach.isFinite ? reach * 0.5 * 0.98 : 0
    }

    // MARK: Softening

    /// Softens `edgeIDs` as `softening`; edges already soft take the new
    /// setting. A size too big for an edge is clamped to the largest it
    /// takes, and the result says so. Throws, changing nothing, when none of
    /// the edges can be softened or the result would not be sound.
    @discardableResult
    public mutating func soften(_ edgeIDs: [Int], _ softening: ModelerSoftening) throws -> ModelerSoftenResult {
        guard softening.size.isFinite, softening.size > 0 else { throw ModelerError.zeroDistance }
        if let r = softening.radii, r.isEmpty || !r.allSatisfy({ $0.radius.isFinite && $0.radius > 0 && $0.at >= 0 && $0.at <= 1 }) {
            throw ModelerError.wouldBreak("radii along an edge are each above 0, at places from 0 (its start) to 1 (its end)")
        }
        let ids = Array(Set(edgeIDs)).sorted()
        guard !ids.isEmpty else { throw ModelerError.nothingPicked }
        var problems: [String] = []
        var good: [Int] = []
        for id in ids {
            if let p = softenProblem(id) { problems.append(p) } else { good.append(id) }
        }
        guard !good.isEmpty else { throw ModelerError.wouldBreak(problems.first ?? "nothing there can be softened") }
        let saved = self
        var clamped: [Int: Double] = [:]
        var map = softenings ?? [:]
        for id in good {
            var s = softening
            s.profile = min(max(s.profile, 0), 1)
            if let n = s.segments { s.segments = min(max(n, 1), 64) }
            if var most = largestSoftSize(id, shape: s.shape, together: Set(good)), s.size > most {
                // Never less than it has, while that fits.
                if let has = softenings?[id], has.shape == s.shape, has.size > most,
                   let fits = largestSoftSize(id, shape: s.shape, fitting: true), has.size <= fits * (1 + 1e-6) {
                    most = has.size
                }
                if s.size > most {
                    s.size = most
                    clamped[id] = most
                }
            }
            map[id] = s
        }
        softenings = map
        pruneSoftenings()
        // A radius that changes along an edge can meet a neighbour of another
        // radius and fold over itself at the corner: it is drawn and read.
        let changes = softenings?.values.contains { $0.along != nil } == true
        let detail: ModelerDetail = changes ? .standard : .coarse
        let foldsBefore = changes ? Self.folds(saved.softened(detail: detail)) : 0
        // Shrink what does not fit where softened edges meet.
        for _ in 0..<8 {
            let built = softened(detail: detail)
            let bad = built.dropped.intersection(good)
            // Never one that tears: closed as drawn, unless it was open before.
            if built.isSound, bad.isEmpty, isWhole(built) || (!changes && !saved.isWhole(saved.softened(detail: detail))),
               !changes || (Self.folds(built) <= foldsBefore && isWhole(softened(detail: .coarse))) {
                return ModelerSoftenResult(edges: good, clamped: clamped)
            }
            let shrink = bad.isEmpty ? Set(good) : bad
            for id in shrink {
                guard var s = softenings?[id] else { continue }
                s.size *= 0.8
                softenings?[id] = s
                clamped[id] = s.size
            }
        }
        self = saved
        throw ModelerError.wouldBreak(changes ? "a radius that changes along an edge folds over where it meets a round of another radius: give the edges that meet there the same radius at that corner"
                                      : "the edges meet in a way the round cannot follow yet")
    }

    /// How many triangles of a softened body as drawn face the wrong way.
    static func folds(_ built: ModelerSoftened) -> Int {
        built.triangles.count { t in
            let (a, b, c) = t.p
            return (b - a).cross(c - a).dot(t.n.0 + t.n.1 + t.n.2) < 0
        }
    }

    /// Makes `edgeIDs` sharp again, what they meet running out beside them.
    /// Throws, changing nothing, when that would tear a model that is whole.
    public mutating func makeSharp(_ edgeIDs: [Int]) throws {
        let saved = self
        unsoften(edgeIDs)
        guard softenings != saved.softenings, softenings != nil else { return }
        let built = softened(detail: .coarse)
        if built.dropped.isEmpty, isWhole(built), Self.folds(built) == 0 { return }
        // It was no better before: this is not what tore it.
        let was = saved.softened(detail: .coarse)
        if !was.dropped.isEmpty || !saved.isWhole(was) || Self.folds(was) > 0 { return }
        self = saved
        throw ModelerError.wouldBreak("a round or bevel that runs on from it cannot stop there")
    }

    /// Makes `edgeIDs` sharp again.
    public mutating func unsoften(_ edgeIDs: [Int]) {
        for id in edgeIDs { softenings?[id] = nil }
        if softenings?.isEmpty == true { softenings = nil }
    }

    /// After an edit (a push-pull): every round on an edge the edit touched
    /// that can no longer be built is taken off, and each is named with the
    /// reason; rounds the edit did not touch are left exactly as they were.
    /// Throws, for the caller to put the body back, when what is left still
    /// does not close.
    @discardableResult
    mutating func settleSoftenings(since old: ModelerBody) throws -> [ModelerDroppedRound] {
        pruneSoftenings()
        guard let map = softenings, !map.isEmpty else { return [] }
        let touchedFaces = changedFaces(since: old)
        var touched = Set<Int>()
        for fid in touchedFaces { for l in faces[fid]?.loops ?? [] { for c in l { touched.insert(c.edge) } } }
        for (id, s) in map where old.softenings?[id] != s { touched.insert(id) }
        var dropped: [ModelerDroppedRound] = []
        func drop(_ id: Int, _ why: String, _ label: String) {
            guard let s = softenings?[id] else { return }
            softenings?[id] = nil
            dropped.append(ModelerDroppedRound(edge: id, softening: s, why: why, label: label))
        }
        for id in map.keys.sorted() where touched.contains(id) {
            guard let s = map[id] else { continue }
            if let problem = softenProblem(id) {
                drop(id, problem, problem.contains("curved") ? "by a curved face" : "no edge left")
            } else if let most = largestSoftSize(id, shape: s.shape, fitting: true), s.size > most * (1 + 1e-6) {
                drop(id, "its edge is now too short for it", "too short")
            }
        }
        // A round that was already left sharp before the edit stays as the
        // person set it; one the edit broke (touched, or meeting a new edge
        // at its corner) is taken off and named.
        let wasDropped = old.softenings?.isEmpty == false ? old.softened(detail: .coarse).dropped : []
        for _ in 0..<8 where softenings?.isEmpty == false {
            let built = softened(detail: .coarse)
            let bad = built.dropped.subtracting(wasDropped.subtracting(touched)).filter { softenings?[$0] != nil }
            if bad.isEmpty {
                guard isWhole(built), !built.triangles.isEmpty else { break }
                if softenings?.isEmpty == true { softenings = nil }
                return dropped
            }
            for id in bad.sorted() { drop(id, "the corner it ends at cannot be rounded", "won't close") }
        }
        if softenings?.isEmpty == true { softenings = nil }
        if softenings == nil { return dropped }
        throw ModelerError.wouldBreak("the rounds would not close")
    }

    /// Whether a softened body as drawn is whole: its rounds sound and its
    /// triangles closed, with no edge left open or walked twice.
    /// A body that is open itself (a face deleted, a sheet on the ground) is
    /// whole when it is drawn open only there.
    ///
    /// Each piece is judged on its own: a face closed against an edge, or two
    /// solids side by side, touch along a line that both draw.
    func isWhole(_ built: ModelerSoftened) -> Bool {
        guard built.isSound else { return false }
        let pieces = components(), size = max(boundsSize(), 1e-6)
        var groups = [built.triangles.map(\.p)]
        if pieces.count > 1 {
            var piece: [Int: Int] = [:]
            for (k, c) in pieces.enumerated() { for f in c.faces { piece[f] = k } }
            groups = Dictionary(grouping: built.triangles) { piece[$0.owner.face] ?? -1 }.values.map { $0.map(\.p) }
        }
        return groups.allSatisfy { triangles in
            let sound = ModelerMeshSoundness(triangles: triangles, size: size)
            guard sound.tangledEdges == 0 else { return false }
            return sound.openEdges == 0 || isOpenOnlyAtRims(triangles)
        }
    }

    /// Whether every gap in a softened body as drawn is where the body is
    /// open: along an edge only one face walks, or round the end of a round
    /// that runs out at one.
    func isOpenOnlyAtRims(_ triangles: [(Vec3, Vec3, Vec3)]) -> Bool {
        let uses = edgeUses()
        let rims = edges.keys.filter { uses[$0]?.count == 1 }
        guard !rims.isEmpty else { return false }
        let runs = rims.map { samples(of: $0, detail: .coarse) }
        var rimCorners = Set<Int>()
        for id in rims { if let e = edges[id] { rimCorners.formUnion([e.start, e.end]) } }
        // Round each open corner a round ends at, how far it cuts in.
        var ends: [(at: Vec3, reach: Double)] = []
        for (id, _) in softenings ?? [:] {
            guard let e = edges[id] else { continue }
            for v in [e.start, e.end] where rimCorners.contains(v) { ends.append((position(v), softReach(id) * 1.01)) }
        }
        let near = max(1e-6, boundsSize() * 1e-3)
        return ModelerSoftMesh.gaps(triangles).allSatisfy { a, b in
            let m = (a + b) * 0.5
            if ends.contains(where: { (m - $0.at).length <= $0.reach }) { return true }
            return runs.contains { run in
                zip(run, run.dropFirst()).contains { Self.distance(from: m, toSegment: $0, $1) <= near }
            }
        }
    }

    /// Forgets softenings of edges that no longer exist.
    mutating func pruneSoftenings() {
        guard let map = softenings else { return }
        let kept = map.filter { edges[$0.key] != nil }
        softenings = kept.isEmpty ? nil : kept
    }

    /// How `edge` is softened, or nil when it is sharp.
    public func softening(of edge: Int) -> ModelerSoftening? { softenings?[edge] }

    // MARK: Geometry of one softened edge

    struct SoftEdge {
        var id: Int
        var start: Int
        var end: Int
        var a: Vec3
        var b: Vec3
        /// Unit, from start to end.
        var d: Vec3
        /// The face walking the edge forward (left) and backward (right).
        var left: Int
        var right: Int
        var nL: Vec3
        var nR: Vec3
        /// Unit, across each face away from the edge, at right angles to it.
        var wL: Vec3
        var wR: Vec3
        /// The angle between the two faces measured across the round's side.
        var theta: Double
        /// How far back from the edge the round meets each face.
        var setback: Double
        var radius: Double
        var weight: Double
        var segments: Int
        var shape: ModelerSoftening.Shape
        /// The radius along it as a part of `radius`; nil is one radius.
        var along: [ModelerRadius]? = nil
        var matchesBend = false
        /// Its pieces were asked for, rather than cut as finely as needed.
        var isFaceted = false

        /// How far back it meets each face `t` along it.
        func setback(_ t: Double) -> Double { along.map { setback * ModelerRadius.read($0, at: t) } ?? setback }
        /// How far back it is at one of its two ends.
        func setback(at v: Int) -> Double { setback(v == start ? 0 : 1) }

        /// The section's point at `u` (0 on the left face, 1 on the right)
        /// with the edge's corner at `m`.
        func point(_ u: Double, at m: Vec3, back given: Double? = nil) -> Vec3 {
            let back = given ?? setback
            let p0 = m + wL * back, p2 = m + wR * back
            if matchesBend {
                // Flat to the second order where it leaves each face.
                var w = [p0, p0 + (m - p0) * 0.36, p0 + (m - p0) * 0.76, p2 + (m - p2) * 0.76, p2 + (m - p2) * 0.36, p2]
                for r in stride(from: 5, to: 0, by: -1) { for k in 0..<r { w[k] = w[k] * (1 - u) + w[k + 1] * u } }
                return w[0]
            }
            let a = (1 - u) * (1 - u), b = 2 * u * (1 - u) * weight, c = u * u
            return (p0 * a + m * b + p2 * c) / (a + b + c)
        }

        /// A place on it, `u` across and `t` along, and the way it faces there.
        func place(_ u: Double, along t: Double) -> (p: Vec3, n: Vec3) { place(u, row(t)) }

        /// What every place at `t` along it shares.
        struct Row { var t: Double, back: Double, before: Double, after: Double, run: Double }
        func row(_ t: Double) -> Row {
            let (x, y) = (max(0, t - 1e-4), min(1, t + 1e-4))
            return Row(t: t, back: setback(t), before: setback(x), after: setback(y), run: (b - a).length * (y - x))
        }

        func place(_ u: Double, _ row: Row) -> (p: Vec3, n: Vec3) {
            let back = row.back, p = point(u, at: a + (b - a) * row.t, back: back)
            if u <= 0 { return (p, nL) }
            if u >= 1 { return (p, nR) }
            let h = 1e-4
            let way = point(u + h, at: .zero, back: back) - point(u - h, at: .zero, back: back)
            let on = d * row.run + point(u, at: .zero, back: row.after) - point(u, at: .zero, back: row.before)
            let n = way.cross(on).normalized
            return (p, n.dot(nL.mixed(with: nR, by: u)) < 0 ? n * -1 : n)
        }

        /// The section's sample parameters, 0 to 1.
        var params: [Double] { (0...segments).map { Double($0) / Double(segments) } }

        /// The surface's facing at `u`: the left face's at 0, the right's at 1.
        func normal(_ u: Double) -> Vec3 {
            if u <= 0 { return nL }
            if u >= 1 { return nR }
            let h = 1e-4
            let t = point(min(1, u + h), at: .zero) - point(max(0, u - h), at: .zero)
            var n = t.cross(d).normalized
            if n.dot(nL.mixed(with: nR, by: u)) < 0 { n = -n }
            return n
        }
    }

    /// One softened edge's geometry, nil when it is not between two flat
    /// faces at an angle.
    func softGeometry(_ id: Int, _ s: ModelerSoftening, uses: [(face: Int, loop: Int, index: Int, forward: Bool)]? = nil) -> SoftEdge? {
        guard let e = edges[id], case .line = e.curve else { return nil }
        let us = uses ?? edgeUses()[id] ?? []
        guard us.count == 2, us[0].face != us[1].face,
              let lu = us.first(where: { $0.forward }), let ru = us.first(where: { !$0.forward }),
              case .plane(let pl)? = faces[lu.face]?.surface, case .plane(let pr)? = faces[ru.face]?.surface
        else { return nil }
        let a = position(e.start), b = position(e.end)
        let len = (b - a).length
        guard len > Self.tolerance else { return nil }
        let d = (b - a) / len
        // Interior lies left of the way a face walks its loop.
        let wL = pl.normal.cross(d).normalized
        let wR = pr.normal.cross(-d).normalized
        let cosT = max(-1, min(1, wL.dot(wR)))
        let theta = acos(cosT)
        guard theta > 0.5 * .pi / 180, theta < .pi - 0.5 * .pi / 180 else { return nil }
        let half = theta / 2
        let setback: Double
        let radius: Double
        switch s.shape {
        case .round:
            radius = s.size
            setback = s.size / tan(half)
        case .bevel:
            setback = s.size
            radius = s.size * tan(half)
        }
        let p = min(max(s.profile, 0.0), 0.95)
        let weight = sin(half) * tan(p * .pi / 2)
        let n: Int
        switch s.shape {
        case .bevel: n = max(1, s.segments ?? 1)
        case .round: n = max(2, s.segments ?? ModelerDetail.standard.segments(radius: max(radius, 1e-6), sweep: .pi - theta))
        }
        return SoftEdge(id: id, start: e.start, end: e.end, a: a, b: b, d: d, left: lu.face, right: ru.face,
                        nL: pl.normal, nR: pr.normal, wL: wL, wR: wR, theta: theta, setback: setback,
                        radius: radius, weight: weight, segments: n, shape: s.shape, along: s.along,
                        matchesBend: s.shape == .round && s.matchesBend == true, isFaceted: s.segments != nil)
    }
}

// MARK: - The softened body as triangles

/// What a piece of a softened body is, as a person sees it: a line drawn on
/// it, the round's own strip, or the patch where rounds meet at a corner.
/// A round's lines and strip all stand for its edge, so picking any of them
/// keeps the round editable as one thing.
public enum ModelerSoftPart: Hashable, Sendable {
    /// A sharp edge as drawn: cut back where it meets a round.
    case edge(Int)
    /// Where the round along `edge` meets `face`.
    case side(edge: Int, face: Int)
    /// The curve the round along `edge` ends on at corner `vertex`.
    case end(edge: Int, vertex: Int)
    /// The curve the round along `edge` leaves on a face as it runs on round
    /// the corner `vertex` into the next.
    case rim(edge: Int, vertex: Int)
    /// The round (or bevel) strip along `edge`.
    case round(edge: Int)
    /// The patch where softened edges meet at corner `vertex`.
    case corner(vertex: Int)

    /// The edge it stands for; nil for a corner patch, which stands for
    /// every softened edge meeting there.
    public var edge: Int? {
        switch self {
        case .edge(let e), .side(let e, _), .end(let e, _), .rim(let e, _), .round(let e): e
        case .corner: nil
        }
    }

    /// One of a round's lines, rather than a surface or a sharp edge.
    public var isRoundLine: Bool {
        switch self {
        case .side, .end: true
        default: false
        }
    }
}

/// A line a softened body is drawn with, and what it is.
public struct ModelerSoftLine: Hashable, Sendable {
    public var part: ModelerSoftPart
    public var points: [Vec3]
    /// Its middle: on a round's end curve, on the true curve.
    public var middle: Vec3

    public init(_ part: ModelerSoftPart, _ points: [Vec3], middle: Vec3? = nil) {
        self.part = part
        self.points = points
        self.middle = middle ?? ModelerSoftLine.halfway(points)
    }

    /// Its ends: the first and last points.
    public var ends: (Vec3, Vec3)? {
        guard let a = points.first, let b = points.last else { return nil }
        return (a, b)
    }

    public var length: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
    }

    /// Straight: two points.
    public var isStraight: Bool { points.count == 2 }

    /// Halfway along a run of points.
    static func halfway(_ points: [Vec3]) -> Vec3 {
        guard let first = points.first else { return .zero }
        let total = zip(points, points.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
        var left = total / 2
        for (a, b) in zip(points, points.dropFirst()) {
            let l = (b - a).length
            if l >= left, l > 0 { return a + (b - a) * (left / l) }
            left -= l
        }
        return points.last ?? first
    }
}

/// A softened body cut into triangles: trimmed faces, the rounds, the
/// corners, and the lines to draw.
public struct ModelerSoftened: Sendable {
    /// What a triangle belongs to.
    public enum Owner: Hashable, Sendable {
        case face(Int)
        /// The round or bevel along an edge; `face` is one face beside it.
        case round(edge: Int, face: Int)
        /// A corner where softened edges meet; `face` is one face there.
        case corner(vertex: Int, face: Int)

        public var face: Int {
            switch self {
            case .face(let f), .round(_, let f), .corner(_, let f): f
            }
        }
    }

    public struct Triangle: Sendable {
        public var owner: Owner
        public var p: (Vec3, Vec3, Vec3)
        public var n: (Vec3, Vec3, Vec3)
    }

    public var triangles: [Triangle] = []
    /// Edges, cut back where they were softened, the lines a round meets
    /// its faces along and the curves it ends on, each saying what it is.
    public var pieces: [ModelerSoftLine] = []
    /// The pieces as runs of points to draw.
    public var lines: [[Vec3]] { pieces.map(\.points) }
    /// Each flat face's outline as drawn, cut back where it meets a round:
    /// outer loop first, then its holes.
    public var faceOutlines: [Int: [[Vec3]]] = [:]
    /// Where each face's corners went, by "face.loop.index": the point its
    /// outline turns at, or the run of points a round ending on the face
    /// leaves there, and which of those runs are drawn from a true curve; and
    /// the points between the ends of an edge whose radius changes. What
    /// `ModelerBody.seenSides` reads the face's outline from.
    var cornerPoints: [String: Vec3] = [:]
    var cornerTakes: [String: [Vec3]] = [:]
    var curvedCorners: Set<String> = []
    var between: [Int: (left: [Vec3], right: [Vec3])] = [:]
    /// The rounds each corner patch belongs to, where that is not every round
    /// meeting there: the ones that run on round it.
    var turns: [Int: Set<Int>] = [:]
    /// Softened edges that were left sharp this time (a corner they meet at
    /// cannot be built yet).
    public var dropped: Set<Int> = []
    /// Whether every softened strip ran forward and every face kept its
    /// shape (nothing crossed or turned inside out).
    public var isSound = true

    /// Edges used once only, after the mesh is welded: 0 for a closed solid.
    public var openEdges: Int { ModelerSoftMesh.openEdges(triangles.map(\.p)) }
}

/// Welding and the T-junction fix for a softened body.
enum ModelerSoftMesh {
    struct Key: Hashable { var x: Int64, y: Int64, z: Int64 }

    static func key(_ p: Vec3, _ q: Double = 1e-7) -> Key {
        Key(x: Int64((p.x / q).rounded()), y: Int64((p.y / q).rounded()), z: Int64((p.z / q).rounded()))
    }

    /// The triangle sides no other triangle meets, as drawn.
    static func gaps(_ tris: [(Vec3, Vec3, Vec3)]) -> [(Vec3, Vec3)] {
        struct Side: Hashable { var a: Key, b: Key }
        var sides: [Side: (Vec3, Vec3)] = [:]
        for t in tris {
            for (p, q) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
                let a = key(p), b = key(q)
                if a == b { continue }
                if sides.removeValue(forKey: Side(a: b, b: a)) == nil { sides[Side(a: a, b: b)] = (p, q) }
            }
        }
        return Array(sides.values)
    }

    static func openEdges(_ tris: [(Vec3, Vec3, Vec3)]) -> Int {
        var count: [Key: [Key: Int]] = [:]
        for t in tris {
            let k = [key(t.0), key(t.1), key(t.2)]
            for i in 0..<3 {
                let a = k[i], b = k[(i + 1) % 3]
                if a == b { continue }
                count[a, default: [:]][b, default: 0] += 1
            }
        }
        var open = 0
        for (a, outs) in count {
            for (b, n) in outs {
                let back = count[b]?[a] ?? 0
                if n != back { open += abs(n - back) }
            }
        }
        return open / 2 + open % 2
    }

    /// A directed triangle side by its two welded ends.
    struct Side: Hashable {
        var a: Key, b: Key
        func hash(into h: inout Hasher) {
            // One combine: the ends' coordinates folded together, far cheaper
            // than six separate combines when a rebuild runs every frame.
            var v = a.x &* 73_856_093
            v ^= a.y &* 19_349_663
            v ^= a.z &* 83_492_791
            v ^= b.x &* 2_654_435_761
            v ^= b.y &* 40_503
            v ^= b.z &* 6_291_469
            h.combine(v)
        }
    }

    /// Splits triangle sides that pass through a corner of a neighbouring
    /// triangle, so every side is shared exactly. A sound mesh costs one pass
    /// over its sides into a flat set (a size dragged rebuilds it every frame).
    static func fixTJunctions(_ tris: inout [ModelerSoftened.Triangle], tolerance: Double) {
        for _ in 0..<4 {
            var keys: [(Key, Key, Key)] = []
            keys.reserveCapacity(tris.count)
            var sides = Set<Side>(minimumCapacity: tris.count * 3)
            for t in tris {
                let k = (key(t.p.0), key(t.p.1), key(t.p.2))
                keys.append(k)
                if k.0 != k.1 { sides.insert(Side(a: k.0, b: k.1)) }
                if k.1 != k.2 { sides.insert(Side(a: k.1, b: k.2)) }
                if k.2 != k.0 { sides.insert(Side(a: k.2, b: k.0)) }
            }
            // Corners of sides without a partner.
            var lonely: [Key: Vec3] = [:]
            for (index, t) in tris.enumerated() {
                let k = keys[index]
                let ends = [(k.0, k.1, t.p.0, t.p.1), (k.1, k.2, t.p.1, t.p.2), (k.2, k.0, t.p.2, t.p.0)]
                for (a, b, pa, pb) in ends where a != b && !sides.contains(Side(a: b, b: a)) {
                    lonely[a] = pa
                    lonely[b] = pb
                }
            }
            guard !lonely.isEmpty else { return }
            let candidates = Array(lonely.values)
            var changed = false
            var out: [ModelerSoftened.Triangle] = []
            out.reserveCapacity(tris.count)
            for (index, t) in tris.enumerated() {
                let pts = [t.p.0, t.p.1, t.p.2]
                let nms = [t.n.0, t.n.1, t.n.2]
                let ks = [keys[index].0, keys[index].1, keys[index].2]
                var split = false
                for i in 0..<3 {
                    let a = pts[i], b = pts[(i + 1) % 3]
                    guard !sides.contains(Side(a: ks[(i + 1) % 3], b: ks[i])) else { continue }
                    let ab = b - a
                    let len2 = ab.dot(ab)
                    guard len2 > tolerance * tolerance else { continue }
                    var inner: [(Double, Vec3)] = []
                    for c in candidates {
                        let u = (c - a).dot(ab) / len2
                        guard u > 1e-6, u < 1 - 1e-6 else { continue }
                        if (a + ab * u - c).length < tolerance { inner.append((u, c)) }
                    }
                    guard !inner.isEmpty else { continue }
                    inner.sort { $0.0 < $1.0 }
                    // Fan from the opposite corner over the split side.
                    let opp = pts[(i + 2) % 3], nOpp = nms[(i + 2) % 3]
                    let na = nms[i], nb = nms[(i + 1) % 3]
                    var chain: [(Vec3, Vec3)] = [(a, na)]
                    for (u, c) in inner { chain.append((c, na.mixed(with: nb, by: u).normalized)) }
                    chain.append((b, nb))
                    for j in 0..<(chain.count - 1) {
                        out.append(ModelerSoftened.Triangle(owner: t.owner, p: (chain[j].0, chain[j + 1].0, opp),
                                                            n: (chain[j].1, chain[j + 1].1, nOpp)))
                    }
                    split = true
                    changed = true
                    break
                }
                if !split { out.append(t) }
            }
            tris = out
            if !changed { return }
        }
    }
}

extension ModelerBody {

    /// One face's corner: where it meets a vertex, the edges in and out.
    struct SoftCorner {
        var face: Int
        var loop: Int
        var index: Int
        var vertex: Int
        var edgeIn: Int
        var edgeOut: Int
        var point: Vec3 = .zero
    }

    /// The body with its softened edges built, cut at `detail`.
    public func softened(detail: ModelerDetail) -> ModelerSoftened {
        var result = ModelerSoftened()
        guard let map = softenings, !map.isEmpty else { return result }
        let uses = edgeUses()
        let scale = max(1e-3, boundsSize())
        let tol = scale * 1e-9

        // The softened edges this time; any whose corner cannot be built is
        // dropped and the whole thing tried again without it.
        var soft: [Int: SoftEdge] = [:]
        for (id, s) in map {
            guard var g = softGeometry(id, s, uses: uses[id]) else { continue }
            if s.shape == .round, s.segments == nil {
                g.segments = max(2, detail.segments(radius: max(g.radius, 1e-6), sweep: .pi - g.theta))
            }
            soft[id] = g
        }
        Self.matchTurns(&soft)
        // Corners of every face, by vertex.
        var cornersAt: [Int: [SoftCorner]] = [:]
        for (fid, f) in faces {
            for (li, loop) in f.loops.enumerated() {
                for (ci, c) in loop.enumerated() {
                    let prev = loop[(ci + loop.count - 1) % loop.count]
                    let v = start(of: c)
                    cornersAt[v, default: []].append(SoftCorner(face: fid, loop: li, index: ci, vertex: v,
                                                                edgeIn: prev.edge, edgeOut: c.edge))
                }
            }
        }

        // With nothing left to soften this still builds the plain faces: a
        // body whose rounds all failed is drawn sharp, never as nothing.
        var built: SoftBuild?
        for _ in 0..<9 {
            let b = buildSoft(soft, cornersAt: cornersAt, uses: uses, detail: detail, tol: tol)
            if b.dropped.isEmpty { built = b; break }
            for id in b.dropped { soft[id] = nil }
            result.dropped.formUnion(b.dropped)
        }
        guard let built else {
            result.isSound = false
            return result
        }
        result.isSound = built.sound
        var tris = built.triangles
        ModelerSoftMesh.fixTJunctions(&tris, tolerance: scale * 1e-7)
        result.triangles = tris
        result.pieces = built.pieces
        result.faceOutlines = built.faceOutlines
        result.cornerPoints = built.cornerPoints
        result.cornerTakes = built.cornerTakes
        result.curvedCorners = built.curvedCorners
        result.between = built.between
        result.turns = built.turns
        return result
    }

    func boundsSize() -> Double {
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        for v in vertices.values {
            lo = Vec3(min(lo.x, v.position.x), min(lo.y, v.position.y), min(lo.z, v.position.z))
            hi = Vec3(max(hi.x, v.position.x), max(hi.y, v.position.y), max(hi.z, v.position.z))
        }
        return vertices.isEmpty ? 1 : (hi - lo).length
    }

    struct SoftBuild {
        var triangles: [ModelerSoftened.Triangle] = []
        var pieces: [ModelerSoftLine] = []
        var faceOutlines: [Int: [[Vec3]]] = [:]
        var cornerPoints: [String: Vec3] = [:]
        var cornerTakes: [String: [Vec3]] = [:]
        var curvedCorners: Set<String> = []
        var between: [Int: (left: [Vec3], right: [Vec3])] = [:]
        var turns: [Int: Set<Int>] = [:]
        var dropped: Set<Int> = []
        var sound = true
    }

    /// The way along `edge` away from `v`.
    func away(_ edge: Int, from v: Int) -> Vec3 {
        guard let e = edges[edge] else { return .zero }
        let samples = samples(of: edge, detail: .coarse)
        guard samples.count >= 2 else { return .zero }
        return e.start == v ? (samples[1] - samples[0]).normalized : (samples[samples.count - 2] - samples[samples.count - 1]).normalized
    }

    func buildSoft(_ soft: [Int: SoftEdge], cornersAt: [Int: [SoftCorner]],
                   uses: [Int: [(face: Int, loop: Int, index: Int, forward: Bool)]],
                   detail: ModelerDetail, tol: Double) -> SoftBuild {
        var out = SoftBuild()
        let affected = Set(soft.values.flatMap { [$0.start, $0.end] })

        // 1. Every corner point, and each vertex's fan in order.
        struct Fan { var corners: [SoftCorner]; var closed: Bool }
        var fans: [Int: Fan] = [:]
        var cornerPoint: [String: Vec3] = [:]
        func ckey(_ c: SoftCorner) -> String { "\(c.face).\(c.loop).\(c.index)" }
        for v in affected {
            let p = position(v)
            guard var list = cornersAt[v], !list.isEmpty else { continue }
            for i in list.indices {
                let c = list[i]
                guard case .plane(let pl)? = faces[c.face]?.surface else { out.dropped.formUnion(softAt(v, soft)); continue }
                let tIn = soft[c.edgeIn]?.setback(at: v) ?? 0, tOut = soft[c.edgeOut]?.setback(at: v) ?? 0
                // An arc meeting a softened edge is not followed yet.
                if case .arc? = edges[c.edgeIn]?.curve { out.dropped.formUnion(softAt(v, soft)) }
                if case .arc? = edges[c.edgeOut]?.curve { out.dropped.formUnion(softAt(v, soft)) }
                let dOut = away(c.edgeOut, from: v), dIn = away(c.edgeIn, from: v)
                let n = pl.normal
                let wOut = n.cross(dOut), wIn = -n.cross(dIn)
                let den1 = dIn.dot(wOut), den2 = dOut.dot(wIn)
                var q = p
                if abs(den1) < 1e-9 || abs(den2) < 1e-9 {
                    // In line: a corner on a straight run of edges.
                    if abs(tIn - tOut) > tol * 10 { out.dropped.formUnion(softAt(v, soft)) }
                    q = p + wOut * max(tIn, tOut)
                } else {
                    q = p + dOut * (tIn / den2) + dIn * (tOut / den1)
                }
                list[i].point = q
                cornerPoint[ckey(list[i])] = q
            }
            // Order the fan: across a corner's way out to the next face's
            // way in.
            var ordered: [SoftCorner] = []
            var remaining = list
            // Start at a corner whose way in has no other face (an open
            // fan), else anywhere.
            let startIndex = remaining.firstIndex { c in (uses[c.edgeIn]?.count ?? 0) < 2 } ?? 0
            var current = remaining.remove(at: startIndex)
            ordered.append(current)
            var closed = false
            while true {
                guard let nextIndex = remaining.firstIndex(where: { $0.edgeIn == current.edgeOut && $0.face != current.face })
                        ?? remaining.firstIndex(where: { $0.edgeIn == current.edgeOut }) else {
                    closed = ordered.count > 1 && (ordered.first?.edgeIn == current.edgeOut)
                    break
                }
                current = remaining.remove(at: nextIndex)
                ordered.append(current)
            }
            if !remaining.isEmpty {
                // A vertex the faces meet at more than once: not followed yet.
                out.dropped.formUnion(softAt(v, soft))
            }
            fans[v] = Fan(corners: ordered, closed: closed)
        }
        if !out.dropped.isEmpty { return out }

        // 2. Each softened edge's two ends: the curve from the left face's
        // corner to the right face's.
        var ends: [Int: [Int: [Vec3]]] = [:]   // edge -> vertex -> points (u 0...1)
        var endMiddles: [Int: [Int: Vec3]] = [:]   // edge -> vertex -> the curve's middle (u 0.5)
        for g in soft.values {
            for v in [g.start, g.end] {
                guard let fan = fans[v],
                      let cl = fan.corners.first(where: { $0.face == g.left && ($0.edgeIn == g.id || $0.edgeOut == g.id) }),
                      let cr = fan.corners.first(where: { $0.face == g.right && ($0.edgeIn == g.id || $0.edgeOut == g.id) })
                else { out.dropped.insert(g.id); continue }
                let pv = position(v)
                let dv = v == g.start ? g.d : -g.d
                let cL = cl.point, cR = cr.point
                let sL = (cL - pv).dot(dv), sR = (cR - pv).dot(dv)
                var planeN: Vec3
                var planeP: Vec3
                if abs(sL - sR) < tol * 100 {
                    planeN = dv
                    planeP = pv + dv * ((sL + sR) / 2)
                } else {
                    planeN = (cL - pv).cross(cR - pv)
                    planeP = pv
                    if planeN.length < tol || abs(planeN.normalized.dot(dv)) < 1e-3 {
                        planeN = dv
                        planeP = pv + dv * ((sL + sR) / 2)
                    }
                    planeN = planeN.normalized
                }
                func onEnd(_ u: Double) -> Vec3 {
                    let q = g.point(u, at: pv, back: g.setback(at: v))
                    let s = planeN.dot(planeP - q) / planeN.dot(dv)
                    return q + dv * s
                }
                ends[g.id, default: [:]][v] = g.params.map(onEnd)
                // A bevel's end is straight cuts: its middle is on the cuts,
                // not on the curve they are chords of (a midpoint snap off a
                // drawn bevel, found by the combination runs, 2026-12-17).
                let n = g.segments
                if g.shape == .bevel, n % 2 == 1 {
                    endMiddles[g.id, default: [:]][v] = (onEnd(Double(n / 2) / Double(n)) + onEnd(Double(n / 2 + 1) / Double(n))) * 0.5
                } else {
                    endMiddles[g.id, default: [:]][v] = onEnd(0.5)
                }
            }
        }
        if !out.dropped.isEmpty { return out }

        // Corners the rounds run round, each with its curves in place of the
        // straight cuts above.
        var turns: [Int: SoftTurn] = [:]
        var turnRims: [String: [Vec3]] = [:]
        for (v, fan) in fans where fan.closed && fan.corners.count == 3 {
            let meeting = fan.corners.compactMap { soft[$0.edgeOut] }.sorted { $0.id < $1.id }
            guard meeting.count == 3, let turn = softTurn(meeting, at: v, tolerance: tol * 100),
                  let x = soft[turn.over], let first = turn.rows.first, let last = turn.rows.last,
                  let flat = fan.corners.first(where: { $0.face == turn.face }) else { continue }
            turns[v] = turn
            for (id, run, middle) in [(turn.left, first, turn.middles.left), (turn.right, last, turn.middles.right)] {
                ends[id]?[v] = soft[id]?.left == turn.face ? run : run.reversed()
                endMiddles[id]?[v] = middle
            }
            ends[x.id]?[v] = turn.rows.compactMap(\.last)
            endMiddles[x.id]?[v] = turn.middles.over
            for c in fan.corners where c.face != turn.face { cornerPoint[ckey(c)] = (c.face == x.left ? first : last).last }
            let rim = turn.rows.compactMap(\.first)
            if turn.rim(tol * 100) != nil {
                turnRims[ckey(flat)] = flat.edgeIn == turn.left ? rim : rim.reversed()
                if x.shape == .round, !x.isFaceted { out.curvedCorners.insert(ckey(flat)) }
                out.pieces.append(ModelerSoftLine(.rim(edge: min(turn.left, turn.right), vertex: v), rim, middle: turn.middles.face))
            } else if let p = rim.first {
                cornerPoint[ckey(flat)] = p
            }
            out.turns[v] = turn.edges
        }

        // Corners where the third edge is sharp: each round cut off where the
        // other has taken the corner, the bigger ending on the flat face.
        var runOuts: [Int: SoftRunOut] = [:]
        var cuts: [Int: [Int: [Double]]] = [:]   // edge -> vertex -> where across its end's points are
        for (v, fan) in fans where fan.closed && fan.corners.count == 3 {
            let meeting = fan.corners.compactMap { soft[$0.edgeOut] }.sorted { $0.id < $1.id }
            guard meeting.count == 2,
                  let run = softRunOut(meeting[0], meeting[1], at: v, corners: Dictionary(fan.corners.map { ($0.face, $0.point) }) { a, _ in a },
                                       tolerance: tol * 100),
                  let flat = fan.corners.first(where: { $0.face == run.face }) else { continue }
            runOuts[v] = run
            for (id, end) in [(run.short, run.shortEnd), (run.long, run.longEnd)] {
                ends[id]?[v] = end.points
                cuts[id, default: [:]][v] = end.across
            }
            // The flat face turns where the short one stops, and its sharp
            // edge starts where the long one meets it.
            cornerPoint[ckey(flat)] = run.tip
            if let i = fan.corners.firstIndex(where: { $0.face == run.face }) { fans[v]?.corners[i].point = run.tip }
            // Gone as deep as each other, both stop at the sharp edge.
            guard !run.rim.isEmpty else { continue }
            turnRims[ckey(flat)] = flat.edgeIn == run.short ? run.rim : run.rim.reversed()
            if run.isCurved { out.curvedCorners.insert(ckey(flat)) }
        }

        // 3. The strips.
        // Where one whose radius changes meets its left and right face,
        // between its ends.
        var between: [Int: (left: [Vec3], right: [Vec3])] = [:]
        for g in soft.values.sorted(by: { $0.id < $1.id }) {
            guard let e0 = ends[g.id]?[g.start], let e1 = ends[g.id]?[g.end] else { continue }
            let us = g.params
            let c0 = cuts[g.id]?[g.start] ?? us, c1 = cuts[g.id]?[g.end] ?? us
            if !Self.runsForward(g, (e0, c0), (e1, c1), tol * 100) { out.sound = false }
            if cuts[g.id] != nil, g.along == nil {
                Self.fillStrip(&out.triangles, .round(edge: g.id, face: g.left), (e0, c0), (e1, c1)) { second, k, a, b in
                    guard g.shape == .bevel else { return g.normal(second ? c1[k] : c0[k]) }
                    let n = Double(g.segments)
                    return g.normal(((((a + b) / 2) * n).rounded(.down) + 0.5) / n)
                }
                out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.left), [e0[0], e1[0]]))
                out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.right), [e0[e0.count - 1], e1[e1.count - 1]]))
                continue
            }
            if let places = stations(g, from: e0, to: e1, detail), g.shape == .round {
                // The radius changes along it: a section at each place.
                let l = (g.b - g.a).length
                var rows: [[(Vec3, Vec3)]] = []
                func end(_ e: [Vec3], _ across: [Double]) -> [(Vec3, Vec3)] {
                    e.indices.map { (e[$0], g.place(across[$0], along: min(max((e[$0] - g.a).dot(g.d) / l, 0), 1)).n) }
                }
                rows = [end(e0, c0)] + places.map { t in let row = g.row(t); return us.map { g.place($0, row) } } + [end(e1, c1)]
                let across = [c0] + places.map { _ in us } + [c1]
                let owner = ModelerSoftened.Owner.round(edge: g.id, face: g.left)
                for r in rows.indices.dropLast() {
                    let (x, y) = (rows[r], rows[r + 1])
                    guard across[r] == us, across[r + 1] == us else {
                        Self.fillStrip(&out.triangles, owner, (x.map(\.0), across[r]), (y.map(\.0), across[r + 1])) { second, k, _, _ in second ? y[k].1 : x[k].1 }
                        continue
                    }
                    for k in 0..<(us.count - 1) {
                        Self.addOriented(&out.triangles, owner, x[k], y[k], y[k + 1])
                        Self.addOriented(&out.triangles, owner, x[k], y[k + 1], x[k + 1])
                    }
                }
                between[g.id] = (rows.dropFirst().dropLast().map { $0[0].0 }, rows.dropFirst().dropLast().map { $0[us.count - 1].0 })
                out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.left), rows.map { $0[0].0 }))
                out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.right), rows.map { $0[$0.count - 1].0 }))
                continue
            }
            for k in 0..<(us.count - 1) {
                let a0 = e0[k], a1 = e0[k + 1], b0 = e1[k], b1 = e1[k + 1]
                let n0: Vec3, n1: Vec3
                if g.shape == .bevel {
                    let flat = g.normal((us[k] + us[k + 1]) / 2)
                    var nf = (a1 - a0).cross(b0 - a0)
                    if nf.length < 1e-15 { nf = (b1 - b0).cross(b0 - a0) }
                    nf = nf.normalized
                    if nf.dot(flat) < 0 { nf = -nf }
                    n0 = nf; n1 = nf
                } else {
                    n0 = g.normal(us[k]); n1 = g.normal(us[k + 1])
                }
                let owner = ModelerSoftened.Owner.round(edge: g.id, face: g.left)
                Self.addOriented(&out.triangles, owner, (a0, n0), (b0, n0), (b1, n1))
                Self.addOriented(&out.triangles, owner, (a0, n0), (b1, n1), (a1, n1))
            }
            out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.left), [e0[0], e1[0]]))
            out.pieces.append(ModelerSoftLine(.side(edge: g.id, face: g.right), [e0[us.count - 1], e1[us.count - 1]]))
        }

        // 4. Corners: the curve round each fan; a face whose own corner
        // stayed put takes what is left when it is flat on that face.
        var cornerTake = turnRims
        for (v, fan) in fans {
            if let turn = turns[v] {
                Self.fillTurn(&out.triangles, turn, vertex: v)
                continue
            }
            if runOuts[v] != nil { continue }
            let cs = fan.corners
            let pv = position(v)
            guard fan.closed else {
                // An open fan (a sheet's edge): nothing to fill; the end
                // curves are its edge.
                for g in soft.values where g.start == v || g.end == v {
                    if let e = ends[g.id]?[v] { out.pieces.append(ModelerSoftLine(.end(edge: g.id, vertex: v), e, middle: endMiddles[g.id]?[v])) }
                }
                continue
            }
            // The loop round the corner: each corner point, then what runs
            // across the edge to the next.
            var loop: [(Vec3, Vec3)] = []      // point, facing
            var pieceStart: [Int] = []         // index in loop of each corner point
            for i in cs.indices {
                let c = cs[i], next = cs[(i + 1) % cs.count]
                let n = faces[c.face].map { $0.surface.normal(at: c.point) } ?? .zero
                pieceStart.append(loop.count)
                loop.append((c.point, n))
                if let g = soft[c.edgeOut], let e = ends[g.id]?[v] {
                    let pts = c.face == g.left ? e : Array(e.reversed())
                    let us = c.face == g.left ? g.params : g.params.reversed()
                    for k in 1..<(pts.count - 1) { loop.append((pts[k], g.normal(us[k]))) }
                    _ = next
                }
            }
            let stayed = cs.indices.filter { (cs[$0].point - pv).length < tol * 100 }
            let points = loop.map(\.0)
            let area = Self.loopArea(points)
            if stayed.count == 1 {
                let j = stayed[0]
                let c = cs[j]
                guard case .plane(let pl)? = faces[c.face]?.surface,
                      points.allSatisfy({ abs(pl.distance(to: $0)) < max(tol * 1e4, 1e-7) }) else {
                    out.dropped.formUnion(softAt(v, soft))
                    continue
                }
                // The face takes the loop the other way round, from the
                // corner before it to the corner after it.
                let prevStart = pieceStart[(j + cs.count - 1) % cs.count]
                let nextStart = pieceStart[(j + 1) % cs.count]
                var take: [Vec3] = []
                var i = prevStart
                // Walk backwards from the previous corner to the next one.
                take.append(points[i])
                while i != nextStart {
                    i = (i + points.count - 1) % points.count
                    take.append(points[i])
                }
                cornerTake[ckey(c)] = take
                if softAt(v, soft).allSatisfy({ soft[$0]?.shape == .round && softenings?[$0]?.segments == nil }) {
                    out.curvedCorners.insert(ckey(c))
                }
                continue
            }
            if stayed.count > 1 {
                out.dropped.formUnion(softAt(v, soft))
                continue
            }
            if area < tol * tol * 1e6 || area < 1e-14 { continue }
            let atV = soft.values.filter { $0.start == v || $0.end == v }
            Self.fillCorner(&out.triangles, loop, vertex: v, face: cs[0].face, edges: atV, at: pv, ends: ends)
            if points.count >= 3 {
                // Lines round a corner patch are the strips' and faces' own.
            }
        }
        if !out.dropped.isEmpty { return out }

        // 5. The faces, cut back.
        out.cornerPoints = cornerPoint
        out.cornerTakes = cornerTake
        out.between = between
        for (fid, f) in faces.sorted(by: { $0.key < $1.key }) {
            guard case .plane(let pl) = f.surface else {
                for (a, b, c) in faceTriangles(fid, f, detail: detail) {
                    let ns = [a, b, c].map { f.surface.normal(at: $0) }
                    out.triangles.append(.init(owner: .face(fid), p: (a, b, c), n: (ns[0], ns[1], ns[2])))
                }
                continue
            }
            var loops3D: [[Vec3]] = []
            for (li, loop) in f.loops.enumerated() {
                var pts: [Vec3] = []
                for (ci, c) in loop.enumerated() {
                    let v = start(of: c)
                    let key = "\(fid).\(li).\(ci)"
                    if let take = cornerTake[key] {
                        pts += take
                    } else if let q = cornerPoint[key] {
                        // Corners of neighbours on the same straight edge,
                        // further along, so the sides line up.
                        pts.append(q)
                    } else {
                        pts.append(position(v))
                    }
                    let s = samples(of: c, detail: detail)
                    if s.count > 2 { pts += s.dropFirst().dropLast() }
                    if let b = between[c.edge] { pts += c.forward ? b.left : b.right.reversed() }
                }
                // Drop repeats.
                var clean: [Vec3] = []
                for p in pts where clean.last.map({ ($0 - p).length > tol * 10 }) ?? true { clean.append(p) }
                if clean.count > 1, let first = clean.first, let last = clean.last, (first - last).length <= tol * 10 { clean.removeLast() }
                loops3D.append(clean)
            }
            guard let outer = loops3D.first, outer.count >= 3 else { continue }
            out.faceOutlines[fid] = loops3D
            let flat = loops3D.map { $0.map(pl.local) }
            let before = ModelerTriangulate.signedArea(polygon(of: f.loops[0], detail: detail).map(pl.local))
            if ModelerTriangulate.crossesItself(flat[0]) || ModelerTriangulate.signedArea(flat[0]) * before <= 0 {
                out.sound = false
            }
            let all = loops3D.flatMap { $0 }
            for t in ModelerTriangulate.triangulate(outer: flat[0], holes: Array(flat.dropFirst())) {
                Self.addOriented(&out.triangles, .face(fid), (all[t.0], pl.normal), (all[t.1], pl.normal), (all[t.2], pl.normal))
            }
        }

        // 6. Sharp edges, cut back to where their faces now end.
        for (id, e) in edges.sorted(by: { $0.key < $1.key }) where soft[id] == nil {
            let fs = Set((uses[id] ?? []).map(\.face))
            if fs.count == 1, (uses[id]?.count ?? 0) > 1 { continue }
            var s = samples(of: id, detail: detail)
            guard s.count >= 2 else { continue }
            if case .line = e.curve {
                func trimmed(_ v: Int) -> Vec3 {
                    let pv = position(v)
                    guard let fan = fans[v] else { return pv }
                    let dir = away(id, from: v)
                    // Two rounds of different size cut its two faces back by
                    // different amounts. Up to the nearer cut it is still an
                    // edge: one face on this side, the corner's patch on that.
                    let cuts = fan.corners.filter { $0.edgeIn == id || $0.edgeOut == id }
                        .map { (at: $0.point, along: ($0.point - pv).dot(dir)) }.filter { abs($0.along) > tol }
                    if let nearest = cuts.filter({ $0.along > 0 }).min(by: { $0.along < $1.along }) { return nearest.at }
                    // Where a round runs into a step's wall, the wall reaches
                    // down past the corner to the round, its edge with it.
                    return cuts.max { $0.along < $1.along }?.at ?? pv
                }
                s = [trimmed(e.start), trimmed(e.end)]
                if (s[1] - s[0]).dot(position(e.end) - position(e.start)) <= tol { continue }
            }
            out.pieces.append(ModelerSoftLine(.edge(id), s))
        }
        // End curves where a round ends on a face.
        for g in soft.values.sorted(by: { $0.id < $1.id }) {
            for v in [g.start, g.end] {
                guard let fan = fans[v], fan.closed, let e = ends[g.id]?[v] else { continue }
                if let run = runOuts[v] {
                    let end = g.id == run.short ? run.shortEnd : run.longEnd
                    if end.curve.count > 1 { out.pieces.append(ModelerSoftLine(.end(edge: g.id, vertex: v), end.curve, middle: end.middle)) }
                    continue
                }
                out.pieces.append(ModelerSoftLine(.end(edge: g.id, vertex: v), e, middle: endMiddles[g.id]?[v]))
            }
        }
        return out
    }

    /// Where a round whose radius changes is cut across, between its ends;
    /// nil for one radius.
    private func stations(_ g: SoftEdge, from e0: [Vec3], to e1: [Vec3], _ detail: ModelerDetail) -> [Double]? {
        guard let along = g.along else { return nil }
        let l = (g.b - g.a).length
        let lo = (e0.map { ($0 - g.a).dot(g.d) / l }.max() ?? 0) + 0.004, hi = (e1.map { ($0 - g.a).dot(g.d) / l }.min() ?? 1) - 0.004
        let n = detail.maxAngle > 0.1 ? 12 : 40
        var ts = along.map(\.at).filter { $0 > lo && $0 < hi }
        for k in 1..<n { let t = Double(k) / Double(n); if t > lo, t < hi, !ts.contains(where: { abs($0 - t) < 0.004 }) { ts.append(t) } }
        return ts.sorted()
    }

    /// The softened edges meeting at `v`.
    func softAt(_ v: Int, _ soft: [Int: SoftEdge]) -> Set<Int> {
        Set(soft.values.filter { $0.start == v || $0.end == v }.map(\.id))
    }

    static func loopArea(_ pts: [Vec3]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var s = Vec3.zero
        for i in pts.indices { s = s + pts[i].cross(pts[(i + 1) % pts.count]) }
        return s.length / 2
    }

    /// Adds a triangle wound so it faces the way its corners' facings say.
    static func addOriented(_ out: inout [ModelerSoftened.Triangle], _ owner: ModelerSoftened.Owner,
                            _ a: (Vec3, Vec3), _ b: (Vec3, Vec3), _ c: (Vec3, Vec3)) {
        let g = (b.0 - a.0).cross(c.0 - a.0)
        guard g.length > 1e-20 else { return }
        let want = a.1 + b.1 + c.1
        if g.dot(want) >= 0 {
            out.append(.init(owner: owner, p: (a.0, b.0, c.0), n: (a.1, b.1, c.1)))
        } else {
            out.append(.init(owner: owner, p: (a.0, c.0, b.0), n: (a.1, c.1, b.1)))
        }
    }

    /// Whether a patch rolled round `o` would stand out past the flat faces
    /// of an outside corner: its rounds differ too much to be one ball.
    static func swells(_ loop: [(Vec3, Vec3)], round o: Vec3, at pv: Vec3, edges: [SoftEdge]) -> Bool {
        guard edges.allSatisfy(\.isOutside) else { return false }
        let radii = loop.map { ($0.0 - o).length }
        guard let least = radii.min(), let most = radii.max(), let reach = loop.map({ ($0.0 - pv).length }).max(),
              most - least > 1e-9 * reach else { return false }
        let mean = radii.reduce(0, +) / Double(radii.count)
        let dirs = loop.map { ($0.0 - o).normalized }, middle = dirs.reduce(Vec3.zero, +).normalized
        let normals = edges.flatMap { [$0.nL, $0.nR] }
        return dirs.indices.contains { i in
            (1...8).contains { k in
                let t = Double(k) / 8, p = o + dirs[i].mixed(with: middle, by: t).normalized * (radii[i] * (1 - t) + mean * t)
                return normals.contains { (p - pv).dot($0) > 1e-6 * reach }
            }
        }
    }

    /// Fills the patch left where softened edges meet: flat when it lies
    /// in one plane, flat facets when every edge there is a bevel, and
    /// otherwise rolled round the balls' centres (a true piece of sphere
    /// when three rounds of one size meet). The whole patch is wound one
    /// way, the way its edge's facings look.
    static func fillCorner(_ out: inout [ModelerSoftened.Triangle], _ loop: [(Vec3, Vec3)], vertex: Int, face: Int,
                           edges atV: [SoftEdge], at pv: Vec3, ends: [Int: [Int: [Vec3]]]) {
        let owner = ModelerSoftened.Owner.corner(vertex: vertex, face: face)
        let pts = loop.map(\.0)
        let n = pts.count
        guard n >= 3 else { return }
        let centroid = pts.reduce(Vec3.zero, +) / Double(n)
        var loopNormal = Vec3.zero
        for i in pts.indices { loopNormal = loopNormal + (pts[i] - centroid).cross(pts[(i + 1) % n] - centroid) }
        var facing = loop.map(\.1).reduce(Vec3.zero, +)
        if facing.length < 1e-9 { facing = loopNormal }
        facing = facing.normalized
        // The faces round a corner are walked clockwise seen from outside
        // (each face's own loop runs anticlockwise, and the next face lies
        // across its way out), so the patch runs the other way: this holds
        // where the facings cannot say (a step between a round and a bevel
        // stands edge on to them).
        let forward = false
        if loopNormal.length > 1e-20 { facing = -loopNormal.normalized }
        func emit(_ a: (Vec3, Vec3), _ b: (Vec3, Vec3), _ c: (Vec3, Vec3)) {
            guard (b.0 - a.0).cross(c.0 - a.0).length > 1e-20 else { return }
            if forward {
                out.append(.init(owner: owner, p: (a.0, b.0, c.0), n: (a.1, b.1, c.1)))
            } else {
                out.append(.init(owner: owner, p: (a.0, c.0, b.0), n: (a.1, c.1, b.1)))
            }
        }
        // Flat: filled in its own plane.
        let size = pts.map { ($0 - centroid).length }.max() ?? 0
        if loopNormal.length > 1e-20 {
            let pn = loopNormal.normalized
            if pts.allSatisfy({ abs(($0 - centroid).dot(pn)) < max(size * 1e-6, 1e-9) }) {
                let plane = ModelerPlane(origin: centroid, normal: pn)
                let flatN = -pn
                // Two rounds whose ends cross on their way in: walked round
                // from one point, so every side still has its partner.
                if ModelerTriangulate.crossesItself(pts.map(plane.local)) {
                    for i in 1..<(n - 1) { emit((pts[0], flatN), (pts[i], flatN), (pts[i + 1], flatN)) }
                    return
                }
                for t in ModelerTriangulate.triangulate(outer: pts.map(plane.local)) {
                    let a = pts[t.0], b = pts[t.1], c = pts[t.2]
                    let g = (b - a).cross(c - a)
                    if g.dot(flatN) >= 0 {
                        out.append(.init(owner: owner, p: (a, b, c), n: (flatN, flatN, flatN)))
                    } else {
                        out.append(.init(owner: owner, p: (a, c, b), n: (flatN, flatN, flatN)))
                    }
                }
                return
            }
        }
        let allBevel = atV.allSatisfy { $0.shape == .bevel }
        if allBevel {
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % n]
                var fn = (b - a).cross(centroid - a).normalized
                if fn.dot(facing) < 0 { fn = -fn }
                emit((a, fn), (b, fn), (centroid, fn))
            }
            return
        }
        // The balls' centres at this end of each round.
        var centres: [Vec3] = []
        for g in atV where g.shape == .round {
            let m = g.start == vertex ? g.a : g.b
            let dv = g.start == vertex ? g.d : -g.d
            let bis = (g.wL + g.wR).normalized
            let centreAtM = m + bis * (g.radius / sin(g.theta / 2))
            if let e = ends[g.id]?[vertex], let first = e.first, let last = e.last {
                let s = ((first - m).dot(dv) + (last - m).dot(dv)) / 2
                centres.append(centreAtM + dv * s)
            } else {
                centres.append(centreAtM)
            }
        }
        let o = centres.reduce(Vec3.zero, +) / Double(max(1, centres.count))
        let facingSum = loop.reduce(0.0) { $0 + $1.1.dot($1.0 - o) }
        let sign: Double = facingSum >= 0 ? 1 : -1
        // Rolled round the centre only when every point of the edge looks
        // away from it (or every one toward it): otherwise the rounds bend
        // both ways (an inside corner meeting outside ones) and the patch
        // is blended straight across.
        let rolled = loop.allSatisfy { p, nm in
            let r = p - o
            return r.length > 1e-12 && nm.dot(r.normalized) * sign > 0.3
        } && !swells(loop, round: o, at: pv, edges: atV)
        let rings = max(2, min(12, n / 3))
        var grid: [[(Vec3, Vec3)]] = []
        let top: (Vec3, Vec3)
        if rolled {
            let radii = pts.map { ($0 - o).length }
            let meanR = radii.reduce(0, +) / Double(n)
            let dirs = pts.map { ($0 - o).normalized }
            var middle = dirs.reduce(Vec3.zero, +)
            if middle.length < 1e-9 { middle = centroid - o }
            middle = middle.normalized
            for k in 0..<rings {
                let t = Double(k) / Double(rings)
                grid.append(pts.indices.map { i in
                    if k == 0 { return loop[i] }
                    let dir = dirs[i].mixed(with: middle, by: t).normalized
                    return (o + dir * (radii[i] * (1 - t) + meanR * t), dir * sign)
                })
            }
            top = (o + middle * meanR, middle * sign)
        } else {
            for k in 0..<rings {
                let t = Double(k) / Double(rings)
                grid.append(pts.indices.map { i in
                    k == 0 ? loop[i] : (pts[i].mixed(with: centroid, by: t), loop[i].1.mixed(with: facing, by: t).normalized)
                })
            }
            top = (centroid, facing)
        }
        for k in 0..<rings {
            let ring = grid[k]
            if k == rings - 1 {
                for i in ring.indices { emit(ring[i], ring[(i + 1) % n], top) }
            } else {
                let next = grid[k + 1]
                for i in ring.indices {
                    let j = (i + 1) % n
                    emit(ring[i], ring[j], next[j])
                    emit(ring[i], next[j], next[i])
                }
            }
        }
    }
}

// MARK: - Picks as they are drawn

/// Picks as runs to draw: edges as their lines, faces as their outline,
/// points as places. On a softened body every run is a line the body is
/// drawn with: a round's line, its outline, an edge cut back to it, or a
/// face's outline cut back to it, never the sharp corner a round replaced.
public struct ModelerPickMarks: Sendable {
    public var edges: [[Vec3]] = []
    /// Closed: the first point is repeated at the end.
    public var outlines: [[Vec3]] = []
    public var points: [Vec3] = []

    public init(_ picks: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>] = [:], in body: ModelerBody,
                soft: ModelerSoftened?) {
        let pieces = soft?.pieces ?? []
        var drawn: Set<ModelerSoftPart> = []
        func draw(_ wanted: (ModelerSoftPart) -> Bool) -> Bool {
            var any = false
            for line in pieces where wanted(line.part) {
                any = true
                if drawn.insert(line.part).inserted { edges.append(line.points) }
            }
            return any
        }
        func roundOutline(_ edge: Int) -> Bool {
            draw { part in
                switch part {
                case .side(edge, _), .end(edge, _): true
                default: false
                }
            }
        }
        for pick in picks {
            switch pick {
            case .edge(let id):
                var found = false
                for piece in parts[pick] ?? [] {
                    switch piece {
                    case .side, .end, .rim: found = draw { $0 == piece } || found
                    case .round(let e): found = roundOutline(e) || found
                    case .corner(let v):
                        found = draw { part in
                            if case .end(_, v) = part { return true }
                            if case .rim(_, v) = part { return true }
                            return false
                        } || found
                    case .edge: break
                    }
                }
                // Picked some other way, or the piece it was picked by is
                // gone (the round made sharp): the edge as it is drawn now.
                if !found, !draw({ $0 == .edge(id) }), !roundOutline(id), pieces.isEmpty {
                    edges.append(body.points(ofEdge: id))
                }
            case .face(let id):
                if var o = soft?.faceOutlines[id]?.first ?? body.outline(of: id, detail: .standard), let first = o.first {
                    o.append(first)
                    outlines.append(o)
                }
            case .vertex(let id): if let v = body.vertices[id] { points.append(v.position) }
            case .roundPoint(let point): if let p = soft?.place(of: point, in: body) { points.append(p) }
            }
        }
        // Rounds that run on round a corner are one band, its curve on the
        // face lit with their sides.
        let whole = Set(picks.compactMap { pick -> Int? in
            guard case .edge(let id) = pick, parts[pick]?.contains(.round(edge: id)) ?? true else { return nil }
            return id
        })
        for (v, its) in soft?.turns ?? [:] where its.isSubset(of: whole) {
            _ = draw { if case .rim(_, v) = $0 { true } else { false } }
        }
    }
}
