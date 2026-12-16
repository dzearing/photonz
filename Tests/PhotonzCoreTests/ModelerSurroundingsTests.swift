import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The other parts of a model, round the body being worked on
/// (`ModelerSession.setSurroundings`): a shape drawn on one of their faces
/// lands as a face of its own in that face's plane (a door drawn on a wall
/// from outside sits on the wall, it never cuts it), and drawing snaps to
/// their corners and middles as to the body's own. They are never changed.
@Suite("Modeler surroundings")
struct ModelerSurroundingsTests {

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }
    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    /// A box `w` by `d` on the ground at `centre`, `h` high.
    static func box(_ centre: Vec3 = Vec3(0, 0, 0), w: Double = 2, d: Double = 2, h: Double = 1) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: centre, width: w, height: d), on: nil),
                      .pushPull(.last, by: h, newFace: false)])
        return body
    }

    static func down(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0, -1, 0))
    }

    /// Looking along minus x at the box's +x side from far off.
    static func west(_ y: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(20, y, z), direction: Vec3(-1, 0, 0))
    }

    /// The one face a run of steps makes on an empty body, and its plane.
    static func madeFace(_ steps: [ModelerStep]) throws -> (ModelerBody, ModelerPlane) {
        var body = ModelerBody()
        try body.run(steps)
        #expect(body.faces.count == 1)
        let face = try #require(body.faces.values.first)
        guard case .plane(let plane) = face.surface else {
            Issue.record("not flat")
            throw ModelerError.notAFlatFace
        }
        return (body, plane)
    }

    @Test("A rectangle drawn on another part's top lands as a face of its own up there, not on the ground")
    func rectangleOnAPartsTop() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setSurroundings(try Self.box())
        #expect(session.tool == .rectangle)
        session.press(Self.down(-0.5, -0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.down(0.5, 0.25), at: CGPoint(x: 200, y: 160))
        let made = session.release(Self.down(0.5, 0.25), at: CGPoint(x: 200, y: 160))
        let steps = try #require(made)
        guard case .draw(.polygon(let corners), .air?) = steps.first, steps.count == 1 else {
            Issue.record("not drawn in the air: \(steps)")
            return
        }
        #expect(corners.allSatisfy { Self.near($0.y, 1) })
        let (body, plane) = try Self.madeFace(steps)
        // Facing up, the way the top it sits on faces.
        #expect(plane.normal.y > 0.999)
        let (lo, hi) = try #require(body.bounds())
        #expect(Self.near(lo, Vec3(-0.5, 1, -0.5)) && Self.near(hi, Vec3(0.5, 1, 0.25)))
    }

    @Test("A rectangle drawn on another part's upright side is a face standing on it, facing out, never a shape")
    func rectangleOnAPartsSide() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setSurroundings(try Self.box())
        session.press(Self.west(0.25, -0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.west(0.75, 0.5), at: CGPoint(x: 200, y: 160))
        let made = session.release(Self.west(0.75, 0.5), at: CGPoint(x: 200, y: 160))
        let steps = try #require(made)
        guard case .draw(.polygon(let corners), .air?) = steps.first, steps.count == 1 else {
            Issue.record("not drawn in the air: \(steps)")
            return
        }
        #expect(corners.allSatisfy { Self.near($0.x, 1) })
        let (_, plane) = try Self.madeFace(steps)
        #expect(plane.normal.x > 0.999)
    }

    @Test("Push-pull on another part's face does nothing to it: it is not the body being worked on")
    func pushPullLeavesOtherPartsAlone() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setSurroundings(try Self.box())
        session.setTool(.pushPull)
        session.press(Self.down(0, 0), at: CGPoint(x: 100, y: 100))
        #expect(session.draft == nil)
    }

    @Test("The body's own face in front of another part is still the one drawn into")
    func ownFaceWins() throws {
        let own = try Self.box(Vec3(0, 0, 0), h: 2)
        var session = ModelerSession(body: own)
        session.setSurroundings(try Self.box(Vec3(0, 0, 0), w: 4, d: 4, h: 1))
        session.setTool(.rectangle)
        session.press(Self.down(-0.5, -0.5), at: CGPoint(x: 100, y: 100))
        session.drag(Self.down(0.5, 0.5), at: CGPoint(x: 200, y: 160))
        let made = session.release(Self.down(0.5, 0.5), at: CGPoint(x: 200, y: 160))
        let steps = try #require(made)
        guard case .draw(_, .id?) = steps.first else {
            Issue.record("not drawn on the body's own top: \(steps)")
            return
        }
    }

    @Test("Drawing snaps to another part's corner on the face it sits on and on the ground")
    func snapsToOtherPartsCorners() throws {
        // A box with corners off the grid, so only a snap lands on them.
        let odd = try Self.box(Vec3(0.013, 0, 0.017), w: 1.13, d: 0.77)
        let corner = Vec3(0.013 + 0.565, 1, 0.017 + 0.385)
        var session = ModelerSession(body: ModelerBody())
        session.setSurroundings(odd)
        session.setTool(.rectangle)
        session.move(Self.down(corner.x - 0.004, corner.z - 0.003), at: CGPoint(x: 10, y: 10))
        #expect(session.inference?.kind == .endpoint)
        #expect(session.inference.map { Self.near($0.point, corner) } == true)

        // A line on the ground lands on the box's foot corner.
        let foot = Vec3(corner.x + 0, 0, corner.z)
        let low = ModelerRay(origin: Vec3(foot.x + 5, 3, foot.z + 5), direction: (foot + Vec3(0.003, 0, -0.002) - Vec3(foot.x + 5, 3, foot.z + 5)).normalized)
        session.setTool(.line)
        session.move(low, at: CGPoint(x: 10, y: 10))
        #expect(session.inference?.kind == .endpoint)
        #expect(session.inference.map { Self.near($0.point, foot) } == true)

        // With nothing round it, the same pointer lands on the grid.
        var alone = ModelerSession(body: ModelerBody())
        alone.setTool(.line)
        alone.move(low, at: CGPoint(x: 10, y: 10))
        #expect(alone.inference?.kind != .endpoint)
    }

    @Test("A line closed on another part's face makes a face in that plane, and the parts round it are never changed")
    func lineClosedOnAPart() throws {
        let wall = try Self.box()
        var session = ModelerSession(body: ModelerBody())
        session.setSurroundings(wall)
        session.setTool(.line)
        var made: [ModelerStep]?
        for (y, z) in [(0.25, -0.5), (0.25, 0.5), (0.75, 0.0), (0.25, -0.5)] {
            if let steps = session.press(Self.west(y, z), at: CGPoint(x: 10, y: 10)) { made = steps }
            _ = session.release(Self.west(y, z), at: CGPoint(x: 10, y: 10))
        }
        let steps = try #require(made)
        guard case .draw(.polygon, .air?) = steps.first else {
            Issue.record("not drawn in the air: \(steps)")
            return
        }
        let (_, plane) = try Self.madeFace(steps)
        #expect(Self.near(plane.distance(to: Vec3(1, 0, 0)), 0) && plane.normal.x > 0.999)
        #expect(session.surroundings?.body == wall)
    }

    @Test("Hide Rest of Model is off unless turned on, and kept")
    func hidesRestOfModelKept() throws {
        var settings = ModelerViewSettings()
        #expect(!settings.hidesRestOfModel)
        settings.hidesRestOfModel = true
        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.hidesRestOfModel)
        let old = try JSONDecoder().decode(ModelerViewSettings.self, from: Data("{}".utf8))
        #expect(!old.hidesRestOfModel)
    }
}
