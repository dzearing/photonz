import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Plants as real light draws them: a leaf with the sun behind it glows in
/// its own green, a tree throws a dappled shadow, and the seasons change
/// what is on its branches (`foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Plants, rendered", .serialized)
struct PlantRenderTests {
    typealias Luma = (values: [Float], width: Int, height: Int)

    /// A plant grown to `size` metres and dressed for its kind and season,
    /// as the tracer takes it.
    static func plant(_ spec: PlantSpec, size: Vec3, variant: UInt64 = 0) -> LitMesh? {
        let mesh = spec.grow(size: size, variant: variant)
        let worn = spec.dress(.generic)
        guard var lit = PrimitiveModel.litMesh(mesh, colorHex: "#808080") else { return nil }
        lit.inMetres = true
        func wornOn(_ name: String?) -> ModelWorn? { worn.first { $0.surface == name } }
        return lit.wearing(finish: { wornOn($0)?.finish }) { wornOn($0)?.material }
            .laying { name in wornOn(name)?.pattern.map { ($0, MaterialPlacement()) } }
    }

    /// The solid that stands `mesh` (grown to `size`) with its foot at `at`.
    static func standing(_ name: String, size: Vec3, at: Vec3, turn: Double = 0) -> LitSolid {
        LitSolid(name: name, shape: .mesh(name, size: size), position: Vec3(at.x, at.y + size.y / 2, at.z),
                 rotation: Vec3(0, turn, 0))
    }

    static func render(_ s: LitScene, _ size: CGSize = CGSize(width: 320, height: 240), samples: Int = 16,
                       meshes: [String: LitMesh]) throws -> (Luma, CGImage) {
        let lt = try #require(LightTransport())
        var q = LightTransport.Quality.export
        q.samples = samples
        q.bounces = 2
        let frame = try #require(lt.render(s, size: size, quality: q, meshes: meshes))
        return (try #require(SurfaceRepeat.luma(frame.image)), frame.image)
    }

    static func mean(_ l: Luma, x: ClosedRange<Double>, y: ClosedRange<Double>) -> Double {
        var sum = 0.0, n = 0.0
        for py in Int(y.lowerBound * Double(l.height))..<Int(y.upperBound * Double(l.height)) {
            for px in Int(x.lowerBound * Double(l.width))..<Int(x.upperBound * Double(l.width)) {
                sum += Double(l.values[py * l.width + px]); n += 1
            }
        }
        return sum / max(n, 1)
    }

    static func save(_ image: CGImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PHOTONZ_PLANT_DUMP"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// A leaf the size of a page standing square to the camera, the sun low
    /// behind it, before a dark wall: what reaches the eye off its face came
    /// through it.
    static func backlitLeaf(translucent: Bool) -> LitScene {
        var leaf = NaturalMaterial.leaf.material(tintHex: nil)
        if !translucent { leaf.surface?.translucency = nil }
        let wall = LitMaterial(colorHex: "#202020", roughness: 0.9)
        var s = LitScene(camera: LitCamera(position: Vec3(0, 1, 2.2), target: Vec3(0, 1, 0), fieldOfView: 40),
                         lights: [.sun(from: Vec3(0, 0.35, -1), colorHex: "#FFF2DC", intensity: 1.6)],
                         solids: [.box(size: Vec3(0.6, 0.6, 0.002), at: Vec3(0, 1, 0), material: leaf, name: "Leaf"),
                                  .box(size: Vec3(6, 4, 0.1), at: Vec3(0, 1, 3.5), material: wall, name: "Wall behind the eye")],
                         air: LitAir(density: 0, dust: 0), ambient: 0,
                         environment: LitEnvironment(.overcast, intensity: 0.02))
        s.lens = LitLens(bloom: 0, flare: 0)
        return s
    }

    @Test func aLeafWithTheSunBehindItGlows() throws {
        let (glows, a) = try Self.render(Self.backlitLeaf(translucent: true), meshes: [:])
        let (dark, b) = try Self.render(Self.backlitLeaf(translucent: false), meshes: [:])
        Self.save(a, "leaf-backlit")
        Self.save(b, "leaf-opaque")
        let lit = Self.mean(glows, x: 0.4...0.6, y: 0.4...0.6)
        let shut = Self.mean(dark, x: 0.4...0.6, y: 0.4...0.6)
        // Seen from the shaded side, a real leaf glows; an opaque one is a
        // dark card.
        #expect(lit > 0.12, "backlit \(lit)")
        #expect(lit > shut * 3, "backlit \(lit) against opaque \(shut)")
        // And it glows green.
        let colour = try #require(Self.meanColour(a, x: 0.4...0.6, y: 0.4...0.6))
        #expect(colour.1 > colour.0 && colour.1 > colour.2, "\(colour)")
    }

    static func meanColour(_ image: CGImage, x: ClosedRange<Double>, y: ClosedRange<Double>) -> (Double, Double, Double)? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for py in Int(y.lowerBound * Double(h))..<Int(y.upperBound * Double(h)) {
            for qx in Int(x.lowerBound * Double(w))..<Int(x.upperBound * Double(w)) {
                let i = (py * w + qx) * 4
                r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); n += 1
            }
        }
        return (r / n, g / n, b / n)
    }

    /// A garden: a lawn, a broadleaf tree, a birch, a conifer and a clipped
    /// hedge, under a high sun, at `season`.
    static func garden(_ season: PlantSeason, camera: LitCamera? = nil) -> (LitScene, [String: LitMesh]) {
        var meshes: [String: LitMesh] = [:]
        var solids: [LitSolid] = []
        func add(_ name: String, _ spec: PlantSpec, _ size: Vec3, at: Vec3, turn: Double = 0) {
            guard let m = plant(spec, size: size) else { return }
            meshes[name] = m
            solids.append(standing(name, size: size, at: at, turn: turn))
        }
        add("Lawn", PlantSpec(kind: .lawn, seed: 1, season: season), Vec3(14, 0.07, 10), at: Vec3(0, 0, -2))
        add("Oak", PlantSpec(kind: .broadleaf, seed: 3, season: season), Vec3(6, 7.5, 5.5), at: Vec3(-3.2, 0, -4.5))
        add("Birch", PlantSpec(kind: .birch, seed: 2, season: season), Vec3(2.8, 8, 2.8), at: Vec3(2.8, 0, -5.5))
        add("Fir", PlantSpec(kind: .conifer, seed: 4, season: season), Vec3(2.6, 7, 2.6), at: Vec3(5.6, 0, -3.5))
        add("Hedge", PlantSpec(kind: .hedge, seed: 5, season: season), Vec3(7, 1.3, 0.8), at: Vec3(0, 0, -0.5))
        add("Shrub", PlantSpec(kind: .shrub, seed: 6, season: season), Vec3(1.3, 1.0, 1.2), at: Vec3(4.4, 0, 0.6))
        // The paving under the lawn's edge, out to the horizon.
        solids.append(.box(size: Vec3(60, 0.1, 60), at: Vec3(0, -0.05, 0), material: LitMaterial(colorHex: "#8C8478", roughness: 0.9),
                           name: "Ground"))
        var s = LitScene(camera: camera ?? LitCamera(position: Vec3(0.5, 1.7, 7.5), target: Vec3(0, 2.6, -4), fieldOfView: 55),
                         lights: [.sun(from: Vec3(-0.5, 0.9, 0.35), colorHex: "#FFF1DC", intensity: 1.5)],
                         solids: solids, air: LitAir(density: 0, dust: 0), ambient: 0,
                         environment: LitEnvironment(.overcast, intensity: 0.25))
        s.lens = LitLens(bloom: 0, flare: 0)
        return (s, meshes)
    }

    @Test func aGardenChangesWithTheSeasons() throws {
        let (summerScene, summerMeshes) = Self.garden(.summer)
        let (_, a) = try Self.render(summerScene, meshes: summerMeshes)
        let (winterScene, winterMeshes) = Self.garden(.winter)
        let (_, b) = try Self.render(winterScene, meshes: winterMeshes)
        let (autumnScene, autumnMeshes) = Self.garden(.autumn)
        let (_, c) = try Self.render(autumnScene, meshes: autumnMeshes)
        Self.save(a, "garden-summer")
        Self.save(b, "garden-winter")
        Self.save(c, "garden-autumn")
        // The oak's crown, upper left: in leaf it is green; bare, it is the
        // grey sky through brown branches; in autumn it has turned warm.
        let crown = (x: 0.15...0.4, y: 0.12...0.35)
        let summer = try #require(Self.meanColour(a, x: crown.x, y: crown.y))
        let winter = try #require(Self.meanColour(b, x: crown.x, y: crown.y))
        let autumn = try #require(Self.meanColour(c, x: crown.x, y: crown.y))
        func green(_ c: (Double, Double, Double)) -> Double { c.1 - (c.0 + c.2) / 2 }
        #expect(green(summer) > 15, "summer crown \(summer)")
        #expect(green(winter) < 5, "winter crown \(winter)")
        #expect(autumn.0 > autumn.1 && autumn.0 > autumn.2 + 15, "autumn crown \(autumn)")
    }

    @Test func aTreeThrowsADappledShadow() throws {
        // Straight down on the oak's shadow on bare ground.
        var meshes: [String: LitMesh] = [:]
        meshes["Oak"] = try #require(Self.plant(PlantSpec(kind: .broadleaf, seed: 3), size: Vec3(6, 7.5, 5.5)))
        let ground = LitMaterial(colorHex: "#9A9286", roughness: 0.9)
        var s = LitScene(camera: LitCamera(position: Vec3(0, 18, 0.01), target: .zero, fieldOfView: 50),
                         lights: [.sun(from: Vec3(0, 1, 0.02), colorHex: "#FFFFFF", intensity: 1.5)],
                         solids: [Self.standing("Oak", size: Vec3(6, 7.5, 5.5), at: .zero),
                                  .box(size: Vec3(40, 0.1, 40), at: Vec3(0, -0.05, 0), material: ground, name: "Ground")],
                         air: LitAir(density: 0, dust: 0), ambient: 0,
                         environment: LitEnvironment(.overcast, intensity: 0.1))
        s.lens = LitLens(bloom: 0, flare: 0)
        let (l, image) = try Self.render(s, meshes: meshes)
        Self.save(image, "oak-from-above")
        // The crown is seen from above, green and lit; open ground at the
        // corners is brighter than the leaves' own colour would be.
        let crown = try #require(Self.meanColour(image, x: 0.42...0.58, y: 0.42...0.58))
        #expect(crown.1 > crown.0 && crown.1 > crown.2, "crown \(crown)")
        let corner = Self.mean(l, x: 0.0...0.12, y: 0.0...0.12)
        #expect(corner > 0.2, "open ground \(corner)")
    }

    /// An interior: a house plant and a fern on the floor and a succulent on
    /// a sill, a window behind them with the low sun coming through.
    static func interior() -> (LitScene, [String: LitMesh]) {
        var meshes: [String: LitMesh] = [:]
        var solids: [LitSolid] = []
        func add(_ name: String, _ spec: PlantSpec, _ size: Vec3, at: Vec3) {
            guard let m = plant(spec, size: size) else { return }
            meshes[name] = m
            solids.append(standing(name, size: size, at: at))
        }
        add("Plant", PlantSpec(kind: .housePlant, seed: 2), Vec3(0.9, 1.25, 0.9), at: Vec3(-0.55, 0, -1.2))
        add("Fern", PlantSpec(kind: .fern, seed: 3), Vec3(0.75, 0.6, 0.75), at: Vec3(0.6, 0, -1.0))
        add("Succulent", PlantSpec(kind: .succulent, seed: 4), Vec3(0.22, 0.16, 0.22), at: Vec3(0.15, 0.9, -1.85))
        let plaster = LitMaterial(colorHex: "#E8E2D8", roughness: 0.9)
        let floor = LitMaterial(colorHex: "#9C7A56", roughness: 0.6)
        // The back wall with a wide window opening in it (four pieces round
        // the hole), and a sill.
        let z = -2.0
        solids += [
            .box(size: Vec3(6, 0.1, 6), at: Vec3(0, -0.05, -1), material: floor, name: "Floor"),
            .box(size: Vec3(6, 0.9, 0.12), at: Vec3(0, 0.45, z), material: plaster, name: "Wall below"),
            .box(size: Vec3(6, 0.6, 0.12), at: Vec3(0, 2.6, z), material: plaster, name: "Wall above"),
            .box(size: Vec3(2, 1.4, 0.12), at: Vec3(-2.25, 1.6, z), material: plaster, name: "Wall left"),
            .box(size: Vec3(2, 1.4, 0.12), at: Vec3(2.25, 1.6, z), material: plaster, name: "Wall right"),
            .box(size: Vec3(2.6, 0.04, 0.3), at: Vec3(0, 0.88, z + 0.1), material: plaster, name: "Sill"),
            .box(size: Vec3(0.12, 3, 6), at: Vec3(-3, 1.5, -1), material: plaster, name: "Side wall"),
        ]
        var s = LitScene(camera: LitCamera(position: Vec3(0.2, 1.1, 1.6), target: Vec3(-0.05, 0.75, -1.5), fieldOfView: 50),
                         lights: [.sun(from: Vec3(0.25, 0.35, -1), colorHex: "#FFE2B8", intensity: 2.2)],
                         solids: solids, air: LitAir(density: 0, dust: 0), ambient: 0,
                         environment: LitEnvironment(.overcast, intensity: 0.35))
        s.lens = LitLens(bloom: 0, flare: 0)
        return (s, meshes)
    }

    @Test func plantsByAWindowAreLitThroughTheirLeaves() throws {
        let (scene, meshes) = Self.interior()
        let (_, image) = try Self.render(scene, meshes: meshes)
        Self.save(image, "interior-backlit")
        // The house plant's leaves against the window, middle left: green,
        // not black, though the sun is behind them.
        let leaves = try #require(Self.meanColour(image, x: 0.22...0.4, y: 0.25...0.45))
        #expect(leaves.1 > leaves.2, "\(leaves)")
        #expect(leaves.1 > 40, "\(leaves)")
    }

    @Test func aModelWithAPlantPartIsDrawnWithThePlantNotItsBox() throws {
        // A wall and a tree beside it, the tree a part whose body is its box.
        var wall = ModelerBody()
        try wall.run([.draw(.rectangle(center: Vec3(0, 0, -2), width: 4, height: 0.2), on: nil),
                      .pushPull(.last, by: 2.5, newFace: false)])
        var box = ModelerBody()
        try box.run(PlantSpec.boxSteps(at: Vec3(3, 0, 0), size: Vec3(3, 5, 3)))
        let wallRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        let boxRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        var tree = ModelerPart(name: "Tree", body: boxRef)
        tree.plant = PlantSpec(kind: .broadleaf, seed: 2, season: .autumn)
        let parts = ModelerPartTree([ModelerPart(name: "Wall", body: wallRef), tree])
        let bodies = [wallRef: wall, boxRef: box]
        let assembly = ModelerAssembly(loose: nil, tree: parts) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let lit = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        // A box is twelve triangles; the tree is thousands.
        #expect(lit.triangleCount > 4000, "\(lit.triangleCount)")
        // Its leaves and bark are named by its box's top and bottom, so what
        // is worn there dresses them.
        let split = try #require(assembly.body.mesh(detail: .coarse)
            .splitting(by: { assembly.part(ofSurface: $0)?.id }).first { $0.key == tree.id }?.mesh)
        let faces = try #require(PlantFaces(box: split))
        let names = Set(lit.surfaceNames.compactMap { $0 })
        #expect(names.contains(faces.leaves) && names.contains(faces.bark), "\(names)")
        // The wall is still a wall.
        #expect(made.materials.count >= 6)
    }

    /// Writes the audit's larger pictures: `PHOTONZ_PLANT_SHOTS=<dir>`.
    @Test func auditPictures() throws {
        guard let dir = ProcessInfo.processInfo.environment["PHOTONZ_PLANT_SHOTS"] else { return }
        func shot(_ scene: LitScene, _ meshes: [String: LitMesh], _ name: String) throws {
            let (_, image) = try Self.render(scene, CGSize(width: 1280, height: 800), samples: 64, meshes: meshes)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
        for season in PlantSeason.allCases {
            let (s, m) = Self.garden(season)
            try shot(s, m, "garden-\(season.rawValue)")
        }
        let (s, m) = Self.interior()
        try shot(s, m, "interior-backlit")
    }
}
