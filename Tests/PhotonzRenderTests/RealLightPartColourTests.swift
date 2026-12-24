import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore
@testable import PhotonzRender

/// A part whose colour is keyed while nothing moves shows its colour now,
/// not the colour of the frame traced before it. Until 2026-12-20 the tracer
/// looked its placed meshes up by everything but their plain colours, so a
/// lighthouse's windows lit and went out one frame request late.
@Suite("Real light: a part's keyed colour is drawn at once", .serialized, .filmFrameLight)
struct RealLightPartColourTests {
    @Test(arguments: [nil, NaturalMaterial.light, .ceramic])
    func aColourAloneChangesThePicture(material: NaturalMaterial?) throws {
        let store = ImageStore()
        let still = try RealLightFadeTests.model(left: 1, right: 1, store: store)
        let right = try #require(still.model?.modeled?.parts?.last?.id)
        func at(_ hex: String) throws -> Double {
            var layer = still
            layer.model?.modeled?.shownLooks = [right: ModelerPartLook(colorHex: hex, material: material)]
            let image = try RealLightFadeTests.shot(RealLightFadeTests.room([layer]), store)
            return RealLightFadeTests.grey(image, RealLightFadeTests.rightFace)
        }
        let dark = try at("#101010"), pale = try at("#F0F0F0"), darkAgain = try at("#101010")
        #expect(pale - dark > 0.2, "dark \(dark), then pale \(pale)")
        #expect(abs(darkAgain - dark) < 0.02, "dark \(dark), then dark again \(darkAgain)")
    }

    /// A model with a carved surface is kept once its relief is cut into its
    /// shape, and the kept copy wore the colours it was first cut with.
    @Test func aColourAloneChangesAModelWithReliefToo() throws {
        let store = ImageStore()
        var still = try RealLightFadeTests.model(left: 1, right: 1, store: store)
        still.model?.wear(.ceramic, on: nil)
        still.model?.setPattern(MaterialPattern(kind: .noise, size: 0.2, colorHex: "#808080", contrast: 0.2, relief: 0.004), on: nil)
        let right = try #require(still.model?.modeled?.parts?.last?.id)
        func at(_ hex: String) throws -> Double {
            var layer = still
            layer.model?.modeled?.shownLooks = [right: ModelerPartLook(colorHex: hex, material: .ceramic)]
            let image = try RealLightFadeTests.shot(RealLightFadeTests.room([layer]), store)
            return RealLightFadeTests.grey(image, RealLightFadeTests.rightFace)
        }
        let dark = try at("#101010"), pale = try at("#F0F0F0")
        #expect(pale - dark > 0.2, "dark \(dark), then pale \(pale)")
    }
}
