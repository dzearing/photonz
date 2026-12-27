import Foundation

extension PrimitiveMesh {
    /// Whether the surface called `name` is a sculpt's (`ModelerTessellate`).
    public static func isSculpt(_ name: String) -> Bool { name.hasPrefix("Sculpt") }

    /// How the surface bends at each corner of the surfaces `wanted` names, as
    /// `SculptChange.Point.bend` has it; 0 at the others'.
    public func bends(_ wanted: (String) -> Bool) -> [Float] {
        var bends = SculptBends(count: positions.count)
        var corners: [(Int, Int, Int)] = []
        for surface in surfaces where wanted(surface.name) {
            for t in stride(from: 0, to: surface.indices.count - 2, by: 3) {
                corners.append((Int(surface.indices[t]), Int(surface.indices[t + 1]), Int(surface.indices[t + 2])))
            }
        }
        for t in corners { bends.add(t, positions, normals) }
        return bends.each(corners)
    }
}
