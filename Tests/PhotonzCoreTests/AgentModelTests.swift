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
        #expect(off.show == nil && off.touchesScreen)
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

    @Test("set_model material dresses one surface or the whole model, and reads back")
    func materialLandsAndReadsBack() throws {
        var (doc, model, clip) = Self.documentWithModel()
        // The whole model: every surface wears it.
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                       touchesScreen: false, material: .some(.gold))).get()
        var worn = try #require(doc.layer(id: model.id)?.model)
        #expect(worn.material(for: "Body") == .gold && worn.material(for: "Screen") == .gold)
        // One surface over it, and a screen put on without touching either.
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Body", show: nil,
                                                       touchesScreen: false, material: .some(.rubber))).get()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Screen",
                                                       show: clip.id.uuidString)).get()
        worn = try #require(doc.layer(id: model.id)?.model)
        #expect(worn.material(for: "Body") == .rubber && worn.material(for: "Screen") == .gold)
        #expect(worn.screen(for: "Screen") == clip.id)
        // A material call leaves the screen alone.
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Screen", show: nil,
                                                       touchesScreen: false, material: .some(.clearGlass))).get()
        #expect(doc.layer(id: model.id)?.model?.screen(for: "Screen") == clip.id)

        let read = AgentDocumentRead.make(doc, context: Self.context)
        let said = try #require(read.layers.first { $0.id == model.id.uuidString }?.model)
        #expect(said.materials == [
            AgentDocumentRead.ModelMaterialRead(surface: nil, material: "gold"),
            AgentDocumentRead.ModelMaterialRead(surface: "Body", material: "rubber"),
            AgentDocumentRead.ModelMaterialRead(surface: "Screen", material: "clear-glass"),
        ])

        // Taking one off falls back to the whole model's; the whole model's
        // picked again replaces every surface's own.
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Body", show: nil,
                                                       touchesScreen: false, material: .some(nil))).get()
        #expect(doc.layer(id: model.id)?.model?.material(for: "Body") == .gold)
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                       touchesScreen: false, material: .some(.copper))).get()
        #expect(doc.layer(id: model.id)?.model?.worn == [ModelWorn(surface: nil, material: .copper)])
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                       touchesScreen: false, material: .some(nil))).get()
        #expect(doc.layer(id: model.id)?.model?.worn == nil)
        // A surface it has not got is refused; a screen needs a surface.
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: "Lid",
                                                                      show: nil, touchesScreen: false,
                                                                      material: .some(.gold)))
        else { Issue.record("a surface it has not got was dressed"); return }
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil,
                                                                      show: clip.id.uuidString))
        else { Issue.record("a screen with no surface was taken"); return }
    }

    @Test("set_model reads material, with or without a surface, and keeps a screen it was not told about")
    func materialArgumentsRead() throws {
        guard case .setModel(_, let whole) = try Self.request("set_model", #"{"layer": "A", "material": "brushed-aluminum"}"#).get()
        else { Issue.record("not set_model"); return }
        #expect(whole.surface == nil && whole.material == .some(.brushedAluminum) && !whole.touchesScreen)
        guard case .setModel(_, let one) = try Self.request("set_model", #"{"layer": "A", "surface": "Body", "material": "none"}"#).get()
        else { Issue.record("not set_model"); return }
        #expect(one.surface == "Body" && one.material == .some(nil) && !one.touchesScreen)
        guard case .setModel(_, let both) = try Self.request("set_model", #"{"layer": "A", "surface": "Screen", "show": "B", "material": "clear-glass"}"#).get()
        else { Issue.record("not set_model"); return }
        #expect(both.touchesScreen && both.show == "B" && both.material == .some(.clearGlass))
        #expect(try Self.refusal("set_model", #"{"layer": "A", "material": "marble"}"#)?.contains("gold") == true,
                "names the materials it knows")
        #expect(try Self.refusal("set_model", #"{"layer": "A"}"#)?.contains("surface") == true)
        #expect(try Self.refusal("set_model", #"{"layer": "A", "show": "B"}"#)?.contains("surface") == true)
    }

    @Test("A model layer's materials survive saving")
    func materialRoundTrips() throws {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body", "Screen"])
        content.wear(.velvet, on: nil)
        content.wear(.ceramic, on: "Body")
        let back = try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(content))
        #expect(back == content)
        let old = try JSONDecoder().decode(ModelContent.self, from: Data(#"{"asset":{"id":"6F1D1E3B-6A4B-4C4F-9C2E-1B2A3C4D5E6F","fileExtension":"usdz"},"materials":["Body"]}"#.utf8))
        #expect(old.worn == nil && old.material(for: "Body") == nil)
    }
}
