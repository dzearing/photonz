import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A model that holds only a sculpt (a creature skinned from balls, or any
/// part remeshed) is drawn by the modelling view's own model drawing. (On
/// 2026-12-22 the view drew nothing for one: the parts round the body being
/// worked on were skipped when they had no face, `ModelerBody.holdsSurfaces`.)
/// Wireframe draws a model's edges and a sculpt has none, so it is left out.
@Suite("A sculpt in the modelling view")
struct SculptViewportTests {

    @Test("A model of one sculpt and nothing else draws its faces, in every display mode",
          arguments: [ModelerDisplay.shaded, .textured, .xray])
    func sculptAloneIsDrawn(_ display: ModelerDisplay) throws {
        var body = ModelerBody()
        _ = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: Vec3(0, 1, 0), radius: 1, parent: nil)],
                                                        mirror: false), detail: 0.12)
        let made = ModelerViewport.model(ModelerViewport.Shape(body), look: ModelerCageDrawingTests.look(display))
        let picture = try #require(ModelerCageDrawingTests.picture([made], lit: display.wearsMaterials))
        let blank = ModelerBody()
        let empty = try #require(ModelerCageDrawingTests.picture([ModelerViewport.model(ModelerViewport.Shape(blank),
                                                                                         look: ModelerCageDrawingTests.look(display))],
                                                                  lit: display.wearsMaterials))
        let seen = ModelerCageDrawingTests.difference(picture, empty)
        #expect(seen.inked > 2_000, "\(display): \(seen.inked) pixels drawn")
    }
}
