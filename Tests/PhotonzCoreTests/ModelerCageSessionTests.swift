import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Shaping a smooth object by hand in the modelling view: Select picks the
/// cage's points, edges and faces (in a pick mode, or an edge else a face),
/// a press on the pick drags it with the surface following, Move, Rotate and
/// Scale take it, and the cage commands (Extrude, Inset, Loop Cut, Crease,
/// Merge, Dissolve, Bridge, Make Smooth) each land as one step.
struct ModelerCageSessionTests {

    /// A session over a body holding one box cage, points at ±1.
    static func session() throws -> (ModelerSession, Int) {
        var body = ModelerBody()
        let id = try body.addCage(.box())
        var s = ModelerSession(body: body)
        s.setTool(.select)
        return (s, id)
    }

    /// A ray from `eye` through `at`.
    static func ray(from eye: Vec3, to at: Vec3) -> ModelerRay {
        ModelerRay(origin: eye, direction: at - eye)
    }

    static let front = Vec3(0, 0, 10)

    /// A ray straight in from the front at `x`, `y`: every one parallel, as
    /// a flat view's are, so a drag measures exactly.
    static func straight(_ x: Double, _ y: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, y, 10), direction: Vec3(0, 0, -1))
    }

    static func face(_ cage: ModelerCage, centredAt c: Vec3) -> Int? {
        cage.faces.indices.first { (cage.centre(of: $0) - c).length < 1e-9 }
    }

    static func point(_ cage: ModelerCage, at p: Vec3) -> Int? {
        cage.points.indices.first { (cage.points[$0] - p).length < 1e-9 }
    }

    // MARK: Picking

    @Test("In face mode a click on the smooth surface picks the cage face it belongs to")
    func picksAFace() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.ray(from: Self.front, to: Vec3(0.1, 0.2, 0)))
        let cage = try #require(s.body.cages?[id])
        let front = try #require(Self.face(cage, centredAt: Vec3(0, 0, 1)))
        #expect(s.cagePick == ModelerCagePick(cage: id, faces: [front]))
        #expect(s.picks.isEmpty)
    }

    @Test("In point mode a click near a front corner picks it; a corner behind the surface is never picked")
    func picksAPoint() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.vertex)
        let eye = Vec3(6, 7, 9)
        s.pick(Self.ray(from: eye, to: Vec3(1, 1, 1)))
        let cage = try #require(s.body.cages?[id])
        let corner = try #require(Self.point(cage, at: Vec3(1, 1, 1)))
        #expect(s.cagePick == ModelerCagePick(cage: id, points: [corner]))
        // The corner straight behind it, seen through the body.
        s.pick(Self.ray(from: eye, to: Vec3(-1, -1, -1)))
        #expect(s.cagePick?.points.contains(try #require(Self.point(cage, at: Vec3(-1, -1, -1)))) != true)
    }

    @Test("In edge mode a click near an edge's middle picks that cage edge")
    func picksAnEdge() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.edge)
        s.pick(Self.ray(from: Vec3(0, 6, 9), to: Vec3(0.2, 1, 1)))
        let cage = try #require(s.body.cages?[id])
        let a = try #require(Self.point(cage, at: Vec3(-1, 1, 1))), b = try #require(Self.point(cage, at: Vec3(1, 1, 1)))
        #expect(s.cagePick == ModelerCagePick(cage: id, edges: [ModelerCage.EdgeKey(a, b)]))
    }

    @Test("With no pick mode a click picks an edge when it is near one, else the face")
    func picksEdgeElseFace() throws {
        var (s, id) = try Self.session()
        s.pick(Self.ray(from: Self.front, to: Vec3(0, 0, 0)))
        #expect(s.cagePick?.faces.count == 1 && s.cagePick?.edges.isEmpty == true)
        s.pick(Self.ray(from: Vec3(0, 6, 9), to: Vec3(0.2, 1, 1)))
        #expect(s.cagePick?.edges.count == 1 && s.cagePick?.faces.isEmpty == true)
        #expect(s.cagePick?.cage == id)
    }

    @Test("Shift adds to the cage pick, Command takes away, and a click on nothing lets it go")
    func changesThePick() throws {
        var (s, _) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.ray(from: Self.front, to: Vec3(0, 0, 0)))
        s.pick(Self.ray(from: Vec3(10, 0, 0), to: Vec3(0, 0, 0)), .add)
        #expect(s.cagePick?.faces.count == 2)
        s.pick(Self.ray(from: Self.front, to: Vec3(0, 0, 0)), .remove)
        #expect(s.cagePick?.faces.count == 1)
        s.pick(Self.ray(from: Vec3(0, 10, 50), to: Vec3(0, 10, 0)))
        #expect(s.cagePick == nil)
    }

    @Test("A box dragged round the front corners picks them in point mode")
    func boxPicksPoints() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.vertex)
        let camera = ModelerCamera(target: .zero, yaw: 0, pitch: 0, distance: 10, fieldOfView: 40)
        let size = CGSize(width: 800, height: 600)
        let tl = try #require(camera.project(Vec3(-1.3, 1.3, 1), in: size))
        let br = try #require(camera.project(Vec3(1.3, -1.3, 1), in: size))
        s.pickBox(from: tl, to: br, camera: camera, size: size, .replace, over: [])
        // Four in front, four behind them in the same place on screen: a
        // window picks what lies wholly inside, in front or behind.
        #expect(s.cagePick?.cage == id)
        #expect(s.cagePick?.points.count == 8)
    }

    // MARK: Dragging

    @Test("A press on a picked face and a drag moves its points on the plane facing the eye, as one step")
    func dragsAFace() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.straight(0, 0))
        s.move(Self.straight(0, 0), at: CGPoint(x: 100, y: 100))
        #expect(s.pressesSomething)
        let got1 = s.press(Self.straight(0, 0), at: CGPoint(x: 100, y: 100))
        #expect(got1 == nil)
        s.drag(Self.straight(0.5, 0.25), at: CGPoint(x: 140, y: 90))
        // The surface follows while it is dragged.
        let cage = try #require(s.body.cages?[id])
        let front = try #require(Self.face(cage, centredAt: Vec3(0, 0, 1)))
        let live = try #require(s.preview?.cages?[id])
        #expect((live.centre(of: front) - Vec3(0.5, 0.25, 1)).length < 1e-6)
        let got2 = s.release(Self.straight(0.5, 0.25), at: CGPoint(x: 140, y: 90))
        let steps = try #require(got2)
        #expect(steps.count == 1)
        guard case .cage(let cid, .transform(let pts, _, _, .move(let d)))? = steps.first else {
            Issue.record("not a cage move: \(steps)")
            return
        }
        #expect(cid == id && pts.count == 4)
        #expect((d - Vec3(0.5, 0.25, 0)).length < 1e-6)
        var body = s.body
        try body.run(steps)
        s.replaceBody(body)
        // The pick stays on what it was.
        #expect(s.cagePick == ModelerCagePick(cage: id, faces: [front]))
        #expect(s.preview == nil && s.draft == nil)
    }

    @Test("A press on an unpicked cage point picks it and drags it; a press without a drag only picks")
    func pressPicksThenDrags() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.vertex)
        let eye = Vec3(6, 7, 9)
        let r = Self.ray(from: eye, to: Vec3(1, 1, 1))
        s.move(r, at: CGPoint(x: 10, y: 10))
        #expect(s.pressesSomething)
        _ = s.press(r, at: CGPoint(x: 10, y: 10))
        let got3 = s.release(r, at: CGPoint(x: 10, y: 10))
        #expect(got3 == nil)
        #expect(s.cagePick?.points.count == 1 && s.draft == nil)
        let cage = try #require(s.body.cages?[id])
        let corner = try #require(Self.point(cage, at: Vec3(1, 1, 1)))
        _ = s.press(r, at: CGPoint(x: 10, y: 10))
        let got4 = s.release(Self.ray(from: eye, to: Vec3(1.4, 1, 1)), at: CGPoint(x: 60, y: 10))
        let steps = try #require(got4)
        guard case .cage(_, .transform(let pts, _, _, .move))? = steps.first else {
            Issue.record("not a cage move: \(steps)")
            return
        }
        #expect(pts == [corner])
    }

    @Test("An arrow key holds the drag to an axis")
    func dragHoldsAnAxis() throws {
        var (s, _) = try Self.session()
        s.setPickMode(.face)
        let r = Self.straight(0, 0)
        s.pick(r)
        s.move(r, at: .zero)
        _ = s.press(r, at: .zero)
        let got5 = s.lockAxis(.red)
        #expect(got5)
        let got6 = s.release(Self.straight(0.7, 0.6), at: CGPoint(x: 80, y: 0))
        let steps = try #require(got6)
        guard case .cage(_, .transform(_, _, _, .move(let d)))? = steps.first else {
            Issue.record("not a cage move: \(steps)")
            return
        }
        #expect(abs(d.y) < 1e-9 && abs(d.z) < 1e-9 && d.x > 0.4)
    }

    @Test("Move, Rotate and Scale take the cage pick and land a cage step")
    func moveToolTakesTheCage() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.straight(0, 0))
        s.setTool(.move)
        s.move(Self.straight(0, 0), at: .zero)
        _ = s.press(Self.straight(0, 0), at: .zero)
        #expect(s.draft != nil)
        s.drag(Self.straight(0.5, 0), at: CGPoint(x: 50, y: 0))
        #expect(s.preview?.cages?[id] != nil)
        let got7 = s.release(Self.straight(0.5, 0), at: CGPoint(x: 50, y: 0))
        let steps = try #require(got7)
        guard case .cage(let cid, .transform(let pts, _, _, .move(let d)))? = steps.first else {
            Issue.record("not a cage move: \(steps)")
            return
        }
        #expect(cid == id && pts.count == 4 && (d - Vec3(0.5, 0, 0)).length < 1e-6)

        s.setTool(.scale)
        s.move(Self.straight(0.5, 0.5), at: .zero)
        _ = s.press(Self.straight(0.5, 0.5), at: .zero)
        let scaled = s.release(Self.straight(0.9, 0.9), at: CGPoint(x: 50, y: 50))
        guard case .cage(_, .transform(_, _, _, .scale))? = scaled?.first else {
            Issue.record("not a cage scale: \(String(describing: scaled))")
            return
        }
    }

    // MARK: Commands

    @Test("Extrude pulls the picked faces out as one step and leaves them picked")
    func extrude() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.straight(0, 0))
        let made = try #require(s.cageCommand(.extrude))
        guard case .cage(id, .extrude(let fs, let d))? = made.steps.first else {
            Issue.record("not an extrude: \(made.steps)")
            return
        }
        #expect(fs.count == 1 && d > 0)
        var body = s.body
        try body.run(made.steps)
        #expect(body.cages?[id]?.faces.count == 10)
        s.replaceBody(body)
        s.setCagePick(made.after)
        #expect(s.cagePick?.faces == fs)
    }

    @Test("Inset makes a face inside each picked face, picked after")
    func inset() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.face)
        s.pick(Self.ray(from: Self.front, to: Vec3(0, 0, 0)))
        let made = try #require(s.cageCommand(.inset))
        var body = s.body
        try body.run(made.steps)
        #expect(body.cages?[id]?.faces.count == 10)
        #expect(made.after?.faces.count == 1)
    }

    @Test("Loop Cut on a picked edge takes a typed count and lands that many rings")
    func loopCut() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.edge)
        s.pick(Self.ray(from: Vec3(0, 6, 9), to: Vec3(0.2, 1, 1)))
        let got8 = s.startCageLoopCut()
        #expect(got8)
        #expect(!s.cageLoopCutPreview.isEmpty)
        let got9 = s.type("3")
        #expect(got9)
        let got10 = s.enter()
        let steps = try #require(got10)
        guard case .cage(id, .loopCut(_, let n))? = steps.first else {
            Issue.record("not a loop cut: \(steps)")
            return
        }
        #expect(n == 3)
        var body = s.body
        try body.run(steps)
        #expect(body.cages?[id]?.faces.count == 18)
        #expect(s.draft == nil)
    }

    @Test("Crease makes the picked edges fully sharp, and again makes them smooth")
    func crease() throws {
        var (s, id) = try Self.session()
        s.setPickMode(.edge)
        s.pick(Self.ray(from: Vec3(0, 6, 9), to: Vec3(0.2, 1, 1)))
        let edge = try #require(s.cagePick?.edges.first)
        let made = try #require(s.cageCommand(.crease))
        guard case .cage(id, .crease(let es, _, let w))? = made.steps.first else {
            Issue.record("not a crease: \(made.steps)")
            return
        }
        #expect(es == [edge] && w == 1)
        var body = s.body
        try body.run(made.steps)
        s.replaceBody(body)
        guard case .cage(_, .crease(_, _, let again))? = s.cageCommand(.crease)?.steps.first else {
            Issue.record("no second crease")
            return
        }
        #expect(again == 0)
        guard case .cage(_, .crease(_, _, let half))? = s.cageCommand(.crease, amount: 0.5)?.steps.first else {
            Issue.record("no typed crease")
            return
        }
        #expect(half == 0.5)
    }

    @Test("Merge joins the picked points; Dissolve takes picked edges out; Bridge joins two picked faces")
    func mergeDissolveBridge() throws {
        var (s, id) = try Self.session()
        let cage = try #require(s.body.cages?[id])
        let a = try #require(Self.point(cage, at: Vec3(1, 1, 1))), b = try #require(Self.point(cage, at: Vec3(1, -1, 1)))
        s.setCagePick(ModelerCagePick(cage: id, points: [a, b]))
        guard case .cage(id, .merge(let pts))? = s.cageCommand(.merge)?.steps.first else {
            Issue.record("no merge")
            return
        }
        #expect(pts == [a, b])
        s.setCagePick(ModelerCagePick(cage: id, edges: [ModelerCage.EdgeKey(a, b)]))
        guard case .cage(id, .dissolveEdges(let es))? = s.cageCommand(.dissolve)?.steps.first else {
            Issue.record("no dissolve")
            return
        }
        #expect(es == [ModelerCage.EdgeKey(a, b)])
        let f0 = try #require(Self.face(cage, centredAt: Vec3(0, 0, 1)))
        let f1 = try #require(Self.face(cage, centredAt: Vec3(0, 0, -1)))
        s.setCagePick(ModelerCagePick(cage: id, faces: [f0, f1]))
        guard case .cage(id, .bridge)? = s.cageCommand(.bridge)?.steps.first else {
            Issue.record("no bridge")
            return
        }
        // A command that does not fit the pick offers nothing.
        s.setCagePick(ModelerCagePick(cage: id, faces: [f0]))
        #expect(s.cageCommand(.bridge) == nil)
        #expect(s.cageCommand(.merge) == nil)
    }

    @Test("Make Smooth turns the solid of a picked face into a smooth object")
    func makeSmooth() throws {
        var body = ModelerBody()
        try body.run(ModelerCageBodyTests.box)
        var s = ModelerSession(body: body)
        s.setTool(.select)
        s.pick(Self.ray(from: Vec3(1, 20, 1), to: Vec3(0.3, 2, 0.2)))
        guard case .face(let f)? = s.picks.first else {
            Issue.record("no face picked: \(s.picks)")
            return
        }
        let made = try #require(s.cageCommand(.makeSmooth))
        #expect(made.steps == [.smooth(.id(f))])
        try body.run(made.steps)
        #expect(body.cages?.count == 1)
    }

    @Test("Levels set how smooth the view and the render draw it")
    func levels() throws {
        var (s, id) = try Self.session()
        s.setCagePick(ModelerCagePick(cage: id, faces: [0]))
        #expect(s.cageLevelsStep(view: 3, render: nil) == .cage(id, .levels(view: 3, render: nil)))
    }

    // MARK: Amounts that follow the pointer

    @Test("Extrude follows the pointer out, shows it live, takes a typed length, and lands as one step with the face still picked")
    func extrudeFollows() throws {
        var (s, id) = try Self.session()
        let cage = try #require(s.body.cages?[id])
        let right = try #require(Self.face(cage, centredAt: Vec3(1, 0, 0)))
        s.setCagePick(ModelerCagePick(cage: id, faces: [right]))
        let began = s.startCagePull(.extrude)
        #expect(began)
        #expect(s.cageCommandUnderWay && s.pressesSomething)
        s.grid = 0
        // It shows at once, a quarter of the face's size out.
        #expect(abs((s.cagePull?.amount ?? 0) - 0.5) < 1e-9)
        #expect(s.preview?.cages?[id]?.faces.count == 10)
        // The pointer's first place is where it starts from; then it follows.
        s.move(Self.straight(1.2, 0), at: .zero)
        #expect(abs((s.cagePull?.amount ?? 0) - 0.5) < 1e-9)
        s.move(Self.straight(1.9, 0), at: CGPoint(x: 70, y: 0))
        #expect(abs((s.cagePull?.amount ?? 0) - 1.2) < 1e-6)
        #expect(s.readout != nil)
        #expect(abs((s.readoutAnchor?.x ?? 0) - 2.2) < 1e-6)
        let clicked = s.press(Self.straight(1.9, 0), at: CGPoint(x: 70, y: 0))
        guard case .cage(id, .extrude(let fs, let d))? = clicked?.first else {
            Issue.record("not an extrude: \(String(describing: clicked))")
            return
        }
        #expect(fs == [right] && abs(d - 1.2) < 1e-6)
        #expect(!s.cageCommandUnderWay && s.preview == nil)
        var body = s.body
        try body.run(clicked ?? [])
        s.replaceBody(body)
        #expect(s.cagePick?.faces == [right])
        // Typed: exactly that far.
        _ = s.startCagePull(.extrude)
        for ch in "0.35" { _ = s.type(ch) }
        #expect(s.readout == "0.35")
        guard case .cage(_, .extrude(_, let typed))? = s.enter()?.first else {
            Issue.record("a typed extrude did not land")
            return
        }
        #expect(abs(typed - 0.35) < 1e-9)
    }

    @Test("Escape leaves a cage command with the cage as it was")
    func pullCancels() throws {
        var (s, id) = try Self.session()
        s.setCagePick(ModelerCagePick(cage: id, faces: [0]))
        let before = s.body
        _ = s.startCagePull(.inset)
        #expect(s.preview != nil)
        s.cancel()
        #expect(s.preview == nil && s.body == before && !s.cageCommandUnderWay)
        #expect(s.cagePick?.faces == [0])
    }

    @Test("Crease goes from soft to sharp with the pointer, or to the number typed")
    func creaseFollows() throws {
        var (s, id) = try Self.session()
        let cage = try #require(s.body.cages?[id])
        let a = try #require(Self.point(cage, at: Vec3(-1, 1, 1))), b = try #require(Self.point(cage, at: Vec3(1, 1, 1)))
        let edge = ModelerCage.EdgeKey(a, b)
        s.setCagePick(ModelerCagePick(cage: id, edges: [edge]))
        _ = s.startCagePull(.crease)
        #expect(s.cagePull?.amount == 1 && s.readout == "100 %")
        s.move(Self.straight(0, 3), at: .zero)
        // Toward the edge: softer. Its length, 2, is the whole way.
        s.move(Self.straight(0, 2), at: CGPoint(x: 0, y: 90))
        #expect(abs((s.cagePull?.amount ?? 0) - 0.5) < 1e-6)
        #expect(abs((s.preview?.cages?[id]?.crease(of: edge) ?? 0) - 0.5) < 1e-6)
        for ch in "30" { _ = s.type(ch) }
        guard case .cage(id, .crease(let es, _, let w))? = s.enter()?.first else {
            Issue.record("a typed crease did not land")
            return
        }
        #expect(es == [edge] && abs(w - 0.3) < 1e-9)
    }

    @Test("Slide carries a loop of edges along the surface with the pointer, both ways")
    func slideFollows() throws {
        var body = ModelerBody()
        var box = ModelerCage.box()
        let ring = try box.loopCut(through: ModelerCage.EdgeKey(0, 1), count: 1) // round x = 0
        let id = try body.addCage(box)
        var s = ModelerSession(body: body)
        s.setTool(.select)
        s.setPickMode(.edge)
        // A double click picks the whole ring.
        s.pickLoop(Self.ray(from: Vec3(0, 3, 10), to: Vec3(0, 0.3, 1)))
        #expect(s.cagePick?.edges == Set(ring))
        _ = s.startCagePull(.slide)
        #expect(s.preview == nil)
        s.move(Self.straight(0.5, 0.2), at: CGPoint(x: 50, y: 0))
        let out = try #require(s.preview?.cages?[id])
        for e in ring { #expect(abs(out.points[e.a].x - 0.5) < 1e-6 && abs(out.points[e.b].x - 0.5) < 1e-6) }
        s.move(Self.straight(-0.25, 0.2), at: CGPoint(x: -25, y: 0))
        #expect(abs((s.preview?.cages?[id]?.points[ring[0].a].x ?? 0) + 0.25) < 1e-6)
        let steps = s.press(Self.straight(-0.25, 0.2), at: CGPoint(x: -25, y: 0))
        guard case .cage(id, .slide(let es, let f))? = steps?.first else {
            Issue.record("not a slide: \(String(describing: steps))")
            return
        }
        #expect(Set(es) == Set(ring) && abs(abs(f) - 0.25) < 1e-6)
    }

    @Test("A sheet's open edge extrudes on out, and the new edge is the one picked next; two rims bridge")
    func openEdges() throws {
        let a = ModelerCageEditTests.sheet(2, y: 0, z: 0), b = ModelerCageEditTests.sheet(2, y: 0, z: 4, from: 6)
        var body = ModelerBody()
        let id = try body.addCage(ModelerCage(points: a.points + b.points, faces: a.faces + b.faces))
        var s = ModelerSession(body: body)
        s.setTool(.select)
        let rim: Set<ModelerCage.EdgeKey> = [ModelerCage.EdgeKey(1, 3), ModelerCage.EdgeKey(3, 5)]
        s.setCagePick(ModelerCagePick(cage: id, edges: rim))
        _ = s.startCagePull(.extrude)
        for ch in "1" { _ = s.type(ch) }
        let landed = s.enter()
        let steps = try #require(landed)
        try body.run(steps)
        s.replaceBody(body)
        let cage = try #require(s.body.cages?[id])
        #expect(cage.faces.count == 6)
        let next = try #require(s.cagePick?.edges)
        #expect(next.count == 2 && next.isDisjoint(with: rim))
        for e in next { #expect(abs(cage.points[e.a].z - 2) < 1e-9 && abs(cage.points[e.a].y) < 1e-9) }
        // With the other sheet's near rim picked too, Bridge joins them.
        s.setCagePick(ModelerCagePick(cage: id, edges: next.union([ModelerCage.EdgeKey(6, 8), ModelerCage.EdgeKey(8, 10)])))
        let made = try #require(s.cageCommand(.bridge))
        try body.run(made.steps)
        #expect(body.cages?[id]?.faces.count == 8)
        #expect(body.cages?[id]?.problems().isEmpty == true)
    }

    @Test("What a ray meets and what hides a point, found through the tree, is what looking at every triangle finds")
    func treeFindsWhatAllTrianglesFind() throws {
        var body = ModelerBody()
        var cage = ModelerCagePerfTests.torus(around: 16, across: 9)
        cage.viewLevel = 1
        _ = try body.addCage(cage)
        let picker = ModelerCagePicker(body)
        let corners = try cage.mesh(level: 1).corners
        func nearest(_ ray: ModelerRay) -> Double? { corners.compactMap { ModelerPicker.hit(ray, $0.0, $0.1, $0.2) }.min() }
        var met = 0, hidden = 0
        for k in 0..<160 {
            let a = Double(k) * 0.7
            let eye = Vec3(6 * cos(a), 3 * sin(a * 1.3), 6 * sin(a))
            let p = cage.points[(k * 37) % cage.points.count]
            let ray = Self.ray(from: eye, to: p + Vec3(0.1 * sin(a * 3), 0.1, 0))
            let want = nearest(ray), got = picker.surface(along: ray)?.t
            #expect((want == nil) == (got == nil))
            if let want, let got { #expect(abs(want - got) < 1e-9); met += 1 }
            let d = (p - eye).length
            let covers = (nearest(Self.ray(from: eye, to: p)) ?? .infinity) < d * 0.98
            #expect(picker.isHidden(p, from: eye) == covers)
            if covers { hidden += 1 }
        }
        #expect(met > 60 && hidden > 30 && hidden < 130)
    }
}
