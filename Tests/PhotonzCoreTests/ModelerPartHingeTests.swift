import Foundation
@testable import PhotonzCore
import Testing

/// A model's parts worked from the window (`ModelerPartHinge.swift`): the list
/// of a big model folded to its groups and found by name, and a part given a
/// hinge and swung about it, by the same rule as the agent's key_part.
@Suite("Modeler part hinge and finding")
struct ModelerPartHingeTests {

    static func ref() -> ModelRef { ModelRef(fileExtension: ModeledSolid.fileExtension) }

    /// A car's worth of rows: Body > Doors > Door L > (skin, handle), and
    /// Wheels > four wheels, padded with `extra` loose parts under Chassis.
    static func car(extra: Int = 0) -> (tree: ModelerPartTree, doorL: UUID, skin: UUID) {
        let skin = ModelerPart(name: "Door skin L", body: ref())
        let handle = ModelerPart(name: "Door handle L", body: ref())
        let doorL = ModelerPart(group: "Door L", children: [skin, handle])
        let doorR = ModelerPart(group: "Door R", children: [ModelerPart(name: "Door skin R", body: ref())])
        let doors = ModelerPart(group: "Doors", children: [doorL, doorR])
        let body = ModelerPart(group: "Body", children: [doors, ModelerPart(name: "Bonnet", body: ref())])
        let wheels = ModelerPart(group: "Wheels", children: ["FL", "FR", "RL", "RR"].map { ModelerPart(name: "Wheel \($0)", body: ref()) })
        let chassis = ModelerPart(group: "Chassis", children: (0..<extra).map { ModelerPart(name: "Rail \($0)", body: ref()) })
        return (ModelerPartTree([body, wheels, chassis]), doorL.id, skin.id)
    }

    // MARK: Finding a part

    @Test func aSmallModelOpensWithEveryGroupOpen() {
        let (tree, _, _) = Self.car()
        #expect(tree.all.count < ModelerPartTree.foldsPast)
        #expect(tree.foldedAtFirst.isEmpty)
    }

    @Test func aBigModelOpensFoldedToItsGroupsByName() {
        let (tree, _, _) = Self.car(extra: 300)
        let folded = tree.foldedAtFirst
        // Every group is folded, so the list opens as its top rows alone.
        #expect(folded == Set(tree.all.filter(\.isGroup).map(\.id)))
        #expect(tree.visibleRows(folded: folded).map(\.part.name) == ["Body", "Wheels", "Chassis"])
    }

    @Test func aFilterShowsTheMatchesAndTheGroupsRoundThem() {
        let (tree, doorL, skin) = Self.car(extra: 300)
        let shown = tree.visibleRows(folded: tree.foldedAtFirst, filter: "door l")
        #expect(shown.map(\.part.name) == ["Body", "Doors", "Door L"])
        // Depth is kept so the rows still nest.
        #expect(shown.map(\.depth) == [0, 1, 2])
        #expect(shown.last?.part.id == doorL)
        // A part deeper down is found too, its groups opened to it.
        let deep = tree.visibleRows(folded: tree.foldedAtFirst, filter: "skin l")
        #expect(deep.map(\.part.name) == ["Body", "Doors", "Door L", "Door skin L"])
        #expect(deep.last?.part.id == skin)
    }

    @Test func aFilterIgnoresCaseAndSpacesAroundIt() {
        let (tree, _, _) = Self.car()
        #expect(tree.visibleRows(folded: [], filter: "  WHEEL fl ").map(\.part.name) == ["Wheels", "Wheel FL"])
        #expect(tree.visibleRows(folded: [], filter: "   ").count == tree.all.count)
        #expect(tree.visibleRows(folded: [], filter: "nothing like it").isEmpty)
    }

    @Test func pickingAPartOpensTheGroupsRoundIt() {
        let (tree, _, skin) = Self.car(extra: 300)
        var folded = tree.foldedAtFirst
        folded = tree.opening(folded, toShow: skin)
        let names = tree.visibleRows(folded: folded).map(\.part.name)
        #expect(names.contains("Door skin L"))
        // Only the groups round it opened; Wheels and Chassis stay folded.
        #expect(!names.contains("Wheel FL"))
        #expect(!names.contains("Rail 0"))
    }

    // MARK: A hinge and a swing

    @Test func aHingeIsKeptOnThePartAndSwingStartsShut() throws {
        var (tree, doorL, _) = Self.car()
        let hinge = try #require(ModelerPartPivot.hinge(from: Vec3(1, 0, 0), to: Vec3(1, 1, 0)))
        let set = tree.settingHinge(doorL, hinge)
        #expect(set)
        #expect(tree.node(doorL)?.pivot == hinge)
        #expect(tree.node(doorL)?.swing == nil)
        // A hinge whose two points meet is refused.
        #expect(ModelerPartPivot.hinge(from: Vec3(1, 0, 0), to: Vec3(1, 0, 0)) == nil)
    }

    @Test func swingingTurnsByWhatIsLeftToTheAngleAskedFor() throws {
        var (tree, doorL, _) = Self.car()
        let hinge = try #require(ModelerPartPivot.hinge(from: Vec3(1, 0, 0), to: Vec3(1, 1, 0)))
        tree.settingHinge(doorL, hinge)
        let first = try #require(tree.swingMotion(doorL, to: 40))
        #expect(first == .rotate(centre: Vec3(1, 0, 0), axis: Vec3(0, 1, 0), degrees: 40))
        tree.update(doorL) { $0.swing = 40 }
        // From 40 to 25 is 15 back; to 0 shuts it.
        #expect(tree.swingMotion(doorL, to: 25) == .rotate(centre: Vec3(1, 0, 0), axis: Vec3(0, 1, 0), degrees: -15))
        #expect(tree.swingMotion(doorL, to: 0) == .rotate(centre: Vec3(1, 0, 0), axis: Vec3(0, 1, 0), degrees: -40))
        // Asking for where it already is moves nothing.
        #expect(tree.swingMotion(doorL, to: 40) == nil)
    }

    @Test func noHingeMeansNoSwing() {
        let (tree, doorL, _) = Self.car()
        #expect(tree.swingMotion(doorL, to: 30) == nil)
    }

    /// Same rule as key_part: positive is anticlockwise seen from the to
    /// end, so a door hinged on an upright from the floor up swings a point
    /// in front of it (+x) round towards -z.
    @Test func positiveIsAnticlockwiseSeenFromTheToEnd() throws {
        let hinge = try #require(ModelerPartPivot.hinge(from: .zero, to: Vec3(0, 1, 0)))
        let motion = ModelerMotion.rotate(centre: hinge.point, axis: hinge.axis, degrees: 90)
        let p = motion.apply(Vec3(1, 0, 0))
        #expect((p - Vec3(0, 0, -1)).length < 1e-9)
        // And the keyed pose turns it the same way.
        let pose = ModelerPartPose.made(move: .zero, degrees: 90, size: 1, opacity: 1, pivot: hinge)
        #expect((pose.apply(Vec3(1, 0, 0)) - p).length < 1e-9)
    }

    @Test func aHingeFollowsItsPartWhenThePartMoves() throws {
        let hinge = try #require(ModelerPartPivot.hinge(from: Vec3(1, 0, 0), to: Vec3(1, 1, 0)))
        let moved = hinge.moved(by: .move(Vec3(0, 0, 2)))
        #expect((moved.point - Vec3(1, 0, 2)).length < 1e-9)
        #expect((moved.axis - Vec3(0, 1, 0)).length < 1e-9)
        // Turned a quarter about the world's upright through the origin.
        let turned = hinge.moved(by: .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 90))
        #expect((turned.point - Vec3(0, 0, -1)).length < 1e-9)
        // Its own swing leaves the hinge line where it was.
        let own = hinge.moved(by: .rotate(centre: hinge.point, axis: hinge.axis, degrees: 33))
        #expect((own.point - hinge.point).length < 1e-9)
        #expect((own.axis - hinge.axis).length < 1e-9)
    }

    @Test func aHingeAndSwingSurviveSavingAndOpening() throws {
        var (tree, doorL, _) = Self.car()
        let hinge = try #require(ModelerPartPivot.hinge(from: Vec3(1, 0, 0), to: Vec3(1, 1, 0)))
        tree.settingHinge(doorL, hinge)
        tree.update(doorL) { $0.swing = 42 }
        let back = try JSONDecoder().decode(ModelerPartTree.self, from: JSONEncoder().encode(tree))
        #expect(back.node(doorL)?.pivot == hinge)
        #expect(back.node(doorL)?.swing == 42)
    }

    @Test func aPartWrittenBeforeSwingsExistedStillReads() throws {
        let old = #"{"id":"6F1F0C77-1D6C-4E0B-9B3C-1E2D3F4A5B6C","name":"Door","body":{"id":"7F1F0C77-1D6C-4E0B-9B3C-1E2D3F4A5B6C","fileExtension":"pzsolid"}}"#
        let part = try JSONDecoder().decode(ModelerPart.self, from: Data(old.utf8))
        #expect(part.swing == nil)
        #expect(part.name == "Door")
    }

    // MARK: Picking hinge points

    @Test func aClickNearACornerTakesTheCorner() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        let picker = ModelerPicker(body)
        // Looking straight down near the corner (1, 1, 1) of the top.
        let near = ModelerRay(origin: Vec3(0.97, 10, 0.98), direction: Vec3(0, -1, 0))
        let corner = try #require(ModelerHingePoint.point(along: near, in: picker))
        let corners = body.vertices.values.map(\.position)
        #expect(corners.contains { ($0 - corner).length < 1e-9 })
        // Half way along an edge, the point on the edge.
        let middle = ModelerRay(origin: Vec3(0, 10, 0.99), direction: Vec3(0, -1, 0))
        let onEdge = try #require(ModelerHingePoint.point(along: middle, in: picker))
        #expect(abs(onEdge.x) < 0.05)
        #expect(!corners.contains { ($0 - onEdge).length < 1e-6 })
        // Over nothing, nothing.
        #expect(ModelerHingePoint.point(along: ModelerRay(origin: Vec3(9, 10, 9), direction: Vec3(0, -1, 0)), in: picker) == nil)
    }

    /// A smooth door skin has no edges: a click on it takes the point where
    /// the pointer meets its surface.
    @Test func aClickOnASmoothBodyTakesItsSurface() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false), .smooth(.last)])
        #expect(body.edges.isEmpty)
        let picker = ModelerPicker(body)
        let cages = ModelerCagePicker(body)
        let down = ModelerRay(origin: Vec3(0.1, 10, 0.1), direction: Vec3(0, -1, 0))
        let hit = try #require(ModelerHingePoint.point(along: down, in: picker, cages: cages))
        #expect(abs(hit.x - 0.1) < 1e-6)
        #expect(hit.y > 0.3 && hit.y < 1.01)
        // Without the smooth object's surface it meets nothing.
        #expect(ModelerHingePoint.point(along: down, in: picker) == nil)
    }
}
