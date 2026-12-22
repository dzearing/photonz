import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
import simd
import PhotonzCore
@testable import PhotonzRender

/// Plants move in the wind as the scene plays, in the light the picture is
/// traced in: the crown moves, the foot and everything that is not a plant
/// holds still, and two frames half a second apart are visibly different
/// where until now they were the same picture
/// (`foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Plants in the wind, rendered", .serialized)
struct PlantSwayRenderTests {

    /// A wall and an oak beside it, the oak a part whose body is its box,
    /// read back as the tracer reads the model's file.
    static func wallAndTree(wind: Double? = nil) throws -> (LitMesh, tree: UUID, plants: [UUID: PlantSpec]) {
        var wall = ModelerBody()
        try wall.run([.draw(.rectangle(center: Vec3(0, 0, -2), width: 4, height: 0.2), on: nil),
                      .pushPull(.last, by: 2.5, newFace: false)])
        var box = ModelerBody()
        try box.run(PlantSpec.boxSteps(at: Vec3(3, 0, 0), size: Vec3(4, 6, 4)))
        let wallRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        let boxRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        var tree = ModelerPart(name: "Tree", body: boxRef)
        tree.plant = PlantSpec(kind: .broadleaf, seed: 2, wind: wind)
        let parts = ModelerPartTree([ModelerPart(name: "Wall", body: wallRef), tree])
        let bodies = [wallRef: wall, boxRef: box]
        let assembly = ModelerAssembly(loose: nil, tree: parts) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let lit = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        var modeled = ModeledSolid(body: boxRef)
        modeled.partTree = parts
        return (lit, tree.id, modeled.plants)
    }

    @Test func theTreeMovesAndTheWallAndTheFootDoNot() throws {
        let (mesh, tree, plants) = try Self.wallAndTree()
        #expect(plants.keys.contains(tree))
        // At the clock's start the model is exactly as made.
        let still = mesh.swaying(plants, seconds: 0)
        #expect(still.positions == mesh.positions)
        // Over a few seconds of breeze (a copy's own id sets where in its
        // gusts it is, so any one moment may be a lull).
        var crown: Float = 0, wall: Float = 0, foot: Float = 0
        let lowest = mesh.positions.map(\.y).min() ?? 0
        for seconds in [0.4, 1.1, 1.9, 2.6, 3.4] {
            let moved = mesh.swaying(plants, seconds: seconds)
            #expect(moved.shapeKey != mesh.shapeKey)
            for t in 0..<mesh.triangleCount {
                let s = Int(mesh.surfaceOfTriangle[t])
                let part = s < mesh.surfaceParts.count ? mesh.surfaceParts[s] : nil
                for k in 0..<3 {
                    let i = t * 3 + k
                    let d = simd_length(moved.positions[i] - mesh.positions[i])
                    if part == tree {
                        if mesh.positions[i].y < lowest + 0.02 { foot = max(foot, d) }
                        crown = max(crown, d)
                    } else {
                        wall = max(wall, d)
                    }
                }
            }
        }
        #expect(crown > 0.02, "crown \(crown)")
        #expect(wall == 0, "wall \(wall)")
        #expect(foot < 0.001, "foot \(foot)")
    }

    @Test func aStillTreeStaysStill() throws {
        let (mesh, _, plants) = try Self.wallAndTree(wind: 0)
        #expect(mesh.swaying(plants, seconds: 2).positions == mesh.positions)
    }

    /// The oak against the sky, in the sun, at `seconds`.
    static func frame(_ seconds: Double) throws -> PlantRenderTests.Luma {
        let spec = PlantSpec(kind: .broadleaf, seed: 3)
        var lit = try #require(PlantRenderTests.plant(spec, size: Vec3(6, 7.5, 5.5)))
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000000A") ?? UUID()
        lit.surfaceParts = Array(repeating: id, count: lit.surfaceNames.count)
        let moved = lit.swaying([id: spec], seconds: seconds)
        var s = LitScene(camera: LitCamera(position: Vec3(0, 3.5, 11), target: Vec3(0, 4.2, 0), fieldOfView: 50),
                         lights: [.sun(from: Vec3(-0.4, 0.8, 0.5), colorHex: "#FFF1DC", intensity: 1.5)],
                         solids: [PlantRenderTests.standing("Oak", size: Vec3(6, 7.5, 5.5), at: .zero)],
                         air: LitAir(density: 0, dust: 0), ambient: 0,
                         environment: LitEnvironment(.overcast, intensity: 0.6))
        s.lens = LitLens(bloom: 0, flare: 0)
        let (l, image) = try PlantRenderTests.render(s, CGSize(width: 240, height: 180), samples: 8, meshes: ["Oak": moved])
        PlantRenderTests.save(image, "sway-\(Int(seconds * 1000))")
        return l
    }

    static func difference(_ a: PlantRenderTests.Luma, _ b: PlantRenderTests.Luma) -> Double {
        zip(a.values, b.values).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) } / Double(max(a.values.count, 1))
    }

    @Test func twoFramesHalfASecondApartDiffer() throws {
        // The bar, measured on 2026-12-21: before sway two frames of a
        // played garden were the same picture except for the trace's own
        // grain (the same frame traced twice). Half a second of breeze must
        // move the crown by well over that grain.
        let a = try Self.frame(0.2), again = try Self.frame(0.2), b = try Self.frame(0.7)
        let grain = Self.difference(a, again), moved = Self.difference(a, b)
        print("[sway] frames half a second apart differ \(moved) against grain \(grain)")
        #expect(moved > 0.004, "moved \(moved)")
        #expect(moved > grain * 3 + 0.002, "moved \(moved) grain \(grain)")
    }

    @Test func aPlayedDocumentsTreeMovesFromMomentToMoment() throws {
        // The whole way a person gets it: a model layer with a tree part, in
        // a document lit by a real light, drawn at two moments of its clock.
        var wall = ModelerBody()
        try wall.run([.draw(.rectangle(center: Vec3(0, 0, -2), width: 4, height: 0.2), on: nil),
                      .pushPull(.last, by: 2.5, newFace: false)])
        var box = ModelerBody()
        try box.run(PlantSpec.boxSteps(at: Vec3(2.5, 0, 0), size: Vec3(3, 4.5, 3)))
        let wallRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        let boxRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        var tree = ModelerPart(name: "Tree", body: boxRef)
        tree.plant = PlantSpec(kind: .broadleaf, seed: 4, wind: 0.6)
        let parts = ModelerPartTree([ModelerPart(name: "Wall", body: wallRef), tree])
        let bodies = [wallRef: wall, boxRef: box]
        let assembly = ModelerAssembly(loose: nil, tree: parts) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let store = ImageStore()
        let ref = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: ref)
        let poster = store.register(ModelRenderTests.solid(200, 200, red: 0, green: 1, blue: 0))
        var content = ModelContent(asset: ref, materials: made.materials)
        var modeled = ModeledSolid(body: boxRef)
        modeled.partTree = parts
        content.modeled = modeled
        let layer = Layer.model(content, poster: poster, name: "Garden", frame: CGRect(x: 280, y: 120, width: 400, height: 300))
        let document = RealLightDocumentTests.document(kind: .spot, angle: 180, altitude: 35, piece: layer, haze: 0)
        #expect(document.light?.isDressed == true)
        func at(_ ms: Int) throws -> LightTransportMeasureTests.Shot {
            var shown = document
            shown.light = document.light?.shown(atMS: ms, cycleMS: 10_000)
            return try RealLightSolidDocumentTests.shot(shown, store: store)
        }
        let a = try at(300), again = try at(300), b = try at(800)
        func difference(_ x: LightTransportMeasureTests.Shot, _ y: LightTransportMeasureTests.Shot) -> Double {
            zip(x.linear, y.linear).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) } / Double(max(x.linear.count, 1))
        }
        let grain = difference(a, again), moved = difference(a, b)
        print("[sway] a played document: \(moved) against grain \(grain)")
        #expect(moved > grain * 2 + 0.0005, "moved \(moved) grain \(grain)")
    }

    /// Writes the reel's frames: `PHOTONZ_PLANT_REEL=<dir>` (and
    /// `PHOTONZ_PLANT_REEL_FRAMES`, 96 unsaid, at 24 a second). A held shot
    /// low on a lawn, a birch and an oak against a low sun, tall grass in
    /// front, all in a fresh breeze.
    @Test func reelFrames() throws {
        guard let dir = ProcessInfo.processInfo.environment["PHOTONZ_PLANT_REEL"] else { return }
        let count = Int(ProcessInfo.processInfo.environment["PHOTONZ_PLANT_REEL_FRAMES"] ?? "") ?? 96
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        struct Planted { var name: String; var spec: PlantSpec; var size: Vec3; var at: Vec3; var mesh: LitMesh; var id: UUID }
        var planted: [Planted] = []
        func add(_ name: String, _ spec: PlantSpec, _ size: Vec3, at: Vec3) throws {
            var m = try #require(PlantRenderTests.plant(spec, size: size))
            let id = UUID()
            m.surfaceParts = Array(repeating: id, count: m.surfaceNames.count)
            planted.append(Planted(name: name, spec: spec, size: size, at: at, mesh: m, id: id))
        }
        try add("Lawn", PlantSpec(kind: .lawn, seed: 2, wind: 0.6), Vec3(30, 0.08, 22), at: Vec3(0, 0, -8))
        try add("Birch", PlantSpec(kind: .birch, seed: 5, wind: 0.6), Vec3(3.2, 8.5, 3.2), at: Vec3(1.6, 0, -6))
        try add("Oak", PlantSpec(kind: .broadleaf, seed: 7, wind: 0.6), Vec3(6.5, 7.5, 6), at: Vec3(-4.2, 0, -8))
        try add("Grass", PlantSpec(kind: .tallGrass, seed: 3, wind: 0.6), Vec3(1.1, 1.0, 1.1), at: Vec3(-0.9, 0, 0.6))
        try add("Grass 2", PlantSpec(kind: .tallGrass, seed: 8, wind: 0.6), Vec3(0.9, 0.85, 0.9), at: Vec3(1.3, 0, 1.2))
        let lt = try #require(LightTransport())
        var q = LightTransport.Quality.export
        q.samples = Int(ProcessInfo.processInfo.environment["PHOTONZ_PLANT_REEL_SAMPLES"] ?? "") ?? 48
        q.bounces = 2
        for f in 0..<count {
            let seconds = Double(f) / 24 + 0.5
            var meshes: [String: LitMesh] = [:]
            var solids: [LitSolid] = []
            for p in planted {
                meshes[p.name] = p.mesh.swaying([p.id: p.spec], seconds: seconds)
                solids.append(PlantRenderTests.standing(p.name, size: p.size, at: p.at))
            }
            solids.append(.box(size: Vec3(80, 0.1, 80), at: Vec3(0, -0.05, 0),
                               material: LitMaterial(colorHex: "#4A5530", roughness: 0.95), name: "Ground"))
            var scene = LitScene(camera: LitCamera(position: Vec3(0.3, 1.05, 5.5), target: Vec3(-0.6, 3.4, -6), fieldOfView: 50),
                                 lights: [.sun(from: Vec3(0.35, 0.32, -1), colorHex: "#FFE0B0", intensity: 2.0)],
                                 solids: solids, air: LitAir(density: 0, dust: 0), ambient: 0,
                                 environment: LitEnvironment(.overcast, intensity: 0.45))
            scene.lens = LitLens(bloom: 0.15, flare: 0)
            let frame = try #require(lt.render(scene, size: CGSize(width: 960, height: 540), quality: q, meshes: meshes))
            let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "f%03d.png", f))
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, frame.image, nil)
            CGImageDestinationFinalize(dest)
        }
    }
}
