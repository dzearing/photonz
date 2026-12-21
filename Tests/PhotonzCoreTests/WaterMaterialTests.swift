import Foundation
import Testing
@testable import PhotonzCore

/// Water as a material a solid wears: clear or tinted, still or rippled by
/// the wind, bending what is seen through it as water does (task
/// `foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Water, the material")
struct WaterMaterialTests {

    @Test func waterIsFoundByTheWordsPeopleUse() {
        for said in ["water", "Water", "pool", "pool water", "pond", "lake", "sea", "ocean", "river"] {
            #expect(NaturalMaterial(named: said) == .water, "\(said)")
        }
        #expect(NaturalMaterial.water.title == "Water")
        #expect(NaturalMaterial.water.family == .water)
        #expect(NaturalMaterial.Family.water.title == "Water")
    }

    @Test func waterBendsLightAsWaterDoesNotAsGlass() throws {
        let m = NaturalMaterial.water.material(tintHex: nil)
        let s = try #require(m.surface)
        #expect(m.transmission == 1)
        #expect(abs(s.ior - 1.333) < 0.001)
        // Clear water takes its colour over metres, not over a pane's width.
        #expect(s.absorptionDistance >= 1)
        // Square on it mirrors about two percent, at a graze nearly all.
        #expect(abs(LitSurface.reflectance(ior: s.ior) - 0.02) < 0.002)
    }

    @Test func windRipplesItAndStillWaterIsAMirror() throws {
        let standard = try #require(NaturalMaterial.water.material(tintHex: nil).surface)
        #expect(standard.detail == .waves)
        #expect(abs(standard.detailStrength - MaterialTuning.standardWind) < 1e-9)

        let still = try #require(NaturalMaterial.water.material(tintHex: nil, finish: MaterialTuning(wind: 0)).surface)
        #expect(still.detailStrength == 0)

        let gale = try #require(NaturalMaterial.water.material(tintHex: nil, finish: MaterialTuning(wind: 1)).surface)
        #expect(gale.detailStrength == 1)
        // More wind makes longer waves, as it does on a lake: a breeze
        // ripples it in centimetres, a strong wind raises waves a metre long.
        #expect(gale.detailScale > standard.detailScale)
        #expect(LitSurface.waveLength(wind: 0.1) < 0.1)
        #expect(LitSurface.waveLength(wind: 1) >= 0.8)
        #expect(MaterialTuning(wind: 4).bounded.wind == 1)
        #expect(MaterialTuning(wind: -1).bounded.wind == 0)
    }

    @Test func aPersonTunesItsColourAndWind() {
        #expect(NaturalMaterial.water.tunes == [.color, .wind])
        #expect(NaturalMaterial.water.comesInItsOwnColor)
        // Only water takes wind.
        #expect(!NaturalMaterial.clearGlass.tunes.contains(.wind))
        let tinted = NaturalMaterial.water.material(tintHex: "#FF0000", finish: MaterialTuning(colorHex: "#2E6B5E"))
        #expect(tinted.colorHex.uppercased() == "#2E6B5E")
        var look = MaterialTuning()
        look[.wind] = 0.6
        #expect(look.wind == 0.6 && look[.wind] == 0.6)
        #expect(look.says == [.wind])
        #expect(MaterialTuning(wind: 0.2).changed(by: MaterialTuning(colorHex: "#112233")).wind == 0.2)
        #expect(MaterialTuning(colorHex: "#112233", wind: 0.2).keeping([.color]).wind == nil)
    }

    @Test func waterIsDrawnAsGlassWithoutRealLightAndShowsNoWear() {
        #expect(NaturalMaterial.water.paintedFinish == .glass)
        #expect(NaturalMaterial.water.wear == 0)
    }

    @Test func aWindSavedOnAModelComesBack() throws {
        let look = MaterialTuning(colorHex: "#2E6B5E", wind: 0.7)
        let data = try JSONEncoder().encode(look)
        #expect(try JSONDecoder().decode(MaterialTuning.self, from: data) == look)
        // An older file with no wind reads as the standard breeze.
        let old = try JSONDecoder().decode(MaterialTuning.self, from: Data(##"{"colorHex":"#2E6B5E"}"##.utf8))
        #expect(old.wind == nil)
    }
}
