import Foundation
import PhotonzCore

// MARK: - Plants in a model
//
// model_solid's `plant`: a tree, a shrub, a hedge, a lawn or a potted plant
// grown by rules as a part of a modelled model (`PlantGrowth.swift`). The
// part's body is the box the plant fills, so it moves, copies and keys like
// any part; the model's file draws the plant in the box's place, and the
// box's faces wear the plant's leaves, bark, pot and soil.

extension EditorState {

    /// What the plant `spec` grown in part `part` of `modeled` wears, on the
    /// faces of its box as the model's file names them.
    func plantDress(_ modeled: ModeledSolid, part: UUID, spec: PlantSpec) -> [ModelWorn] {
        let assembly = assembledModel(modeled)
        let mesh = assembly.body.mesh(detail: .coarse)
        guard let box = mesh.splitting(by: { assembly.part(ofSurface: $0)?.id }).first(where: { $0.key == part })?.mesh,
              let faces = PlantFaces(box: box) else { return [] }
        return spec.dress(faces)
    }

    /// Grows a plant as a new part of `layerID`'s model (a new model when
    /// nil), or, where `said` names a plant part already there, changes what
    /// `plant` says of it: one undo step. Returns the layer, the part and its
    /// box.
    func modelPlant(_ layerID: UUID?, part said: String?, group: String?, plant: AgentPlantCall,
                    frame: CGRect? = nil, name: String? = nil) throws -> (UUID, UUID, ModelerBody) {
        guard let document else { throw ModelerFailure(words: "no document is open.") }
        var existing: Layer?
        var modeled: ModeledSolid?
        if let layerID {
            guard let layer = document.layer(id: layerID), let kept = layer.model?.modeled else {
                throw ModelerFailure(words: "that layer is not a modelled solid; leave layer out to start one.")
            }
            existing = layer
            modeled = kept
        }
        let tree = modeled?.partTree ?? ModelerPartTree()
        if let said, let found = UUID(uuidString: said).flatMap({ tree.node($0) }) ?? tree.node(named: said),
           var next = modeled {
            // A plant said again: what is said changes, the rest stays.
            guard !found.isGroup, let was = found.plant, let spec = plant.spec(over: was) else {
                throw ModelerFailure(words: "\(found.name) is not a plant; give the plant a part name of its own.")
            }
            var parts = next.partTree
            var body = partBody(found) ?? ModelerBody()
            if plant.reshapes {
                guard found.component == nil else {
                    throw ModelerFailure(words: "\(found.name) is a copy of a component; make it unique first (arrange unique), or size the plant it copies.")
                }
                let (lo, hi) = body.bounds() ?? (Vec3(0, 0, 0), spec.kind.standardSize)
                let size = plant.box(for: spec.kind, current: hi - lo) ?? hi - lo
                let at = plant.at ?? Vec3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
                body = try Self.plantBox(at: at, size: size)
                let ref = keepModelerBody(body)
                _ = parts.update(found.id) { $0.body = ref; $0.place = nil }
            }
            _ = parts.update(found.id) { $0.plant = spec }
            next.partTree = parts
            let id = try settleModel(existing, next, frame: frame, name: name,
                                     worn: plantDress(next, part: found.id, spec: spec))
            return (id, found.id, body)
        }
        // A new plant, in a box of its own.
        guard let spec = plant.spec(over: nil) else {
            throw ModelerFailure(words: "say kind for a new plant (broadleaf, conifer, palm, birch, shrub, hedge, lawn and so on).")
        }
        let size = plant.box(for: spec.kind, current: nil) ?? spec.kind.standardSize
        let body = try Self.plantBox(at: plant.at ?? Vec3(0, 0, 0), size: size)
        var next = modeled ?? ModeledSolid(body: keepModelerBody(ModelerBody()), colorHex: ModeledSolid.defaultColor)
        var parts = next.partTree
        var made = ModelerPart(name: said ?? parts.freshName(spec.kind.title), body: keepModelerBody(body))
        made.plant = spec
        var into: UUID?
        if let group {
            if let g = parts.node(named: group), g.isGroup {
                into = g.id
            } else {
                let g = ModelerPart(group: group, children: [])
                parts.insert(g)
                into = g.id
            }
        }
        parts.insert(made, into: into)
        next.partTree = parts
        let id = try settleModel(existing, next, frame: frame, name: name,
                                 worn: plantDress(next, part: made.id, spec: spec))
        return (id, made.id, body)
    }

    /// The box a plant grows in, its foot's middle at `at`.
    static func plantBox(at: Vec3, size: Vec3) throws -> ModelerBody {
        var body = ModelerBody()
        do {
            try body.run(PlantSpec.boxSteps(at: at, size: size))
        } catch let failure as ModelerStepFailure {
            throw ModelerFailure(words: "the plant's box: \(failure.words)")
        }
        return body
    }
}
