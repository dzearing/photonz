import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import SceneKit

// MARK: - A document traced by real light
//
// Where a document's scene light is a real one (`SceneLight.real`), its frame
// is not composited at all: its pieces are stood up in a room (`LitStage`)
// and the picture is traced from the light through the air
// (`LightTransport`). The set (what fills the frame at the bottom of the
// stack) is the wall; every other top-level piece is drawn alone, with its
// own styling but without any painted shadow (the light throws the real
// one), and becomes a card cut to that picture.
//
// The canvas gets a quick look, a few samples at no more than
// `previewLongestSide` pixels and stretched to fit; a still picture or an
// export gets every sample at full size (`finishesRealLight`). The last frame
// is kept while the same document is asked for again, so a canvas redrawn
// for anything but a change does not trace it again.

extension DocumentRenderer {
    /// The longest side of the canvas's quick look, in pixels.
    static let previewLongestSide: CGFloat = 1280
    /// The share of the canvas a piece at the bottom of the stack must cover
    /// to be part of the set rather than a piece in front of it.
    static let setShare: CGFloat = 0.95

    func realLightImage(_ document: PhotonzDocument, light: SceneLight, store: ImageStore,
                        contentScale: CGFloat, magnifyNearest: Bool, inPassing: Bool) -> CIImage? {
        // The document comes magnified to the render's own units (its canvas
        // is the picture's size already, `contentScale` only says by how
        // much), as every composite does.
        let canvas = document.canvasSize
        let extent = CGRect(origin: .zero, size: canvas)
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        let finished = finishesRealLight
        let key = RealLightKey(document: document, scale: contentScale, finished: finished)
        // A document with time in it can change its pictures without
        // changing itself (a clip's next frame), so only a still one is kept.
        let keeps = !document.isDrawnOverTime
        if keeps, let hit = RealLightMemo.shared.frame(for: key) { return hit }

        let playing = document.isDrawnOverTime ? playing(document, inPassing: inPassing) : nil
        // The size it is traced at: the quick look no bigger than
        // `previewLongestSide`, and the pieces' pictures drawn at that size
        // too, never larger than they will be seen.
        var size = extent.size
        if !finished {
            let longest = max(size.width, size.height)
            if longest > Self.previewLongestSide {
                let shrink = Self.previewLongestSide / longest
                size = CGSize(width: (size.width * shrink).rounded(), height: (size.height * shrink).rounded())
            }
        }
        let shrink = CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height)
        let small = CGRect(origin: .zero, size: size)
        func picture(of layers: [Layer]) -> (CGImage, CGRect)? {
            let key = RealLightMemo.PieceKey(layers: layers, canvas: canvas, scale: contentScale, size: size)
            if keeps, let hit = RealLightMemo.shared.piece(for: key) { return hit }
            let image = compositeLayers(layers, origin: .zero, onto: CIImage(color: .clear).cropped(to: extent),
                                        underlay: nil, in: document, store: store, clip: extent,
                                        onDesignedSurface: false, contentScale: contentScale,
                                        magnifyNearest: magnifyNearest, projection: nil, playing: playing)
                .transformed(by: shrink)
            let box = image.extent.intersection(small).integral.intersection(small)
            guard !box.isNull, box.width >= 1, box.height >= 1,
                  let drawn = context.createCGImage(image, from: box) else { return nil }
            // Core Image's origin is the bottom left; the stage's frames are
            // the canvas's, top-left, in points.
            let points = CGSize(width: canvas.width / size.width, height: canvas.height / size.height)
            let frame = CGRect(x: box.minX * points.width, y: (size.height - box.maxY) * points.height,
                               width: box.width * points.width, height: box.height * points.height)
            if keeps { RealLightMemo.shared.keep(piece: (drawn, frame), for: key) }
            return (drawn, frame)
        }

        // The set: the run at the bottom of the stack that fills the frame.
        // A sound layer (the edit's music) draws nothing; at the bottom of the
        // stack it would otherwise end the set before it starts and turn the
        // wall into a card standing in front of everything laid near it.
        let order = document.drawingOrder.filter { layer in
            if case .sound = layer.content { return false }
            return layer.isVisible
        }
        let whole = CGRect(origin: .zero, size: canvas)
        var setCount = 0
        for layer in order {
            let box = layer.frame.intersection(whole)
            guard !box.isNull, box.width * box.height >= whole.width * whole.height * Self.setShare else { break }
            setCount += 1
        }
        var pictures: [String: CGImage] = [:]
        var setName: String?
        if setCount > 0, let (set, _) = picture(of: Array(order.prefix(setCount))) {
            setName = "set"
            pictures["set"] = set
        }

        // Every other piece, alone and without a painted shadow (the light
        // throws its own), as a card cut to its picture; a 3D model or an
        // extruded layer as its own mesh, so the light meets its real shape.
        var pieces: [LitStagePiece] = []
        var meshes: [String: LitMesh] = [:]
        for (index, layer) in order.dropFirst(setCount).enumerated() {
            if let mesh = litMesh(for: layer, in: document, store: store, contentScale: contentScale) {
                let name = "piece\(index)"
                meshes[name] = mesh
                let pose = layer.modelPose
                let e = mesh.extent
                pieces.append(LitStagePiece(
                    name: name, frame: layer.frame, lift: layer.turn3D?.depth ?? 0,
                    solid: LitStageSolid(mesh: name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                         tip: pose.rotationX, swing: pose.rotationY)))
                continue
            }
            var bare = layer
            bare.style.shadows = []
            guard let (drawn, frame) = picture(of: [bare]) else { continue }
            let name = "piece\(index)"
            pictures[name] = drawn
            pieces.append(LitStagePiece(name: name, frame: frame, lift: layer.turn3D?.depth ?? 0))
        }

        // Seen through the document's own camera: a pan, push, zoom, roll,
        // tip or swing moves the lit room on screen as it moves an unlit
        // canvas (`LitStage.camera(seenAs:)`).
        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: setName, pieces: pieces,
                                   seconds: Double(light.clockMS) / 1000, view: document.camera)
        let focus = document.camera?.focus.flatMap { $0.amount > 0 ? $0 : nil }
        // The trace is kept while only the focus changes, so pulling focus
        // on a still softens the same frame again instead of tracing it.
        var unfocused = document
        unfocused.camera?.focus = nil
        unfocused.camera?.frameSmear = nil
        let traceKey = RealLightKey(document: unfocused, scale: contentScale, finished: finished)
        let kept = keeps ? RealLightMemo.shared.traced(for: traceKey) : nil
        guard let frame = kept.flatMap({ focus == nil || $0.depth != nil ? $0 : nil })
                ?? RealLightMemo.shared.trace(scene, size: size, finished: finished, pictures: pictures,
                                              meshes: meshes, depths: focus != nil)
        else { return nil }
        if keeps { RealLightMemo.shared.keep(traced: frame, for: traceKey) }
        var traced = CIImage(cgImage: frame.image)
        // The camera's depth of field, by how far each pixel's point stands
        // from the focus (`RealLightFocus`).
        if let focus, let depth = frame.depth {
            let w = frame.image.width, h = frame.image.height
            let slices = RealLightFocus.slices(depth: depth, width: w, height: h, camera: scene.camera,
                                               canvas: canvas, focus: focus,
                                               pixelsPerPoint: Double(w) / Double(extent.width))
            traced = RealLightFocus.focused(traced, slices: slices, width: w, height: h)
        }
        let fitted = traced.transformed(by: CGAffineTransform(scaleX: extent.width / traced.extent.width,
                                                              y: extent.height / traced.extent.height))
        if keeps { RealLightMemo.shared.keep(fitted, for: key) }
        return fitted
    }
}

extension DocumentRenderer {
    /// A model layer's meshes, its screens wearing what their layers show,
    /// or an extruded layer's block: nil for any other layer.
    /// `layer` comes magnified by `contentScale`, as the render draws it; an
    /// extruded block is built at the layer's own size, as its painted
    /// picture is, so zooming never builds it again.
    func litMesh(for layer: Layer, in document: PhotonzDocument, store: ImageStore,
                 contentScale: CGFloat = 1) -> LitMesh? {
        if let model = layer.model {
            guard let data = store.modelData(for: model.asset) else { return nil }
            let mesh = RealLightMemo.shared.mesh(for: .model(model.asset.id)) {
                LitMesh.make(modelData: data, fileExtension: model.asset.fileExtension)
            }
            var screens: [String: CGImage] = [:]
            for screen in model.screens ?? [] {
                guard let source = document.layer(id: screen.source),
                      case .image(let ref) = source.content, source.model == nil,
                      let picture = store.image(for: ref) else { continue }
                screens[screen.material] = picture
            }
            return mesh?.dressed(screens: screens)
        }
        guard let extrusion = layer.drawnExtrusion, layer.frame.width > 0, layer.frame.height > 0 else { return nil }
        let scale = contentScale > 0 && contentScale.isFinite ? contentScale : 1
        let box = CGSize(width: layer.frame.width / scale, height: layer.frame.height / scale)
        let (flat, stamp) = Self.flatSolid(extrusion, layer: layer, boxInPoints: box, contentScale: scale)
        let made = RealLightMemo.shared.mesh(for: .solid(layer.id, stamp)) {
            guard let shape = Self.buildSolid(flat, extrusion: extrusion, boxInPoints: box, stamp: stamp,
                                              store: store),
                  let node = shape.node() else { return nil }
            let root = SCNNode()
            root.addChildNode(node)
            return LitMesh.make(from: root, box: SIMD3(Float(box.width), Float(box.height),
                                                       Float(max(extrusion.depth, 0))))
        }
        // A Glass block is real glass under a real light: it bends what is
        // seen through it and gathers light into bright patches, tinted by
        // its colour. (The painted look draws it as smoked glass, opaque.)
        guard var mesh = made, extrusion.finish == .glass else { return made }
        for i in mesh.surfaces.indices { mesh.surfaces[i].transmission = 1 }
        return mesh
    }
}

/// What a traced frame was traced for.
struct RealLightKey: Hashable {
    let document: PhotonzDocument
    let scale: CGFloat
    let finished: Bool
}

/// The one tracer every renderer shares (its pipelines take a moment to
/// make, and the graphics chip runs one frame at a time anyway), and the last
/// frame it traced. Guarded by a lock: canvases, tiles and exports all draw
/// from their own threads.
final class RealLightMemo: @unchecked Sendable {
    static let shared = RealLightMemo()
    private let lock = NSLock()
    private var transport: LightTransport?
    private var tried = false
    private var last: (key: RealLightKey, image: CIImage)?
    /// The last frame as traced, before the lens: what a focus pull on a
    /// still softens again.
    private var lastTraced: (key: RealLightKey, frame: LightTransport.Frame)?

    func traced(for key: RealLightKey) -> LightTransport.Frame? {
        lock.lock()
        defer { lock.unlock() }
        return lastTraced?.key == key ? lastTraced?.frame : nil
    }

    func keep(traced frame: LightTransport.Frame, for key: RealLightKey) {
        lock.lock()
        defer { lock.unlock() }
        lastTraced = (key, frame)
    }

    /// A piece's picture as the stage draws it: what it is, on what canvas,
    /// at what magnification and traced at what size.
    struct PieceKey: Hashable {
        let layers: [Layer]
        let canvas: CGSize
        let scale: CGFloat
        let size: CGSize
    }
    /// Pieces' pictures, kept while only the light changes, so dragging the
    /// light's angle traces again without drawing every piece again.
    private var pieces: [PieceKey: (CGImage, CGRect)] = [:]
    /// The most pieces kept.
    static let mostPieces = 48

    func piece(for key: PieceKey) -> (CGImage, CGRect)? {
        lock.lock()
        defer { lock.unlock() }
        return pieces[key]
    }

    func keep(piece: (CGImage, CGRect), for key: PieceKey) {
        lock.lock()
        defer { lock.unlock() }
        if pieces.count >= Self.mostPieces { pieces.removeAll() }
        pieces[key] = piece
    }

    func frame(for key: RealLightKey) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        return last?.key == key ? last?.image : nil
    }

    func keep(_ image: CIImage, for key: RealLightKey) {
        lock.lock()
        defer { lock.unlock() }
        last = (key, image)
    }

    func trace(_ scene: LitScene, size: CGSize, finished: Bool, pictures: [String: CGImage],
               meshes: [String: LitMesh] = [:], depths: Bool = false) -> LightTransport.Frame? {
        lock.lock()
        defer { lock.unlock() }
        if !tried {
            tried = true
            transport = LightTransport()
        }
        return transport?.render(scene, size: size, quality: finished ? .export : .canvas,
                                 pictures: pictures, meshes: meshes, depths: depths)
    }

    /// Which solid a mesh was read for: a model file, or a layer extruded
    /// with everything it was built from.
    enum MeshKey: Hashable {
        case model(UUID)
        case solid(UUID, Int)
    }
    /// Meshes read, kept while their pieces are drawn. A model is read once,
    /// not every frame; the oldest goes when there are too many.
    private var meshes: [MeshKey: LitMesh] = [:]
    private var meshOrder: [MeshKey] = []
    /// The most meshes kept (a few megabytes each).
    static let mostMeshes = 6

    func mesh(for key: MeshKey, make: () -> LitMesh?) -> LitMesh? {
        lock.lock()
        if let hit = meshes[key] {
            meshOrder.removeAll { $0 == key }
            meshOrder.append(key)
            lock.unlock()
            return hit
        }
        lock.unlock()
        // Read outside the lock: a big file takes a moment.
        guard let made = make() else { return nil }
        lock.lock()
        defer { lock.unlock() }
        meshes[key] = made
        meshOrder.removeAll { $0 == key }
        meshOrder.append(key)
        while meshOrder.count > Self.mostMeshes { meshes[meshOrder.removeFirst()] = nil }
        return made
    }

    /// Lets go of the tracer's textures and the kept frame, under memory
    /// pressure or when every window has closed.
    func letGo() {
        lock.lock()
        defer { lock.unlock() }
        last = nil
        lastTraced = nil
        pieces.removeAll()
        meshes.removeAll()
        meshOrder.removeAll()
        transport = nil
        tried = false
    }
}
