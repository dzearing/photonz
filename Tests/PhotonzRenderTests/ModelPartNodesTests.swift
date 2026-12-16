import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A model with parts is written a node per part, and the real-light mesh of
/// a keyed part stands where its pose has it while the rest, and the model's
/// middle, stay put (task `animate-inside-a-3d-model-on-the-timeline-parts`).
@Suite("Model file: a node per part, posed")
struct ModelPartNodesTests {

    static func box(_ cx: Double, _ cz: Double, _ size: Double, lift: Double = 0) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(cx, 0, cz), width: size, height: size), on: nil),
                      .pushPull(.last, by: size, newFace: false)])
        if lift != 0 { try body.moveWhole(.move(Vec3(0, lift, 0))) }
        return body
    }

    /// A floor block and a lid part, assembled as the app assembles them.
    static func assembly() throws -> (ModelerAssembly, ModelerPart) {
        let floorRef = ModelRef(fileExtension: "pzsolid"), lidRef = ModelRef(fileExtension: "pzsolid")
        let floor = ModelerPart(name: "Floor", body: floorRef)
        let lid = ModelerPart(name: "Lid", body: lidRef)
        let bodies = [floorRef: try box(0, 0, 2), lidRef: try box(0, 0, 2, lift: 2)]
        let made = ModelerAssembly(loose: nil, tree: ModelerPartTree([floor, lid])) { bodies[$0] }
        return (made, lid)
    }

    @Test("Each part is a node of its own, named for it, keeping its faces' names")
    func nodePerPart() throws {
        let (assembly, lid) = try Self.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID().uuidString).scn")
        defer { try? FileManager.default.removeItem(at: file) }
        try made.data.write(to: file)
        let scene = try SCNScene(url: file, options: nil)
        let parts = scene.rootNode.childNodes.compactMap { PrimitiveModel.part(ofNode: $0.name) }
        #expect(Set(parts) == Set(assembly.parts.map(\.id)))
        let lidNode = try #require(scene.rootNode.childNode(withName: PrimitiveModel.partNodeName(lid.id), recursively: true))
        let names = lidNode.geometry?.materials.compactMap(\.name) ?? []
        #expect(!names.isEmpty)
        #expect(names.allSatisfy { assembly.part(ofSurface: $0)?.id == lid.id })
        #expect(Set(made.materials) == Set(assembly.body.mesh().surfaceNames))
    }

    @Test("The lit mesh of a lifted lid rises; the floor and the model's middle stay put")
    func posedLitMesh() throws {
        let (assembly, lid) = try Self.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let rest = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        let lift = ModelerPartPose.made(move: Vec3(0, 1, 0), degrees: 0, size: 1, opacity: 1,
                                        pivot: ModelerPartPivot(point: .zero))
        let posed = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension, posed: [lid.id: lift]))
        #expect(posed.triangleCount == rest.triangleCount)
        #expect(posed.extent == rest.extent)
        // Rest runs y -2...2 about its middle; the lid's top is now a metre higher.
        let restTop = rest.positions.map(\.y).max() ?? 0, posedTop = posed.positions.map(\.y).max() ?? 0
        let restBottom = rest.positions.map(\.y).min() ?? 0, posedBottom = posed.positions.map(\.y).min() ?? 0
        #expect(abs(posedTop - restTop - 1) < 1e-4)
        #expect(abs(posedBottom - restBottom) < 1e-4)
        // Faded out, it leaves the trace.
        let gone = ModelerPartPose.made(move: .zero, degrees: 0, size: 1, opacity: 0, pivot: ModelerPartPivot(point: .zero))
        let faded = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension, posed: [lid.id: gone]))
        #expect(faded.triangleCount * 2 == rest.triangleCount)
    }

    @Test("A keyed push-pull remakes the lid's node at the keyed height; the floor stays as built")
    func reshapedLitMesh() throws {
        let (assembly, lid) = try Self.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let rest = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        // The lid is a 2 m box sitting on the floor box; its top pushed down to 0.5 m tall.
        let lidBody = try Self.box(0, 0, 2, lift: 2)
        let top = try #require(lidBody.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.999 && p.origin.y > 3.9 }
            return false
        }?.key)
        let face = top + ModelerAssembly.block * 2
        let bodies: [ModelRef: ModelerBody] = [
            try #require(assembly.parts[0].body): try Self.box(0, 0, 2),
            try #require(lid.body): lidBody,
        ]
        let meshes = ModelerShapes.meshes(loose: nil, tree: ModelerPartTree(assembly.parts), shifts: [face: -1.5]) { bodies[$0] }
        let named = Dictionary(uniqueKeysWithValues: meshes.map { ($0.key.map(PrimitiveModel.partNodeName) ?? "Solid", $0.value) })
        #expect(Array(named.keys) == [PrimitiveModel.partNodeName(lid.id)])
        let shaped = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension, posed: [:], reshaped: named))
        // Rest runs y -2...2 about its middle: the top comes down 1.5 m, the bottom stays.
        let restTop = rest.positions.map(\.y).max() ?? 0, shapedTop = shaped.positions.map(\.y).max() ?? 0
        let restBottom = rest.positions.map(\.y).min() ?? 0, shapedBottom = shaped.positions.map(\.y).min() ?? 0
        #expect(abs(restTop - shapedTop - 1.5) < 1e-3)
        #expect(abs(shapedBottom - restBottom) < 1e-4)
    }

    @Test("A model with no parts keyed by push-pull is written a node for its loose body, made again at the keyed height")
    func looseBodyReshaped() throws {
        let loose = try Self.box(0, 0, 2)
        let top = try #require(loose.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.999 }
            return false
        }?.key)
        let assembly = ModelerAssembly(loose: loose, tree: ModelerPartTree()) { _ in nil }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        var modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        modeled.settingShapeKeys(top, .pushPull, built: 2, [(0, 0.5, nil)])
        let shifts = modeled.shapeShifts(atMS: 0, cycleMS: 1000)
        let meshes = ModelerShapes.meshes(loose: loose, tree: modeled.partTree, shifts: shifts) { _ in nil }
        let named = Dictionary(uniqueKeysWithValues: meshes.map { ($0.key.map(PrimitiveModel.partNodeName) ?? PrimitiveModel.looseNodeName, $0.value) })
        #expect(Array(named.keys) == [PrimitiveModel.looseNodeName])
        let rest = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        let shaped = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension, posed: [:], reshaped: named))
        let restSpan = (rest.positions.map(\.y).max() ?? 0) - (rest.positions.map(\.y).min() ?? 0)
        let shapedSpan = (shaped.positions.map(\.y).max() ?? 0) - (shaped.positions.map(\.y).min() ?? 0)
        #expect(abs(restSpan - 2) < 1e-3)
        #expect(abs(shapedSpan - 0.5) < 1e-3)
    }
}
