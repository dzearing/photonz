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
    /// as one undo step. Returns the layer and the body as it now is. Nothing
    /// changes when a step cannot be done.
    @discardableResult
    func modelSolid(_ layerID: UUID?, steps: [ModelerStep], colorHex: String? = nil, frame: CGRect? = nil,
                    name: String? = nil, material: NaturalMaterial?? = nil) throws -> (UUID, ModelerBody) {
        guard let document else { throw ModelerFailure(words: "no document is open.") }
        var body = ModelerBody()
        var existing: Layer?
        if let layerID {
            guard let layer = document.layer(id: layerID) else { throw ModelerFailure(words: "no layer \(layerID.uuidString).") }
            guard layer.model?.modeled != nil, let start = modeledBody(of: layer) else {
                throw ModelerFailure(words: "\(layer.name) is not a modelled solid; leave layer out to start one.")
            }
            body = start
            existing = layer
        }
        let before = body
        do {
            try body.run(steps)
        } catch let failure as ModelerStepFailure {
            throw ModelerFailure(words: "step \(failure.step): \(failure.words)")
        }
        let colour = colorHex ?? existing?.model?.modeled?.colorHex ?? ModeledSolid.defaultColor
        guard let made = PrimitiveModel.make(body, colorHex: colour) else {
            throw ModelerFailure(words: "the steps left no faces to draw.")
        }
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        let bodyRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        store.register(model: body.stored(), as: bodyRef)
        var modeled = ModeledSolid(body: bodyRef, colorHex: colour)
        // The tape measure's guides stay as the body changes under them.
        modeled.guides = existing?.model?.modeled?.guides
        let light = document.light ?? SceneLight()

        if let layer = existing, var model = layer.model {
            // It keeps its scale and place as it grows or shrinks.
            var box = layer.frame
            if let old = before.bounds(), let new = body.bounds() {
                box = ModelerPlacement.frame(layer.frame, from: old, to: new)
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
            let settled = model
            perform { doc in
                doc.updateLayer(id: layer.id) {
                    $0.model = settled
                    $0.content = .image(poster)
                    $0.frame = box
                    if let name, !name.isEmpty { $0.name = name }
                }
            }
            return (layer.id, body)
        }

        let box = frame.map { SolidPrimitive.box($0, aspect: Double(made.aspect)) }
            ?? Self.modelBox(aspect: made.aspect, canvas: document.canvasSize, centre: nil)
        let poster = Self.modelPoster(asset, data: made.data, box: box, canvas: document.canvasSize,
                                      light: light, store: store)
        var content = ModelContent(asset: asset, materials: made.materials)
        content.modeled = modeled
        if let material, let material { content.wear(material, on: nil) }
        let drawn = Layer.model(content, poster: poster, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "Modelled Solid",
                                frame: box)
        let layer = placedInTimeIfDrawnOnVideo(drawn)
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
        }
        selectedLayerID = layer.id
        return (layer.id, body)
    }
}
