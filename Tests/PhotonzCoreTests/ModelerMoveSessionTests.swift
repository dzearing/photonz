import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Move (M), Rotate (Q) and Scale (S) in the modelling view
/// (`ModelerSession+Move.swift`): a press, a drag or a second click, the
/// same snapping and axis keys as drawing, typed sizes, angles and factors,
/// and Option with x5 or /5 for rows of copies.
@Suite("Modeler move, rotate and scale tools")
struct ModelerMoveSessionTests {

    static func ray(down x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0, -1, 0))
    }

    /// A 2 by 2 block, 1 high, its top face picked.
    static func session(picking top: Bool = true) throws -> ModelerSession {
        var session = ModelerSession(body: try ModelerTransformTests.block())
        session.grid = 0.25
        if top {
            session.setTool(.select)
            session.pick(ray(down: 0.3, 0.3))
        }
        return session
    }

    static func land(_ steps: [ModelerStep]?, on session: inout ModelerSession) throws {
        var body = session.body
        try body.run(try #require(steps))
        session.replaceBody(body)
    }

    @Test("M, Q and S pick Move, Rotate and Scale, which sit after Push Pull as the mock draws them")
    func toolKeys() {
        #expect(ModelerTool.tool(forLetter: "m") == .move)
        #expect(ModelerTool.tool(forLetter: "Q") == .rotate)
        #expect(ModelerTool.tool(forLetter: "s") == .scale)
        #expect(ModelerTool.move.help == "Move (M)")
        let all = ModelerTool.allCases
        let push = all.firstIndex(of: .pushPull) ?? 0
        #expect(Array(all[(push + 1)...(push + 3)]) == [.move, .rotate, .scale])
        // S and Q are never part of a typed size, so they always change tool.
        #expect(!ModelerSession.sizeCharacters.contains("s"))
        #expect(!ModelerSession.sizeCharacters.contains("q"))
    }

    @Test("Move slides the picked top along the red axis on its own plane, snapped to the grid, and lands as one step")
    func moveDragged() throws {
        var session = try Self.session()
        let top = try #require(ModelerTransformTests.top(session.body))
        #expect(session.picks == [.face(top)])
        session.setTool(.move)
        session.press(Self.ray(down: 0.5, 0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 1.47, 0.52), at: CGPoint(x: 200, y: 100))
        #expect(session.readout == "1 m")
        #expect(session.preview != nil)
        let steps = session.release(Self.ray(down: 1.47, 0.52), at: CGPoint(x: 200, y: 100))
        #expect(steps == [.transform([.face(top)], .move(Vec3(1, 0, 0)), copies: [])])
        try Self.land(steps, on: &session)
        #expect(session.body.check().isEmpty)
        #expect(abs(session.body.volume() - 4) < 1e-9)
    }

    @Test("Up holds the blue axis, and a distance typed lifts the top exactly that far")
    func moveTypedUp() throws {
        var session = try Self.session()
        let top = try #require(ModelerTransformTests.top(session.body))
        session.setTool(.move)
        session.press(Self.ray(down: 0.5, 0.5), at: CGPoint(x: 100, y: 100))
        #expect(session.holdsAnAxis)
        let held = session.lockAxis(.blue)
        #expect(held)
        for ch in "0.75" { let took = session.type(ch)
            #expect(took) }
        let steps = session.enter()
        #expect(steps == [.transform([.face(top)], .move(Vec3(0, 0.75, 0)), copies: [])])
        try Self.land(steps, on: &session)
        #expect(abs(session.body.volume() - 7) < 1e-9)
    }

    @Test("With nothing picked, Move moves the face under the pointer")
    func moveWhatIsUnder() throws {
        var session = try Self.session(picking: false)
        let top = try #require(ModelerTransformTests.top(session.body))
        session.setTool(.move)
        session.press(Self.ray(down: 0.5, 0.5), at: CGPoint(x: 100, y: 100))
        #expect(session.moving == [.face(top)])
    }

    @Test("Option copies: the copy lands, then x5 makes five in all, spaced alike")
    func copyThenArray() throws {
        var session = try Self.session(picking: false)
        session.pickConnected(Self.ray(down: 0.3, 0.3))
        let picks = session.picks
        session.setTool(.move)
        session.copyFace = true
        session.press(Self.ray(down: 0.5, 0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 3.5, 0.5), at: CGPoint(x: 300, y: 100))
        let first = session.release(Self.ray(down: 3.5, 0.5), at: CGPoint(x: 300, y: 100))
        #expect(first == [.transform(picks, .move(Vec3(3, 0, 0)), copies: [1])])
        try Self.land(first, on: &session)
        #expect(session.lastCopy != nil)
        session.copyFace = false
        for ch in "x5" { let took = session.type(ch)
            #expect(took) }
        #expect(session.readout == "x5")
        let array = session.enter()
        #expect(array == [.transform(picks, .move(Vec3(3, 0, 0)), copies: [2, 3, 4, 5])])
        try Self.land(array, on: &session)
        #expect(session.body.components().count == 6)
        #expect(abs(session.body.volume() - 24) < 1e-9)
        #expect(session.body.check().isEmpty)
    }

    @Test("/4 after a copy spaces four between the pick and the copy, the copy the last of them")
    func copyThenDivide() throws {
        var session = try Self.session(picking: false)
        session.pickConnected(Self.ray(down: 0.3, 0.3))
        session.setTool(.move)
        session.copyFace = true
        session.press(Self.ray(down: 0.5, 0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.ray(down: 8.5, 0.5), at: CGPoint(x: 300, y: 100))
        try Self.land(session.release(Self.ray(down: 8.5, 0.5), at: CGPoint(x: 300, y: 100)), on: &session)
        for ch in "/4" { let took = session.type(ch)
            #expect(took) }
        let steps = session.enter()
        guard case .transform(_, _, let copies)? = steps?.first else {
            Issue.record("no array step")
            return
        }
        #expect(copies == [0.25, 0.5, 0.75])
    }

    @Test("Array counts read x5, 5x, *5 and /5, and nothing else")
    func arrayWords() {
        #expect(ModelerSession.array("x5")! == (5, false))
        #expect(ModelerSession.array("5x")! == (5, false))
        #expect(ModelerSession.array("*3")! == (3, false))
        #expect(ModelerSession.array("/5")! == (5, true))
        #expect(ModelerSession.array("5") == nil)
        #expect(ModelerSession.array("x") == nil)
        #expect(ModelerSession.array("x0") == nil)
    }

    @Test("With no copy just made, digits are not swallowed: they stay the pick mode keys")
    func noCopyNoCount() throws {
        var session = try Self.session()
        session.setTool(.move)
        let took = session.type("5")
        #expect(!took)
    }

    // MARK: Rotate

    /// The block, all of it picked, Rotate in hand, centred on the top's
    /// middle with the base along red.
    static func rotating() throws -> ModelerSession {
        var session = try Self.session(picking: false)
        session.pickConnected(Self.ray(down: 0.3, 0.3))
        session.setTool(.rotate)
        session.press(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        session.release(Self.ray(down: 0, 0), at: CGPoint(x: 100, y: 100))
        session.move(Self.ray(down: 0.8, 0), at: CGPoint(x: 150, y: 100))
        session.press(Self.ray(down: 0.8, 0), at: CGPoint(x: 150, y: 100))
        session.release(Self.ray(down: 0.8, 0), at: CGPoint(x: 150, y: 100))
        return session
    }

    @Test("Rotate swings in 15 degree steps through the protractor's own angle, and lands as one turn")
    func rotateDragged() throws {
        var session = try Self.rotating()
        // 50 degrees round from red, toward -z (anticlockwise seen from above).
        let a = 50.0 * .pi / 180
        let r = Self.ray(down: 0.8 * cos(a), -0.8 * sin(a))
        session.move(r, at: CGPoint(x: 160, y: 120))
        #expect(session.readout == "45°")
        #expect(session.preview != nil)
        let steps = session.press(r, at: CGPoint(x: 160, y: 120))
        guard case .transform(_, .rotate(let centre, let axis, let deg), let copies)? = steps?.first else {
            Issue.record("no turn")
            return
        }
        #expect((centre - Vec3(0, 1, 0)).length < 1e-9)
        #expect((axis - Vec3(0, 1, 0)).length < 1e-9)
        #expect(abs(deg - 45) < 1e-9)
        #expect(copies.isEmpty)
    }

    @Test("Rotate reads a typed angle and a slope exactly, the way it swung")
    func rotateTyped() throws {
        for (typed, want) in [("30", 30.0), ("1:2", atan(0.5) * 180 / .pi)] {
            var session = try Self.rotating()
            let a = 20.0 * .pi / 180
            session.move(Self.ray(down: 0.8 * cos(a), -0.8 * sin(a)), at: CGPoint(x: 160, y: 120))
            for ch in typed { let took = session.type(ch)
            #expect(took) }
            let steps = session.enter()
            guard case .transform(_, .rotate(_, _, let deg), _)? = steps?.first else {
                Issue.record("no turn for \(typed)")
                continue
            }
            #expect(abs(deg - want) < 1e-9)
        }
    }

    // MARK: Scale

    @Test("Scale pulls from a corner about the opposite one; a factor typed scales exactly, and three scale each axis")
    func scaleTyped() throws {
        var session = try Self.session(picking: false)
        session.pickConnected(Self.ray(down: 0.3, 0.3))
        session.setTool(.scale)
        session.press(Self.ray(down: 1, 1), at: CGPoint(x: 100, y: 100))
        guard case .scale(let anchor, let grab, _)? = session.draft else {
            Issue.record("no scale under way")
            return
        }
        #expect((grab - Vec3(1, 1, 1)).length < 1e-9)
        #expect((anchor - Vec3(-1, 0, -1)).length < 1e-9)
        _ = session.type("2")
        let steps = session.enter()
        try Self.land(steps, on: &session)
        #expect(abs(session.body.volume() - 32) < 1e-9)

        var each = try Self.session(picking: false)
        each.pickConnected(Self.ray(down: 0.3, 0.3))
        each.setTool(.scale)
        each.press(Self.ray(down: 1, 1), at: CGPoint(x: 100, y: 100))
        for ch in "2, 1, 3" { _ = each.type(ch) }
        guard case .transform(_, .scale(_, let f), _)? = each.enter()?.first else {
            Issue.record("no scale")
            return
        }
        // Red, green, blue: x, z, y.
        #expect(f == Vec3(2, 3, 1))
    }

    @Test("A move the kernel refuses shows no preview and lands nothing it cannot do")
    func refusedMoveHasNoPreview() throws {
        var session = try Self.session(picking: false)
        session.setTool(.move)
        session.setPickMode(.vertex)
        session.setTool(.move)
        // A corner alone would bend the faces round it.
        let corner = try #require(session.body.vertices.first { (_, v) in (v.position - Vec3(1, 1, 1)).length < 1e-9 }?.key)
        session.setTool(.select)
        session.setPickMode(.vertex)
        session.pick(ModelerRay(origin: Vec3(1, 20, 1), direction: Vec3(0, -1, 0)))
        #expect(session.picks == [.vertex(corner)])
        session.setTool(.move)
        session.press(Self.ray(down: 1, 1), at: CGPoint(x: 100, y: 100))
        let held = session.lockAxis(.blue)
        #expect(held)
        _ = session.type("1")
        #expect(session.preview == nil)
    }
}
