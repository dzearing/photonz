import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The set dressed with light rather than props: the scene light's window
/// light, shimmer, bounce and haze (`SceneLight`, task
/// `the-set-is-dressed-with-light-not-clip-art-shape`).
@Suite("Scene light ambience")
struct SceneAmbienceTests {

    static func video() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Title", content: .text(TextContent(string: "Hi", fontSize: 48)),
                            frame: CGRect(x: 100, y: 100, width: 400, height: 80))]
        doc.durationMS = 4000
        doc.turnLight(on: true)
        return doc
    }

    @Test("A light with no ambience is the light it always was, on disk and drawn")
    func nothingByDefault() throws {
        let light = SceneLight.standard
        #expect(!light.hasAmbience)
        for property in MotionProperty.ambienceProperties {
            #expect(light.current(property) == .number(0))
        }
        let json = String(decoding: try JSONEncoder().encode(light), as: UTF8.self)
        for word in ["window", "shimmer", "bounce", "haze", "clockMS"] { #expect(!json.contains(word)) }
        // A still frame with no ambience never learns the time, so nothing
        // that caches a frame by its document sees a change between moments.
        #expect(light.shown(atMS: 1500, cycleMS: 4000) == light)
    }

    @Test("The four effects are the light's own keyed values, after its first four")
    func fourMoreValues() {
        #expect(MotionProperty.ambienceProperties == [.lightWindow, .lightShimmer, .lightBounce, .lightHaze])
        #expect(Array(MotionProperty.lightProperties.dropFirst(4).prefix(4)) == MotionProperty.ambienceProperties)
        for property in MotionProperty.ambienceProperties {
            #expect(property.isLight)
            #expect(property.title.hasPrefix("Light "))
            #expect(PropertyPicker.group(.motion(property)) == "Light")
        }
        #expect(MotionProperty.lightWindow.format(.number(0.6)) == "60%")
    }

    @Test("Amounts are held from nought to one and round-trip through a file")
    func heldAndSaved() throws {
        var light = SceneLight.standard
        light.window = 1.7
        light.shimmer = -1
        light.haze = .nan
        let held = light.bounded
        #expect(held.window == 1)
        #expect(held.shimmer == 0)
        #expect(held.haze == 0)
        var lit = SceneLight.standard
        lit.window = 0.6
        lit.bounce = 0.3
        let back = try JSONDecoder().decode(SceneLight.self, from: JSONEncoder().encode(lit))
        #expect(back.window == 0.6)
        #expect(back.bounce == 0.3)
        #expect(back.hasAmbience)
    }

    @Test("Shown at a moment, a light with ambience carries the moment it is drawn at")
    func carriesTheClock() {
        var light = SceneLight.standard
        light.shimmer = 0.5
        let at = light.shown(atMS: 2500, cycleMS: 4000)
        #expect(at.clockMS == 2500)
        // The clock is a drawing detail, never written into a file.
        #expect(!String(decoding: (try? JSONEncoder().encode(at)) ?? Data(), as: UTF8.self).contains("clockMS"))
    }

    @Test("Window light keys like the light's angle")
    func keyed() throws {
        var doc = Self.video()
        doc.keyLightValue(.lightWindow, 0, atDocumentTimeMS: 0)
        doc.keyLightValue(.lightWindow, 0.8, atDocumentTimeMS: 2000)
        let half = try #require(doc.lightValue(.lightWindow, atDocumentTimeMS: 1000))
        #expect(half > 0.05 && half < 0.75)
        #expect(doc.lightKeyCount(.lightWindow) == 2)
        let shown = try #require(doc.light?.shown(atMS: 2000, cycleMS: 4000))
        #expect(abs(shown.window - 0.8) < 0.001)
        #expect(shown.clockMS == 2000)
    }

    @Test("set_light takes the four effects, set or keyed, and reads them back")
    func agent() throws {
        var doc = Self.video()
        #expect((try? doc.agentSetLight(AgentLightCall(on: true, window: 0.6, shimmer: 0.3)).get()) != nil)
        #expect(doc.light?.window == 0.6)
        #expect(doc.light?.shimmer == 0.3)
        #expect((try? doc.agentSetLight(AgentLightCall(atMS: 3000, haze: 0.4)).get()) != nil)
        #expect(doc.lightKeyCount(.lightHaze) == 1)
        let read = try #require(AgentDocumentRead.light(of: doc))
        #expect(read.window == 0.6)
        #expect(read.shimmer == 0.3)
        #expect(read.haze == 0.4)
        let request = AgentTools.lightRequest("set_light", ["window": .number(0.5), "bounce": .number(0.2)],
                                              document: nil)
        guard case .success(.setLight(_, let call)) = request else {
            Issue.record("set_light with window and bounce was refused: \(request)")
            return
        }
        #expect(call.window == 0.5)
        #expect(call.bounce == 0.2)
    }

    @Test("Turning an effect on from the panel picks an amount that reads, not a whisper")
    func oneStep() {
        for property in MotionProperty.ambienceProperties {
            let amount = SceneLight.onAmount(property)
            #expect(amount >= 0.3 && amount <= 0.8)
        }
    }
}
