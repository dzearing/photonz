import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The scene light and depth of field for an agent
/// (`photonz-renders-a-lit-scene-one-light-real-shado`): set_light sets the
/// one light, set_camera's focus and blur set depth of field, and
/// read_document gives both back in the words the tools take.
@Suite("Agent scene light and depth of field")
struct AgentSceneLightTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    @Test("set_light is listed, and asks for its angles, softness, strength, colour and on")
    func lightIsAsked() throws {
        #expect(AgentTools.all.contains { $0.name == "set_light" })
        guard case .setLight(_, let call) = try Self.request("set_light", #"""
            {"angle": 45, "altitude": 50, "softness": 0.3, "strength": 0.8, "shadowColor": "#302050"}
            """#).get() else { Issue.record("not set_light"); return }
        #expect(call.angle == 45 && call.altitude == 50 && call.softness == 0.3 && call.strength == 0.8)
        #expect(call.shadowColorHex == "#302050")
        #expect(call.on == nil)
        guard case .setLight(_, let off) = try Self.request("set_light", #"{"on": false}"#).get()
        else { Issue.record("not set_light"); return }
        #expect(off.on == false)
        #expect(try Self.refusal("set_light", #"{}"#)?.contains("say") == true)
        #expect(try Self.refusal("set_light", #"{"shadowColor": "purple-ish"}"#)?.contains("#RRGGBB") == true)
    }

    @Test("set_light lights the scene, reads back, and on false takes the light away")
    func lightLandsAndReadsBack() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0,
                                                canUndo: false, canRedo: false)
        #expect(AgentDocumentRead.make(doc, context: context).light == nil, "no light, nothing to read")
        _ = try doc.agentSetLight(AgentLightCall(on: true)).get()
        #expect(doc.light == .standard, "on alone is the standard light")
        _ = try doc.agentSetLight(AgentLightCall(angle: 45, strength: 2, shadowColorHex: "#302050")).get()
        #expect(doc.light?.angle == 45)
        #expect(doc.light?.strength == 1, "held to its range")
        #expect(doc.light?.altitude == SceneLight.standard.altitude, "what was not said stays")
        let read = try #require(AgentDocumentRead.make(doc, context: context).light)
        #expect(read.angle == 45 && read.strength == 1 && read.shadowColor == "#302050")
        _ = try doc.agentSetLight(AgentLightCall(on: false)).get()
        #expect(doc.light == nil)
    }

    @Test("set_camera's focus and blur set depth of field, read back, and blur 0 takes it away")
    func depthOfField() throws {
        guard case .setCamera(_, let call) = try Self.request("set_camera", #"{"focus": 120, "blur": 6}"#).get()
        else { Issue.record("not set_camera"); return }
        #expect(call.focusDepth == 120 && call.focusBlur == 6)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        _ = try doc.agentSetCamera(call).get()
        #expect(doc.camera?.focus == CameraFocus(depth: 120, amount: 6))
        let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0,
                                                canUndo: false, canRedo: false)
        let camera = try #require(AgentDocumentRead.make(doc, context: context).camera)
        #expect(camera.focus == 120 && camera.blur == 6)
        // Blur alone keeps the focus where it was.
        _ = try doc.agentSetCamera(AgentCameraCall(focusBlur: 3)).get()
        #expect(doc.camera?.focus == CameraFocus(depth: 120, amount: 3))
        _ = try doc.agentSetCamera(AgentCameraCall(focusBlur: 0)).get()
        #expect(doc.camera?.focus == nil)
        #expect(try Self.refusal("set_camera", #"{"blur": -2}"#) != nil)
    }
}
