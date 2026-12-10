import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// add_solid for an agent (`SolidPrimitive`), set_light's floor sweep and
/// material, and the read back.
@Suite("Agent solids")
struct AgentSolidTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    @Test func addSolidReadsItsNumbers() throws {
        #expect(AgentTools.all.contains { $0.name == "add_solid" })
        guard case .addSolid(_, let call) = try Self.request("add_solid", #"""
            {"kind": "cloth", "over": "box", "color": "5b1a2e", "height": 0.8, "seed": 3, "material": "velvet",
             "frame": {"x": 100, "y": 200, "width": 400, "height": 300}, "name": "Drape"}
            """#).get() else { Issue.record("not add_solid"); return }
        #expect(call.kind == .cloth)
        #expect(call.drapeOver == .box)
        #expect(call.colorHex == "#5B1A2E")
        #expect(call.height == 0.8)
        #expect(call.seed == 3)
        #expect(call.material == .some(.velvet))
        #expect(call.frame == CGRect(x: 100, y: 200, width: 400, height: 300))
        let solid = try #require(call.solid(over: nil))
        #expect(solid.kind == .cloth && solid.drapeOver == .box && solid.colorHex == "#5B1A2E")
    }

    @Test func aTurnedShapeTakesItsProfile() throws {
        guard case .addSolid(_, let call) = try Self.request("add_solid", #"""
            {"kind": "turned", "profile": [[0,0],[0.4,0],[0.5,1],[0.45,1],[0.36,0.1],[0,0.1]]}
            """#).get() else { Issue.record("not add_solid"); return }
        #expect(call.profile?.count == 6)
        #expect(try Self.refusal("add_solid", #"{"kind": "turned", "profile": [[0,0]]}"#)?.contains("two") == true)
    }

    @Test func addSolidSaysWhatIsWrong() throws {
        #expect(try Self.refusal("add_solid", #"{}"#)?.contains("kind") == true)
        #expect(try Self.refusal("add_solid", #"{"kind": "teapot"}"#)?.contains("sphere") == true)
        #expect(try Self.refusal("add_solid", #"{"kind": "sphere", "color": "red"}"#)?.contains("#RRGGBB") == true)
        #expect(try Self.refusal("add_solid", #"{"kind": "cloth", "over": "chair"}"#)?.contains("cylinder") == true)
        #expect(try Self.refusal("add_solid", #"{"kind": "sphere", "material": "jelly"}"#)?.contains("velvet") == true)
    }

    /// On a video a solid says when it comes on and how long it stays, like
    /// a shape: a reel's set stands for the whole reel, not the 5 s a drawn
    /// layer gets when nothing is said (the Lamplighter reel's panes all went
    /// at 5 s of an 8 s test, 2026-12-10).
    @Test func aSolidOnAVideoSaysWhenAndHowLong() throws {
        #expect(AgentTools.tool(named: "add_solid")?.inputSchema["properties"]?["lengthSeconds"] != nil)
        #expect(AgentTools.tool(named: "add_solid")?.inputSchema["properties"]?["seconds"] != nil)
        guard case .addSolid(_, let call) = try Self.request("add_solid", #"""
            {"kind": "box", "seconds": 2, "lengthSeconds": 26.5}
            """#).get() else { Issue.record("not add_solid"); return }
        #expect(call.placement == AgentTimePlacement(startMS: 2000, lengthMS: 26_500))
        guard case .addSolid(_, let plain) = try Self.request("add_solid", #"{"kind": "box"}"#).get() else {
            Issue.record("not add_solid"); return
        }
        #expect(plain.placement.isEmpty)
        #expect(try Self.refusal("add_solid", #"{"layer": "x", "seconds": 1}"#)?.contains("new solid") == true)
    }

    @Test func makingOneAgainKeepsWhatItDoesNotSay() throws {
        let start = SolidPrimitive(kind: .pedestal, colorHex: "#EEEEEE", height: 0.4, square: true)
        let again = try #require(AgentSolidCall(layer: "x", roundness: 0.5).solid(over: start))
        #expect(again.kind == .pedestal && again.square == true && again.height == 0.4 && again.roundness == 0.5)
        // Another kind keeps only the colour.
        let other = try #require(AgentSolidCall(layer: "x", kind: .sphere).solid(over: start))
        #expect(other.kind == .sphere && other.colorHex == "#EEEEEE" && other.height == nil)
    }

    @Test func aSolidReadsBackItsShape() {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Cloth", "Under"],
                                   primitive: SolidPrimitive(kind: .cloth, colorHex: "#5B1A2E", drapeOver: .sphere))
        content.wear(.velvet, on: nil)
        let layer = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 8, height: 8)), name: "Draped Cloth",
                                frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        let read = AgentDocumentRead.model(of: layer)
        #expect(read?.shape?.kind == "cloth")
        #expect(read?.shape?.over == "sphere")
        // Read to the hundredth, so what was set reads back as set.
        let plinth = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Top"],
                                  primitive: SolidPrimitive(kind: .pedestal))
        let plinthRead = AgentDocumentRead.model(of: Layer.model(plinth, poster: ImageRef(pixelSize: CGSize(width: 8, height: 8)),
                                                                 name: "Pedestal", frame: CGRect(x: 0, y: 0, width: 100, height: 60)))
        #expect(plinthRead?.shape?.roundness == 0.35)
        #expect(plinthRead?.shape?.height == 0.55)
        #expect(read?.surfaces == ["Cloth", "Under"])
        #expect(read?.materials?.first?.material == "velvet")
    }

    @Test func setLightSweepsAndDressesTheFloor() throws {
        guard case .setLight(_, let call) = try Self.request("set_light", #"""
            {"kind": "window", "floor": "matte", "floorSweep": 0.35, "floorMaterial": "varnished-wood"}
            """#).get() else { Issue.record("not set_light"); return }
        #expect(call.floorSweep == 0.35)
        #expect(call.floorMaterial == .some(.varnishedWood))
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        #expect((try? document.agentSetLight(call).get()) != nil)
        #expect(document.light?.floor?.sweep == 0.35)
        #expect(document.light?.floor?.material == .varnishedWood)
        let read = AgentDocumentRead.light(of: document)
        #expect(read?.floor?.sweep == 0.35)
        #expect(read?.floor?.material == "varnished-wood")
        #expect(try Self.refusal("set_light", #"{"kind": "window", "floorMaterial": "lava"}"#) != nil)
    }

    @Test func theLayerMenuOffersEveryShape() {
        let command = AppCommandTable.all.first { $0.id == .new3DShape }
        #expect(command?.menu == "Layer > New 3D Shape")
        #expect(SolidKind.menuKinds.count == 9)
    }

    /// A solid is something for a camera and a light to act on, so a
    /// picture holding one is a scene even before anything is turned: a
    /// person who adds a 3D shape reaches the Light section's real lights.
    @Test func aSolidMakesThePictureAScene() {
        var document = PhotonzDocument(canvasSize: CGSize(width: 400, height: 300))
        #expect(!document.holdsSolid)
        let content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Sphere"],
                                   primitive: SolidPrimitive(kind: .sphere))
        let ball = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 8, height: 8)), name: "Sphere",
                               frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        document.layers = [Layer(name: "Props", content: .group(GroupContent(children: [ball])), frame: .zero)]
        #expect(document.holdsSolid)
    }
}
