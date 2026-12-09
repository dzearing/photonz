import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// set_light's rim light, floor and cone
/// (`a-lit-set-in-a-document-gets-a-key-and-a-rim-lig`): an agent adds a
/// second light, stands the set on a glossy floor and narrows the spot, and
/// read_document gives each back in the words set_light takes.
@Suite("Agent lit set: rim, floor, cone")
struct AgentLitSetTests {
    static func call(_ json: String) throws -> AgentLightCall {
        guard case .setLight(_, let call) = try AgentTools.request(tool: "set_light",
                                                                    arguments: AgentJSON.parse(Data(json.utf8))).get()
        else { throw Wrong() }
        return call
    }
    struct Wrong: Error {}

    static func refusal(_ json: String) throws -> String? {
        guard case .failure(let error) = AgentTools.request(tool: "set_light",
                                                            arguments: try AgentJSON.parse(Data(json.utf8)))
        else { return nil }
        return error.message
    }

    static func spotDocument() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        _ = doc.agentSetLight(AgentLightCall(kind: .spot))
        return doc
    }

    @Test("set_light asks for the cone, the rim light and the floor")
    func theToolAsks() throws {
        let tool = try #require(AgentTools.all.first { $0.name == "set_light" })
        let words = String(describing: tool.inputSchema)
        for name in ["cone", "rim", "rimAngle", "rimAltitude", "rimStrength", "rimColor", "floor", "floorGloss", "floorColor"] {
            #expect(words.contains("\"\(name)\""), "set_light does not ask for \(name)")
        }
        let c = try Self.call(##"{"cone": 8, "rimAngle": 40, "rimStrength": 0.9, "rimColor": "#AACCFF", "floor": "mirror"}"##)
        #expect(c.cone == 8 && c.rimAngle == 40 && c.rimStrength == 0.9 && c.rimColorHex == "#AACCFF")
        #expect(c.floorGloss == 1 && c.floor == true)
        let off = try Self.call(##"{"rim": false, "floor": "off"}"##)
        #expect(off.rim == false && off.floor == false)
        #expect(try Self.refusal(##"{"floor": "shiny"}"##)?.contains("floor") == true)
        #expect(try Self.refusal(##"{"rimColor": "blueish"}"##)?.contains("#RRGGBB") == true)
    }

    @Test("A rim light's own softness lands, reads back, and reads the key's while it has none")
    func aRimsSoftnessLandsAndReadsBack() throws {
        var doc = Self.spotDocument()
        _ = doc.agentSetLight(try Self.call(##"{"softness": 0.4, "rim": true}"##))
        // Following the key: it reads what that makes it.
        let following = try #require(AgentDocumentRead.light(of: doc)?.rim?.softness)
        #expect(abs(following - ((try #require(doc.light?.rim)).softness(withKey: 0.4) * 100).rounded() / 100) < 1e-9)
        #expect(doc.light?.rim?.softness == nil)
        let result = doc.agentSetLight(try Self.call(##"{"rimSoftness": 0.9}"##))
        #expect((try? result.get()) != nil)
        #expect(doc.light?.rim?.softness == 0.9)
        #expect(AgentDocumentRead.light(of: doc)?.rim?.softness == 0.9)
        // The key's softness is its own.
        #expect(doc.light?.softness == 0.4)
        #expect(try Self.call(##"{"rimSoftness": 0.3}"##).rimSoftness == 0.3)
    }

    @Test("A rim light, a floor and a cone land on the document and read back")
    func theyLandAndReadBack() throws {
        var doc = Self.spotDocument()
        let result = doc.agentSetLight(try Self.call(##"{"cone": 10, "rimAngle": 30, "rimAltitude": 20, "rimStrength": 0.7, "rimColor": "#BBD0FF", "floor": "glossy", "floorColor": "#0A0A0C"}"##))
        #expect((try? result.get()) != nil)
        let light = try #require(doc.light)
        #expect(light.cone == 10)
        #expect(light.rim == SceneRimLight(angle: 30, altitude: 20, strength: 0.7, colorHex: "#BBD0FF"))
        #expect(light.floor == SceneFloor(gloss: 0.85, colorHex: "#0A0A0C"))
        let read = try #require(AgentDocumentRead.light(of: doc))
        #expect(read.cone == 10)
        #expect(read.rim?.angle == 30 && read.rim?.altitude == 20 && read.rim?.strength == 0.7 && read.rim?.color == "#BBD0FF")
        #expect(read.floor == AgentDocumentRead.FloorRead(finish: "glossy", gloss: 0.85, color: "#0A0A0C"))
        // rim true alone turns on the standard rim, mirrored from the key.
        var fresh = Self.spotDocument()
        _ = fresh.agentSetLight(try Self.call(##"{"rim": true, "floor": "glossy"}"##))
        #expect(fresh.light?.rim != nil && fresh.light?.floor == SceneFloor.standard)
        // And false takes them away.
        _ = doc.agentSetLight(try Self.call(##"{"rim": false, "floor": "off"}"##))
        #expect(doc.light?.rim == nil && doc.light?.floor == nil)
        let bare = try #require(AgentDocumentRead.light(of: doc))
        #expect(bare.rim == nil && bare.floor == nil)
    }

    @Test("A rim, a floor or a cone needs a real light, and says so")
    func theyNeedARealLight() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        guard case .failure(let error) = doc.agentSetLight(try Self.call(##"{"rimStrength": 0.5}"##)) else {
            Issue.record("a painted light took a rim"); return
        }
        #expect(error.message.contains("kind"))
        // Given with the kind in the same call, they land.
        #expect((try? doc.agentSetLight(try Self.call(##"{"kind": "sun", "floor": "matte"}"##)).get()) != nil)
        #expect(doc.light?.floor?.gloss == 0)
    }
}
