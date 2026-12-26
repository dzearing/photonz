import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A rounded edge is the edges you see (the user, 2026-12-17: "click the new
/// edge it created, selects some non beveled edge that's floating in
/// space"). The body keeps its sharp edge and only builds the round when it
/// is drawn, so picking, highlighting, the panel and snapping all work on
/// the lines the round is drawn with, never on the old sharp corner.
@Suite("Modeler picking and snapping on a rounded edge")
struct ModelerSoftPickingTests {

    /// A 1 m box with its top front edge (along x at y 1, z 0) rounded
    /// 0.2 m, and that edge's id.
    static func rounded(_ shape: ModelerSoftening.Shape = .round, size: Double = 0.2) throws -> (ModelerBody, Int) {
        var body = try ModelerSoftenTests.box()
        let edge = try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        try body.soften([edge], ModelerSoftening(shape, size: size))
        return (body, edge)
    }

    static func session(_ body: ModelerBody) -> ModelerSession {
        var s = ModelerSession(body: body)
        s.grid = 0
        s.setTool(.select)
        return s
    }

    /// A ray from `eye` through `at`.
    static func ray(_ eye: Vec3, to at: Vec3) -> ModelerRay {
        ModelerRay(origin: eye, direction: (at - eye).normalized)
    }

    static func face(_ body: ModelerBody, normal: Vec3) throws -> Int {
        try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { return (p.normal - normal).length < 1e-9 }
            return false
        }?.key)
    }

    static let top = ModelerPlane(origin: Vec3(0, 1, 0), normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
    static let left = ModelerPlane(origin: Vec3(0, 0, 0), normal: Vec3(-1, 0, 0), u: Vec3(0, 0, 1))

    /// Whether `run` lies along the old sharp corner (y 1, z 0).
    static func onGhost(_ p: Vec3) -> Bool { abs(p.y - 1) < 1e-6 && abs(p.z) < 1e-6 }

    static func same(_ run: [Vec3], _ a: Vec3, _ b: Vec3) -> Bool {
        guard let f = run.first, let l = run.last else { return false }
        return ((f - a).length < 1e-9 && (l - b).length < 1e-9) || ((f - b).length < 1e-9 && (l - a).length < 1e-9)
    }

    // MARK: What is drawn

    @Test("No line a rounded box is drawn or picked with runs along the old sharp corner")
    func noGhostLine() throws {
        let (body, edge) = try Self.rounded()
        let picker = ModelerPicker(body)
        #expect(!picker.seenLines.isEmpty)
        for line in picker.seenLines {
            #expect(!line.points.allSatisfy(Self.onGhost), "a line along the old corner: \(line.part)")
        }
        // The round's two sides and two end curves are there, named.
        let parts = Set(picker.seenLines.map(\.part))
        let top = try Self.face(body, normal: Vec3(0, 1, 0)), front = try Self.face(body, normal: Vec3(0, 0, -1))
        #expect(parts.contains(.side(edge: edge, face: top)))
        #expect(parts.contains(.side(edge: edge, face: front)))
        #expect(picker.seenLines.filter { $0.part == .end(edge: edge, vertex: body.edges[edge]?.start ?? -1) }.count == 1)
    }

    // MARK: Clicking

    @Test("Clicking the line where the round meets the top picks that line, lit where it is, and its round")
    func clickSide() throws {
        let (body, edge) = try Self.rounded()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.2)))
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts[.edge(edge)] == [.side(edge: edge, face: top)])
        let marks = s.pickMarks()
        #expect(marks.edges.count == 1)
        #expect(Self.same(marks.edges.first ?? [], Vec3(0, 1, 0.2), Vec3(1, 1, 0.2)))
        // The panel reads the line: its own ends, and the round's soften.
        guard case .edge(let facts) = s.pickFacts else {
            Issue.record("not an edge's facts: \(s.pickFacts)")
            return
        }
        #expect(Self.same([facts.start, facts.end], Vec3(0, 1, 0.2), Vec3(1, 1, 0.2)))
        #expect(abs(facts.length - 1) < 1e-9)
        #expect(facts.name?.contains("round") == true)
        #expect(!facts.isStraight, "a round's line is not a length to type")
        #expect(s.body.softening(of: facts.id) != nil)
    }

    @Test("Clicking the line where the round meets the front picks that one")
    func clickFrontSide() throws {
        let (body, edge) = try Self.rounded()
        let front = try Self.face(body, normal: Vec3(0, 0, -1))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 0.5, -3), to: Vec3(0.5, 0.8, 0)))
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts[.edge(edge)] == [.side(edge: edge, face: front)])
        #expect(Self.same(s.pickMarks().edges.first ?? [], Vec3(0, 0.8, 0), Vec3(1, 0.8, 0)))
    }

    @Test("Clicking the round's end curve picks that curve")
    func clickEnd() throws {
        let (body, edge) = try Self.rounded()
        let start = try #require(body.edges[edge]?.start)
        let v = body.position(start)
        let mid = Vec3(v.x, 0.8 + 0.2 / 2.0.squareRoot(), 0.2 - 0.2 / 2.0.squareRoot())
        var s = Self.session(body)
        let side: Double = v.x < 0.5 ? -3 : 4
        s.pick(Self.ray(Vec3(side, mid.y + 0.2, mid.z - 0.2), to: mid))
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts[.edge(edge)] == [.end(edge: edge, vertex: start)])
        let run = try #require(s.pickMarks().edges.first)
        #expect(run.count > 2, "the end is a curve")
        #expect(run.allSatisfy { abs($0.x - v.x) < 1e-9 })
    }

    @Test("Clicking the curved strip picks the round, lit by its outline; aiming at the old corner does the same")
    func clickStrip() throws {
        let (body, edge) = try Self.rounded()
        var s = Self.session(body)
        let middle = Vec3(0.5, 0.8 + 0.2 / 2.0.squareRoot(), 0.2 - 0.2 / 2.0.squareRoot())
        s.pick(Self.ray(Vec3(0.5, 3, -2), to: middle))
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts[.edge(edge)] == [.round(edge: edge)])
        let marks = s.pickMarks()
        #expect(marks.edges.count == 4, "two sides and two ends")
        for run in marks.edges { #expect(!run.allSatisfy(Self.onGhost)) }
        guard case .edge(let facts) = s.pickFacts else {
            Issue.record("not an edge's facts")
            return
        }
        #expect(facts.name == "Round" && facts.isSurface)

        // Straight through the old corner: it is air, the round behind it is
        // what is there.
        var t = Self.session(body)
        t.pick(Self.ray(Vec3(0.5, 3, -3), to: Vec3(0.5, 1, 0)))
        #expect(t.picks == [.edge(edge)])
        #expect(t.pickedParts[.edge(edge)] == [.round(edge: edge)])
    }

    @Test("A sharp edge beside the round is lit only as far as it is drawn")
    func cutBackNeighbour() throws {
        let (body, _) = try Self.rounded()
        let side = try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 0), Vec3(0, 1, 1)))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(-3, 3, 0.6), to: Vec3(0, 1, 0.6)))
        #expect(s.picks == [.edge(side)])
        #expect(Self.same(s.pickMarks().edges.first ?? [], Vec3(0, 1, 0.2), Vec3(0, 1, 1)))
    }

    @Test("Shift adds a second line of the same round; picking elsewhere clears what was lit")
    func addAndClear() throws {
        let (body, edge) = try Self.rounded()
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.2)))
        #expect(s.pickedParts.count == 1)
        s.clearPick()
        #expect(s.pickedParts.isEmpty)
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.2)))
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.7)), .add)
        #expect(s.picks.count == 2)
        #expect(s.pickedParts[.edge(edge)] != nil)
    }

    @Test("Picked by a line of its round, then resized or made sharp: the pick stays and is lit as it is drawn now")
    func editsKeepThePick() throws {
        let (body, edge) = try Self.rounded()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.2)))
        var bigger = body
        try bigger.soften([edge], ModelerSoftening(.round, size: 0.3))
        s.replaceBody(bigger)
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts[.edge(edge)] == [.side(edge: edge, face: top)])
        #expect(Self.same(s.pickMarks().edges.first ?? [], Vec3(0, 1, 0.3), Vec3(1, 1, 0.3)))
        var sharp = bigger
        sharp.unsoften([edge])
        s.replaceBody(sharp)
        #expect(s.picks == [.edge(edge)])
        #expect(s.pickedParts.isEmpty)
        #expect(Self.same(s.pickMarks().edges.first ?? [], Vec3(0, 1, 0), Vec3(1, 1, 0)), "sharp again, the edge is the corner")
    }

    @Test("Point mode never picks the old sharp corner")
    func noGhostCorner() throws {
        let (body, edge) = try Self.rounded()
        let e = try #require(body.edges[edge])
        var s = Self.session(body)
        s.setPickMode(.vertex)
        s.pick(Self.ray(Vec3(-2, 3, -2), to: Vec3(0, 1, 0)))
        #expect(!s.picks.contains(.vertex(e.start)) && !s.picks.contains(.vertex(e.end)))
        let shown = s.picker.visiblePoints(camera: .framing(Vec3(0, 0, 0), Vec3(1, 1, 1)), in: CGSize(width: 800, height: 600),
                                           throughFaces: true).map(\.pick)
        #expect(!shown.contains(.vertex(e.start)) && !shown.contains(.vertex(e.end)))
    }

    // MARK: Snapping

    @Test("Drawing on the top snaps to the round's side: its middle and its ends, never the old corner's")
    func snapsToSide() throws {
        let (body, _) = try Self.rounded()
        let picker = ModelerPicker(body)
        let mid = picker.infer(Vec3(0.51, 1, 0.21), on: Self.top, reach: 0.03, grid: 0)
        #expect(mid.kind == .midpoint)
        #expect((mid.point - Vec3(0.5, 1, 0.2)).length < 1e-9)
        let end = picker.infer(Vec3(0.01, 1, 0.19), on: Self.top, reach: 0.03, grid: 0)
        #expect(end.kind == .endpoint)
        #expect((end.point - Vec3(0, 1, 0.2)).length < 1e-9)
        let along = picker.infer(Vec3(0.3, 1, 0.21), on: Self.top, reach: 0.03, grid: 0)
        #expect(along.kind == .onEdge)
        #expect((along.point - Vec3(0.3, 1, 0.2)).length < 1e-9)

        // Where the old corner was there is nothing to land on.
        for p in [Vec3(0.5, 1, 0.01), Vec3(0.01, 1, 0.01), Vec3(0.3, 1, 0.01)] {
            let found = picker.infer(p, on: Self.top, reach: 0.03, grid: 0)
            #expect(!Self.onGhost(found.point), "snapped to the old corner from \(p): \(found.kind)")
        }
    }

    @Test("Drawing on the end face snaps to the middle of the round's curve, on the true curve")
    func snapsToEndCurve() throws {
        let (body, _) = try Self.rounded()
        let picker = ModelerPicker(body)
        let truth = Vec3(0, 0.8 + 0.2 / 2.0.squareRoot(), 0.2 - 0.2 / 2.0.squareRoot())
        let found = picker.infer(truth + Vec3(0, 0.01, 0.01), on: Self.left, reach: 0.03, grid: 0)
        #expect(found.kind == .midpoint)
        #expect((found.point - truth).length < 1e-9)
        let corner = picker.infer(Vec3(0, 0.99, 0.01), on: Self.left, reach: 0.03, grid: 0)
        #expect(!Self.onGhost(corner.point))
    }

    @Test("A line drawn along the top from the round's side runs on to the far edge, not the old corner")
    func crossingsUseSeenLines() throws {
        let (body, _) = try Self.rounded()
        let picker = ModelerPicker(body)
        // From the middle of the top heading to the front: the round's
        // side is the edge it crosses.
        let cross = picker.crossing(from: Vec3(0.5, 1, 0.6), along: Vec3(0, 0, -1), near: Vec3(0.5, 1, 0.21), reach: 0.03,
                                    on: Self.top)
        #expect(cross.map { ($0.point - Vec3(0.5, 1, 0.2)).length < 1e-9 } == true)
        let none = picker.crossing(from: Vec3(0.5, 1, 0.6), along: Vec3(0, 0, -1), near: Vec3(0.5, 1, 0.01), reach: 0.03,
                                   on: Self.top)
        #expect(none == nil || !Self.onGhost(none?.point ?? .zero))
    }

    @Test("The Line tool hovering the round's side says Midpoint at the side's middle")
    func lineToolHover() throws {
        let (body, _) = try Self.rounded()
        var s = Self.session(body)
        s.setTool(.line)
        s.move(Self.ray(Vec3(0.5, 3, 1.5), to: Vec3(0.505, 1, 0.205)), at: CGPoint(x: 10, y: 10))
        #expect(s.inference?.kind == .midpoint)
        #expect(s.inference.map { ($0.point - Vec3(0.5, 1, 0.2)).length < 1e-9 } == true)
        #expect(s.inference?.label == "Midpoint")
    }

    @Test("The Pen's corner snap in space lands on the round's corners, never the old one")
    func cornerAlongRay() throws {
        let (body, _) = try Self.rounded()
        let picker = ModelerPicker(body)
        let at = picker.corner(along: Self.ray(Vec3(-2, 3, -2), to: Vec3(0, 1, 0)), angle: 0.2)
        #expect(at.map(Self.onGhost) != true)
    }

    // MARK: Bevels and corners

    @Test("A bevel's lines pick and snap the same way")
    func bevel() throws {
        let (body, edge) = try Self.rounded(.bevel)
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 3, 2.5), to: Vec3(0.5, 1, 0.2)))
        #expect(s.pickedParts[.edge(edge)] == [.side(edge: edge, face: top)])
        let mid = s.picker.infer(Vec3(0.51, 1, 0.21), on: Self.top, reach: 0.03, grid: 0)
        #expect(mid.kind == .midpoint && (mid.point - Vec3(0.5, 1, 0.2)).length < 1e-9)
        guard case .edge(let facts) = s.pickFacts else { Issue.record("no facts"); return }
        #expect(facts.name?.contains("bevel") == true)
    }

    @Test("Where three rounds meet, the corner patch picks the three rounds, lit by its own outline")
    func cornerPatch() throws {
        var body = try ModelerSoftenTests.box()
        let a = try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        let b = try #require(ModelerSoftenTests.edge(body, Vec3(1, 1, 0), Vec3(1, 1, 1)))
        let c = try #require(ModelerSoftenTests.edge(body, Vec3(1, 0, 0), Vec3(1, 1, 0)))
        try body.soften([a, b, c], ModelerSoftening(.round, size: 0.2))
        let corner = try #require(body.vertices.first { ($0.value.position - Vec3(1, 1, 0)).length < 1e-9 }?.key)
        var s = Self.session(body)
        let ball = Vec3(0.8, 0.8, 0.2) + Vec3(1, 1, -1).normalized * 0.2
        s.pick(Self.ray(ball + Vec3(1, 1, -1).normalized * 3, to: ball))
        #expect(Set(s.picks) == [.edge(a), .edge(b), .edge(c)])
        #expect(s.pickedParts.values.allSatisfy { $0 == [.corner(vertex: corner)] })
        let marks = s.pickMarks()
        #expect(marks.edges.count == 3, "the three curves round the patch")
        for run in marks.edges { #expect(run.allSatisfy { ($0 - Vec3(1, 1, 0)).length > 0.05 }) }
    }

    @Test("A face beside the round is outlined where it is drawn, cut back to the round")
    func faceOutline() throws {
        let (body, _) = try Self.rounded()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        var s = Self.session(body)
        s.pick(Self.ray(Vec3(0.5, 3, 1.5), to: Vec3(0.5, 1, 0.6)))
        #expect(s.picks == [.face(top)])
        let outline = try #require(s.pickMarks().outlines.first)
        #expect(!outline.contains(where: Self.onGhost))
        #expect(outline.allSatisfy { $0.z > 0.2 - 1e-9 })
    }
}
