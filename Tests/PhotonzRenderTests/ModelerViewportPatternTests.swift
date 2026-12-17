import AppKit
import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// The modelling view's Textured mode draws a pattern made by code where the
/// real-light picture draws it, from the same Metal source
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Modelling view: a pattern shows in Textured")
struct ModelerViewportPatternTests {

    static func floor() throws -> ModelerViewport.Shape {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 4, height: 3), on: nil)])
        return ModelerViewport.Shape(body)
    }

    static func dressed(_ pattern: MaterialPattern?, turn: Double = 0) -> ModelerViewport.Dress {
        ModelerViewport.Dress(worn: [ModelWorn(surface: nil, material: .ceramic, pattern: pattern,
                                               placement: turn == 0 ? nil : MaterialPlacement(turn: turn))])
    }

    /// Luminance down the middle of the picture (across z on the floor) and
    /// across it (along x).
    static func readings(_ image: CGImage) -> (down: [Double], across: [Double]) {
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(image)
        func lum(_ x: Int, _ y: Int) -> Double {
            let i = (y * w + x) * 4
            return ModelerViewportFaceTests.luminance(SIMD3(Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255,
                                                            Double(bytes[i + 2]) / 255))
        }
        let down = stride(from: h * 3 / 8, to: h * 5 / 8, by: 1).map { lum(w / 2 + 3, $0) }
        let across = stride(from: w * 3 / 8, to: w * 5 / 8, by: 1).map { lum($0, h / 2 + 3) }
        return (down, across)
    }

    static func spread(_ v: [Double]) -> Double { MaterialPatternRenderTests.spread(v) }

    static let stripes = MaterialPattern(kind: .stripes, size: 0.25, colorHex: "#000000", contrast: 0.9,
                                         sharpness: 1, warp: 0, stretch: 200, relief: 0)

    @Test func stripesShowInTextured() throws {
        let eye = SIMD3<Float>(0, 6, 0.01)
        let plain = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                  dress: Self.dressed(nil)))
        let striped = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                    dress: Self.dressed(Self.stripes)))
        ModelerViewportFaceTests.keep(striped, "pattern-textured-stripes")
        let a = Self.spread(Self.readings(plain).down), b = Self.spread(Self.readings(striped).down)
        #expect(b > a * 4 && b > 0.04, "striped spread \(b) against plain \(a)")
    }

    @Test func aTurnSwingsThemInTexturedToo() throws {
        let eye = SIMD3<Float>(0, 6, 0.01)
        let level = Self.readings(try #require(ModelerViewportFaceTests.picture(
            try Self.floor(), eye: eye, display: .textured, dress: Self.dressed(Self.stripes))))
        let turned = Self.readings(try #require(ModelerViewportFaceTests.picture(
            try Self.floor(), eye: eye, display: .textured, dress: Self.dressed(Self.stripes, turn: 90))))
        #expect(Self.spread(level.down) > Self.spread(level.across) * 3)
        #expect(Self.spread(turned.across) > Self.spread(turned.down) * 3)
    }

    @Test func shadedIgnoresIt() throws {
        // Shaded is the model's own colour: no material, no pattern.
        let eye = SIMD3<Float>(0, 6, 0.01)
        let shaded = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .shaded,
                                                                   dress: Self.dressed(Self.stripes)))
        #expect(Self.spread(Self.readings(shaded).down) < 0.02)
    }
}
