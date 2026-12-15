import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Divide (`ModelerDivide.swift`), as SketchUp's works: an edge cut into N
/// equal pieces, leaving points a line drawn afterwards snaps to, named
/// "Division" (the centre stays "Midpoint"). Started on an edge from its
/// right-click menu or Edit > Tools; moving along the edge changes the count,
/// a typed count and Return lands it, one undo.
@Suite("Modeler divide")
struct ModelerDivideTests {

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    static func ray(down x: Double, _ z: Double, from height: Double = 5) -> ModelerRay {
        ModelerRay(origin: Vec3(x, height, z), direction: Vec3(0, -1, 0))
    }

    static let at = CGPoint(x: 100, y: 100)

    /// A 2 by 2 floor at the origin pulled up 1: its top is y = 1, x and z
    /// from -1 to 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    /// The top's front edge, running along x at y = 1, z = 1.
    static func frontTopEdge(_ body: ModelerBody) -> Int? {
        body.edge(nearest: Vec3(0.3, 1, 1), within: 0.01)
    }

    // MARK: The kernel

    @Test("Dividing a straight edge into 4 leaves its 3 inner points, evenly spaced")
    func straightEdge() throws {
        var body = try Self.block()
        let edge = try #require(Self.frontTopEdge(body))
        let made = try body.divide(edge: edge, into: 4)
        #expect(made.count == 3)
        let xs = made.map(\.x).sorted()
        for (x, want) in zip(xs, [-0.5, 0.0, 0.5]) { #expect(abs(x - want) < 1e-9) }
        #expect(made.allSatisfy { abs($0.y - 1) < 1e-9 && abs($0.z - 1) < 1e-9 })
        #expect(body.divisions?.count == 3)
        // The body itself is untouched: the solid is as sound as before.
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 6)
    }

    @Test("Dividing again adds no point twice")
    func noDuplicates() throws {
        var body = try Self.block()
        let edge = try #require(Self.frontTopEdge(body))
        _ = try body.divide(edge: edge, into: 4)
        _ = try body.divide(edge: edge, into: 2)
        #expect(body.divisions?.count == 3)
    }

    @Test("A circle divides round its true curve, a point at every share")
    func circle() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: Vec3(0, 0, 0), radius: 1), on: nil)])
        let edge = try #require(body.edges.keys.first)
        let made = try body.divide(edge: edge, into: 6)
        // The circle's own seam corner is one of the six; five are new.
        #expect(made.count == 5)
        #expect(made.allSatisfy { abs($0.length - 1) < 1e-9 && abs($0.y) < 1e-9 })
    }

    @Test("A count under 2, or an edge that is gone, is refused")
    func refusals() throws {
        var body = try Self.block()
        let edge = try #require(Self.frontTopEdge(body))
        #expect(throws: ModelerError.self) { try body.divide(edge: edge, into: 1) }
        #expect(throws: ModelerError.self) { try body.divide(edge: 9_999, into: 3) }
        #expect(body.divisions == nil)
    }

    @Test("The agent step divides the edge nearest a point")
    func agentStep() throws {
        var body = try Self.block()
        _ = try body.run([.divide(near: Vec3(0.3, 1, 1), into: 3)])
        #expect(body.divisions?.count == 2)
        #expect(throws: (any Error).self) { _ = try body.run([.divide(near: Vec3(5, 5, 5), into: 3)]) }
    }

    @Test("model_solid reads a divide step")
    func agentJSON() throws {
        func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
            AgentTools.request(tool: "model_solid", arguments: try AgentJSON.parse(Data(json.utf8)))
        }
        guard case .modelSolid(_, let call) = try request(#"{"steps": [{"divide": [0.3, 1, 1], "into": 5}]}"#).get() else {
            Issue.record("not model_solid")
            return
        }
        #expect(call.steps == [.divide(near: Vec3(0.3, 1, 1), into: 5)])
        guard case .failure(let missing) = try request(#"{"steps": [{"divide": [0.3, 1, 1]}]}"#),
              case .failure(let one) = try request(#"{"steps": [{"divide": [0.3, 1, 1], "into": 1}]}"#) else {
            Issue.record("a divide with no count, or a count of 1, was taken")
            return
        }
        #expect(missing.message.contains("into"))
        #expect(one.message.contains("into"))
    }

    // MARK: Snapping

    @Test("A line drawn after dividing snaps to each division point and says Division; the centre says Midpoint")
    func snapsToDivisions() throws {
        var body = try Self.block()
        let edge = try #require(Self.frontTopEdge(body))
        _ = try body.divide(edge: edge, into: 4)
        var s = ModelerSession(body: body)
        s.grid = 0
        s.setTool(.line)
        s.move(Self.ray(down: -0.48, 0.98), at: Self.at)
        #expect(s.inference?.kind == .division)
        #expect(s.inference?.label == "Division")
        #expect(Self.near(s.inference?.point ?? .zero, Vec3(-0.5, 1, 1)))
        s.move(Self.ray(down: 0.02, 0.98), at: Self.at)
        #expect(s.inference?.kind == .midpoint)
        #expect(s.inference?.label == "Midpoint")
    }

    @Test("A division point left off every edge is not snapped to")
    func staleDivisionIgnored() throws {
        var body = try Self.block()
        let edge = try #require(Self.frontTopEdge(body))
        _ = try body.divide(edge: edge, into: 4)
        #expect(body.liveDivisions.count == 3)
        // Move the whole block up 2: the old points hang in the air.
        let all = ModelerPicking.connected(to: .edge(edge), in: body)
        try body.transform(all.faces.map { ModelerPick.face($0) } + all.edges.map { .edge($0) },
                           .move(Vec3(0, 2, 0)))
        // They moved with it.
        #expect(body.liveDivisions.count == 3)
        #expect(body.liveDivisions.allSatisfy { abs($0.y - 3) < 1e-9 })
    }

    // MARK: The session

    @Test("Divide starts on an edge at 2 pieces; moving along it changes the count; Return lands it")
    func sessionPointer() throws {
        var s = ModelerSession(body: try Self.block())
        s.grid = 0
        let edge = try #require(Self.frontTopEdge(s.body))
        let ok0 = s.startDivide(edge: edge)
        #expect(ok0)
        guard case .divide(edge, let n, _)? = s.draft else {
            Issue.record("no divide under way: \(String(describing: s.draft))")
            return
        }
        #expect(n == 2)
        #expect(s.pressesSomething)
        #expect(s.readout == "2 segments")
        #expect(s.divisionPreview.count == 1)
        // Toward an end, more pieces.
        s.move(Self.ray(down: -0.8, 0.999), at: Self.at)
        guard case .divide(_, let more, _)? = s.draft else { return }
        #expect(more > 2)
        let entered = s.enter()
        let steps = try #require(entered)
        #expect(steps == [.divide(near: try #require(s.body.edgeMiddle(edge)), into: more)])
        #expect(s.draft == nil)
    }

    @Test("A click lands it at the count the pointer shows")
    func sessionClick() throws {
        var s = ModelerSession(body: try Self.block())
        s.grid = 0
        let edge = try #require(Self.frontTopEdge(s.body))
        let ok1 = s.startDivide(edge: edge)
        #expect(ok1)
        let r = Self.ray(down: 0.75, 0.999)
        s.move(r, at: Self.at)
        #expect(s.readout == "5 segments")
        guard case .divide(_, 5)? = s.press(r, at: Self.at)?.first else {
            Issue.record("the click did not land 5 segments")
            return
        }
        let after = s.release(r, at: Self.at)
        #expect(after == nil)
    }

    @Test("A typed count lands that many pieces, and Escape drops it")
    func sessionTyped() throws {
        var s = ModelerSession(body: try Self.block())
        let edge = try #require(Self.frontTopEdge(s.body))
        let ok2 = s.startDivide(edge: edge)
        #expect(ok2)
        for ch in "5" { _ = s.type(ch) }
        #expect(s.readout == "5")
        guard case .divide(_, let into)? = s.enter()?.first else {
            Issue.record("no divide step")
            return
        }
        #expect(into == 5)
        let ok3 = s.startDivide(edge: edge)
        #expect(ok3)
        s.cancel()
        #expect(s.draft == nil)
        let ok4 = s.startDivide(edge: 9_999)
        #expect(!ok4)
    }

    @Test("A typed count that is not a whole number of 2 or more lands nothing")
    func sessionBadCount() throws {
        var s = ModelerSession(body: try Self.block())
        let edge = try #require(Self.frontTopEdge(s.body))
        let ok5 = s.startDivide(edge: edge)
        #expect(ok5)
        for ch in "1" { _ = s.type(ch) }
        let none = s.enter()
        #expect(none == nil)
    }

    @Test("Divide works on the picked edge")
    func dividesPicked() throws {
        var s = ModelerSession(body: try Self.block())
        let edge = try #require(Self.frontTopEdge(s.body))
        let ok6 = s.startDividePicked()
        #expect(!ok6)
        s.pick(Self.ray(down: 0.3, 0.999))
        #expect(s.picked == .edge(edge))
        let ok7 = s.startDividePicked()
        #expect(ok7)
    }
}
