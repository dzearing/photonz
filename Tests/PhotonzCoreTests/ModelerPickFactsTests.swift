import Foundation
import Testing
@testable import PhotonzCore

/// What the panel says about the pick while modelling (`ModelerPickFacts`):
/// a face by a human name (Top, Front, Front 2, none for a slanted face) with
/// its size, an edge with its length, nothing picked with the model's size;
/// and a size typed in becomes push-pull steps, the same steps an agent's
/// model_solid takes.
struct ModelerPickFactsTests {

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    /// A box `w` along x, `d` along z, `h` up, standing on the ground at the origin.
    static func box(_ w: Double = 5, _ d: Double = 4, _ h: Double = 2.6) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([
            .draw(.rectangle(center: Vec3(w / 2, 0, d / 2), width: w, height: d), on: nil),
            .pushPull(.last, by: h, newFace: false),
        ])
        return body
    }

    /// A small house: a five sided profile on the z = 0 wall pulled 4 m deep,
    /// so it has two slanted roof faces meeting at a level ridge.
    static func house() throws -> ModelerBody {
        var body = ModelerBody()
        let profile = [Vec3(0, 0, 0), Vec3(5, 0, 0), Vec3(5, 2.6, 0), Vec3(2.5, 4, 0), Vec3(0, 2.6, 0)]
        let wall = try body.draw(.polygon(profile), on: .plane(ModelerPlane(origin: .zero, normal: Vec3(0, 0, -1),
                                                                             u: Vec3(1, 0, 0))))
        try body.run([.pushPull(.id(wall), by: 4, newFace: false)])
        return body
    }

    static func face(named name: String, in body: ModelerBody) throws -> Int {
        try #require(ModelerPickFacts.faceNames(body).first { $0.value == name }?.key)
    }

    // MARK: Names

    @Test("A box's six faces are named by the way they look: Top, Bottom, Front, Back, Left, Right")
    func aBoxsFacesHaveSideNames() throws {
        let names = ModelerPickFacts.faceNames(try Self.box())
        #expect(Set(names.values) == ["Top", "Bottom", "Front", "Back", "Left", "Right"])
        // Front is the side the Front view looks at: facing +z.
        let body = try Self.box()
        let front = try Self.face(named: "Front", in: body)
        guard case .plane(let p)? = body.faces[front]?.surface else { Issue.record("not flat"); return }
        #expect(Self.near(p.normal.z, 1))
        // An agent's read of the body (model_solid's answer) carries the
        // same names, so it can find "Front" as a person does.
        #expect(Set(ModelerRead(body).faces.compactMap(\.name)) == ["Top", "Bottom", "Front", "Back", "Left", "Right"])
    }

    @Test("Two faces looking the same way are numbered, and a slanted face has no name")
    func repeatsAreNumberedAndSlantsAreNameless() throws {
        // A step on the top: a rectangle on half of it pulled up makes a
        // second face looking up.
        var body = try Self.box()
        let top = try Self.face(named: "Top", in: body)
        try body.run([
            .draw(.rectangle(center: Vec3(1, 2.6, 2), width: 1, height: 1), on: .id(top)),
            .pushPull(.last, by: 1, newFace: false),
        ])
        let names = ModelerPickFacts.faceNames(body)
        #expect(names.values.contains("Top"))
        #expect(names.values.contains("Top 2"))
        #expect(names.values.filter { $0 == "Top" }.count == 1)

        let house = try Self.house()
        let houseNames = ModelerPickFacts.faceNames(house)
        // Seven faces: two walls, front, back, floor, and two roof slopes
        // with no name.
        #expect(house.faces.count == 7)
        #expect(houseNames.count == 5)
    }

    // MARK: Facts

    @Test("A picked face says its name, width, height and area; a slanted one its slope")
    func aFaceSaysItsSize() throws {
        let body = try Self.box()
        let front = try Self.face(named: "Front", in: body)
        guard case .face(let facts) = ModelerPickFacts.facts(of: .face(front), in: body) else {
            Issue.record("not a face"); return
        }
        #expect(facts.name == "Front")
        #expect(Self.near(facts.width, 5))
        #expect(Self.near(facts.height, 2.6))
        #expect(Self.near(facts.area, 13))
        #expect(facts.slope == nil)

        let house = try Self.house()
        let named = Set(ModelerPickFacts.faceNames(house).keys)
        let roof = try #require(house.faces.keys.sorted().first { !named.contains($0) })
        guard case .face(let roofFacts) = ModelerPickFacts.facts(of: .face(roof), in: house) else {
            Issue.record("not a face"); return
        }
        #expect(roofFacts.name == nil)
        let slope = try #require(roofFacts.slope)
        #expect(Self.near(slope, atan(1.4 / 2.5) * 180 / .pi, 1e-4))
    }

    @Test("A picked edge says its length and ends; the ridge of a roof is called Ridge")
    func anEdgeSaysItsLength() throws {
        let house = try Self.house()
        let ridge = try #require(house.edges.first { _, e in
            let a = house.vertices[e.start]?.position, b = house.vertices[e.end]?.position
            return a.map { Self.near($0.y, 4) } == true && b.map { Self.near($0.y, 4) } == true
        }?.key)
        guard case .edge(let facts) = ModelerPickFacts.facts(of: .edge(ridge), in: house) else {
            Issue.record("not an edge"); return
        }
        #expect(facts.name == "Ridge")
        #expect(Self.near(facts.length, 4))

        // A box's edge between Top and Front is named by the two.
        let body = try Self.box()
        let top = try Self.face(named: "Top", in: body), front = try Self.face(named: "Front", in: body)
        let shared = try #require(ModelerPickFacts.edges(of: top, in: body).first {
            ModelerPickFacts.edges(of: front, in: body).contains($0)
        })
        guard case .edge(let boxEdge) = ModelerPickFacts.facts(of: .edge(shared), in: body) else {
            Issue.record("not an edge"); return
        }
        #expect(boxEdge.name == "Top and Front")
        #expect(Self.near(boxEdge.length, 5))
        // Its ends read red, green, blue: along, across, up.
        #expect(Set([ModelerPickFacts.endsText(boxEdge)]).isSubset(of: ["0, 4, 2.6 → 5, 4, 2.6 m", "5, 4, 2.6 → 0, 4, 2.6 m"]))
        #expect(ModelerPickFacts.areaText(13) == "13 m²")
        #expect(ModelerPickFacts.slopeText(29.25) == "29°")
    }

    @Test("Nothing picked: the model's width, depth and height, and how many faces")
    func nothingPickedSaysTheModel() throws {
        guard case .model(let facts) = ModelerPickFacts.facts(of: nil, in: try Self.box()) else {
            Issue.record("not the model"); return
        }
        #expect(facts.faces == 6)
        #expect(Self.near(facts.width, 5))
        #expect(Self.near(facts.depth, 4))
        #expect(Self.near(facts.height, 2.6))
    }

    // MARK: Typing a size

    @Test("Typing a face's width pushes the face beside it, and the box keeps six faces")
    func typingAFaceWidthPushesItsNeighbour() throws {
        var body = try Self.box()
        let front = try Self.face(named: "Front", in: body)
        let steps = try #require(ModelerPickFacts.steps(setting: .width, to: 6, of: .face(front), in: body))
        #expect(steps.allSatisfy { if case .pushPull = $0 { true } else { false } })
        try body.run(steps)
        guard case .face(let facts) = ModelerPickFacts.facts(of: .face(front), in: body) else {
            Issue.record("front gone"); return
        }
        #expect(Self.near(facts.width, 6))
        #expect(Self.near(facts.height, 2.6))
        #expect(body.faces.count == 6)
        #expect(body.check().isEmpty)
    }

    @Test("Typing a face's height, an edge's length, or the model's depth lands the size typed")
    func typingSizesLands() throws {
        var body = try Self.box()
        let front = try Self.face(named: "Front", in: body)
        try body.run(try #require(ModelerPickFacts.steps(setting: .height, to: 3, of: .face(front), in: body)))
        guard case .model(let afterHeight) = ModelerPickFacts.facts(of: nil, in: body) else { return }
        #expect(Self.near(afterHeight.height, 3))

        let top = try Self.face(named: "Top", in: body)
        let edge = try #require(ModelerPickFacts.edges(of: top, in: body).min())
        let before = body
        try body.run(try #require(ModelerPickFacts.steps(setting: .length, to: 7, of: .edge(edge), in: body)))
        let followed = try #require(ModelerPickFacts.following(.edge(edge), from: before, to: body))
        guard case .edge(let edgeFacts) = ModelerPickFacts.facts(of: followed, in: body) else {
            Issue.record("edge gone"); return
        }
        #expect(Self.near(edgeFacts.length, 7))

        try body.run(try #require(ModelerPickFacts.steps(setting: .depth, to: 2, of: nil, in: body)))
        guard case .model(let model) = ModelerPickFacts.facts(of: nil, in: body) else { return }
        #expect(Self.near(model.depth, 2))
        #expect(body.check().isEmpty)
    }

    @Test("A size that cannot be reached by a push, or that is not a size, gives no steps")
    func anUnreachableSizeGivesNoSteps() throws {
        let body = try Self.box()
        let front = try Self.face(named: "Front", in: body)
        // Zero and below: nothing to push to.
        #expect(ModelerPickFacts.steps(setting: .width, to: 0, of: .face(front), in: body) == nil)
        #expect(ModelerPickFacts.steps(setting: .width, to: -2, of: .face(front), in: body) == nil)
        // The size it already is: nothing to do.
        #expect(ModelerPickFacts.steps(setting: .width, to: 5, of: .face(front), in: body) == nil)
        // A face has no length; the model has no length.
        #expect(ModelerPickFacts.steps(setting: .length, to: 3, of: .face(front), in: body) == nil)
        #expect(ModelerPickFacts.steps(setting: .length, to: 3, of: nil, in: body) == nil)
    }

    @Test("Every straight edge of a box typed to a new length is still the pick afterwards, at that length")
    func theTypedEdgeStaysPicked() throws {
        // The kernel makes some stretched edges again under a new number, so
        // the pick follows the edge along its line rather than its number.
        let start = try Self.box()
        for id in start.edges.keys.sorted() {
            var body = start
            let steps = try #require(ModelerPickFacts.steps(setting: .length, to: 7, of: .edge(id), in: body))
            try body.run(steps)
            let followed = try #require(ModelerPickFacts.following(.edge(id), from: start, to: body), "edge \(id)")
            guard case .edge(let facts) = ModelerPickFacts.facts(of: followed, in: body) else {
                Issue.record("edge \(id) not followed"); continue
            }
            #expect(Self.near(facts.length, 7), "edge \(id)")
        }
        // A face that keeps its number is simply itself.
        var body = start
        let front = try Self.face(named: "Front", in: body)
        try body.run(try #require(ModelerPickFacts.steps(setting: .width, to: 6, of: .face(front), in: body)))
        #expect(ModelerPickFacts.following(.face(front), from: start, to: body) == .face(front))
    }

    @Test("A model made only of a ball, turned or sculpted, has a size to read", arguments: [ModelerStartShape.sphere.steps(), ModelerStart.clay.steps])
    func aBallAloneReadsAsAModel(steps: [ModelerStep]) throws {
        var body = ModelerBody()
        try body.run(steps)
        guard case .model(let facts) = ModelerPickFacts.facts(of: ModelerPick?.none, in: body) else {
            Issue.record("not the model"); return
        }
        #expect(facts.faces == 0 && facts.pieces == 1 && !facts.isEmpty)
        #expect(abs(facts.width - 2) < 0.03 && abs(facts.height - 2) < 0.03 && abs(facts.depth - 2) < 0.03)
    }

    @Test("A model made only of a smooth object is not empty: it has a size and something to dress")
    func aSmoothObjectAloneReadsAsAModel() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 4, height: 2), on: nil), .pushPull(.last, by: 1, newFace: false),
                      .smooth(.last)])
        guard case .model(let facts) = ModelerPickFacts.facts(of: ModelerPick?.none, in: body) else {
            Issue.record("not the model"); return
        }
        #expect(facts.faces == 0 && facts.smooth == 1 && !facts.isEmpty)
        #expect(facts.width > 1 && facts.height > 0.5)
        #expect(ModelerPickFacts.ModelFacts(faces: 0, width: 0, depth: 0, height: 0).isEmpty)
    }
}
