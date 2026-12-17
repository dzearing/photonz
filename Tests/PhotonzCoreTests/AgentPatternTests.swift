import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// set_model lays a pattern made by code on a material (whole model or one
/// surface), turns and shifts it, and read_document says what lies where
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Agent patterns")
struct AgentPatternTests {

    static func call(_ json: String) throws -> AgentModelScreenCall {
        guard case .setModel(_, let call) = try AgentModelTests.request("set_model", json).get() else {
            throw AgentToolError("not set_model")
        }
        return call
    }

    static func doc() -> (PhotonzDocument, Layer) {
        let (doc, model, _) = AgentModelTests.documentWithModel()
        return (doc, model)
    }

    @Test func patternIsReadByItsNamedNumbers() throws {
        let c = try Self.call(#"""
        {"layer":"L","surface":"Body","pattern":{"kind":"stripes","size":0.15,"color":"#5A3B22","contrast":0.4,
         "sharpness":0.9,"warp":0.1,"stretch":8,"roughness":0.6,"relief":0.001,"seed":3},"turn":90,"shift":[0.02,0.01]}
        """#)
        #expect(c.pattern?.kind == .stripes)
        #expect(c.pattern?.size == 0.15)
        #expect(c.pattern?.colorHex == "#5A3B22")
        #expect(c.pattern?.stretch == 8)
        #expect(c.pattern?.roughness == 0.6)
        #expect(c.pattern?.relief == 0.001)
        #expect(c.pattern?.seed == 3)
        #expect(c.turn == 90)
        #expect(c.shift == [0.02, 0.01])
        #expect(!c.touchesScreen)
    }

    @Test func aPatternAloneNeedsNoSurface() throws {
        let c = try Self.call(#"{"layer":"L","pattern":{"kind":"rings"}}"#)
        #expect(c.surface == nil)
        #expect(c.pattern?.kind == .rings)
    }

    @Test func noneTakesThePatternOff() throws {
        let c = try Self.call(#"{"layer":"L","pattern":"none"}"#)
        #expect(c.takesPatternOff)
    }

    @Test func badPatternWordsAreRefusedInPlainWords() throws {
        let kind = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"kind":"tartan"}}"#)
        #expect(kind?.contains("noise, cells, stripes, rings") == true, "refused with: \(kind ?? "nothing")")
        let colour = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"color":"red"}}"#)
        #expect(colour?.contains("#RRGGBB") == true)
        let shift = try AgentModelTests.refusal("set_model", #"{"layer":"L","shift":[1]}"#)
        #expect(shift?.contains("shift") == true)
    }

    @Test func aPatternLiesOnTheWholeModelsMaterial() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.rawWood)))
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.kind = .rings
        change.size = 0.004
        c.pattern = change
        c.turn = 30
        try doc.agentSetModel(c).get()
        let m = try #require(doc.layer(id: model.id)?.model)
        #expect(m.pattern(for: nil)?.kind == .rings)
        #expect(m.pattern(for: nil)?.size == 0.004)
        #expect(m.pattern(for: "Body")?.kind == .rings)
        #expect(m.placement(for: nil).turn == 30)
    }

    @Test func aPatternOnASurfaceWearingTheWholeModelsMaterialGivesItItsOwn() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.ceramic)))
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: "Body", show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.kind = .cells
        c.pattern = change
        c.facing = Vec3(0, 0, 1)
        try doc.agentSetModel(c).get()
        let m = try #require(doc.layer(id: model.id)?.model)
        #expect(m.ownMaterial(for: "Body") == .ceramic)
        #expect(m.pattern(for: "Body")?.kind == .cells)
        #expect(m.pattern(for: "Screen") == nil)
        #expect(m.placement(for: "Body").facing == Vec3(0, 0, 1))
    }

    @Test func aPatternWithNoMaterialToLieOnIsRefused() throws {
        var (doc, model) = Self.doc()
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: "Body", show: nil, touchesScreen: false)
        c.pattern = MaterialPattern.Change()
        guard case .failure(let error) = doc.agentSetModel(c) else {
            Issue.record("a pattern with nothing under it landed")
            return
        }
        #expect(error.message.contains("material"))
    }

    @Test func aChangeKeepsWhatItDoesNotSay() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.rawWood)))
        var first = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.kind = .stripes
        change.size = 0.2
        first.pattern = change
        first.shift = [0.05, 0]
        try doc.agentSetModel(first).get()
        var second = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var relief = MaterialPattern.Change()
        relief.relief = 0.003
        second.pattern = relief
        second.turn = 90
        try doc.agentSetModel(second).get()
        let m = try #require(doc.layer(id: model.id)?.model)
        #expect(m.pattern(for: nil)?.size == 0.2)
        #expect(m.pattern(for: nil)?.relief == 0.003)
        #expect(m.placement(for: nil).shiftAlong == 0.05)
        #expect(m.placement(for: nil).turn == 90)
    }

    @Test func takingThePatternOffLeavesTheMaterial() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.rawWood)))
        var on = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        on.pattern = MaterialPattern.Change()
        try doc.agentSetModel(on).get()
        var off = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        off.takesPatternOff = true
        try doc.agentSetModel(off).get()
        let m = try #require(doc.layer(id: model.id)?.model)
        #expect(m.pattern(for: nil) == nil)
        #expect(m.material(for: nil) == .rawWood)
    }

    @Test func readDocumentSaysWhatPatternLiesWhere() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.rawWood)))
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.kind = .rings
        c.pattern = change
        c.turn = 45
        try doc.agentSetModel(c).get()
        let layer = try #require(doc.layer(id: model.id))
        let read = try #require(AgentDocumentRead.model(of: layer))
        let worn = try #require(read.materials?.first)
        #expect(worn.pattern?.kind == "rings")
        // Rings on raw wood come at the wood's own grain size.
        #expect(worn.pattern?.size == MaterialPattern(kind: .rings, on: .rawWood).size)
        #expect(worn.turn == 45)
    }

    @Test func aPhotoOnThisMacBecomesThePattern() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("photonz-oak-\(UUID().uuidString).png")
        try Data([0x89, 0x50]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let c = try Self.call(#"{"layer":"L","pattern":{"kind":"photo","photo":"\#(file.path)","size":0.8}}"#)
        #expect(c.pattern?.kind == .photo)
        #expect(c.pattern?.photo == file.path)
        #expect(c.pattern?.size == 0.8)
        // A photo alone says what kind it is.
        let bare = try Self.call(#"{"layer":"L","pattern":{"photo":"\#(file.path)"}}"#)
        #expect(bare.pattern?.kind == .photo)
    }

    @Test func aPhotoThatIsNotThereIsRefusedInPlainWords() throws {
        let missing = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"photo":"/nowhere/oak.jpg"}}"#)
        #expect(missing?.contains("/nowhere/oak.jpg") == true, "refused with: \(missing ?? "nothing")")
        let relative = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"photo":"oak.jpg"}}"#)
        #expect(relative?.contains("full path") == true, "refused with: \(relative ?? "nothing")")
    }

    @Test func readDocumentSaysWhichPhotoAPatternIs() throws {
        var (doc, model) = Self.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.ceramic)))
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.kind = .photo
        change.photo = "/tmp/granite.jpg"
        c.pattern = change
        try doc.agentSetModel(c).get()
        let layer = try #require(doc.layer(id: model.id))
        let read = try #require(AgentDocumentRead.model(of: layer))
        #expect(read.materials?.first?.pattern?.kind == "photo")
        #expect(read.materials?.first?.pattern?.photo == "/tmp/granite.jpg")
    }

    @Test func setModelTeachesPatternTurnAndShift() throws {
        let tool = try #require(AgentTools.all.first { $0.name == "set_model" })
        let text = tool.inputSchema.encodedString()
        for word in ["pattern", "turn", "shift", "stripes", "relief", "stretch", "photo"] {
            #expect(text.contains(word), "set_model's schema never says \(word)")
        }
    }
}
