import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Offset of a picked loop of edges (SketchUp's Offset on pre-picked edges):
/// a loop that is a face's outline offsets that face; a loop round a hole
/// offsets outward into the face round it, a frame round a window cut through
/// a wall.
@Suite("Modeler offset of a picked loop")
struct ModelerLoopOffsetTests {

    /// The through-hole block: 4 by 4, 2 high, a 2 by 1 hole straight down
    /// through it from the top at x 1..3, z 1..2. Returns it and its top.
    static func holed() throws -> (ModelerBody, Int) {
        var (body, top) = try ModelerThroughHoleTests.block()
        let inner = try body.draw(.polygon(ModelerThroughHoleTests.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        try body.pushPull(inner, by: -2)
        return (body, top)
    }

    @Test("A hole's outline offset outward is a frame round the hole, on the face round it")
    func frameRoundAHole() throws {
        var (body, top) = try Self.holed()
        let volume = body.volume()
        let frame = try body.offset(top, hole: 1, by: 0.25)
        #expect(body.check().isEmpty)
        #expect(abs(body.area(of: frame) - (2.5 * 1.5 - 2)) < 1e-6)
        #expect(abs(body.area(of: top) - (16 - 2.5 * 1.5)) < 1e-6)
        #expect(body.faces[frame]?.loops.count == 2)
        #expect(abs(body.volume() - volume) < 1e-6)
        // The frame pulls up into a raised surround.
        try body.pushPull(frame, by: 0.1)
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - (volume + 1.75 * 0.1)) < 1e-6)
    }

    @Test("Into the hole there is nothing to draw on, and nothing changes")
    func intoTheHoleIsRefused() throws {
        var (body, top) = try Self.holed()
        let before = body
        #expect(throws: ModelerError.cannotOffset(.noFaceThere)) { try body.offset(top, hole: 1, by: -0.1) }
        #expect(body == before)
    }

    @Test("Rounded, the frame's outer corners are arcs")
    func roundedFrame() throws {
        var (body, top) = try Self.holed()
        let frame = try body.offset(top, hole: 1, by: 0.25, round: true)
        #expect(body.check().isEmpty)
        let expected = 2 * 1 + 2 * 0.25 * (2 + 1) + Double.pi * 0.25 * 0.25 - 2
        #expect(abs(body.area(of: frame, detail: .exact) - expected) < 1e-3)
    }

    @Test("Which loop picked edges are: a face's outline, a hole, or none")
    func pickedLoops() throws {
        let (body, top) = try Self.holed()
        let outline = try #require(body.faces[top]?.loops.first).map { ModelerPick.edge($0.edge) }
        let hole = try #require(body.faces[top]?.loops.last).map { ModelerPick.edge($0.edge) }
        #expect(body.offsetSource(for: outline)?.face == top)
        #expect(body.offsetSource(for: outline)?.hole == 0)
        #expect(body.offsetSource(for: hole.reversed())?.face == top)
        #expect(body.offsetSource(for: hole)?.hole == 1)
        #expect(body.offsetSource(for: Array(outline.dropLast())) == nil)
        #expect(body.offsetSource(for: [.face(top)])?.face == top)
        #expect(body.offsetSource(for: [.face(top), outline[0]]) == nil)
        #expect(body.offsetSource(for: []) == nil)
    }

    @Test("With a hole's loop picked, the Offset tool frames the hole from a click anywhere, one step")
    func theToolOffsetsThePickedLoop() throws {
        let (body, top) = try Self.holed()
        var s = ModelerSession(body: body)
        s.grid = 0
        let hole = try #require(body.faces[top]?.loops.last).map { ModelerPick.edge($0.edge) }
        s.picks = hole
        s.setTool(.offset)
        // A ray down onto the top, well outside the hole.
        let at = CGPoint(x: 100, y: 100)
        let r = ModelerRay(origin: Vec3(0.5, 5, 3.5), direction: Vec3(0, -1, 0))
        s.move(r, at: at)
        _ = s.press(r, at: at)
        _ = s.release(r, at: at)
        // 0.2 out from the hole's long side at z = 2.
        s.move(ModelerRay(origin: Vec3(2, 5, 2.2), direction: Vec3(0, -1, 0)), at: at)
        guard case .offset(let face, _, let d, _, let outline, _)? = s.draft else {
            Issue.record("no offset under way")
            return
        }
        #expect(face == top)
        #expect(abs(d - 0.2) < 1e-9)
        #expect(outline.contains { abs($0.z - 2.2) < 1e-9 })
        #expect(s.readout == "0.2 m out")
        for ch in "250mm" { _ = s.type(ch) }
        let steps = s.enter()
        #expect(steps == [.offsetHole(.id(top), hole: 1, by: 0.25, round: false)])
        var after = body
        try after.run(try #require(steps))
        #expect(after.check().isEmpty)
    }

    @Test("With a face's outline picked, Offset works on that face wherever the click lands")
    func theToolOffsetsAPickedOutline() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon(ModelerThroughHoleTests.rect(0, 0, 4, 4)), on: .plane(.ground))
        let top = try body.pushPull(f, by: 2)
        let window = try body.draw(.polygon(ModelerThroughHoleTests.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        var s = ModelerSession(body: body)
        s.grid = 0
        let loop = try #require(body.faces[window]?.loops.first).map { ModelerPick.edge($0.edge) }
        s.picks = loop
        s.setTool(.offset)
        let at = CGPoint(x: 100, y: 100)
        let r = ModelerRay(origin: Vec3(3.5, 5, 3.5), direction: Vec3(0, -1, 0))
        s.move(r, at: at)
        _ = s.press(r, at: at)
        _ = s.release(r, at: at)
        guard case .offset(let face, _, _, _, _, _)? = s.draft else {
            Issue.record("no offset under way")
            return
        }
        #expect(face == window)
    }

    @Test("model_solid takes an offset of a face's hole")
    func agentStep() throws {
        let args: [String: AgentJSON] = ["steps": .array([
            .object(["draw": .string("rectangle"), "on": .string("ground"), "center": .array([.number(0), .number(0), .number(0)]),
                     "width": .number(2), "height": .number(2)]),
            .object(["offset": .number(3), "hole": .number(1), "distance": .number(0.05)]),
        ])]
        guard case .success(.modelSolid(_, let call)) = AgentTools.modelerRequest(args, document: nil) else {
            Issue.record("not parsed")
            return
        }
        #expect(call.steps.last == .offsetHole(.id(3), hole: 1, by: 0.05, round: false))
    }
}
