import Foundation
import PhotonzCore

// MARK: - Plants and lamps in a model
//
// model_solid's `plant`: a tree, a shrub, a hedge, a lawn or a potted plant
// grown by rules as a part of a modelled model (`PlantGrowth.swift`). The
// part's body is the box the plant fills, so it moves, copies and keys like
// any part; the model's file draws the plant in the box's place, and the
// box's faces wear the plant's leaves, bark, pot and soil.

extension EditorState {

    /// What the plant or lamp `growth` in part `part` of `modeled` wears, on
    /// the faces of its box as the model's file names them.
    func growthDress(_ modeled: ModeledSolid, part: UUID, growth: ModelerGrowth) -> [ModelWorn] {
        let assembly = assembledModel(modeled)
        let mesh = assembly.body.mesh(detail: .coarse)
        guard let box = mesh.splitting(by: { assembly.part(ofSurface: $0)?.id }).first(where: { $0.key == part })?.mesh,
              let faces = PlantFaces(box: box) else { return [] }
        return growth.dress(faces)
    }

    /// Grows a plant as a new part of `layerID`'s model (a new model when
    /// nil), or, where `said` names a plant part already there, changes what
    /// `plant` says of it: one undo step. Returns the layer, the part and its
    /// box.
    func modelPlant(_ layerID: UUID?, part said: String?, group: String?, plant: AgentPlantCall,
                    frame: CGRect? = nil, name: String? = nil) throws -> (UUID, UUID, ModelerBody) {
        try modelGrowth(layerID, part: said, group: group, word: "plant", reshapes: plant.reshapes, frame: frame, name: name) { was, bounds in
            guard let spec = plant.spec(over: was?.plant) else {
                throw ModelerFailure(words: "say kind for a new plant (broadleaf, conifer, palm, birch, shrub, hedge, lawn and so on).")
            }
            let now = bounds.map { $0.1 - $0.0 }
            let size = plant.box(for: spec.kind, current: now) ?? now ?? spec.kind.standardSize
            let at = plant.at ?? bounds.map { Vec3(($0.0.x + $0.1.x) / 2, $0.0.y, ($0.0.z + $0.1.z) / 2) } ?? .zero
            return (.plant(spec), at, size, spec.kind.title)
        }
    }

    /// Puts a lamp in as a part, or changes one, the same way
    /// (`LampFixture.swift`).
    func modelLamp(_ layerID: UUID?, part said: String?, group: String?, lamp: AgentLampCall,
                   frame: CGRect? = nil, name: String? = nil) throws -> (UUID, UUID, ModelerBody) {
        try modelGrowth(layerID, part: said, group: group, word: "lamp", reshapes: lamp.reshapes, frame: frame, name: name) { was, bounds in
            guard let spec = lamp.spec(over: was?.lamp) else {
                throw ModelerFailure(words: "say kind for a new lamp (\(LampKind.allCases.map(\.rawValue).joined(separator: ", "))).")
            }
            let held = was?.lamp
            // Its own size, unturned, unless another is said.
            var size = lamp.size ?? spec.kind.standardSize
            if lamp.size == nil, let held, held.kind == spec.kind, let bounds {
                let now = bounds.1 - bounds.0
                size = held.box(at: .zero, size: Vec3(1, 1, 2)).size.x > 1.5 ? Vec3(now.z, now.y, now.x) : now
            }
            if let at = lamp.at {
                let box = spec.box(at: at, size: size)
                return (.lamp(spec), box.foot, box.size, spec.kind.title)
            }
            guard let held, let bounds else {
                let up = spec.kind.hangs ? Vec3(0, 2.5, 0) : spec.kind.faces ? Vec3(0, 1.7, 0) : Vec3(0, 0, 0)
                let box = spec.box(at: up, size: size)
                return (.lamp(spec), box.foot, box.size, spec.kind.title)
            }
            // Where it meets the ceiling, the wall or the floor stays put.
            let box = spec.box(at: held.anchor(bounds.0, bounds.1), size: size)
            return (.lamp(spec), box.foot, box.size, spec.kind.title)
        }
    }

    /// A part drawn as something grown in its box, new or changed. `make`
    /// is handed the part it changes, if any, and its box, and answers what
    /// it is, where its foot's middle stands, its size and what to call it.
    private func modelGrowth(_ layerID: UUID?, part said: String?, group: String?, word: String, reshapes: Bool,
                             frame: CGRect?, name: String?,
                             make: (ModelerPart?, (Vec3, Vec3)?) throws -> (ModelerGrowth, Vec3, Vec3, String)) throws
        -> (UUID, UUID, ModelerBody) {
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
        func put(_ growth: ModelerGrowth, in part: inout ModelerPart) {
            switch growth {
            case .plant(let s): part.plant = s
            case .lamp(let s): part.lamp = s
            }
        }
        let tree = modeled?.partTree ?? ModelerPartTree()
        if let said, let found = UUID(uuidString: said).flatMap({ tree.node($0) }) ?? tree.node(named: said),
           var next = modeled {
            // Said again: what is said changes, the rest stays.
            guard !found.isGroup, word == "lamp" ? found.lamp != nil : found.plant != nil else {
                throw ModelerFailure(words: "\(found.name) is not a \(word); give the \(word) a part name of its own.")
            }
            var parts = next.partTree
            var body = partBody(found) ?? ModelerBody()
            let (growth, at, size, _) = try make(found, body.bounds())
            if reshapes {
                guard found.component == nil else {
                    throw ModelerFailure(words: "\(found.name) is a copy of a component; make it unique first (arrange unique), or size the \(word) it copies.")
                }
                body = try Self.plantBox(at: at, size: size)
                let ref = keepModelerBody(body)
                _ = parts.update(found.id) { $0.body = ref; $0.place = nil }
            }
            _ = parts.update(found.id) { put(growth, in: &$0) }
            next.partTree = parts
            let id = try settleModel(existing, next, frame: frame, name: name,
                                     worn: growthDress(next, part: found.id, growth: growth))
            return (id, found.id, body)
        }
        // A new one, in a box of its own.
        let (growth, at, size, title) = try make(nil, nil)
        let body = try Self.plantBox(at: at, size: size)
        var next = modeled ?? ModeledSolid(body: keepModelerBody(ModelerBody()), colorHex: ModeledSolid.defaultColor)
        var parts = next.partTree
        var made = ModelerPart(name: said ?? parts.freshName(title), body: keepModelerBody(body))
        put(growth, in: &made)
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
                                 worn: growthDress(next, part: made.id, growth: growth))
        return (id, made.id, body)
    }

    /// The box a plant grows in, its foot's middle at `at`.
    static func plantBox(at: Vec3, size: Vec3) throws -> ModelerBody {
        var body = ModelerBody()
        do {
            try body.run(PlantSpec.boxSteps(at: at, size: size))
        } catch let failure as ModelerStepFailure {
            throw ModelerFailure(words: "its box: \(failure.words)")
        }
        return body
    }
}
