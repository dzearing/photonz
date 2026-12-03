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
