import Foundation

// MARK: - Finishes keep to their parts as the parts move in the list
//
// A drawn surface is named by its part's place in the tree (`Face<id>` with
// the id in the part's block, `ModelerAssembly.block`), so a part put in,
// taken out or moved up the list renames every surface after it. What was
// laid on those surfaces, shown on them or keyed on them goes with the part.

extension ModelContent {
    /// Its finishes, pictures and shape keys, renamed from the places the
    /// parts have in `modeled` now to those they have in `next`. What a part
    /// no longer there wore is let go of. Hands `next` back with its keys on
    /// the same faces.
    public mutating func followingParts(into next: ModeledSolid) -> ModeledSolid {
        guard let old = modeled else { return next }
        let was = old.partTree.parts.map(\.id), now = next.partTree.parts.map(\.id)
        guard was != now, !was.isEmpty else { return next }
        let place = Dictionary(now.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let block = ModelerAssembly.block

        func moved(_ id: Int) -> Int? {
            let n = id / block - 1
            guard was.indices.contains(n) else { return id }
            return place[was[n]].map { id % block + ($0 + 1) * block }
        }
        func moved(_ surface: String) -> String? {
            guard let digits = surface.firstIndex(where: \.isNumber), digits != surface.startIndex,
                  let id = Int(surface[digits...]) else { return surface }
            return moved(id).map { "\(surface[..<digits])\($0)" }
        }
        worn = worn?.compactMap { row in
            guard let surface = row.surface else { return row }
            return moved(surface).map { name in
                var row = row
                row.surface = name
                return row
            }
        }
        screens = screens?.compactMap { row in
            moved(row.material).map { name in
                var row = row
                row.material = name
                return row
            }
        }
        // Keys handed over changed were already set on the new places.
        var out = next
        if next.shapeKeys == old.shapeKeys {
            out.shapeKeys = next.shapeKeys?.compactMap { row in
                moved(row.face).map { face in
                    var row = row
                    row.face = face
                    return row
                }
            }
        }
        return out
    }
}
