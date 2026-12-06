import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Bloom does not jitter while the camera moves (`light-shafts-and-lens-
/// effects-drawn-per-pixel-go`, the jitter bar from `a-slow-zoom-on-a-
/// screenshot-glides-no-jitter-ste` as `SceneLightGlideTests` reads it). The
/// knee that picks what glows is not linear, so a bright piece creeping a
/// fraction of a pixel a frame is the case that would make its glow breathe
/// as its edges cross the pixels (a half-size working copy measured 5.8
/// percent here, a knee read point by point 5.5). This follows the light the glow adds, frame by frame at 30 fps
/// under a slow camera drift: it must travel with the piece evenly and keep
/// its amount.
@Suite("Camera bloom glides with the camera")
struct CameraBloomGlideTests {

    struct Reading {
        var x: Double
        var y: Double
        var mass: Double
    }

    /// A dark set wider than the frame and a white piece on it, the camera
    /// drifting 30 pt over two seconds.
    static func scene(store: ImageStore, bloom: Double) -> PhotonzDocument {
        let back = Layer(name: "Set", content: .image(store.register(SceneLightRenderTests.solid(1200, 800, gray: 0.08))),
                         frame: CGRect(x: -300, y: -200, width: 1200, height: 800))
        let piece = Layer(name: "Piece", content: .image(store.register(SceneLightRenderTests.solid(120, 60, gray: 1))),
                          frame: CGRect(x: 240, y: 170, width: 120, height: 60))
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [back, piece])
        doc.durationMS = 2000
        doc.camera = SceneCamera(bloom: bloom, halation: bloom / 2,
                                 motions: [SceneLightGlideTests.linear(.cameraX, 0, 30)])
        return doc
    }

    static func readings(store: ImageStore) throws -> [Reading] {
        let renderer = DocumentRenderer()
        let doc = scene(store: store, bloom: 60)
        let bare = scene(store: store, bloom: 0)
        return try (0...60).map { frame in
            let ms = Int((Double(frame) * 1000 / 30).rounded())
            let lit = SceneLightRenderTests.Pixels(try #require(renderer.render(doc.drawn(atTimeMS: ms), store: store)))
            let plain = SceneLightRenderTests.Pixels(try #require(renderer.render(bare.drawn(atTimeMS: ms), store: store)))
            var mass = 0.0, sx = 0.0, sy = 0.0
            for y in 0..<lit.height {
                for x in 0..<lit.width {
                    let added = SceneLightGlideTests.linearLight(lit.red(x, y))
                        - SceneLightGlideTests.linearLight(plain.red(x, y))
                    guard added > 0 else { continue }
                    mass += added
                    sx += added * Double(x)
                    sy += added * Double(y)
                }
            }
            return Reading(x: mass > 0 ? sx / mass : 0, y: mass > 0 ? sy / mass : 0, mass: mass)
        }
    }

    /// `SceneLightGlideTests`' own bars for shadows: a fifth of a pixel of
    /// jerk, the amount steady to half a percent from frame to frame.
    static let jerkBar = 0.2
    static let breathBar = 0.005

    @Test("A slow camera drift: the glow travels with the piece evenly and keeps its amount")
    func drift() throws {
        let readings = try Self.readings(store: ImageStore())
        var jerk = 0.0, breath = 0.0
        for i in 1..<(readings.count - 1) {
            jerk = max(jerk, hypot(readings[i + 1].x - 2 * readings[i].x + readings[i - 1].x,
                                   readings[i + 1].y - 2 * readings[i].y + readings[i - 1].y))
            let bend = readings[i + 1].mass - 2 * readings[i].mass + readings[i - 1].mass
            breath = max(breath, abs(bend) / max(readings[i].mass, 1))
        }
        let moved = (readings.last?.x ?? 0) - (readings.first?.x ?? 0)
        print(String(format: "[bloom glide] camera drift: the glow moved %.1f px, its jerk %.3f px, amount wobble %.4f",
                     moved, jerk, breath))
        // The camera moved right, so the picture and its glow went left.
        #expect(moved < -20)
        #expect(jerk < Self.jerkBar)
        #expect(breath < Self.breathBar)
    }
}
