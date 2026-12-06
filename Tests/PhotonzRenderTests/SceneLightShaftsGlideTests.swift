import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Light shafts do not jitter while things move (`light-shafts-and-lens-
/// effects-drawn-per-pixel-go`, the jitter bar from `a-slow-zoom-on-a-
/// screenshot-glides-no-jitter-ste` as `SceneLightGlideTests` reads it). The
/// shafts are marched at a quarter of the frame's size from each piece's
/// half-size coverage, so a piece creeping a fraction of a pixel a frame is
/// the case that would make its gap in the rays snap or breathe. This follows
/// the light the shafts add, frame by frame at 30 fps under a slow camera
/// drift: where it sits against the piece must move evenly, and how much
/// there is must stay steady.
@Suite("Scene light shafts glide with the camera")
struct SceneLightShaftsGlideTests {

    struct Reading {
        var x: Double
        var y: Double
        var mass: Double
        var pieceX: Double
        var pieceY: Double
    }

    /// A dark set wider than the frame and a grey piece in the shafts of a
    /// light overhead, the camera drifting 30 pt over two seconds.
    static func scene(store: ImageStore, shafts: Double) -> PhotonzDocument {
        let back = Layer(name: "Set", content: .image(store.register(SceneLightRenderTests.solid(1200, 800, gray: 0.08))),
                         frame: CGRect(x: -300, y: -200, width: 1200, height: 800))
        let piece = Layer(name: "Piece", content: .image(store.register(SceneLightRenderTests.solid(120, 80, gray: 0.5))),
                          frame: CGRect(x: 240, y: 80, width: 120, height: 80))
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [back, piece])
        doc.durationMS = 2000
        doc.light = SceneLight(angle: 90, altitude: 60, shafts: shafts)
        doc.camera = SceneCamera(motions: [SceneLightGlideTests.linear(.cameraX, 0, 30)])
        return doc
    }

    /// Every 30 fps frame: the light the shafts add (lit against the same
    /// frame with no shafts), its centroid and amount, and where the piece is.
    static func readings(store: ImageStore) throws -> [Reading] {
        let renderer = DocumentRenderer()
        let doc = scene(store: store, shafts: 0.8)
        let bare = scene(store: store, shafts: 0)
        return try (0...60).map { frame in
            let ms = Int((Double(frame) * 1000 / 30).rounded())
            let lit = SceneLightRenderTests.Pixels(try #require(renderer.render(doc.drawn(atTimeMS: ms), store: store)))
            let plain = SceneLightRenderTests.Pixels(try #require(renderer.render(bare.drawn(atTimeMS: ms), store: store)))
            var mass = 0.0, sx = 0.0, sy = 0.0, cover = 0.0, px = 0.0, py = 0.0
            for y in 0..<lit.height {
                for x in 0..<lit.width {
                    let level = plain.red(x, y)
                    // The piece: its grey against the set's near black.
                    let piece = min(1, max(0, Double(level - 20) / Double(128 - 20)))
                    cover += piece
                    px += piece * Double(x)
                    py += piece * Double(y)
                    let added = SceneLightGlideTests.linearLight(lit.red(x, y)) - SceneLightGlideTests.linearLight(level)
                    guard added > 0 else { continue }
                    mass += added
                    sx += added * Double(x)
                    sy += added * Double(y)
                }
            }
            return Reading(x: mass > 0 ? sx / mass : 0, y: mass > 0 ? sy / mass : 0, mass: mass,
                           pieceX: cover > 0 ? px / cover : 0, pieceY: cover > 0 ? py / cover : 0)
        }
    }

    /// Set against `SceneLightGlideTests`' own bars for shadows: the shafts'
    /// light keeps with the piece to a fifth of a pixel of jerk and its
    /// amount steady to half a percent from one frame to the next.
    static let jerkBar = 0.2
    static let breathBar = 0.005

    @Test("A slow camera drift: the shafts' light moves evenly and keeps its amount")
    func drift() throws {
        let readings = try Self.readings(store: ImageStore())
        // The light stands still in the frame while the piece drifts, so the
        // rays' own path is what must be even: judged against the piece it
        // would carry the piece's own resampling steps (0.09 px here), which
        // the light has no part in.
        var jerk = 0.0, breath = 0.0
        for i in 1..<(readings.count - 1) {
            jerk = max(jerk, hypot(readings[i + 1].x - 2 * readings[i].x + readings[i - 1].x,
                                   readings[i + 1].y - 2 * readings[i].y + readings[i - 1].y))
            let bend = readings[i + 1].mass - 2 * readings[i].mass + readings[i - 1].mass
            breath = max(breath, abs(bend) / max(readings[i].mass, 1))
        }
        let travel = (readings.last?.pieceX ?? 0) - (readings.first?.pieceX ?? 0)
        let moved = hypot((readings.last?.x ?? 0) - (readings.first?.x ?? 0),
                          (readings.last?.y ?? 0) - (readings.first?.y ?? 0))
        print(String(format: "[shafts glide] camera drift: piece travel %.1f px, the shafts' light moved %.1f px, "
                     + "its jerk %.3f px, amount wobble %.4f", travel, moved, jerk, breath))
        #expect(abs(travel) > 8)
        // The gap went with the piece, so the light the shafts add moved.
        #expect(moved > 5)
        #expect(jerk < Self.jerkBar)
        #expect(breath < Self.breathBar)
    }
}
