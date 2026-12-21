import Foundation

// MARK: - Divide
//
// SketchUp's Divide: an edge cut into N equal pieces, leaving a point at
// every share that a line drawn afterwards snaps to ("Division"; the centre
// stays "Midpoint"). SketchUp splits the edge itself; this kernel joins two
// straight edges meeting in line back into one (`tidy`), so the points are
// kept as marks on the body (`ModelerBody.divisions`) instead. They are drawn
// and snapped to only while they still lie on an edge; a move or a turn
// carries them with the edge they sit on (`transformUnchecked`), and a line
// drawn to one splits the edge there like any other point on it.

extension ModelerBody {

    /// The point a share `t` (0 to 1) of the way along edge `edgeID`, from
    /// its start; round edges along their true circle.
    func point(onEdge edgeID: Int, at t: Double) -> Vec3? {
        guard let edge = edges[edgeID] else { return nil }
        let a = position(edge.start), b = position(edge.end)
        switch edge.curve {
        case .line:
            return a + (b - a) * t
        case .arc(let c, let axis, _):
            let d0 = a - c
            let angle = sweep(of: edge) * t
            return c + d0 * cos(angle) + axis.cross(d0) * sin(angle)
        }
    }

    /// How far along edge `edgeID` the point `p` lies (0 to 1), when it lies
    /// on it.
    func share(of p: Vec3, onEdge edgeID: Int) -> Double? {
        guard let edge = edges[edgeID] else { return nil }
        let a = position(edge.start), b = position(edge.end)
        let tol = Self.tolerance * 100
        switch edge.curve {
        case .line:
            let ab = b - a
            let len2 = ab.dot(ab)
            guard len2 > 0 else { return nil }
            let t = (p - a).dot(ab) / len2
            guard t >= -1e-9, t <= 1 + 1e-9, (a + ab * t - p).length <= tol * max(1, len2.squareRoot()) else { return nil }
            return min(1, max(0, t))
        case .arc(let c, let axis, let r):
            let w = p - c
            guard abs(w.dot(axis)) <= tol * max(1, r), abs(w.length - r) <= tol * max(1, r) else { return nil }
            let d0 = a - c
            var angle = atan2(axis.dot(d0.cross(w)), d0.dot(w))
            if angle < -1e-12 { angle += 2 * .pi }
            let sweep = sweep(of: edge)
            guard angle <= sweep + 1e-9 else { return nil }
            return min(1, max(0, angle / sweep))
        }
    }

    /// The `n - 1` points dividing edge `edgeID` into `n` equal pieces, from
    /// its start; for a whole circle, every share but its seam corner.
    public func divisionPoints(of edgeID: Int, into n: Int) -> [Vec3] {
        guard n >= 2, edges[edgeID] != nil else { return [] }
        return (1..<n).compactMap { point(onEdge: edgeID, at: Double($0) / Double(n)) }
    }

    /// Divides edge `edgeID` into `n` equal pieces, keeping the points
    /// between them (none twice). Returns the points it added. Throws, and
    /// changes nothing, for an edge that is gone or a count under 2.
    @discardableResult
    public mutating func divide(edge edgeID: Int, into n: Int) throws -> [Vec3] {
        guard edges[edgeID] != nil else { throw ModelerError.noSuchEdge }
        guard n >= 2 else { throw ModelerError.tooFewCorners }
        var kept = (divisions ?? []).filter { p in edges.keys.contains { share(of: p, onEdge: $0) != nil } }
        var added: [Vec3] = []
        for p in divisionPoints(of: edgeID, into: n) {
            let tol = Self.tolerance * 1_000
            guard !kept.contains(where: { ($0 - p).length <= tol }) else { continue }
            kept.append(p)
            added.append(p)
        }
        divisions = kept.isEmpty ? nil : kept
        return added
    }

    /// The edge's middle, the point an agent step names it by.
    public func edgeMiddle(_ edgeID: Int) -> Vec3? {
        point(onEdge: edgeID, at: 0.5)
    }

    /// The division points that still lie on an edge: the ones drawn and
    /// snapped to.
    public var liveDivisions: [Vec3] {
        liveDivisionsWithEdges.map(\.point)
    }

    /// Each live division point and the edge it lies on.
    var liveDivisionsWithEdges: [(point: Vec3, edge: Int)] {
        guard let divisions, !divisions.isEmpty else { return [] }
        let ids = edges.keys.sorted()
        return divisions.compactMap { p in
            ids.first { share(of: p, onEdge: $0) != nil }.map { (p, $0) }
        }
    }

    /// Where each live division sits: on which edge and how far along, so a
    /// move can put it back at the same share of the edge it carried.
    func divisionShares() -> [(index: Int, edge: Int, share: Double)] {
        guard let divisions else { return [] }
        let ids = edges.keys.sorted()
        var out: [(Int, Int, Double)] = []
        for (i, p) in divisions.enumerated() {
            for id in ids {
                if let t = share(of: p, onEdge: id) {
                    out.append((i, id, t))
                    break
                }
            }
        }
        return out
    }

    /// The divisions put back at their shares of their edges after the
    /// edges moved.
    mutating func replaceDivisions(_ shares: [(index: Int, edge: Int, share: Double)]) {
        guard var list = divisions else { return }
        for s in shares where list.indices.contains(s.index) {
            if let p = point(onEdge: s.edge, at: s.share) { list[s.index] = p }
        }
        divisions = list
    }
}

extension ModelerPicker {
    /// The live division points lying in `plane`, or every one with no plane.
    func divisionSnaps(on plane: ModelerPlane?) -> [SnapPoint] {
        body.liveDivisionsWithEdges.compactMap { p, edge in
            plane.map({ abs($0.distance(to: p)) < 1e-6 }) ?? true ? SnapPoint(point: p, kind: .division, edge: edge) : nil
        }
    }
}

// MARK: The session

extension ModelerSession {

    /// The most pieces the pointer makes; more can be typed.
    static let divideReach = 20

    /// How many pieces the pointer at share `t` of the edge asks for: 2 at
    /// the middle, more toward either end (SketchUp's way).
    static func divideCount(at t: Double) -> Int {
        let gap = max(min(t, 1 - t), 0.5 / Double(divideReach))
        return max(2, min(divideReach, Int((0.5 / gap).rounded()) + 1))
    }

    /// Starts dividing edge `edgeID`: 2 pieces until the pointer moves along
    /// it or a count is typed. False for an edge that is gone.
    @discardableResult
    public mutating func startDivide(edge edgeID: Int) -> Bool {
        guard body.edges[edgeID] != nil, let middle = body.edgeMiddle(edgeID) else { return false }
        cancel()
        draft = .divide(edge: edgeID, count: 2, to: middle)
        return true
    }

    /// The edge picked last, if any: what Model > Draw > Divide works on.
    public var pickedEdge: Int? {
        picks.reversed().lazy.compactMap { pick -> Int? in
            if case .edge(let id) = pick { id } else { nil }
        }.first
    }

    /// Starts dividing the picked edge; false when no edge is picked.
    @discardableResult
    public mutating func startDividePicked() -> Bool {
        guard let edge = pickedEdge else { return false }
        return startDivide(edge: edge)
    }

    /// The step dividing the picked edge into `n` at once; nil when no edge
    /// is picked or the count is under 2.
    public func dividePickedStep(into n: Int) -> ModelerStep? {
        guard n >= 2, n <= 1_000, let edge = pickedEdge, let middle = body.edgeMiddle(edge) else { return nil }
        return .divide(near: middle, into: n)
    }

    /// The points the divide under way would leave.
    public var divisionPreview: [Vec3] {
        guard case .divide(let edge, let n, _)? = draft else { return [] }
        let typedCount = Int(typed.trimmingCharacters(in: .whitespaces))
        return body.divisionPoints(of: edge, into: typedCount.map { max(2, $0) } ?? n)
    }

    /// The pointer moved with a divide under way: along the edge, the count
    /// follows.
    mutating func followDivide(_ ray: ModelerRay) {
        guard case .divide(let edge, _, _)? = draft else { return }
        // Only this edge counts, wherever it is (behind a face or not); a
        // pointer gone off it keeps the count it had.
        let run = body.samples(of: edge, detail: .standard)
        var best: (point: Vec3, score: Double)?
        for (a, b) in zip(run, run.dropFirst()) {
            let (t, q, gap) = ModelerPicker.closest(ray, a, b)
            guard t > 1e-6 else { continue }
            if gap / t < (best?.score ?? .infinity) { best = (q, gap / t) }
        }
        guard let best, best.score <= Self.snapAngle * 4,
              let t = body.share(of: best.point, onEdge: edge) ?? nearestShare(of: best.point, on: edge) else { return }
        draft = .divide(edge: edge, count: Self.divideCount(at: t), to: best.point)
    }

    /// The share along a round edge's facets, read off its true circle.
    private func nearestShare(of p: Vec3, on edge: Int) -> Double? {
        guard case .arc(let c, let axis, let r)? = body.edges[edge]?.curve else { return nil }
        let flat = (p - c) - axis * (p - c).dot(axis)
        guard flat.length > 0 else { return nil }
        return body.share(of: c + flat.normalized * r, onEdge: edge)
    }

    /// Return or a click: the divide lands, at the count typed or shown.
    mutating func commitDivide() -> [ModelerStep]? {
        guard case .divide(let edge, let n, _)? = draft else { return nil }
        var count = n
        if !typed.isEmpty {
            guard let said = Int(typed.trimmingCharacters(in: .whitespaces)), said >= 2, said <= 1_000 else {
                typed = ""
                return nil
            }
            count = said
        }
        guard let middle = body.edgeMiddle(edge) else {
            cancel()
            return nil
        }
        cancel()
        return [.divide(near: middle, into: count)]
    }
}
