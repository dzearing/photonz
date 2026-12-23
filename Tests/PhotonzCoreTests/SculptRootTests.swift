import Foundation
import Testing
@testable import PhotonzCore

/// A horn's root, sewn into skin it is nearly too fat for.
struct SculptRootTests {
    private static let detail = 0.004

    /// A limb 36 mm thick with a horn 40 mm thick at its root, leaning by `lean`.
    private func limb(lean: Double, swell: Double) throws -> SculptMesh {
        let r = 0.018
        let bones = SculptSkeleton(balls: [SculptBall(center: Vec3(-0.08, 0, 0), radius: r),
                                           SculptBall(center: Vec3(0.08, 0, 0), radius: r, parent: 0)], mirror: false)
        var horn = SculptStroke(brush: .horn, path: [Vec3(0, r * 0.98, 0), Vec3(0.02 * lean, r + 0.035, 0), Vec3(0.05 * lean, r + 0.07, 0)], radius: 0.02, strength: 0.2, symmetry: [])
        horn.shape.flutes = 12
        horn.shape.seed = 3
        horn.shape.root = 0.28
        horn.shape.swell = swell
        return try bones.skin(detail: Self.detail).stroked(horn, detail: Self.detail)
    }

    @Test(arguments: [(0.0, 1.0), (0.5, 1.0), (1.0, 1.0), (0.0, 0.3)])
    func aRootFatterThanItsLimbIsSewnAllRound(_ lean: Double, _ swell: Double) throws {
        let mesh = try limb(lean: lean, swell: swell), quality = mesh.quality
        #expect(quality.closed, "the skin is torn round the root")
        #expect(quality.pieces == 1, "the horn stands loose in the skin")
        // Its foot goes with the skin under it: nothing hangs out below the limb.
        let lowest = mesh.positions.map(\.y).min() ?? 0
        #expect(lowest > -0.0185, "the horn's foot comes out under the limb at \(lowest)")
    }
}
