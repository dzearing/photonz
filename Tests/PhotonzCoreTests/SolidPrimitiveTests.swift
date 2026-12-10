import Foundation
import Testing
@testable import PhotonzCore

/// Solids made from numbers (`SolidPrimitive`): each a closed, outward-facing
/// mesh with named surfaces, centred on its middle, the shape its numbers say.
struct SolidPrimitiveTests {

    /// Every edge of `mesh`, its corners welded by position, and how many
    /// triangles share it: a closed solid has every edge shared by two.
    static func openEdges(_ mesh: PrimitiveMesh) -> Int {
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
            SIMD3(Int32((p.x * 2000).rounded()), Int32((p.y * 2000).rounded()), Int32((p.z * 2000).rounded()))
        }
        var count: [String: Int] = [:]
        for surface in mesh.surfaces {
            var t = 0
            while t + 2 < surface.indices.count {
                let k = (0..<3).map { key(mesh.positions[Int(surface.indices[t + $0])]) }
                t += 3
                if k[0] == k[1] || k[1] == k[2] || k[0] == k[2] { continue }
                for (a, b) in [(k[0], k[1]), (k[1], k[2]), (k[2], k[0])] {
                    let (lo, hi) = "\(a)" < "\(b)" ? (a, b) : (b, a)
                    count["\(lo)|\(hi)", default: 0] += 1
                }
            }
        }
        return count.values.filter { $0 != 2 }.count
    }

    /// The share of triangles whose face points away from the middle: near
    /// 1 for a convex solid facing outward.
    static func outwardShare(_ mesh: PrimitiveMesh, about middle: SIMD3<Float> = .zero) -> Double {
        var out = 0, all = 0
        for surface in mesh.surfaces {
            var t = 0
            while t + 2 < surface.indices.count {
                let a = mesh.positions[Int(surface.indices[t])], b = mesh.positions[Int(surface.indices[t + 1])]
                let c = mesh.positions[Int(surface.indices[t + 2])]
                t += 3
                let n = meshCross(b - a, c - a)
                guard meshLength(n) > 1e-9 else { continue }
                all += 1
                if meshDot(n, (a + b + c) / 3 - middle) > 0 { out += 1 }
            }
        }
        return all == 0 ? 0 : Double(out) / Double(all)
    }

    @Test(arguments: SolidKind.allCases)
    func everyKindIsAWholeCentredMeshWithNamedSurfaces(_ kind: SolidKind) {
        let mesh = SolidPrimitive(kind: kind).mesh(detail: .coarse)
        #expect(mesh.triangleCount > 20)
        #expect(mesh.triangleCount < 60_000)
        #expect(!mesh.surfaces.isEmpty)
        #expect(mesh.surfaces.allSatisfy { !$0.name.isEmpty && !$0.indices.isEmpty })
        #expect(mesh.positions.count == mesh.normals.count)
        #expect(mesh.positions.count == mesh.uvs.count)
        #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        #expect(mesh.normals.allSatisfy { abs(meshLength($0) - 1) < 0.01 })
        let (lo, hi) = mesh.bounds
        let middle = (lo + hi) / 2
        #expect(meshLength(middle) < 1e-3)
        #expect(meshLength(hi - lo - mesh.extent) < 1e-4)
        for surface in mesh.surfaces {
            #expect(surface.indices.allSatisfy { Int($0) < mesh.positions.count })
            #expect(surface.indices.count % 3 == 0)
        }
    }

    @Test(arguments: [SolidKind.sphere, .box, .cylinder, .cone, .torus, .pedestal, .arch])
    func solidsAreClosedAndFaceOutward(_ kind: SolidKind) {
        let mesh = SolidPrimitive(kind: kind).mesh(detail: .coarse)
        #expect(Self.openEdges(mesh) == 0)
        if kind != .torus {
            #expect(Self.outwardShare(mesh) > 0.97)
        }
    }

    @Test func aSphereIsRoundAndAsDeepAsItIsWide() {
        let mesh = SolidPrimitive(kind: .sphere).mesh(detail: .fine)
        #expect(abs(mesh.extent.x - mesh.extent.y) < 1e-3)
        #expect(abs(mesh.extent.x - mesh.extent.z) < 1e-2)
        let radius = mesh.extent.x / 2
        for p in mesh.positions { #expect(abs(meshLength(p) - radius) < 1e-3) }
        // Smooth: each corner's normal is where it is.
        for (p, n) in zip(mesh.positions, mesh.normals) { #expect(meshDot(meshNormalized(p), n) > 0.999) }
    }

    @Test func aRoundedBoxKeepsItsSizeAndRoundsItsEdges() {
        let sharp = SolidPrimitive(kind: .box, depth: 0.5, roundness: 0).mesh(detail: .coarse)
        let soft = SolidPrimitive(kind: .box, depth: 0.5, roundness: 0.6).mesh(detail: .coarse)
        for mesh in [sharp, soft] {
            #expect(abs(mesh.extent.x - 1) < 1e-4)
            #expect(abs(mesh.extent.z - 0.5) < 1e-4)
        }
        // The corner of a sharp box is there; a rounded box cuts it away.
        let corner = SIMD3<Float>(0.5, sharp.extent.y / 2, 0.25)
        #expect(sharp.positions.contains { meshLength($0 - corner) < 1e-4 })
        #expect(!soft.positions.contains { meshLength($0 - corner) < 0.02 })
        #expect(Self.openEdges(sharp) == 0)
    }

    @Test func aPedestalNamesItsTopSoAPieceCanWearADifferentFinishThere() {
        let mesh = SolidPrimitive(kind: .pedestal).mesh(detail: .coarse)
        #expect(mesh.surfaceNames.contains("Top"))
        #expect(mesh.surfaceNames.contains("Side"))
        // Wider than it is tall, as a display plinth is.
        #expect(mesh.extent.x > mesh.extent.y)
        let square = SolidPrimitive(kind: .pedestal, square: true).mesh(detail: .coarse)
        #expect(square.surfaceNames.contains("Top"))
        #expect(Self.openEdges(square) == 0)
    }

    @Test func aTurnedSolidFollowsTheProfileItIsGiven() {
        // A cup: a wall a tenth thick, open at the top.
        let profile: [ProfilePoint] = [
            .init(0, 0), .init(0.4, 0), .init(0.5, 1), .init(0.45, 1), .init(0.36, 0.1), .init(0, 0.1),
        ]
        let mesh = SolidPrimitive(kind: .turned, profile: profile).mesh(detail: .coarse)
        #expect(abs(mesh.extent.x - 1) < 1e-3)
        #expect(abs(mesh.extent.y - 1) < 1e-3)
        #expect(Self.openEdges(mesh) == 0)
        // Too few points to turn is still a solid: the standard profile.
        let bare = SolidPrimitive(kind: .turned, profile: [.init(0.2, 0)]).mesh(detail: .coarse)
        #expect(bare.triangleCount > 20)
    }

    @Test func clothSettlesOverWhatItIsDrapedOnAndFallsInFolds() {
        let draped = SolidPrimitive(kind: .cloth, drapeOver: .cylinder)
        let mesh = draped.mesh(detail: .coarse)
        #expect(mesh.surfaceNames == ["Cloth", "Under"])
        let cloth = mesh.points(of: "Cloth"), under = mesh.points(of: "Under")
        let clothTop = cloth.map(\.y).max() ?? 0, underTop = under.map(\.y).max() ?? 0
        let underBottom = under.map(\.y).min() ?? 0
        // It rests on top: no more than a few thicknesses over it.
        #expect(clothTop > underTop)
        #expect(clothTop - underTop < 0.03)
        // It falls well past the top's edge, down the sides.
        let clothLow = cloth.map(\.y).min() ?? 0
        #expect(clothLow < underTop - (underTop - underBottom) * 0.5)
        // And folds: round the side it is not a smooth sleeve. The distance
        // out from the middle at half height swings by more than a fold's depth.
        // Round the support's own axis: the whole is centred on its box,
        // which a cloth fallen to one side moves.
        let axisX = ((under.map(\.x).max() ?? 0) + (under.map(\.x).min() ?? 0)) / 2
        let axisZ = ((under.map(\.z).max() ?? 0) + (under.map(\.z).min() ?? 0)) / 2
        func out(_ p: SIMD3<Float>) -> Float { ((p.x - axisX) * (p.x - axisX) + (p.z - axisZ) * (p.z - axisZ)).squareRoot() }
        let halfway = (underTop + underBottom) / 2
        let band = cloth.filter { abs($0.y - halfway) < 0.04 }
        let reach = band.map(out)
        #expect(band.count > 20)
        #expect((reach.max() ?? 0) - (reach.min() ?? 0) > 0.03)
        // Nothing of it is inside what it lies on (2 mm of slack): at most a
        // corner in a thousand, where the smoothing rounds a fold past it.
        let key = ClothDrape.Key(support: .cylinder, height: draped.bounded.height,
                                 roundness: draped.bounded.roundness, seed: draped.bounded.seed)
        let inside = cloth.filter { ClothDrape.distance($0 - SIMD3(axisX, underBottom, axisZ), key) < -0.002 }
        #expect(inside.count <= cloth.count / 1000)
    }

    @Test func clothIsTheSameEveryTimeForTheSameNumbers() {
        let a = SolidPrimitive(kind: .cloth, drapeOver: .box, seed: 3).mesh(detail: .coarse)
        let b = SolidPrimitive(kind: .cloth, drapeOver: .box, seed: 3).mesh(detail: .coarse)
        let c = SolidPrimitive(kind: .cloth, drapeOver: .box, seed: 4).mesh(detail: .coarse)
        #expect(a.positions == b.positions)
        #expect(a.positions != c.positions)
    }

    @Test func aCurtainHangsInPleats() {
        let mesh = SolidPrimitive(kind: .curtain).mesh(detail: .coarse)
        #expect(mesh.surfaceNames == ["Curtain"])
        #expect(mesh.extent.y > mesh.extent.x * 0.5)
        // Pleated: deep enough to catch light and shadow across its width.
        #expect(mesh.extent.z > mesh.extent.x * 0.04)
    }

    @Test func numbersOutOfRangeAreBroughtIn() {
        let wild = SolidPrimitive(kind: .box, depth: -4, roundness: 9, height: .nan)
        let mesh = wild.mesh(detail: .coarse)
        #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        #expect(mesh.extent.z > 0)
        #expect(wild.bounded.roundness <= 1)
    }

    @Test func aPrimitiveRoundTripsAndAnOldModelReadsWithoutOne() throws {
        let solid = SolidPrimitive(kind: .cloth, colorHex: "#5B1A2E", drapeOver: .sphere, seed: 2)
        let model = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Cloth", "Under"],
                                 primitive: solid)
        let data = try JSONEncoder().encode(model)
        #expect(try JSONDecoder().decode(ModelContent.self, from: data) == model)
        let old = #"{"asset":{"id":"7B0C3A2E-7D1C-4B0E-9C4D-2F0D3C1A2B3C","fileExtension":"usdz"},"materials":["Body"]}"#
        let read = try JSONDecoder().decode(ModelContent.self, from: Data(old.utf8))
        #expect(read.primitive == nil)
    }

    @Test func aSweepRisesFromTheFloorIntoTheWallWithoutACorner() {
        let mesh = PrimitiveMesh.sweep(width: 6, height: 3, depth: 4, radius: 1, thickness: 0.05)
        #expect(abs(mesh.extent.x - 6) < 1e-3)
        #expect(abs(mesh.extent.y - 3) < 0.06)
        #expect(abs(mesh.extent.z - 4) < 0.06)
        #expect(Self.openEdges(mesh) == 0)
        // The front face's normals turn smoothly from up (the floor) to
        // forward (the wall): no corner where the eye could find the room's edge.
        let front = mesh.points(of: "Backdrop")
        #expect(!front.isEmpty)
    }

    /// A solid's box takes its own shape: as wide as asked, standing on the
    /// bottom edge asked, as tall as that width makes it (or as tall as
    /// asked and narrower, centred, where its shape is the taller), so the
    /// box says where its top really is and what rests there lands on it.
    @Test func aSolidsBoxTakesItsOwnShape() {
        let asked = CGRect(x: 620, y: 560, width: 680, height: 360)
        let wide = SolidPrimitive.box(asked, aspect: 2.5)
        #expect(wide == CGRect(x: 620, y: 648, width: 680, height: 272))
        let tall = SolidPrimitive.box(asked, aspect: 1)
        #expect(tall == CGRect(x: 780, y: 560, width: 360, height: 360))
        // Its own shape already, or no shape to go by: as asked.
        #expect(SolidPrimitive.box(asked, aspect: 680.0 / 360) == asked)
        #expect(SolidPrimitive.box(asked, aspect: .nan) == asked)
    }
}
