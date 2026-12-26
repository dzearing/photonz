import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Everything drawn on a rounded or bevelled model is picked where it is
/// drawn: the loop round a face runs along its rounded corner, the round's
/// surface is picked with faces on, and both ends of its curve are points
/// (found by a fresh pair of eyes on 2026-12-25, on a box with one upright
/// edge rounded).
@Suite("Modeler picking everything seen on a rounded model")
struct ModelerSeenPickingTests {

    /// The box the fault was found on, 2.5 x 1 x 1.25 m, with its upright
    /// edge at x 2.5, z 1 softened, and another at x 0, z 1 when asked.
    static func box(_ size: Double = 0.386, _ shape: ModelerSoftening.Shape = .round, second: Double? = nil) throws
        -> (body: ModelerBody, upright: Int, other: Int) {
        var body = try ModelerSoftenTests.box(2.5, 1.25, 1)
        let a = try #require(ModelerSoftenTests.edge(body, Vec3(2.5, 0, 1), Vec3(2.5, 1.25, 1)))
        let b = try #require(ModelerSoftenTests.edge(body, Vec3(0, 0, 1), Vec3(0, 1.25, 1)))
        try body.soften([a], ModelerSoftening(shape, size: size))
        if let second { try body.soften([b], ModelerSoftening(shape, size: second)) }
        return (body, a, b)
    }

    static func session(_ body: ModelerBody, _ mode: ModelerPickKind? = nil) -> ModelerSession {
        var s = ModelerSoftPickingTests.session(body)
        s.setPickMode(mode)
        return s
    }

    static func ray(_ eye: Vec3, _ at: Vec3) -> ModelerRay { ModelerSoftPickingTests.ray(eye, to: at) }

    static func face(_ body: ModelerBody, _ normal: Vec3) throws -> Int { try ModelerSoftPickingTests.face(body, normal: normal) }

    static func top(_ body: ModelerBody, _ e: Int) -> Int {
        guard let edge = body.edges[e] else { return -1 }
        return body.position(edge.start).y > body.position(edge.end).y ? edge.start : edge.end
    }

    static func several(_ s: ModelerSession) throws -> ModelerPickFacts.SeveralFacts {
        guard case .several(let f) = s.pickFacts else {
            Issue.record("not several: \(s.pickFacts)")
            throw ModelerError.nothingPicked
        }
        return f
    }

    /// Whether the lit lines join end to end into one closed run.
    static func closes(_ runs: [[Vec3]]) -> Bool {
        guard runs.count > 1 else { return false }
        let ends: [Vec3] = runs.flatMap { [$0[0], $0[$0.count - 1]] }
        return ends.allSatisfy { p in ends.count { ($0 - p).length < 1e-6 } == 2 }
    }

    // MARK: The loop

    @Test("Double click any edge round the top: the loop closes along the curve, counted and measured",
          arguments: [Vec3(1, 1.25, 1), Vec3(1.2, 1.25, 0), Vec3(0, 1.25, 0.4), Vec3(2.5, 1.25, 0.3)])
    func loopRoundTop(at: Vec3) throws {
        let (body, upright, _) = try Self.box()
        var s = Self.session(body)
        // Aimed from above and a little inside, so the top is the face under it.
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), at + (Vec3(1.25, 1.25, 0.5) - at) * 0.005))
        #expect(s.pickedParts[.edge(upright)] == [.end(edge: upright, vertex: Self.top(body, upright))])
        let marks = s.pickMarks()
        #expect(marks.edges.count == 5)
        #expect(Self.closes(marks.edges))
        let facts = try Self.several(s)
        #expect(facts.edges == 5)
        let straight: Double = 7 - 2 * 0.386
        let true5: Double = straight + Double.pi / 2 * 0.386
        #expect(abs(facts.length - true5) < 0.002, "\(facts.length) against \(true5)")
    }

    @Test("Double click the curve itself: the same loop")
    func loopFromCurve() throws {
        let (body, upright, _) = try Self.box()
        let c = 0.386 * (1 - 1 / 2.0.squareRoot())
        let mid = Vec3(2.5 - c, 1.25, 1 - c)
        for mode in [nil, ModelerPickKind.edge] {
            var s = Self.session(body, mode)
            s.pickLoop(Self.ray(mid + Vec3(0.6, 3, 0.6), mid))
            #expect(s.picks.contains(.edge(upright)))
            #expect(try Self.several(s).edges == 5)
            #expect(Self.closes(s.pickMarks().edges))
        }
    }

    @Test("The loop round the face beside the round closes along the round's side")
    func loopRoundFront() throws {
        let (body, upright, _) = try Self.box()
        let front = try Self.face(body, Vec3(0, 0, 1))
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1, 0.6, 5), Vec3(1, 1.245, 1)))
        #expect(s.pickedParts[.edge(upright)] == [.side(edge: upright, face: front)])
        #expect(Self.closes(s.pickMarks().edges))
        #expect(abs(try Self.several(s).length - 2 * (1.25 + 2.5 - 0.386)) < 1e-6)
    }

    @Test("Two rounds of different sizes, and bevels: the loop closes along both",
          arguments: [ModelerSoftening.Shape.round, .bevel])
    func loopTwo(shape: ModelerSoftening.Shape) throws {
        let (body, a, b) = try Self.box(0.386, shape, second: 0.15)
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), Vec3(1.2, 1.25, 0.004)))
        #expect(s.pickedParts[.edge(a)] == [.end(edge: a, vertex: Self.top(body, a))])
        #expect(s.pickedParts[.edge(b)] == [.end(edge: b, vertex: Self.top(body, b))])
        #expect(Self.closes(s.pickMarks().edges))
        let facts = try Self.several(s)
        #expect(facts.edges == 6)
        let k = shape == .round ? Double.pi / 2 : 2.0.squareRoot()
        let want: Double = 7 - 2 * 0.536 + k * 0.536
        #expect(abs(facts.length - want) < 0.003)
    }

    @Test("Two loops that both run along one round, added with Shift, keep both its ends lit")
    func twoLoops() throws {
        let (body, upright, _) = try Self.box()
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), Vec3(1.2, 1.25, 0.004)))
        s.pickLoop(Self.ray(Vec3(1.25, -5, 0.5), Vec3(1.2, 0, 0.004)), .add)
        #expect(s.pickedParts[.edge(upright)]?.count == 2)
        #expect(try Self.several(s).edges == 10)
        // Command takes one away again and leaves the other whole.
        s.pickLoop(Self.ray(Vec3(1.25, -5, 0.5), Vec3(1.2, 0, 0.004)), .remove)
        #expect(try Self.several(s).edges == 5)
        #expect(Self.closes(s.pickMarks().edges))
    }

    @Test("A band cut round the box runs on across the round")
    func bandAcross() throws {
        var (body, _, _) = try Self.box()
        body.softenings = nil
        let corners = [Vec3(0, 0.6, 1), Vec3(2.5, 0.6, 1), Vec3(2.5, 0.6, 0), Vec3(0, 0.6, 0)]
        for (i, normal) in [Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 0, -1), Vec3(-1, 0, 0)].enumerated() {
            _ = try body.split(try Self.face(body, normal), from: corners[i], to: corners[(i + 1) % 4])
        }
        let uprights = body.edges.keys.filter { id in
            guard let e = body.edges[id] else { return false }
            let a = body.position(e.start), b = body.position(e.end)
            return [a, b].allSatisfy { abs($0.x - 2.5) < 1e-9 && abs($0.z - 1) < 1e-9 }
        }
        #expect(uprights.count == 2)
        try body.soften(uprights, ModelerSoftening(.round, size: 0.2))
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1.2, 1, 5), Vec3(1.2, 0.6, 1)))
        #expect(try Self.several(s).edges == 5)
        #expect(Self.closes(s.pickMarks().edges))
    }

    // MARK: What works on the loop

    @Test("Round on the loop rounds its sharp edges and leaves the round it runs along as it was")
    func roundTheLoop() throws {
        let (body, upright, _) = try Self.box()
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), Vec3(1.2, 1.25, 0.004)))
        #expect(s.bevelEdges(from: s.worked).count == 4)
        #expect(!s.bevelEdges(from: s.worked).contains(upright))
    }

    @Test("Offset takes the picked loop, and Delete and Move leave the round's far end alone")
    func offsetAndMoveTheLoop() throws {
        let (body, upright, _) = try Self.box()
        let top = try Self.face(body, Vec3(0, 1, 0))
        var s = Self.session(body)
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), Vec3(1.2, 1.25, 0.004)))
        #expect(body.offsetSource(for: s.worked)?.face == top)
        #expect(body.corners(of: s.worked).count == 4)
        let taken = s.deletePick()
        let steps = try #require(taken)
        guard case .delete(let picks, _)? = steps.first else { Issue.record("no delete"); return }
        #expect(!picks.contains(.edge(upright)))
    }

    // MARK: Faces

    @Test("With faces on, a click on the rounded surface picks it, lit as a surface",
          arguments: [ModelerSoftening.Shape.round, .bevel])
    func facesPickTheRound(shape: ModelerSoftening.Shape) throws {
        let (body, a, b) = try Self.box(0.386, shape, second: 0.15)
        for (edge, r, x) in [(a, 0.386, 2.5), (b, 0.15, 0.0)] {
            let c = shape == .round ? r * (1 - 1 / 2.0.squareRoot()) : r / 2
            let mid = Vec3(x > 1 ? x - c : c, 0.6, 1 - c)
            var s = Self.session(body, .face)
            let at = Self.ray(mid + Vec3(x > 1 ? 3 : -3, 0.4, 3), mid)
            s.move(at, at: .zero)
            #expect(s.hoverPick == .edge(edge))
            s.pick(at)
            #expect(s.picks == [.edge(edge)])
            #expect(s.pickedParts[.edge(edge)] == [.round(edge: edge)])
            #expect(s.litSurfaces == ["Round\(edge)"])
            guard case .edge(let facts) = s.pickFacts else { Issue.record("\(s.pickFacts)"); continue }
            #expect(facts.name == shape.title)
            // The flat face beside it as well: two faces.
            s.pick(Self.ray(Vec3(1.2, 0.6, 5), Vec3(1.2, 0.6, 1)), .add)
            #expect(try Self.several(s).faces == 2)
            #expect(ModelerPickFacts.countText(s.picks, parts: s.pickedParts, in: s.picker) == "2 faces")
        }
    }

    @Test("With only edges on, a click on the round's surface picks the edge it stands for, and says edge")
    func edgesPickTheRoundAsAnEdge() throws {
        let (body, edge, _) = try Self.box(0.386)
        var s = Self.session(body, .edge)
        let c = 0.386 * (1 - 0.5.squareRoot())
        let mid = Vec3(2.5 - c, 0.6, 1 - c)
        s.pick(Self.ray(mid + Vec3(3, 0.4, 3), mid))
        #expect(s.picks == [.edge(edge)])
        #expect(ModelerPickFacts.countText(s.picks, parts: s.pickedParts, in: s.picker, mode: s.pickMode) == "1 edge")
        guard case .edge(let facts) = s.pickFacts else { Issue.record("\(s.pickFacts)"); return }
        #expect(!facts.isSurface)
    }

    @Test("With faces on, the patch where rounds meet picks as one surface")
    func facesPickThePatch() throws {
        var body = try ModelerSoftenTests.box()
        let ends: [(Vec3, Vec3)] = [(Vec3(0, 1, 0), Vec3(1, 1, 0)), (Vec3(1, 1, 0), Vec3(1, 1, 1)), (Vec3(1, 0, 0), Vec3(1, 1, 0))]
        let es = ends.compactMap { ModelerSoftenTests.edge(body, $0.0, $0.1) }
        #expect(es.count == 3)
        try body.soften(es, ModelerSoftening(.round, size: 0.2))
        var s = Self.session(body, .face)
        let ball = Vec3(0.8, 0.8, 0.2) + Vec3(1, 1, -1).normalized * 0.2
        s.pick(Self.ray(ball + Vec3(1, 1, -1), ball))
        #expect(try Self.several(s).faces == 1)
        #expect(Set(s.bevelEdges(from: s.worked)) == Set(es))
    }

    // MARK: Points

    @Test("With points on, each end of a softened edge's curves has a dot and is picked",
          arguments: [ModelerSoftening.Shape.round, .bevel])
    func points(shape: ModelerSoftening.Shape) throws {
        let (body, _, _) = try Self.box(0.386, shape, second: 0.15)
        var s = Self.session(body, .vertex)
        let shown = s.picker.visiblePoints(camera: .framing(.zero, Vec3(2.5, 1.25, 1)), in: CGSize(width: 900, height: 700), throughFaces: true)
        #expect(shown.count == 12, "four sharp corners and eight ends")
        for want in [Vec3(2.114, 1.25, 1), Vec3(2.5, 1.25, 0.614), Vec3(0.15, 1.25, 1), Vec3(0, 1.25, 0.85)] {
            let at = Self.ray(want + (want - Vec3(1.25, 0.6, 0.5)), want)
            s.move(at, at: .zero)
            #expect(s.hoverPick?.kind == .vertex)
            s.pick(at)
            let p = try #require(s.pickMarks().points.first)
            #expect((p - want).length < 1e-9)
            guard case .vertex(let facts) = s.pickFacts else { Issue.record("\(s.pickFacts)"); continue }
            #expect((facts.position - want).length < 1e-9)
            #expect(facts.name == (shape == .round ? "End of round" : "End of bevel"))
        }
    }

    @Test("The top's points are the ones drawn on it, and points, edges and faces turn into one another")
    func conversions() throws {
        let (body, upright, _) = try Self.box()
        let top = try Self.face(body, Vec3(0, 1, 0))
        var s = Self.session(body, .face)
        s.pick(Self.ray(Vec3(1, 5, 0.6), Vec3(1, 1.25, 0.5)))
        #expect(s.picks == [.face(top)])
        s.setPickMode(.vertex)
        #expect(s.picks.count == 5)
        #expect(s.pickMarks().points.count == 5)
        #expect(s.pickMarks().points.allSatisfy { ($0 - Vec3(2.5, 1.25, 1)).length > 0.3 })
        s.setPickMode(.edge)
        #expect(try Self.several(s).edges == 5)
        s.setPickMode(.face)
        #expect(s.picks == [.face(top)])
        // The round goes to its four lines and back.
        s.pickExactly([.edge(upright)])
        s.setPickMode(.edge)
        #expect(try Self.several(s).edges == 4)
        s.setPickMode(.vertex)
        #expect(s.picks.count == 4)
        s.setPickMode(.face)
        #expect(s.pickedParts[.edge(upright)] == [.round(edge: upright)])
    }

    @Test("Double click a round's end with points on picks the points round the face")
    func pointLoop() throws {
        let (body, _, _) = try Self.box()
        var s = Self.session(body, .vertex)
        s.pickLoop(Self.ray(Vec3(1.25, 5, 0.5), Vec3(2.1135, 1.25, 0.9995)))
        #expect(s.picks.count == 5)
    }

    @Test("A picked end follows its round's size, and is the corner again once that is sharp")
    func pointsFollow() throws {
        let (body, upright, _) = try Self.box()
        var s = Self.session(body, .vertex)
        let want = Vec3(2.114, 1.25, 1)
        s.pick(Self.ray(want + Vec3(-0.5, 2, 2), want))
        var bigger = body
        try bigger.soften([upright], ModelerSoftening(.round, size: 0.2))
        s.replaceBody(bigger)
        #expect((try #require(s.pickMarks().points.first) - Vec3(2.3, 1.25, 1)).length < 1e-9)
        bigger.unsoften([upright])
        s.replaceBody(bigger)
        #expect(s.picks == [.vertex(Self.top(body, upright))])
    }

    @Test("A place typed for a round's end lands there or is not offered")
    func typedPlace() throws {
        let (body, _, _) = try Self.box()
        var s = Self.session(body, .vertex)
        let want = Vec3(2.114, 1.25, 1)
        s.pick(Self.ray(want + Vec3(-0.5, 2, 2), want))
        let pick = try #require(s.picked)
        for value in ModelerBoxValue.places {
            let to = value.read((want, want)) + 0.05
            guard let steps = ModelerPickFacts.pointSteps(value, to: to, of: pick, in: body) else { continue }
            var trial = body
            try trial.run(steps)
            let now = try #require(ModelerPicker(trial).place(of: pick))
            #expect(abs(value.read((now, now)) - to) < 1e-6)
        }
    }

    // MARK: A box dragged, and everything joined

    @Test("Select's box takes what is drawn in it: the curve, its ends and the round, never the sharp corner")
    func boxPick() throws {
        let (body, upright, _) = try Self.box()
        let size = CGSize(width: 900, height: 700)
        let camera = ModelerCamera.framing(.zero, Vec3(2.5, 1.25, 1))
        let all = CGPoint(x: 900, y: 700)
        var s = Self.session(body, .vertex)
        s.pickBox(from: .zero, to: all, camera: camera, size: size, .replace, over: [])
        #expect(s.picks.count == 10)
        s = Self.session(body, .edge)
        s.pickBox(from: .zero, to: all, camera: camera, size: size, .replace, over: [])
        #expect(try Self.several(s).edges == 15)
        s = Self.session(body, .face)
        s.pickBox(from: .zero, to: all, camera: camera, size: size, .replace, over: [])
        #expect(try Self.several(s).faces == 7)
        // A small box touching only the middle of the round.
        let c = 0.386 * (1 - 1 / 2.0.squareRoot())
        let eye = ModelerCamera(target: Vec3(1.25, 0.6, 0.5), yaw: .pi / 4, pitch: 0.3, distance: 6)
        let at = try #require(eye.project(Vec3(2.5 - c, 0.6, 1 - c), in: size))
        s.pickBox(from: CGPoint(x: at.x + 2, y: at.y - 2), to: CGPoint(x: at.x - 2, y: at.y + 2), camera: eye, size: size, .replace, over: [])
        #expect(s.picks.contains(.edge(upright)))
    }

    @Test("A triple click takes everything joined, as it is drawn")
    func joined() throws {
        let (body, _, _) = try Self.box()
        var s = Self.session(body, .face)
        s.pickConnected(Self.ray(Vec3(1.2, 0.6, 5), Vec3(1.2, 0.6, 1)))
        #expect(try Self.several(s).faces == 7)
        s.clearPick()
        guard case .model(let model) = s.pickFacts else { Issue.record("\(s.pickFacts)"); return }
        #expect(model.faces == 7, "the model counts the faces a person can pick")
        s = Self.session(body, .vertex)
        s.pickConnected(Self.ray(Vec3(1.2, 0.6, 5), Vec3(1.2, 0.6, 1)))
        #expect(s.picks.count == 10)
        #expect(body.corners(of: s.worked).count == 8, "moved, the whole box goes")
    }

    @Test("Where a round runs into a step's wall, the wall's edge is drawn down to the round, and the loop closes there")
    func roundIntoAWall() throws {
        // A round along the back of the top, and half the back pushed out:
        // the step's edge starts where the round leaves the top, not above it.
        var body = try ComboStart.oneRound.body()
        var none: ComboRandom?
        let cut = try #require(Combo.step(.line, on: Combo.defaultFace(body), in: body, rng: &none))
        try body.run([cut])
        try body.run([.pushPull(.id(9), by: 0.4, newFace: false)])
        let picker = ModelerPicker(body)
        #expect(Combo.unpicked(picker).isEmpty, "\(Combo.unpicked(picker))")
    }

    // MARK: Every line and point of every softened body

    @Test("On boxes softened every way, each line's ends are points that can be picked, and the loop round each face closes")
    func everyFace() throws {
        let sets: [[(Int, ModelerSoftening)]] = [
            [(0, .init(.round, size: 0.2)), (1, .init(.round, size: 0.1))],
            [(0, .init(.bevel, size: 0.2)), (5, .init(.round, size: 0.1))],
            [(0, .init(.round, size: 0.2)), (1, .init(.round, size: 0.2)), (2, .init(.round, size: 0.2)), (3, .init(.round, size: 0.2))],
            (0..<12).map { ($0, .init(.round, size: 0.15)) },
            (0..<12).map { ($0, .init(.bevel, size: 0.15)) },
        ]
        for (n, set) in sets.enumerated() {
            var body = try ModelerSoftenTests.box()
            let edges = body.edges.keys.sorted()
            for (i, soft) in set { try body.soften([edges[i]], soft) }
            let picker = ModelerPicker(body)
            #expect(Combo.unpicked(picker).isEmpty, "set \(n): \(Combo.unpicked(picker))")
        }
    }
}
