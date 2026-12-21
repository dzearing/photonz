import Foundation
import Testing
@testable import PhotonzCore

/// The layered surface model under a real material, and the named materials
/// people and agents pick from (`natural-materials-glass-metal-plastic-wood-velve`).
@Suite("Natural materials")
struct NaturalMaterialTests {

    static func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

    // MARK: Metals from measured n and k

    @Test func goldReflectsItsOwnColourSquareOn() {
        let f0 = LitConductor.gold.reflectance(cosine: 1)
        // Gold's measured colour at normal incidence: about 0.97, 0.80, 0.32.
        #expect(Self.near(f0.x, 0.97, 0.03))
        #expect(Self.near(f0.y, 0.80, 0.03))
        #expect(Self.near(f0.z, 0.32, 0.04))
    }

    @Test func aluminiumIsAnEvenBrightGrey() {
        let f0 = LitConductor.aluminum.reflectance(cosine: 1)
        for c in [f0.x, f0.y, f0.z] { #expect(Self.near(c, 0.92, 0.02)) }
    }

    @Test func copperIsRedderThanItIsBlue() {
        let f0 = LitConductor.copper.reflectance(cosine: 1)
        #expect(Self.near(f0.x, 0.95, 0.03))
        #expect(Self.near(f0.y, 0.63, 0.04))
        #expect(f0.z < 0.6)
    }

    @Test func everyMetalTurnsToAMirrorAtAGraze() {
        for metal in [LitConductor.gold, .silver, .copper, .aluminum, .iron] {
            let square = metal.reflectance(cosine: 1)
            let graze = metal.reflectance(cosine: 0.001)
            #expect(graze.x > 0.97 && graze.y > 0.97 && graze.z > 0.97)
            // Reflectance never falls below what it is square on by much (aluminium dips about 9 per cent near a graze, measured)
            // (a metal's dip near a graze is shallow) and never passes one.
            for c in stride(from: 0.0, through: 1.0, by: 0.05) {
                let r = metal.reflectance(cosine: c)
                for (v, base) in [(r.x, square.x), (r.y, square.y), (r.z, square.z)] {
                    #expect(v <= 1.000_1)
                    #expect(v > base - 0.12)
                }
            }
        }
    }

    // MARK: Dielectrics

    @Test func glassAtIndexOneAndAHalfReflectsFourPercentSquareOn() {
        #expect(Self.near(LitSurface.reflectance(ior: 1.5), 0.04, 1e-9))
        #expect(LitSurface.reflectance(ior: 1.33) < 0.03)
        #expect(LitSurface.reflectance(ior: 2.4) > 0.16)
    }

    @Test func colouredGlassTakesItsColourOverItsDistance() {
        var surface = LitSurface()
        surface.absorptionDistance = 0.05
        let colour = Vec3(0.2, 0.6, 0.9)
        let atDistance = surface.transmittance(color: colour, through: 0.05)
        #expect(Self.near(atDistance.x, 0.2, 1e-9) && Self.near(atDistance.z, 0.9, 1e-9))
        // Twice as far, the colour twice over: deeper.
        let deeper = surface.transmittance(color: colour, through: 0.1)
        #expect(Self.near(deeper.x, 0.04, 1e-9))
        // A thin edge is nearly clear.
        let thin = surface.transmittance(color: colour, through: 0.001)
        #expect(thin.x > 0.95)
        // With no distance, glass is tinted where light enters, as before.
        #expect(LitSurface().transmittance(color: colour, through: 3) == colour)
    }

    // MARK: Bounds

    @Test func boundedKeepsEveryLayerInRange() {
        var s = LitSurface()
        s.anisotropy = 4
        s.ior = 0.2
        s.sheen = -1
        s.subsurface = 9
        s.detailStrength = 3
        s.detailScale = -1
        s.coatRoughness = 0
        s.absorptionDistance = -2
        let b = s.bounded
        #expect(b.anisotropy == 1)
        #expect(b.ior == 1)
        #expect(b.sheen == 0)
        #expect(b.subsurface == 1)
        #expect(b.detailStrength == 1)
        #expect(b.detailScale > 0)
        #expect(b.coatRoughness >= LitMaterial.smoothest)
        #expect(b.absorptionDistance == 0)
        var m = LitMaterial(colorHex: "#FFFFFF")
        m.surface = s
        #expect(m.bounded.surface == b)
    }

    // MARK: The named materials

    @Test func everyMaterialHasItsOwnNameAndFamily() {
        let titles = NaturalMaterial.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
        for family in NaturalMaterial.Family.allCases {
            #expect(!NaturalMaterial.allCases.filter { $0.family == family }.isEmpty)
        }
        // The task's list, each by name.
        for name in ["Clear Glass", "Frosted Glass", "Polished Steel", "Brushed Aluminum", "Anodized Aluminum",
                     "Gold", "Copper", "Glossy Plastic", "Soft-Touch Plastic", "Varnished Wood", "Raw Wood",
                     "Velvet", "Fabric", "Ceramic", "Rubber", "Paper"] {
            #expect(titles.contains(name), "missing \(name)")
        }
    }

    @Test func eachMaterialIsBuiltFromTheLayersItNeeds() throws {
        func layers(_ m: NaturalMaterial) throws -> (LitMaterial, LitSurface) {
            let made = m.material(tintHex: nil)
            return (made, try #require(made.surface))
        }
        for glass in [NaturalMaterial.clearGlass, .frostedGlass] {
            let (m, s) = try layers(glass)
            #expect(m.transmission == 1)
            #expect(Self.near(s.ior, 1.5, 0.05))
            #expect(s.absorptionDistance > 0)
        }
        #expect(try layers(.frostedGlass).0.roughness > 0.2)
        #expect(try layers(.clearGlass).0.roughness < 0.06)
        for metal in [NaturalMaterial.polishedSteel, .brushedAluminum, .gold, .copper] {
            let (m, s) = try layers(metal)
            #expect(m.metalness == 1)
            #expect(s.conductor != nil, "\(metal) should take its colour from measured n and k")
        }
        let (_, brushed) = try layers(.brushedAluminum)
        #expect(brushed.anisotropy >= 0.5)
        #expect(brushed.detail == .brushed)
        for wood in [NaturalMaterial.varnishedWood, .rawWood] {
            #expect(try layers(wood).1.detail == .wood)
        }
        #expect(try layers(.varnishedWood).0.clearcoat > 0.5)
        #expect(try layers(.rawWood).0.clearcoat == 0)
        #expect(try layers(.velvet).1.sheen > 0.5)
        let (_, fabric) = try layers(.fabric)
        #expect(fabric.detail == .weave)
        #expect(fabric.sheen > 0)
        for soft in [NaturalMaterial.glossyPlastic, .softTouchPlastic, .ceramic, .rubber, .paper] {
            #expect(try layers(soft).1.subsurface > 0, "\(soft) needs light under its surface")
        }
        #expect(try layers(.ceramic).0.clearcoat > 0.5)
        #expect(try layers(.paper).1.detail == .grain)
    }

    @Test func detailIsSizedInRealUnits() {
        // Water's waves are its detail too, but a wave is metres long, set
        // by the wind (`LitSurface.waveLength`), not a fine thing in a skin.
        for material in NaturalMaterial.allCases {
            guard let s = material.material(tintHex: nil).surface, s.detail != .none, s.detail != .waves else { continue }
            // Between a twentieth of a millimetre and a centimetre: a ring,
            // a streak, a thread or a fibre, never a size picked per object.
            #expect(s.detailScale >= 0.000_05 && s.detailScale <= 0.01, "\(material): \(s.detailScale) m")
            #expect(s.detailStrength > 0)
        }
    }

    @Test func aColourableMaterialWearsTheLayersColourAndAMetalKeepsItsOwn() {
        let red = NaturalMaterial.glossyPlastic.material(tintHex: "#CC2211")
        #expect(red.colorHex == "#CC2211")
        #expect(NaturalMaterial.glossyPlastic.takesColor)
        #expect(!NaturalMaterial.gold.takesColor)
        let gold = NaturalMaterial.gold.material(tintHex: "#0000FF")
        #expect(gold.colorHex != "#0000FF")
        #expect(!NaturalMaterial.rawWood.takesColor)
        #expect(NaturalMaterial.rawWood.material(tintHex: "#000000").colorHex == NaturalMaterial.rawWood.defaultColorHex)
    }

    @Test func aMaterialIsFoundByTheWayPeopleSayIt() {
        #expect(NaturalMaterial(named: "Brushed Aluminum") == .brushedAluminum)
        #expect(NaturalMaterial(named: "brushed aluminium") == .brushedAluminum)
        #expect(NaturalMaterial(named: "brushed_aluminum") == .brushedAluminum)
        #expect(NaturalMaterial(named: "anodised-aluminium") == .anodizedAluminum)
        #expect(NaturalMaterial(named: "GOLD") == .gold)
        #expect(NaturalMaterial(named: "soft touch plastic") == .softTouchPlastic)
        #expect(NaturalMaterial(named: "glass") == .clearGlass)
        #expect(NaturalMaterial(named: "wood") == .varnishedWood)
        #expect(NaturalMaterial(named: "plastic") == .glossyPlastic)
        #expect(NaturalMaterial(named: "metal") == .polishedSteel)
        #expect(NaturalMaterial(named: "chrome") == .chrome)
        #expect(NaturalMaterial(named: "cloth") == .fabric)
        #expect(NaturalMaterial(named: "unobtainium") == nil)
        for m in NaturalMaterial.allCases {
            #expect(NaturalMaterial(named: m.rawValue) == m)
            #expect(NaturalMaterial(named: m.title) == m)
        }
    }

    // MARK: Saved and read back

    @Test func aMaterialWithLayersRoundTrips() throws {
        let m = NaturalMaterial.brushedAluminum.material(tintHex: nil)
        let back = try JSONDecoder().decode(LitMaterial.self, from: JSONEncoder().encode(m))
        #expect(back == m)
    }

    @Test func aMaterialSavedBeforeLayersReadsAsPlain() throws {
        let old = ##"{"colorHex":"#BBBBBB","roughness":0.5,"metalness":0,"clearcoat":0,"transmission":0}"##
        let m = try JSONDecoder().decode(LitMaterial.self, from: Data(old.utf8))
        #expect(m.surface == nil)
    }

    @Test func aSolidRemembersItsMaterialAndOlderSolidsHaveNone() throws {
        var e = Extrusion(depth: 20, bevel: 2, finish: .satin)
        e.wear(.gold)
        #expect(e.material == .gold)
        #expect(e.finish == NaturalMaterial.gold.paintedFinish)
        let back = try JSONDecoder().decode(Extrusion.self, from: JSONEncoder().encode(e))
        #expect(back == e)
        let plain = Extrusion(depth: 20, bevel: 2, finish: .satin)
        let text = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!text.contains("material"))
        #expect(try JSONDecoder().decode(Extrusion.self, from: Data(text.utf8)).material == nil)
        e.wear(nil)
        #expect(e.material == nil)
    }

    @Test func everyMaterialIsALittleWornAndPolishShowsItMost() throws {
        // No real thing is flawless: smudges in its polish, fine scratches,
        // a speck of dust. A mirror shows them most, cloth least.
        // Water is the one exception: nothing stays on it.
        for material in NaturalMaterial.allCases where material != .water {
            let wear = try #require(material.material(tintHex: nil).surface?.wear, "\(material) is worn")
            #expect(wear > 0 && wear <= 1)
        }
        func wear(_ m: NaturalMaterial) -> Double { m.material(tintHex: nil).surface?.wear ?? 0 }
        #expect(wear(.polishedSteel) > wear(.velvet))
        #expect(wear(.clearGlass) > wear(.fabric))
        var s = LitSurface()
        #expect(s.wear == nil, "a plain surface carries none")
        s.wear = 7
        #expect(s.bounded.wear == 1)
        s.wear = -1
        #expect(s.bounded.wear == 0)
        // An older surface, saved without it, reads back unworn.
        let text = String(decoding: try JSONEncoder().encode(LitSurface()), as: UTF8.self)
        #expect(!text.contains("wear"))
    }

    /// Black rubber, soft-touch paint and cloth are black under a studio's
    /// lights: their skin mirrors next to nothing and nothing pale is under
    /// it. A light one is drawn exactly as measured.
    @Test(arguments: [NaturalMaterial.rubber, .softTouchPlastic, .fabric, .velvet])
    func aMatteSkinThinsOutAsItsColourDarkens(_ material: NaturalMaterial) throws {
        func skin(_ hex: String) throws -> LitSurface { try #require(material.material(tintHex: hex).surface) }
        let black = try skin("#000000"), dark = try skin("#262729"), mid = try skin("#6B6B6B"), white = try skin("#FFFFFF")
        #expect(black.subsurfaceHex == "#000000")
        #expect(black.sheenHex == "#000000")
        #expect(LitSurface.reflectance(ior: black.ior) < 0.005)
        #expect(LitSurface.reflectance(ior: white.ior) > 0.035)
        #expect(mid.ior == white.ior)
        #expect(black.ior < dark.ior && dark.ior < mid.ior)
        #expect(mid.subsurfaceHex == LitColor.hex(LitColor.rgb("#6B6B6B").mixed(with: Vec3(1, 1, 1), by: 0.45)))
    }

    /// Seen from too far off to read as smudges, wear is a polish a little
    /// duller all over, and a mirror stays a mirror.
    @Test func wearFromAfarDullsThePolishALittle() {
        let plain = LitMaterial(colorHex: "#FFFFFF", roughness: 0.3)
        #expect(plain.dulledByWear == plain)
        var worn = NaturalMaterial.brushedAluminum.material(tintHex: nil).bounded
        let by = (worn.surface?.wear ?? 0) * LitSurface.smudgeShare * LitSurface.smudgeDulls
        #expect(by > 0.02)
        #expect(abs(worn.dulledByWear.roughness - worn.roughness - by) < 1e-9)
        worn.surface?.wear = 0
        #expect(worn.dulledByWear == worn)
        var layers = LitSurface()
        layers.wear = 1
        let mirror = LitMaterial(colorHex: "#FFFFFF", roughness: 0.18, surface: layers)
        #expect(mirror.dulledByWear.roughness == 0.19)
        let glass = LitMaterial(colorHex: "#FFFFFF", roughness: 0.03, transmission: 1, surface: layers)
        #expect(abs(glass.dulledByWear.roughness - 0.084) < 1e-9)
    }
}
