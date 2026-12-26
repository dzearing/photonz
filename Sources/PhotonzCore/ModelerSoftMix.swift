import Foundation

// MARK: - Several edges softened differently, read and changed together
//
// The loop round a face can take in a round, a bevel and two sharp edges. The
// panel says "Mixed" for what they do not share, never one edge's value as if
// it were all of theirs, and a change to one thing leaves the rest of each
// edge alone: a size typed keeps a round round and a bevel a bevel.

/// How the edges picked are softened.
public struct ModelerSoftMix: Hashable, Sendable {
    /// Every edge picked that can be softened, as it is; nil for a sharp one.
    public var edges: [Int: ModelerSoftening?]
    /// The first of them that is soft.
    public var first: ModelerSoftening

    /// The shape they all have; nil when they differ or some are sharp.
    public var shape: ModelerSoftening.Shape? { shared(\.shape) }
    /// The size they all have; nil when they differ or some are sharp.
    public var size: Double? { shared { ($0.size * 1e9).rounded() } == nil ? nil : first.size }
    /// Not one setting for all.
    public var isMixed: Bool { shared(\.self) == nil }

    /// What the size is called: with edges that differ, how many a number
    /// typed there lands on.
    public var sizeLabel: String { size == nil && edges.count > 1 ? "Size of All \(edges.count)" : "Size" }

    /// What a sharp edge among them becomes when a size lands on all: round,
    /// unless every soft one is a bevel.
    var sharpBecomes: ModelerSoftening {
        let soft = edges.keys.sorted().compactMap { edges[$0] ?? nil }
        var s = soft.first { $0.shape == .round } ?? first
        s.radii = nil
        return s
    }

    private func shared<T: Hashable>(_ value: (ModelerSoftening) -> T) -> T? {
        let all = Set(edges.values.map { $0.map(value) })
        return all.count == 1 ? all.first ?? nil : nil
    }
}

extension ModelerSession {
    /// How the edges picked are softened; nil when none is.
    public var softMix: ModelerSoftMix? {
        let ids = bevelEdges(from: worked)
        guard let first = ids.lazy.compactMap({ body.softening(of: $0) }).first else { return nil }
        return ModelerSoftMix(edges: Dictionary(ids.map { ($0, body.softening(of: $0)) }, uniquingKeysWith: { a, _ in a }), first: first)
    }

    /// Every picked edge's own softening changed by `edit`, each keeping what
    /// `edit` leaves alone.
    public func softenSteps(changing edit: (inout ModelerSoftening) -> Void) -> [ModelerStep]? {
        guard let mix = softMix else { return nil }
        var groups: [(softening: ModelerSoftening, ids: [Int])] = []
        for id in mix.edges.keys.sorted() {
            var s = (mix.edges[id] ?? nil) ?? mix.sharpBecomes
            edit(&s)
            if let k = groups.firstIndex(where: { $0.softening == s }) { groups[k].ids.append(id) } else { groups.append((s, [id])) }
        }
        return groups.map { .soften(.ids($0.ids), $0.softening) }
    }
}
