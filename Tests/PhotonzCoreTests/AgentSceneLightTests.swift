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

    /// A group grown to three times its size holding a piece lifted 43 points
    /// by a key, the way Compose Shot builds the reel's redline shot: the
    /// piece is drawn 129 points up (task
    /// depth-of-field-softens-a-turned-window-toward-it).
    static func grownPieces() -> (PhotonzDocument, Layer) {
        var button = Layer(name: "Button",
                           content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#FF0000",
                                                                  start: .zero, end: CGPoint(x: 60, y: 24),
                                                                  fillColorHex: "#FF0000")),
                           frame: CGRect(x: 150, y: 120, width: 60, height: 24))
        button.motions = [LayerMotion(property: .depth, from: .number(43), to: .number(43),
                                      timing: MotionTiming(startMS: 0, durationMS: 1000),
                                      curve: .linear, repeats: .forever)]
        var content = GroupContent(children: [button])
        content.keeps3D = true
        var group = Layer(name: "Pieces", content: .group(content), frame: .zero)
        group.motions = [LayerMotion(property: .scale, from: .number(300), to: .number(300),
                                     timing: MotionTiming(startMS: 0, durationMS: 1000),
                                     curve: .linear, repeats: .forever)]
        return (PhotonzDocument(canvasSize: CGSize(width: 800, height: 600), layers: [group]), button)
    }

    @Test("read_document gives a piece in space the depth it is drawn at, the focus that holds it sharp")
    func readGivesTheDrawnDepth() throws {
        let (doc, button) = Self.grownPieces()
        let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 500,
                                                canUndo: false, canRedo: false)
        let read = AgentDocumentRead.make(doc, context: context)
        let piece = try #require(read.layers.first?.children?.first { $0.id == button.id.uuidString })
        #expect(piece.focusDepth == 129, "lifted 43 in a group grown three times: \(String(describing: piece.focusDepth))")
        // A layer flat on the canvas under a camera that never moved has none.
        let flat = AgentDocumentRead.make(PhotonzDocument(canvasSize: CGSize(width: 80, height: 60),
                                                          layers: [Layer(name: "Flat", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 1, colorHex: "#000000", start: .zero, end: CGPoint(x: 10, y: 10))), frame: CGRect(x: 0, y: 0, width: 10, height: 10))]),
                                          context: context)
        #expect(flat.layers.first?.focusDepth == nil)
    }

    @Test("set_camera focusOn a piece focuses on the depth it is drawn at, keyed at seconds so focus can rack")
    func focusOnAPiece() throws {
        let (drawn, button) = Self.grownPieces()
        guard case .setCamera(_, let call) = try Self.request("set_camera", """
            {"focusOn": "\(button.id.uuidString)", "blur": 8}
            """).get() else { Issue.record("not set_camera"); return }
        #expect(call.focusOn == button.id)
        var doc = drawn
        _ = try doc.agentSetCamera(call).get()
        let focus = try #require(doc.camera?.focus)
        #expect(abs(focus.depth - 129) < 1e-6 && focus.amount == 8)
        // Both at once is a question, not a call.
        #expect(try Self.refusal("set_camera", """
            {"focusOn": "\(button.id.uuidString)", "focus": 10}
            """)?.contains("focusOn") == true)
        #expect(try Self.refusal("set_camera", #"{"focusOn": "not an id"}"#) != nil)
        // A layer drawn flat has no depth to focus on, and says how to give it one.
        var flatDoc = PhotonzDocument(canvasSize: CGSize(width: 80, height: 60),
                                      layers: [Layer(name: "Flat", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 1, colorHex: "#000000", start: .zero, end: CGPoint(x: 10, y: 10))), frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        let flatID = flatDoc.layers[0].id
        guard case .failure(let error) = flatDoc.agentSetCamera(AgentCameraCall(focusBlur: 4, focusOn: flatID)) else {
            Issue.record("a flat layer has no depth to focus on"); return
        }
        #expect(error.message.contains("depth"))
    }
}
