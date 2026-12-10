import Foundation
import Testing
@testable import PhotonzCore

/// Fur, plush and felt: a surface covered in fibres that stand up off it,
/// sized in real units, with the controls a person and an agent tune
/// (`fur-plush-and-felt-soft-surfaces-with-real-fibre`).
@Suite("Fibre materials")
struct FibreMaterialTests {

    static func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

    // MARK: The controls

    @Test func theControlsSpanRealFibresFromFeltToLongFur() {
        let shortest = LitFibre(look: FibreLook(length: 0, density: 0, curl: 0, clumping: 0, variation: 0), lie: 0)
        let longest = LitFibre(look: FibreLook(length: 1, density: 1, curl: 1, clumping: 1, variation: 1), lie: 0)
        // Half a millimetre (a felt's fuzz) to five centimetres (a long pelt).
        #expect(Self.near(shortest.length, 0.000_5, 1e-9))
        #expect(Self.near(longest.length, 0.05, 1e-9))
        // From a sparse tuft every couple of millimetres to a dense pile.
        #expect(shortest.spacing > 0.004 && shortest.spacing < 0.006)
        #expect(longest.spacing > 0.000_25 && longest.spacing < 0.000_4)
        // A fibre is narrower than the gap between fibres, at every density.
        for x in stride(from: 0.0, through: 1.0, by: 0.1) {
            let f = LitFibre(look: FibreLook(length: 0.5, density: x, curl: 0, clumping: 0, variation: 0), lie: 0)
            #expect(f.radius * 2 < f.spacing)
            #expect(f.radius > 0)
        }
    }

    @Test func eachControlMovesItsOwnFibreProperty() {
        let base = FibreLook(length: 0.5, density: 0.5, curl: 0.2, clumping: 0.2, variation: 0.2)
        let f = LitFibre(look: base, lie: 0.3)
        var longer = base; longer.length = 0.8
        #expect(LitFibre(look: longer, lie: 0.3).length > f.length)
        var denser = base; denser.density = 0.8
        #expect(LitFibre(look: denser, lie: 0.3).spacing < f.spacing)
        var curlier = base; curlier.curl = 0.9
        #expect(LitFibre(look: curlier, lie: 0.3).curl > f.curl)
        var clumpier = base; clumpier.clumping = 0.9
        #expect(LitFibre(look: clumpier, lie: 0.3).clumping > f.clumping)
        var varied = base; varied.variation = 0.9
        #expect(LitFibre(look: varied, lie: 0.3).variation > f.variation)
        // And a look read back from its fibres is the look it was made from.
        let back = f.look
        #expect(Self.near(back.length, base.length, 1e-9))
        #expect(Self.near(back.density, base.density, 1e-9))
        #expect(Self.near(back.curl, base.curl, 1e-9))
        #expect(Self.near(back.clumping, base.clumping, 1e-9))
        #expect(Self.near(back.variation, base.variation, 1e-9))
    }

    @Test func aLookOutOfRangeIsKeptInRange() {
        let wild = FibreLook(length: 7, density: -3, curl: .nan, clumping: 2, variation: -.infinity).bounded
        #expect(wild.length == 1 && wild.density == 0 && wild.curl == 0 && wild.clumping == 1 && wild.variation == 0)
        var f = LitFibre(look: FibreLook(length: 0.5, density: 0.5, curl: 0, clumping: 0, variation: 0), lie: 0)
        f.length = -1
        f.spacing = .infinity
        f.lie = 9
        let b = f.bounded
        #expect(b.length > 0 && b.spacing.isFinite && b.spacing > 0 && b.lie == 1)
        #expect(b.radius * 2 < b.spacing)
    }

    // MARK: The materials

    @Test func furPlushAndFeltAreTheirOwnFamily() {
        let soft = NaturalMaterial.allCases.filter { $0.family == .soft }
        #expect(Set(soft) == [.fur, .plush, .felt])
        #expect(NaturalMaterial.fur.title == "Fur")
        #expect(NaturalMaterial.plush.title == "Plush")
        #expect(NaturalMaterial.felt.title == "Felt")
        #expect(NaturalMaterial.Family.soft.title == "Fur, Plush and Felt")
        for m in soft {
            #expect(m.takesColor, "\(m) wears the layer's colour")
            #expect(m.paintedFinish == .matte)
        }
    }

    @Test func eachSoftMaterialCarriesFibresAndNoOtherMaterialDoes() throws {
        for m in NaturalMaterial.allCases {
            let fibre = m.material(tintHex: nil).surface?.fibre
            if m.family == .soft { #expect(fibre != nil, "\(m) has fibres") } else { #expect(fibre == nil, "\(m)") }
        }
        func fibre(_ m: NaturalMaterial) throws -> LitFibre { try #require(m.material(tintHex: nil).surface?.fibre) }
        let fur = try fibre(.fur), plush = try fibre(.plush), felt = try fibre(.felt)
        // Fur is longest and lies down; plush stands up, shorter and denser;
        // felt is a short tangled fuzz.
        #expect(fur.length > plush.length && plush.length > felt.length)
        #expect(fur.length >= 0.01 && fur.length <= 0.03)
        #expect(felt.length <= 0.002)
        #expect(fur.lie > plush.lie)
        #expect(plush.spacing < fur.spacing)
        #expect(felt.curl > fur.curl)
        #expect(fur.clumping > plush.clumping && fur.clumping > felt.clumping)
        #expect(fur.variation > plush.variation)
        // The surface under the fibres is matte: the fibres catch the light.
        for m in [NaturalMaterial.fur, .plush, .felt] {
            #expect(m.material(tintHex: nil).roughness >= 0.9)
            #expect(m.material(tintHex: nil).metalness == 0)
        }
    }

    @Test func aPersonsLookReplacesTheMaterialsOwn() throws {
        let mine = FibreLook(length: 0.2, density: 0.9, curl: 0.7, clumping: 0, variation: 1)
        let made = try #require(NaturalMaterial.fur.material(tintHex: "#AA5522", fibres: mine).surface?.fibre)
        #expect(Self.near(made.look.length, 0.2, 1e-9))
        #expect(Self.near(made.look.curl, 0.7, 1e-9))
        #expect(made.lie == NaturalMaterial.fur.fibreLie, "the way fur lies is the material's own")
        // A look means nothing to a material without fibres.
        #expect(NaturalMaterial.gold.material(tintHex: nil, fibres: mine).surface?.fibre == nil)
        #expect(NaturalMaterial.fur.fibreLook != nil && NaturalMaterial.gold.fibreLook == nil)
    }

    @Test func softMaterialsAreFoundByTheWayPeopleSayThem() {
        #expect(NaturalMaterial(named: "fur") == .fur)
        #expect(NaturalMaterial(named: "Furry") == .fur)
        #expect(NaturalMaterial(named: "faux fur") == .fur)
        #expect(NaturalMaterial(named: "plush") == .plush)
        #expect(NaturalMaterial(named: "fuzzy") == .plush)
        #expect(NaturalMaterial(named: "fleece") == .plush)
        #expect(NaturalMaterial(named: "FELT") == .felt)
        #expect(NaturalMaterial(named: "wool felt") == .felt)
    }

    // MARK: Saved and read back

    @Test func fibresRoundTripAndOlderSurfacesHaveNone() throws {
        let m = NaturalMaterial.plush.material(tintHex: nil)
        let back = try JSONDecoder().decode(LitMaterial.self, from: JSONEncoder().encode(m))
        #expect(back == m)
        let plain = String(decoding: try JSONEncoder().encode(LitSurface()), as: UTF8.self)
        #expect(!plain.contains("fibre"))
        #expect(try JSONDecoder().decode(LitSurface.self, from: Data(plain.utf8)).fibre == nil)
    }

    @Test func aSolidRemembersItsLookAndAnotherMaterialClearsIt() throws {
        var e = Extrusion(depth: 20, bevel: 2, finish: .satin)
        e.wear(.fur)
        #expect(e.fibres == nil, "a new material starts at its own look")
        e.fibres = FibreLook(length: 0.9, density: 0.4, curl: 0.1, clumping: 0.6, variation: 0.3)
        let back = try JSONDecoder().decode(Extrusion.self, from: JSONEncoder().encode(e))
        #expect(back == e)
        // The look a person sees is theirs where set, else the material's.
        #expect(e.fibreLook?.length == 0.9)
        e.wear(.felt)
        #expect(e.fibres == nil)
        #expect(e.fibreLook == NaturalMaterial.felt.fibreLook)
        e.wear(.gold)
        #expect(e.fibreLook == nil)
        // An older solid, saved without fibres, reads back without them.
        let plain = Extrusion(depth: 20, bevel: 2, finish: .satin)
        let text = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!text.contains("fibres"))
    }
}
