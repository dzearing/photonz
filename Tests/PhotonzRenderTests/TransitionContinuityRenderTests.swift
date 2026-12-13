import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import Testing

/// The continuity check of task `every-transition-is-one-continuous-tween-nothing`,
/// on the real renderer: each piece of a transition drawn on its own, frame
/// by frame at 30 a second, with everything else hidden, so a piece left
/// whole for another to cover and then taken away fails even where the cover
/// hides it (the user, 2026-12-13: "we don't hope that something is covered up
/// before removing it. We tween it out").
///
/// Before the task (2026-12-13), the BeepBox reel a fresh agent made from the
/// shipped skill failed it at every one of its four transitions: the grid
/// left whole until it vanished on the frame after the push in depth
/// (5.167 s), a line of words vanishing on the cut, the whip pan's shots cut
/// to a flat window that switched on at 13.700 s and off at 14.100 s, the
/// slide's outgoing shot and its shade vanishing at 18.233 s
/// (`queue/audits/2026-12-13-every-transition-is-one-continuous-tween.json`).
@Suite("Every transition is one continuous tween, as drawn")
struct TransitionContinuityRenderTests {

    static let canvas = CGSize(width: 480, height: 270)

    /// A picture with something in it to be crisp about: a dark panel of
    /// rows and coloured marks, tinted by `seed`.
    static func picture(_ seed: Int, size: CGSize, store: ImageStore, as ref: ImageRef? = nil) throws -> ImageRef {
        let w = Int(size.width), h = Int(size.height)
        let context = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let tint = [[0.2, 0.75, 0.8], [0.85, 0.55, 0.25], [0.55, 0.4, 0.9], [0.35, 0.85, 0.45]][seed % 4]
        context.setFillColor(CGColor(gray: 0.1 + 0.03 * Double(seed % 3), alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let rows = 14
        for row in 0..<rows {
            let y = h * row / rows
            context.setFillColor(row % 4 == seed % 4 ? CGColor(red: 0.6, green: 0.45, blue: 0.2, alpha: 1)
                                 : CGColor(gray: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: y + h / rows / 3, width: w, height: max(1, h / rows / 3)))
        }
        context.setFillColor(CGColor(red: tint[0], green: tint[1], blue: tint[2], alpha: 1))
        for mark in 0..<9 {
            let x = (w * (mark * 37 + seed * 11) / 300) % max(1, w - w / 10)
            let y = (h * (mark * 53 + seed * 17) / 400) % max(1, h - h / 14)
            context.fill(CGRect(x: x, y: y, width: w / 14, height: h / 28))
        }
        let image = try #require(context.makeImage())
        if let ref {
            store.register(image, as: ref)
            return ref
        }
        return store.register(image)
    }

    // MARK: - Every built-in transition

    /// The two ways two shots meet: on one full frame, and as two framed
    /// cards tilted different ways in different places (the BeepBox reel's
    /// shape, and every reel made of screenshots on a backdrop).
    enum Layout: String, CaseIterable { case fullFrame, framedCards }

    static func shots(_ layout: Layout, store: ImageStore) throws -> (Layer, Layer) {
        switch layout {
        case .fullFrame:
            let a = try picture(0, size: canvas, store: store), b = try picture(1, size: canvas, store: store)
            return (Layer(name: "Outgoing", content: .image(a), frame: CGRect(origin: .zero, size: canvas)),
                    Layer(name: "Incoming", content: .image(b), frame: CGRect(origin: .zero, size: canvas)))
        case .framedCards:
            let a = try picture(2, size: CGSize(width: 400, height: 380), store: store)
            let b = try picture(3, size: CGSize(width: 440, height: 220), store: store)
            var out = Layer(name: "Outgoing", content: .image(a), frame: CGRect(x: 230, y: 40, width: 200, height: 190))
            var into = Layer(name: "Incoming", content: .image(b), frame: CGRect(x: 40, y: 80, width: 220, height: 110))
            out.turn3D = LayerTurn3D(rotationX: 4, rotationY: -18, depth: 30)
            into.turn3D = LayerTurn3D(rotationX: 6, rotationY: 22, depth: 30)
            return (out, into)
        }
    }

    static func ground() -> Layer {
        Layer(name: "Ground", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#1B1D3A", start: .zero,
            end: CGPoint(x: canvas.width, y: canvas.height), fillColorHex: "#1B1D3A")),
              frame: CGRect(origin: .zero, size: canvas))
    }

    /// Every frame of `kind` at its usual length and curve, a few frames
    /// either side, as a cut at one second draws it.
    static func faults(_ kind: ClipTransitionKind, _ layout: Layout, store: ImageStore) throws -> [ContinuityFault] {
        let (out, into) = try shots(layout, store: store)
        let transition = ClipTransition(kind: kind)
        let cut = 1000
        let first = Int((Double(cut - transition.beforeMS) * 0.03).rounded(.down)) - 3
        let last = Int((Double(cut + transition.holdMS + transition.afterMS) * 0.03).rounded(.up)) + 3
        let moments = (first...last).map { Int((Double($0) / 0.03).rounded()) }
        let frames = moments.map { ms -> PhotonzDocument in
            let drawn = Layer.transitionFrame(transition, atMS: ms, cutAtMS: cut, outgoing: out, incoming: into,
                                              canvas: canvas)
            return PhotonzDocument(canvasSize: canvas, layers: drawn)
        }
        let pieces = TransitionContinuitySampler.pieces(ofFrames: frames, atMS: moments, store: store, scale: 0.5)
        return TransitionContinuity.faults(in: pieces)
    }

    @Test("Every built-in transition, between two full-frame shots and between two framed cards apart, has no weird frame",
          arguments: Layout.allCases)
    func everyKind(_ layout: Layout) throws {
        let store = ImageStore()
        var found: [String] = []
        for kind in ClipTransitionKind.allCases {
            for fault in try Self.faults(kind, layout, store: store) {
                found.append("\(kind.title): \(fault.summary)")
            }
        }
        #expect(found.isEmpty, "\(found.count) weird frames:\n\(found.joined(separator: "\n"))")
    }

    // MARK: - The BeepBox reel

    /// The BeepBox reel's own document, as the fresh agent left it on
    /// 2026-12-13, its four screenshots stood in for by drawn panels of the
    /// same size (the pictures are not ours to ship).
    static func beepBox(store: ImageStore) throws -> PhotonzDocument {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/beepbox-reel-document", withExtension: "json"))
        let document = try JSONDecoder().decode(PhotonzDocument.self, from: Data(contentsOf: url))
        var refs: [ImageRef] = []
        func collect(_ layers: [Layer]) {
            for layer in layers {
                if case .image(let ref) = layer.content, !refs.contains(ref) { refs.append(ref) }
                collect(layer.children)
            }
        }
        collect(document.layers)
        for (index, ref) in refs.enumerated() {
            _ = try picture(index, size: ref.pixelSize, store: store, as: ref)
        }
        return document
    }

    @Test("The BeepBox reel's four transitions have no weird frame")
    func beepBoxReel() throws {
        let store = ImageStore()
        let document = try Self.beepBox(store: store)
        let stretches = document.transitionStretches
        #expect(stretches.map(\.kind) == [.pushInDepth, .whipPan, .slide, .pushInDepth])
        var found: [String] = []
        for stretch in stretches {
            let pieces = TransitionContinuitySampler.pieces(of: document, over: stretch, store: store, scale: 0.2)
            for fault in TransitionContinuity.faults(in: pieces) { found.append("\(stretch.summary): \(fault.summary)") }
        }
        #expect(found.isEmpty, "\(found.count) weird frames:\n\(found.joined(separator: "\n"))")
    }

    @Test("Hidden behind nothing, the outgoing grid of the first push in depth goes down before it goes")
    func outgoingLeavesOnItsOwn() throws {
        let store = ImageStore()
        let document = try Self.beepBox(store: store)
        let stretch = try #require(document.transitionStretches.first)
        let pieces = TransitionContinuitySampler.pieces(of: document, over: stretch, store: store, scale: 0.2)
        let grid = try #require(pieces.first { $0.name == stretch.outgoing })
        // Its last frame on screen is already faint: never whole and then gone.
        let lastSeen = try #require(grid.samples.lastIndex { $0.isPresent })
        #expect(grid.samples[lastSeen].opacity < 0.15)
        let opacities = grid.samples.map(\.opacity)
        #expect(zip(opacities, opacities.dropFirst()).allSatisfy { $1 <= $0 + 0.001 })
    }
}
