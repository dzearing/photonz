import AppKit
import PhotonzCore

/// What add_model and set_model do in the running app (`AgentModel.swift`):
/// Layer > New 3D Layer from File… with the file named, and a surface of a
/// model shown a picture or a clip. Each lands as one step to undo.
@MainActor
enum AgentModelWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ request: AgentRequest) throws -> Answer {
        switch request {
        case .addModel(let id, let call):
            return try addModel(AgentDocuments.editor(id).get(), call)
        case .addSolid(let id, let call):
            return try addSolid(AgentDocuments.editor(id).get(), call)
        case .modelSolid(let id, let call):
            return try modelSolid(AgentDocuments.editor(id).get(), call)
        case .setModel(let id, let call):
            return try setModel(AgentDocuments.editor(id).get(), call)
        case .extrude(let id, let call):
            return try extrude(AgentDocuments.editor(id).get(), call)
        case .setDevice(let id, let call):
            return try setDevice(AgentDocuments.editor(id).get(), call)
        case .setBlueprint(let id, let call):
            return try setBlueprint(AgentDocuments.editor(id).get(), call)
        case .keyPart(let id, let call):
            return try keyPart(AgentDocuments.editor(id).get(), call)
        case .keyShape(let id, let call):
            return try keyShape(AgentDocuments.editor(id).get(), call)
        default:
            throw Failure("not a model request")
        }
    }

    /// key_part: one part or group of a modelled solid keyed on the
    /// timeline (`AgentPartKeys.swift`), as one undo step.
    private static func keyPart(_ editor: EditorState, _ call: AgentKeyPart) throws -> Answer {
        guard editor.document != nil else { throw Failure("key_part: no document is open.") }
        // A model file made before parts could be keyed is written again
        // with a node per part, so the keys move that part alone.
        if let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id),
           let modeled = layer.model?.modeled, !modeled.partTree.isEmpty, modeled.partNodes != true {
            _ = try? editor.settleModel(layer, modeled)
        }
        guard var changed = editor.document else { throw Failure("key_part: no document is open.") }
        let answer: AgentPartKeysSet
        switch changed.agentKeyPart(call, bounds: { editor.modelRowBounds($0) }) {
        case .success(let made): answer = made
        case .failure(let refused): throw Failure(refused.message)
        }
        if changed.isKeyedPicture, !editor.isKeyedPicture { editor.beginPictureLap() }
        editor.asOneUndoStep { editor.perform { $0 = changed } }
        if let id = UUID(uuidString: call.layer) { editor.selectLayer(id) }
        return .json(answer)
    }

    /// key_shape: a number that made a modelled solid's shape keyed on the
    /// timeline (`AgentShapeKeys.swift`), as one undo step.
    private static func keyShape(_ editor: EditorState, _ call: AgentKeyShape) throws -> Answer {
        guard var changed = editor.document else { throw Failure("key_shape: no document is open.") }
        let answer: AgentShapeKeysSet
        switch changed.agentKeyShape(call, body: { modeled, part in
            part.map { editor.partBody($0) } ?? editor.storedModelerBody(modeled.body)
        }) {
        case .success(let made): answer = made
        case .failure(let refused): throw Failure(refused.message)
        }
        if changed.isKeyedPicture, !editor.isKeyedPicture { editor.beginPictureLap() }
        editor.asOneUndoStep {
            editor.perform { $0 = changed }
            // A model file of one node is written again a node per part, so
            // a frame remakes only the part whose face is keyed.
            if let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id),
               let modeled = layer.model?.modeled, modeled.partNodes != true {
                _ = try? editor.settleModel(layer, modeled)
            }
        }
        if let id = UUID(uuidString: call.layer) { editor.selectLayer(id) }
        return .json(answer)
    }

    private static func addModel(_ editor: EditorState, _ call: AgentModelCall) throws -> Answer {
        let url = URL(fileURLWithPath: (call.path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("add_model: there is no file at \(call.path).")
        }
        guard editor.document != nil else { throw Failure("add_model: no document is open.") }
        let centre = call.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
        guard let id = editor.addModel(from: url, centredAt: centre, frame: call.frame, name: call.name),
              let layer = editor.document?.layer(id: id) else {
            throw Failure("add_model: the Mac could not read \(url.lastPathComponent) as a model.")
        }
        return .json(Added(layer: id.uuidString, name: layer.name,
                           frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                         width: Double(layer.frame.width), height: Double(layer.frame.height)),
                           surfaces: layer.model?.materials ?? []))
    }

    private static func addSolid(_ editor: EditorState, _ call: AgentSolidCall) throws -> Answer {
        guard let document = editor.document else { throw Failure("add_solid: no document is open.") }
        var id: UUID
        if let said = call.layer {
            guard let found = UUID(uuidString: said), let layer = document.layer(id: found) else {
                throw Failure("add_solid: no layer \(said); read_document lists them.")
            }
            guard let start = layer.model?.primitive, let solid = call.solid(over: start) else {
                throw Failure("add_solid: \(layer.name) is not a solid made from numbers; give kind to add one.")
            }
            guard editor.reshapeSolid(found, to: solid) else {
                throw Failure("add_solid: the Mac could not make \(layer.name) again.")
            }
            id = found
            if let frame = call.frame, let solidAspect = editor.document?.layer(id: found)?.frame,
               solidAspect.height > 0 {
                let box = SolidPrimitive.box(frame, aspect: Double(solidAspect.width / solidAspect.height))
                editor.perform { $0.updateLayer(id: found) { $0.frame = box } }
            }
            if let material = call.material { editor.perform { doc in doc.updateLayer(id: found) { $0.model?.wear(material, on: nil) } } }
            if let name = call.name, !name.isEmpty { editor.perform { $0.updateLayer(id: found) { $0.name = name } } }
        } else {
            guard let solid = call.solid(over: nil) else { throw Failure("add_solid: say kind.") }
            let centre = call.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
            var time: LayerTime?
            if !call.placement.isEmpty {
                guard document.hasTime else {
                    throw Failure("add_solid: seconds and lengthSeconds are for a video; \(AgentWork.title(of: editor)) is a picture.")
                }
                switch document.agentDrawnSpan(call.placement, playheadMS: editor.documentTimeMS) {
                case .failure(let error): throw Failure("add_solid: \(error.message)")
                case .success(let span): time = span
                }
            }
            guard let made = editor.addSolid(solid, centredAt: centre, frame: call.frame, material: call.material,
                                             name: call.name, time: time) else {
                throw Failure("add_solid: the Mac could not make a \(solid.kind.title).")
            }
            id = made
        }
        // Its glow from within: the solid's Glow, and a cycle as keys.
        if let glow = call.glow {
            var probe = try AgentWork.document(of: editor)
            if case .failure(let error) = probe.agentGlow(glow, on: id) { throw Failure(error.message) }
            if probe != editor.document { editor.perform { doc in _ = doc.agentGlow(glow, on: id) } }
        }
        guard let layer = editor.document?.layer(id: id), let model = AgentDocumentRead.model(of: layer) else {
            throw Failure("add_solid: the layer went away.")
        }
        return .json(Solid(layer: id.uuidString, name: layer.name,
                           frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                         width: Double(layer.frame.width),
                                                         height: Double(layer.frame.height)),
                           model: model))
    }

    private static func modelSolid(_ editor: EditorState, _ call: AgentModelerCall) throws -> Answer {
        guard let document = editor.document else { throw Failure("model_solid: no document is open.") }
        var target: UUID?
        if let said = call.layer {
            guard let found = UUID(uuidString: said), document.layer(id: found) != nil else {
                throw Failure("model_solid: no layer \(said); read_document lists them.")
            }
            target = found
        }
        var call = call
        try call.readTextures { from in
            if let id = UUID(uuidString: from) {
                guard document.layer(id: id) != nil else { throw Failure("model_solid: texture: no layer \(from); read_document lists them.") }
                guard let made = editor.sculptTexture(layer: id) else { throw Failure("model_solid: texture: layer \(from) is all one shade, so there is nothing to press.") }
                return made
            }
            let url = URL(fileURLWithPath: (from as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw Failure("model_solid: texture: there is no layer or file \(from).") }
            guard let made = EditorState.sculptTexture(file: url) else { throw Failure("model_solid: texture: \(url.lastPathComponent) is no picture, or is all one shade.") }
            return made
        }
        var id: UUID
        var body: ModelerBody
        var part: UUID?
        let before = editor.document
        // What the steps are run on: the part or the loose solid named, or nothing yet.
        let worked: ModelerBody = target.flatMap { document.layer(id: $0) }.flatMap { layer in
            guard let said = call.part else { return editor.modeledBody(of: layer) }
            let tree = layer.model?.modeled?.partTree
            return (UUID(uuidString: said).flatMap { tree?.node($0) } ?? tree?.node(named: said)).flatMap { editor.partBody($0) }
        } ?? ModelerBody()
        do {
            if let plant = call.plant {
                (id, part, body) = try editor.modelPlant(target, part: call.part, group: call.group, plant: plant,
                                                         frame: call.frame, name: call.name)
            } else if let lamp = call.lamp {
                (id, part, body) = try editor.modelLamp(target, part: call.part, group: call.group, lamp: lamp,
                                                        frame: call.frame, name: call.name)
            } else if call.steps.isEmpty {
                // Only arranging parts: the model as it stands.
                guard let target, let layer = document.layer(id: target), layer.model?.modeled != nil,
                      let loose = editor.modeledBody(of: layer) else {
                    throw EditorState.ModelerFailure(words: "arrange works on a modelled solid; layer is its id.")
                }
                (id, body) = (target, loose)
            } else if let said = call.part {
                (id, part, body) = try editor.modelSolidPart(target, part: said, group: call.group, steps: call.steps,
                                                             colorHex: call.colorHex, frame: call.frame,
                                                             name: call.name, material: call.material, dress: call)
            } else {
                (id, body) = try editor.modelSolid(target, steps: call.steps, colorHex: call.colorHex, frame: call.frame,
                                                   name: call.name, material: call.material, dress: call)
            }
            if !call.arrange.isEmpty {
                try editor.arrangeModelParts(id, call.arrange)
                if let part, let layer = editor.document?.layer(id: id),
                   let node = layer.model?.modeled?.partTree.node(part), let now = editor.partBody(node) {
                    body = now
                }
            }
        } catch let failure as EditorState.ModelerFailure {
            // Steps that landed before an arrange that could not be done are
            // taken back: all of the call or none.
            if editor.document != before { editor.undo() }
            throw Failure("model_solid: \(failure.words) Nothing was changed.")
        }
        guard let layer = editor.document?.layer(id: id) else { throw Failure("model_solid: the layer went away.") }
        let held = worked.heldCorners(call.steps)
        let tree = layer.model?.modeled?.partTree ?? ModelerPartTree()
        return .json(Modeled(layer: id.uuidString, name: layer.name,
                             frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                           width: Double(layer.frame.width),
                                                           height: Double(layer.frame.height)),
                             part: part.flatMap { tree.node($0)?.name },
                             body: ModelerRead(body),
                             parts: tree.isEmpty ? nil : PartRead.list(tree, editor: editor),
                             held: held.isEmpty ? nil : held))
    }

    /// A model's parts as an agent reads them: name, the group round it,
    /// shown or hidden, and the component it is a copy of.
    struct PartRead: Encodable {
        var id: String
        var name: String
        var group: String?
        var hidden: Bool?
        var component: String?
        /// A plant grown in it: its kind, season and seed.
        var plant: PlantRead?
        var lamp: LampRead?
        /// Where it stands and how much it holds, so a part moved or copied
        /// by arrange is measured without being read whole.
        var bounds: ModelerRead.Bounds?
        var volume: Double?

        @MainActor
        static func list(_ tree: ModelerPartTree, editor: EditorState) -> [PartRead] {
            tree.parts.map { p in
                // Only these two of each: the whole read measures every face,
                // and every edge of a sculpt of millions.
                let body = editor.partBody(p)
                return PartRead(id: p.id.uuidString, name: p.name, group: tree.parent(of: p.id)?.name,
                                hidden: tree.isShown(p.id) ? nil : true, component: p.component?.uuidString,
                                plant: p.plant.map(PlantRead.init), lamp: p.lamp.map(LampRead.init),
                                bounds: body.map(ModelerRead.Bounds.init(of:)), volume: body.map { ($0.volume() * 1e9).rounded() / 1e9 })
            }
        }
    }

    /// A lamp part as an agent reads it.
    struct LampRead: Encodable {
        var kind: String
        var lumens: Double
        var kelvin: Double
        /// Percent of full: 0 off.
        var light: Double
        var facing: Double?
        var up: Bool?

        init(_ spec: LampSpec) {
            kind = spec.kind.rawValue
            lumens = spec.lumens
            kelvin = spec.kelvin
            light = (spec.level * 1000).rounded() / 10
            facing = spec.kind.faces ? spec.facing : nil
            up = spec.kind == .strip && spec.up ? true : nil
        }
    }

    /// A plant part as an agent reads it.
    struct PlantRead: Encodable {
        var kind: String
        var season: String
        var seed: Int
        var clip: String?
        /// How hard the wind blows on it when the scene plays.
        var wind: Double

        init(_ spec: PlantSpec) {
            kind = spec.kind.rawValue
            season = spec.seasonNow.rawValue
            seed = spec.seed
            clip = spec.clip?.rawValue
            wind = spec.windNow
        }
    }

    /// set_blueprint: a picture added to a flat view, or a blueprint sized,
    /// moved, faded, locked or taken away, one undo step; the answer is the
    /// document's blueprints.
    private static func setBlueprint(_ editor: EditorState, _ call: AgentBlueprintCall) throws -> Answer {
        guard editor.document != nil else { throw Failure("set_blueprint: no document is open.") }
        // What the call changes, applied to a blueprint as it stands.
        let change: (inout ModelerBlueprint) -> Void = { b in
            if let view = call.view, view != b.view {
                b.view = view
                b = b.moved(by: .zero)
            }
            if let m = call.measure, let sized = b.sized(from: m.from, to: m.to, distance: m.distance) { b = sized }
            if let w = call.width { b = b.withWidth(w) }
            if let c = call.center { b.centre = c }
            if let by = call.move { b = b.moved(by: by) }
            if let o = call.opacity { b.setOpacity(o) }
            if let l = call.locked { b.locked = l }
            if let p = call.perspective { b.inPerspective = p }
            if let t = call.turn { b.quarterTurns = ((b.quarterTurns + t) % 4 + 4) % 4 }
            if let f = call.flipped { b.flipped = f }
        }
        if let path = call.path {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw Failure("set_blueprint: there is no file at \(path).")
            }
            let view = call.view ?? .front
            // Where a person's drop on that view lands: a viewport looking
            // from it, else the view's own start.
            let shown = editor.modeler.flatMap { m in
                (0..<ModelerViewSettings.paneCount).map { m.camera(of: $0) }.first { $0.standardView == view }
            }
            let looking = shown ?? ModelerCamera.start.looking(from: view)
            do {
                // The add and everything else the call says, one undo step.
                try editor.addBlueprint(from: url) { ref, name in
                    var b = ModelerBlueprint.placed(ref, name: name, camera: looking, in: CGSize(width: 1000, height: 800))
                    change(&b)
                    return b
                }
            } catch let failure as EditorState.BlueprintFailure {
                throw Failure("set_blueprint: \(failure.words)")
            }
        } else if let said = call.blueprint {
            guard let id = UUID(uuidString: said), editor.document?.blueprint(id: id) != nil else {
                throw Failure("set_blueprint: no blueprint \(said); call with nothing else to list them.")
            }
            if call.remove {
                editor.removeBlueprint(id)
            } else {
                editor.changeBlueprint(id, change)
            }
        }
        return .json(Blueprints(blueprints: (editor.document?.blueprints ?? []).map(AgentBlueprintRead.init)))
    }

    private struct Blueprints: Encodable {
        var blueprints: [AgentBlueprintRead]
    }

    private struct Modeled: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        /// The part the steps worked on; nil for the loose body.
        var part: String?
        var body: ModelerRead
        var parts: [PartRead]?
        /// Offsets whose corners were asked for rounder than fit.
        var held: [String]?
    }

    private struct Solid: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        var model: AgentDocumentRead.ModelRead
    }

    private static func setModel(_ editor: EditorState, _ said: AgentModelScreenCall) throws -> Answer {
        var call = said
        // A pattern set on one face of a modelled solid is turned about
        // that face.
        if call.touchesPattern, call.facing == nil, let surface = call.surface, let id = UUID(uuidString: call.layer),
           let layer = editor.document?.layer(id: id) {
            call.facing = editor.patternFacing(of: surface, on: layer)
        }
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetModel(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetModel(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id),
              let model = AgentDocumentRead.model(of: layer) else {
            throw Failure("set_model: the layer went away.")
        }
        return .json(model)
    }

    private static func extrude(_ editor: EditorState, _ call: AgentExtrudeCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentExtrude(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentExtrude(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id) else {
            throw Failure("extrude: the layer went away.")
        }
        return .json(Extruded(layer: id.uuidString, name: layer.name, solid: AgentDocumentRead.solid(of: layer)))
    }

    private static func setDevice(_ editor: EditorState, _ call: AgentDeviceCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetDevice(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetDevice(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id) else {
            throw Failure("set_device: the layer went away.")
        }
        return .json(InDevice(layer: id.uuidString, name: layer.name,
                              frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                            width: Double(layer.frame.width),
                                                            height: Double(layer.frame.height)),
                              device: AgentDocumentRead.device(of: layer)))
    }

    private struct InDevice: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        /// Nil once it is out of its device.
        var device: AgentDocumentRead.DeviceRead?
    }

    private struct Extruded: Encodable {
        var layer: String
        var name: String
        /// Nil once it is flat again.
        var solid: AgentDocumentRead.SolidRead?
    }

    private struct Added: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        var surfaces: [String]
    }
}
