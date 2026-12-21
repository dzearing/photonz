import Foundation
import Testing
@testable import PhotonzCore

/// Plants grown by rules, never shipped as models: trees, shrubs, a clipped
/// hedge, grass and potted plants, each from a kind, a seed and a season,
/// grown to fill the box a model gives it in metres (task
/// `foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Plants, grown by rules")
struct PlantGrowthTests {

    static func grown(_ kind: PlantKind, seed: Int = 1, season: PlantSeason? = nil, clip: PlantClip? = nil,
                      size: Vec3 = Vec3(5, 7, 5), variant: UInt64 = 0) -> PrimitiveMesh {
        PlantSpec(kind: kind, seed: seed, season: season, clip: clip).grow(size: size, variant: variant)
    }

    static func count(_ m: PrimitiveMesh, _ surface: String) -> Int {
        (m.surfaces.first { $0.name == surface }?.indices.count ?? 0) / 3
    }

    @Test func theSameSeedGrowsTheSamePlantAndAnotherSeedAnother() {
        for kind in PlantKind.allCases {
            let a = Self.grown(kind, seed: 3), b = Self.grown(kind, seed: 3), c = Self.grown(kind, seed: 4)
            #expect(a == b, "\(kind)")
            #expect(a.positions != c.positions, "\(kind)")
            // A copy of a part grows its own plant from the same seed.
            #expect(Self.grown(kind, seed: 3, variant: 77).positions != a.positions, "\(kind)")
        }
    }

    @Test func aPlantFillsItsBoxStandingOnItsFloor() {
        let sizes: [PlantKind: Vec3] = [
            .broadleaf: Vec3(6, 8, 5.5), .conifer: Vec3(3, 9, 3), .palm: Vec3(5, 7, 5), .birch: Vec3(3.5, 9, 3.5),
            .shrub: Vec3(1.4, 1.1, 1.2), .hedge: Vec3(4, 1.6, 0.8), .lawn: Vec3(3, 0.06, 2),
            .tallGrass: Vec3(0.9, 1.1, 0.9), .housePlant: Vec3(0.8, 1.1, 0.8), .fern: Vec3(0.7, 0.6, 0.7),
            .succulent: Vec3(0.25, 0.16, 0.25),
        ]
        for kind in PlantKind.allCases {
            let size = sizes[kind] ?? Vec3(1, 1, 1)
            let m = Self.grown(kind, size: size)
            let (lo, hi) = m.bounds
            // Its foot on the floor, its top at the box's top.
            #expect(abs(lo.y) < 0.01, "\(kind) foot \(lo.y)")
            #expect(abs(Double(hi.y) - size.y) < size.y * 0.04, "\(kind) top \(hi.y) of \(size.y)")
            // Inside the box across, and filling most of it.
            for (got, want) in [(Double(hi.x - lo.x), size.x), (Double(hi.z - lo.z), size.z)] {
                #expect(got <= want * 1.02, "\(kind) \(got) of \(want)")
                #expect(got >= want * 0.75, "\(kind) \(got) of \(want)")
            }
            // Centred on the box's middle.
            #expect(abs(Double(hi.x + lo.x) / 2) < size.x * 0.06 && abs(Double(hi.z + lo.z) / 2) < size.z * 0.06, "\(kind)")
        }
    }

    @Test func leavesFallInWinterExceptFromEvergreens() {
        for kind in [PlantKind.broadleaf, .birch, .shrub] {
            let summer = Self.grown(kind, season: .summer), winter = Self.grown(kind, season: .winter)
            #expect(Self.count(summer, "Leaves") > 500, "\(kind)")
            #expect(Self.count(winter, "Leaves") == 0, "\(kind)")
            // Bare, it shows more of its twigs than it did in leaf.
            #expect(Self.count(winter, "Bark") > Self.count(summer, "Bark"), "\(kind)")
        }
        for kind in [PlantKind.conifer, .palm, .hedge, .housePlant, .fern, .succulent] {
            #expect(Self.count(Self.grown(kind, season: .winter), "Leaves") > 50, "\(kind)")
        }
        // The standard season is summer.
        #expect(Self.grown(.broadleaf) == Self.grown(.broadleaf, season: .summer))
    }

    @Test func potPlantsStandInAPotOfSoilAndTreesInTheGround() {
        for kind in [PlantKind.housePlant, .fern, .succulent] {
            let m = Self.grown(kind, size: Vec3(0.6, 0.8, 0.6))
            #expect(Self.count(m, "Pot") > 20, "\(kind)")
            #expect(Self.count(m, "Soil") > 4, "\(kind)")
            #expect(Self.count(m, "Leaves") > 30, "\(kind)")
        }
        for kind in [PlantKind.broadleaf, .conifer, .palm, .birch, .hedge, .tallGrass] {
            #expect(Self.count(Self.grown(kind), "Pot") == 0, "\(kind)")
        }
        // A lawn is blades over the soil they grow from.
        let lawn = Self.grown(.lawn, size: Vec3(2, 0.06, 2))
        #expect(Self.count(lawn, "Soil") >= 2)
        #expect(Self.count(lawn, "Leaves") > 2000)
    }

    @Test func manyPlantsStayCheap() {
        for kind in PlantKind.allCases where kind != .lawn {
            #expect(Self.grown(kind, size: Vec3(6, 9, 6)).triangleCount < 24_000, "\(kind)")
        }
        // A big lawn thins its blades rather than growing without end.
        #expect(Self.grown(.lawn, size: Vec3(20, 0.08, 15)).triangleCount < 130_000)
    }

    @Test func aClippedHedgeTakesItsShape() {
        let size = Vec3(2, 2, 2)
        let box = Self.grown(.hedge, clip: .box, size: size)
        let ball = Self.grown(.hedge, clip: .ball, size: size)
        // A clipped box fills its corners; a ball leaves them empty.
        func nearCorner(_ m: PrimitiveMesh) -> Int {
            m.positions.filter { abs($0.x) > 0.85 && abs($0.z) > 0.85 && ($0.y > 1.85 || $0.y < 0.15) }.count
        }
        #expect(nearCorner(box) > 10)
        #expect(nearCorner(ball) == 0)
        // Every leaf of the ball inside the ball, a little past its skin at most.
        for p in ball.positions {
            let q = SIMD3<Float>(p.x, p.y - 1, p.z)
            #expect(meshLength(q) < 1.08)
        }
    }

    @Test func aPlantGrowsInTheBoxItsPartWasGivenNamedByItsFaces() throws {
        // A model's box, as its faces are named in the model's file.
        var body = ModelerBody()
        try body.run(PlantSpec.boxSteps(at: Vec3(2, 0, -1), size: Vec3(4, 6, 3)))
        let box = body.mesh(detail: .coarse)
        let (lo, hi) = box.bounds
        #expect(abs(lo.y) < 1e-4 && abs(hi.y - 6) < 1e-4)
        #expect(abs((lo.x + hi.x) / 2 - 2) < 1e-4 && abs((lo.z + hi.z) / 2 + 1) < 1e-4)
        let faces = try #require(PlantFaces(box: box))
        #expect(Set([faces.leaves, faces.bark, faces.pot, faces.soil]).count == 4)
        let spec = PlantSpec(kind: .broadleaf, seed: 2)
        let tree = spec.fill(box: box, variant: 0)
        #expect(Set(tree.surfaceNames).isSubset(of: Set(box.surfaceNames)))
        #expect(tree.surfaceNames.contains(faces.leaves) && tree.surfaceNames.contains(faces.bark))
        let (tlo, thi) = tree.bounds
        #expect(abs(tlo.y) < 0.01 && abs(thi.y - 6) < 0.25)
        #expect(abs((tlo.x + thi.x) / 2 - 2) < 0.4 && abs((tlo.z + thi.z) / 2 + 1) < 0.4)
        // Raised onto a deck, it stands on the deck.
        var raised = ModelerBody()
        try raised.run(PlantSpec.boxSteps(at: Vec3(0, 0.4, 0), size: Vec3(1, 1.2, 1)))
        #expect(abs(raised.mesh(detail: .coarse).bounds.0.y - 0.4) < 1e-4)
    }

    @Test func eachPlantIsDressedForItsKindAndSeason() throws {
        let faces = PlantFaces(leaves: "L", bark: "B", pot: "P", soil: "S")
        func worn(_ spec: PlantSpec, _ surface: String) -> ModelWorn? {
            spec.dress(faces).first { $0.surface == surface }
        }
        func hex(_ w: ModelWorn?) -> Vec3 { LitColor.rgb(w?.finish?.colorHex ?? "#000000") }
        let summer = try #require(worn(PlantSpec(kind: .broadleaf, seed: 1, season: .summer), "L"))
        #expect(summer.material == .leaf)
        let g = hex(summer)
        #expect(g.y > g.x && g.y > g.z)
        // Autumn turns a broadleaf warm, each leaf its own shade.
        let autumn = try #require(worn(PlantSpec(kind: .broadleaf, seed: 1, season: .autumn), "L"))
        let a = hex(autumn)
        #expect(a.x > a.z && a.x > 0.4)
        #expect(autumn.pattern != nil)
        // A conifer stays dark green through the winter; a birch's bark is pale.
        let fir = hex(worn(PlantSpec(kind: .conifer, seed: 1, season: .winter), "L"))
        #expect(fir.y > fir.x && fir.y < 0.5)
        let birch = hex(worn(PlantSpec(kind: .birch, seed: 1), "B"))
        #expect(min(birch.x, birch.y, birch.z) > 0.6)
        #expect(worn(PlantSpec(kind: .broadleaf, seed: 1), "B")?.material == .bark)
        // A pot plant's pot is fired clay or glaze; a tree has no pot.
        #expect(worn(PlantSpec(kind: .housePlant, seed: 1), "P")?.material == .ceramic)
        #expect(worn(PlantSpec(kind: .broadleaf, seed: 1), "P") == nil)
    }

    @Test func plantsAreSaidInPlainWords() {
        for (said, kind) in [("tree", PlantKind.broadleaf), ("oak", .broadleaf), ("pine", .conifer), ("fir", .conifer),
                             ("palm tree", .palm), ("birch", .birch), ("bush", .shrub), ("hedge", .hedge),
                             ("lawn", .lawn), ("grass", .lawn), ("tall grass", .tallGrass),
                             ("house plant", .housePlant), ("monstera", .housePlant), ("fern", .fern),
                             ("succulent", .succulent), ("cactus", .succulent)] {
            #expect(PlantKind(named: said) == kind, "\(said)")
        }
        #expect(PlantKind(named: "dragon") == nil)
        #expect(PlantSeason(named: "fall") == .autumn)
        #expect(PlantSeason(named: "Spring") == .spring)
    }

    @Test func aPlantIsKeptWithItsPartAndGoesWithItsCopies() throws {
        var part = ModelerPart(name: "Oak", body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        part.plant = PlantSpec(kind: .broadleaf, seed: 5, season: .autumn)
        let data = try JSONEncoder().encode(part)
        let back = try JSONDecoder().decode(ModelerPart.self, from: data)
        #expect(back.plant == part.plant)
        var tree = ModelerPartTree([part])
        let copy = try #require(tree.duplicate(part.id) { _ in true })
        #expect(tree.node(copy)?.plant == part.plant)
        // Copies grow alike but not the same.
        #expect(PlantSpec.variant(of: copy) != PlantSpec.variant(of: part.id))
    }
}
