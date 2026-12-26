import AppKit
import CoreImage
import PhotonzCore
import PhotonzRender
import UniformTypeIdentifiers

/// 3D models as layers (`ModelLayer.swift`): Layer > New 3D Layer from File…,
/// a model file dropped on the canvas, and add_model for an agent all land
/// here.
extension EditorState {

    /// The files the Open panel offers: the kinds `ModelFileKind` reads.
    static var modelTypes: [UTType] {
        ModelFileKind.opened.sorted().compactMap { UTType(filenameExtension: $0) }
    }

    /// Layer > New 3D Layer from File…: pick a model, it lands in the middle.
    func addModelFromPanel() {
        guard document != nil else { return }
        #if PHOTONZ_PLAYTEST
        // A walk cannot click inside an Open panel: it names the file instead.
        if let picked = playtestImportPicks?.first {
            playtestImportPicks = nil
            addModel(from: picked)
            return
        }
        if PlaytestHarness.isDrivingAWalk {
            NSLog("New 3D Layer from File… under a walk with no importPicks step before it: no Open panel shown")
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.modelTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addModel(from: url)
    }

    /// Brings `url` in as a model layer, as one undo step, and picks it.
    /// `frame` is the box it is fitted in; otherwise it is centred on `point`
    /// (the canvas's middle when nil), half the canvas's shorter side across.
    /// A document with no light gets the standard one in the same step, the
    /// way New Prop does: a model with no light falling on it reads as a
    /// sticker. Nil, with the system's beep, where the file cannot be read.
    @discardableResult
    func addModel(from url: URL, centredAt point: CGPoint? = nil, frame: CGRect? = nil,
                  name: String? = nil) -> UUID? {
        guard let document else { return nil }
        guard let imported = ModelRenderer.importFile(at: url) else {
            NSLog("Photonz could not read the model at %@", url.path)
            NSSound.beep()
            return nil
        }
        let asset = ModelRef(fileExtension: imported.fileExtension)
        store.register(model: imported.data, as: asset)
        let box = frame ?? Self.modelBox(aspect: imported.aspect, canvas: document.canvasSize, centre: point)
        let light = document.light ?? SceneLight()
        let poster = Self.modelPoster(asset, data: imported.data, box: box, canvas: document.canvasSize,
                                      light: light, store: store)
        let title = name ?? url.deletingPathExtension().lastPathComponent
        let layer = placedInTimeIfDrawnOnVideo(Layer.model(ModelContent(asset: asset, materials: imported.materials),
                                                            poster: poster, name: title, frame: box))
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
        }
        selectedLayerID = layer.id
        return layer.id
    }

    /// New 3D Shape (an agent's, and Layer's without the 3D view) and add_solid: a solid made from numbers
    /// (`SolidPrimitive`) as a model layer, as one undo step, picked. Its
    /// file is made here and kept in the store like a model brought in.
    /// `frame` is its box, else it is centred on `point` (the middle) at
    /// half the canvas's shorter side. Cloth and curtains come in velvet; a
    /// `material` given dresses the whole solid. Nil, with a beep, where the
    /// Mac cannot write the solid out.
    @discardableResult
    func addSolid(_ solid: SolidPrimitive, centredAt point: CGPoint? = nil, frame: CGRect? = nil,
                  material: NaturalMaterial?? = nil, name: String? = nil, time: LayerTime? = nil) -> UUID? {
        guard let document else { return nil }
        guard let made = PrimitiveModel.make(solid) else {
            NSLog("Photonz could not make a %@", solid.kind.title)
            NSSound.beep()
            return nil
        }
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        // A box asked for takes the solid's own shape, so it says where the
        // solid's top really is (`SolidPrimitive.box`).
        let box = frame.map { SolidPrimitive.box($0, aspect: Double(made.aspect)) }
            ?? Self.modelBox(aspect: made.aspect, canvas: document.canvasSize, centre: point)
        let light = document.light ?? SceneLight()
        let poster = Self.modelPoster(asset, data: made.data, box: box, canvas: document.canvasSize,
                                      light: light, store: store)
        var content = ModelContent(asset: asset, materials: made.materials, primitive: solid)
        let worn: NaturalMaterial? = material ?? ([.cloth, .curtain].contains(solid.kind) ? .velvet : nil)
        if let worn { content.wear(worn, on: nil) }
        var drawn = Layer.model(content, poster: poster, name: name ?? solid.kind.layerName, frame: box)
        // A span an agent said (add_solid seconds and lengthSeconds) wins
        // over the drawn layer's own.
        if document.hasTime, let time { drawn.time = time }
        let layer = placedInTimeIfDrawnOnVideo(drawn)
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
        }
        selectedLayerID = layer.id
        return layer.id
    }

    /// A solid made from numbers made again from `solid` (its colour, its
    /// proportions, what a cloth lies over), keeping its width and bottom
    /// edge, its turn and what it wears, as one undo step. False where `id` is not such a solid.
    @discardableResult
    func reshapeSolid(_ id: UUID, to solid: SolidPrimitive) -> Bool {
        guard let document, let layer = document.layer(id: id), var model = layer.model, model.primitive != nil
        else { return false }
        guard model.primitive != solid else { return true }
        guard let made = PrimitiveModel.make(solid) else { return false }
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        // As wide as it was on the same bottom edge, as tall as its new
        // proportions make it: a taller plinth grows up, not thinner.
        var box = layer.frame
        if made.aspect.isFinite, made.aspect > 0, box.width > 0 {
            let height = (box.width / made.aspect).rounded()
            box = CGRect(x: box.minX, y: box.maxY - height, width: box.width, height: height)
        }
        let poster = Self.modelPoster(asset, data: made.data, box: box, canvas: document.canvasSize,
                                      light: document.light ?? SceneLight(), store: store)
        model.asset = asset
        model.primitive = solid
        // What it wore stays on the surfaces it still has.
        let surfaces = made.materials
        model.worn = model.worn?.filter { $0.surface.map(surfaces.contains) ?? true }
        model.keepScreens(for: solid, materials: surfaces)
        model.materials = surfaces
        let settled = model
        perform { doc in
            doc.updateLayer(id: id) {
                $0.model = settled
                $0.content = .image(poster)
                $0.frame = box
            }
        }
        return true
    }

    /// The box a model lands in: half the canvas's shorter side across its
    /// longer one, its own shape, centred where it was let go.
    static func modelBox(aspect: CGFloat, canvas: CGSize, centre: CGPoint?) -> CGRect {
        let side = min(canvas.width, canvas.height) / 2
        let shape = aspect.isFinite && aspect > 0 ? aspect : 1
        let size = shape >= 1 ? CGSize(width: side, height: side / shape) : CGSize(width: side * shape, height: side)
        let middle = centre ?? CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        return CGRect(x: (middle.x - size.width / 2).rounded(), y: (middle.y - size.height / 2).rounded(),
                      width: size.width.rounded(), height: size.height.rounded())
    }

    /// The picture of the model at rest, which anything that reads pixels
    /// sees: drawn once as it lands. A clear picture where it cannot be.
    static func modelPoster(_ asset: ModelRef, data: Data, box: CGRect, canvas: CGSize, light: SceneLight,
                            store: ImageStore) -> ImageRef {
        let projection = Projection3D(camera: nil, canvas: canvas)
        let shot = ModelRenderer.Shot(region: box, box: box, pixelSize: box.size, pose: ModelPose(),
                                      view: ModelView(projection: projection, depth: 0), light: light, screens: [:])
        if let drawn = ModelRenderer.shared.draw(asset, data: data, shot: shot),
           let picture = CIContext().createCGImage(drawn, from: drawn.extent) {
            return store.register(picture)
        }
        let blank = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        return blank.map { store.register($0) } ?? ImageRef(pixelSize: CGSize(width: 8, height: 8))
    }
}

/// Words, shapes and logos extruded into solids (`LayerExtrusion.swift`):
/// Layer > New 3D Extrusion from Selected Layer, the layer's right-click
/// menu, the Model section's Depth, Bevel and Finish, and extrude for an
/// agent all land here.
extension EditorState {

    /// The one layer picked, when it is one that can be extruded.
    private var extrudableSelection: Layer? {
        guard let id = selectedLayerID, let layer = document?.layer(id: id), layer.canExtrude else { return nil }
        return layer
    }

    var canExtrudeSelectedLayer: Bool { extrudableSelection.map { $0.extrusion == nil } ?? false }

    var selectedLayerIsExtruded: Bool { extrudableSelection?.extrusion != nil }

    /// Layer > New 3D Extrusion from Selected Layer: the standard block for
    /// its size, turned a little if it was square on, the scene lit.
    func extrudeSelectedLayer() {
        guard let layer = extrudableSelection, layer.extrusion == nil else { return }
        setExtrusion(Extrusion.standard(for: layer), on: layer.id)
    }

    /// Layer > Remove 3D Extrusion: flat again, its turn left as it was.
    func removeExtrusionFromSelectedLayer() {
        guard let layer = extrudableSelection, layer.extrusion != nil else { return }
        setExtrusion(nil, on: layer.id)
    }

    /// Extrudes `id` as `extrusion`, or makes it flat with nil, as one undo
    /// step.
    func setExtrusion(_ extrusion: Extrusion?, on id: UUID) {
        guard let layer = document?.layer(id: id), layer.canExtrude, layer.extrusion != extrusion else { return }
        perform { $0.extrude(id, extrusion) }
    }

    // MARK: Devices

    /// The one layer picked, when it is a picture or clip that can go in a device.
    private var deviceWearingSelection: Layer? {
        guard let id = selectedLayerID, let layer = document?.layer(id: id), layer.canWearDevice else { return nil }
        return layer
    }

    var canShowSelectedLayerInDevice: Bool { deviceWearingSelection != nil }

    var selectedLayerIsInDevice: Bool { deviceWearingSelection?.device != nil }

    /// Layer > Show in Device: the picked picture or clip inside `kind`,
    /// keeping its finish and fit if it was in a device already.
    func showSelectedLayerInDevice(_ kind: DeviceKind) {
        guard let layer = deviceWearingSelection else { return }
        var device = layer.device ?? DeviceFrame(kind: kind)
        device.kind = kind
        setDevice(device, on: layer.id)
    }

    /// Layer > Remove from Device.
    func removeSelectedLayerFromDevice() {
        guard let layer = deviceWearingSelection, layer.device != nil else { return }
        setDevice(nil, on: layer.id)
    }

    /// Shows `id` inside `device`, or takes it out with nil, as one undo step.
    func setDevice(_ device: DeviceFrame?, on id: UUID) {
        guard let layer = document?.layer(id: id), layer.canWearDevice, layer.device != device else { return }
        perform { $0.putInDevice(id, device) }
    }

    /// Changes one thing about the picked layer's extrusion, as one undo step.
    func changeExtrusion(of id: UUID, _ change: (inout Extrusion) -> Void) {
        guard let layer = document?.layer(id: id), var extrusion = layer.extrusion else { return }
        change(&extrusion)
        var settled = Extrusion(depth: extrusion.depth, bevel: extrusion.bevel, finish: extrusion.finish,
                                edge: extrusion.edge, material: extrusion.material)
        settled.fibres = extrusion.material?.fibreLook == nil ? nil : extrusion.fibres
        guard settled != layer.extrusion else { return }
        perform { doc in doc.updateLayer(id: id) { $0.extrusion = settled } }
    }
}
