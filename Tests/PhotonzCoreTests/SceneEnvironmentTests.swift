import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The light all round a real light's set (`ambient-light-that-feels-
/// natural-a-studio-or-sky`): the Light section's Environment and set_light's
/// environment put a studio, a sky or a room round the set, it reaches the
/// scene the renderer traces, and read_document gives it back.
@Suite("Scene environment")
struct SceneEnvironmentTests {
    static func call(_ json: String) throws -> AgentLightCall { try AgentLitSetTests.call(json) }
    static func refusal(_ json: String) throws -> String? { try AgentLitSetTests.refusal(json) }

    @Test func aLightKeepsItsEnvironmentInItsFile() throws {
        var light = SceneLight.standard
        light.real = .spot
        let plain = try JSONEncoder().encode(light)
        #expect(!String(decoding: plain, as: UTF8.self).contains("environment"))
        light.environment = LitEnvironment(.sunset, intensity: 1.5, turn: 30)
        let data = try JSONEncoder().encode(light)
        #expect(try JSONDecoder().decode(SceneLight.self, from: data).environment == light.environment)
        // An environment a later version adds reads as none, never a file
        // that will not open.
        var json = String(decoding: data, as: UTF8.self)
        json = json.replacingOccurrences(of: "\"sunset\"", with: "\"aurora\"")
        #expect(try JSONDecoder().decode(SceneLight.self, from: Data(json.utf8)).environment == nil)
    }

    @Test func theEnvironmentReachesTheSceneTheRendererTraces() {
        var light = SceneLight.standard
        light.real = .spot
        let canvas = CGSize(width: 1280, height: 720)
        let bare = LitStage.scene(canvas: canvas, light: light, setPicture: nil, pieces: [], seconds: 0)
        #expect(bare.environment == nil)
        light.environment = LitEnvironment(.studio, turn: 400)
        let lit = LitStage.scene(canvas: canvas, light: light, setPicture: nil, pieces: [], seconds: 0)
        #expect(lit.environment?.kind == .studio)
        #expect(lit.environment?.turn == 40)
    }

    @Test func theDocumentSetsAndTakesItAway() {
        var doc = AgentLitSetTests.spotDocument()
        doc.setEnvironment(.overcast)
        #expect(doc.light?.environment == LitEnvironment(.overcast))
        doc.setEnvironment { $0.intensity = 2; $0.turn = -90 }
        #expect(doc.light?.environment?.intensity == 2)
        #expect(doc.light?.environment?.turn == 270)
        // Another kind keeps the strength and the turn.
        doc.setEnvironment(.studio)
        #expect(doc.light?.environment == LitEnvironment(.studio, intensity: 2, turn: 270))
        doc.setEnvironment(nil)
        #expect(doc.light?.environment == nil)
        // A picture of a place says where it is.
        doc.setEnvironment(picture: "/Users/someone/sky.exr")
        #expect(doc.light?.environment == LitEnvironment(.picture, picturePath: "/Users/someone/sky.exr"))
    }

    @Test func setLightAsksForTheEnvironment() throws {
        let tool = try #require(AgentTools.all.first { $0.name == "set_light" })
        let words = String(describing: tool.inputSchema)
        for name in ["environment", "environmentStrength", "environmentTurn"] {
            #expect(words.contains("\"\(name)\""), "set_light does not ask for \(name)")
        }
        let c = try Self.call(##"{"environment": "sunset", "environmentStrength": 1.5, "environmentTurn": 90}"##)
        #expect(c.environment == .kind(.sunset) && c.environmentStrength == 1.5 && c.environmentTurn == 90)
        #expect(try Self.call(##"{"environment": "Room with a window"}"##).environment == .kind(.windowRoom))
        #expect(try Self.call(##"{"environment": "off"}"##).environment == .off)
        #expect(try Self.call(##"{"environment": "~/Pictures/beach.hdr"}"##).environment
            == .picture(NSString(string: "~/Pictures/beach.hdr").expandingTildeInPath))
        #expect(try Self.refusal(##"{"environment": "nebula"}"##)?.contains("environment") == true)
        #expect(try Self.refusal(##"{"environment": "/tmp/beach.png"}"##)?.contains("HDR or EXR") == true)
    }

    @Test func anAgentPutsAStudioRoundTheSetAndReadsItBack() throws {
        var doc = AgentLitSetTests.spotDocument()
        let result = doc.agentSetLight(try Self.call(##"{"environment": "studio", "environmentTurn": 45}"##))
        #expect(throws: Never.self) { try result.get() }
        #expect(doc.light?.environment == LitEnvironment(.studio, turn: 45))
        let read = try #require(AgentDocumentRead.light(of: doc))
        #expect(read.environment == AgentDocumentRead.EnvironmentRead(kind: "studio", strength: 1, turn: 45, file: nil))
        _ = doc.agentSetLight(try Self.call(##"{"environmentStrength": 0.5}"##))
        #expect(doc.light?.environment?.intensity == 0.5)
        _ = doc.agentSetLight(try Self.call(##"{"environment": "off"}"##))
        #expect(doc.light?.environment == nil)
        #expect(AgentDocumentRead.light(of: doc)?.environment == nil)
    }

    @Test func anEnvironmentNeedsARealLightAndSaysSo() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        doc.turnLight(on: true)
        guard case .failure(let error) = doc.agentSetLight(try Self.call(##"{"environment": "studio"}"##)) else {
            Issue.record("a painted light took an environment")
            return
        }
        #expect(error.message.contains("kind"))
        // Given with a kind, it lands.
        _ = doc.agentSetLight(try Self.call(##"{"kind": "sun", "environment": "overcast"}"##))
        #expect(doc.light?.environment?.kind == .overcast)
        // Strength with no environment yet puts a studio round the set.
        var fresh = AgentLitSetTests.spotDocument()
        _ = fresh.agentSetLight(try Self.call(##"{"environmentStrength": 2}"##))
        #expect(fresh.light?.environment == LitEnvironment(.studio, intensity: 2))
    }
}
