import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// extrude for an agent (`3d-models-as-layers-a-real-object-in-the-scene-l`,
/// pass 2): words, a shape or a logo pushed back into a solid, changed, or
/// made flat again, and read back by read_document.
@Suite("Agent extrude")
struct AgentExtrudeTests {

    static func document() -> (PhotonzDocument, Layer, Layer) {
        let words = Layer(name: "Headline", content: .text(TextContent(string: "Launch", fontSize: 120)),
                          frame: CGRect(x: 100, y: 100, width: 800, height: 160))
        var clip = Layer(name: "Recording", content: .image(ImageRef(pixelSize: CGSize(width: 1920, height: 1080))),
                         frame: CGRect(x: 0, y: 0, width: 192, height: 108))
        clip.movie = MovieRef(pixelSize: CGSize(width: 1920, height: 1080), durationMS: 4000)
        return (PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [clip, words]), words, clip)
    }

    @Test("extrude is listed and reads its arguments")
    func reads() throws {
        #expect(AgentTools.all.contains { $0.name == "extrude" })
        guard case .extrude(_, let call) = try AgentModelTests.request("extrude", #"""
            {"layer": "A", "depth": 80, "bevel": 6, "finish": "metal"}
            """#).get() else { Issue.record("not extrude"); return }
        #expect(call.layer == "A" && call.depth == 80 && call.bevel == 6 && call.finish == .metal)
        #expect(try AgentModelTests.refusal("extrude", #"{"depth": 3}"#)?.contains("layer") == true)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "finish": "velvet"}"#)?.contains("matte") == true)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "depth": -4}"#) != nil)
        guard case .extrude(_, let looked) = try AgentModelTests.request("extrude", #"""
            {"layer": "A", "look": "brushed", "edge": "round"}
            """#).get() else { Issue.record("not extrude"); return }
        #expect(looked.look == .brushed && looked.edge == .round && looked.depth == nil)
        guard case .extrude(_, let flat) = try AgentModelTests.request("extrude", #"{"layer": "A", "look": "flat"}"#).get()
        else { Issue.record("not extrude"); return }
        #expect(flat.depth == 0)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "look": "gloss"}"#)?.contains("satin") == true)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "edge": "ogee"}"#)?.contains("chamfer") == true)
    }

    @Test("A look sets the finish and the depth and chamfer that finish takes for these letters, in one call")
    func looks() throws {
        var (doc, words, _) = Self.document()
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, look: .glass)).get()
        let letters = words.extrusionLetterHeight
        #expect(doc.layer(id: words.id)?.extrusion == Extrusion.look(.glass, letterHeight: letters))
        // A look over an extruded layer replaces its depth and edge too.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, depth: 300, bevel: 40, edge: .round)).get()
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, look: .graphite)).get()
        #expect(doc.layer(id: words.id)?.extrusion == Extrusion.look(.graphite, letterHeight: letters))
        // What is said beside a look wins.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, depth: 30, look: .satin)).get()
        let said = try #require(doc.layer(id: words.id)?.extrusion)
        #expect(said.depth == 30 && said.finish == .satin && said.edge == .chamfer)
        let read = AgentDocumentRead.make(doc, context: AgentModelTests.context)
        #expect(read.layers.first { $0.id == words.id.uuidString }?.solid?.edge == "chamfer")
    }

    @Test("extrude makes words a solid, changes only what it is told, and depth 0 makes them flat again")
    func extrudesAndFlattens() throws {
        var (doc, words, _) = Self.document()
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString)).get()
        let standard = Extrusion.standard(for: words)
        #expect(doc.layer(id: words.id)?.extrusion == standard)
        #expect(doc.light != nil)

        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, finish: .metal)).get()
        #expect(doc.layer(id: words.id)?.extrusion == Extrusion(depth: standard.depth, bevel: standard.bevel, finish: .metal))
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, depth: 90, bevel: 9)).get()
        #expect(doc.layer(id: words.id)?.extrusion == Extrusion(depth: 90, bevel: 9, finish: .metal))

        let read = AgentDocumentRead.make(doc, context: AgentModelTests.context)
        let entry = try #require(read.layers.first { $0.id == words.id.uuidString })
        #expect(entry.kind == "text")
        let solid = try #require(entry.solid)
        #expect(solid.depth == 90 && solid.bevel == 9 && solid.finish == "metal")
        #expect(solid.tip == Extrusion.standardTip && solid.swing == Extrusion.standardSwing)

        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, depth: 0)).get()
        #expect(doc.layer(id: words.id)?.extrusion == nil)
        let flat = AgentDocumentRead.make(doc, context: AgentModelTests.context)
        #expect(flat.layers.first { $0.id == words.id.uuidString }?.solid == nil)
    }

    @Test("extrude dresses a solid in a real material by name, a finish takes it off, and read_document says it")
    func materials() throws {
        guard case .extrude(_, let call) = try AgentModelTests.request("extrude", #"""
            {"layer": "A", "material": "brushed-aluminum"}
            """#).get() else { Issue.record("not extrude"); return }
        #expect(call.material == .some(.brushedAluminum))
        guard case .extrude(_, let none) = try AgentModelTests.request("extrude", #"{"layer": "A", "material": "none"}"#).get()
        else { Issue.record("not extrude"); return }
        #expect(none.material == .some(nil))
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "material": "unobtainium"}"#)?.contains("velvet") == true)

        var (doc, words, _) = Self.document()
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, material: .velvet)).get()
        let made = try #require(doc.layer(id: words.id)?.extrusion)
        #expect(made.material == .velvet && made.finish == NaturalMaterial.velvet.paintedFinish)
        // A change to the depth keeps the material.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, depth: 60)).get()
        #expect(doc.layer(id: words.id)?.extrusion?.material == .velvet)
        let read = AgentDocumentRead.make(doc, context: AgentModelTests.context)
        #expect(read.layers.first { $0.id == words.id.uuidString }?.solid?.material == "velvet")
        // A finish is the surface alone: it takes the material off.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, finish: .satin)).get()
        #expect(doc.layer(id: words.id)?.extrusion?.material == nil)
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, material: .gold)).get()
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: words.id.uuidString, material: .some(nil))).get()
        #expect(doc.layer(id: words.id)?.extrusion?.material == nil)
        #expect(AgentDocumentRead.make(doc, context: AgentModelTests.context)
            .layers.first { $0.id == words.id.uuidString }?.solid?.material == nil)
    }

    @Test("extrude tunes fur, plush and felt by their fibres, keeps them through other changes, and read_document says them")
    func fibres() throws {
        guard case .extrude(_, let call) = try AgentModelTests.request("extrude", #"""
            {"layer": "A", "material": "fur", "fibres": {"length": 0.9, "curl": 0.4}}
            """#).get() else { Issue.record("not extrude"); return }
        #expect(call.material == .some(.fur))
        #expect(call.fibres?.length == 0.9 && call.fibres?.curl == 0.4 && call.fibres?.density == nil)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "fibres": {"length": 3}}"#)?
            .contains("0 to 1") == true)
        #expect(try AgentModelTests.refusal("extrude", #"{"layer": "A", "fibres": {"fluff": 0.5}}"#)?
            .contains("clumping") == true)

        var (doc, words, _) = Self.document()
        let id = words.id.uuidString
        var tuned = call
        tuned.layer = id
        _ = try doc.agentExtrude(tuned).get()
        let made = try #require(doc.layer(id: words.id)?.extrusion)
        #expect(made.material == .fur)
        let own = try #require(NaturalMaterial.fur.fibreLook)
        #expect(made.fibreLook == FibreLook(length: 0.9, density: own.density, curl: 0.4, clumping: own.clumping,
                                            variation: own.variation))
        // A deeper block keeps the strands as they were tuned.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: id, depth: 70)).get()
        #expect(doc.layer(id: words.id)?.extrusion?.fibreLook?.length == 0.9)
        let read = AgentDocumentRead.make(doc, context: AgentModelTests.context)
        let solid = try #require(read.layers.first { $0.id == id }?.solid)
        #expect(solid.material == "fur" && solid.fibres?.length == 0.9 && solid.fibres?.curl == 0.4)
        // Strands on a material without any are refused, in words.
        _ = try doc.agentExtrude(AgentExtrudeCall(layer: id, material: .gold)).get()
        guard case .failure(let error) = doc.agentExtrude(AgentExtrudeCall(layer: id, fibres: .init(length: 0.5))) else {
            Issue.record("gold took fibres"); return
        }
        #expect(error.message.contains("fur, plush or felt"))
        #expect(AgentDocumentRead.make(doc, context: AgentModelTests.context)
            .layers.first { $0.id == id }?.solid?.fibres == nil)
    }

    @Test("extrude refuses a clip and a layer that is not there, in words")
    func refuses() {
        var (doc, _, clip) = Self.document()
        guard case .failure(let error) = doc.agentExtrude(AgentExtrudeCall(layer: clip.id.uuidString)) else {
            Issue.record("a clip was extruded"); return
        }
        #expect(error.message.contains("Recording"))
        guard case .failure = doc.agentExtrude(AgentExtrudeCall(layer: UUID().uuidString)) else {
            Issue.record("a missing layer was extruded"); return
        }
    }
}
