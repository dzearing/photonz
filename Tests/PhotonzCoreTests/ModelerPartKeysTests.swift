import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Parts of a model keyed on their own (task
/// `animate-inside-a-3d-model-on-the-timeline-parts`): a door swings on its
/// hinge, a roof group lifts, and nothing else in the house moves.
@Suite("Modeler: parts keyed on the timeline")
struct ModelerPartKeysTests {

    /// A house of four rows: Floor, Door (in Ground Floor) and Roof Slab in a
    /// Roof group.
    struct House {
        var modeled: ModeledSolid
        let floor: UUID, door: UUID, roofGroup: UUID, roofSlab: UUID
    }

    static func house() -> House {
        let floor = ModelerPart(name: "Floor", body: ModelRef(fileExtension: "pzsolid"))
        var door = ModelerPart(name: "Door", body: ModelRef(fileExtension: "pzsolid"))
        // The door is 1 m wide and 2 m tall in the wall's plane z = 2,
        // hinged on its left edge at x = -1.
        door.pivot = ModelerPartPivot.hinge(from: Vec3(-1, 0, 2), to: Vec3(-1, 2, 2))
        let slab = ModelerPart(name: "Roof Slab", body: ModelRef(fileExtension: "pzsolid"))
        let roof = ModelerPart(group: "Roof", children: [slab])
        let ground = ModelerPart(group: "Ground Floor", children: [door, floor])
        var modeled = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"))
        modeled.partTree = ModelerPartTree([roof, ground])
        return House(modeled: modeled, floor: floor.id, door: door.id, roofGroup: roof.id, roofSlab: slab.id)
    }

    @Test("A door keyed 0 to 90 degrees over a second turns on its hinge edge, which never moves")
    func doorOnItsHinge() throws {
        var h = Self.house()
        h.modeled.settingPartKeys(h.door, .turn, [(0, 0, .linear), (1000, 90, nil)])
        let hingeLow = Vec3(-1, 0, 2), hingeHigh = Vec3(-1, 2, 2), farEdge = Vec3(0, 1, 2)
        for ms in [0, 250, 500, 750, 1000] {
            let pose = try #require(ms == 0 ? .identity : h.modeled.partPoses(atMS: ms, cycleMS: 1000)[h.door])
            // Measured: the hinge edge moves under 1 mm at every frame.
            #expect((pose.apply(hingeLow) - hingeLow).length < 0.001)
            #expect((pose.apply(hingeHigh) - hingeHigh).length < 0.001)
            // The far edge stays a metre from the hinge, at its height.
            let far = pose.apply(farEdge)
            #expect(abs((far - Vec3(-1, 1, 2)).length - 1) < 1e-9)
            #expect(abs(far.y - 1) < 1e-9)
        }
        // Linear: half way at half a second, all the way at one.
        let half = try #require(h.modeled.partPoses(atMS: 500, cycleMS: 1000)[h.door]).apply(farEdge)
        let s = sqrt(0.5)
        #expect((half - Vec3(-1 + s, 1, 2 - s)).length < 1e-6)
        // Anticlockwise seen from above: +x swings to -z.
        let open = try #require(h.modeled.partPoses(atMS: 1000, cycleMS: 1000)[h.door]).apply(farEdge)
        #expect((open - Vec3(-1, 1, 1)).length < 1e-9)
    }

    @Test("Keying the door moves nothing else in the house")
    func nothingElseMoves() {
        var h = Self.house()
        h.modeled.settingPartKey(h.door, .turn, atMS: 0, value: 0)
        h.modeled.settingPartKey(h.door, .turn, atMS: 1000, value: 90)
        for ms in [0, 500, 1000, 2000] {
            let poses = h.modeled.partPoses(atMS: ms, cycleMS: 1000)
            #expect(poses[h.floor] == nil)
            #expect(poses[h.roofSlab] == nil)
        }
        // Before its first key and after its last it holds.
        #expect(h.modeled.partPoses(atMS: 0, cycleMS: 1000).isEmpty)
        #expect(h.modeled.partPoses(atMS: 5000, cycleMS: 1000)[h.door] != nil)
    }

    @Test("A group keyed to lift a metre carries every part inside it")
    func groupCarriesItsParts() throws {
        var h = Self.house()
        h.modeled.settingPartKeys(h.roofGroup, .moveY, [(0, 0, .linear), (1000, 1, nil)])
        let half = try #require(h.modeled.partPoses(atMS: 500, cycleMS: 1000)[h.roofSlab])
        #expect((half.apply(Vec3(3, 5, 1)) - Vec3(3, 5.5, 1)).length < 1e-9)
        let up = try #require(h.modeled.partPoses(atMS: 1000, cycleMS: 1000)[h.roofSlab])
        #expect((up.apply(Vec3(3, 5, 1)) - Vec3(3, 6, 1)).length < 1e-9)
        #expect(h.modeled.partPoses(atMS: 1000, cycleMS: 1000)[h.door] == nil)
    }

    @Test("A part's own keys come first, then its group's")
    func ownThenGroup() throws {
        var h = Self.house()
        let ground = try #require(h.modeled.partTree.parent(of: h.door)?.id)
        h.modeled.settingPartKey(h.door, .turn, atMS: 0, value: 90)
        h.modeled.settingPartKey(ground, .moveX, atMS: 0, value: 10)
        let pose = try #require(h.modeled.partPoses(atMS: 0, cycleMS: 1000)[h.door])
        // Turned on its own hinge, then the whole floor slid 10 m along x.
        #expect((pose.apply(Vec3(0, 1, 2)) - Vec3(9, 1, 1)).length < 1e-9)
        // The floor moves with its group and does not turn.
        let floor = try #require(h.modeled.partPoses(atMS: 0, cycleMS: 1000)[h.floor])
        #expect((floor.apply(Vec3(1, 0, 1)) - Vec3(11, 0, 1)).length < 1e-9)
    }

    @Test("Size grows about the pivot; opacity of a part and its group multiply")
    func sizeAndOpacity() throws {
        var h = Self.house()
        h.modeled.settingPartKey(h.door, .size, atMS: 0, value: 200)
        h.modeled.settingPartKey(h.door, .opacity, atMS: 0, value: 50)
        let ground = try #require(h.modeled.partTree.parent(of: h.door)?.id)
        h.modeled.settingPartKey(ground, .opacity, atMS: 0, value: 50)
        let pose = try #require(h.modeled.partPoses(atMS: 0, cycleMS: 1000)[h.door])
        #expect((pose.apply(Vec3(-1, 0, 2)) - Vec3(-1, 0, 2)).length < 1e-9)
        #expect((pose.apply(Vec3(0, 1, 2)) - Vec3(1, 2, 2)).length < 1e-9)
        #expect(abs(pose.opacity - 0.25) < 1e-9)
    }

    @Test("A key at the same moment is rewritten; keys come off one at a time or all at once")
    func keysRewrittenAndRemoved() {
        var h = Self.house()
        h.modeled.settingPartKey(h.door, .turn, atMS: 0, value: 0)
        h.modeled.settingPartKey(h.door, .turn, atMS: 1000, value: 90)
        h.modeled.settingPartKey(h.door, .turn, atMS: 1005, value: 80)
        #expect(h.modeled.partMotion(h.door, .turn)?.keyframes.count == 2)
        #expect(h.modeled.partValue(h.door, .turn, atMS: 1000, cycleMS: 1000) == 80)
        #expect(h.modeled.partKeyMoments == [0, 1000])
        #expect(h.modeled.removingPartKeys(h.door, .turn, atMS: 1000) == 1)
        #expect(h.modeled.partMotion(h.door, .turn)?.keyframes.count == 1)
        h.modeled.settingPartKey(h.door, .moveY, atMS: 0, value: 1)
        #expect(h.modeled.removingPartKeys(h.door) == 2)
        #expect(h.modeled.partKeys == nil)
        #expect(h.modeled.partPoses(atMS: 0, cycleMS: 1000).isEmpty)
    }

    @Test("Only values a part can hold are keys")
    func problems() {
        #expect(ModelerPartProperty.opacity.problem(with: 120) != nil)
        #expect(ModelerPartProperty.size.problem(with: 0) != nil)
        #expect(ModelerPartProperty.turn.problem(with: -720) == nil)
        #expect(ModelerPartProperty.moveY.problem(with: .nan) != nil)
        #expect(ModelerPartPivot.hinge(from: Vec3(1, 1, 1), to: Vec3(1, 1, 1)) == nil)
    }

    @Test("The layer drawn at a moment carries its parts' poses; the file never keeps them")
    func layerShownAtAMoment() throws {
        var h = Self.house()
        h.modeled.settingPartKeys(h.door, .turn, [(0, 0, .linear), (1000, 90, nil)])
        var content = ModelContent(asset: ModelRef(fileExtension: "scn"))
        content.modeled = h.modeled
        let layer = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)),
                                name: "House", frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let shown = layer.moved(toMotionTimeMS: 500, cycleMS: 1000)
        let pose = try #require(shown.model?.modeled?.shownPoses?[h.door])
        #expect((pose.apply(Vec3(-1, 0, 2)) - Vec3(-1, 0, 2)).length < 0.001)
        #expect(layer.model?.modeled?.shownPoses == nil)
        // Saved and read back: keys and pivot kept, the drawn poses not.
        let data = try JSONEncoder().encode(shown)
        let back = try JSONDecoder().decode(Layer.self, from: data)
        #expect(back.model?.modeled?.shownPoses == nil)
        #expect(back.model?.modeled?.partKeys == h.modeled.partKeys)
        #expect(back.model?.modeled?.partTree.node(h.door)?.pivot == h.modeled.partTree.node(h.door)?.pivot)
        // A model with no part keys comes back exactly as it was.
        var plain = layer
        plain.model?.modeled?.partKeys = nil
        #expect(plain.moved(toMotionTimeMS: 500, cycleMS: 1000) == plain)
    }

    @Test("A mesh cut per part keeps each part's own corners and surface names")
    func meshSplitPerPart() {
        var mesh = PrimitiveMesh()
        let a = mesh.vertex(SIMD3(0, 0, 0), SIMD3(0, 0, 1), .zero)
        let b = mesh.vertex(SIMD3(1, 0, 0), SIMD3(0, 0, 1), .zero)
        let c = mesh.vertex(SIMD3(0, 1, 0), SIMD3(0, 0, 1), .zero)
        let d = mesh.vertex(SIMD3(5, 5, 5), SIMD3(0, 1, 0), .zero)
        mesh.triangle("Face1", a, b, c)
        mesh.triangle("Face10000002", b, c, d)
        let parts = [ModelerPart(name: "P", body: ModelRef(fileExtension: "pzsolid"))]
        let assembly = ModelerAssembly(loose: nil, tree: ModelerPartTree(parts)) { _ in nil }
        let split = mesh.splitting { assembly.part(ofSurface: $0)?.id }
        #expect(split.count == 2)
        #expect(split[0].key == nil)
        #expect(split[0].mesh.positions.count == 3)
        #expect(split[1].key == parts[0].id)
        #expect(split[1].mesh.surfaces.map(\.name) == ["Face10000002"])
        #expect(split[1].mesh.positions == [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(5, 5, 5)])
        #expect(split[1].mesh.surfaces[0].indices == [0, 1, 2])
        #expect(assembly.part(ofSurface: "Sweep7") == nil)
    }
}
