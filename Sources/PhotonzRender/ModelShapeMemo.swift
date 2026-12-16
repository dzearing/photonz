import Foundation
import PhotonzCore
import SceneKit

// MARK: - A model's keyed shape, made again for a frame
//
// When a face's push-pull is keyed (`ModelerShapeKeys.swift`), the copy of
// the layer drawn at a moment carries how far each keyed face stands from
// where it was built (`ModeledSolid.shownShifts`). Here those become the
// mesh of each node of the model's file they change (the loose body's node
// "Solid", a part's `PrimitiveModel.partNodeName`), made from the stored
// bodies, and kept: a frame played twice, a still held, a scrub back and
// forth, costs one look-up. Only the node of the part whose face moves is
// made again, never the model file.

final class ModelShapeMemo: @unchecked Sendable {
    static let shared = ModelShapeMemo()

    private let lock = NSLock()
    private var kept: [Key: [String: PrimitiveMesh]] = [:]
    private var order: [Key] = []
    /// Enough for a two second build to be scrubbed back over at 30 frames a
    /// second; a house's part is a few thousand corners.
    static let capacity = 96

    struct Key: Hashable {
        var asset: UUID
        var shifts: [Int: Int]
    }

    /// The meshes `modeled`'s shifts make, by the name of the node each
    /// replaces; empty when nothing is shifted or nothing can be read.
    func meshes(for modeled: ModeledSolid, asset: UUID, store: ImageStore) -> [String: PrimitiveMesh] {
        guard let shifts = modeled.shownShifts, !shifts.isEmpty else { return [:] }
        // A tenth of a millimetre is the same frame.
        let key = Key(asset: asset, shifts: shifts.mapValues { Int(($0 * 10_000).rounded()) })
        lock.lock()
        if let hit = kept[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let read: (ModelRef) -> ModelerBody? = { store.modelData(for: $0).flatMap(ModelerBody.init(stored:)) }
        let made = ModelerShapes.meshes(loose: read(modeled.body), tree: modeled.partTree, shifts: shifts, bodies: read)
        var named: [String: PrimitiveMesh] = [:]
        for (part, mesh) in made { named[part.map(PrimitiveModel.partNodeName) ?? PrimitiveModel.looseNodeName] = mesh }
        lock.lock()
        defer { lock.unlock() }
        if kept[key] == nil { order.append(key) }
        kept[key] = named
        while order.count > Self.capacity { kept[order.removeFirst()] = nil }
        return named
    }
}

extension PrimitiveModel {
    /// The name of the loose body's node in a model file made a node per
    /// part (`make(_:colorHex:)` on an assembly).
    public static let looseNodeName = "Solid"

    /// `mesh` as geometry wearing `old`'s materials, surface by surface by
    /// name, so whatever dresses them (a worn material, a screen) carries on
    /// as it was: a node's shape made again for a frame.
    static func geometry(_ mesh: PrimitiveMesh, wearing old: SCNGeometry?) -> SCNGeometry {
        let made = node(mesh, colorHex: "#D9D6D0").geometry ?? SCNGeometry()
        var byName: [String: SCNMaterial] = [:]
        for material in old?.materials ?? [] { if let name = material.name { byName[name] = material } }
        if let first = old?.materials.first {
            made.materials = mesh.surfaces.map { byName[$0.name] ?? first }
        }
        return made
    }
}

extension SCNNode {
    /// Puts the keyed shapes on the part nodes under this one, keeping each
    /// node's own geometry in `rest` the first time, and gives back the
    /// rest geometry of every node `meshes` no longer names. `rest` is
    /// keyed by node name.
    func reshapeModelParts(_ meshes: [String: PrimitiveMesh], rest: inout [String: SCNGeometry]) {
        var nodes: [String: SCNNode] = [:]
        enumerateHierarchy { node, _ in
            guard let name = node.name, node.geometry != nil,
                  name == PrimitiveModel.looseNodeName || PrimitiveModel.part(ofNode: name) != nil else { return }
            nodes[name] = node
        }
        for (name, geometry) in rest where meshes[name] == nil {
            nodes[name]?.geometry = geometry
            rest[name] = nil
        }
        for (name, mesh) in meshes {
            guard let node = nodes[name] else { continue }
            if rest[name] == nil { rest[name] = node.geometry }
            node.geometry = PrimitiveModel.geometry(mesh, wearing: rest[name])
        }
    }
}
