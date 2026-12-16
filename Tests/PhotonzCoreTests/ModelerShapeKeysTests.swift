import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The numbers that made a model's shape keyed on the timeline (task
/// `animate-inside-a-3d-model-on-the-timeline-parts`, pass 2): a push-pull's
/// distance grows over time, so a wall rises out of its footprint and the
/// solid is made again at every frame.
@Suite("Modeler: shape values keyed on the timeline")
struct ModelerShapeKeysTests {

    static func box(at c: Vec3 = .zero, width: Double = 1, depth: Double = 1, height: Double = 2) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: c, width: width, height: depth), on: nil),
                      .pushPull(.last, by: height, newFace: false)])
        return body
    }

    /// The face looking straight up with the highest middle: a box's top.
    static func top(_ body: ModelerBody) throws -> Int {
        let up = body.faces.compactMap { id, face -> (Int, Double)? in
            guard case .plane(let p) = face.surface, p.normal.y > 0.999 else { return nil }
            return (id, p.origin.y)
        }
        return try #require(up.max { $0.1 < $1.1 }).0
    }

    static func height(_ mesh: PrimitiveMesh) -> Double {
        let ys = mesh.positions.map { Double($0.y) }
        return (ys.max() ?? 0) - (ys.min() ?? 0)
    }

    static func ref() -> ModelRef { ModelRef(fileExtension: ModeledSolid.fileExtension) }

    static func layer(_ modeled: ModeledSolid) -> Layer {
        var content = ModelContent(asset: ModelRef(fileExtension: "scn"))
        content.modeled = modeled
        return Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)),
                           name: "Box", frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test("A push-pulled face reads how far it was pulled")
    func depthOfAPulledFace() throws {
        let body = try Self.box(height: 2)
        let top = try Self.top(body)
        #expect(abs((body.pulledDepth(of: top) ?? -1) - 2) < 1e-9)
        // A face that is not there has none.
        #expect(body.pulledDepth(of: 9999) == nil)
    }

    @Test("A box keyed 0 to 2 m over 2 s is the keyed height, within 1 mm, at ten frames")
    func boxRisesOnItsKeys() throws {
        let body = try Self.box(height: 2)
        let top = try Self.top(body)
        let loose = Self.ref()
        var modeled = ModeledSolid(body: loose)
        modeled.settingShapeKeys(top, .pushPull, built: 2, [(0, 0, .linear), (2000, 2, nil)])
        #expect(modeled.hasShapeKeys)
        for i in 0..<10 {
            let ms = i * 2000 / 9
            let shapes = modeled.shapeShifts(atMS: ms, cycleMS: 2000)
            let meshes = ModelerShapes.meshes(loose: body, tree: modeled.partTree, shifts: shapes) { _ in nil }
            let keyed = 2.0 * Double(ms) / 2000
            if ms == 2000 {
                // At its built size nothing is made again.
                #expect(shapes.isEmpty)
                continue
            }
            let mesh = try #require(meshes[nil])
            #expect(abs(Self.height(mesh) - keyed) < 0.001, "at \(ms) ms the box is \(Self.height(mesh)) m, keyed \(keyed)")
        }
    }

    @Test("A face pushed past its own base stops half a millimetre short, never turning inside out")
    func neverInsideOut() throws {
        let body = try Self.box(height: 2)
        let top = try Self.top(body)
        var modeled = ModeledSolid(body: Self.ref())
        modeled.settingShapeKeys(top, .pushPull, built: 2, [(0, -1, nil)])
        let shifts = modeled.shapeShifts(atMS: 0, cycleMS: 1000)
        let mesh = try #require(ModelerShapes.meshes(loose: body, tree: modeled.partTree, shifts: shifts) { _ in nil }[nil])
        #expect(abs(Self.height(mesh) - ModelerShapeProperty.floor) < 1e-6)
    }

    @Test("A keyed face in a part remakes that part alone, its faces named as the model file names them")
    func partAlone() throws {
        let floor = try Self.box(at: Vec3(0, 0, 0), width: 4, depth: 4, height: 0.2)
        let wall = try Self.box(at: Vec3(0, 0, 0), width: 4, depth: 0.2, height: 2.5)
        let floorRef = Self.ref(), wallRef = Self.ref()
        let floorPart = ModelerPart(name: "Floor", body: floorRef)
        let wallPart = ModelerPart(name: "Wall", body: wallRef)
        var modeled = ModeledSolid(body: Self.ref())
        modeled.partTree = ModelerPartTree([floorPart, wallPart])
        let bodies: (ModelRef) -> ModelerBody? = { $0 == floorRef ? floor : $0 == wallRef ? wall : nil }
        let assembly = ModelerAssembly(loose: nil, tree: modeled.partTree, bodies: bodies)
        // The wall's top, as model_solid's answer names it: in the wall's block.
        let wallTop = try Self.top(wall) + ModelerAssembly.block * 2
        #expect(assembly.part(owning: wallTop)?.id == wallPart.id)
        // Its depth is read on the part's own body: in the whole house the
        // floor slab would stand in the way.
        #expect(abs((wall.pulledDepth(of: try Self.top(wall)) ?? 0) - 2.5) < 1e-9)

        modeled.settingShapeKeys(wallTop, .pushPull, built: 2.5, [(0, 0.5, nil)])
        let meshes = ModelerShapes.meshes(loose: nil, tree: modeled.partTree, shifts: modeled.shapeShifts(atMS: 0, cycleMS: 1000),
                                          bodies: bodies)
        #expect(meshes.count == 1)
        let mesh = try #require(meshes[wallPart.id])
        #expect(abs(Self.height(mesh) - 0.5) < 1e-6)
        // Every surface keeps the name it has in the whole model's file.
        let fileNames = Set(assembly.body.mesh().surfaces.map(\.name))
        #expect(!mesh.surfaces.isEmpty)
        #expect(mesh.surfaces.allSatisfy { fileNames.contains($0.name) })
        #expect(mesh.surfaces.contains { $0.name == "Face\(wallTop)" })
    }

    @Test("Shape keys are kept in the file; what is shown at a moment is not")
    func codable() throws {
        var modeled = ModeledSolid(body: Self.ref())
        modeled.settingShapeKeys(7, .pushPull, built: 2, [(0, 0, nil), (1000, 2, nil)])
        modeled.shownShifts = [7: -1]
        let back = try JSONDecoder().decode(ModeledSolid.self, from: JSONEncoder().encode(modeled))
        #expect(back.shapeKeys == modeled.shapeKeys)
        #expect(back.shownShifts == nil)
        // Taking the keys off leaves none.
        var off = back
        #expect(off.removingShapeKeys(7) == 2)
        #expect(!off.hasShapeKeys)
    }

    @Test("A layer drawn at a moment carries how far each keyed face has moved")
    func shownOnTheLayer() throws {
        var modeled = ModeledSolid(body: Self.ref())
        modeled.settingShapeKeys(5, .pushPull, built: 2, [(0, 0, .linear), (1000, 2, nil)])
        let layer = Self.layer(modeled)
        let half = layer.moved(toMotionTimeMS: 500, cycleMS: 1000)
        #expect(abs((half.model?.modeled?.shownShifts?[5] ?? 0) - (-1)) < 1e-9)
        let built = layer.moved(toMotionTimeMS: 1000, cycleMS: 1000)
        #expect(built.model?.modeled?.shownShifts == nil)
    }

    // MARK: The agent's call

    @Test("key_shape reads a face, a property and its keys")
    func agentParses() throws {
        let args: [String: AgentJSON] = [
            "layer": "L", "face": 12, "property": "pushPull",
            "keys": [["seconds": 0, "value": 0, "curve": "linear"], ["seconds": 2, "value": 2]],
        ]
        guard case .success(.keyShape(_, let call)) = AgentTools.request(tool: "key_shape", arguments: .object(args)) else {
            Issue.record("key_shape did not parse")
            return
        }
        #expect(call.face == 12)
        #expect(call.property == .pushPull)
        #expect(call.keys.map(\.atMS) == [0, 2000])
        #expect(call.keys.map(\.value) == [0, 2])
        // A face is a number; a distance must be one too.
        var bad = args
        bad["face"] = "top"
        guard case .failure = AgentTools.request(tool: "key_shape", arguments: .object(bad)) else {
            Issue.record("a face that is not a number was taken")
            return
        }
    }

    @Test("key_shape lands keys on a modelled layer and answers how far the face was pulled when built")
    func agentLands() throws {
        let body = try Self.box(height: 2)
        let top = try Self.top(body)
        var modeled = ModeledSolid(body: Self.ref())
        modeled.colorHex = ModeledSolid.defaultColor
        let layer = Self.layer(modeled)
        var document = PhotonzDocument(canvasSize: CGSize(width: 640, height: 360), layers: [layer])
        let call = AgentKeyShape(layer: layer.id.uuidString, face: top, property: .pushPull,
                                 keys: [AgentShapeKey(atMS: 0, value: 0, curve: .linear), AgentShapeKey(atMS: 2000, value: 2)])
        let made = try document.agentKeyShape(call, body: { _, _ in body }).get()
        #expect(made.face == top)
        #expect(abs(made.built - 2) < 1e-9)
        #expect(made.keys == 2)
        let kept = try #require(document.layer(id: layer.id)?.model?.modeled)
        #expect(kept.shapeMotion(top, .pushPull)?.keyframes.count == 2)
        // A face the model does not have is refused and nothing changes.
        let before = document
        let missing = AgentKeyShape(layer: layer.id.uuidString, face: 99_999, property: .pushPull,
                                    keys: [AgentShapeKey(atMS: 0, value: 1)])
        guard case .failure = document.agentKeyShape(missing, body: { _, _ in body }) else {
            Issue.record("a missing face was keyed")
            return
        }
        #expect(document == before)
    }
}
