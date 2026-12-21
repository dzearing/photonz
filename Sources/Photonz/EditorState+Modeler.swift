import AppKit
import PhotonzCore
import PhotonzRender

// MARK: - A solid drawn and push-pulled, on a model layer
//
// model_solid's work in the running app (`AgentModeler.swift`): steps done to
// a new modelled solid or to one already on a layer, as one undo step. The
// exact body is kept in the store behind a ref (`ModeledSolid.body`) and its
// triangles become the layer's model file, so it is drawn, lit, dressed and
// saved exactly as a solid made from numbers is. The layer's box follows the
// body as it grows (`ModelerPlacement`), so it keeps its scale and place.

extension EditorState {

    /// Why model_solid did nothing.
    struct ModelerFailure: Error {
        var words: String
    }

    /// The exact body behind a modelled layer, read from the store.
    func modeledBody(of layer: Layer) -> ModelerBody? {
        guard let ref = layer.model?.modeled?.body, let data = store.modelData(for: ref) else { return nil }
        return ModelerBody(stored: data)
    }

    /// The way a face of the modelled `layer` looks, a part's face too, for a
    /// pattern set on it to be turned about.
    func patternFacing(of surface: String, on layer: Layer) -> Vec3? {
        guard let modeled = layer.model?.modeled else { return nil }
        return modeled.partTree.patternFacing(of: surface, loose: modeledBody(of: layer)) { partBody($0) }
    }

    /// The tape measure's guides on `layerID`'s modelled solid, as one undo
    /// step (`ModelerGuides.swift`). False when it is no modelled solid.
    @discardableResult
    func setModelerGuides(_ layerID: UUID, _ guides: [ModelerGuide]) -> Bool {
        guard let layer = document?.layer(id: layerID), layer.model?.modeled != nil else { return false }
        let kept = guides.isEmpty ? nil : guides
        guard layer.model?.modeled?.guides != kept else { return true }
        perform { doc in
            doc.updateLayer(id: layerID) { $0.model?.modeled?.guides = kept }
        }
        return true
    }

    /// Does `steps` to `layerID`'s modelled solid, or to a new one when nil,
    /// as one undo step. With `part`, the steps work on that part's own body
    /// (`ModelerParts.swift`), where it stands, and nothing else changes.
    /// Returns the layer and the body worked on as it now is. Nothing
    /// changes when a step cannot be done.
    @discardableResult
    func modelSolid(_ layerID: UUID?, steps: [ModelerStep], colorHex: String? = nil, frame: CGRect? = nil,
                    name: String? = nil, material: NaturalMaterial?? = nil,
                    dress: AgentModelerCall? = nil, part: UUID? = nil) throws -> (UUID, ModelerBody) {
        guard let document else { throw ModelerFailure(words: "no document is open.") }
        var body = ModelerBody()
        var existing: Layer?
        var modeled: ModeledSolid?
        if let layerID {
            guard let layer = document.layer(id: layerID) else { throw ModelerFailure(words: "no layer \(layerID.uuidString).") }
            guard let kept = layer.model?.modeled, let start = modeledBody(of: layer) else {
                throw ModelerFailure(words: "\(layer.name) is not a modelled solid; leave layer out to start one.")
            }
            body = start
            existing = layer
            modeled = kept
        }
        var editing: ModelerPart?
        if let part {
            guard let modeled, let node = modeled.partTree.node(part), !node.isGroup else {
                throw ModelerFailure(words: "no part \(part.uuidString) in this model.")
            }
            guard let start = partBody(node) else { throw ModelerFailure(words: "\(node.name) could not be read.") }
            body = start
            editing = node
        }
        do {
            try body.run(steps)
        } catch let failure as ModelerStepFailure {
            throw ModelerFailure(words: "step \(failure.step): \(failure.words)")
        }
        let colour = colorHex ?? modeled?.colorHex ?? ModeledSolid.defaultColor
        var next = modeled ?? ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension), colorHex: colour)
        next.colorHex = colour
        if let editing {
            let kept = try body.unplaced(from: editing.place)
            let ref = keepModelerBody(kept)
            var tree = next.partTree
            if let component = editing.component { tree.setComponentBody(component, to: ref) }
            else { tree.update(editing.id) { $0.body = ref } }
            next.partTree = tree
        } else {
            next.body = keepModelerBody(body)
        }
        let layer = try settleModel(existing, next, frame: frame, name: name, material: material, dress: dress)
        return (layer, body)
    }

    /// The exact body kept in the store, by a new ref.
    func keepModelerBody(_ body: ModelerBody) -> ModelRef {
        let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
        store.register(model: body.stored(), as: ref)
        return ref
    }

    /// A part's body where it stands (a component's copy placed).
    func partBody(_ part: ModelerPart) -> ModelerBody? {
        guard let ref = part.body, let data = store.modelData(for: ref), let body = ModelerBody(stored: data) else { return nil }
        return try? body.placed(at: part.place)
    }

    /// A stored body by ref.
    func storedModelerBody(_ ref: ModelRef) -> ModelerBody? {
        store.modelData(for: ref).flatMap(ModelerBody.init(stored:))
    }

    /// The whole model as drawn: its loose body and every shown part.
    func assembledModel(_ modeled: ModeledSolid, leavingOut: UUID? = nil, loose: Bool = true,
                        leaving: Set<UUID> = []) -> ModelerAssembly {
        ModelerAssembly(loose: loose ? storedModelerBody(modeled.body) : nil, tree: modeled.partTree,
                        leaving: leaving.union(leavingOut.map { [$0] } ?? [])) { storedModelerBody($0) }
    }

    /// Writes `modeled` to `existing` (or a new layer when nil) as one undo
    /// step: its picture and file made again from the loose body and every
    /// shown part, the layer's box following the model as it grows so it
    /// keeps its scale and place. `dress` lays a model_solid call's
    /// material and pattern on it in the same step. Returns the layer's id.
    @discardableResult
    func settleModel(_ existing: Layer?, _ modeled: ModeledSolid, frame: CGRect? = nil, name: String? = nil,
                     material: NaturalMaterial?? = nil, dress: AgentModelerCall? = nil,
                     worn: [ModelWorn] = []) throws -> UUID {
        guard let document else { throw ModelerFailure(words: "no document is open.") }
        if let dress, let refusal = (existing?.model ?? ModelContent(asset: modeled.body)).patternRefusal(for: dress) {
            throw ModelerFailure(words: refusal)
        }
        let assembly = assembledModel(modeled)
        let whole = assembly.body
        // A model with parts is written a node per part, so keys can move
        // one part and leave the rest (`ModelerPartKeys.swift`).
        var modeled = modeled
        let split = !modeled.partTree.isEmpty || modeled.hasShapeKeys
        modeled.partNodes = split ? true : nil
        // A model already on the picture can be emptied (its last face
        // deleted): its layer stays, drawing nothing, to be drawn on again.
        guard let made = (split ? PrimitiveModel.make(assembly, colorHex: modeled.colorHex)
                : PrimitiveModel.make(whole, colorHex: modeled.colorHex))
                ?? (existing == nil ? nil : PrimitiveModel.empty()) else {
            let curves = whole.paths?.isEmpty == false && whole.skins == nil
            throw ModelerFailure(words: curves ? "curves alone have nothing to draw: add a surface through them in the same call."
                                              : "the steps left no faces to draw.")
        }
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        let light = document.light ?? SceneLight()

        if let layer = existing, var model = layer.model {
            // It keeps its scale and place as it grows or shrinks.
            var box = layer.frame
            if let was = model.modeled, let new = whole.bounds() {
                if let old = assembledModel(was).body.bounds() {
                    box = ModelerPlacement.frame(layer.frame, from: old, to: new)
                } else {
                    // Drawn on again after it was emptied: a new model's box.
                    box = Self.modelBox(aspect: made.aspect, canvas: document.canvasSize,
                                        centre: CGPoint(x: layer.frame.midX, y: layer.frame.midY))
                }
            }
            let poster = Self.modelPoster(asset, data: made.data, box: box, canvas: document.canvasSize,
                                          light: light, store: store)
            model.asset = asset
            model.modeled = modeled
            model.worn = model.worn?.filter { $0.surface.map(made.materials.contains) ?? true }
            model.screens = model.screens?.filter { made.materials.contains($0.material) }
            if model.screens?.isEmpty == true { model.screens = nil }
            model.materials = made.materials
            if let material { model.wear(material, on: nil) }
            if let dress { model.dress(dress) }
            model.wear(worn)
            let settled = model
            perform { doc in
                doc.updateLayer(id: layer.id) {
                    $0.model = settled
                    $0.content = .image(poster)
                    $0.frame = box
                    if let name, !name.isEmpty { $0.name = name }
                }
            }
            return layer.id
        }

        let box = frame.map { SolidPrimitive.box($0, aspect: Double(made.aspect)) }
            ?? Self.modelBox(aspect: made.aspect, canvas: document.canvasSize, centre: nil)
        let poster = Self.modelPoster(asset, data: made.data, box: box, canvas: document.canvasSize,
                                      light: light, store: store)
        var content = ModelContent(asset: asset, materials: made.materials)
        content.modeled = modeled
        if let material, let material { content.wear(material, on: nil) }
        if let dress { content.dress(dress) }
        content.wear(worn)
        let drawn = Layer.model(content, poster: poster, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "Modelled Solid",
                                frame: box)
        let layer = placedInTimeIfDrawnOnVideo(drawn)
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
        }
        selectedLayerID = layer.id
        return layer.id
    }
}
