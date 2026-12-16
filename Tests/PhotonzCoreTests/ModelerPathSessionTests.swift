import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The hand's Follow Path in the modelling view: the Path tool draws a path
/// in 3D from a point of a face (its first run snaps square off the face),
/// the Helix tool makes a spiral from a typed radius, rise and turns, and the
/// Follow Path tool takes the picked face along the path clicked (or round
/// the face clicked) in one step.
@Suite("Modeler paths and Follow Path by hand")
struct ModelerPathSessionTests {

    static let view = CGSize(width: 800, height: 600)

    static func aim(_ s: ModelerSession, _ p: Vec3) throws -> (ModelerRay, CGPoint) {
        let pt = try #require(s.camera.project(p, in: view))
        return (s.camera.ray(at: pt, in: view), pt)
    }

    static func press(_ s: inout ModelerSession, _ p: Vec3) throws -> [ModelerStep]? {
        let (ray, pt) = try aim(s, p)
        s.move(ray, at: pt)
        let steps = s.press(ray, at: pt)
        if steps != nil { return steps }
        return s.release(ray, at: pt)
    }

    static func hover(_ s: inout ModelerSession, _ p: Vec3) throws {
        let (ray, pt) = try aim(s, p)
        s.move(ray, at: pt)
    }

    static func typeAndEnter(_ s: inout ModelerSession, _ text: String) -> [ModelerStep]? {
        for ch in text { _ = s.type(ch) }
        return s.enter()
    }

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    /// The L moulding on the ground, seen from above and to the side.
    static func start() throws -> (ModelerSession, Int) {
        var body = ModelerBody()
        let face = try body.draw(.polygon(ModelerFollowFaceTests.lShape), on: .plane(.ground))
        var s = ModelerSession(body: body)
        s.camera = ModelerCamera(target: Vec3(0.5, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 4)
        return (s, face)
    }

    @Test("The Path tool: from the profile's corner the first run stands square off the face, then runs level along an axis, typed lengths exact, Return finishes")
    func drawAPath() throws {
        var (s, face) = try Self.start()
        s.setTool(.path)
        let r1 = try Self.press(&s, Vec3(0, 0, 0))
        #expect(r1 == nil)
        guard case .path(_, _, let points, _)? = s.draft else { Issue.record("no path under way"); return }
        #expect(points.count == 1 && Self.near(points[0], .zero))
        // Straight up off the face: "perpendicular to face".
        try Self.hover(&s, Vec3(0.004, 0.7, 0.003))
        #expect(s.inference?.guide == .faceNormal(face: face))
        #expect(s.inference?.label == "Perpendicular to face")
        let r2 = Self.typeAndEnter(&s, "1")
        #expect(r2 == nil)
        // Level along red at that height.
        try Self.hover(&s, Vec3(0.6, 1.003, 0.004))
        #expect(s.inference?.guide == .axis(.red))
        let r3 = Self.typeAndEnter(&s, "2")
        #expect(r3 == nil)
        let entered = s.enter()
        let steps = try #require(entered)
        guard case .drawPath(let path) = steps.first else { Issue.record("not a path: \(steps)"); return }
        #expect(Self.near(path.start, .zero))
        #expect(path.segments == [.line(to: Vec3(0, 1, 0)), .line(to: Vec3(2, 1, 0))])
        #expect(path.closed == false)
        #expect(s.draft == nil)
    }

    @Test("An arrow key holds an axis for a path's run, any axis, off the ground too")
    func arrowHoldsAnAxis() throws {
        var (s, _) = try Self.start()
        s.setTool(.path)
        _ = try Self.press(&s, Vec3(2, 0, 2))
        #expect(s.holdsAnAxis)
        let held = s.lockAxis(.blue)
        #expect(held)
        try Self.hover(&s, Vec3(2.4, 1.6, 2))
        guard case .path(_, _, _, let to)? = s.draft else { Issue.record("no path"); return }
        #expect(abs(to.x - 2) < 1e-9 && abs(to.z - 2) < 1e-9 && to.y > 1)
    }

    @Test("Follow Path: click the face, click the path; one step, the face and path taken in, and level hold by default")
    func followByHand() throws {
        var (s, face) = try Self.start()
        var body = s.body
        let pid = try body.addPath(ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(0, 1, 0)), .line(to: Vec3(2, 1, 0))]))
        s.replaceBody(body)
        s.setTool(.followPath)
        let r4 = try Self.press(&s, Vec3(0.05, 0, 0.01))
        #expect(r4 == nil)
        #expect(s.picks == [.face(face)])
        let stepsRaw = try Self.press(&s, Vec3(1, 1, 0))
        let steps = try #require(stepsRaw)
        #expect(steps == [.followFace(.id(face), along: .path(pid), hold: .level, capped: true)])
        try body.run(steps)
        s.replaceBody(body)
        #expect(body.sweeps?.count == 1)
        #expect(s.picks.isEmpty)
        // Option tapped: the next one turns with the path instead.
        s.toggleSweepHold()
        #expect(s.sweepHold == .follow)
    }

    @Test("Follow Path with a face already picked by Select goes straight to the path; clicking another face goes round its outline")
    func followRoundAFace() throws {
        var body = ModelerBody()
        let room = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 4), Vec3(0, 0, 4)]), on: .plane(.ground))
        let profile = try body.draw(.polygon([Vec3(2, 0, 0), Vec3(2, 0.6, 0), Vec3(2, 0.6, -0.6), Vec3(2, 0, -0.6)]), on: nil)
        var s = ModelerSession(body: body)
        s.camera = ModelerCamera(target: Vec3(2, 0, 2), yaw: 0.5, pitch: 0.6, distance: 9)
        let (ray, pt) = try Self.aim(s, Vec3(2, 0.4, -0.4))
        s.pick(ray)
        #expect(s.picks == [.face(profile)])
        s.setTool(.followPath)
        let stepsRaw = try Self.press(&s, Vec3(2, 0, 2))
        let steps = try #require(stepsRaw)
        #expect(steps == [.followFace(.id(profile), along: .loop(room), hold: .level, capped: true)])
        try body.run(steps)
        #expect(body.sweeps?.first?.value.path.closed == true)
    }

    @Test("Follow Path from a line by hand: click the line, then the path; the step names the line as the profile")
    func followFromALine() throws {
        var body = ModelerBody()
        let line = try body.addPath(ModelerSweepPath(start: Vec3(0.75, 0, 0.5), segments: [.line(to: Vec3(1.25, 0, 0.5))]))
        let sq = [Vec3(0.75, 0, -0.5), Vec3(1.25, 0, -0.5), Vec3(1.25, 0.5, -0.5), Vec3(0.75, 0.5, -0.5)]
        _ = try body.addPath(ModelerSweepPath(start: sq[0], segments: sq.dropFirst().map { .line(to: $0) }, closed: true))
        let pid = try body.addPath(ModelerSweepPath(start: Vec3(1, 0, 0.5), segments: [.line(to: Vec3(1, 0, -0.5))]))
        var s = ModelerSession(body: body)
        s.camera = ModelerCamera(target: Vec3(1, 0, 0), yaw: 0.6, pitch: 0.5, distance: 5)
        s.setTool(.followPath)
        let first = try Self.press(&s, Vec3(1.15, 0, 0.5))
        #expect(first == nil)
        #expect(s.followProfile == line)
        let stepsRaw = try Self.press(&s, Vec3(1, 0, 0))
        let steps = try #require(stepsRaw)
        #expect(steps == [.followFace(.id(line), along: .path(pid), hold: .level, capped: true)])
        try body.run(steps)
        #expect(body.sweeps?.count == 1)
        #expect(ModelerSession.followNotice(steps, before: s.body, after: body) == "Blended 2 shapes")
    }

    @Test("Follow Path with no face picked: a click on a path or empty ground does nothing")
    func nothingPickedNothingDone() throws {
        var (s, _) = try Self.start()
        s.setTool(.followPath)
        let r5 = try Self.press(&s, Vec3(3, 0, 3))
        #expect(r5 == nil)
        #expect(s.picks.isEmpty)
    }

    @Test("The Helix tool: a centre, a typed radius, then the rise and turns typed; a minus on the turns makes it left handed")
    func helix() throws {
        var (s, _) = try Self.start()
        s.setTool(.helix)
        let r6 = try Self.press(&s, Vec3(2, 0, 2))
        #expect(r6 == nil)
        let r7 = Self.typeAndEnter(&s, "1")
        #expect(r7 == nil)
        guard case .helix(_, _, let rim?, _, _)? = s.draft else { Issue.record("no rim"); return }
        #expect(abs((rim - Vec3(2, 0, 2)).length - 1) < 1e-9)
        // The pointer lifts the rise; the readout says rise and turns.
        try Self.hover(&s, Vec3(3, 1.4, 2))
        #expect(s.readout?.contains("2 turns") == true)
        let stepsRaw = Self.typeAndEnter(&s, "3, 2")
        let steps = try #require(stepsRaw)
        guard case .drawPath(let path) = steps.first, case .helix(let centre, let axis, let turns, let rise, let left) = path.segments.first else {
            Issue.record("not a helix: \(steps)")
            return
        }
        #expect(Self.near(centre, Vec3(2, 0, 2)) && Self.near(axis, Vec3(0, 1, 0)))
        #expect(turns == 2 && rise == 3 && left == false)
        #expect(Self.near(path.start, rim))

        s.setTool(.helix)
        _ = try Self.press(&s, Vec3(2, 0, 2))
        _ = Self.typeAndEnter(&s, "0.5")
        let leftyRaw = Self.typeAndEnter(&s, "-3, -1.5")
        let lefty = try #require(leftyRaw)
        guard case .drawPath(let p2) = lefty.first, case .helix(_, _, let t2, let r2, let l2) = p2.segments.first else {
            Issue.record("not a helix")
            return
        }
        #expect(t2 == 1.5 && r2 == -3 && l2 == true)
    }

    @Test("The Eraser takes a drawn path away")
    func eraseAPath() throws {
        var (s, _) = try Self.start()
        var body = s.body
        let pid = try body.addPath(ModelerSweepPath(start: Vec3(1, 0.5, 1), segments: [.line(to: Vec3(2, 0.5, 1))]))
        s.replaceBody(body)
        s.setTool(.eraser)
        let r8 = try Self.press(&s, Vec3(1.5, 0.5, 1))
        #expect(r8 == [.erasePath(pid)])
    }

    @Test("The three tools have their keys and names")
    func keys() {
        #expect(ModelerTool.tool(forLetter: "a") == .path)
        #expect(ModelerTool.tool(forLetter: "x") == .helix)
        #expect(ModelerTool.tool(forLetter: "u") == .followPath)
        #expect(ModelerTool.followPath.help == "Follow Path (U)")
    }
}

extension ModelerPathSessionTests {
    @Test("The view says when a face was stood square or a bend trimmed; the right-click row picks the face with Follow Path in hand")
    func noticesAndRightClick() throws {
        var (s, face) = try Self.start()
        var body = s.body
        let pid = try body.addPath(ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(2, 0, 0))]))
        s.replaceBody(body)
        let steps: [ModelerStep] = [.followFace(.id(face), along: .path(pid), hold: .follow, capped: true)]
        let before = body
        try body.run(steps)
        #expect(ModelerSession.followNotice(steps, before: before, after: body) == "Stood square to the path")
        #expect(ModelerSession.followNotice(stoodSquare: false, trims: 0) == nil)
        #expect(ModelerSession.followNotice(stoodSquare: true, trims: 2) == "Trimmed 2 tight bends")

        let (ray, _) = try Self.aim(s, Vec3(0.05, 0, 0.01))
        let followed = s.followFrom(ray)
        #expect(followed)
        #expect(s.tool == .followPath && s.picks == [.face(face)])
        let (away, _) = try Self.aim(s, Vec3(3, 0, 3))
        var t = s
        t.setTool(.select)
        let missed = t.followFrom(away)
        #expect(!missed)
        #expect(t.tool == .select)
    }
}
