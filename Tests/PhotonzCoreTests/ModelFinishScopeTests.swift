import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The Finish section says whose look it shows, and a part is dressed whole
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Whose finish and pattern it is")
struct ModelFinishScopeTests {

    static func model() -> ModelContent {
        ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Face1", "Face2", "Face3"])
    }

    @Test func theWholeModelSaysHowManyFacesDiffer() {
        var m = Self.model()
        #expect(m.finishScope(of: nil, as: .face).note == "Whole model")
        m.wear(.rawWood, on: nil)
        m.setPattern(MaterialPattern(kind: .stripes), on: nil)
        #expect(m.finishScope(of: nil, as: .face).note == "Whole model")
        // The top's boards turned: its own look from then on.
        m.placePattern(MaterialPlacement(turn: 90), on: "Face2")
        #expect(m.finishScope(of: nil, as: .face).note == "Whole model, 1 face differs")
        m.wear(.gold, on: "Face3")
        #expect(m.finishScope(of: nil, as: .face).note == "Whole model, 2 faces differ")
        // A face wearing its own copy of the very same look does not differ.
        m.placePattern(MaterialPlacement(turn: 0).bounded, on: "Face2")
        m.setPlacement(nil, on: "Face2")
        #expect(m.finishScope(of: nil, as: .face).note == "Whole model, 1 face differs")
    }

    @Test func aFaceSaysWhetherItsLookIsItsOwn() {
        var m = Self.model()
        #expect(m.finishScope(of: ["Face1"], as: .face).note == "This face")
        m.wear(.rawWood, on: nil)
        #expect(m.finishScope(of: ["Face1"], as: .face).note == "Same as model")
        m.wear(.gold, on: "Face1")
        #expect(m.finishScope(of: ["Face1"], as: .face).note == "This face only")
        #expect(m.finishScope(of: ["Face1", "Face2"], as: .part).note == "This part only")
        #expect(m.finishScope(of: ["Face2", "Face3"], as: .part).note == "Same as model")
    }

    @Test func everyNoteFitsThePanel() {
        for scope in [ModelFinishScope.whole(differing: 0), .whole(differing: 999), .own(.surface), .shared, .unset(.group)] {
            #expect(scope.note.count <= 40, "\(scope.note)")
        }
        #expect(ModelFinishPick(surface: "Panel20000003") == .panel)
        #expect(ModelFinishPick(surface: "Surface4") == .surface)
        #expect(ModelFinishPick(surface: "Face4") == .face)
    }

    @Test func aPartsPatternIsLaidOnAllItsFacesAtOnce() {
        var m = Self.model()
        m.wear(.rawWood, on: nil)
        var boards = MaterialPattern.Change()
        boards.species = .walnut
        m.layPattern(boards, turn: 90, on: ["Face1", "Face2"])
        let laid = m.pattern(across: ["Face1", "Face2"])
        #expect(laid.pattern?.wood?.species == .walnut)
        #expect(laid.placement.turn == 90)
        #expect(laid.placement.facing == nil, "it lies as a whole part's does")
        #expect(!laid.several)
        #expect(m.pattern(for: "Face3") == nil, "the rest is left alone")
        #expect(m.pattern(across: ["Face1", "Face3"]).several)
        m.layPattern(nil, off: true, on: ["Face1", "Face2"])
        #expect(m.pattern(for: "Face1") == nil)
    }

    /// A model of two parts, each two faces, numbered in blocks as the app does.
    static func house() -> (PhotonzDocument, Layer) {
        let b = ModelerAssembly.block
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"),
                                   materials: ["Face\(b + 1)", "Face\(b + 2)", "Face\(2 * b + 1)", "Face\(2 * b + 2)"])
        var solid = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        solid.parts = [ModelerPart(group: "Walls", children: [
            ModelerPart(name: "Left Door", body: ModelRef(fileExtension: ModeledSolid.fileExtension)),
            ModelerPart(name: "Post", body: ModelRef(fileExtension: ModeledSolid.fileExtension))])]
        content.modeled = solid
        let layer = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)), name: "House",
                                frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        return (PhotonzDocument(canvasSize: CGSize(width: 800, height: 600), layers: [layer]), layer)
    }

    @Test func anAgentDressesAPartOrAGroupByNameInOneCall() throws {
        let b = ModelerAssembly.block
        var (doc, layer) = Self.house()
        let one = try AgentPatternTests.call(#"{"layer":"\#(layer.id.uuidString)","surface":"left door","material":"raw-wood","pattern":{"species":"walnut"}}"#)
        guard case .success = doc.agentSetModel(one) else { Issue.record("refused"); return }
        var m = try #require(doc.layer(id: layer.id)?.model)
        #expect(m.pattern(for: "Face\(b + 1)")?.wood?.species == .walnut)
        #expect(m.pattern(for: "Face\(b + 2)")?.wood?.species == .walnut)
        #expect(m.material(for: "Face\(2 * b + 1)") == nil, "the post is left alone")
        let all = try AgentPatternTests.call(#"{"layer":"\#(layer.id.uuidString)","surface":"Walls","material":"gold"}"#)
        guard case .success = doc.agentSetModel(all) else { Issue.record("refused"); return }
        m = try #require(doc.layer(id: layer.id)?.model)
        #expect(m.materials.allSatisfy { m.ownMaterial(for: $0) == .gold })
        // A name that is neither is still refused, and nothing changes.
        let before = doc
        let bad = try AgentPatternTests.call(#"{"layer":"\#(layer.id.uuidString)","surface":"Roof","material":"gold"}"#)
        guard case .failure(let error) = doc.agentSetModel(bad) else { Issue.record("not refused"); return }
        #expect(error.message.contains("Roof"))
        #expect(doc == before)
    }
}
