import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The set carried on past its edges costs next to nothing where it is not
/// seen, which is every frame looked at straight on. Measured alone on
/// 2026-12-20 against the shader before it: 25.2 ms to 25.7 ms at 720p, two
/// in the hundred. The gate here is a fifth, since the speed suites share the
/// graphics chip and the same frame reads a tenth either way beside them.
@Suite("A lit set never ends in view, its cost", .serialized)
struct LitBackdropPerfTests {
    typealias Look = LitBackdropRenderTests

    /// Each way's quickest frame, timed turn about: eight rounds, and on to
    /// forty while `fits` does not hold, since something else on the graphics
    /// chip only ever makes a frame slower, never quicker.
    static func cost(_ view: SceneCamera, until fits: (_ with: Double, _ without: Double) -> Bool)
        throws -> (with: Double, without: Double) {
        let lt = try #require(LightTransport())
        let set = try Look.set(view), size = CGSize(width: 640, height: 360)
        var with = Double.infinity, without = Double.infinity
        _ = try set.shot(lt, size: size, quality: .preview)
        for round in 1...MachineSpeed.rounds(40) {
            without = min(without, try set.shot(lt, size: size, quality: .preview, carriedOn: false).gpuMS)
            with = min(with, try set.shot(lt, size: size, quality: .preview).gpuMS)
            if round >= 8, fits(with, without) { break }
        }
        return (with, without)
    }

    @Test func aFrameSeenStraightOnCostsWhatItDid() throws {
        let fits = { (with: Double, without: Double) in with <= without * 1.2 + 0.5 }
        let (with, without) = try Self.cost(Look.view(), until: fits)
        print(String(format: "[backdrop] straight on, 360p quick look: %.2f ms, %.2f ms without (%.1f%%)", with, without, (with / without - 1) * 100))
        if MachineSpeed.isGating { #expect(fits(with, without), "\(without) ms -> \(with) ms") }
    }

    /// Swung, the pixels that were empty are now wall, lit like the rest:
    /// no more than a third over the frame with the wall ending.
    @Test func aSwungFrameCostsNoMoreThanAFrameFullOfWall() throws {
        let fits = { (with: Double, without: Double) in with <= without * 1.35 + 0.5 }
        let (with, without) = try Self.cost(Look.view(swing: 25), until: fits)
        print(String(format: "[backdrop] swung 25: %.2f ms, %.2f ms with the wall ending", with, without))
        if MachineSpeed.isGating { #expect(fits(with, without), "\(without) ms -> \(with) ms") }
    }
}
