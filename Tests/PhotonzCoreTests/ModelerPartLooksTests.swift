import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A part's colour and material keyed on the timeline (task
/// `animate-inside-a-3d-model-on-the-timeline-parts`): a colour crossfades and
/// a change of material dissolves over the key's span, never pops.
@Suite("Modeler: a part's colour and material keyed")
struct ModelerPartLooksTests {

    typealias House = ModelerPartKeysTests.House

    static func rgb(_ hex: String) -> Vec3 { LitColor.rgb(hex) }

    @Test("A colour keyed red to blue over a second is half way at half a second, and holds outside its keys")
    func colourCrossfades() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartColorKeys(h.door, [(0, "#FF0000", .linear), (1000, "#0000FF", nil)])
        #expect(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.door]?.colorHex == "#FF0000")
        let half = try #require(h.modeled.partLooks(atMS: 500, cycleMS: 10_000)[h.door]?.colorHex)
        let c = Self.rgb(half)
        #expect(abs(c.x - 0.5) < 0.01 && c.y == 0 && abs(c.z - 0.5) < 0.01)
        #expect(h.modeled.partLooks(atMS: 4000, cycleMS: 10_000)[h.door]?.colorHex == "#0000FF")
        // Nothing else in the house changes colour.
        #expect(h.modeled.partLooks(atMS: 500, cycleMS: 10_000)[h.floor] == nil)
        #expect(h.modeled.partLooks(atMS: 500, cycleMS: 10_000)[h.roofSlab] == nil)
        // A colour moves nothing.
        #expect(h.modeled.partPoses(atMS: 500, cycleMS: 10_000).isEmpty)
    }

    @Test("Every frame of a colour crossfade is a small step from the last: no pop")
    func colourNeverJumps() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartColorKeys(h.door, [(0, "#C0392B", nil), (1000, "#2E86C1", nil)])
        var last: Vec3?
        for ms in stride(from: 0, through: 1000, by: 33) {
            let c = Self.rgb(try #require(h.modeled.partLooks(atMS: ms, cycleMS: 10_000)[h.door]?.colorHex))
            if let last { #expect((c - last).length < 0.08) }
            last = c
        }
    }

    @Test("A keyed material is tuned for its own part, and what is not said stays")
    func keyedMaterialIsTuned() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartMaterialKeys(h.door, [(0, .glossyPlastic, .linear), (1000, .light, nil)])
        h.modeled.settingPartMaterialKeys(h.roofSlab, [(0, .tintedGlass, nil)])
        h.modeled.tuningPartMaterial(h.door, MaterialTuning(brightness: 12, beam: 1))
        h.modeled.tuningPartMaterial(h.door, MaterialTuning(beam: 0.5))
        h.modeled.tuningPartMaterial(h.roofSlab, MaterialTuning(tint: 0.6))
        let looks = h.modeled.partLooks(atMS: 1000, cycleMS: 10_000)
        // Over the model's own settings, which still reach what it leaves out.
        let lamp = try #require(looks[h.door]?.litMaterial(baseHex: "#FFFFFF", finish: MaterialTuning(brightness: 2))?.surface)
        #expect(lamp.emission == 12 && lamp.beam == 0.5)
        #expect(looks[h.roofSlab]?.litMaterial(baseHex: "#FFFFFF")?.surface?.window == 0.6)
        // It survives its keys being set again, and saving.
        h.modeled.settingPartMaterialKeys(h.roofSlab, [(0, .tintedGlass, nil)], replace: true)
        let back = try JSONDecoder().decode([ModelerPartKeys].self, from: JSONEncoder().encode(h.modeled.partKeys ?? []))
        #expect(back.first { $0.part == h.roofSlab }?.finish?.tint == 0.6)
        // Nothing to tune where no material is keyed.
        h.modeled.tuningPartMaterial(h.floor, MaterialTuning(tint: 0.6))
        #expect(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.floor] == nil)
    }

    @Test("A group's colour reaches every part in it, and a part's own colour wins over its group's")
    func groupColourCarries() {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartColorKeys(h.roofGroup, [(0, "#336699", nil)])
        #expect(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.roofSlab]?.colorHex == "#336699")
        h.modeled.settingPartColorKeys(h.roofSlab, [(0, "#AA0000", nil)])
        #expect(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.roofSlab]?.colorHex == "#AA0000")
    }

    @Test("A material keyed wood to glass dissolves: wood at its first key, glass at its last, a mix between")
    func materialDissolves() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartMaterialKeys(h.door, [(0, .varnishedWood, .linear), (2000, .clearGlass, nil)])
        let start = try #require(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.door])
        #expect(start.material == .varnishedWood && start.mix == 0)
        let mid = try #require(h.modeled.partLooks(atMS: 1000, cycleMS: 10_000)[h.door])
        #expect(mid.material == .varnishedWood && mid.dissolvingTo == .clearGlass)
        #expect(abs(mid.mix - 0.5) < 1e-9)
        let end = try #require(h.modeled.partLooks(atMS: 2000, cycleMS: 10_000)[h.door])
        #expect(end.material == .clearGlass && end.mix == 0)
        let held = try #require(h.modeled.partLooks(atMS: 9000, cycleMS: 10_000)[h.door])
        #expect(held.material == .clearGlass)
        // Half way the real material is half glass.
        let lit = try #require(mid.litMaterial(baseHex: "#D9D6D0"))
        #expect(abs(lit.transmission - 0.5) < 0.01)
    }

    @Test("Three materials in a row: the middle key is reached exactly, and each run dissolves only its own two")
    func threeMaterials() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartMaterialKeys(h.door, [(0, .rawWood, .linear), (1000, .gold, .linear), (2000, .ceramic, nil)])
        let one = try #require(h.modeled.partLooks(atMS: 1000, cycleMS: 10_000)[h.door])
        #expect(one.material == .gold && one.mix == 0)
        let late = try #require(h.modeled.partLooks(atMS: 1500, cycleMS: 10_000)[h.door])
        #expect(late.material == .gold && late.dissolvingTo == .ceramic && abs(late.mix - 0.5) < 1e-9)
        // A key added between keeps the others where they were.
        h.modeled.settingPartMaterialKeys(h.door, [(500, .clearGlass, nil)])
        #expect(h.modeled.partLooks(atMS: 500, cycleMS: 10_000)[h.door]?.material == .clearGlass)
        #expect(h.modeled.partLooks(atMS: 1000, cycleMS: 10_000)[h.door]?.material == .gold)
        #expect(h.modeled.partLooks(atMS: 2000, cycleMS: 10_000)[h.door]?.material == .ceramic)
        #expect(h.modeled.partMotion(h.door, .material)?.keyframes.count == 4)
    }

    @Test("Wood to glass never pops: every real property moves a small step a frame, at 30 frames a second over a second")
    func dissolveNeverPops() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartMaterialKeys(h.door, [(0, .varnishedWood, nil), (1000, .clearGlass, nil)])
        var last: LitMaterial?
        for ms in stride(from: 0, through: 1000, by: 33) {
            let look = try #require(h.modeled.partLooks(atMS: ms, cycleMS: 10_000)[h.door])
            let m = try #require(look.litMaterial(baseHex: "#D9D6D0"))
            if let last {
                #expect((m.rgb - last.rgb).length < 0.12, "colour jumped at \(ms) ms")
                #expect(abs(m.roughness - last.roughness) < 0.12)
                #expect(abs(m.metalness - last.metalness) < 0.12)
                #expect(abs(m.clearcoat - last.clearcoat) < 0.12)
                #expect(abs(m.transmission - last.transmission) < 0.12, "glass jumped at \(ms) ms")
                // Ease in out runs twice its mean speed mid-run, so a grain
                // fading out over half the run moves up to 0.13 a frame; a
                // pop would drop it all at once.
                let a = last.surface?.detailStrength ?? 0, b = m.surface?.detailStrength ?? 0
                #expect(abs(a - b) < 0.2, "grain jumped at \(ms) ms")
            }
            last = m
        }
    }

    @Test("A solid panel turning into window glass is a window all the way, so nothing about it switches half way")
    func solidToWindow() throws {
        let plastic = NaturalMaterial.glossyPlastic.material(tintHex: "#4A4D52", fibres: nil).bounded
        let window = NaturalMaterial.tintedGlass.material(tintHex: nil, fibres: nil).bounded
        for (a, b) in [(plastic, window), (window, plastic)] {
            for t in [0.01, 0.3, 0.49, 0.51, 0.7, 0.99] {
                #expect(a.dissolved(into: b, by: t).surface?.window == window.surface?.window, "at \(t)")
            }
        }
        // Glass that bends is see-through on both sides: it changes over half way.
        let clear = NaturalMaterial.clearGlass.material(tintHex: nil, fibres: nil).bounded
        #expect(clear.dissolved(into: window, by: 0.4).surface?.window == nil)
        #expect(clear.dissolved(into: window, by: 0.6).surface?.window != nil)
    }

    @Test("Dissolving metal to plastic never pops either: the metal's measured shine is let go of smoothly")
    func metalToPlastic() throws {
        let steel = NaturalMaterial.polishedSteel.material(tintHex: "#D9D6D0", fibres: nil).bounded
        let plastic = NaturalMaterial.glossyPlastic.material(tintHex: "#D9D6D0", fibres: nil).bounded
        #expect(steel.dissolved(into: plastic, by: 0) == steel)
        #expect(steel.dissolved(into: plastic, by: 1) == plastic)
        var last = steel
        for i in 1...30 {
            let m = steel.dissolved(into: plastic, by: Double(i) / 30)
            #expect((m.rgb - last.rgb).length < 0.12)
            #expect(abs(m.metalness - last.metalness) < 0.12)
            last = m
        }
    }

    @Test("A colour keyed on a part made of a material that takes colour tints it; one with its own colour keeps it")
    func colourTintsTheMaterial() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartColorKeys(h.door, [(0, "#2255AA", nil)])
        h.modeled.settingPartMaterialKeys(h.door, [(0, .glossyPlastic, nil)])
        let plastic = try #require(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.door]?.litMaterial(baseHex: "#FFFFFF"))
        #expect(plastic.colorHex == "#2255AA")
        h.modeled.settingPartMaterialKeys(h.door, [(0, .gold, nil)], replace: true)
        let gold = try #require(h.modeled.partLooks(atMS: 0, cycleMS: 10_000)[h.door]?.litMaterial(baseHex: "#FFFFFF"))
        #expect(gold.colorHex == NaturalMaterial.gold.defaultColorHex)
        // A colour alone is no material: the renderer keeps what the part wears.
        var c = ModelerPartKeysTests.house()
        c.modeled.settingPartColorKeys(c.door, [(0, "#2255AA", nil)])
        #expect(c.modeled.partLooks(atMS: 0, cycleMS: 10_000)[c.door]?.litMaterial(baseHex: "#FFFFFF") == nil)
    }

    @Test("Removing a part's keys takes its look away; the look is shown on the drawn copy only, never saved")
    func removeAndShow() throws {
        var h = ModelerPartKeysTests.house()
        h.modeled.settingPartMaterialKeys(h.door, [(0, .rawWood, nil), (1000, .clearGlass, nil)])
        h.modeled.settingPartColorKeys(h.door, [(0, "#FF0000", nil)])
        var layer = Layer(name: "House", content: .image(ImageRef(pixelSize: CGSize(width: 10, height: 10))),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var content = ModelContent(asset: ModelRef(fileExtension: "scn"))
        content.modeled = h.modeled
        layer.model = content
        let shown = layer.withModelPartsShown(atMotionMS: 500, cycleMS: 10_000)
        let look = try #require(shown.model?.modeled?.shownLooks?[h.door])
        #expect(look.dissolvingTo == .clearGlass && look.colorHex == "#FF0000")
        let saved = try JSONEncoder().encode(shown.model?.modeled)
        let back = try JSONDecoder().decode(ModeledSolid.self, from: saved)
        #expect(back.shownLooks == nil)
        // The palette of materials is kept.
        #expect(back.partLooks(atMS: 1000, cycleMS: 10_000)[h.door]?.material == .clearGlass)
        #expect(h.modeled.removingPartKeys(h.door, .material) == 2)
        #expect(h.modeled.partLooks(atMS: 500, cycleMS: 10_000)[h.door]?.material == nil)
        #expect(h.modeled.removingPartKeys(h.door) == 1)
        #expect(h.modeled.partLooks(atMS: 500, cycleMS: 10_000).isEmpty)
    }

    static func request(_ json: String) -> Result<AgentRequest, AgentToolError> {
        guard let args = try? AgentJSON.parse(Data(json.utf8)) else { return .failure(AgentToolError("bad json")) }
        return AgentTools.request(tool: "key_part", arguments: args)
    }

    @Test("key_part takes a colour as #RRGGBB and a material by name, and refuses anything else")
    func agentReadsColourAndMaterial() throws {
        guard case .success(.keyPart(_, let colour)) = Self.request(#"""
            {"layer": "x", "part": "Door", "property": "color",
             "keys": [{"seconds": 0, "value": "#ff0000"}, {"seconds": 1, "value": "#0000FF"}]}
            """#) else { Issue.record("color refused"); return }
        #expect(colour.keyed == .color && colour.keys.map(\.word) == ["#FF0000", "#0000FF"])
        guard case .success(.keyPart(_, let material)) = Self.request(#"""
            {"layer": "x", "part": "Roof", "property": "material",
             "keys": [{"seconds": 0, "value": "varnished-wood"}, {"seconds": 2, "value": "clear-glass"}]}
            """#) else { Issue.record("material refused"); return }
        #expect(material.keys.map(\.word) == ["varnished-wood", "clear-glass"])
        guard case .failure(let wrong) = Self.request(#"""
            {"layer": "x", "part": "Roof", "property": "material", "keys": [{"seconds": 0, "value": "cheese"}]}
            """#) else { Issue.record("cheese taken"); return }
        #expect(wrong.message.contains("clear-glass"))
        guard case .failure = Self.request(#"""
            {"layer": "x", "part": "Roof", "property": "color", "keys": [{"seconds": 0, "value": 3}]}
            """#) else { Issue.record("a number taken as a colour"); return }
    }

    @Test("key_part tunes a keyed material with finish, only what one of its materials has")
    func agentTunesAKeyedMaterial() throws {
        guard case .success(.keyPart(_, let lamp)) = Self.request(#"""
            {"layer": "x", "part": "Lamp", "property": "material", "finish": {"brightness": 12, "beam": 1},
             "keys": [{"seconds": 0, "value": "glossy-plastic"}, {"seconds": 1, "value": "light"}]}
            """#) else { Issue.record("finish refused"); return }
        #expect(lamp.finish == MaterialTuning(brightness: 12, beam: 1))
        guard case .failure(let lacks) = Self.request(#"""
            {"layer": "x", "part": "Lamp", "property": "material", "finish": {"tint": 1}, "keys": [{"seconds": 1, "value": "light"}]}
            """#) else { Issue.record("a lamp has no tint"); return }
        #expect(lacks.message.contains("tint"))
        guard case .failure = Self.request(#"""
            {"layer": "x", "part": "Lamp", "property": "turn", "finish": {"tint": 1}, "keys": [{"seconds": 1, "value": 3}]}
            """#) else { Issue.record("a turn has no finish"); return }
    }
}
