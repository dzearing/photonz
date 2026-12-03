import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// 3D models for an agent (`3d-models-as-layers-a-real-object-in-the-scene-l`):
/// add_model brings a file in as a layer, set_model puts a picture or a clip
/// on one of its surfaces, set_layer's tip, swing and depth turn it, and
/// read_document lists it with its surfaces.
@Suite("Agent models")
struct AgentModelTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0,
                                                   canUndo: false, canRedo: false)

    static func documentWithModel() -> (PhotonzDocument, Layer, Layer) {
        var model = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body", "Screen"]),
                                poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)),
                                name: "Laptop", frame: CGRect(x: 100, y: 100, width: 400, height: 300))
        model.turn3D = LayerTurn3D(rotationX: 10, rotationY: -25, depth: 60)
        let clip = Layer(name: "Recording", content: .image(ImageRef(pixelSize: CGSize(width: 1920, height: 1080))),
                         frame: CGRect(x: 0, y: 0, width: 192, height: 108))
        return (PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [clip, model]), model, clip)
    }

    @Test("add_model and set_model are listed and read their arguments")
    func toolsRead() throws {
        #expect(AgentTools.all.contains { $0.name == "add_model" })
        #expect(AgentTools.all.contains { $0.name == "set_model" })
        guard case .addModel(_, let call) = try Self.request("add_model", #"""
            {"path": "/tmp/thing.usdz", "frame": {"x": 10, "y": 20, "width": 300, "height": 200}, "name": "Thing"}
            """#).get() else { Issue.record("not add_model"); return }
        #expect(call.path == "/tmp/thing.usdz")
        #expect(call.frame == CGRect(x: 10, y: 20, width: 300, height: 200))
        #expect(call.name == "Thing")
        #expect(try Self.refusal("add_model", #"{}"#)?.contains("path") == true)
        #expect(try Self.refusal("add_model", #"{"path": "/tmp/thing.glb"}"#)?.contains("USDZ") == true,
                "glTF is named as needing a conversion")
        #expect(try Self.refusal("add_model", #"{"path": "/tmp/thing.png"}"#) != nil)

        guard case .setModel(_, let screen) = try Self.request("set_model", #"""
            {"layer": "A", "surface": "Screen", "show": "B"}
            """#).get() else { Issue.record("not set_model"); return }
        #expect(screen.layer == "A" && screen.surface == "Screen" && screen.show == "B")
        guard case .setModel(_, let off) = try Self.request("set_model", #"{"layer": "A", "surface": "Screen", "show": null}"#).get()
        else { Issue.record("not set_model"); return }
        #expect(off.show == nil)
        #expect(try Self.refusal("set_model", #"{"surface": "Screen"}"#)?.contains("layer") == true)
    }

    @Test("set_model puts a layer on a surface, refuses a surface the model has not got, and reads back")
    func screenLandsAndReadsBack() throws {
        var (doc, model, clip) = Self.documentWithModel()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Screen",
                                                       show: clip.id.uuidString)).get()
        #expect(doc.layer(id: model.id)?.model?.screen(for: "Screen") == clip.id)
        guard case .failure(let wrong) = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString,
                                                                                 surface: "Keyboard", show: clip.id.uuidString))
        else { Issue.record("a surface it has not got was taken"); return }
        #expect(wrong.message.contains("Body") && wrong.message.contains("Screen"), "names the surfaces it has")
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: clip.id.uuidString, surface: "Screen",
                                                                      show: nil))
        else { Issue.record("a layer that is not a model was taken"); return }
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Screen",
                                                                      show: model.id.uuidString))
        else { Issue.record("a model shown on itself was taken"); return }

        let read = AgentDocumentRead.make(doc, context: Self.context)
        let entry = try #require(read.layers.first { $0.id == model.id.uuidString })
        #expect(entry.kind == "model")
        let said = try #require(entry.model)
        #expect(said.surfaces == ["Body", "Screen"])
        #expect(said.screens == [AgentDocumentRead.ModelScreenRead(surface: "Screen", shows: clip.id.uuidString)])
        #expect(said.tip == 10 && said.swing == -25 && said.depth == 60)

        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Screen", show: nil)).get()
        #expect(doc.layer(id: model.id)?.model?.screens == nil)
    }
}
