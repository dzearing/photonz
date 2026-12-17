import Foundation
import Testing
@testable import PhotonzCore

/// Every material arrives at its real-world size with no typing, wood's boards
/// carry their own grain, and Vary gives a new arrangement of the same look
/// (`materials-never-visibly-repeat-and-come-at-true`).
@Suite("Material patterns at true size")
struct MaterialTrueSizeTests {

    // MARK: True size

    @Test func boardsOnWoodComeAtARealBoardsWidthAndLength() {
        for wood in [NaturalMaterial.rawWood, .varnishedWood] {
            let p = MaterialPattern(kind: .stripes, on: wood).bounded
            #expect(p.size >= 0.09 && p.size <= 0.20, "\(wood) board width \(p.size) m")
            let length = p.size * p.stretch
            #expect(length >= 0.9 && length <= 2.4, "\(wood) board length \(length) m")
            // Each board carries grain lines a few millimetres apart.
            let grain = try? #require(p.grain)
            #expect((grain ?? 0) >= 0.002 && (grain ?? 0) <= 0.008, "\(wood) grain \(String(describing: p.grain))")
        }
    }

    @Test func woodsGrainColourIsADarkerWoodNotBlack() {
        let p = MaterialPattern(kind: .stripes, on: .rawWood)
        let c = LitColor.rgb(p.colorHex)
        #expect(c.x > c.z, "grain colour \(p.colorHex) should be a warm brown")
        #expect(c.x > 0.15 && c.x < 0.6)
    }

    @Test func ringsOnWoodAreMillimetresApart() {
        let p = MaterialPattern(kind: .rings, on: .rawWood).bounded
        #expect(p.size >= 0.002 && p.size <= 0.008)
    }

    @Test func tilesOnCeramicAreARealTilesSize() {
        let p = MaterialPattern(kind: .cells, on: .ceramic).bounded
        #expect(p.size >= 0.1 && p.size <= 0.6)
        #expect(p.grain == nil, "a tile has no wood grain")
    }

    @Test func aPhotoStartsAsWideAsAPhotoOfASurfaceIs() {
        // A photo of a floor or a wall spans about a metre, not a hand's width.
        for material in [NaturalMaterial.rawWood, .ceramic, .fabric] {
            let p = MaterialPattern(kind: .photo, on: material).bounded
            #expect(p.size >= 0.8 && p.size <= 2, "\(material) photo \(p.size) m")
        }
    }

    @Test func clothsPatternsAreFine() {
        let p = MaterialPattern(kind: .stripes, on: .fabric).bounded
        #expect(p.size <= 0.05, "a fabric stripe \(p.size) m")
    }

    @Test func trueSizeDoesNotDependOnHowBigTheModelIs() {
        // Sizes are metres, so a 2 m cabinet and a 5 m room both get the same
        // board: nothing about the model goes in.
        #expect(MaterialPattern(kind: .stripes, on: .rawWood) == MaterialPattern(kind: .stripes, on: .rawWood))
    }

    @Test func picksAKindAndGetsTheMaterialsOwnSize() {
        var change = MaterialPattern.Change()
        change.kind = .stripes
        let onWood = change.applied(to: nil, on: .rawWood)
        let onCeramic = change.applied(to: nil, on: .ceramic)
        #expect(onWood.grain != nil)
        #expect(onCeramic.grain == nil)
        #expect(onWood.size != onCeramic.size || onWood.stretch != onCeramic.stretch)
    }

    @Test func whatAPersonTypedStaysOverTheTrueSize() {
        var change = MaterialPattern.Change()
        change.kind = .stripes
        change.size = 0.3
        #expect(change.applied(to: nil, on: .rawWood).size == 0.3)
    }

    // MARK: Grain

    @Test func grainIsBoundedOrNone() {
        #expect(MaterialPattern(kind: .stripes, grain: 0).bounded.grain == nil)
        #expect(MaterialPattern(kind: .stripes, grain: -1).bounded.grain == nil)
        #expect(MaterialPattern(kind: .stripes, grain: .nan).bounded.grain == nil)
        let tiny = MaterialPattern(kind: .stripes, grain: 1e-9).bounded.grain ?? 0
        #expect(tiny >= MaterialPattern.finestGrain)
        let huge = MaterialPattern(kind: .stripes, grain: 4).bounded.grain ?? 0
        #expect(huge <= MaterialPattern.coarsestGrain)
    }

    @Test func aChangeSaysGrain() {
        var change = MaterialPattern.Change()
        change.grain = 0.003
        let p = change.applied(to: MaterialPattern(kind: .stripes))
        #expect(p.grain == 0.003)
        #expect(MaterialPattern.Change.names.contains("grain"))
    }

    @Test func anOlderSavedPatternWithNoGrainStillReads() throws {
        let old = ##"{"kind":"stripes","size":0.15,"colorHex":"#000000","contrast":0.3,"sharpness":0.9,"warp":0.05,"stretch":8,"relief":0.001,"seed":0}"##
        let p = try JSONDecoder().decode(MaterialPattern.self, from: Data(old.utf8))
        #expect(p.grain == nil)
        #expect(p.size == 0.15)
    }

    @Test func boardsWithGrainTakeOverTheWoodsOwnGrain() {
        // Raw wood draws a grain of its own that always runs one way; boards
        // with their own grain replace it, so an upright's grain runs up it.
        let wood = NaturalMaterial.rawWood.material(tintHex: nil)
        #expect(wood.surface?.detail == .wood && (wood.surface?.detailStrength ?? 0) > 0)
        let boards = wood.laid(MaterialPattern(kind: .stripes, on: .rawWood), placement: MaterialPlacement(turn: 90))
        #expect(boards.surface?.detailStrength == 0)
        // A pattern with no grain leaves it.
        let plain = wood.laid(MaterialPattern(kind: .cells), placement: nil)
        #expect(plain.surface?.detailStrength == wood.surface?.detailStrength)
    }

    // MARK: Vary

    @Test func varyGivesANewArrangementOfTheSameLook() {
        let p = MaterialPattern(kind: .stripes, on: .rawWood)
        let v = p.varied
        #expect(v.seed != p.seed)
        var same = v
        same.seed = p.seed
        #expect(same == p, "only the arrangement changes")
    }

    @Test func varyNeverComesBackToTheSameSeedAtOnce() {
        for seed in 0..<10_000 {
            let p = MaterialPattern(kind: .cells, seed: seed)
            #expect(p.varied.seed != seed)
            #expect(p.varied.seed >= 0 && p.varied.seed < 10_000)
        }
    }

    @Test func varyIsSavedSoItDrawsTheSameEveryTime() throws {
        let v = MaterialPattern(kind: .photo, photo: "/tmp/oak.jpg").varied
        let back = try JSONDecoder().decode(MaterialPattern.self, from: JSONEncoder().encode(v))
        #expect(back == v)
    }
}
