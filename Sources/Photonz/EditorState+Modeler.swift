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
        (layer.model?.modeled?.body).flatMap(storedModelerBody)
    }

    /// Whether the model on `layer` has a sculpt anywhere in it, its parts too.
    func holdsASculpt(_ layer: Layer) -> Bool {
        guard let modeled = layer.model?.modeled else { return false }
        return !(assembledModel(modeled).body.sculpts ?? [:]).isEmpty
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
        let shells = body.takeExtracted()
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
        if !shells.isEmpty { next.partTree = adding(shells, to: next.partTree) }
        // A brush stroke changes no surface's name and no other part: its
        // picture and file wait until someone looks.
        if let existing, let was = existing.model?.modeled, steps.allSatisfy(\.isBrushed), !next.hasShapeKeys, dress == nil {
            landStroke(existing, from: was, to: next)
            return (existing.id, body)
        }
        let layer = try settleModel(existing, next, frame: frame, name: name, material: material, dress: dress)
        return (layer, body)
    }

    /// Runs `steps`, which change how a model is worked on and not what it is
    /// (symmetry on clay), on the body being worked on. No undo step, and what
    /// was done and undone stays as it is: the body changes places with the
    /// one it was wherever that stands.
    func restateModel(_ layerID: UUID, steps: [ModelerStep], part: UUID?) -> ModelerBody? {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled else { return nil }
        let node = part.flatMap { modeled.partTree.node($0) }
        guard let old = part == nil ? modeled.body : node?.body,
              var body = node.map({ partBody($0) }) ?? modeledBody(of: layer), (try? body.run(steps)) != nil,
              let kept = node.map({ try? body.unplaced(from: $0.place) }) ?? body else { return nil }
        let new = keepModelerBody(kept)
        applyOutsideHistory { doc in
            doc.updateLayer(id: layerID) {
                guard let now = $0.model?.modeled?.replacing(old, with: new) else { return }
                $0.model?.modeled = now
            }
        }
        return body
    }

    /// `tree` with what Extract lifted off a sculpt, each a part of its own.
    func adding(_ shells: [(name: String, body: ModelerBody)], to tree: ModelerPartTree) -> ModelerPartTree {
        var tree = tree
        for shell in shells {
            let name = tree.node(named: shell.name) == nil ? shell.name : tree.freshName(shell.name)
            tree.insert(ModelerPart(name: name, body: keepModelerBody(shell.body)))
        }
        return tree
    }

    /// The exact body kept in the store, by a new ref.
    func keepModelerBody(_ body: ModelerBody) -> ModelRef {
        let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
        // A sculpt of hundreds of thousands of triangles takes a tenth of a
        // second and more to pack: written behind the view, not before it.
        if body.sculpts != nil {
            store.register(model: ref, soon: true) { body.stored() }
        } else {
            store.register(model: body.stored(), as: ref)
        }
        modelerBodies.keep(body, as: ref)
        return ref
    }

    /// A stroke laid on a sculpt of `layer`, one undo step. The model's file
    /// is made when something first draws, saves or renders it, and its
    /// picture once the modelling view has rested, or closed: neither is seen
    /// while that is up, and on a big sculpt they take a second a stroke.
    private func landStroke(_ layer: Layer, from was: ModeledSolid, to modeled: ModeledSolid) {
        guard var model = layer.model else { return }
        var modeled = modeled
        let split = !modeled.partTree.isEmpty
        modeled.partNodes = split ? true : nil
        let kept = modeled, store = store
        let asset = ModelRef(fileExtension: model.asset.fileExtension)
        store.register(model: asset, soon: false) { [weak store] in
            guard let store else { return nil }
            let read: (ModelRef) -> ModelerBody? = { store.modelData(for: $0).flatMap(ModelerBody.init(stored:)) }
            let assembly = ModelerAssembly(loose: read(kept.body), tree: kept.partTree, leaving: [], bodies: read)
            let made = split ? PrimitiveModel.make(assembly, colorHex: kept.colorHex)
                : PrimitiveModel.make(assembly.body, colorHex: kept.colorHex)
            return (made ?? PrimitiveModel.empty())?.data
        }
        let standing = model.frameBeforeDaylight ?? layer.frame
        var box = standing
        if let old = assembledModel(was).body.bounds(), let new = assembledModel(kept).body.bounds() {
            box = ModelerPlacement.frame(standing, from: old, to: new, turned: layer)
            if modelBegunHere == layer.id { box = ModelerPlacement.fitted(box, bounds: new, in: document?.canvasSize ?? .zero) }
        }
        model.asset = asset
        model.modeled = kept
        let placed = model.settled(in: box, shown: layer.frame, isPlace: document?.hasDaylight == true)
        let settled = model
        // The picture it had stands in until its own is drawn.
        var poster: ImageRef?
        if case .image(let ref) = layer.content, let picture = store.image(for: ref) { poster = store.register(picture) }
        canvasRests = poster != nil && modeler != nil
        // The sculpt and its view in this pass, the panel in the next: in one
        // they held the window 14 ms as each stroke came to rest.
        catchUpOnTheNextPass()
        perform { doc in
            doc.updateLayer(id: layer.id) {
                $0.model = settled
                if let poster { $0.content = .image(poster) }
                $0.frame = placed
            }
        }
        if let poster {
            modelerBodies.drawPoster(after: .seconds(1.2)) { [weak self] in
                guard let modeler = self?.modeler else { return true }
                return modeler.lastWorked.duration(to: .now) > .seconds(3)
            } draw: { [weak self] in
                guard let self else { return }
                // The canvas first: SceneKit draws one at a time, and it is
                // what is looked at once the modelling view has closed.
                if canvasRests {
                    canvasRests = false
                    rerender()
                }
                drawStrokePoster(asset, as: poster, box: placed)
            }
        }
    }

    /// The picture of a stroked sculpt, drawn off the main thread into the
    /// one standing in for it.
    private func drawStrokePoster(_ asset: ModelRef, as poster: ImageRef, box: CGRect) {
        guard let document else { return }
        let store = store, canvas = document.canvasSize, light = document.light ?? SceneLight()
        Task.detached(priority: .utility) {
            guard let data = store.modelData(for: asset) else { return }
            let shot = ModelRenderer.Shot(region: box, box: box, pixelSize: box.size, pose: ModelPose(),
                                          view: ModelView(projection: Projection3D(camera: nil, canvas: canvas), depth: 0),
                                          light: light, screens: [:])
            guard let drawn = ModelRenderer.shared.draw(asset, data: data, shot: shot),
                  let picture = CIContext().createCGImage(drawn, from: drawn.extent) else { return }
            store.register(picture, as: poster)
        }
    }

    /// A part's body where it stands (a component's copy placed).
    func partBody(_ part: ModelerPart) -> ModelerBody? {
        part.body.flatMap(storedModelerBody).flatMap { try? $0.placed(at: part.place) }
    }

    /// A stored body by ref.
    func storedModelerBody(_ ref: ModelRef) -> ModelerBody? {
        if let kept = modelerBodies.body(ref) { return kept }
        let read = store.modelData(for: ref).flatMap(ModelerBody.init(stored:))
        if let read { modelerBodies.keep(read, as: ref) }
        return read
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
        // Finishes and keys stay on their own parts as the list changes.
        var existing = existing
        var modeled = existing?.model?.followingParts(into: modeled) ?? modeled
        if let dress, let refusal = (existing?.model ?? ModelContent(asset: modeled.body)).patternRefusal(for: dress) {
            throw ModelerFailure(words: refusal)
        }
        let assembly = assembledModel(modeled)
        let whole = assembly.body
        // A model with parts is written a node per part, so keys can move
        // one part and leave the rest (`ModelerPartKeys.swift`).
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
            let standing = model.frameBeforeDaylight ?? layer.frame
            var box = standing
            if let was = model.modeled, let new = whole.bounds() {
                if let old = assembledModel(was).body.bounds() {
                    box = ModelerPlacement.frame(standing, from: old, to: new, turned: layer)
                } else {
                    // Drawn on again after it was emptied: a new model's box.
                    box = Self.modelBox(aspect: made.aspect, canvas: document.canvasSize,
                                        centre: CGPoint(x: standing.midX, y: standing.midY))
                }
            }
            if modelBegunHere == layer.id, let new = whole.bounds() {
                box = ModelerPlacement.fitted(box, bounds: new, in: document.canvasSize)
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
            let placed = model.settled(in: box, shown: layer.frame, isPlace: document.hasDaylight)
            let settled = model
            perform { doc in
                doc.updateLayer(id: layer.id) {
                    $0.model = settled
                    $0.content = .image(poster)
                    $0.frame = placed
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
        let drawn = Layer.model(content, poster: poster, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? ModelerDoor.layerName,
                                frame: box)
        let layer = placedInTimeIfDrawnOnVideo(drawn)
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
            $0.openLonePlace()
        }
        selectedLayerID = layer.id
        if modeler != nil { modelBegunHere = layer.id }
        return layer.id
    }
}

/// The bodies read or written last, so a stroke on one big sculpt does not
/// read every part back from its bytes; and the wait before a stroked
/// sculpt's picture is drawn again.
@MainActor
final class ModelerBodyMemo {
    private var kept: [(ref: UUID, body: ModelerBody)] = []
    private var poster: Task<Void, Never>?
    private var draw: (@MainActor () -> Void)?
    private static let most = 24
    /// What the surfaces of the model last shown in the panel read as.
    var labels: (asset: ModelRef, parts: [String], labels: [String: String])?

    func body(_ ref: ModelRef) -> ModelerBody? { kept.last { $0.ref == ref.id }?.body }

    func keep(_ body: ModelerBody, as ref: ModelRef) {
        kept.append((ref.id, body))
        if kept.count > Self.most { kept.removeFirst(kept.count - Self.most) }
    }

    func forget() {
        kept = []
        labels = nil
        poster?.cancel()
        draw = nil
    }

    /// `draw`, `wait` from now or as soon after as `isResting`. SceneKit holds
    /// one lock over every scene: a picture of millions of triangles drawn on
    /// any thread stops the view under the hand for some frames.
    func drawPoster(after wait: Duration, when isResting: @escaping @MainActor () -> Bool, draw: @escaping @MainActor () -> Void) {
        poster?.cancel()
        self.draw = draw
        poster = Task { @MainActor in
            try? await Task.sleep(for: wait)
            while !Task.isCancelled, !isResting() { try? await Task.sleep(for: .seconds(0.5)) }
            if !Task.isCancelled { self.drawPosterNow() }
        }
    }

    /// The rest is over: the modelling view closed.
    func drawPosterNow() {
        poster?.cancel()
        let draw = draw
        self.draw = nil
        draw?()
    }
}
