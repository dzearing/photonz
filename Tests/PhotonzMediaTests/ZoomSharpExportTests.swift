import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import PhotonzCore
@testable import PhotonzMedia
@testable import PhotonzRender
import Testing

/// **A slow zoom on a screenshot is as sharp in the exported file as a still**
/// (task `a-slow-zoom-on-a-screenshot-glides-and-stays-sha`).
///
/// The scene of `ZoomGlideTests`: a Retina screenshot of small type on a 1080p
/// video, Scale keyed 100% to 120% over eight seconds. A second of the middle
/// of it is written to a real MP4 twice, once as it plays and once with every
/// frame drawn as a still picture at the same size, and the type's edge
/// strength is read back off both files. Softening it by half a pixel to make
/// it glide kept 0.69 of the still's and the user called it "REALLY blurry".
@Suite("A slow zoom on a screenshot is as sharp in the file as a still", .serialized)
struct ZoomSharpExportTests {

    static let folder = TestTone.scratch()
    static let canvas = CGSize(width: 1920, height: 1080)
    static let shotSize = CGSize(width: 3024, height: 1964)

    /// Light grey with rows of 22 pixel type (11pt at 2x), dark on it.
    static func screenshot() -> CGImage? {
        let width = Int(shotSize.width), height = Int(shotSize.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0.94, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)
        ]
        let line = "The quick brown fox jumps over the lazy dog 0123456789 Settings Window Help Edit View"
        var y = 200.0
        while y < Double(height) - 200 {
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes))
            context.textPosition = CGPoint(x: 200, y: y)
            CTLineDraw(text, context)
            y += 30
        }
        return context.makeImage()
    }

    static func document(ref: ImageRef) -> PhotonzDocument {
        let width = shotSize.width * canvas.height / shotSize.height
        var layer = Layer(name: "Screenshot", content: .image(ref),
                          frame: CGRect(x: (canvas.width - width) / 2, y: 0, width: width, height: canvas.height))
        layer.style.shadows = []
        layer.motions = [LayerMotion(property: .scale, from: .number(100), to: .number(120),
                                     timing: MotionTiming(startMS: 0, durationMS: 8000),
                                     curve: .linear, repeats: .once)]
        var doc = PhotonzDocument(canvasSize: canvas, layers: [layer])
        doc.durationMS = 8000
        return doc
    }

    /// The document at a moment drawn as a still picture: the same frame,
    /// with no time, so nothing in it is drawn for playing.
    static func still(_ doc: PhotonzDocument, atMS ms: Int) -> PhotonzDocument {
        var still = doc.drawn(atTimeMS: ms)
        still.durationMS = nil
        for index in still.layers.indices { still.layers[index].motions = [] }
        return still
    }

    /// Writes a second of the zoom from 3 s, each frame drawn by `draw`.
    static func write(_ name: String, draw: @escaping @Sendable (Int) -> CGImage?) async throws -> URL {
        let plan = DocumentVideoExport.plan(durationMS: 1000, canvasSize: canvas, format: .mp4, quality: .high)
        let out = folder.appendingPathComponent(name)
        try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: out) { ms in
            draw(3000 + ms)
        }
        return out
    }

    /// The type's edge strength in the file at `seconds`: the mean difference
    /// between neighbouring pixels' luminance over the middle of the type.
    static func edgeStrength(of url: URL, atSeconds seconds: Double) async throws -> Double {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let width = frame.width, height = frame.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw TestTone.Failure.noBuffer }
        func luma(_ x: Int, _ y: Int) -> Double {
            let i = (y * width + x) * 4
            return 0.299 * Double(data[i]) + 0.587 * Double(data[i + 1]) + 0.114 * Double(data[i + 2])
        }
        // The middle of the type at every moment of the second written.
        var sum = 0.0, count = 0
        for y in 200..<850 {
            for x in 300..<720 {
                sum += abs(luma(x + 1, y) - luma(x, y)) + abs(luma(x, y + 1) - luma(x, y))
                count += 1
            }
        }
        return sum / Double(count)
    }

    @Test("Small type in the exported zoom keeps nine tenths of a still's edge strength")
    func typeIsAsSharpInTheFileAsAStill() async throws {
        let store = ImageStore()
        let ref = store.register(try #require(Self.screenshot()))
        let doc = Self.document(ref: ref)
        let playing = try await Self.write("playing.mp4") { ms in
            DocumentRenderer(compositing: .sRGB).render(doc.drawn(atTimeMS: ms), store: store)
        }
        let still = try await Self.write("still.mp4") { ms in
            DocumentRenderer(compositing: .sRGB).render(Self.still(doc, atMS: ms), store: store)
        }
        let softened = try await Self.write("softened.mp4") { ms in
            let renderer = DocumentRenderer(compositing: .sRGB)
            renderer.shrinksByAveraging = false
            return renderer.render(doc.drawn(atTimeMS: ms), store: store)
        }
        for seconds in [0.25, 0.5, 0.75] {
            let stillEdge = try await Self.edgeStrength(of: still, atSeconds: seconds)
            let playingEdge = try await Self.edgeStrength(of: playing, atSeconds: seconds)
            let softenedEdge = try await Self.edgeStrength(of: softened, atSeconds: seconds)
            print(String(format: "ZOOMSHARP file at %.2f s: still %.2f, playing %.2f (%.3f), softened %.2f (%.3f)",
                         seconds, stillEdge, playingEdge, playingEdge / stillEdge,
                         softenedEdge, softenedEdge / stillEdge))
            if DocumentRenderer.areaShrinkKernel != nil {
                #expect(playingEdge >= 0.9 * stillEdge, "at \(seconds) s")
            }
        }
    }
}
