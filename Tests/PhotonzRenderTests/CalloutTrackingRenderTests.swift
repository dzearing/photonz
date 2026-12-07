import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import Testing

/// The measured bar for callouts (task
/// `callouts-and-keycaps-that-follow-the-app-shortcu`), read off rendered
/// frames rather than the model: through a 2x zoom and a camera push-in, the
/// callout's tip dot stays within 4 px of the mark painted into the footage on
/// every frame, while a label laid over the recording as a plain layer does not.
@Suite("A callout's tip stays on its spot in rendered frames")
struct CalloutTrackingRenderTests {

    static let size = CGSize(width: 640, height: 360)
    static let mark = CGPoint(x: 400, y: 150)

    /// Dark footage with a red mark at `mark`, as frame 0.
    static func footage(_ movie: MovieRef, in store: ImageStore) throws {
        let width = Int(size.width), height = Int(size.height)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.19, green: 0.19, blue: 0.2, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        // CoreGraphics counts up from the bottom.
        context.fillEllipse(in: CGRect(x: mark.x - 5, y: size.height - mark.y - 5, width: 10, height: 10))
        store.register(try #require(context.makeImage()), as: movie.frameRef(atSourceMS: 0))
    }

    /// A recording with a 2x zoom on the mark's side from 1 s to 4 s and a
    /// camera push-in from 1.5 s, and a callout on the mark from 0.5 s to 5 s
    /// with a green tip.
    static func document() throws -> (PhotonzDocument, MovieRef, callout: UUID) {
        let movie = MovieRef(pixelSize: size, durationMS: 6000)
        var document = PhotonzDocument.recording(movie, name: "Take")
        let clip = document.layers[0].id
        var zoom = ClipZoom(startMS: 1000, endMS: 4000, easeInMS: 700, easeOutMS: 700, scale: 2,
                            center: CGPoint(x: 0.6, y: 0.45))
        zoom.aimedAtWhatIsSeen = true
        document.updateLayer(id: clip) { $0.zooms = [zoom] }
        document.addCameraMove(.pushIn, atMS: 1500, durationMS: 2000)
        let made = document.addCallout(toClip: clip, recordingPoint: mark, atMS: 500, text: "Share",
                                       lengthMS: 4500, colorHex: "#2050FF")
        let callout = try #require(made)
        document.updateLayer(id: callout) { layer in
            guard case .annotation(var arrow) = layer.content else { return }
            arrow.headColorHex = "#00FF00"
            layer.content = .annotation(arrow)
        }
        return (document, movie, callout)
    }

    /// The middle of the pixels a test picks out, or nil where there are none.
    static func centre(_ image: CGImage, _ picks: (UInt8, UInt8, UInt8) -> Bool) -> CGPoint? {
        let bytes = FrameOnASurfaceTests.bytes(image)
        var sx = 0.0, sy = 0.0, n = 0.0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                if picks(bytes[i], bytes[i + 1], bytes[i + 2]) {
                    sx += Double(x) + 0.5
                    sy += Double(y) + 0.5
                    n += 1
                }
            }
        }
        guard n > 0 else { return nil }
        // Back to the canvas's points from the picture's pixels.
        let k = Double(size.width) / Double(image.width)
        return CGPoint(x: sx / n * k, y: sy / n * k)
    }

    static func isRed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { r > 180 && g < 90 && b < 90 }
    static func isGreen(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { g > 180 && r < 120 && b < 120 }

    /// The worst distance from the drawn tip to the mark across the
    /// callout's frames, and how far the mark travelled on screen.
    static func reading(_ document: PhotonzDocument, movie: MovieRef, callout: UUID,
                        from: Int, to: Int, every step: Int = 33) throws -> (worst: Double, travelled: Double, frames: Int) {
        let store = ImageStore()
        try footage(movie, in: store)
        let renderer = DocumentRenderer()
        var inHand = MovieFramesInHand()
        inHand.insert(movie: movie.id, frameIndex: 0)
        var worst = 0.0, travelled = 0.0, frames = 0
        var first: CGPoint?
        for ms in stride(from: from, through: to, by: step) {
            let drawn = document.drawn(atTimeMS: ms, framesInHand: inHand)
            var without = drawn
            without.updateLayer(id: callout) { $0.isVisible = false }
            let bare = try #require(renderer.render(without, store: store, scale: 1))
            let marked = try #require(renderer.render(drawn, store: store, scale: 1))
            guard let spot = centre(bare, isRed) else { continue }
            let tip = try #require(centre(marked, isGreen), "the tip is drawn at \(ms) ms")
            frames += 1
            worst = max(worst, hypot(tip.x - spot.x, tip.y - spot.y))
            if let first { travelled = max(travelled, hypot(spot.x - first.x, spot.y - first.y)) } else { first = spot }
        }
        return (worst, travelled, frames)
    }

    @Test func theTipStaysWithinFourPixelsThroughAZoomAndACameraMove() throws {
        let (document, movie, callout) = try Self.document()
        // After the way in, through the zoom, the push and the way out.
        let pinned = try Self.reading(document, movie: movie, callout: callout, from: 800, to: 4600)
        var plain = document
        plain.setFootagePin(callout, nil)
        // A plain label needs no more than every third frame to show it drifts.
        let unpinned = try Self.reading(plain, movie: movie, callout: callout, from: 800, to: 4600, every: 99)
        print("[callout tracking] pinned: worst \(String(format: "%.2f", pinned.worst)) px over \(pinned.frames) "
              + "frames, mark travelled \(String(format: "%.1f", pinned.travelled)) px; plain layer: worst "
              + "\(String(format: "%.1f", unpinned.worst)) px")
        #expect(pinned.frames > 100)
        #expect(pinned.travelled > 30)
        #expect(pinned.worst <= 4)
        #expect(unpinned.worst > 4)
    }
}
