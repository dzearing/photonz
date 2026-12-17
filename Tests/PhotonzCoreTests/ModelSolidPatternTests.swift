import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// model_solid lays a pattern on the solid it makes or works on in the same
/// call (and the same undo step) as its material, read the same way as
/// set_model's (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("model_solid patterns")
struct ModelSolidPatternTests {

    static let drawn = #"[{"draw":"rectangle","on":"ground","center":[0,0,0],"width":1,"height":1}]"#

    @Test func patternTurnAndShiftAreReadLikeSetModels() throws {
        let c = try AgentModelerTests.call(#"""
        {"steps":\#(Self.drawn),"material":"varnished-wood",
         "pattern":{"kind":"stripes","size":0.12,"species":"walnut"},"turn":90,"shift":[0.03,0]}
        """#)
        #expect(c.material == .some(.varnishedWood))
        #expect(c.pattern?.kind == .stripes)
        #expect(c.pattern?.size == 0.12)
        #expect(c.pattern?.species == .walnut)
        #expect(c.turn == 90)
        #expect(c.shift == [0.03, 0])
        #expect(c.touchesPattern)
    }

    @Test func noneTakesItOffAndBadWordsAreRefused() throws {
        let off = try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn),"pattern":"none"}"#)
        #expect(off.takesPatternOff)
        let kind = try AgentModelerTests.refusal(#"{"steps":\#(Self.drawn),"material":"ceramic","pattern":{"kind":"tartan"}}"#)
        #expect(kind?.contains("noise, cells, stripes, rings") == true, "refused with: \(kind ?? "nothing")")
        let shift = try AgentModelerTests.refusal(#"{"steps":\#(Self.drawn),"material":"ceramic","shift":[1]}"#)
        #expect(shift?.contains("shift") == true)
    }

    @Test func aNewSolidAskedForAPatternWithNoMaterialIsRefusedBeforeAnythingIsDrawn() throws {
        let said = try AgentModelerTests.refusal(#"{"steps":\#(Self.drawn),"pattern":{"kind":"cells"}}"#)
        #expect(said?.contains("material") == true, "refused with: \(said ?? "nothing")")
    }

    @Test func dressingLaysMaterialThenPatternOnTheWholeModel() throws {
        let c = try AgentModelerTests.call(#"""
        {"steps":\#(Self.drawn),"material":"ceramic","pattern":{"kind":"cells","size":0.3},"turn":45}
        """#)
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body"])
        content.dress(c)
        #expect(content.material(for: nil) == .ceramic)
        #expect(content.pattern(for: nil)?.kind == .cells)
        #expect(content.pattern(for: nil)?.size == 0.3)
        #expect(content.placement(for: nil).turn == 45)
    }

    @Test func aPatternChangeOnAnAlreadyDressedSolidKeepsItsMaterial() throws {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body"])
        content.dress(try AgentModelerTests.call(#"{"steps":\#(Self.drawn),"material":"raw-wood","pattern":{"kind":"noise"}}"#))
        let later = try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn),"pattern":{"size":0.5}}"#)
        #expect(content.patternRefusal(for: later) == nil)
        content.dress(later)
        #expect(content.material(for: nil) == .rawWood)
        #expect(content.pattern(for: nil)?.kind == .noise)
        #expect(content.pattern(for: nil)?.size == 0.5)
        content.dress(try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn),"pattern":"none"}"#))
        #expect(content.pattern(for: nil) == nil)
        #expect(content.material(for: nil) == .rawWood)
    }

    @Test func anUndressedSolidRefusesAPatternInPlainWords() throws {
        let content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body"])
        let call = try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn),"pattern":{"kind":"noise"}}"#)
        #expect(content.patternRefusal(for: call)?.contains("material") == true)
        let withOne = try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn),"material":"paper","pattern":{"kind":"noise"}}"#)
        #expect(content.patternRefusal(for: withOne) == nil)
    }

    @Test func noPatternWordsLeaveThePatternAlone() throws {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body"])
        content.dress(try AgentModelerTests.call(#"{"steps":\#(Self.drawn),"material":"raw-wood","pattern":{"kind":"noise"}}"#))
        let plain = try AgentModelerTests.call(#"{"layer":"L","steps":\#(Self.drawn)}"#)
        #expect(!plain.touchesPattern)
        content.dress(plain)
        #expect(content.pattern(for: nil)?.kind == .noise)
    }
}
