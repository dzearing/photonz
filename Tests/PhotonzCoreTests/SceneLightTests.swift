import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// One light for the whole scene (`photonz-renders-a-lit-scene-one-light-real-
/// shado`): every piece casts its shadow from it, onto what is behind it, by
/// how far it is from that.
@Suite("Scene light")
struct SceneLightTests {

    @Test("A light from the top left, as Photoshop's Global Light stands, throws shadows down and right")
    func standardThrowsDownAndRight() throws {
        let light = SceneLight()
        #expect(light.angle == 120)
        let cast = try #require(light.cast(gap: 100).last)
        #expect(cast.offset.width > 0)
        #expect(cast.offset.height > 0)
        #expect(cast.offset.height > cast.offset.width, "120 degrees is more above than beside")
    }

    @Test("The light turned to the right throws shadows to the left")
    func angleTurnsTheShadow() throws {
        let cast = try #require(SceneLight(angle: 0).cast(gap: 100).last)
        #expect(cast.offset.width < 0)
        #expect(abs(cast.offset.height) < 1e-9)
    }

    @Test("Touching pieces cast nothing; pieces behind cast nothing onto what is in front")
    func noGapNoShadow() {
        #expect(SceneLight().cast(gap: 0).isEmpty)
        #expect(SceneLight().cast(gap: -40).isEmpty)
        #expect(SceneLight().cast(gap: .nan).isEmpty)
    }

    @Test("Further from what is behind it, a piece throws a larger, softer, lighter shadow")
    func furtherIsLargerSofterLighter() throws {
        let light = SceneLight()
        let near = try #require(light.cast(gap: 40).last)
        let far = try #require(light.cast(gap: 200).last)
        #expect(hypot(far.offset.width, far.offset.height) > hypot(near.offset.width, near.offset.height) * 3)
        #expect(far.blur > near.blur * 2)
        #expect(far.opacity < near.opacity)
    }

    @Test("Nearly touching, a tight dark contact shadow; well apart, none")
    func contactDarkensOnlyClose() throws {
        let light = SceneLight()
        let close = light.cast(gap: 6)
        #expect(close.count == 2)
        let contact = try #require(close.first)
        let cast = try #require(close.last)
        #expect(contact.blur < cast.blur)
        #expect(contact.opacity > cast.opacity)
        #expect(light.cast(gap: 300).count == 1, "far apart there is no contact")
    }

    @Test("Higher in the sky, the light throws shorter shadows; overhead, straight under")
    func altitudeShortensTheShadow() throws {
        let low = try #require(SceneLight(altitude: 30).cast(gap: 100).last)
        let high = try #require(SceneLight(altitude: 80).cast(gap: 100).last)
        #expect(hypot(high.offset.width, high.offset.height) < hypot(low.offset.width, low.offset.height) / 4)
        let overhead = try #require(SceneLight(altitude: 90).cast(gap: 100).last)
        #expect(hypot(overhead.offset.width, overhead.offset.height) < 1e-6)
    }

    @Test("Softer is blurrier at the same gap; strength sets how dark")
    func softnessAndStrength() throws {
        let sharp = try #require(SceneLight(softness: 0.1).cast(gap: 100).last)
        let soft = try #require(SceneLight(softness: 1).cast(gap: 100).last)
        #expect(soft.blur > sharp.blur * 3)
        let faint = try #require(SceneLight(strength: 0.2).cast(gap: 100).last)
        let strong = try #require(SceneLight(strength: 1).cast(gap: 100).last)
        #expect(strong.opacity > faint.opacity * 4)
        #expect(SceneLight(strength: 0).cast(gap: 100).isEmpty)
    }

    @Test("Stated in points: drawn at twice the size, every distance doubles and nothing else moves")
    func unitScalesDistances() throws {
        let light = SceneLight()
        let one = light.cast(gap: 50, unit: 1)
        let two = light.cast(gap: 100, unit: 2)
        #expect(one.count == two.count)
        for (a, b) in zip(one, two) {
            #expect(abs(b.offset.width - a.offset.width * 2) < 1e-6)
            #expect(abs(b.offset.height - a.offset.height * 2) < 1e-6)
            #expect(abs(b.blur - a.blur * 2) < 1e-6)
            #expect(abs(b.opacity - a.opacity) < 1e-9)
        }
    }

    @Test("Values out of range are held to it")
    func bounded() {
        let light = SceneLight(angle: 480, altitude: 120, softness: 3, strength: -1).bounded
        #expect(light.angle == 120)
        #expect(light.altitude == 90)
        #expect(light.softness == 1)
        #expect(light.strength == 0)
    }

    @Test("A document with no light writes none, and a light reads back as it went in")
    func codable() throws {
        let plain = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        let written = try JSONEncoder().encode(plain)
        #expect(!(String(decoding: written, as: UTF8.self).contains("light")))
        var lit = plain
        lit.light = SceneLight(angle: 45, altitude: 50, softness: 0.3, strength: 0.7, shadowColorHex: "#302050")
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(lit))
        #expect(back.light == lit.light)
        // Missing keys read as the standard light's.
        let sparse = try JSONDecoder().decode(SceneLight.self, from: Data("{\"angle\":90}".utf8))
        #expect(sparse == SceneLight(angle: 90))
    }

    @Test("Setting the light is one change the document can undo; turning it off is nil")
    func editing() {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        doc.setLightValue(\.angle, 200)
        #expect(doc.light?.angle == 200)
        #expect(doc.light?.altitude == SceneLight().altitude)
        doc.setLightValue(\.softness, 9)
        #expect(doc.light?.softness == 1, "held to its range")
        doc.turnLight(on: false)
        #expect(doc.light == nil)
        doc.turnLight(on: true)
        #expect(doc.light == SceneLight())
    }
}
