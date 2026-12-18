import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Edges first, faces follow (SketchUp's model): a line or curve drawn on a
/// plane is kept as an edge, and the moment edges close a flat area, new
/// strokes, the solid's own edges or both, that area is a face you can
/// push-pull. A line inside a face still splits it, a line that closes
/// nothing stays as a loose edge you can see and build on, and a face that
/// closes against a solid fills into it when pushed down onto its floor
/// (`ModelerCloseLoops.swift`).
@Suite("Edges that close an area make a face")
struct ModelerCloseLoopTests {

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    /// An L 2 by 2 with a 1 by 1 notch at x 1...2, z 1...2, pulled up 1.
    static func lBlock() throws -> ModelerBody {
        var body = ModelerBody()
        let l: [(Double, Double)] = [(0, 0), (2, 0), (2, 1), (1, 1), (1, 2), (0, 2)]
        try body.run([.draw(.polygon(l.map { Vec3($0.0, 0, $0.1) }), on: nil), .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func top(_ body: ModelerBody, y: Double = 1) -> ModelerPlane {
        ModelerPlane(origin: Vec3(0, y, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
    }

    static func newFaces(_ after: ModelerBody, _ before: ModelerBody) -> [Int] {
        after.faces.keys.filter { before.faces[$0] == nil }.sorted()
    }

    static func closedPieces(_ body: ModelerBody) -> Int { body.components().filter(\.closed).count }

    // MARK: The L notch

    @Test("A line across an L's notch, from one arm's corner to the other's, makes a triangle face flush with the top")
    func theNotchLineMakesATriangle() throws {
        var body = try Self.lBlock()
        let before = body
        let made = try body.drawEdges([Vec3(2, 1, 1), Vec3(1, 1, 2)], on: Self.top(body))
        #expect(body.check().isEmpty)
        #expect(made.count == 1)
        let tri = try #require(made.first)
        #expect(body.faces.count == before.faces.count + 1)
        #expect(Self.near(body.area(of: tri), 0.5))
        guard case .plane(let p)? = body.faces[tri]?.surface else { Issue.record("not flat"); return }
        #expect(p.normal.y > 0.999 && Self.near(p.distance(to: Vec3(0, 1, 0)), 0))
        #expect(body.faces[tri]?.loops.first?.count == 3)
        // The L is untouched.
        #expect(Self.near(body.volume(), 3))
        #expect(body.wires.isEmpty)
    }

    @Test("Pushed down to the floor, the notch triangle fills into the L: one sound solid, its walls gone where they met")
    func theNotchTriangleFillsDown() throws {
        var body = try Self.lBlock()
        let drawn = try body.drawEdges([Vec3(2, 1, 1), Vec3(1, 1, 2)], on: Self.top(body))
        let tri = try #require(drawn.first)
        try body.pushPull(tri, by: -1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 3.5))
        #expect(Self.closedPieces(body) == 1)
        #expect(body.components().count == 1)
        // A five sided prism: top, bottom and five walls.
        #expect(body.faces.count == 7)
        #expect(body.wires.isEmpty)
    }

    @Test("Pulled up, the notch triangle stands as a prism on the notch, and the L is untouched")
    func theNotchTrianglePullsUp() throws {
        var body = try Self.lBlock()
        let drawn = try body.drawEdges([Vec3(2, 1, 1), Vec3(1, 1, 2)], on: Self.top(body))
        let tri = try #require(drawn.first)
        try body.pushPull(tri, by: 0.5)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 3 + 0.25))
        #expect(Self.closedPieces(body) == 2)
    }

    @Test("A line from arm end to arm end through the inside corner splits the L's top, and a piece pushes down into it")
    func aLineOnTheLSplitsItsTop() throws {
        var body = try Self.lBlock()
        let made = try body.drawEdges([Vec3(2, 1, 0), Vec3(0, 1, 2)], on: Self.top(body))
        #expect(body.check().isEmpty)
        #expect(made.count == 3)
        let corner = try #require(made.first { Self.near(body.area(of: $0), 0.5) })
        try body.pushPull(corner, by: -0.5)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 3 - 0.25))
    }

    // MARK: Curves and several strokes

    @Test("A curve from one arm to the other closes a curved face, which pushes down into a curved wall")
    func aCurveClosesACurvedFace() throws {
        var body = try Self.lBlock()
        // A quarter circle round the notch's inside corner, bowing out.
        let arc = (0...24).map { i -> Vec3 in
            let a = Double(i) / 24 * .pi / 2
            return Vec3(1 + cos(a), 1, 1 + sin(a))
        }
        let made = try body.drawEdges(arc, on: Self.top(body))
        #expect(body.check().isEmpty)
        let face = try #require(made.first)
        #expect(made.count == 1)
        #expect(abs(body.area(of: face) - .pi / 4) < 0.01)
        try body.pushPull(face, by: -1)
        #expect(body.check().isEmpty)
        #expect(Self.closedPieces(body) == 1)
        #expect(abs(body.volume() - (3 + .pi / 4)) < 0.01)
    }

    @Test("A Pen curve whose ends land on the L closes a face rather than lying as a path")
    func aPenCurveClosesAFace() throws {
        var body = try Self.lBlock()
        let before = body
        let path = ModelerSweepPath(start: Vec3(2, 1, 1),
                                    segments: [.curve(Vec3(2, 1, 1.6), Vec3(1.6, 1, 2), to: Vec3(1, 1, 2))])
        try body.run([.drawPath(path)])
        #expect(body.check().isEmpty)
        #expect((body.paths ?? [:]).isEmpty)
        let made = Self.newFaces(body, before)
        #expect(made.count == 1)
        let face = try #require(made.first)
        #expect(body.area(of: face) > 0.5)
        try body.pushPull(face, by: 0.3)
        #expect(body.check().isEmpty)
    }

    @Test("A Pen curve that closes nothing is still a path for Follow Path")
    func aLonePenCurveStaysAPath() throws {
        var body = ModelerBody()
        let path = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.curve(Vec3(0.5, 0, 0.5), Vec3(1, 0, 0.5), to: Vec3(1.5, 0, 0))])
        try body.run([.drawPath(path)])
        #expect((body.paths ?? [:]).count == 1)
        #expect(body.faces.isEmpty)
    }

    @Test("Three strokes drawn one after another on the ground: loose edges until the last closes them, then a face")
    func threeStrokesCloseAFace() throws {
        var body = ModelerBody()
        let one = try body.drawEdges([Vec3(0, 0, 0), Vec3(2, 0, 0)], on: .ground)
        #expect(one.isEmpty)
        #expect(body.wires.count == 1)
        let two = try body.drawEdges([Vec3(2, 0, 0), Vec3(2, 0, 1)], on: .ground)
        #expect(two.isEmpty)
        #expect(body.wires.count == 2)
        #expect(body.faces.isEmpty)
        let made = try body.drawEdges([Vec3(2, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 0)], on: .ground)
        #expect(made.count == 1)
        #expect(body.check().isEmpty)
        let f = try #require(made.first)
        #expect(Self.near(body.area(of: f), 2))
        #expect(body.wires.isEmpty)
        #expect(body.edges.count == 4)
        try body.pushPull(f, by: 1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 2))
    }

    @Test("On the L's top plane, a loose line touching the L only at a corner is kept, and a second stroke closes it into a face")
    func aLooseEdgeOnAFacePlaneIsKeptThenClosed() throws {
        var body = try Self.lBlock()
        let loose = try body.drawEdges([Vec3(2, 1, 1), Vec3(1.5, 1, 1.5)], on: Self.top(body))
        #expect(loose.isEmpty)
        #expect(body.check().isEmpty)
        #expect(body.wires.count == 1)
        let made = try body.drawEdges([Vec3(1.5, 1, 1.5), Vec3(1, 1, 2)], on: Self.top(body))
        #expect(made.count == 1)
        #expect(body.check().isEmpty)
        #expect(Self.near(body.area(of: made[0]), 0.5))
        #expect(body.wires.isEmpty)
    }

    // MARK: Lines on a face, as before

    @Test("A line drawn past both sides of a face still splits it in two, no overshoot left behind")
    func aLineAcrossAFaceSplitsIt() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(ModelerImprintTests.rect(0, 0, 4, 2)), on: .plane(.ground))
        let made = try body.drawEdges([Vec3(2, 0, -1), Vec3(2, 0, 3)], on: .ground)
        #expect(body.check().isEmpty)
        #expect(made.count == 2)
        #expect(body.faces.count == 2)
        #expect(made.contains(f))
        #expect(body.edges.count == 7)
        #expect(body.wires.isEmpty)
        #expect(made.allSatisfy { Self.near(body.area(of: $0), 4) })
    }

    @Test("A line that stops inside a face divides nothing, so it stays as a loose edge, and a later line closes it into a face")
    func aLooseLineInsideAFaceIsKept() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(ModelerImprintTests.rect(0, 0, 4, 2)), on: .plane(.ground))
        let loose = try body.drawEdges([Vec3(-1, 0, 1), Vec3(2, 0, 1)], on: .ground)
        #expect(loose.isEmpty)
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 1)
        #expect(Self.near(body.area(of: f), 8))
        #expect(body.wires.count == 2)
        // Up to the far edge: the corner piece is cut out.
        let made = try body.drawEdges([Vec3(2, 0, 1), Vec3(2, 0, 2)], on: .ground)
        #expect(body.check().isEmpty)
        #expect(made.count == 2)
        #expect(body.faces.count == 2)
        #expect(made.map { body.area(of: $0) }.sorted { $0 < $1 }.enumerated().allSatisfy { Self.near($0.element, [2.0, 6.0][$0.offset]) })
        // The part off the face closes nothing and stays.
        #expect(body.wires.count == 1)
    }

    @Test("A closed loop drawn inside a face cuts a face out of it, the rest keeping a hole")
    func aLoopInsideAFaceCutsIt() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(ModelerImprintTests.rect(0, 0, 4, 2)), on: .plane(.ground))
        let made = try body.drawEdges([Vec3(1, 0, 0.5), Vec3(2, 0, 0.5), Vec3(2, 0, 1.5), Vec3(1, 0, 1.5), Vec3(1, 0, 0.5)], on: .ground)
        #expect(body.check().isEmpty)
        #expect(made.count == 2)
        #expect(Self.near(body.area(of: f), 7))
        #expect(body.faces[f]?.loops.count == 2)
    }

    @Test("Drawing over an edge that is already there changes nothing")
    func drawingOverAnEdgeChangesNothing() throws {
        var body = ModelerBody()
        try body.draw(.polygon(ModelerImprintTests.rect(0, 0, 4, 2)), on: .plane(.ground))
        let before = body
        let over = try body.drawEdges([Vec3(0, 0, 0), Vec3(4, 0, 0)], on: .ground)
        #expect(over.isEmpty)
        #expect(body == before)
    }

    // MARK: Loose edges are real edges

    @Test("A loose edge is kept through other steps, saved, and erased on its own")
    func looseEdgesLast() throws {
        var body = try ModelerSessionTests.block()
        try body.drawEdges([Vec3(3, 0, 0), Vec3(4, 0, 1)], on: .ground)
        #expect(body.wires.count == 1)
        let top = try #require(ModelerSessionTests.top(of: body))
        try body.pushPull(top, by: 0.5)
        #expect(body.wires.count == 1)
        let data = try JSONEncoder().encode(body)
        let back = try JSONDecoder().decode(ModelerBody.self, from: data)
        #expect(back == body)
        let wire = try #require(body.wires.first)
        #expect(body.edgeLines(detail: .standard).contains { run in
            run.count == 2 && run.contains { ($0 - Vec3(4, 0, 1)).length < 1e-9 }
        })
        try body.erase(edge: wire)
        #expect(body.wires.isEmpty)
        #expect(body.check().isEmpty)
    }

    // MARK: The line tool and the agent

    @Test("With the line tool, two clicks across the L's notch land at once as a triangle face, and the line ends there")
    func theLineToolClosesTheNotch() throws {
        var session = ModelerSession(body: try Self.lBlock())
        session.setTool(.line)
        let a = ModelerRay(origin: Vec3(2, 20, 1), direction: Vec3(0, -1, 0))
        let b = ModelerRay(origin: Vec3(1, 20, 2), direction: Vec3(0, -1, 0))
        session.move(a, at: CGPoint(x: 100, y: 100))
        #expect(session.press(a, at: CGPoint(x: 100, y: 100)) == nil)
        _ = session.release(a, at: CGPoint(x: 100, y: 100))
        session.move(b, at: CGPoint(x: 200, y: 200))
        let pressedSteps = session.press(b, at: CGPoint(x: 200, y: 200))
        let steps = try #require(pressedSteps)
        var body = session.body
        let before = body
        try body.run(steps)
        #expect(body.check().isEmpty)
        #expect(Self.newFaces(body, before).count == 1)
        session.replaceBody(body)
        #expect(session.draft == nil)
    }

    @Test("With the line tool, a segment that closes nothing lands as a loose edge and the line carries on from its end")
    func theLineToolKeepsLooseEdges() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setTool(.line)
        session.grid = 0.5
        let r0 = ModelerSessionTests.ray(down: 0.02, -0.03)
        session.move(r0, at: CGPoint(x: 100, y: 100))
        #expect(session.press(r0, at: CGPoint(x: 100, y: 100)) == nil)
        _ = session.release(r0, at: CGPoint(x: 100, y: 100))
        let r1 = ModelerSessionTests.ray(down: 2.02, -0.03)
        session.move(r1, at: CGPoint(x: 100, y: 100))
        let pressedSteps = session.press(r1, at: CGPoint(x: 100, y: 100))
        let steps = try #require(pressedSteps)
        var body = session.body
        try body.run(steps)
        #expect(body.wires.count == 1)
        session.replaceBody(body)
        guard case .line(_, _, let points, _)? = session.draft else { Issue.record("the line ended"); return }
        #expect(points.count == 1)
        #expect((points[0] - Vec3(2, 0, 0)).length < 1e-9)
    }

    @Test("The agent's line step draws on the ground or a face's plane and closes faces the same way")
    func theAgentLineStepCloses() throws {
        var body = try Self.lBlock()
        let top = try #require(ModelerSessionTests.top(of: body))
        let before = body
        try body.run([.line(.id(top), points: [Vec3(2, 1, 1), Vec3(1, 1, 2)])])
        #expect(Self.newFaces(body, before).count == 1)
        var ground = ModelerBody()
        try ground.run([.lines([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, 0)], on: .ground)])
        #expect(ground.faces.count == 1)
        #expect(ground.check().isEmpty)
    }

    @Test("A new model holding only loose lines or paths waits for its first face; once a face is made it is a model")
    func onlyLinesSoFar() throws {
        #expect(!ModelerBody().holdsOnlyLines)
        var lines = ModelerBody()
        try lines.run([.lines([Vec3(0, 0, 0), Vec3(2, 0, 0)], on: .ground)])
        #expect(lines.faces.isEmpty)
        #expect(lines.holdsOnlyLines)
        try lines.run([.lines([Vec3(2, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, 0)], on: .ground)])
        #expect(lines.faces.count == 1)
        #expect(!lines.holdsOnlyLines)
    }
}
