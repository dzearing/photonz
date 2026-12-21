import Foundation
import Testing
@testable import PhotonzCore

/// Task `architectural-surfaces-textured-painted-walls-ma`: the surfaces a
/// building is made of, as a pattern says them.
@Suite("Built surfaces")
struct BuiltSurfaceTests {

    private func change(_ json: String) -> Result<MaterialPattern.Change, AgentToolError> {
        guard let j = try? JSONDecoder().decode(AgentJSON.self, from: Data(json.utf8)) else { return .failure(AgentToolError("bad test json")) }
        return AgentTools.patternChange(j)
    }
    private func made(_ json: String, over: MaterialPattern? = nil) throws -> MaterialPattern {
        try change(json).get().applied(to: over)
    }

    @Test func everySurfaceIsReachedByItsOwnName() throws {
        for s in BuiltSurface.allCases {
            let p = try made(#"{"surface": "\#(s.rawValue)"}"#)
            #expect(p.built?.surface == s)
            #expect(p.kind == s.kind)
            #expect(p.size == s.size, "at its real size")
            #expect(p.relief == s.relief)
            #expect(s.title.count <= 18, "a menu title")
            #expect(s.colours.allSatisfy(LitColor.isHex))
        }
    }

    @Test func looseNamesAreUnderstood() {
        #expect(BuiltSurface(named: "Subway") == .subway)
        #expect(BuiltSurface(named: "gray granite") == .graniteGrey)
        #expect(BuiltSurface(named: "berber") == .loopPile)
        #expect(BuiltSurface(named: "Orange Peel") == .orangePeel)
        #expect(BuiltSurface(named: "nonsense") == nil)
        #expect(BuiltLayout(named: "Flemish Bond") == .flemish)
        #expect(BuiltFinish(named: "semi gloss") == .semiGloss)
    }

    @Test func stoneFillsSpaceAndTheRestLieOnFaces() {
        #expect(BuiltSurface.calacatta.fillsSpace)
        #expect(!MaterialPattern.Kind.stone.liesOnFaces)
        #expect(!BuiltSurface.subway.fillsSpace)
        #expect(MaterialPattern.Kind.built.liesOnFaces)
    }

    @Test func tileTakesGroutFinishLayoutAndColour() throws {
        let p = try made(##"{"surface": "subway-tile", "layout": "herringbone", "finish": "matte", "tint": "#224433", "grout": "#111111", "joint": 0.004}"##)
        #expect(p.built == BuiltLook(.subway, finish: .matte, layout: .herringbone, tintHex: "#224433", groutHex: "#111111", grout: 0.004))
        // One thing changed keeps the rest.
        let next = try made(#"{"layout": "stack"}"#, over: p)
        #expect(next.built?.layout == .stack)
        #expect(next.built?.tintHex == "#224433")
        #expect(next.built?.groutHex == "#111111")
    }

    @Test func anotherTileKeepsTheColoursButABrickStartsOver() throws {
        let tile = try made(##"{"surface": "square-tile", "tint": "#224433", "grout": "#111111"}"##)
        let hex = try made(#"{"surface": "hexagon-tile"}"#, over: tile)
        #expect(hex.built?.tintHex == "#224433")
        #expect(hex.size == BuiltSurface.hexagon.size)
        let brick = try made(#"{"surface": "brick"}"#, over: tile)
        #expect(brick.built == BuiltLook(.brick))
    }

    @Test func whatASurfaceDoesNotTakeIsRefusedInWords() {
        for (json, word) in [(#"{"surface": "carrara", "finish": "eggshell"}"#, "polished, honed"),
                             (#"{"surface": "subway-tile", "layout": "flemish"}"#, "running, stack"),
                             (#"{"surface": "wallpaper"}"#, "orange-peel"),
                             (#"{"surface": "shag", "layout": "stack"}"#, "no layout"),
                             (#"{"species": "oak", "finish": "honed"}"#, "oiled"),
                             (#"{"surface": "square-tile", "cutFrom": "shag"}"#, "carrara"),
                             (#"{"surface": "square-tile", "grout": 0.003}"#, "joint")] {
            guard case .failure(let e) = change(json) else { Issue.record("\(json) was taken"); continue }
            #expect(e.message.contains(word), "\(e.message)")
        }
    }

    @Test func stoneKeepsItsOwnColour() throws {
        let p = try made(##"{"surface": "black-marble", "tint": "#FF0000"}"##)
        #expect(p.built?.tintHex == nil)
    }

    @Test func aColouredBrickKeepsItsShadesInStep() {
        let pale = BuiltLook(.brick, tintHex: "#D9C9A8").bounded.colours
        #expect(pale[0] == "#D9C9A8")
        #expect(pale[1] != BuiltSurface.brick.colours[1])
        #expect(BuiltLook(.brick, finish: .painted).colours[0] == "#E8E4DB")
    }

    @Test func woodAndBuiltTakeEachOthersPlaceCleanly() throws {
        let tile = try made(#"{"surface": "subway-tile"}"#)
        let oak = try made(#"{"species": "oak"}"#, over: tile)
        #expect(oak.built == nil && oak.wood != nil && oak.kind == .stripes)
        let back = try made(#"{"surface": "terrazzo"}"#, over: oak)
        #expect(back.wood == nil && back.built?.surface == .terrazzo)
        let noise = try made(#"{"kind": "noise"}"#, over: tile)
        #expect(noise.kind == .noise && noise.built == nil)
    }

    @Test func aBuiltKindIsAlwaysWhatItsSurfaceIs() {
        var p = MaterialPattern(BuiltLook(.carrara))
        p.kind = .built
        #expect(p.bounded.kind == .stone)
        p.built = nil
        #expect(p.bounded.built != nil)
    }

    @Test func aSavedSurfaceOpensTheSame() throws {
        let p = MaterialPattern(BuiltLook(.brick, finish: .weathered, layout: .flemish, groutHex: "#A0A0A0", grout: 0.012), seed: 4)
        let back = try JSONDecoder().decode(MaterialPattern.self, from: JSONEncoder().encode(p))
        #expect(back == p)
    }

    @Test func itDressesTheMaterialUnderIt() {
        func worn(_ look: BuiltLook, on m: NaturalMaterial) -> LitMaterial {
            m.material(tintHex: nil).laid(MaterialPattern(look), placement: nil)
        }
        let polished = worn(BuiltLook(.calacatta), on: .rawWood), honed = worn(BuiltLook(.calacatta, finish: .honed), on: .rawWood)
        #expect(polished.roughness < 0.1 && honed.roughness > 0.35)
        #expect(polished.metalness == 0)
        let flat = worn(BuiltLook(.knockdown), on: .paper), gloss = worn(BuiltLook(.knockdown, finish: .semiGloss), on: .paper)
        #expect(flat.roughness > gloss.roughness + 0.4)
        // Patina grows on the metal it is on.
        #expect(worn(BuiltLook(.patina), on: .bronze).metalness > 0.9)
    }

    @Test func aSurfaceNeedsNoMaterialFirst() throws {
        var model = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        var call = AgentModelerCall()
        call.pattern = try change(#"{"surface": "carrara"}"#).get()
        #expect(model.patternRefusal(for: call) == nil)
        model.dress(call)
        #expect(model.material(for: Optional<String>.none) == NaturalMaterial.ceramic)
        #expect(model.worn?.first?.pattern?.built?.surface == .carrara)
    }

    @Test func aFinishPickedOverASurfaceShows() throws {
        // Brick is brick whatever it was laid on, so a finish picked after it
        // takes it off; one said with a pattern, or the same again, does not.
        let brick = MaterialPattern(BuiltLook(.brick)), patina = MaterialPattern(BuiltLook(.patina))
        #expect(brick.hidesFinish && !patina.hidesFinish && !MaterialPattern(kind: .rings).hidesFinish)
        var model = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        model.wear(.paper, on: nil)
        model.setPattern(brick, on: nil)
        var same = model
        same.wear(.paper, on: nil, showing: true)
        #expect(same.pattern(for: nil) == brick)
        var other = model
        other.wear(.chrome, on: nil, showing: true)
        #expect(other.pattern(for: nil) == nil && other.material(for: Optional<String>.none) == NaturalMaterial.chrome)
        var kept = model
        kept.wear(.chrome, on: nil)
        #expect(kept.pattern(for: nil) == brick)
        var aged = model
        aged.setPattern(patina, on: nil)
        aged.wear(.copper, on: nil, showing: true)
        #expect(aged.pattern(for: nil) == patina)
    }

    @Test func powderCoatIsBlackUntilAColourIsSaid() throws {
        // An untouched solid is off-white; its rail came out white too.
        let black = NaturalMaterial.powderCoat.defaultColorHex
        func dressed(_ json: String, from start: ModelContent = ModelContent(asset: ModelRef(fileExtension: "usdz"))) throws -> ModelContent {
            var made = start
            made.dress(try AgentModelerTests.call(json))
            return made
        }
        let steps = #""steps":[{"draw":"circle","center":[0,0,0],"radius":0.02}]"#
        let bare = try dressed(#"{\#(steps),"material":"powder-coat"}"#)
        #expect(bare.finish(for: nil)?.colorHex == black)
        // Said with the material, or later: the colour said is the one seen.
        #expect(try dressed(##"{\##(steps),"material":"powder-coat","color":"#1F4FA0"}"##).finish(for: nil)?.colorHex == "#1F4FA0")
        #expect(try dressed(##"{"layer":"L",\##(steps),"color":"#1F4FA0"}"##, from: bare).finish(for: nil)?.colorHex == "#1F4FA0")
        // Plastic goes on taking the solid's own colour.
        #expect(try dressed(##"{\##(steps),"material":"glossy-plastic","color":"#1F4FA0"}"##).finish(for: nil) == nil)
        // The next finish does not stay black for it.
        var next = bare
        next.wear(.ceramic, on: nil)
        #expect(next.finish(for: nil) == nil)
    }

    @Test func aSolidMadeFromNumbersComesInItsMaterialsOwnColour() throws {
        let rail = try #require(try AgentSolidGlowTests.call(#"{"kind":"cylinder","material":"powder-coat"}"#))
        #expect(rail.solid(over: nil)?.colorHex == NaturalMaterial.powderCoat.defaultColorHex)
        let blue = try #require(try AgentSolidGlowTests.call(##"{"kind":"cylinder","material":"powder-coat","color":"#1F4FA0"}"##))
        #expect(blue.solid(over: nil)?.colorHex == "#1F4FA0")
        // One already there keeps the colour it was given.
        #expect(rail.solid(over: SolidPrimitive(kind: .cylinder, colorHex: "#AA2200"))?.colorHex == "#AA2200")
    }

    @Test func itReadsBackByTheNamesItIsSaidBy() throws {
        let read = AgentDocumentRead.PatternRead(try made(#"{"surface": "brick", "layout": "flemish"}"#))
        #expect(read.kind == nil && read.surface == "brick" && read.layout == "flemish")
        #expect(read.finish == "natural" && read.joint == 0.01 && read.grout == "#BDB3A2")
        let text = String(decoding: try JSONEncoder().encode(read), as: UTF8.self)
        #expect(!text.contains("contrast"), "only what it uses")
    }
}
