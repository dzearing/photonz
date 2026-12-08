import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A window light's own face, seen reflected in a set's thin clear coat,
/// came out on the canvas as a square of bright specks (real-light walk,
/// step 7-window, 2026-12-08): the coat's narrow lobe met the light both by
/// samples on the light and by the rare bounce that picks the coat, and each
/// counted it in full, so a few samples a pixel landed very bright. Each way
/// is now weighted by how likely it was to find that light (multiple
/// importance sampling), and the reflection is smooth.
@Suite("Real light, no specks", .serialized)
struct RealLightSpeckTests {

    /// The walk's set: a dark wall, two cards, a window light high on the
    /// right in haze.
    static func document(kind: LitLight.Kind) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        document.layers = [
            RealLightDocumentTests.rect(CGRect(x: 0, y: 0, width: 1280, height: 720), fill: "#4A443D", name: "Set"),
            RealLightDocumentTests.rect(CGRect(x: 280, y: 220, width: 200, height: 130), fill: "#D8CDBB", name: "A"),
            RealLightDocumentTests.rect(CGRect(x: 540, y: 180, width: 200, height: 170), fill: "#D8CDBB", name: "B"),
        ]
        document.turnLight(on: true)
        document.setLightKind(kind)
        document.light?.angle = 60
        document.light?.dust = 0
        return document
    }

    /// Pixels brighter than the middle of their 5 by 5 neighbourhood by more
    /// than `by` (linear), per thousand pixels.
    static func specks(_ shot: LightTransportMeasureTests.Shot, by: Float = 0.04) -> Double {
        var count = 0, seen = 0
        var window = [Float](repeating: 0, count: 25)
        for y in stride(from: 2, to: shot.height - 2, by: 1) {
            for x in stride(from: 2, to: shot.width - 2, by: 1) {
                var k = 0
                for dy in -2...2 { for dx in -2...2 { window[k] = shot.linear[(y + dy) * shot.width + x + dx]; k += 1 } }
                window.sort()
                if shot.linear[y * shot.width + x] - window[12] > by { count += 1 }
                seen += 1
            }
        }
        return Double(count) * 1000 / Double(max(seen, 1))
    }

    @Test func aWindowLightsReflectionIsNotASquareOfSpecks() throws {
        let doc = Self.document(kind: .area)
        let renderer = DocumentRenderer(forStills: false)
        let image = try #require(renderer.render(doc, store: ImageStore()))
        if let dir = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] {
            LightTransportDumpTests.write(image, "speck-window.png")
            _ = dir
        }
        let shot = LightTransportMeasureTests.Shot(image)
        let n = Self.specks(shot)
        print("[light] window canvas specks: \(String(format: "%.2f", n)) per 1000 px")
        #expect(n < 1.0, "a window light's reflection reads as specks: \(n) per 1000 pixels")
    }

    @Test func aSpotsPoolIsNotSpeckledEither() throws {
        let doc = Self.document(kind: .spot)
        let renderer = DocumentRenderer(forStills: false)
        let image = try #require(renderer.render(doc, store: ImageStore()))
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            LightTransportDumpTests.write(image, "speck-spot.png")
        }
        let n = Self.specks(LightTransportMeasureTests.Shot(image))
        print("[light] spot canvas specks: \(String(format: "%.2f", n)) per 1000 px")
        #expect(n < 1.0, "a spot's pool reads as specks: \(n) per 1000 pixels")
    }
}
