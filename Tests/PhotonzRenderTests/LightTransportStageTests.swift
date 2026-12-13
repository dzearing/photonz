import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A traced frame says where its graphics-chip time went, stage by stage, so
/// a slow export is measured rather than guessed at (task
/// `a-30-second-reel-lit-by-real-light-with-glass-in`: a lit glass reel took
/// 67 to 107 minutes at 720p).
@Suite("Real light, where a frame's time goes", .serialized)
struct LightTransportStageTests {

    static let size = CGSize(width: 160, height: 90)

    @Test func aFrameNamesItsStagesAndTheyAddUpToItsTime() throws {
        let lt = try #require(LightTransport())
        let frame = try #require(lt.render(LitStudio.glassScene(lightX: -0.6), size: Self.size, quality: .preview))
        for stage in ["trace", "smooth", "caustics", "finish"] {
            #expect(frame.stagesMS[stage] != nil, "no \(stage) stage")
        }
        let sum = frame.stagesMS.values.reduce(0, +)
        #expect(abs(sum - frame.gpuMS) < 0.5, "stages \(sum) ms against \(frame.gpuMS) ms")
    }

    @Test func aSceneWithNoGlassThrowsNoPhotons() throws {
        let lt = try #require(LightTransport())
        let frame = try #require(lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview))
        #expect((frame.stagesMS["caustics"] ?? 0) < 0.5)
        #expect(frame.stagesMS["trace"] != nil)
    }
}
