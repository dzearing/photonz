import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import CoreImage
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

    @Test("Under real light a keyed lid wears its keyed colour and its material half dissolved; the floor wears its own")
    func lookedLitMesh() throws {
        let (assembly, lid) = try Self.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let rest = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        let lidSurfaces = rest.surfaces.indices.filter { $0 < rest.surfaceParts.count && rest.surfaceParts[$0] == lid.id }
        let floorSurfaces = rest.surfaces.indices.filter { $0 < rest.surfaceParts.count && rest.surfaceParts[$0] != lid.id }
        #expect(!lidSurfaces.isEmpty && !floorSurfaces.isEmpty)
        // A colour alone: red on the lid.
        let red = rest.looking([lid.id: ModelerPartLook(colorHex: "#FF0000")], base: "#D9D6D0") { _ in nil }
        for i in lidSurfaces { #expect(red.surfaces[i].color.x > 0.9 && red.surfaces[i].color.y < 0.05) }
        for i in floorSurfaces { #expect(red.surfaces[i].color == rest.surfaces[i].color) }
        // Wood half way to glass: half see-through.
        let half = ModelerPartLook(material: .varnishedWood, dissolvingTo: .clearGlass, mix: 0.5)
        let mixed = rest.looking([lid.id: half], base: "#D9D6D0") { _ in nil }
        for i in lidSurfaces { #expect(abs(mixed.surfaces[i].transmission - 0.5) < 0.01) }
        for i in floorSurfaces { #expect(mixed.surfaces[i].transmission == rest.surfaces[i].transmission) }
        // A colour does not repaint a surface wearing a material with its own colour.
        let gold = rest.looking([lid.id: ModelerPartLook(colorHex: "#FF0000")], base: "#D9D6D0") { _ in .gold }
        for i in lidSurfaces { #expect(gold.surfaces[i].color == rest.surfaces[i].color) }
    }

    @Test("On the canvas a keyed lid is drawn in its keyed colour, and given back its own when the key is gone")
    func lookedOnTheCanvas() throws {
        let (assembly, lid) = try Self.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let ref = ModelRef(fileExtension: made.fileExtension)
        let renderer = ModelRenderer()
        func draw(_ looks: [UUID: ModelerPartLook]) throws -> (top: SIMD3<Double>, bottom: SIMD3<Double>) {
            let projection = Projection3D(camera: .default, canvas: CGSize(width: 200, height: 200))
            var shot = ModelRenderer.Shot(region: CGRect(x: 0, y: 0, width: 200, height: 200),
                                          box: CGRect(x: 50, y: 50, width: 100, height: 100),
                                          pixelSize: CGSize(width: 200, height: 200), pose: ModelPose(),
                                          view: ModelView(projection: projection, depth: 0), light: .standard,
                                          screens: [:])
            shot.partLooks = looks
            let image = try #require(renderer.draw(ref, data: made.data, shot: shot))
            // The lid is the top half of the stack, the floor the bottom (Core Image is y-up).
            return (Self.average(image, CGRect(x: 90, y: 120, width: 20, height: 20)),
                    Self.average(image, CGRect(x: 90, y: 60, width: 20, height: 20)))
        }
        let plain = try draw([:])
        let blue = try draw([lid.id: ModelerPartLook(colorHex: "#0033FF")])
        #expect(blue.top.z > blue.top.x + 0.15, "the lid should read blue, read \(blue.top)")
        #expect(abs(blue.bottom.x - plain.bottom.x) < 0.03 && abs(blue.bottom.z - plain.bottom.z) < 0.03)
        let back = try draw([:])
        #expect(abs(back.top.x - plain.top.x) < 0.03 && abs(back.top.z - plain.top.z) < 0.03)
    }

    static func average(_ image: CIImage, _ rect: CGRect) -> SIMD3<Double> {
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var pixel = [UInt8](repeating: 0, count: 4)
        let area = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image.cropped(to: rect),
                                                                kCIInputExtentKey: CIVector(cgRect: rect)])
        guard let out = area?.outputImage else { return .zero }
        context.render(out, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        return SIMD3(Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }
}
