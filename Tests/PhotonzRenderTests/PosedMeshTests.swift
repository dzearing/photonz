import Foundation
import simd
import Testing
@testable import PhotonzCore
@testable import PhotonzRender

/// A model whose parts move is posed from one reading of its file. Until
/// 2026-12-19 every frame read the file again and kept what it read until the
/// whole export ended: a 58 second film of a car of 277 parts passed 36 GB.
@Suite("A moving model's mesh", .serialized)
struct PosedMeshTests {
    static func pose(move: Vec3 = .zero, degrees: Double = 0, size: Double = 1, opacity: Double = 1) -> ModelerPartPose {
        .made(move: move, degrees: degrees, size: size, opacity: opacity, pivot: ModelerPartPivot(point: Vec3(0.1, 0, 0.2)))
    }

    /// `count` balls in a row, each a part; the model file and the parts.
    static func row(_ count: Int, sides: Int = 24) throws -> (data: Data, fileExtension: String, parts: [ModelerPart]) {
        var bodies: [ModelRef: ModelerBody] = [:], parts: [ModelerPart] = []
        for i in 0..<count {
            let ref = ModelRef(fileExtension: "pzsolid")
            var body = ModelerBody()
            let ring = (0..<sides).map { k -> Vec3 in
                let a = 2 * Double.pi * Double(k) / Double(sides)
                return Vec3(Double(i) * 1.5 + 0.5 * cos(a), 0, 0.5 * sin(a))
            }
            try body.run([.draw(.polygon(ring), on: nil), .pushPull(.last, by: 1, newFace: false)])
            bodies[ref] = body
            parts.append(ModelerPart(name: "Part \(i)", body: ref))
        }
        let assembly = ModelerAssembly(loose: nil, tree: ModelerPartTree(parts)) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#E8E2D8"))
        return (made.data, made.fileExtension, parts)
    }

    @Test("Posed from one reading, it is the mesh the file read again gives")
    func posedOnceIsTheSame() throws {
        let (data, ext, parts) = try Self.row(4)
        let posable = try #require(LitMesh.Posable(modelData: data, fileExtension: ext))
        let poses = [parts[0].id: Self.pose(move: Vec3(0.2, 0.7, -0.1), degrees: 35),
                     parts[1].id: Self.pose(opacity: 0), parts[3].id: Self.pose(size: 0.5, opacity: 0.4)]
        let read = try #require(LitMesh.make(modelData: data, fileExtension: ext, posed: poses))
        let posed = posable.posed(poses)
        #expect(posed.triangleCount == read.triangleCount)
        #expect(posed.extent == read.extent)
        #expect(posed.partOpacities == read.partOpacities)
        for i in 0..<min(posed.positions.count, read.positions.count) {
            #expect(simd_distance(posed.positions[i], read.positions[i]) < 1e-5)
            #expect(simd_distance(posed.normals[i], read.normals[i]) < 1e-4)
        }
        for t in 0..<min(posed.triangleCount, read.triangleCount) {
            #expect(posed.surfaceNames[Int(posed.surfaceOfTriangle[t])] == read.surfaceNames[Int(read.surfaceOfTriangle[t])])
            #expect(posed.surfaceParts[Int(posed.surfaceOfTriangle[t])] == read.surfaceParts[Int(read.surfaceOfTriangle[t])])
        }
        let gone = posable.posed(Dictionary(uniqueKeysWithValues: parts.map { ($0.id, Self.pose(opacity: 0)) }))
        #expect(gone.triangleCount == 0 && gone.extent == read.extent)
    }

    /// The tracer keeps a mesh it has been given by its `shapeKey`, which
    /// reads a hundred corners: one small part of a big model moving was
    /// taken for the mesh it already had.
    @Test("One small part moving makes another mesh")
    func everyMoveIsSeen() throws {
        let (data, ext, parts) = try Self.row(40)
        let posable = try #require(LitMesh.Posable(modelData: data, fileExtension: ext))
        for part in parts {
            let a = posable.posed([part.id: Self.pose(move: Vec3(0, 0.1, 0))])
            let b = posable.posed([part.id: Self.pose(move: Vec3(0, 0.2, 0))])
            #expect(a.shapeKey != b.shapeKey, "\(part.name) moved and nobody would see it")
        }
    }

    @Test("A long run of frames holds a few of them, not all")
    func framesAreLetGo() throws {
        let (data, ext, parts) = try Self.row(30, sides: 200)
        let memo = RealLightMemo()
        let model = UUID()
        func frame(_ i: Int) {
            let poses = [parts[i % 30].id: Self.pose(move: Vec3(0, Double(i) * 0.01, 0))]
            let mesh = memo.posedMesh(of: model, data: data, fileExtension: ext, poses: poses, reshaped: [:], key: i)
            #expect((mesh?.triangleCount ?? 0) > 20_000)
        }
        // One pool round it all, as an export's one long job is.
        autoreleasepool {
            for i in 0..<36 { frame(i) }
            let grew = ImageStoreModelTests.growth(under: 60) { round in for i in 0..<24 { frame(36 + round * 24 + i) } }
            #expect(grew < 60, "24 frames more took \(grew) MB more")
        }
        #expect(memo.trianglesKept <= RealLightMemo.mostTriangles)
    }
}

/// A reading of the whole process's memory, so it is taken where the
/// stopwatch suites are, with nothing else drawing in the process: beside
/// the other light suites it read their frames as its own (40 MB against a
/// limit of 18, 2026-12-24).
@Suite("What a moving model's frames leave behind", .serialized)
struct PosedMeshMemoryPerfTests {
    /// The graphics chip's copy of each frame's mesh goes with the frame: an
    /// export's one long job held every one of them, 119 GB of a car film.
    @Test("Frame after frame of a moving model is not held on the graphics chip")
    func tracedFramesAreLetGo() throws {
        let (data, ext, parts) = try PosedMeshTests.row(30, sides: 200)
        let store = ImageStore(), ref = ModelRef(fileExtension: ext)
        store.register(model: data, as: ref)
        let poster = store.register(ModelRenderTests.solid(30, 15, red: 0.5, green: 0.5, blue: 0.5))
        let renderer = DocumentRenderer(compositing: .sRGB, forStills: true)
        renderer.finishesRealLight = false
        func frame(_ i: Int) {
            var content = ModelContent(asset: ref, materials: [])
            var modeled = ModeledSolid(body: parts[0].body ?? ref, colorHex: "#E8E2D8")
            modeled.parts = parts
            modeled.shownPoses = [parts[i % 30].id: PosedMeshTests.pose(move: Vec3(0, 0.1 + Double(i) * 0.01, 0))]
            content.modeled = modeled
            let layer = Layer.model(content, poster: poster, name: "Model", frame: RealLightFadeTests.frame)
            _ = renderer.render(RealLightFadeTests.room([layer]), store: store)
        }
        autoreleasepool {
            for i in 0..<3 { frame(i) }
            // The meshes kept on purpose are let go before each reading.
            RealLightMemo.shared.letGo()
            let grew = ImageStoreModelTests.growth(under: 18) { round in
                for i in 0..<12 { frame(3 + round * 12 + i) }
                RealLightMemo.shared.letGo()
            }
            #expect(grew < 18, "12 frames more took \(grew) MB more")
        }
    }
}
