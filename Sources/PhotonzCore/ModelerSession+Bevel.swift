import CoreGraphics
import Foundation

// MARK: - The Bevel tool (B)
//
// Softens edges by hand, the way the other tools size things: press on an
// edge (or on the round of one softened before) and drag, and the round
// follows the pointer; or click, move and click again; or type a size and
// press Return at any moment. What is picked first is what it softens: edges,
// or every edge of a picked face. Option switches Round and Bevel while it
// is in hand, a typed "3s" sets a bevel's steps, Esc puts it down, and a
// double click gives an edge the last size again. Every edge keeps its
// setting (`ModelerSoften.swift`), so pressing on a softened edge resizes it.

/// A bevel under way: the edges, where it was grabbed, the way into the
/// round the pointer drags along, and the softening as it stands.
public struct ModelerBevelDraft: Hashable, Sendable {
    public var edges: [Int]
    /// The point on the first edge it was grabbed at.
    public var anchor: Vec3
    /// Unit, from the edge into the corner the round fills.
    public var inward: Vec3
    /// Half the angle between the faces, across the round.
    public var halfAngle: Double
    public var softening: ModelerSoftening
    /// Where the pointer is: on the round's middle.
    public var to: Vec3
    /// The largest size the edges take, when the size asked was past it.
    public var largest: Double?

    /// How far the round's middle sits in from the edge for `size`.
    public func depth(of size: Double) -> Double {
        switch softening.shape {
        case .round: size * (1 / sin(halfAngle) - 1)
        case .bevel: size * cos(halfAngle)
        }
    }

    /// Asked for more than fits, it stands at the largest: the line in from
    /// the edge ends where the round does, not where the pointer is.
    mutating func reachItsSize() {
        if let largest { to = anchor + inward * depth(of: largest) }
    }

    /// The size whose round's middle sits `depth` in from the edge.
    public func size(at depth: Double) -> Double {
        switch softening.shape {
        case .round:
            let k = 1 / sin(halfAngle) - 1
            return k > 1e-9 ? depth / k : depth
        case .bevel:
            let c = cos(halfAngle)
            return c > 1e-9 ? depth / c : depth
        }
    }
}

extension ModelerSession {

    /// The edges Bevel works on from what is picked: picked edges that can
    /// be softened, and every softenable edge of a picked face.
    public func bevelEdges(from picks: [ModelerPick]) -> [Int] {
        var out: [Int] = []
        for pick in picks {
            switch pick {
            case .edge(let e): if body.softenProblem(e) == nil, !out.contains(e) { out.append(e) }
            case .face(let f): for e in body.softenableEdges(ofFace: f) where !out.contains(e) { out.append(e) }
            case .vertex, .roundPoint: break
            }
        }
        return out
    }

    /// The edges Bevel would take under the pointer: the edge there, the
    /// softened edge whose round is there, else every edge of the face.
    func bevelEdges(under ray: ModelerRay) -> (edges: [Int], at: Vec3)? {
        if let found = picker.edge(along: ray, throughFaces: seesThrough), body.softenProblem(found.edge) == nil {
            return ([found.edge], found.point)
        }
        if let round = picker.softEdge(along: ray) {
            return ([round.edge], round.point)
        }
        if let hit = picker.surface(along: ray), let face = hit.face {
            let edges = body.softenableEdges(ofFace: face)
            if !edges.isEmpty { return (edges, hit.point) }
        }
        return nil
    }

    /// Bevel's press: grabs the picked edges, or what is under the pointer,
    /// and starts a bevel there.
    mutating func pressBevel(_ ray: ModelerRay) {
        var edges = bevelEdges(from: worked)
        var near: Vec3?
        if edges.isEmpty {
            guard let under = bevelEdges(under: ray) else { return }
            edges = under.edges
            near = under.at
        }
        // The edge the pointer is nearest grabs the drag.
        let lead = edges.min { a, b in Self.gap(ray, to: a, in: body) < Self.gap(ray, to: b, in: body) } ?? edges[0]
        guard let edge = body.edges[lead] else { return }
        startBevel(edges, lead: lead, at: Self.nearestOnSegment(ray, body.position(edge.start), body.position(edge.end), hint: near))
    }

    /// A bevel begun on `edges`, grabbed at `anchor` on the edge `lead`.
    mutating func startBevel(_ edges: [Int], lead: Int, at anchor: Vec3) {
        guard let geo = body.softGeometry(lead, ModelerSoftening(size: 1)) else { return }
        let inward = (geo.wL + geo.wR).normalized
        var softening = body.softening(of: lead) ?? ModelerSoftening(bevelShape, size: 0, segments: bevelSegments,
                                                                      profile: bevelProfile)
        softening.shape = bevelShape
        if softening.shape == .bevel, bevelSegments != nil { softening.segments = bevelSegments }
        var draft = ModelerBevelDraft(edges: edges, anchor: anchor, inward: inward, halfAngle: geo.theta / 2,
                                      softening: softening, to: anchor, largest: nil)
        draft.to = anchor + inward * draft.depth(of: softening.size)
        self.draft = .bevel(draft)
        inference = nil
        updateBevelPreview()
    }

    /// Bevel following the pointer: the round's middle on the pointer, in
    /// steps of a twenty-fifth of the grid.
    mutating func followBevel(_ ray: ModelerRay) {
        guard case .bevel(var d)? = draft, var depth = ModelerSnap.pullDistance(ray, from: d.anchor, along: d.inward) else { return }
        if grid > 0 { depth = ModelerSnap.grid(depth, spacing: grid / 25) }
        depth = max(0, depth)
        d.softening.size = d.size(at: depth)
        d.to = d.anchor + d.inward * depth
        draft = .bevel(d)
        updateBevelPreview()
    }

    /// The body as the bevel under way would leave it, and the size clamped
    /// to what fits.
    mutating func updateBevelPreview() {
        guard case .bevel(var d)? = draft else { return }
        d.largest = largestBevel(d)
        d.reachItsSize()
        draft = .bevel(d)
        guard d.softening.size > ModelerBody.tolerance * 100 else {
            preview = nil
            refusal = nil
            return
        }
        var trial = body
        preview = (try? trial.soften(d.edges, d.softening)) != nil ? trial : nil
        refusal = preview == nil ? refusalWords([.soften(.ids(d.edges), d.softening)]) : nil
    }

    /// The largest size its edges take, when it asks for more.
    func largestBevel(_ d: ModelerBevelDraft) -> Double? {
        let largest = d.edges.compactMap { body.largestSoftSize($0, shape: d.softening.shape, together: Set(d.edges)) }.min()
        return largest.flatMap { d.softening.size > $0 ? $0 : nil }
    }

    /// Option while Bevel is in hand: Round or Bevel, the bevel under way
    /// following at once.
    mutating func toggleBevelShape() {
        underTyped { $0.togglePointedShape() }
    }

    private mutating func togglePointedShape() {
        bevelShape = bevelShape == .round ? .bevel : .round
        guard case .bevel(var d)? = draft else { return }
        let depth = d.depth(of: d.softening.size)
        d.softening.shape = bevelShape
        if bevelShape == .bevel { d.softening.segments = bevelSegments } else { d.softening.segments = nil }
        d.softening.size = d.size(at: depth)
        draft = .bevel(d)
        updateBevelPreview()
    }

    /// A typed "3s": a bevel's steps (a round's facets), kept for the next.
    mutating func typeBevelSteps() -> Bool {
        guard case .bevel(var d)? = draft, let n = Self.bevelSteps(typed) else { return false }
        typed = ""
        bevelSegments = n
        d.softening.segments = n
        draft = .bevel(d)
        updateBevelPreview()
        return true
    }

    /// A double click with Bevel: the last size again on what is under the
    /// pointer (or picked).
    func repeatBevel(_ ray: ModelerRay) -> [ModelerStep]? {
        guard let lastBevel else { return nil }
        var edges = bevelEdges(from: worked)
        if edges.isEmpty { edges = bevelEdges(under: ray)?.edges ?? [] }
        guard !edges.isEmpty else { return nil }
        return [.soften(.ids(edges), lastBevel)]
    }

    static func gap(_ ray: ModelerRay, to edge: Int, in body: ModelerBody) -> Double {
        guard let e = body.edges[edge] else { return .infinity }
        let (t, _, gap) = ModelerPicker.closest(ray, body.position(e.start), body.position(e.end))
        return t > 0 ? gap / t : .infinity
    }

    static func nearestOnSegment(_ ray: ModelerRay, _ a: Vec3, _ b: Vec3, hint: Vec3?) -> Vec3 {
        if let hint {
            let ab = b - a
            let u = max(0, min(1, (hint - a).dot(ab) / max(ab.dot(ab), 1e-18)))
            return a + ab * u
        }
        return ModelerPicker.closest(ray, a, b).1
    }
}

extension ModelerPicker {
    /// The softened edge whose round the ray lands on first, and the point.
    public func softEdge(along ray: ModelerRay) -> (edge: Int, point: Vec3)? {
        guard let hit = nearestTriangle(along: ray), let edge = hit.triangle.edge else { return nil }
        return (edge, ray.point(at: hit.t))
    }

    /// The round strip or corner patch the ray lands on first; nil when
    /// what it lands on first is a face, or nothing.
    public func softPiece(along ray: ModelerRay) -> ModelerTriangle? {
        guard let hit = nearestTriangle(along: ray), hit.triangle.edge != nil || hit.triangle.corner != nil else { return nil }
        return hit.triangle
    }

    func nearestTriangle(along ray: ModelerRay) -> (triangle: ModelerTriangle, t: Double)? {
        var best: (triangle: ModelerTriangle, t: Double)?
        for tri in triangles {
            guard let t = Self.hit(ray, tri.a, tri.b, tri.c), t < (best?.t ?? .infinity) else { continue }
            best = (tri, t)
        }
        return best
    }
}

// MARK: Rounds through a push

extension ModelerSession {
    /// What a push-pull did to rounds it could not keep, for the toast:
    /// "Dropped 1 round: too short"; nil when every round came through (or
    /// the steps were not a push-pull).
    public static func roundsNotice(_ steps: [ModelerStep], before: ModelerBody) -> String? {
        guard steps.count == 1, case .pushPull(.id(let face), let d, let newFace)? = steps.first,
              before.softenings?.isEmpty == false else { return nil }
        var trial = before
        guard let dropped = try? trial.pushPullSettling(face, by: d, newFace: newFace).droppedRounds else { return nil }
        return roundsNotice(dropped)
    }

    /// What a delete did to rounds, for the toast: the picked edge is only
    /// sharp now, or a round beside an opening went; nil when neither.
    public static func deleteNotice(_ steps: [ModelerStep], before: ModelerBody) -> String? {
        guard steps.count == 1, case .delete(let picks, _)? = steps.first, before.softenings?.isEmpty == false else { return nil }
        var trial = before
        guard let done = try? trial.delete(picks) else { return nil }
        if let words = roundsNotice(done.droppedRounds) { return words }
        return done.madeSharp.isEmpty ? nil : "Made sharp, edge kept"
    }

    /// The toast for `dropped`: how many, and why when they share a reason.
    public static func roundsNotice(_ dropped: [ModelerDroppedRound]) -> String? {
        guard let first = dropped.first else { return nil }
        let noun = dropped.allSatisfy { $0.softening.shape == .bevel } ? "bevel" : "round"
        let count = dropped.count == 1 ? "1 \(noun)" : "\(dropped.count) \(noun)s"
        let same = dropped.allSatisfy { $0.label == first.label }
        return same ? "Dropped \(count): \(first.label)" : "Dropped \(count)"
    }
}
