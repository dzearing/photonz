import CoreGraphics
import CoreImage
import Foundation
import Metal
import PhotonzCore
import SceneKit
import simd

/// Draws a model layer (`ModelLayer.swift`): the model's file, read into a
/// mesh, seen from the document's one camera and lit from where the scene
/// light stands, into a picture that composites like any other layer's.
///
/// Why SceneKit offscreen and not a renderer of our own or RealityKit
/// (`queue/audits/2026-12-03-3d-models-study.md`): it reads USD and OBJ with
/// their physically based materials, takes a projection matrix as given (so
/// the camera is ours, `ModelView`), draws into a texture we hand it, and a
/// textured model of 100,000 triangles at 1080p costs it about a third of a
/// millisecond on this Mac. Nothing in the document mirrors its scene: each
/// draw sets the one node's turn, the camera and the light from the document
/// and asks for one picture.
///
/// What a file brings that is not ours is dropped: its own lights and
/// cameras, so one light and one camera decide every frame. Its materials are
/// kept as the file made them.
public final class ModelRenderer: @unchecked Sendable {

    public static let shared = ModelRenderer()

    /// Longest side of a model's picture, in pixels.
    static let largestSide = 4096
    /// How many models stay read between frames. A model nobody is drawing
    /// is let go after that, so a document with many models only holds the
    /// meshes it is showing (the task's memory rule).
    static let keptModels = 6

    private let lock = NSLock()
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var loaded: [UUID: Loaded] = [:]
    /// Layers extruded into solids, by layer id, with what they were built
    /// from (`SolidShape.stamp`): rebuilt only when that changes.
    private var solids: [UUID: (stamp: Int, model: Loaded)] = [:]
    /// Devices drawn as their screens' masks (`drawDeviceScreenMask`), by
    /// layer id, apart from the devices themselves so neither is rebuilt
    /// for the other.
    private var screenMasks: [UUID: (stamp: Int, model: Loaded)] = [:]
    private var drawCount = 0

    private final class Loaded {
        let scene: SCNScene
        /// Turned for the layer's turn; holds the model.
        let holder: SCNNode
        /// The model, centred on the holder and scaled to one unit across its
        /// widest side.
        let model: SCNNode
        /// Its size once scaled, width by height by depth, widest side one.
        let size: SIMD3<Float>
        let camera: SCNNode
        let key: SCNNode
        let renderer: SCNRenderer
        /// Every material by the name the file gives it, with the picture it
        /// had before a screen was put on it.
        let materials: [String: [SCNMaterial]]
        /// The round faces among its materials (`MaterialPlacement.Round`),
        /// read the first time boards or a photo are laid on it.
        lazy var rounds: [ObjectIdentifier: MaterialPlacement.Round] = ModelRenderer.rounds(under: model)
        /// The timbers its materials dress, and where every corner of each is,
        /// the first time a wood or a starting side is laid on it.
        lazy var pieces: Pieces = ModelRenderer.pieces(under: model, materials: materials)
        /// How strong the key light is against the scene light's own
        /// strength: a model file's materials take it whole; an extruded
        /// word, lit mostly by its softbox room, takes less so its face keeps
        /// its colour rather than burning to white.
        var keyScale: CGFloat = 1
        /// A solid modelled here, read back at the colours it was drawn in
        /// (`render(_:shot:linearRead:)`).
        var isModelled = false
        var lastDrawn: Int
        /// A model file made with a node per part
        /// (`PrimitiveModel.make(_:colorHex:)` on an assembly): each part's
        /// node by its id, so keys move that part alone.
        var partNodes: [UUID: SCNNode] = [:]
        /// The parts posed for the last picture, put back before the next.
        var posedParts: Set<UUID> = []
        /// The surfaces a keyed colour or material was laid on last frame,
        /// to give back what they wore before it (`lookParts`).
        var lookedMaterials: [SCNMaterial] = []
        /// The geometry each node had in the file, by node name, while a
        /// keyed shape has it made again (`ModelShapeMemo.swift`).
        var restGeometry: [String: SCNGeometry] = [:]

        init(scene: SCNScene, holder: SCNNode, model: SCNNode, size: SIMD3<Float>, camera: SCNNode,
             key: SCNNode, renderer: SCNRenderer, materials: [String: [SCNMaterial]], lastDrawn: Int) {
            self.scene = scene
            self.holder = holder
            self.model = model
            self.size = size
            self.camera = camera
            self.key = key
            self.renderer = renderer
            self.materials = materials
            self.lastDrawn = lastDrawn
        }
    }

    init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
    }

    // MARK: Bringing a file in

    /// What a model file brings: the bytes to keep (USDZ, whatever it came
    /// as, so its textures travel inside it) and the names of its surfaces.
    public struct Imported: Sendable {
        public var data: Data
        public var fileExtension: String
        public var materials: [String]
        /// Its width over its height, front on, at rest.
        public var aspect: CGFloat
    }

    /// Reads a model file a person dropped or picked. Nil where the Mac cannot
    /// read it or it holds nothing to draw.
    public static func importFile(at url: URL) -> Imported? {
        let kind = url.pathExtension.lowercased()
        guard ModelFileKind.opens(kind), let scene = try? SCNScene(url: url, options: nil) else { return nil }
        let names = materialNames(in: scene)
        guard hasGeometry(scene) else { return nil }
        let (low, high) = scene.rootNode.boundingBox
        let aspect = high.y > low.y ? CGFloat(high.x - low.x) / CGFloat(high.y - low.y) : 1
        // USDZ is kept as it came. Anything else is written out as USDZ, so a
        // file that leans on files beside it (an OBJ's .mtl and its textures)
        // is whole inside the document.
        if kind == "usdz", let data = try? Data(contentsOf: url) {
            return Imported(data: data, fileExtension: "usdz", materials: names, aspect: aspect)
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-model-\(UUID().uuidString).usdz")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard scene.write(to: staging, options: nil, delegate: nil, progressHandler: nil),
              let data = try? Data(contentsOf: staging) else { return nil }
        return Imported(data: data, fileExtension: "usdz", materials: names, aspect: aspect)
    }

    /// The names of a scene's surfaces, each once, in the order the file
    /// lists them.
    static func materialNames(in scene: SCNScene) -> [String] {
        var names: [String] = []
        scene.rootNode.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                if let name = material.name, !name.isEmpty, !names.contains(name) { names.append(name) }
            }
        }
        return names
    }

    private static func hasGeometry(_ scene: SCNScene) -> Bool {
        var found = false
        scene.rootNode.enumerateHierarchy { node, stop in
            if node.geometry != nil { found = true; stop.pointee = true }
        }
        return found
    }

    // MARK: Drawing

    /// Everything one picture of a model depends on.
    public struct Shot {
        /// The part of the box's plane the picture covers, in the document's
        /// space (top-left origin), already in output units.
        public var region: CGRect
        /// The box the model fits in, same space.
        public var box: CGRect
        /// The picture's size in pixels.
        public var pixelSize: CGSize
        public var pose: ModelPose
        public var view: ModelView
        public var light: SceneLight
        /// How far the picture is turned flat once it is drawn, degrees
        /// clockwise: the light is turned back by as much, so it stays where
        /// it is and only the model turns.
        public var roll = 0.0
        /// The picture on each surface that shows one, by material name.
        public var screens: [String: CGImage]
        /// The real materials the model wears (`ModelContent.worn`): its
        /// picture without a real light takes each one's colour, polish and
        /// metal. Nil is the file's own look.
        public var worn: [ModelWorn]?
        /// Words, a picture or a clip laid on a solid's faces.
        public var sheets: [FaceSheet] = []
        /// Clear pixels round the picture, outside `pixelSize`: what lets a
        /// picture of part of the region be clamped out to the whole of it
        /// with nothing but clear past its edge (`DocumentRenderer.seenPart`).
        public var border = 0
        /// Where a model's keyed parts stand at this moment
        /// (`ModeledSolid.shownPoses`), by part id; a part not listed stands
        /// where it was built.
        public var partPoses: [UUID: ModelerPartPose] = [:]
        /// A model's nodes made again for its keyed shape at this moment
        /// (`ModelShapeMemo`), by node name; none is the file as built.
        public var shapeMeshes: [String: PrimitiveMesh] = [:]
        /// What a model's keyed parts wear at this moment, their colour and
        /// material (`ModeledSolid.shownLooks`), by part id; a part not
        /// listed wears what it was given.
        public var partLooks: [UUID: ModelerPartLook] = [:]
        /// How far the model's nearest point stands in front of its box's
        /// plane, where it is known (`PosedSolid.nearest`): what the near
        /// plane is set in front of.
        public var nearest: Double?
        /// The model's own colour, which a keyed material that takes a
        /// colour wears where no colour is keyed.
        public var baseColorHex = ModeledSolid.defaultColor

        /// The clay its sculpts are drawn in instead of what they wear
        /// (`DocumentRenderer.clay`).
        public var clay: SculptClay.Look?

        public init(region: CGRect, box: CGRect, pixelSize: CGSize, pose: ModelPose, view: ModelView,
                    light: SceneLight, screens: [String: CGImage]) {
            self.region = region
            self.box = box
            self.pixelSize = pixelSize
            self.pose = pose
            self.view = view
            self.light = light
            self.screens = screens
        }
    }

    /// A picture of the model in `shot`, as Core Image's y-up picture of
    /// `shot.pixelSize`, or nil where it cannot be drawn.
    public func draw(_ ref: ModelRef, data: Data, shot: Shot) -> CIImage? {
        guard let device, Self.drawable(shot) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let model = loadedModel(ref, data: data, device: device) else { return nil }
        return render(model, shot: shot, linearRead: model.isModelled)
    }

    /// Whether `shot` is a picture that can be drawn at all.
    static func drawable(_ shot: Shot) -> Bool {
        let width = Int(shot.pixelSize.width.rounded()), height = Int(shot.pixelSize.height.rounded())
        return width >= 1 && height >= 1 && width <= largestSide && height <= largestSide
            && shot.region.width > 0 && shot.region.height > 0
    }

    /// One picture of a read model (a file's or a solid's). Caller holds `lock`.
    ///
    /// `linearRead`: the picture is drawn into an sRGB texture, and Core
    /// Image reading that texture gets its values already turned back to
    /// linear light, so the picture must be tagged linear or every colour in
    /// it comes out darker than drawn (a mid grey 77 read back as 19). A
    /// device's screen shows a recording and has to match it, so devices
    /// read it right, and so do solids modelled here, whose sides have to
    /// read as they do in the modelling view; model files and extruded words
    /// were tuned by eye on the darker reading and keep it until they are
    /// re-tuned.
    private func render(_ model: Loaded, shot: Shot, linearRead: Bool = false) -> CIImage? {
        guard let device, let queue else { return nil }
        let inner = (width: Int(shot.pixelSize.width.rounded()), height: Int(shot.pixelSize.height.rounded()))
        let border = max(0, shot.border)
        let width = inner.width + 2 * border, height = inner.height + 2 * border
        drawCount += 1
        model.lastDrawn = drawCount
        letGoOfIdleModels()

        // Every change goes in one explicit transaction, flushed before the
        // draw: SceneKit otherwise applies them when a run loop turns, and a
        // render thread has none, so the frame would draw last frame's pose
        // or, the first time, nothing at all.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        pose(model, shot: shot)
        poseParts(model, shot.partPoses)
        if !shot.shapeMeshes.isEmpty || !model.restGeometry.isEmpty {
            model.model.reshapeModelParts(shot.shapeMeshes, rest: &model.restGeometry)
        }
        light(model, shot.light, roll: shot.roll)
        unlookParts(model)
        dress(model, screens: shot.screens, worn: shot.worn)
        lookParts(model, shot.partLooks, base: shot.baseColorHex, worn: shot.worn)
        lay(shot.sheets, on: model)
        let bare = shot.clay.map { Self.putInClay($0, under: model.model) } ?? []
        defer { for one in bare { one.node.geometry = one.geometry } }
        SCNTransaction.commit()
        SCNTransaction.flush()

        // Four samples a pixel, resolved into the picture handed back: a
        // model's silhouette is as smooth as a shape's edge.
        let samples = 4
        let colourDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        colourDescriptor.usage = [.renderTarget, .shaderRead]
        colourDescriptor.storageMode = .private
        let msDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        msDescriptor.textureType = .type2DMultisample
        msDescriptor.sampleCount = samples
        msDescriptor.usage = [.renderTarget]
        msDescriptor.storageMode = .memoryless
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDescriptor.textureType = .type2DMultisample
        depthDescriptor.sampleCount = samples
        depthDescriptor.usage = [.renderTarget]
        depthDescriptor.storageMode = .memoryless
        guard let resolved = device.makeTexture(descriptor: colourDescriptor),
              let multisampled = device.makeTexture(descriptor: msDescriptor),
              let depth = device.makeTexture(descriptor: depthDescriptor),
              let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = multisampled
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        model.renderer.render(atTime: 0, viewport: CGRect(x: border, y: border, width: inner.width, height: inner.height),
                              commandBuffer: buffer, passDescriptor: pass)
        buffer.commit()
        // Core Image reads the texture on a queue of its own, so the picture
        // is finished before it is handed over.
        buffer.waitUntilCompleted()
        guard buffer.status == .completed,
              let image = CIImage(mtlTexture: resolved, options: [
                  .colorSpace: CGColorSpace(name: linearRead ? CGColorSpace.linearSRGB : CGColorSpace.sRGB) as Any,
              ]) else { return nil }
        // The texture's first row is its top; Core Image counts from the
        // bottom.
        return image.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height)))
    }

    /// Lets go of every read model: a closed window, or a test that wants to
    /// count from nothing.
    public func letGoOfEverything() {
        lock.lock()
        loaded.removeAll()
        solids.removeAll()
        screenMasks.removeAll()
        lock.unlock()
    }

    /// How many models are read right now.
    public var loadedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return loaded.count + solids.count + screenMasks.count
    }

    private func letGoOfIdleModels() {
        if loaded.count > Self.keptModels {
            let oldest = loaded.sorted { $0.value.lastDrawn < $1.value.lastDrawn }
                .prefix(loaded.count - Self.keptModels).map(\.key)
            for id in oldest { loaded[id] = nil }
        }
        if solids.count > Self.keptModels {
            let oldest = solids.sorted { $0.value.model.lastDrawn < $1.value.model.lastDrawn }
                .prefix(solids.count - Self.keptModels).map(\.key)
            for id in oldest { solids[id] = nil }
        }
        if screenMasks.count > Self.keptModels {
            let oldest = screenMasks.sorted { $0.value.model.lastDrawn < $1.value.model.lastDrawn }
                .prefix(screenMasks.count - Self.keptModels).map(\.key)
            for id in oldest { screenMasks[id] = nil }
        }
    }

    // MARK: Its outline

    /// Writes `model`'s outermost points down in `SolidOutlineBook` if they
    /// are not there yet, reading its file the first time: what its box, its
    /// handles, a click on it and the room its picture needs are worked out
    /// from. A keyed shape at this moment is written down beside the model at
    /// rest.
    public func readOutline(of model: ModelContent, store: ImageStore) {
        let book = SolidOutlineBook.shared
        if book.outline(of: model.asset.id) == nil {
            guard let data = store.modelData(for: model.asset), let device else { return }
            lock.lock()
            let read = loadedModel(model.asset, data: data, device: device)
            lock.unlock()
            guard read != nil else { return }
        }
        guard let modeled = model.modeled, let shifts = modeled.shownShifts, !shifts.isEmpty,
              book.outline(of: model.asset.id, shifts: shifts) == nil,
              let rest = book.outline(of: model.asset.id) else { return }
        let meshes = ModelShapeMemo.shared.meshes(for: modeled, asset: model.asset.id, store: store)
        guard !meshes.isEmpty else { return }
        let pieces = rest.pieces.map { piece -> SolidOutline.Piece in
            let name = piece.part.map(PrimitiveModel.partNodeName) ?? PrimitiveModel.looseNodeName
            guard let mesh = meshes[name] else { return piece }
            return SolidOutline.Piece(part: piece.part, points: SolidOutlineReader.outermost(mesh.positions), carrier: piece.carrier)
        }
        book.keep(rest.wearing(pieces), for: model.asset.id, shifts: shifts)
    }

    /// `readOutline(of:store:)` for every model in `document`.
    public static func readOutlines(in document: PhotonzDocument, store: ImageStore) {
        for layer in document.allLayers { if let model = layer.model { shared.readOutline(of: model, store: store) } }
    }

    private func loadedModel(_ ref: ModelRef, data: Data, device: MTLDevice) -> Loaded? {
        if let hit = loaded[ref.id] { return hit }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-model-\(ref.id.uuidString).\(ref.fileExtension)")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? data.write(to: file)) != nil,
              let source = try? SCNScene(url: file, options: nil) else { return nil }

        let model = SCNNode()
        for child in source.rootNode.childNodes { model.addChildNode(child) }
        // The file's own lights and cameras go: one light and one camera.
        var strays: [SCNNode] = []
        model.enumerateHierarchy { node, _ in
            if node.light != nil || node.camera != nil, node.geometry == nil { strays.append(node) }
            node.light = nil
            node.camera = nil
        }
        strays.forEach { $0.removeFromParentNode() }
        let (low, high) = model.boundingBox
        let extent = SIMD3<Float>(Float(high.x - low.x), Float(high.y - low.y), Float(high.z - low.z))
        let middle = SIMD3<Float>(Float(low.x + high.x) / 2, Float(low.y + high.y) / 2, Float(low.z + high.z) / 2)
        guard let entry = assemble(model, extent: extent, middle: middle, device: device) else { return nil }
        model.enumerateHierarchy { node, _ in
            if let id = PrimitiveModel.part(ofNode: node.name) { entry.partNodes[id] = node }
        }
        if ref.fileExtension == PrimitiveModel.modelledExtension {
            entry.isModelled = true
            entry.keyScale = Self.modelledKeyScale
            entry.scene.lightingEnvironment.intensity = Self.modelledRoomIntensity
        }
        loaded[ref.id] = entry
        if SolidOutlineBook.shared.outline(of: ref.id) == nil {
            // Read in the model's own space: the moves the renderer centres
            // and fits it by are the box's, not the model's.
            let pieces = SolidOutlineReader.pieces(of: model)
            if !pieces.isEmpty {
                SolidOutlineBook.shared.keep(
                    SolidOutline(pieces: pieces, middle: Vec3(Double(middle.x), Double(middle.y), Double(middle.z)),
                                 extent: Vec3(Double(extent.x), Double(extent.y), Double(extent.z))),
                    for: ref.id)
            }
        }
        return entry
    }

    /// The one scene a model is drawn in: `model` centred on a holder and
    /// scaled to one unit across `extent`'s widest side, the camera, the key
    /// light and the studio room.
    private func assemble(_ model: SCNNode, extent: SIMD3<Float>, middle: SIMD3<Float>,
                          device: MTLDevice, room: CGImage? = ModelRenderer.studio,
                          roomIntensity: CGFloat = 1) -> Loaded? {
        let widest = max(extent.x, extent.y, extent.z)
        guard widest > 0, widest.isFinite else { return nil }
        let scene = SCNScene()
        let holder = SCNNode()
        // Centred on the holder, one unit across its widest side.
        let inner = SCNNode()
        inner.addChildNode(model)
        model.simdPosition = -middle
        inner.simdScale = SIMD3<Float>(repeating: 1 / widest)
        holder.addChildNode(inner)
        scene.rootNode.addChildNode(holder)

        let camera = SCNNode()
        camera.camera = SCNCamera()
        scene.rootNode.addChildNode(camera)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.castsShadow = true
        key.light?.shadowSampleCount = 8
        scene.rootNode.addChildNode(key)
        scene.lightingEnvironment.contents = room
        scene.lightingEnvironment.intensity = roomIntensity

        var materials: [String: [SCNMaterial]] = [:]
        model.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                // A surface the file never named is kept under "", so a
                // material worn on the whole model reaches it too.
                materials[material.name ?? "", default: []].append(material)
            }
        }

        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = false
        return Loaded(scene: scene, holder: holder, model: inner, size: extent / widest, camera: camera,
                      key: key, renderer: renderer, materials: materials, lastDrawn: drawCount)
    }

    /// Fits the model in its box, turns it, and points the camera at it.
    /// SceneKit's space is the document's with y turned up: (x, -y, z).
    private func pose(_ model: Loaded, shot: Shot) {
        let box = shot.box
        // As big as fits the box across and down, at rest.
        let fit = Float(min(box.width / CGFloat(max(model.size.x, 1e-6)),
                            box.height / CGFloat(max(model.size.y, 1e-6))))
        model.holder.simdScale = SIMD3<Float>(repeating: fit)
        model.holder.simdPosition = SIMD3<Float>(Float(box.midX), Float(-box.midY), 0)
        // Tip first, then swing, the order a turned card takes them: positive
        // X tips the top away (a negative turn about x, y up), positive Y
        // swings the right side away (a positive turn about y).
        let tip = simd_quatf(angle: Float(-shot.pose.rotationX * .pi / 180), axis: SIMD3<Float>(1, 0, 0))
        let swing = simd_quatf(angle: Float(shot.pose.rotationY * .pi / 180), axis: SIMD3<Float>(0, 1, 0))
        model.holder.simdOrientation = swing * tip

        let reach = Double(fit) * Double(max(model.size.x, model.size.y, model.size.z))
        guard let camera = model.camera.camera else { return }
        if let distance = shot.view.eyeDistance {
            model.camera.simdPosition = SIMD3<Float>(Float(shot.view.eye.x), Float(-shot.view.eye.y),
                                                     Float(distance))
            model.camera.simdOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
            let near = max(1, shot.nearest.map { (distance - $0) * 0.9 } ?? (distance - reach * 2))
            let far = distance + reach * 2 + 1
            if let f = shot.view.frustum(region: shot.region, near: near) {
                camera.usesOrthographicProjection = false
                camera.projectionTransform = Self.frustumMatrix(f, near: near, far: far)
            }
        } else {
            camera.usesOrthographicProjection = true
            model.camera.simdPosition = SIMD3<Float>(Float(shot.region.midX), Float(-shot.region.midY),
                                                     Float(reach * 4 + 10))
            camera.orthographicScale = Double(shot.region.height / 2)
            camera.zNear = 1
            camera.zFar = reach * 8 + 20
            camera.projectionTransform = Self.orthographicMatrix(region: shot.region, near: 1,
                                                                 far: reach * 8 + 20)
        }
    }

    /// Each keyed part's node moved, turned, sized and faded where its keys
    /// have it; every part posed last time and not now put back.
    private func poseParts(_ model: Loaded, _ poses: [UUID: ModelerPartPose]) {
        guard !model.partNodes.isEmpty else { return }
        for id in model.posedParts where poses[id] == nil {
            model.partNodes[id]?.simdTransform = matrix_identity_float4x4
            model.partNodes[id]?.opacity = 1
        }
        var posed: Set<UUID> = []
        for (id, pose) in poses {
            guard let node = model.partNodes[id] else { continue }
            node.simdTransform = Self.matrix(pose)
            node.opacity = CGFloat(pose.opacity)
            posed.insert(id)
        }
        model.posedParts = posed
    }

    /// Gives every surface a keyed look was laid on last frame back what it
    /// wore before, so this frame starts from the file and what is worn.
    private func unlookParts(_ model: Loaded) {
        for material in model.lookedMaterials {
            guard let original = material.value(forKey: Self.lookedFromKey) as? SCNMaterial else { continue }
            material.lightingModel = original.lightingModel
            material.diffuse.contents = original.diffuse.contents
            material.roughness.contents = original.roughness.contents
            material.metalness.contents = original.metalness.contents
            material.clearCoat.contents = original.clearCoat.contents
            material.clearCoatRoughness.contents = original.clearCoatRoughness.contents
            material.setValue(nil, forKey: Self.lookedFromKey)
        }
        model.lookedMaterials = []
    }

    /// Lays each keyed part's colour or material at this moment on its own
    /// node's surfaces (`ModelerPartLooks.swift`): a material, dissolved as
    /// far as its keys have it, as near as SceneKit's shading comes (the
    /// path tracer draws it in full under a real light); a colour alone
    /// recolours what the part wears, unless that keeps its own colour.
    private func lookParts(_ model: Loaded, _ looks: [UUID: ModelerPartLook], base: String, worn: [ModelWorn]?) {
        guard !looks.isEmpty, !model.partNodes.isEmpty else { return }
        let whole = worn?.first { $0.surface == nil }?.material
        for (id, look) in looks {
            guard let node = model.partNodes[id] else { continue }
            let lit = look.litMaterial(baseHex: base)
            node.enumerateHierarchy { child, _ in
                guard child.name != Self.sheetName, let geometry = child.geometry else { return }
                for material in geometry.materials where material.value(forKey: "photonzScreen") as? Bool != true {
                    if lit == nil {
                        let wears = worn?.first { $0.surface == material.name }?.material ?? whole
                        if wears?.takesColor == false { continue }
                    }
                    if material.value(forKey: Self.lookedFromKey) == nil, let original = material.copy() as? SCNMaterial {
                        material.setValue(original, forKey: Self.lookedFromKey)
                    }
                    model.lookedMaterials.append(material)
                    if let lit {
                        let rgb = lit.rgb
                        material.lightingModel = .physicallyBased
                        material.diffuse.contents = CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y),
                                                            blue: CGFloat(rgb.z), alpha: 1)
                        material.roughness.contents = NSNumber(value: lit.roughness)
                        material.metalness.contents = NSNumber(value: lit.metalness)
                        material.clearCoat.contents = NSNumber(value: lit.clearcoat)
                        material.clearCoatRoughness.contents = NSNumber(value: 0.05)
                    } else if let hex = look.colorHex {
                        let rgb = LitMaterial(colorHex: hex).rgb
                        material.diffuse.contents = CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y),
                                                            blue: CGFloat(rgb.z), alpha: 1)
                    }
                }
            }
        }
    }

    static let lookedFromKey = "photonzLookedFrom"

    /// A part's pose as SceneKit's matrix: the model's own space, so it
    /// needs no flip.
    static func matrix(_ pose: ModelerPartPose) -> simd_float4x4 {
        let c = pose.columns.map(Float.init)
        return simd_float4x4(SIMD4(c[0], c[1], c[2], c[3]), SIMD4(c[4], c[5], c[6], c[7]),
                             SIMD4(c[8], c[9], c[10], c[11]), SIMD4(c[12], c[13], c[14], c[15]))
    }

    /// The scene light, as a key light shining from where it stands. Its
    /// strength sets how much the key outshines the room's soft light, its
    /// softness how soft the model's shadows on itself are.
    private func light(_ model: Loaded, _ light: SceneLight, roll: Double) {
        let toward = light.towardLight
        let back = simd_quatf(angle: Float(roll * .pi / 180), axis: SIMD3<Float>(0, 0, 1))
        let direction = back.act(SIMD3<Float>(Float(-toward.x), Float(toward.y), Float(-toward.z)))
        model.key.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: simd_normalize(direction))
        guard let key = model.key.light else { return }
        key.intensity = (600 + 1200 * CGFloat(min(max(light.strength, 0), 1))) * model.keyScale
        key.shadowRadius = 1 + 12 * CGFloat(min(max(light.softness, 0), 1))
        key.shadowColor = CGColor(gray: 0, alpha: 0.35 + 0.5 * CGFloat(min(max(light.strength, 0), 1)))
        key.automaticallyAdjustsShadowProjection = true
    }

    /// Puts each screen's picture on its surface, glowing as a screen does,
    /// and gives every other surface back what the file gave it.
    /// The node name of a sheet laid on a solid's face.
    static let sheetName = "photonzFaceSheet"

    /// Lays `sheets` on the model's faces, taking off the ones laid for the
    /// last picture: each a quad just off its face, its picture shining as
    /// it is drawn, clear where the picture is.
    private func lay(_ sheets: [FaceSheet], on model: Loaded) {
        for old in model.model.childNodes where old.name == Self.sheetName { old.removeFromParentNode() }
        guard !sheets.isEmpty else { return }
        // The model's own units, centred: `inner` scales them to one unit
        // across, and its holder fits that unit to the box in points.
        let inner = model.model.simdScale.x, fit = model.holder.simdScale.x
        guard inner > 0, fit > 0 else { return }
        let extent = model.size / inner
        let unitsPerPoint = Double(1 / (inner * fit))
        for sheet in sheets {
            let corners = sheet.corners(extent: extent, unitsPerPoint: unitsPerPoint)
            let vertices = SCNGeometrySource(vertices: corners.map { SCNVector3($0.x, $0.y, $0.z) })
            let uvs = SCNGeometrySource(textureCoordinates: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
                                                             CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)])
            let n = sheet.normal
            let normals = SCNGeometrySource(normals: Array(repeating: SCNVector3(n.x, n.y, n.z), count: 4))
            let element = SCNGeometryElement(indices: [UInt32(0), 3, 2, 0, 2, 1], primitiveType: .triangles)
            let geometry = SCNGeometry(sources: [vertices, normals, uvs], elements: [element])
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = sheet.picture
            material.isDoubleSided = true
            material.blendMode = .alpha
            Self.filtersAsAScreen(material.diffuse)
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = Self.sheetName
            node.castsShadow = false
            model.model.addChildNode(node)
        }
    }

    /// The materials under `root` that dress one round face each, by the
    /// material: read off a few dozen corners in the face's own frame.
    private static func rounds(under root: SCNNode) -> [ObjectIdentifier: MaterialPlacement.Round] {
        var points: [ObjectIdentifier: [Vec3]] = [:], normals: [ObjectIdentifier: [Vec3]] = [:]
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !geometry.materials.isEmpty,
                  let vertexSource = geometry.sources(for: .vertex).first,
                  let normalSource = geometry.sources(for: .normal).first else { return }
            let p = LitMesh.read3(vertexSource), n = LitMesh.read3(normalSource)
            guard p.count == n.count else { return }
            for (i, element) in geometry.elements.enumerated() {
                let key = ObjectIdentifier(geometry.materials[i % geometry.materials.count])
                let corners = LitMesh.triangles(element, vertexCount: p.count)
                for k in stride(from: 0, to: corners.count, by: max(1, corners.count / 192)) where corners[k] >= 0 && corners[k] < p.count {
                    let a = p[corners[k]], b = n[corners[k]]
                    points[key, default: []].append(Vec3(Double(a.x), Double(a.y), Double(a.z)))
                    normals[key, default: []].append(Vec3(Double(b.x), Double(b.y), Double(b.z)).normalized)
                }
            }
        }
        return points.reduce(into: [:]) { out, entry in
            out[entry.key] = MaterialPlacement.Round(points: entry.value, normals: normals[entry.key] ?? [])
        }
    }

    struct Pieces {
        var timbers: [ObjectIdentifier: MaterialPlacement.Timber] = [:]
        var corners: [ObjectIdentifier: [Vec3]] = [:]
    }

    /// The timbers under `root` (`TimberFinder`) by the material that dresses
    /// them, each read in its own node's frame, as `rounds` is.
    private static func pieces(under root: SCNNode, materials: [String: [SCNMaterial]]) -> Pieces {
        var names: [ObjectIdentifier: String] = [:]
        for (name, list) in materials { for m in list { names[ObjectIdentifier(m)] = name } }
        var out = Pieces()
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !geometry.materials.isEmpty,
                  let vertexSource = geometry.sources(for: .vertex).first,
                  let normalSource = geometry.sources(for: .normal).first else { return }
            let p = LitMesh.read3(vertexSource), n = LitMesh.read3(normalSource)
            guard p.count == n.count else { return }
            var corners: [Vec3] = [], normals: [Vec3] = [], surface: [Int] = []
            for (i, element) in geometry.elements.enumerated() {
                let at = i % geometry.materials.count
                let list = LitMesh.triangles(element, vertexCount: p.count)
                for t in stride(from: 0, to: list.count - 2, by: 3) where list[t..<t + 3].allSatisfy({ $0 >= 0 && $0 < p.count }) {
                    for k in 0..<3 {
                        let a = p[list[t + k]], b = n[list[t + k]]
                        corners.append(Vec3(Double(a.x), Double(a.y), Double(a.z)))
                        normals.append(Vec3(Double(b.x), Double(b.y), Double(b.z)))
                    }
                    surface.append(at)
                }
            }
            let found = TimberFinder.timbers(corners: corners, normals: normals, surface: surface, wanted: Set(surface)) {
                ModelerAssembly.partNumber(ofSurface: names[ObjectIdentifier(geometry.materials[$0])])
            }
            for (at, timber) in found { out.timbers[ObjectIdentifier(geometry.materials[at])] = timber }
            for (t, at) in surface.enumerated() {
                out.corners[ObjectIdentifier(geometry.materials[at]), default: []] += corners[(t * 3)..<(t * 3 + 3)]
            }
        }
        return out
    }

    private func dress(_ model: Loaded, screens: [String: CGImage], worn: [ModelWorn]? = nil) {
        let whole = worn?.first { $0.surface == nil }
        for (name, materials) in model.materials {
            let entry = worn?.first { $0.surface == name && !name.isEmpty } ?? whole
            let wears = entry?.material
            // A pattern made by code over the material (`MaterialPattern`).
            let laid = screens[name] == nil && wears != nil
                ? entry?.pattern.map { ($0, entry?.placement ?? MaterialPlacement()) } : nil
            for material in materials {
                if screens[name] == nil {
                    if let wears {
                        Self.wear(wears, finish: entry?.finish, wood: laid?.0.wood?.finish, on: material)
                    } else {
                        Self.takeOffWorn(material)
                    }
                }
                MaterialPatternShader.lay(laid.map { pattern, place in
                    var place = place
                    if place.start != nil { place = place.started(at: model.pieces.corners[ObjectIdentifier(material)] ?? []) }
                    if pattern.followsTimber { place.timber = model.pieces.timbers[ObjectIdentifier(material)] }
                    guard pattern.kind.liesOnFaces else { return (pattern, place) }
                    return (pattern, place.rolled(model.rounds[ObjectIdentifier(material)]))
                }, on: material)
                if let picture = screens[name] {
                    material.lightingModel = .physicallyBased
                    material.diffuse.contents = CGColor(gray: 0, alpha: 1)
                    material.emission.contents = picture
                    Self.filtersAsAScreen(material.emission)
                    material.emission.intensity = 1
                    material.roughness.contents = 0.2
                    material.metalness.contents = 0
                    material.setValue(true, forKey: "photonzScreen")
                } else if material.value(forKey: "photonzScreen") as? Bool == true {
                    // A screen taken off goes dark, the way a screen switched off is.
                    material.emission.contents = CGColor(gray: 0, alpha: 1)
                    material.setValue(false, forKey: "photonzScreen")
                }
            }
        }
    }

    /// Dresses `material` in a real material as near as SceneKit's own
    /// shading comes (the path tracer draws it in full under a real light):
    /// its colour where it keeps its own, its polish, metal and coat. What
    /// the file gave it is kept on the side, to give back.
    /// `wood` is what was done to the species laid on it.
    public static func wear(_ worn: NaturalMaterial, finish: MaterialTuning? = nil, wood: WoodFinish? = nil,
                            on material: SCNMaterial) {
        if material.value(forKey: wornFromKey) == nil, let original = material.copy() as? SCNMaterial {
            material.setValue(original, forKey: wornFromKey)
        }
        let original = material.value(forKey: wornFromKey) as? SCNMaterial
        var made = worn.material(tintHex: nil, finish: finish).bounded
        wood?.dress(&made)
        material.lightingModel = .physicallyBased
        if worn.takesColor, finish?.colorHex == nil {
            material.diffuse.contents = original?.diffuse.contents
        } else {
            let rgb = made.rgb
            material.diffuse.contents = CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z),
                                                alpha: 1)
        }
        material.roughness.contents = NSNumber(value: made.roughness)
        material.metalness.contents = NSNumber(value: made.metalness)
        material.clearCoat.contents = NSNumber(value: made.clearcoat)
        material.clearCoatRoughness.contents = NSNumber(value: made.surface?.coatRoughness ?? 0.05)
        // A light shows its own colour, whatever lights it.
        let lit = made.surface?.emission ?? 0
        material.emission.contents = lit > 0 ? material.diffuse.contents : original?.emission.contents
        material.emission.intensity = lit > 0 ? min(lit, 1) : original?.emission.intensity ?? 1
    }

    /// Gives `material` back what the file gave it, if a real material was
    /// worn on it.
    static func takeOffWorn(_ material: SCNMaterial) {
        guard let original = material.value(forKey: wornFromKey) as? SCNMaterial else { return }
        material.lightingModel = original.lightingModel
        material.diffuse.contents = original.diffuse.contents
        material.roughness.contents = original.roughness.contents
        material.metalness.contents = original.metalness.contents
        material.clearCoat.contents = original.clearCoat.contents
        material.clearCoatRoughness.contents = original.clearCoatRoughness.contents
        material.emission.contents = original.emission.contents
        material.emission.intensity = original.emission.intensity
        material.setValue(nil, forKey: wornFromKey)
    }

    static let wornFromKey = "photonzWornFrom"

    /// An OpenGL-style off-axis perspective matrix, the convention SceneKit
    /// reads a camera's projection in (checked by `ModelRenderTests`).
    static func frustumMatrix(_ f: (left: Double, right: Double, bottom: Double, top: Double),
                              near: Double, far: Double) -> SCNMatrix4 {
        var m = SCNMatrix4()
        m.m11 = CGFloat(2 * near / (f.right - f.left))
        m.m22 = CGFloat(2 * near / (f.top - f.bottom))
        m.m31 = CGFloat((f.right + f.left) / (f.right - f.left))
        m.m32 = CGFloat((f.top + f.bottom) / (f.top - f.bottom))
        // Metal's depth runs 0 to 1, near to far, and SceneKit hands this
        // matrix over as it is: with OpenGL's -1 to 1 everything nearer than
        // twice the near plane was cut away.
        m.m33 = CGFloat(-far / (far - near))
        m.m34 = -1
        m.m43 = CGFloat(-far * near / (far - near))
        return m
    }

    /// The same for no perspective, centred on the camera, which stands over
    /// the middle of `region`.
    static func orthographicMatrix(region: CGRect, near: Double, far: Double) -> SCNMatrix4 {
        let halfWidth = Double(region.width) / 2, halfHeight = Double(region.height) / 2
        var m = SCNMatrix4()
        m.m11 = CGFloat(1 / halfWidth)
        m.m22 = CGFloat(1 / halfHeight)
        // Metal's depth, 0 to 1, as above: with OpenGL's the front half of
        // every model was missing.
        m.m33 = CGFloat(-1 / (far - near))
        m.m43 = CGFloat(-near / (far - near))
        m.m44 = 1
        return m
    }

    /// The room a model's reflections come from: a soft studio, light above,
    /// a mid grey horizon, darker floor. A tool, not content: every model is
    /// lit by the same room, and the key light does the shaping.
    public static let studio: CGImage? = {
        let width = 256, height = 128
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colours = [CGColor(gray: 0.95, alpha: 1), CGColor(gray: 0.62, alpha: 1),
                       CGColor(gray: 0.32, alpha: 1), CGColor(gray: 0.12, alpha: 1)] as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.45, 0.55, 1]) else {
            return nil
        }
        // Core Graphics counts up from the bottom: the top row is the sky.
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
        return context.makeImage()
    }()
}

// MARK: - Solids

extension ModelRenderer {

    /// How bright the softbox room is, and how much of the key light a
    /// solid takes (`Loaded.keyScale`).
    static let softboxIntensity: CGFloat = 1.5
    static let solidKeyScale: CGFloat = 0.7

    /// The same for a solid modelled here: bright enough that its sides look
    /// as they did in the modelling view, and never so bright that the one
    /// facing the light burns out to a white page's white.
    static let modelledKeyScale: CGFloat = 0.5
    static let modelledRoomIntensity: CGFloat = 0.9

    /// The room an extruded word's reflections come from: a dark studio with
    /// one wide softbox overhead and a thin strip low on one side. A face
    /// looking at the camera mirrors the dark wall behind it and stays calm;
    /// a chamfer cut at 45 degrees on a letter's top mirrors straight up,
    /// into the softbox, and lights up as one line; a side edge catches the
    /// strip as a faint rim; a lower edge mirrors the dark floor. A tool, not content: every solid is lit by
    /// the same room (`3d-words-and-end-cards-that-look-designed-not-li`).
    static let softboxes: CGImage? = {
        let width = 512, height = 256
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Core Graphics counts up from the bottom: the top rows are the sky.
        func band(from top: CGFloat, to bottom: CGFloat, gray: CGFloat, soft: CGFloat, x: CGFloat = 0,
                  width w: CGFloat = 1) {
            let y0 = CGFloat(height) * (1 - bottom), y1 = CGFloat(height) * (1 - top)
            let edge = CGColor(gray: 0, alpha: 0), core = CGColor(gray: gray, alpha: 1)
            guard let gradient = CGGradient(colorsSpace: space, colors: [edge, core, core, edge] as CFArray,
                                            locations: [0, soft, 1 - soft, 1]) else { return }
            context.saveGState()
            context.clip(to: CGRect(x: CGFloat(width) * x, y: y0, width: CGFloat(width) * w, height: y1 - y0))
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
            context.restoreGState()
        }
        context.setFillColor(CGColor(gray: 0.045, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The floor, a shade darker.
        context.setFillColor(CGColor(gray: 0.025, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        // The wide softbox overhead, from straight up to about 50 degrees
        // above the horizon (rows 0 to 22 percent from the top).
        band(from: -0.05, to: 0.22, gray: 1, soft: 0.2)
        // A thin strip low on one side, for a faint rim.
        band(from: 0.40, to: 0.46, gray: 0.55, soft: 0.3, x: 0.15, width: 0.2)
        return context.makeImage()
    }()

    /// A picture of a layer extruded into a solid (`SolidExtruder.swift`),
    /// through the same camera, light and pose as a model file. `build` makes
    /// its shape and is only asked when the layer `id` has none read with
    /// `stamp`.
    public func drawSolid(layer id: UUID, stamp: Int, shot: Shot, build: () -> SolidShape?) -> CIImage? {
        guard let device, Self.drawable(shot) else { return nil }
        lock.lock()
        let held = solids[id]?.stamp == stamp
        lock.unlock()
        if !held {
            // Built outside the lock: it draws the layer flat and traces it,
            // a few milliseconds, and nothing else need wait for it.
            guard let shape = build(), let block = shape.node() else { return nil }
            let size = SIMD3<Float>(Float(shape.size.width), Float(shape.size.height), Float(shape.extrusion.depth))
            lock.lock()
            defer { lock.unlock() }
            guard let entry = assemble(block, extent: size, middle: .zero, device: device,
                                       room: Self.softboxes, roomIntensity: Self.softboxIntensity) else { return nil }
            entry.keyScale = Self.solidKeyScale
            solids[id] = (stamp, entry)
            return render(entry, shot: shot)
        }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = solids[id]?.model else { return nil }
        return render(entry, shot: shot)
    }

    /// A picture of a picture or clip shown inside a device
    /// (`DeviceFrame.swift`), through the same camera, light and pose as a
    /// model file. `picture` is what the layer shows now, put on the screen
    /// fitted by `fit`'s window, never stretched; nil leaves the screen dark.
    /// `shadow` false leaves the contact shadow out, for measuring it.
    public func drawDevice(layer id: UUID, frame: DeviceFrame, shot: Shot, picture: CGImage?,
                           shadow: Bool = true) -> CIImage? {
        guard let device, Self.drawable(shot) else { return nil }
        var hasher = Hasher()
        hasher.combine("device")
        hasher.combine(frame.kind)
        hasher.combine(frame.finish)
        hasher.combine(shadow)
        let stamp = hasher.finalize()
        lock.lock()
        defer { lock.unlock() }
        if solids[id]?.stamp != stamp {
            let built = DeviceBuilder.build(frame, shadow: shadow)
            let shape = frame.kind.shape
            let e = shape.extent, m = shape.middle
            guard let entry = assemble(built.root, extent: SIMD3(Float(e.x), Float(e.y), Float(e.z)),
                                       middle: SIMD3(Float(m.x), Float(m.y), Float(m.z)), device: device,
                                       room: DeviceBuilder.studio, roomIntensity: Self.deviceRoomIntensity)
            else { return nil }
            solids[id] = (stamp, entry)
        }
        guard let entry = solids[id]?.model else { return nil }
        if let screen = entry.materials[DeviceBuilder.screenMaterial]?.first {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            if let picture, picture.width > 0, picture.height > 0 {
                let aspect = Double(picture.width) / Double(picture.height)
                let window = frame.fit(pictureAspect: aspect)
                    .window(pictureAspect: aspect, screenAspect: frame.kind.shape.screenAspect)
                screen.emission.contents = picture
                Self.filtersAsAScreen(screen.emission)
                screen.emission.contentsTransform = SCNMatrix4Mult(
                    SCNMatrix4MakeScale(window.scale.x, window.scale.y, 1),
                    SCNMatrix4MakeTranslation(window.offset.x, window.offset.y, 0))
            } else {
                screen.emission.contents = CGColor(gray: 0, alpha: 1)
                screen.emission.contentsTransform = SCNMatrix4Identity
            }
            SCNTransaction.commit()
            SCNTransaction.flush()
        }
        return render(entry, shot: shot, linearRead: true)
    }

    /// Where a device's screen shows in `drawDevice`'s picture of it, drawn
    /// through the same camera and pose: white over the screen and the black
    /// glass round it, black over the rest of the device, clear around it. The real light shines the
    /// screen with its own colours there rather than lighting it as paint
    /// (`LitStagePiece.shines`).
    public func drawDeviceScreenMask(layer id: UUID, frame: DeviceFrame, shot: Shot) -> CIImage? {
        guard let device, Self.drawable(shot) else { return nil }
        var hasher = Hasher()
        hasher.combine("device screen")
        hasher.combine(frame.kind)
        let stamp = hasher.finalize()
        lock.lock()
        defer { lock.unlock() }
        if screenMasks[id]?.stamp != stamp {
            let built = DeviceBuilder.build(frame, shadow: false)
            Self.paintAsScreenMask(built.root)
            let shape = frame.kind.shape
            let e = shape.extent, m = shape.middle
            guard let entry = assemble(built.root, extent: SIMD3(Float(e.x), Float(e.y), Float(e.z)),
                                       middle: SIMD3(Float(m.x), Float(m.y), Float(m.z)), device: device,
                                       room: nil)
            else { return nil }
            screenMasks[id] = (stamp, entry)
        }
        guard let entry = screenMasks[id]?.model else { return nil }
        var flat = shot
        flat.screens = [:]
        return render(entry, shot: flat, linearRead: true)
    }

    /// Every surface under `root` unlit: the screen and its glass white, the
    /// rest black.
    /// Each geometry is copied first, so nothing another drawing holds is
    /// touched.
    static func paintAsScreenMask(_ root: SCNNode) {
        func flat(_ white: Bool, named name: String?) -> SCNMaterial {
            let m = SCNMaterial()
            m.name = name
            m.lightingModel = .constant
            m.diffuse.contents = CGColor(gray: white ? 1 : 0, alpha: 1)
            return m
        }
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { material in
                flat(material.name == DeviceBuilder.screenMaterial || material.name == DeviceBuilder.glassMaterialName,
                     named: material.name)
            }
            node.geometry = geometry
        }
    }

    /// A screen's picture is usually far bigger than the screen is drawn
    /// (a Retina capture on a laptop a third of the frame across), and a
    /// texture shrunk without its smaller copies shows a beat pattern across
    /// fine detail (rows of text, a timeline's ticks): read it through its
    /// mipmaps, and along a screen seen at a slant, anisotropically.
    public static func filtersAsAScreen(_ property: SCNMaterialProperty) {
        property.minificationFilter = .linear
        property.magnificationFilter = .linear
        property.mipFilter = .linear
        property.maxAnisotropy = 16
    }

    /// How bright a device's studio room is.
    static let deviceRoomIntensity: CGFloat = 1.3
}
