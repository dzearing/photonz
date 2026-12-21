import Foundation
import Testing
@testable import PhotonzCore

/// What Properties offers for each kind of pick while modelling
/// (`ModelerPickPanel.swift`): which sizes can really be typed, how a part or
/// a smooth body takes a size or a place, and the actions under the values.
struct ModelerPickPanelTests {

    typealias Facts = ModelerPickFacts

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    static func cylinder(_ r: Double = 1, _ h: Double = 2) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: .zero, radius: r), on: nil), .pushPull(.last, by: h, newFace: false)])
        return body
    }

    static func smooth() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 4, height: 3), on: nil), .pushPull(.last, by: 2, newFace: false),
                      .smooth(.last)])
        return body
    }

    // MARK: Which sizes can be typed

    @Test("A box's face takes a width and a height, its edges a length, the box all three")
    func aBoxTakesEverySize() throws {
        let body = try ModelerPickFactsTests.box()
        for id in body.faces.keys { #expect(Facts.sizable(.face(id), in: body) == [.width, .height]) }
        for id in body.edges.keys { #expect(Facts.sizable(.edge(id), in: body) == [.length]) }
        #expect(Facts.sizable(nil, in: body) == [.width, .depth, .height])
    }

    @Test("A round face, a circle's rim and a disc's width cannot be typed, so they are plain text; the height can")
    func roundThingsReadAsText() throws {
        let body = try Self.cylinder()
        for (id, face) in body.faces {
            if case .cylinder = face.surface { #expect(Facts.sizable(.face(id), in: body).isEmpty) }
            if case .plane = face.surface { #expect(Facts.sizable(.face(id), in: body).isEmpty) }
        }
        for (id, edge) in body.edges {
            if case .arc = edge.curve { #expect(Facts.sizable(.edge(id), in: body).isEmpty) }
        }
        #expect(Facts.sizable(nil, in: body) == [.height])
    }

    @Test("Every size said to be typeable lands exactly, grown and shrunk, on a box, a house and a box pushed into steps")
    func whatIsOfferedLands() throws {
        var stepped = try ModelerPickFactsTests.box()
        let top = try ModelerPickFactsTests.face(named: "Top", in: stepped)
        try stepped.run([.draw(.rectangle(center: Vec3(1, 2.6, 2), width: 1, height: 1), on: .id(top)),
                         .pushPull(.last, by: 1, newFace: false)])
        var offered = 0
        for body in [try ModelerPickFactsTests.box(), try ModelerPickFactsTests.house(), stepped] {
            let picks: [ModelerPick?] = [nil] + body.faces.keys.sorted().map { .face($0) } + body.edges.keys.sorted().map { .edge($0) }
            for pick in picks {
                for size in Facts.sizable(pick, in: body) {
                    let was = try #require(Facts.reading(size, of: pick, in: body))
                    var landed = false
                    for share in [1.05, 0.95] {
                        guard let steps = Facts.steps(setting: size, to: was * share, of: pick, in: body) else { continue }
                        var next = body
                        try next.run(steps)
                        #expect(next.check().isEmpty)
                        let now = pick.flatMap { Facts.following($0, from: body, to: next) }
                        let read = try #require(Facts.reading(size, of: now, in: next))
                        #expect(Self.near(read, was * share), "\(String(describing: pick)) \(size)")
                        landed = true
                    }
                    #expect(landed)
                    offered += 1
                }
            }
        }
        #expect(offered > 60)
    }

    @Test("A roof's slanted edge takes a new length: its far end moves along it")
    func aSlantedEdgeTakesALength() throws {
        let house = try ModelerPickFactsTests.house()
        let slanted = house.edges.keys.sorted().filter { id in
            guard let e = house.edges[id] else { return false }
            let d = house.position(e.end) - house.position(e.start)
            return abs(d.x) > 0.1 && abs(d.y) > 0.1
        }
        #expect(slanted.count == 4)
        for id in slanted { #expect(Facts.sizable(.edge(id), in: house) == [.length], "edge \(id)") }
    }

    @Test("A wall pushed in under its roof leaves the house as wide, so typing a smaller width is refused, not done wrong")
    func aSizeThatWouldNotLandIsRefused() throws {
        let house = try ModelerPickFactsTests.house()
        for share in [0.9, 0.95] {
            guard let steps = Facts.steps(setting: .width, to: 5 * share, of: nil, in: house) else { continue }
            var next = house
            try next.run(steps)
            #expect(Self.near(try #require(Facts.reading(.width, of: nil, in: next)), 5 * share))
        }
    }

    // MARK: A part's size and place

    @Test("A part's place is its middle along the two ground lines and how far its underside is off the ground")
    func aPartsPlace() throws {
        var body = try ModelerPickFactsTests.box()
        try body.moveWhole(.move(Vec3(1, 0.5, -3)))
        let box = try #require(body.bounds())
        #expect(Self.near(ModelerBoxValue.x.read(box), 3.5))
        #expect(Self.near(ModelerBoxValue.y.read(box), -1))
        #expect(Self.near(ModelerBoxValue.offGround.read(box), 0.5))
        #expect(Self.near(ModelerBoxValue.width.read(box), 5))
        #expect(Self.near(ModelerBoxValue.depth.read(box), 4))
        #expect(Self.near(ModelerBoxValue.height.read(box), 2.6))
    }

    @Test("Typing any size or place of a part changes that value alone")
    func typingAPartsValueChangesItAlone() throws {
        let body = try ModelerPickFactsTests.box()
        let box = try #require(body.bounds())
        #expect(ModelerBoxValue.settable([body], box: box) == Set(ModelerBoxValue.allCases))
        for value in ModelerBoxValue.allCases {
            let motion = try #require(value.motion(to: 1.25, box: box, bodies: [body]))
            var next = body
            try next.moveWhole(motion)
            let now = try #require(next.bounds())
            for other in ModelerBoxValue.allCases {
                #expect(Self.near(other.read(now), other == value ? 1.25 : other.read(box)), "\(value) then \(other)")
            }
            #expect(next.check().isEmpty)
        }
    }

    @Test("A part with circles in it keeps its proportions when a width is typed, and stands where it stood")
    func aRoundPartKeepsItsProportions() throws {
        let body = try Self.cylinder(1, 2)
        let box = try #require(body.bounds())
        let motion = try #require(ModelerBoxValue.width.motion(to: 3, box: box, bodies: [body]))
        var next = body
        try next.moveWhole(motion)
        let now = try #require(next.bounds())
        #expect(Self.near(ModelerBoxValue.width.read(now), 3))
        // Its circle is read off a run of points, a hair inside the true one.
        #expect(Self.near(ModelerBoxValue.depth.read(now), 3, 1e-3))
        #expect(Self.near(ModelerBoxValue.height.read(now), 3))
        #expect(Self.near(ModelerBoxValue.offGround.read(now), 0))
        // Its height runs along its own axis, so that stretches alone.
        let taller = try #require(ModelerBoxValue.height.motion(to: 5, box: box, bodies: [body]))
        var tall = body
        try tall.moveWhole(taller)
        #expect(Self.near(ModelerBoxValue.width.read(try #require(tall.bounds())), 2))
    }

    @Test("A size of nothing, or the value it already is, moves nothing; copies of a component only move")
    func whatAPartCannotTake() throws {
        let body = try ModelerPickFactsTests.box()
        let box = try #require(body.bounds())
        #expect(ModelerBoxValue.width.motion(to: 0, box: box, bodies: [body]) == nil)
        #expect(ModelerBoxValue.width.motion(to: -1, box: box, bodies: [body]) == nil)
        #expect(ModelerBoxValue.width.motion(to: 5, box: box, bodies: [body]) == nil)
        #expect(ModelerBoxValue.x.motion(to: .nan, box: box, bodies: [body]) == nil)
        #expect(ModelerBoxValue.settable([body], box: box, holdsCopies: true) == [.x, .y, .offGround])
        // A flat sheet has no height to stretch.
        let flat = (Vec3(0, 0, 0), Vec3(2, 0, 1))
        #expect(!ModelerBoxValue.settable([], box: flat).contains(.height))
    }

    @Test("A box's corner cannot be typed away from its faces, so its place is plain text")
    func aPointMovesOnlyWhereNothingBends() throws {
        let body = try ModelerPickFactsTests.box()
        let corner = try #require(body.vertices.keys.min())
        for place in ModelerBoxValue.places {
            let now = place.read((body.position(corner), body.position(corner)))
            #expect(Facts.pointSteps(place, to: now + 0.2, of: corner, in: body) == nil)
        }
        #expect(Facts.pointSteps(.width, to: 2, of: corner, in: body) == nil)
    }

    // MARK: A smooth body

    @Test("A picked smooth body says how smooth it is and how big, and takes a typed size")
    func aSmoothBodySaysItself() throws {
        var session = ModelerSession(body: try Self.smooth())
        let id = try #require(session.body.cages?.keys.first)
        // Alone in the model it is what the panel is about, picked or not.
        #expect(session.smoothFacts?.picked == nil)
        session.setCagePick(ModelerCagePick(cage: id, faces: [0]))
        let facts = try #require(session.smoothFacts)
        #expect(facts.level == 2 && facts.finalLevel == 3)
        #expect(facts.picked == "1 face")
        let was = ModelerBoxValue.width.read((facts.low, facts.high))
        let step = try #require(session.smoothSizeStep(.width, to: was * 2))
        var next = session.body
        try next.run([step])
        let now = try #require(next.bounds())
        #expect(Self.near(ModelerBoxValue.width.read(now), was * 2, 1e-4))
        #expect(Self.near(ModelerBoxValue.height.read(now), facts.high.y - facts.low.y, 1e-4))
        #expect(Self.near(ModelerBoxValue.offGround.read(now), facts.low.y, 1e-4))
        #expect(session.smoothSizeStep(.width, to: 0) == nil)
        // A solid beside it, and nothing picked: the panel is the model's.
        var both = session.body
        try both.run([.draw(.rectangle(center: Vec3(9, 0, 0), width: 1, height: 1), on: nil), .pushPull(.last, by: 1, newFace: false)])
        #expect(ModelerSession(body: both).smoothFacts == nil)
    }

    @Test("Smoothness moves the final picture with it, and 0 is flat sides in both")
    func smoothnessCarriesTheFinalPicture() {
        #expect(ModelerCage.levels(smoothness: 3, from: (view: 2, render: 3)) == (view: 3, render: 4))
        #expect(ModelerCage.levels(smoothness: 4, from: (view: 2, render: 3)) == (view: 4, render: 4))
        #expect(ModelerCage.levels(smoothness: 0, from: (view: 2, render: 3)) == (view: 0, render: 0))
        #expect(ModelerCage.levels(smoothness: 2, from: (view: 0, render: 0)) == (view: 2, render: 3))
        #expect(ModelerCage.levels(smoothness: 1, from: (view: 2, render: 2)) == (view: 1, render: 1))
        #expect(ModelerCage.levels(smoothness: 9, from: (view: 2, render: 3)) == (view: 4, render: 4))
    }

    // MARK: The actions

    @Test("Each pick offers the two or three things people do to it")
    func eachPickHasItsActions() throws {
        #expect(ModelerPickAction.edge(softened: false, softens: true) == [.divide, .round])
        #expect(ModelerPickAction.edge(softened: true, softens: true) == [.divide, .makeSharp])
        #expect(ModelerPickAction.edge(softened: false, softens: false) == [.divide])
        #expect(ModelerPickAction.face(isFlat: true) == [.pushPull, .offset])
        #expect(ModelerPickAction.face(isFlat: false).isEmpty)
        #expect(ModelerPickAction.part(isGroup: false, hinged: false, isComponent: false) == [.editPart, .setHinge, .makeComponent])
        #expect(ModelerPickAction.part(isGroup: true, hinged: true, isComponent: true) == [.editPart, .moveHinge, .makeUnique])
        var pick = ModelerCagePick(cage: 1, faces: [0])
        #expect(ModelerPickAction.smooth(pick) == [.extrude, .inset, .loopCut])
        pick = ModelerCagePick(cage: 1, edges: [ModelerCage.EdgeKey(0, 1)])
        #expect(ModelerPickAction.smooth(pick) == [.loopCut, .slide, .crease])
        pick = ModelerCagePick(cage: 1, points: [0, 1])
        #expect(ModelerPickAction.smooth(pick) == [.merge, .dissolve])
        pick = ModelerCagePick(cage: 1, points: [0])
        #expect(ModelerPickAction.smooth(pick) == [.crease, .dissolve])
        #expect(ModelerPickAction.smooth(nil).isEmpty)
        for action in ModelerPickAction.allCases {
            #expect(action.title.count <= 16 && !action.title.contains("\u{2014}"))
        }
    }

    // MARK: Push Pull and Offset from a button

    @Test("Push Pull on the picked face starts at once: a typed distance and Return pushes it")
    func pushPullStartsOnThePickedFace() throws {
        let body = try ModelerPickFactsTests.box()
        let top = try ModelerPickFactsTests.face(named: "Top", in: body)
        var session = ModelerSession(body: body)
        let nothing = session.startOnPickedFace(.pushPull)
        #expect(!nothing)
        session.pickExactly([.face(top)])
        let pulling = session.startOnPickedFace(.pushPull)
        #expect(pulling)
        #expect(session.tool == .pushPull)
        for c in "1.4" { _ = session.type(c) }
        let entered = session.enter()
        let steps = try #require(entered)
        var next = body
        try next.run(steps)
        #expect(Self.near(try #require(next.bounds()).1.y, 4))
        // Offset the same way, inside the face.
        let offsetting = session.startOnPickedFace(.offset)
        #expect(offsetting)
        #expect(session.tool == .offset)
        #expect(session.draft != nil)
        // Any other tool is not started on a face this way.
        let drawing = session.startOnPickedFace(.rectangle)
        #expect(!drawing)
    }

    // MARK: Whose finish it is

    @Test("A part's surfaces are the ones in its own block of the model's file")
    func aPartsSurfaces() throws {
        let box = ModelerPart(name: "Wall", body: ModelRef(fileExtension: "pzsolid"))
        let door = ModelerPart(name: "Door", body: ModelRef(fileExtension: "pzsolid"))
        let tree = ModelerPartTree([ModelerPart(group: "House", children: [box, door])])
        let b = ModelerAssembly.block
        let names = ["Face4", "Face\(b + 4)", "Face\(b * 2 + 4)", "Cage\(b * 2 + 9)", "Rim"]
        #expect(tree.surfaces(of: [door.id], in: names) == ["Face\(b * 2 + 4)", "Cage\(b * 2 + 9)"])
        #expect(tree.surfaces(of: tree.rows.map(\.id), in: names).count == 3)
        #expect(tree.heading(of: [door.id]) == ModelerPartHeading(kind: "Part", title: "Part: Door", note: nil))
        #expect(tree.heading(of: [tree.rows[0].id]) == ModelerPartHeading(kind: "Group", title: "Group: House", note: "2 parts"))
        #expect(tree.heading(of: [door.id, box.id]) == ModelerPartHeading(kind: "Parts", title: "Parts", note: "2 picked"))
        #expect(tree.heading(of: []) == nil)
        // The face picked inside an open part, as the file names it.
        #expect(tree.surface("Face", 4, in: door.id) == "Face\(b * 2 + 4)")
        #expect(tree.surface("Face", 4, in: nil) == "Face4")
    }

    // MARK: A size read off the drawn model

    @Test("The drawn model says how big it is, and how big each of its parts is, cuts and all")
    func boxesOfTheDrawnModel() throws {
        let door = UUID(), wall = UUID(), hidden = UUID()
        let outline = SolidOutline(pieces: [
            .init(points: [Vec3(-1, 0, -1), Vec3(1, 1, 1)]),
            .init(part: door, points: [Vec3(2, 0, 0), Vec3(3, 2, 0.2)]),
            .init(part: wall, points: [Vec3(0, 0, 0), Vec3(1, 1, 1)], carrier: .init(r0: Vec3(1, 0, 0), r1: Vec3(0, 1, 0), r2: Vec3(0, 0, 1), t: Vec3(-6, 0, 0))),
        ])
        let whole = try #require(outline.box)
        #expect(whole.0 == Vec3(-6, 0, -1))
        #expect(whole.1 == Vec3(3, 2, 1))
        let one = try #require(outline.box(of: door))
        #expect(one.0 == Vec3(2, 0, 0))
        #expect(one.1 == Vec3(3, 2, 0.2))
        let carried = try #require(outline.box(of: wall))
        #expect(carried.0 == Vec3(-6, 0, 0))
        // Not drawn, so nothing is known of it.
        #expect(outline.box(of: hidden) == nil)
        #expect(SolidOutline(pieces: []).box == nil)
    }

    @Test("A part with cuts is known apart, since measuring one means making it")
    func partsWithCuts() throws {
        var body = ModelerBody()
        #expect(!body.hasCuts)
        body.finishes = [3: ModelerFinish()]
        #expect(body.hasCuts)
        body.finishes = [:]
        #expect(!body.hasCuts)
    }

    // MARK: On what the other tools made

    /// A body to start from, then one more tool on it: rounded, bevelled,
    /// pushed, or left as it is.
    @Test("A size typed on a rounded, bevelled, pushed or blended body lands and leaves it sound, or is plain text",
          arguments: ComboStart.allCases, [nil, ComboTool.pushPull, .round, .bevel])
    func sizesOnOtherToolsResults(_ start: ComboStart, _ tool: ComboTool?) throws {
        var body = try start.body()
        if let tool {
            var rng: ComboRandom?
            guard let step = Combo.step(tool, on: Combo.defaultFace(body), in: body, rng: &rng) else { return }
            guard case .works = Combo.run(step, on: &body, picking: false) else { return }
        }
        let picks: [ModelerPick?] = [nil] + body.faces.keys.sorted().prefix(8).map { .face($0) }
            + body.edges.keys.sorted().prefix(10).map { .edge($0) }
        for pick in picks {
            for size in Facts.sizable(pick, in: body) {
                let was = try #require(Facts.reading(size, of: pick, in: body))
                guard let steps = Facts.steps(setting: size, to: was * 1.05, of: pick, in: body) else { continue }
                var next = body
                for step in steps {
                    if case .wrong(let why) = Combo.run(step, on: &next, picking: false) {
                        Issue.record("\(start) \(String(describing: tool)) \(String(describing: pick)) \(size): \(why)")
                    }
                }
                let now = pick.flatMap { Facts.following($0, from: body, to: next) }
                let read = try #require(Facts.reading(size, of: now, in: next))
                #expect(Self.near(read, was * 1.05, 1e-3), "\(String(describing: pick)) \(size)")
            }
        }
    }

    @Test("A part made of what the other tools leave takes a typed size and place whole", arguments: ComboStart.allCases)
    func partsOfOtherToolsResults(_ start: ComboStart) throws {
        let body = try start.body()
        let box = try #require(body.bounds())
        let settable = ModelerBoxValue.settable([body], box: box)
        #expect(settable.isSuperset(of: ModelerBoxValue.places))
        for value in settable {
            let to = value.read(box) * 1.1 + (value.isSize ? 0 : 0.3)
            let motion = try #require(value.motion(to: to, box: box, bodies: [body]))
            var next = body
            try next.moveWhole(motion)
            #expect(next.check().isEmpty)
            #expect(Self.near(value.read(try #require(next.bounds())), to, 2e-3), "\(start) \(value)")
        }
    }
}
