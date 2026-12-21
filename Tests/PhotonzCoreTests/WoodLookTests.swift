import Foundation
@testable import PhotonzCore
import Testing

/// Wood that reads as a particular wood: a species with its own colours, ring
/// spacing, rays, pores and knots, cut one of four ways, with a figure
/// (`realistic-wood-species-grain-cuts-and-finishes-p`).
@Suite("Wood species and cuts")
struct WoodLookTests {

    @Test func everySpeciesTheUserNamedIsThere() {
        let names = Set(WoodSpecies.allCases.map(\.rawValue))
        for said in ["red-oak", "white-oak", "walnut", "maple", "cherry", "ash", "pine", "douglas-fir", "teak",
                     "mahogany", "birch", "hickory", "bamboo", "reclaimed", "weathered-grey"] {
            #expect(names.contains(said), "\(said) missing")
        }
    }

    @Test func speciesAreSaidLoosely() {
        #expect(WoodSpecies(named: "Red Oak") == .redOak)
        #expect(WoodSpecies(named: "oak") == .whiteOak)
        #expect(WoodSpecies(named: "Douglas Fir") == .douglasFir)
        #expect(WoodSpecies(named: "fir") == .douglasFir)
        #expect(WoodSpecies(named: "weathered gray") == .weatheredGrey)
        #expect(WoodSpecies(named: "barnwood") == .reclaimed)
        #expect(WoodSpecies(named: "tartan") == nil)
        #expect(WoodCut(named: "quarter sawn") == .quarter)
        #expect(WoodCut(named: "flat") == .plain)
        #expect(WoodCut(named: "end grain") == .end)
        #expect(WoodFigure(named: "tiger") == .curly)
        #expect(WoodFigure(named: "burl") == .burl)
    }

    @Test func eachSpeciesHasItsOwnColourAndTheGrainIsDarkerThanTheWood() {
        var seen = Set<String>()
        for s in WoodSpecies.allCases {
            let light = LitColor.rgb(s.numbers.lightHex), dark = LitColor.rgb(s.numbers.darkHex)
            let lum = { (c: Vec3) in 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
            #expect(lum(dark) < lum(light), "\(s) grain should be darker than its wood")
            #expect(!seen.contains(s.numbers.lightHex), "\(s) shares its colour")
            seen.insert(s.numbers.lightHex)
        }
        // Walnut is dark, maple pale, weathered grey grey.
        let lum = { (h: String) in LitColor.rgb(h).dot(Vec3(0.2126, 0.7152, 0.0722)) }
        #expect(lum(WoodSpecies.walnut.numbers.lightHex) < lum(WoodSpecies.maple.numbers.lightHex) * 0.5)
        let grey = LitColor.rgb(WoodSpecies.weatheredGrey.numbers.lightHex)
        #expect(abs(grey.x - grey.z) < 0.08, "weathered grey is grey, not brown")
    }

    @Test func speciesDifferWhereRealWoodsDo() {
        // Oak shows rays (white oak most), ring-porous woods show pores, soft
        // woods a hard dark late wood and many knots, maple almost nothing.
        let n = { (s: WoodSpecies) in s.numbers }
        #expect(n(.whiteOak).rays > n(.redOak).rays)
        #expect(n(.redOak).rays > n(.maple).rays * 2)
        #expect(n(.ash).pores > n(.maple).pores * 5 && n(.redOak).pores > n(.ash).pores && n(.maple).pores < 0.2)
        #expect(n(.douglasFir).late > n(.maple).late * 2 && n(.pine).late > n(.maple).late * 1.5)
        #expect(n(.pine).knots > n(.maple).knots * 5)
        #expect(n(.hickory).spread > n(.maple).spread * 2, "hickory's boards differ most")
        #expect(n(.bamboo).nodes && !n(.oakLike).nodes)
        for s in WoodSpecies.allCases {
            #expect(s.numbers.grain >= MaterialPattern.finestGrain && s.numbers.grain <= MaterialPattern.coarsestGrain)
        }
    }

    @Test func aSpeciesTurnsAnyPatternIntoBoardsOfThatWood() {
        var change = MaterialPattern.Change()
        change.species = .walnut
        let p = change.applied(to: nil, on: .varnishedWood)
        #expect(p.kind == .stripes)
        #expect(p.wood?.species == .walnut)
        #expect(p.wood?.cut == .plain)
        #expect(p.grain == WoodSpecies.walnut.numbers.grain)
        #expect(p.colorHex == WoodSpecies.walnut.numbers.darkHex)
        #expect(p.contrast == 1)
        // A board's width and length stay a board's.
        #expect(p.size >= 0.09 && p.size <= 0.2)
    }

    @Test func aSpeciesKeepsRingsAsRingsAtItsOwnSpacing() {
        var change = MaterialPattern.Change()
        change.kind = .rings
        change.species = .douglasFir
        let p = change.applied(to: nil, on: .rawWood)
        #expect(p.kind == .rings)
        #expect(p.size == WoodSpecies.douglasFir.numbers.grain)
    }

    @Test func aCutWithNoSpeciesTakesTheMaterialsOwnWood() {
        var change = MaterialPattern.Change()
        change.cut = .quarter
        let p = change.applied(to: MaterialPattern(kind: .stripes, on: .rawWood), on: .rawWood)
        #expect(p.wood?.cut == .quarter)
        #expect(p.wood?.species != nil)
    }

    @Test func changingTheSpeciesKeepsTheCutFigureAndKnots() {
        var a = MaterialPattern.Change()
        a.species = .whiteOak
        a.cut = .quarter
        a.figure = .curly
        a.knots = 0.8
        let oak = a.applied(to: nil, on: .rawWood)
        var b = MaterialPattern.Change()
        b.species = .cherry
        let cherry = b.applied(to: oak, on: .rawWood)
        #expect(cherry.wood == WoodLook(species: .cherry, cut: .quarter, figure: .curly, knots: 0.8))
        #expect(cherry.colorHex == WoodSpecies.cherry.numbers.darkHex)
    }

    @Test func aColourSaidAfterTheSpeciesWins() {
        var change = MaterialPattern.Change()
        change.species = .maple
        change.colorHex = "#202020"
        #expect(change.applied(to: nil, on: .rawWood).colorHex == "#202020")
    }

    @Test func knotsAreBoundedAndNilIsTheSpeciesOwn() {
        let w = WoodLook(species: .pine, knots: 7).bounded
        #expect(w.knots == 1)
        #expect(WoodLook(species: .pine).knotAmount == WoodSpecies.pine.numbers.knots)
        #expect(WoodLook(species: .pine, knots: 0).knotAmount == 0)
    }

    @Test func woodComesOffAPatternThatIsNotBoardsOrRings() {
        var p = MaterialPattern(kind: .cells)
        p.wood = WoodLook(species: .ash)
        #expect(p.bounded.wood == nil)
    }

    @Test func aPatternWithWoodSurvivesSavingAndAnOldOneReadsWithout() throws {
        var change = MaterialPattern.Change()
        change.species = .redOak
        change.cut = .rift
        change.figure = .burl
        let p = change.applied(to: nil, on: .rawWood)
        let back = try JSONDecoder().decode(MaterialPattern.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        let old = ##"{"kind":"stripes","size":0.14,"colorHex":"#6A4626","contrast":0.5,"sharpness":0.9,"warp":0.5,"stretch":11.8,"relief":0.0006,"seed":0,"grain":0.004}"##
        let read = try JSONDecoder().decode(MaterialPattern.self, from: Data(old.utf8))
        #expect(read.wood == nil)
    }

    @Test func endGrainBlocksAreNearlySquare() {
        var change = MaterialPattern.Change()
        change.species = .whiteOak
        change.cut = .end
        let p = change.applied(to: MaterialPattern(kind: .stripes, on: .rawWood), on: .rawWood)
        #expect(p.stretch <= 2, "an end-grain block is about as long as it is wide, not \(p.stretch)")
    }
}

extension WoodSpecies {
    /// Any species that is not bamboo, for the nodes check.
    static var oakLike: WoodSpecies { .whiteOak }
}

/// set_model says the wood in words, and read_document hands it back.
@Suite("Agent wood")
struct AgentWoodTests {

    @Test func setModelReadsSpeciesCutFigureAndKnots() throws {
        let c = try AgentPatternTests.call(#"""
        {"layer":"L","pattern":{"species":"White Oak","cut":"quarter sawn","figure":"curly","knots":0.3}}
        """#)
        #expect(c.pattern?.species == .whiteOak)
        #expect(c.pattern?.cut == .quarter)
        #expect(c.pattern?.figure == .curly)
        #expect(c.pattern?.knots == 0.3)
    }

    @Test func aWoodNobodyGrowsIsRefusedWithTheList() throws {
        let refused = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"species":"unobtainium"}}"#)
        #expect(refused?.contains("white-oak") == true, "refused with: \(refused ?? "nothing")")
        let cut = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":{"cut":"diagonal"}}"#)
        #expect(cut?.contains("quarter") == true, "refused with: \(cut ?? "nothing")")
    }

    @Test func readDocumentSaysWhichWood() throws {
        var (doc, model) = AgentPatternTests.doc()
        _ = doc.agentSetModel(AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil,
                                                   touchesScreen: false, material: .some(.rawWood)))
        var c = AgentModelScreenCall(layer: model.id.uuidString, surface: nil, show: nil, touchesScreen: false)
        var change = MaterialPattern.Change()
        change.species = .walnut
        change.cut = .rift
        c.pattern = change
        try doc.agentSetModel(c).get()
        let layer = try #require(doc.layer(id: model.id))
        let read = try #require(AgentDocumentRead.model(of: layer))
        let p = try #require(read.materials?.first?.pattern)
        #expect(p.kind == "stripes")
        #expect(p.species == "walnut")
        #expect(p.cut == "rift")
        #expect(p.figure == "none")
        #expect(p.knots == WoodSpecies.walnut.numbers.knots)
    }
}
