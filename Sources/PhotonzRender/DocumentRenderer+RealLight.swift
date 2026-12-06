import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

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
        let canvas = document.canvasSize
        let extent = CGRect(x: 0, y: 0, width: canvas.width * contentScale, height: canvas.height * contentScale)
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
        let order = document.drawingOrder.filter(\.isVisible)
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
        // throws its own), as a card cut to its picture.
        var pieces: [LitStagePiece] = []
        for (index, layer) in order.dropFirst(setCount).enumerated() {
            var bare = layer
            bare.style.shadows = []
            guard let (drawn, frame) = picture(of: [bare]) else { continue }
            let name = "piece\(index)"
            pictures[name] = drawn
            pieces.append(LitStagePiece(name: name, frame: frame, lift: layer.turn3D?.depth ?? 0))
        }

        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: setName, pieces: pieces,
                                   seconds: Double(light.clockMS) / 1000)
        guard let frame = RealLightMemo.shared.trace(scene, size: size, finished: finished, pictures: pictures)
        else { return nil }
        let traced = CIImage(cgImage: frame)
        let fitted = traced.transformed(by: CGAffineTransform(scaleX: extent.width / traced.extent.width,
                                                              y: extent.height / traced.extent.height))
        if keeps { RealLightMemo.shared.keep(fitted, for: key) }
        return fitted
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

    func trace(_ scene: LitScene, size: CGSize, finished: Bool, pictures: [String: CGImage]) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if !tried {
            tried = true
            transport = LightTransport()
        }
        return transport?.render(scene, size: size, quality: finished ? .export : .canvas,
                                 pictures: pictures)?.image
    }

    /// Lets go of the tracer's textures and the kept frame, under memory
    /// pressure or when every window has closed.
    func letGo() {
        lock.lock()
        defer { lock.unlock() }
        last = nil
        pieces.removeAll()
        transport = nil
        tried = false
    }
}
