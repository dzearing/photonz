import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import PhotonzRender
import Testing

/// **A focus pull keyed on the camera racks across a scene lit by real light,
/// in the exported movie** (`depth-of-field-and-motion-blur-on-a-scene-lit-by`).
///
/// A real MP4 is written the way Export writes one (every sample traced,
/// each frame drawn straight into the encoder's buffer), opened again, and
/// its first and last frames measured: the wall is sharp and the card soft
/// at the start, the other way round at the end.
///
/// `PHOTONZ_LENS_REEL=<file.mp4>` also writes a longer 720p reel of a lit
/// layout to that file, focus racked across three depths and a whip at the
/// end, for looking at.
@Suite("Real light: a focus pull in the movie", .serialized)
struct RealLightLensExportTests {

    static func checker(_ width: Int, _ height: Int, cell: Int) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where ((x / cell) + (y / cell)) % 2 == 0 {
                let i = (y * width + x) * 4
                bytes[i] = 20; bytes[i + 1] = 20; bytes[i + 2] = 20
            }
        }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    static func lit(_ document: inout PhotonzDocument, haze: Double = 0, dust: Double = 0) {
        document.turnLight(on: true)
        document.light?.angle = 150
        document.light?.altitude = 40
        document.light?.softness = 0.3
        document.light?.dust = dust
        document.setLightKind(.spot)
        document.light?.haze = haze
    }

    /// The frame of `movie` nearest `ms`, as rgba bytes.
    static func frame(_ movie: URL, atMS ms: Int) async throws -> (bytes: [UInt8], width: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(value: CMTimeValue(ms), timescale: 1000))
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (bytes, w)
    }

    /// The mean step between green neighbours in a square round `centre`.
    static func detail(_ frame: (bytes: [UInt8], width: Int), at centre: CGPoint, radius: Int = 12) -> Double {
        var sum = 0.0, n = 0
        func g(_ x: Int, _ y: Int) -> Int { Int(frame.bytes[(y * frame.width + x) * 4 + 1]) }
        let cx = Int(centre.x), cy = Int(centre.y)
        for y in (cy - radius)...(cy + radius) {
            for x in (cx - radius)...(cx + radius) {
                sum += Double(abs(g(x, y) - g(x + 1, y)) + abs(g(x, y) - g(x, y + 1)))
                n += 1
            }
        }
        return sum / Double(max(n, 1))
    }

    /// Writes `document` the way Export does, to `url`.
    static func export(_ document: PhotonzDocument, store: ImageStore, to url: URL) async throws {
        let plan = DocumentVideoExport.plan(durationMS: document.documentDurationMS,
                                            canvasSize: document.canvasSize, format: .mp4, quality: .high)
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = true
        try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: url,
                                            pictures: .drawnInto { ms, buffer in
            renderer.render(document.drawn(atTimeMS: ms), store: store, scale: 1, into: buffer)
        })
    }

    @Test("Focus keyed from the wall to the card racks the sharp plane across the lit scene in the file")
    func focusPullInTheMovie() async throws {
        let canvas = CGSize(width: 480, height: 270)
        let card = CGRect(x: 290, y: 30, width: 140, height: 110)
        let store = ImageStore()
        var document = PhotonzDocument(canvasSize: canvas)
        var piece = Layer(name: "Card", content: .image(store.register(Self.checker(140, 110, cell: 3))), frame: card)
        piece.turn3D = LayerTurn3D(depth: 150)
        document.layers = [Layer(name: "Wall", content: .image(store.register(Self.checker(480, 270, cell: 3))),
                                 frame: CGRect(origin: .zero, size: canvas)), piece]
        document.durationMS = 1200
        Self.lit(&document)
        // As an agent racks focus: a key on the wall, a key on the card.
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 100, focusDepth: 0, focusBlur: 20)).get()
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 1000, focusDepth: 150)).get()

        let url = TestTone.scratch().appendingPathComponent("lit-focus-pull.mp4")
        try await Self.export(document, store: store, to: url)

        let wallAt = CGPoint(x: 120, y: 190), cardAt = CGPoint(x: card.midX, y: card.midY)
        let start = try await Self.frame(url, atMS: 100), end = try await Self.frame(url, atMS: 1100)
        let wall = (Self.detail(start, at: wallAt), Self.detail(end, at: wallAt))
        let lifted = (Self.detail(start, at: cardAt), Self.detail(end, at: cardAt))
        print(String(format: "[lens] movie: wall %.1f -> %.1f, card %.1f -> %.1f", wall.0, wall.1, lifted.0, lifted.1))
        #expect(wall.0 > wall.1 * 2, "the wall is sharp at the start and soft at the end: \(wall)")
        #expect(lifted.1 > lifted.0 * 2, "the card is soft at the start and sharp at the end: \(lifted)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LENS_REEL"] != nil))
    func reel() async throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_LENS_REEL"] ?? "")
        let canvas = CGSize(width: 1280, height: 720)
        func rect(_ frame: CGRect, _ fill: String, _ name: String) -> Layer {
            Layer(name: name, content: .annotation(AnnotationContent(
                shape: .rectangle, strokeWidth: 0, colorHex: fill, start: .zero,
                end: CGPoint(x: frame.width, y: frame.height), fillColorHex: fill)), frame: frame)
        }
        var words = Layer(name: "Words", content: .text(TextContent(string: "Focus", fontSize: 150, colorHex: "#F4EFE6")),
                          frame: CGRect(x: 110, y: 110, width: 520, height: 190))
        words.turn3D = LayerTurn3D(depth: 0)
        var card = rect(CGRect(x: 720, y: 250, width: 380, height: 260), "#D9CBB4", "Card")
        card.turn3D = LayerTurn3D(depth: 140)
        var dot = Layer(name: "Dot", content: .annotation(AnnotationContent(
            shape: .ellipse, strokeWidth: 0, colorHex: "#E0703A", start: .zero,
            end: CGPoint(x: 190, y: 190), fillColorHex: "#E0703A")),
            frame: CGRect(x: 300, y: 400, width: 190, height: 190))
        dot.turn3D = LayerTurn3D(depth: 280)
        let store = ImageStore()
        var document = PhotonzDocument(canvasSize: canvas)
        document.layers = [Layer(name: "Set", content: .image(store.register(Self.checker(1280, 720, cell: 24))),
                                 frame: CGRect(origin: .zero, size: canvas)), words, card, dot]
        document.durationMS = 4200
        Self.lit(&document, haze: 0.35, dust: 0.3)
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 300, focusDepth: 0, focusBlur: 6)).get()
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 1300, focusDepth: 280)).get()
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 2300, focusDepth: 140)).get()
        _ = try document.agentSetCamera(AgentCameraCall(atMS: 3400, move: .whipLeft)).get()
        try await Self.export(document, store: store, to: out)
    }
}
