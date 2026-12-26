import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Offset (`ModelerOffset.swift`), as SketchUp's works: a face's outline
/// copied a typed distance inside it (an inset face, ready to push through)
/// or outside it (a frame round it), corners sharp or rounded, one step.
@Suite("Modeler offset")
struct ModelerOffsetTests {

    /// A 2 by 2 floor pulled up 1: top at y = 1, x and z from -1 to 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func top(_ body: ModelerBody) -> Int? {
        body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 && abs(p.distance(to: Vec3(0, 1, 0))) < 1e-9 }
            return false
        }?.key
    }

    @Test("Inward, the outline copied that far in becomes a face of its own, cut out of the face")
    func insetMakesAFace() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        let volume = body.volume()
        let inset = try body.offset(top, by: -0.5)
        #expect(abs(body.area(of: inset) - 1) < 1e-6)
        #expect(abs(body.area(of: top) - 3) < 1e-6)
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - volume) < 1e-6)
    }

    @Test("The inset pushes in: a recess the inset's size")
    func insetPushesIn() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        // All the way through is push-pull's own gap (a through-hole), not offset's.
        try body.run([.offset(.id(top), by: -0.5, round: false), .pushPull(.last, by: -0.5, newFace: false)])
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - 3.5) < 1e-6)
    }

    @Test("Outward round a rectangle drawn on a wall: a frame on the wall, the window's own face kept")
    func outsetOnAWall() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        let window = try body.draw(.polygon([Vec3(-0.3, 1, -0.2), Vec3(0.3, 1, -0.2), Vec3(0.3, 1, 0.2), Vec3(-0.3, 1, 0.2)]),
                                   on: .face(top))
        let frame = try body.offset(window, by: 0.05)
        #expect(abs(body.area(of: frame) - (0.7 * 0.5 - 0.6 * 0.4)) < 1e-6)
        #expect(abs(body.area(of: window) - 0.24) < 1e-6)
        #expect(abs(body.area(of: top) - (4 - 0.35)) < 1e-6)
        #expect(body.check().isEmpty)
    }

    @Test("Outward round a lone face on the ground: a free frame round it")
    func outsetOfALoneFace() throws {
        var body = ModelerBody()
        let face = try body.draw(.polygon([Vec3(-1, 0, -1), Vec3(1, 0, -1), Vec3(1, 0, 1), Vec3(-1, 0, 1)]), on: .plane(.ground))
        let ring = try body.offset(face, by: 0.5)
        #expect(abs(body.area(of: ring) - 5) < 1e-6)
        #expect(abs(body.area(of: face) - 4) < 1e-6)
        #expect(body.check().isEmpty)
    }

    @Test("Outward from a face of a solid has no face to draw on, and nothing changes")
    func outsetOffASolidIsRefused() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        let before = body
        #expect(throws: ModelerError.cannotOffset(.noFaceThere)) { try body.offset(top, by: 0.1) }
        #expect(body == before)
    }

    @Test("So far in that the outline folds over is refused")
    func tooFarIn() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        let before = body
        #expect(throws: ModelerError.tooFewCorners) { try body.offset(top, by: -1) }
        #expect(throws: ModelerError.tooFewCorners) { try body.offset(top, by: -1.5) }
        #expect(body == before)
    }

    @Test("Rounded inward: every corner an arc of the offset's radius")
    func roundedInset() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        let inset = try body.offset(top, by: -0.25, round: true)
        let face = try #require(body.faces[inset])
        let arcs = face.loops[0].filter { if case .arc? = body.edges[$0.edge]?.curve { true } else { false } }
        #expect(arcs.count == 4)
        let r = 0.25
        let want = 1.5 * 1.5 - (4 - Double.pi) * r * r
        #expect(abs(body.area(of: inset, detail: .standard) - want) < 2e-3)
        #expect(body.check().isEmpty)
    }

    @Test("Rounded outward round a square: arcs round its corners, as a pencil run round it")
    func roundedOutset() throws {
        var body = ModelerBody()
        let face = try body.draw(.polygon([Vec3(-1, 0, -1), Vec3(1, 0, -1), Vec3(1, 0, 1), Vec3(-1, 0, 1)]), on: .plane(.ground))
        let ring = try body.offset(face, by: 0.5, round: true)
        // 2x2 grown by 0.5 all round with round corners, less the square.
        let want = 4 + 4 * 2 * 0.5 + Double.pi * 0.25 - 4
        #expect(abs(body.area(of: ring, detail: .standard) - want) < 3e-3)
        // The arcs are centred on the old corners.
        let centres = body.faces[ring]?.loops[0].compactMap { c -> Vec3? in
            if case .arc(let centre, _, _)? = body.edges[c.edge]?.curve { return centre }
            return nil
        } ?? []
        #expect(centres.count == 4)
        for c in centres { #expect(abs(abs(c.x) - 1) < 1e-9 && abs(abs(c.z) - 1) < 1e-9) }
        #expect(body.check().isEmpty)
    }

    @Test("A circle's offset is a true circle")
    func circleStaysACircle() throws {
        var body = ModelerBody()
        let disc = try body.draw(.circle(centre: .zero, radius: 1), on: .plane(.ground))
        let inner = try body.offset(disc, by: -0.25)
        let loop = try #require(body.faces[inner]?.loops.first)
        #expect(loop.count == 1)
        guard case .arc(_, _, let r)? = body.edges[loop[0].edge]?.curve else {
            Issue.record("not an arc")
            return
        }
        #expect(abs(r - 0.75) < 1e-12)
        #expect(body.check().isEmpty)
    }

    @Test("An L shape insets with its inside corner kept, sharp or round")
    func lShape() throws {
        let l = [Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, -1), Vec3(1, 0, -1), Vec3(1, 0, -2), Vec3(0, 0, -2)]
        for round in [false, true] {
            var body = ModelerBody()
            let face = try body.draw(.polygon(l), on: .plane(.ground))
            let inset = try body.offset(face, by: -0.1, round: round)
            #expect(body.check().isEmpty)
            #expect(body.area(of: inset) > 1.5 && body.area(of: inset) < 3)
        }
    }

    @Test("A side split by a line still offsets as one side")
    func splitSideIsOneSide() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        // A line from the front edge's middle to the back's splits the top.
        let (left, _) = try body.split(top, from: Vec3(0, 1, 1), to: Vec3(0, 1, -1))
        let inset = try body.offset(left, by: -0.2)
        #expect(abs(body.area(of: inset) - 0.6 * 1.6) < 1e-6)
        #expect(body.check().isEmpty)
    }

    @Test("The signed distance from the outline: negative inside, positive out")
    func signedDistance() throws {
        let body = try Self.block()
        let top = try #require(Self.top(body))
        #expect(abs((body.offsetDistance(of: Vec3(0.5, 1, 0), from: top) ?? 0) + 0.5) < 1e-9)
        #expect(abs((body.offsetDistance(of: Vec3(1.3, 1, 0), from: top) ?? 0) - 0.3) < 1e-9)
    }

    @Test("model_solid takes an offset step")
    func agentStep() throws {
        let args: [String: AgentJSON] = ["steps": .array([
            .object(["draw": .string("rectangle"), "on": .string("ground"), "center": .array([.number(0), .number(0), .number(0)]),
                     "width": .number(2), "height": .number(2)]),
            .object(["offset": .string("last"), "distance": .number(-0.05), "round": .bool(true)]),
        ])]
        guard case .success(.modelSolid(_, let call)) = AgentTools.modelerRequest(args, document: nil) else {
            Issue.record("not parsed")
            return
        }
        #expect(call.steps.last == .offset(.last, by: -0.05, round: true))
    }

    // MARK: The Offset tool in the modelling view

    static func session() throws -> ModelerSession {
        var s = ModelerSession(body: try block())
        s.grid = 0
        s.setTool(.offset)
        return s
    }

    static func ray(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 5, z), direction: Vec3(0, -1, 0))
    }

    static let at = CGPoint(x: 100, y: 100)

    @Test("F picks Offset; its tooltip and menu row say so")
    func letter() {
        #expect(ModelerTool.tool(forLetter: "f") == .offset)
        #expect(ModelerTool.offset.help == "Offset (F)")
    }

    @Test("Click a face and move in: the copy follows inside, the distance from the outline")
    func followsThePointer() throws {
        var s = try Self.session()
        let r = Self.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        s.move(Self.ray(0.7, 0), at: Self.at)
        guard case .offset(_, _, let d, _, let outline, _)? = s.draft else {
            Issue.record("no offset under way")
            return
        }
        #expect(abs(d + 0.3) < 1e-9)
        #expect(s.readout == "0.3 m in")
        #expect(outline.count == 5)
        #expect(outline.allSatisfy { abs(abs($0.x) - 0.7) < 1e-9 && abs(abs($0.z) - 0.7) < 1e-9 })
    }

    @Test("A typed distance with a unit lands exactly, inside the way the pointer went, one step")
    func typed() throws {
        var s = try Self.session()
        let top = try #require(Self.top(s.body))
        let r = Self.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        s.move(Self.ray(0.8, 0), at: Self.at)
        for ch in "50mm" { _ = s.type(ch) }
        let steps = s.enter()
        #expect(steps == [.offset(.id(top), by: -0.05, round: false)])
        #expect(s.draft == nil)
    }

    @Test("Moved outside a solid's face, the distance follows and nothing is drawn or labelled: there is no face there")
    func outward() throws {
        var s = try Self.session()
        let r = Self.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        // Still on the top's plane, past its edge.
        s.move(Self.ray(1.25, 0), at: Self.at)
        guard case .offset(_, _, let d, _, _, _)? = s.draft else {
            Issue.record("no offset under way")
            return
        }
        #expect(abs(d - 0.25) < 1e-9)
        #expect(s.draft?.outline.isEmpty == true && s.readout == nil)
        #expect(s.refusal == "No face there to draw on")
    }

    @Test("Round corners toggles, carries into the step and redraws the copy under way")
    func roundToggle() throws {
        var s = try Self.session()
        let r = Self.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        s.move(Self.ray(0.75, 0), at: Self.at)
        let sharp = s.draft?.outline.count ?? 0
        s.toggleRoundCorners()
        #expect(s.roundsCorners)
        #expect((s.draft?.outline.count ?? 0) > sharp)
        let steps = s.press(Self.ray(0.75, 0), at: Self.at)
        guard case .offset(_, let d, true, _)? = steps?.first else {
            Issue.record("not a rounded offset: \(String(describing: steps))")
            return
        }
        #expect(abs(d + 0.25) < 1e-9)
    }

    @Test("A double click offsets the face clicked by the last distance again")
    func doubleClickRepeats() throws {
        var s = try Self.session()
        let r = Self.ray(0, 0)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        _ = s.release(r, at: Self.at)
        s.move(Self.ray(0.9, 0), at: Self.at)
        let first = s.press(Self.ray(0.9, 0), at: Self.at)
        #expect(first != nil)
        var body = s.body
        let made = try body.run(try #require(first))
        s.replaceBody(body)
        let inset = try #require(made.last)
        let again = s.doubleClick(Self.ray(0, 0), at: Self.at)
        guard case .offset(.id(inset), let d, false, _)? = again?.first, again?.count == 1 else {
            Issue.record("not the last offset again: \(String(describing: again))")
            return
        }
        #expect(abs(d + 0.1) < 1e-9)
    }
}
