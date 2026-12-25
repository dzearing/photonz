import CoreGraphics
import Foundation
import PhotonzCore

// The continuity check's eyes (task `every-transition-is-one-continuous-tween-nothing`).
//
// Each piece a transition puts on screen is drawn ON ITS OWN, frame by frame,
// with every other piece hidden, by the very renderer the export uses, and
// measured: how much of the frame it covers, where, the box round what is
// seen of it, how bright and how crisp it is. Its opacity is read off the
// drawn document itself. So a shot that is left whole until something covers
// it, and then taken away, fails here even when the cover hides it in the
// real frame: the user's rule is that nothing is removed because something
// else is believed to cover it (2026-12-13).
//
// A piece is everything drawn under one name: a shot is its own name on
// either side of the cut (the clip on screen, or the partner that stands in
// for it), a title is its own name, what fills the space behind a move is
// "<shot> backdrop". `TransitionContinuity` (PhotonzCore) says which frames
// are weird.

public enum TransitionContinuitySampler {

    /// How many frames either side of a transition are sampled with it: the
    /// frame after it ends is where a piece left whole vanishes.
    public static let marginFrames = 3

    /// Every piece drawn over `stretch`, sampled at `fps` from a few frames
    /// before it to a few after, drawn `scale` times the document's size.
    public static func pieces(of document: PhotonzDocument, over stretch: TransitionStretch, store: ImageStore,
                              fps: Double = 30, scale: CGFloat = 0.25) -> [ContinuityPiece] {
        let frame = 1000 / fps
        let first = Int((Double(stretch.startMS) / frame).rounded(.down)) - marginFrames
        let last = Int((Double(stretch.endMS) / frame).rounded(.up)) + marginFrames
        let moments = (max(0, first)...max(0, last)).map { Int((Double($0) * frame).rounded()) }
        return pieces(of: document, atMS: moments, store: store, scale: scale)
    }

    /// Every piece drawn at any of `moments`, sampled at each.
    public static func pieces(of document: PhotonzDocument, atMS moments: [Int], store: ImageStore,
                              scale: CGFloat = 0.25) -> [ContinuityPiece] {
        pieces(ofFrames: moments.map { document.drawn(atTimeMS: $0) }, atMS: moments, store: store, scale: scale)
    }

    /// Every piece of `frames`, each a document already drawn at its moment
    /// in `moments` (one transition's frames built by hand, say), sampled at
    /// each.
    public static func pieces(ofFrames drawn: [PhotonzDocument], atMS moments: [Int], store: ImageStore,
                              scale: CGFloat = 0.25) -> [ContinuityPiece] {
        RoomyStack.run(nesting: drawn.map(\.groupNesting).max() ?? 0) {
            piecesWithRoom(ofFrames: drawn, atMS: moments, store: store, scale: scale)
        }
    }

    /// `pieces`, once it has room for the document's groups (`RoomyStack`).
    private static func piecesWithRoom(ofFrames drawn: [PhotonzDocument], atMS moments: [Int],
                                       store: ImageStore, scale: CGFloat) -> [ContinuityPiece] {
        let renderer = DocumentRenderer()
        var names: [String] = []
        for shown in drawn {
            for name in pieceNames(shown.layers) where !names.contains(name) { names.append(name) }
        }
        return names.map { name in
            let samples = drawn.map { shown -> ContinuitySample in
                let opacity = Self.opacity(of: name, in: shown.layers, parent: 1)
                guard opacity > 0.0005 else { return .absent }
                var alone = shown
                alone.layers = only(name, in: shown.layers)
                guard let image = renderer.render(alone, store: store, scale: scale) else { return .absent }
                var sample = measure(image, opacity: opacity)
                if sample.isPresent, shown.canvasSize.width > 0 {
                    sample.smear = Double(Self.smear(of: name, in: shown.layers)) / Double(shown.canvasSize.width)
                }
                return sample
            }
            return ContinuityPiece(name: name, frameMS: moments, samples: samples)
        }
    }

    /// Every weird frame of every transition in `document`.
    public static func faults(in document: PhotonzDocument, store: ImageStore, fps: Double = 30,
                              scale: CGFloat = 0.25) -> [(TransitionStretch, [ContinuityFault])] {
        document.transitionStretches.map { stretch in
            (stretch, TransitionContinuity.faults(in: pieces(of: document, over: stretch, store: store,
                                                             fps: fps, scale: scale)))
        }
    }

    // MARK: - Pieces

    /// The names of what draws a picture, leaves first-seen order.
    static func pieceNames(_ layers: [Layer]) -> [String] {
        var names: [String] = []
        for layer in layers where layer.isVisible {
            if case .sound = layer.content { continue }
            if layer.isGroup, !layer.children.isEmpty {
                for name in pieceNames(layer.children) where !names.contains(name) { names.append(name) }
            } else if !names.contains(layer.name) {
                names.append(layer.name)
            }
        }
        return names
    }

    /// How strongly the piece is drawn: the strongest of its leaves, each
    /// through the opacity of everything holding it.
    static func opacity(of name: String, in layers: [Layer], parent: Double) -> Double {
        var strongest = 0.0
        for layer in layers where layer.isVisible {
            let own = parent * layer.style.opacity
            if layer.isGroup, !layer.children.isEmpty {
                strongest = max(strongest, opacity(of: name, in: layer.children, parent: own))
            } else if layer.name == name {
                strongest = max(strongest, own)
            }
        }
        return strongest
    }

    /// The farthest any leaf of the piece travelled while the shutter was
    /// open, in canvas points, or what holds it did.
    static func smear(of name: String, in layers: [Layer], held: CGFloat = 0) -> CGFloat {
        var farthest: CGFloat = 0
        for layer in layers where layer.isVisible {
            let own = max(held, layer.motionSmear?.span ?? 0)
            if layer.isGroup, !layer.children.isEmpty {
                farthest = max(farthest, smear(of: name, in: layer.children, held: own))
            } else if layer.name == name {
                farthest = max(farthest, own)
            }
        }
        return farthest
    }

    /// `layers` with everything that is not the piece switched off, and the
    /// groups holding it kept as they are, so it is drawn exactly as it is in
    /// the whole frame.
    static func only(_ name: String, in layers: [Layer]) -> [Layer] {
        layers.map { layer in
            var kept = layer
            if layer.isGroup, !layer.children.isEmpty {
                kept.children = only(name, in: layer.children)
                if !kept.children.contains(where: \.isVisible) { kept.isVisible = false }
            } else if layer.name != name {
                kept.isVisible = false
            }
            return kept
        }
    }

    // MARK: - Measuring one picture

    /// One piece's frame, measured.
    static func measure(_ image: CGImage, opacity: Double) -> ContinuitySample {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew, w > 1, h > 1 else { return .absent }
        // What counts as seen of it is measured against its own strongest
        // pixel, so a piece faded to a tenth is still seen where it is
        // rather than dropping out of the measure while it is on screen.
        var strongest: UInt8 = 0
        for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] > strongest { strongest = pixels[i] }
        guard strongest > 1 else { return .absent }
        let edge = max(1, strongest / 10)
        var weight = 0.0, light = 0.0, sx = 0.0, sy = 0.0
        var minX = w, minY = h, maxX = -1, maxY = -1
        var luma = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let a = pixels[i + 3]
                guard a > 0 else { continue }
                let l = (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1])
                    + 0.0722 * Double(pixels[i + 2])) / 255
                let share = Double(a) / 255
                luma[y * w + x] = l
                weight += share
                light += l
                sx += share * Double(x)
                sy += share * Double(y)
                if a >= edge {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard weight > 0, maxX >= minX else { return .absent }
        // Crispness: how much the light changes from one pixel to the next,
        // its own outline included, for each unit of it drawn. Fading it
        // changes both alike, so only a blur or a smear takes it down. Too
        // faint to read below a few levels of 255.
        var edges = 0.0
        for y in 0..<(h - 1) {
            for x in 0..<(w - 1) {
                let i = y * w + x
                edges += abs(luma[i + 1] - luma[i]) + abs(luma[i + w] - luma[i])
            }
        }
        // The image's rows run top down here, and so does the document.
        let fw = Double(w), fh = Double(h)
        return ContinuitySample(opacity: opacity, coverage: weight / (fw * fh),
                                centre: CGPoint(x: sx / weight / fw, y: sy / weight / fh),
                                extent: CGRect(x: Double(minX) / fw, y: Double(minY) / fh,
                                               width: Double(maxX - minX + 1) / fw,
                                               height: Double(maxY - minY + 1) / fh),
                                brightness: light / weight,
                                sharpness: strongest >= 24 ? edges / weight : -1)
    }
}
