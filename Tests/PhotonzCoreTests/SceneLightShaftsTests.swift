import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Light shafts from the scene light (task `light-shafts-and-lens-effects-
/// drawn-per-pixel-go`): god rays streaming from where the light stands,
/// cut by the pieces in front of it. Three values on the light: how strong,
/// how long and what colour.
@Suite("Scene light shafts")
struct SceneLightShaftsTests {

    static func video() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Title", content: .text(TextContent(string: "Hi", fontSize: 48)),
                            frame: CGRect(x: 100, y: 100, width: 400, height: 80))]
        doc.durationMS = 4000
        doc.turnLight(on: true)
        return doc
    }

    @Test("A light with no shafts is the light it always was, on disk and drawn")
    func offByDefault() throws {
        let light = SceneLight.standard
        #expect(light.shafts == 0)
        #expect(!light.hasShafts)
        #expect(!light.isDressed)
        let json = String(decoding: try JSONEncoder().encode(light), as: UTF8.self)
        for word in ["shafts", "shaftLength", "shaftColorHex"] { #expect(!json.contains(word)) }
        #expect(light.shown(atMS: 1500, cycleMS: 4000) == light)
    }

    @Test("Shafts and their length are the light's own keyed values, after the set's four")
    func keyedValues() {
        #expect(MotionProperty.shaftProperties == [.lightShafts, .lightShaftLength])
        #expect(Array(MotionProperty.lightProperties.dropLast(3).suffix(2)) == MotionProperty.shaftProperties)
        for property in MotionProperty.shaftProperties {
            #expect(property.isLight)
            #expect(!property.isAmbience)
            #expect(property.title.hasPrefix("Light "))
            #expect(PropertyPicker.group(.motion(property)) == "Light")
        }
        #expect(MotionProperty.lightShafts.format(.number(0.6)) == "60%")
        #expect(MotionProperty.lightShaftLength.format(.number(0.5)) == "50%")
    }

    @Test("Amounts are held from nought to one and round-trip through a file with the colour")
    func heldAndSaved() throws {
        var light = SceneLight.standard
        light.shafts = 1.7
        light.shaftLength = -1
        #expect(light.bounded.shafts == 1)
        #expect(light.bounded.shaftLength == 0)
        var lit = SceneLight.standard
        lit.shafts = 0.6
        lit.shaftLength = 0.4
        lit.shaftColorHex = "#AACCFF"
        let back = try JSONDecoder().decode(SceneLight.self, from: JSONEncoder().encode(lit))
        #expect(back.shafts == 0.6)
        #expect(back.shaftLength == 0.4)
        #expect(back.shaftColorHex == "#AACCFF")
        #expect(back.hasShafts)
        #expect(back.isDressed)
        // A file written before shafts existed reads with the standard length and colour.
        let old = try JSONDecoder().decode(SceneLight.self, from: Data(#"{"angle":90}"#.utf8))
        #expect(old.shafts == 0)
        #expect(old.shaftLength == SceneLight.standard.shaftLength)
        #expect(old.shaftColorHex == SceneLight.standard.shaftColorHex)
    }

    @Test("Shown at a moment, a light with shafts carries the moment, so its rays can drift")
    func carriesTheClock() {
        var light = SceneLight.standard
        light.shafts = 0.5
        #expect(light.shown(atMS: 2500, cycleMS: 4000).clockMS == 2500)
    }

    @Test("Shafts key like the light's angle")
    func keyed() throws {
        var doc = Self.video()
        doc.keyLightValue(.lightShafts, 0, atDocumentTimeMS: 0)
        doc.keyLightValue(.lightShafts, 0.8, atDocumentTimeMS: 2000)
        let half = try #require(doc.lightValue(.lightShafts, atDocumentTimeMS: 1000))
        #expect(half > 0.05 && half < 0.75)
        let shown = try #require(doc.light?.shown(atMS: 2000, cycleMS: 4000))
        #expect(abs(shown.shafts - 0.8) < 0.001)
        // Keyed at nought at the start, the light still has shafts to draw.
        #expect(doc.light?.hasShafts == true)
    }

    @Test("Where the shafts come from follows the light: its angle, further off as it sinks")
    func source() {
        let frame = CGSize(width: 1920, height: 1080)
        let topLeft = SceneLight(angle: 120, altitude: 60).shaftSource(in: frame)
        // y down: above the middle and left of it.
        #expect(topLeft.x < 960)
        #expect(topLeft.y < 540)
        let right = SceneLight(angle: 0, altitude: 60).shaftSource(in: frame)
        #expect(right.x > 960)
        #expect(abs(right.y - 540) < 1)
        let low = SceneLight(angle: 90, altitude: 15).shaftSource(in: frame)
        let high = SceneLight(angle: 90, altitude: 85).shaftSource(in: frame)
        #expect(low.y < high.y)
    }

    @Test("set_light takes shafts, their length and colour, set or keyed, and reads them back")
    func agent() throws {
        var doc = Self.video()
        #expect((try? doc.agentSetLight(AgentLightCall(on: true, shafts: 0.7, shaftLength: 0.5,
                                                        shaftColorHex: "#FFD9A0")).get()) != nil)
        #expect(doc.light?.shafts == 0.7)
        #expect(doc.light?.shaftLength == 0.5)
        #expect(doc.light?.shaftColorHex == "#FFD9A0")
        #expect((try? doc.agentSetLight(AgentLightCall(atMS: 3000, shaftLength: 0.9)).get()) != nil)
        #expect(doc.lightKeyCount(.lightShaftLength) == 1)
        let read = try #require(AgentDocumentRead.light(of: doc))
        #expect(read.shafts == 0.7)
        #expect(read.shaftLength == 0.9)
        #expect(read.shaftColor == "#FFD9A0")
        let request = AgentTools.lightRequest("set_light", ["shafts": .number(0.5), "shaftLength": .number(0.3),
                                                            "shaftColor": .string("#C8E0FF")], document: nil)
        guard case .success(.setLight(_, let call)) = request else {
            Issue.record("set_light with shafts was refused: \(request)")
            return
        }
        #expect(call.shafts == 0.5)
        #expect(call.shaftLength == 0.3)
        #expect(call.shaftColorHex == "#C8E0FF")
        // With no shafts, read_document says nothing about them.
        let plain = try #require(AgentDocumentRead.light(of: Self.video()))
        #expect(plain.shafts == nil)
        #expect(plain.shaftLength == nil)
        #expect(plain.shaftColor == nil)
    }

    @Test("Turning shafts on from the panel picks an amount that reads")
    func oneStep() {
        let amount = SceneLight.onAmount(.lightShafts)
        #expect(amount >= 0.4 && amount <= 0.8)
    }
}
