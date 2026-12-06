import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// How fast real light renders (`LightTransport`): an editor preview frame of
/// the measured spotlight scene at 1080p, judged beside the machine's own
/// ruler (`MachineSpeed`) rather than against a flat number, and an export
/// frame at full quality, timed and printed.
@Suite("Real light speed", .serialized)
struct LightTransportPerfTests {

    static let hd = CGSize(width: 1920, height: 1080)

    /// The preview's median here was 38 ms of wall time at 1080p on the
    /// machine the baselines are recorded on (2026-12-06), inside the 100 ms
    /// the task asks for; the budget lets it grow 2.5 times before it fails.
    @Test func aPreviewFrameAt1080pStaysInsideItsBudget() throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.spotScene()
        var failed = false
        let median = MachineSpeed.checkInterleaved("Real light preview, 1080p", baselineMS: 38,
                                                   yardstick: .pixelPush, rounds: 7) {
            if lt.render(scene, size: Self.hd, quality: .preview) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] preview 1080p: median %.1f ms", median))
    }

    @Test func anExportFrameIsTimed() throws {
        let lt = try #require(LightTransport())
        let frame = try #require(lt.render(LitStudio.spotScene(), size: Self.hd, quality: .export))
        print(String(format: "[light] export 1080p (%d samples, %d air steps, %d bounces): %.0f ms wall, %.0f ms on the graphics chip",
                     LightTransport.Quality.export.samples, LightTransport.Quality.export.airSteps,
                     LightTransport.Quality.export.bounces, frame.wallMS, frame.gpuMS))
        #expect(frame.image.width == 1920)
    }
}
