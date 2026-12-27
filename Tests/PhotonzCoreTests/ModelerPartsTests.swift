import Foundation
@testable import PhotonzCore
import Testing

/// Parts (`ModelerParts.swift`): bodies of their own that never merge, in a
/// tree of groups the Layers list draws, hidden, locked and shown alone.
@Suite("Modeler parts")
struct ModelerPartsTests {

    static func box(at c: Vec3, width: Double = 2, depth: Double = 2, height: Double = 1) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: c, width: width, height: depth), on: nil),
                      .pushPull(.last, by: height, newFace: false)])
        return body
    }

    static func ref() -> ModelRef { ModelRef(fileExtension: ModeledSolid.fileExtension) }

    // MARK: The tree

    @Test("A body put in another's place is so wherever that one stood, and nowhere else")
    func replacing() {
        let (a, b, c) = (ModelRef(fileExtension: "x"), ModelRef(fileExtension: "x"), ModelRef(fileExtension: "x"))
        var solid = ModeledSolid(body: a, colorHex: "#FFFFFF")
        solid.partTree = ModelerPartTree([ModelerPart(name: "One", body: b), ModelerPart(name: "Two", body: a)])
        let now = solid.replacing(a, with: c)
        #expect(now.body == c)
        #expect(now.partTree.all.map(\.body) == [b, c])
        #expect(solid.replacing(c, with: b) == solid)
    }

    @Test func groupingWrapsRowsWhereTheFirstStood() {
        let a = ModelerPart(name: "Floor", body: Self.ref())
        let b = ModelerPart(name: "Wall", body: Self.ref())
        let c = ModelerPart(name: "Roof", body: Self.ref())
        var tree = ModelerPartTree([a, b, c])
        let g = tree.group([c.id, b.id], name: "Upper Floor")
        #expect(g != nil)
        #expect(tree.rows.map(\.name) == ["Floor", "Upper Floor"])
        #expect(tree.node(g!)?.children?.map(\.name) == ["Wall", "Roof"])
        // Ungroup puts them back where the group stood.
        let freed = tree.ungroup(g!)
        #expect(freed == [b.id, c.id])
        #expect(tree.rows.map(\.name) == ["Floor", "Wall", "Roof"])
    }

    @Test func groupingTakesOnlyTheFirstRowsList() {
        let inner = ModelerPart(name: "Door", body: Self.ref())
        let wall = ModelerPart(name: "Wall", body: Self.ref())
        let g = ModelerPart(group: "Ground Floor", children: [inner])
        var tree = ModelerPartTree([g, wall])
        // The wall sits at the top, nearer than the door: the door stays put.
        let made = tree.group([inner.id, wall.id], name: "G")
        #expect(made != nil)
        #expect(tree.node(made!)?.children?.map(\.name) == ["Wall"])
        #expect(tree.parent(of: inner.id)?.name == "Ground Floor")
    }

    @Test func aHiddenGroupHidesWhatIsInIt() {
        let door = ModelerPart(name: "Door", body: Self.ref())
        let g = ModelerPart(group: "Ground Floor", children: [door])
        let roof = ModelerPart(name: "Roof", body: Self.ref())
        var tree = ModelerPartTree([roof, g])
        #expect(tree.shownParts.map(\.name) == ["Roof", "Door"])
        tree.setHidden(g.id, true)
        #expect(!tree.isShown(door.id))
        #expect(tree.shownParts.map(\.name) == ["Roof"])
        tree.setLocked(g.id, true)
        #expect(!tree.isEditable(door.id))
        #expect(tree.isEditable(roof.id))
    }

    @Test func soloShowsOneAloneAndAgainShowsAll() {
        let door = ModelerPart(name: "Door", body: Self.ref())
        let wall = ModelerPart(name: "Wall", body: Self.ref())
        let ground = ModelerPart(group: "Ground Floor", children: [door, wall])
        let roof = ModelerPart(name: "Roof", body: Self.ref())
        var tree = ModelerPartTree([roof, ground])
        tree.solo(ground.id)
        #expect(tree.shownParts.map(\.name) == ["Door", "Wall"])
        #expect(tree.isSolo(ground.id))
        tree.solo(door.id)
        #expect(tree.shownParts.map(\.name) == ["Door"])
        // The group round the door stays shown, so the door is drawn.
        #expect(tree.isShown(door.id))
        tree.solo(door.id)
        #expect(tree.shownParts.map(\.name) == ["Roof", "Door", "Wall"])
    }

    @Test func freshNamesCount() {
        var tree = ModelerPartTree([ModelerPart(name: "Part", body: Self.ref())])
        #expect(tree.freshName("Part") == "Part 2")
        tree.insert(ModelerPart(name: "Part 2", body: Self.ref()))
        #expect(tree.freshName("Part") == "Part 3")
        #expect(tree.freshName("Group") == "Group")
    }

    @Test func componentCopiesShareOneBody() {
        let comp = UUID()
        var a = ModelerPart(name: "Window", body: Self.ref()); a.component = comp
        var b = ModelerPart(name: "Window 2", body: a.body!); b.component = comp
        b.place = ModelerPartPlace(offset: Vec3(3, 0, 0))
        let other = ModelerPart(name: "Door", body: Self.ref())
        var tree = ModelerPartTree([a, b, other])
        let changed = Self.ref()
        tree.setComponentBody(comp, to: changed)
        #expect(tree.copies(of: comp).allSatisfy { $0.body == changed })
        #expect(tree.node(other.id)?.body != changed)
    }

    @Test func aPlaceTurnsThenMoves() {
        let place = ModelerPartPlace(offset: Vec3(10, 0, 0), turn: 90)
        let p = place.apply(Vec3(1, 0, 0))
        // A quarter turn anticlockwise seen from above takes +x to -z.
        #expect(abs(p.x - 10) < 1e-9 && abs(p.z + 1) < 1e-9)
    }

    @Test func theTreeSurvivesAKeepAndARead() throws {
        var solid = ModeledSolid(body: Self.ref())
        var tree = ModelerPartTree([ModelerPart(name: "Floor", body: Self.ref())])
        _ = tree.group([tree.rows[0].id], name: "Ground Floor")
        solid.partTree = tree
        let data = try JSONEncoder().encode(solid)
        let back = try JSONDecoder().decode(ModeledSolid.self, from: data)
        #expect(back.partTree == tree)
        // A model with no parts writes none.
        let plain = try JSONEncoder().encode(ModeledSolid(body: Self.ref()))
        #expect(!(String(data: plain, encoding: .utf8) ?? "").contains("parts"))
    }

    // MARK: Bodies apart and together

    @Test func touchingPartsPlacedTogetherNeverMerge() throws {
        // A floor and a wall standing on it: two closed solids, touching.
        let floor = try Self.box(at: Vec3(0, 0, 0), width: 4, depth: 4, height: 0.2)
        let wall = try Self.box(at: Vec3(0, 0.2, -1.9), width: 4, depth: 0.2, height: 2.5)
        let both = ModelerBody.placed([floor, wall])
        #expect(both.faces.count == floor.faces.count + wall.faces.count)
        #expect(both.vertices.count == floor.vertices.count + wall.vertices.count)
        #expect(both.check().isEmpty)
        let pieces = both.components()
        #expect(pieces.count == 2 && pieces.allSatisfy { $0.closed })
        #expect(abs(both.volume() - (floor.volume() + wall.volume())) < 1e-9)
        // New work on the placed body never reuses an id.
        var grown = both
        try grown.run([.draw(.rectangle(center: Vec3(6, 0, 0), width: 1, height: 1), on: nil)])
        #expect(grown.faces.count == both.faces.count + 1)
    }

    @Test func takingAPieceTakesTheWholeSolid() throws {
        var body = try Self.box(at: Vec3(0, 0, 0))
        let away = try Self.box(at: Vec3(5, 0, 0))
        body = body.placing(away)
        // A corner of the far box picks it.
        let corner = try #require(body.vertices.first { $0.value.position.x > 3 }?.key)
        let split = try #require(body.takingPieces(of: [.vertex(corner)]))
        #expect(split.taken.faces.count == 6 && split.left.faces.count == 6)
        #expect(split.taken.check().isEmpty && split.left.check().isEmpty)
        #expect(split.taken.components().allSatisfy { $0.closed })
        let lo = try #require(split.taken.bounds()).0
        #expect(abs(lo.x - 4) < 1e-9)
        #expect(abs(split.left.volume() - 4) < 1e-9 && abs(split.taken.volume() - 4) < 1e-9)
    }

    @Test func movingAWholePartKeepsItSound() throws {
        var body = try Self.box(at: Vec3(0, 0, 0))
        try body.moveWhole(.move(Vec3(0, 0.1, 0)))
        #expect(body.check().isEmpty)
        let lo = try #require(body.bounds()).0
        #expect(abs(lo.y - 0.1) < 1e-9)
        try body.moveWhole(.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 30))
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - 4) < 1e-9)
    }
}

@Suite("Modeler parts assembled")
struct ModelerAssemblyTests {
    @Test("A part picked whole is lit whole, whatever it is made of: a sculpt has no faces to name")
    func aPickedPartIsLitWhole() throws {
        let faces = try ModelerPartsTests.box(at: Vec3(0, 0, 0))
        var clay = ModelerBody()
        clay.sculpts = [1: ModelerSculpt(skeleton: nil, detail: 0.05, mesh: try SculptMesh.ball(at: Vec3(0, 3, 0), radius: 0.5, detail: 0.1))]
        let faceRef = ModelerPartsTests.ref(), clayRef = ModelerPartsTests.ref()
        let base = ModelerPart(name: "Base", body: faceRef), head = ModelerPart(name: "Head", body: clayRef)
        let bodies = [faceRef: faces, clayRef: clay]
        let all = ModelerAssembly(loose: nil, tree: ModelerPartTree([base, head])) { bodies[$0] }
        let names = all.body.mesh().surfaces.map(\.name)
        func lit(_ parts: Set<UUID>) -> Set<String> { ModelerAssembly.surfaces(names, ofParts: all.numbers(of: parts)) }
        let picked = lit([head.id])
        #expect(picked.count == 1 && picked.allSatisfy { $0.hasPrefix("Sculpt") })
        #expect(lit([base.id]).count == 6)
        #expect(lit([base.id, head.id]) == Set(names))
        #expect(lit([]).isEmpty)
    }

    @Test func everyFaceNamesItsPart() throws {
        let loose = try ModelerPartsTests.box(at: Vec3(0, 0, 0))
        let wall = try ModelerPartsTests.box(at: Vec3(0, 1, 0), height: 2)
        let roof = try ModelerPartsTests.box(at: Vec3(0, 3, 0), height: 0.5)
        let wallRef = ModelerPartsTests.ref(), roofRef = ModelerPartsTests.ref()
        let w = ModelerPart(name: "Wall", body: wallRef)
        let r = ModelerPart(name: "Roof", body: roofRef)
        var tree = ModelerPartTree([r, w])
        let bodies = [wallRef: wall, roofRef: roof]
        let all = ModelerAssembly(loose: loose, tree: tree) { bodies[$0] }
        #expect(all.body.faces.count == 18)
        #expect(all.body.components().count == 3 && all.body.components().allSatisfy { $0.closed })
        let owners = Set(all.body.faces.keys.map { all.part(owning: $0)?.name ?? "loose" })
        #expect(owners == ["loose", "Wall", "Roof"])
        // The part being worked on is left out; a hidden one is not drawn.
        let round = ModelerAssembly(loose: loose, tree: tree, leavingOut: w.id) { bodies[$0] }
        #expect(round.body.faces.count == 12)
        tree.setHidden(r.id, true)
        let shown = ModelerAssembly(loose: loose, tree: tree) { bodies[$0] }
        #expect(Set(shown.body.faces.keys.map { shown.part(owning: $0)?.name ?? "loose" }) == ["loose", "Wall"])
        // The loose body growing never renames a part's faces.
        var bigger = loose
        try bigger.run([.draw(.rectangle(center: Vec3(9, 0, 0), width: 1, height: 1), on: nil)])
        let again = ModelerAssembly(loose: bigger, tree: tree) { bodies[$0] }
        let wallFaces = { (a: ModelerAssembly) in Set(a.body.faces.keys.filter { a.part(owning: $0)?.name == "Wall" }) }
        #expect(wallFaces(again) == wallFaces(shown))
    }

    @Test func aCopyStandsWhereItsPlaceSays() throws {
        let window = try ModelerPartsTests.box(at: Vec3(0, 0, 0), width: 1, depth: 0.1, height: 1)
        let ref = ModelerPartsTests.ref()
        let comp = UUID()
        var a = ModelerPart(name: "Window", body: ref); a.component = comp
        var b = ModelerPart(name: "Window 2", body: ref); b.component = comp
        b.place = ModelerPartPlace(offset: Vec3(3, 0, 0), turn: 90)
        let all = ModelerAssembly(loose: nil, tree: ModelerPartTree([a, b])) { $0 == ref ? window : nil }
        #expect(all.body.components().count == 2)
        let (lo, hi) = try #require(all.body.bounds())
        #expect(abs(lo.x + 0.5) < 1e-9 && abs(hi.x - 3.05) < 1e-9)
        // And back: the copy's body as it stands, unplaced, is the shared one.
        let standing = try window.placed(at: b.place)
        let back = try standing.unplaced(from: b.place)
        let (l2, h2) = try #require(back.bounds())
        let (l1, h1) = try #require(window.bounds())
        #expect((l2 - l1).length < 1e-9 && (h2 - h1).length < 1e-9)
    }
}

@Suite("model_solid parts")
struct AgentModelerPartsTests {
    static func call(_ json: String) throws -> AgentModelerCall {
        let request = try AgentTools.request(tool: "model_solid", arguments: try AgentJSON.parse(Data(json.utf8))).get()
        guard case .modelSolid(_, let call) = request else { throw AgentToolError("not model_solid") }
        return call
    }

    @Test func aPartAndItsGroupAreRead() throws {
        let c = try Self.call(#"{"part": "Wall North", "group": "Ground Floor", "steps": [{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 4, "height": 0.2}]}"#)
        #expect(c.part == "Wall North")
        #expect(c.group == "Ground Floor")
        let loose = try Self.call(#"{"steps": [{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 1, "height": 1}]}"#)
        #expect(loose.part == nil && loose.group == nil)
    }

    @Test func aGroupWithoutAPartIsRefused() {
        #expect(throws: (any Error).self) {
            _ = try Self.call(#"{"group": "Roof", "steps": [{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 1, "height": 1}]}"#)
        }
    }
}

@Suite("Modeler parts grouping inside a group")
struct ModelerPartsNestedGroupTests {
    @Test func twoPartsInAGroupGroupTogether() {
        let floor = ModelerPart(name: "Floor", body: ModelerPartsTests.ref())
        let north = ModelerPart(name: "Wall North", body: ModelerPartsTests.ref())
        let east = ModelerPart(name: "Wall East", body: ModelerPartsTests.ref())
        let slab = ModelerPart(name: "Roof Slab", body: ModelerPartsTests.ref())
        var tree = ModelerPartTree([ModelerPart(group: "Roof", children: [slab]),
                                    ModelerPart(group: "Ground Floor", children: [east, north, floor])])
        let g = tree.group([north.id, east.id], name: "Group")
        #expect(tree.node(g!)?.children?.map(\.name) == ["Wall East", "Wall North"])
        #expect(tree.node(named: "Ground Floor")?.children?.map(\.name) == ["Group", "Floor"])
    }

    /// A part's rounded edges are drawn round in the model's picture and file,
    /// and a piece taken out keeps its own (the first frame of a wooden box
    /// with every edge rounded came out sharp, 2026-12-20).
    @Test func aPartKeepsItsRoundedEdgesWhenTheModelIsDrawn() throws {
        var box = try ModelerPartsTests.box(at: .zero)
        try box.run([.soften(.all, ModelerSoftening(.round, size: 0.1))])
        let plain = try ModelerPartsTests.box(at: Vec3(5, 0, 0))
        let together = ModelerBody.placed([plain, box])
        #expect(together.softenings?.count == box.softenings?.count)
        #expect(abs(together.volume(detail: .coarse) - box.volume(detail: .coarse) - plain.volume(detail: .coarse)) < 1e-6)
    }

    @Test func aPieceTakenOutKeepsItsRoundedEdgesAndLeavesNone() throws {
        var box = try ModelerPartsTests.box(at: .zero)
        try box.run([.soften(.all, ModelerSoftening(.round, size: 0.1))])
        let both = ModelerBody.placed([box, try ModelerPartsTests.box(at: Vec3(5, 0, 0))])
        let face = box.faces.keys.min() ?? 0
        let split = try #require(both.takingPieces(of: [ModelerPick.face(face)]))
        let (left, taken) = split
        #expect(taken.softenings?.count == box.softenings?.count)
        #expect(left.softenings?.isEmpty != false)
    }
}
