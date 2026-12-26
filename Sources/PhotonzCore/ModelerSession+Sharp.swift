import Foundation

// MARK: - Making sharp only what is picked
//
// A round on a loop is seen as pieces: a strip along each edge, and a piece
// over each rounded or bevelled corner it runs on round (`SoftTurn`). The
// corner piece is there only while the strips either side of it are, so it
// can neither stay beside one made sharp nor go alone. Make Sharp (and Delete
// on a round) says which piece is missing from the pick, and changes nothing,
// rather than take a piece nobody picked.

extension ModelerSession {

    /// What Make Sharp would do: the edges it makes sharp, or in a toast's
    /// few words why it does nothing.
    public struct Sharpening: Hashable, Sendable {
        public var edges: [Int]
        public var refusal: String?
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
        // A corner piece no picked edge runs into.
        if corners.contains(where: { v in !edges.contains { body.touches($0, v) } }) {
            return Sharpening(edges: [], refusal: "Pick an edge beside it too")
        }
        let missing = (picker.soft?.turns ?? [:]).filter { v, along in
            guard along.count > 1, !along.isDisjoint(with: edges), !along.isSubset(of: edges), !corners.contains(v) else { return false }
            // The corner it runs round going sharp too, there is none to keep.
            return !edges.contains { body.touches($0, v) && !along.contains($0) }
        }
        guard missing.isEmpty else {
            return Sharpening(edges: [], refusal: missing.count == 1 ? "Pick the corner piece too" : "Pick the corner pieces too")
        }
        return Sharpening(edges: edges.sorted(), refusal: nil)
    }

    /// The corners whose own piece is picked, by its surface or by a curve
    /// that runs along it.
    private var pickedCornerPieces: Set<Int> {
        Set(picks.flatMap { pickedParts[$0] ?? [] }.compactMap(cornerPiece))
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
