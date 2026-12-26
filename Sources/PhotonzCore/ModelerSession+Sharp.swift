import Foundation

// MARK: - Making sharp only what is picked
//
// A softened loop is seen as pieces: a strip along each edge, and a piece
// over each corner where they meet. The corner piece is there only while the
// strips round it are, so it can neither stay beside one made sharp nor go
// alone, whichever of them is the bigger. Make Sharp (and Delete on a round)
// takes a corner piece only when it is lit: picked itself, or between two
// strips picked. Otherwise it says what else to pick, marks it on the model
// (`SharpAsk`) and changes nothing.

extension ModelerSession {

    /// What Make Sharp would do: the edges it makes sharp, or in a toast's
    /// few words why it does nothing, and the pieces that are missing.
    public struct Sharpening: Hashable, Sendable {
        public var edges: [Int]
        public var refusal: String?
        /// The corner pieces to pick too; or, for a corner piece alone, the
        /// strips beside it, one of which it needs.
        public var missing: Set<ModelerSoftPart> = []
    }

    /// The pieces Make Sharp asked for, marked on the model until they are
    /// picked or what they go with is let go of. A plain click on one adds it.
    struct SharpAsk: Sendable {
        /// What was picked when it asked.
        var picks: Set<ModelerPick>
        var pieces: Set<ModelerSoftPart>
        /// The outline of each, closed.
        var outlines: [ModelerSoftPart: [[Vec3]]]
        /// Places on each, its middle first: where its dot can stand.
        var places: [ModelerSoftPart: [Vec3]]
    }

    /// Make Sharp on the pick.
    public var sharpening: Sharpening {
        let whole = worked.filter { !isCornerPieceOnly($0) }
        return sharpening(of: Set(bevelEdges(from: whole).filter { body.softening(of: $0) != nil }), corners: pickedCornerPieces)
    }

    /// Make Sharp on `edge` alone, as a right click asks for it.
    public func sharpening(of edge: Int) -> Sharpening {
        sharpening(of: body.softening(of: edge) == nil ? [] : [edge], corners: [])
    }

    /// Why Make Sharp does nothing on the pick; nil when it goes ahead.
    public var sharpRefusal: String? { sharpening.refusal }

    private func sharpening(of edges: Set<Int>, corners: Set<Int>) -> Sharpening {
        let drawn = picker.soft?.surfacesSeen ?? []
        guard !edges.isEmpty else {
            guard !corners.isEmpty else { return Sharpening(edges: []) }
            let beside = drawn.filter { part in
                if case .round(let e) = part { corners.contains { body.touches(e, $0) } } else { false }
            }
            return Sharpening(edges: [], refusal: "Pick an edge beside it too", missing: Set(beside))
        }
        // A corner piece no picked edge runs into is left as it is.
        let lit = picker.surfacesLit(edges.map { .edge($0) }, parts: [:])
        let going = edges.sorted()
        var missing = drawn.filter { part in
            guard case .corner(let v) = part else { return false }
            return !corners.contains(v) && !lit.contains(part) && edges.contains { body.touches($0, v) }
        }
        if !missing.isEmpty {
            // Those that would still be there are not asked for.
            var after = body
            do { try after.makeSharp(going) } catch { return Sharpening(edges: going) }
            let left = Set(after.softenings == nil ? [] : after.softened(detail: .coarse).surfacesSeen)
            missing.removeAll(where: left.contains)
        }
        guard missing.isEmpty else {
            return Sharpening(edges: [], refusal: missing.count == 1 ? "Pick the corner piece too" : "Pick the corner pieces too", missing: Set(missing))
        }
        return Sharpening(edges: going)
    }

    // MARK: Asking for the rest

    /// Why Make Sharp does nothing on the pick, with what is missing from it
    /// marked on the model; nil when it goes ahead.
    public mutating func askToSharpen() -> String? {
        let now = sharpening
        sharpAsk = nil
        guard let why = now.refusal else { return nil }
        if !now.missing.isEmpty {
            sharpAsk = SharpAsk(picks: Set(picks), pieces: now.missing,
                                outlines: Dictionary(uniqueKeysWithValues: now.missing.map { ($0, picker.soft?.outline(of: $0) ?? []) }),
                                places: Dictionary(uniqueKeysWithValues: now.missing.map { ($0, picker.soft?.spread(over: $0) ?? []) }))
        }
        return why
    }

    /// The pieces asked for and not picked yet.
    public var askedPieces: Set<ModelerSoftPart> {
        guard let ask = sharpAsk, tool == .select, preview == nil else { return [] }
        let lit = picker.surfacesLit(picks, parts: pickedParts)
        // One strip beside a corner piece is enough.
        let isStrip = ask.pieces.contains { $0.corner == nil && $0.edge != nil }
        if isStrip { return lit.isDisjoint(with: ask.pieces) ? ask.pieces : [] }
        let corners = pickedCornerPieces
        return ask.pieces.subtracting(lit).filter { if case .corner(let v) = $0 { !corners.contains(v) } else { true } }
    }

    /// Those pieces' outlines, to draw.
    var askedOutlines: [[Vec3]] {
        askedPieces.flatMap { sharpAsk?.outlines[$0] ?? [] }
    }

    /// The dot on each of them: on its middle; where that is round the back,
    /// on the middle of what is seen of it; and past whatever stands in front
    /// when none of it is.
    func askedDots(hidden: (Vec3) -> Bool) -> [Vec3] {
        askedPieces.compactMap { askedDot(on: $0, hidden: hidden) }
    }

    private func askedDot(on part: ModelerSoftPart, hidden: (Vec3) -> Bool) -> Vec3? {
        guard let places = sharpAsk?.places[part], let middle = places.first else { return nil }
        guard hidden(middle) else { return middle }
        let seen = places.filter { !hidden($0) }
        guard !seen.isEmpty else { return middle }
        let mean = seen.reduce(Vec3.zero, +) * (1 / Double(seen.count))
        return seen.min { ($0 - mean).length < ($1 - mean).length }
    }

    /// The piece asked for whose dot the ray passes, or that it lands on.
    func askedPiece(under ray: ModelerRay) -> ModelerSoftPart? {
        guard sharpAsk != nil else { return nil }
        var best: (part: ModelerSoftPart, off: Double)?
        for part in askedPieces {
            guard let p = askedDot(on: part, hidden: { !seesThrough && picker.isHidden($0, from: ray.origin) }) else { continue }
            let t = (p - ray.origin).dot(ray.direction)
            guard t > 1e-6 else { continue }
            let off = (ray.point(at: t) - p).length / t
            if off <= Self.snapAngle * 1.5, off < best?.off ?? .infinity { best = (part, off) }
        }
        if let best { return best.part }
        guard let tri = picker.softPiece(along: ray),
              let part: ModelerSoftPart = tri.edge.map({ .round(edge: $0) }) ?? tri.corner.map({ .corner(vertex: $0) }) else { return nil }
        return askedPieces.contains(part) ? part : nil
    }

    // MARK: Corner pieces

    /// The corners whose own piece is picked, by its surface or by a curve
    /// that runs along it.
    private var pickedCornerPieces: Set<Int> {
        Set(picks.flatMap { pickedParts[$0] ?? [] }.compactMap { part in
            if case .corner(let v) = part { v } else { part.corner }
        })
    }

    /// The corner a piece picked is the corner piece of; nil for any other.
    private func cornerPiece(_ part: ModelerSoftPart) -> Int? {
        switch part {
        case .corner(let v), .rim(_, let v): return v
        case .end(let e, let v):
            // The curve between it and the corner it runs round.
            guard let along = picker.soft?.turns[v], along.count > 1, !along.contains(e) else { return nil }
            return v
        default: return nil
        }
    }

    /// Whether `pick` is a round picked only by a corner piece it is part of.
    func isCornerPieceOnly(_ pick: ModelerPick) -> Bool {
        guard let parts = pickedParts[pick], !parts.isEmpty else { return false }
        return parts.allSatisfy { cornerPiece($0) != nil }
    }

    // MARK: Delete

    /// What Delete takes of the pick: not a round picked only by a corner
    /// piece, when there is something else.
    var deletable: [ModelerPick] {
        let whole = worked.filter { !isCornerPieceOnly($0) }
        return whole.isEmpty ? worked : whole
    }

    /// Why Delete, which only makes a round sharp, does nothing on rounds.
    var roundDeleteRefusal: String? {
        guard !worked.isEmpty, worked.allSatisfy({ pick in
            if case .edge(let e) = pick { body.softening(of: e) != nil } else { false }
        }) else { return nil }
        return sharpRefusal
    }
}

extension ModelerSoftened.Triangle {
    /// Whether it is part of a round's strip or a corner piece.
    func isPart(of part: ModelerSoftPart) -> Bool {
        switch (owner, part) {
        case (.round(let e, _), .round(let its)): e == its
        case (.corner(let v, _), .corner(let its)): v == its
        default: false
        }
    }
}

extension ModelerSoftened {
    /// Up to `most` places spread over a round's strip or a corner piece, the
    /// one nearest its middle first.
    func spread(over part: ModelerSoftPart, most: Int = 16) -> [Vec3] {
        var sum = Vec3.zero, whole = 0.0
        let its = triangles.filter { $0.isPart(of: part) }.map { t in
            let at = (t.p.0 + t.p.1 + t.p.2) * (1.0 / 3), size = (t.p.1 - t.p.0).cross(t.p.2 - t.p.0).length
            sum = sum + at * size
            whole += size
            // The middle of each side, where a long strip's two triangles meet.
            return [at, (t.p.0 + t.p.1) * 0.5, (t.p.1 + t.p.2) * 0.5, (t.p.2 + t.p.0) * 0.5]
        }
        guard whole > 0 else { return [] }
        let middle = sum * (1 / whole)
        let near = its.joined().sorted { ($0 - middle).length < ($1 - middle).length }
        return stride(from: 0, to: near.count, by: max(1, (near.count + most - 1) / most)).map { near[$0] }
    }

    /// The outline of a round's strip or a corner piece, each run closed: the
    /// sides only one of its triangles has.
    func outline(of part: ModelerSoftPart) -> [[Vec3]] {
        struct Place: Hashable {
            var x, y, z: Int64
            init(_ p: Vec3) { (x, y, z) = (Int64((p.x * 1e7).rounded()), Int64((p.y * 1e7).rounded()), Int64((p.z * 1e7).rounded())) }
        }
        struct Side: Hashable { var a, b: Place }
        var at: [Place: Vec3] = [:], sides: Set<Side> = []
        for t in triangles where t.isPart(of: part) {
            let run = [t.p.0, t.p.1, t.p.2], places = run.map(Place.init)
            guard Set(places).count == 3 else { continue }
            for i in 0..<3 {
                at[places[i]] = run[i]
                let side = Side(a: places[i], b: places[(i + 1) % 3])
                if sides.remove(Side(a: side.b, b: side.a)) == nil { sides.insert(side) }
            }
        }
        var next = Dictionary(sides.map { ($0.a, $0.b) }) { a, _ in a }
        var out: [[Vec3]] = []
        while let start = next.keys.min(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
            var run: [Vec3] = [], here = start
            while let on = next.removeValue(forKey: here) {
                if let p = at[here] { run.append(p) }
                here = on
            }
            if here == start, let first = run.first, run.count > 2 { out.append(run + [first]) }
        }
        return out
    }
}
