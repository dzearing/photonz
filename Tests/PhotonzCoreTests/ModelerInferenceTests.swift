import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Inference snapping in the modelling view (`ModelerInference.swift`): a
/// point being drawn lands on a corner, the middle of an edge, a circle's
/// center or an edge, or runs along a coloured axis, parallel or at right
/// angles to an edge from the last corner; an arrow key or Shift holds the
/// direction. Each says what it snapped to, so the view can show it.
@Suite("Modeler inference")
struct ModelerInferenceTests {

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    static func ray(down x: Double, _ z: Double, from height: Double = 20) -> ModelerRay {
        ModelerRay(origin: Vec3(x, height, z), direction: Vec3(0, -1, 0))
    }

    static let at = CGPoint(x: 100, y: 100)

    /// A 2 by 2 floor at the origin pulled up 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func top(of body: ModelerBody) -> Int? {
        body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 && p.origin.y > 0.5 }
            return false
        }?.key
    }

    /// Clicks once at `x`, `z` (a press and a release on the spot).
    static func click(_ s: inout ModelerSession, _ x: Double, _ z: Double, from height: Double = 20) -> [ModelerStep]? {
        let r = ray(down: x, z, from: height)
        s.move(r, at: at)
        let made = s.press(r, at: at)
        _ = s.release(r, at: at)
        return made
    }

    // MARK: Points

    @Test("A line's corner lands on a corner, the middle of an edge, a circle's center or an edge, and says which")
    func pointSnapsAreNamed() throws {
        var body = try Self.block()
        let top = try #require(Self.top(of: body))
        try body.run([.draw(.circle(center: Vec3(0, 1, 0), radius: 0.5), on: .id(top))])
        var session = ModelerSession(body: body)
        session.setTool(.line)
        session.grid = 0

        session.move(Self.ray(down: 0.9, 0.92), at: Self.at)
        var hint = try #require(session.inference)
        #expect(hint.kind == .endpoint && Self.near(hint.point, Vec3(1, 1, 1)))
        #expect(hint.label == "Endpoint")

        session.move(Self.ray(down: 0.06, 0.95), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.kind == .midpoint && Self.near(hint.point, Vec3(0, 1, 1)))
        #expect(hint.label == "Midpoint")

        session.move(Self.ray(down: 0.04, -0.03), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.kind == .center && Self.near(hint.point, Vec3(0, 1, 0)))
        #expect(hint.label == "Center")

        // On the circle itself: on its true round edge, not a facet.
        session.move(Self.ray(down: 0.3, 0.42), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.kind == .onEdge && hint.label == "On edge")
        #expect(abs((hint.point - Vec3(0, 1, 0)).length - 0.5) < 1e-9)

        // Out on the face with nothing near: on the face, where the pointer is.
        session.move(Self.ray(down: 0.71, -0.33), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.kind == .onFace && hint.label == "On face")
        #expect(Self.near(hint.point, Vec3(0.71, 1, -0.33)))

        // A click lands the first corner where the hint said.
        _ = Self.click(&session, 0.9, 0.92)
        guard case .line(_, _, let points, _)? = session.draft else { Issue.record("no line under way"); return }
        #expect(Self.near(points[0], Vec3(1, 1, 1)))
    }

    @Test("A rectangle's corners and a circle's center snap to what is there; a push-pull stops level with a corner")
    func shapesAndPullsSnapToo() throws {
        var body = try Self.block()
        // A loose floor beside the block, to pull up level with it.
        try body.run([.draw(.rectangle(center: Vec3(4, 0, 0), width: 2, height: 2), on: nil)])
        var session = ModelerSession(body: body)
        session.grid = 0
        session.setTool(.rectangle)
        session.move(Self.ray(down: 0.93, 0.94), at: Self.at)
        #expect(session.inference?.kind == .endpoint)
        _ = session.press(Self.ray(down: 0.93, 0.94), at: Self.at)
        session.drag(Self.ray(down: -0.95, 0.04), at: CGPoint(x: 200, y: 200))
        guard case .rectangle(_, _, let from, let to)? = session.draft else { Issue.record("no rectangle"); return }
        #expect(Self.near(from, Vec3(1, 1, 1)))
        #expect(Self.near(to, Vec3(-1, 1, 0)), "the far corner lands on the middle of the far edge: \(to)")
        session.cancel()

        session.setTool(.circle)
        session.move(Self.ray(down: -0.95, 0.03), at: Self.at)
        #expect(session.inference?.kind == .midpoint)

        // Pull the loose floor: the pointer passing over the block's top
        // corner stops it level with that corner, 1 up.
        session.setTool(.pushPull)
        let floor = Self.ray(down: 4.2, 0.3)
        _ = session.press(floor, at: Self.at)
        let eye = Vec3(8, 6, 9)
        let toCorner = ModelerRay(origin: eye, direction: Vec3(1, 1, 1) - eye)
        session.drag(toCorner, at: CGPoint(x: 300, y: 50))
        guard case .pull(_, _, _, let d)? = session.draft else { Issue.record("no pull"); return }
        #expect(abs(d - 1) < 1e-9, "pulled \(d)")
        #expect(session.inference?.kind == .endpoint)
        #expect(Self.near(session.inference?.point ?? .zero, Vec3(1, 1, 1)))
    }

    // MARK: Directions

    @Test("From the last corner the next runs along the red and green axes, coloured, and along the grid's steps")
    func axesFromTheLastCorner() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setTool(.line)
        session.grid = 0
        _ = Self.click(&session, 0, 0)
        session.move(Self.ray(down: 1.537, 0.05), at: Self.at)
        var hint = try #require(session.inference)
        #expect(hint.guide == .axis(.red))
        #expect(hint.label == "On red axis")
        #expect(Self.near(hint.point, Vec3(1.537, 0, 0)))
        #expect(Self.near(hint.from ?? Vec3(9, 9, 9), Vec3(0, 0, 0)))

        session.move(Self.ray(down: 0.04, -1.2), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.guide == .axis(.green))
        #expect(Self.near(hint.point, Vec3(0, 0, -1.2)))

        // Well off both: free, where the pointer is.
        session.move(Self.ray(down: 1, 1), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.guide == nil)
        #expect(Self.near(hint.point, Vec3(1, 0, 1)))

        // With a grid, a run along an axis stops on its steps.
        session.grid = 0.25
        session.move(Self.ray(down: 1.537, 0.05), at: Self.at)
        #expect(Self.near(session.inference?.point ?? .zero, Vec3(1.5, 0, 0)))
    }

    @Test("A direction parallel or at right angles to an edge on the same plane is found and named")
    func parallelAndPerpendicular() throws {
        var body = ModelerBody()
        // A floor with one slanted side, from (0, 0) to (2, 1).
        try body.run([.draw(.polygon([Vec3(0, 0, 0), Vec3(0, 0, 3), Vec3(2, 0, 3), Vec3(2, 0, 1)]), on: nil)])
        var session = ModelerSession(body: body)
        session.setTool(.line)
        session.grid = 0
        _ = Self.click(&session, 6, 0)
        session.move(Self.ray(down: 9, 1.53), at: Self.at)
        var hint = try #require(session.inference)
        guard case .parallel? = hint.guide else { Issue.record("not parallel: \(String(describing: hint.guide))"); return }
        #expect(hint.label == "Parallel")
        #expect(abs((hint.point - Vec3(6, 0, 0)).normalized.cross(Vec3(2, 0, 1).normalized).length) < 1e-9)

        session.move(Self.ray(down: 5, 2.04), at: Self.at)
        hint = try #require(session.inference)
        guard case .perpendicular? = hint.guide else { Issue.record("not at right angles: \(String(describing: hint.guide))"); return }
        #expect(hint.label == "Perpendicular")
        #expect(abs((hint.point - Vec3(6, 0, 0)).dot(Vec3(2, 0, 1))) < 1e-9)
    }

    @Test("An arrow key holds an axis that lies on the plane until pressed again or the corner lands; Shift holds the way it points")
    func locks() throws {
        var session = ModelerSession(body: ModelerBody())
        session.setTool(.line)
        session.grid = 0
        // Nothing under way: nothing to hold.
        let held1 = session.lockAxis(.red)
        #expect(held1 == false)
        _ = Self.click(&session, 0, 0)
        let held2 = session.lockAxis(.red)
        #expect(held2)
        session.move(Self.ray(down: 1.3, 0.8), at: Self.at)
        var hint = try #require(session.inference)
        #expect(hint.locked && hint.guide == .axis(.red))
        #expect(Self.near(hint.point, Vec3(1.3, 0, 0)))
        // Blue stands off the ground: it cannot be held here, the red stays.
        let held3 = session.lockAxis(.blue)
        #expect(held3 == false)
        #expect(session.lock?.guide == .axis(.red))
        // Red again lets go.
        let held4 = session.lockAxis(.red)
        #expect(held4)
        #expect(session.lock == nil)
        session.move(Self.ray(down: 1.3, 0.8), at: Self.at)
        #expect(Self.near(session.inference?.point ?? .zero, Vec3(1.3, 0, 0.8)))

        // The corner landing lets go of a held axis.
        _ = session.lockAxis(.green)
        _ = Self.click(&session, 0.4, 2)
        guard case .line(_, _, let points, _)? = session.draft else { Issue.record("no line"); return }
        // The segment landed; the line carries on from its end.
        #expect(points.count == 1 && Self.near(points[0], Vec3(0, 0, 2)))
        #expect(session.lock == nil)

        // Shift holds the way the line points now, whatever it is.
        session.move(Self.ray(down: 2, 3), at: Self.at)
        session.setShift(true)
        #expect(session.lock?.guide == .held)
        session.move(Self.ray(down: 0, 5), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.locked)
        // On the line from (0, 2) toward (2, 3), level with the pointer.
        let along = Vec3(2, 0, 1).normalized
        let expected = Vec3(0, 0, 2) + along * Vec3(0, 0, 3).dot(along)
        #expect(Self.near(hint.point, expected))
        session.setShift(false)
        #expect(session.lock == nil)
    }

    @Test("A held direction stops on an edge it crosses, and on a corner it runs through")
    func heldDirectionStopsOnEdges() throws {
        var session = ModelerSession(body: try Self.block())
        session.setTool(.line)
        session.grid = 0
        _ = Self.click(&session, -0.5, 0.5)
        let held5 = session.lockAxis(.red)
        #expect(held5)
        session.move(Self.ray(down: 0.97, 0.8), at: Self.at)
        var hint = try #require(session.inference)
        #expect(hint.kind == .onEdge && hint.locked)
        #expect(Self.near(hint.point, Vec3(1, 1, 0.5)))
        // Unheld, the same corner on the green axis from a point on an edge.
        session.cancel()
        _ = Self.click(&session, 1, 0)
        session.move(Self.ray(down: 0.96, 0.95), at: Self.at)
        hint = try #require(session.inference)
        #expect(hint.kind == .endpoint)
        #expect(hint.guide == .axis(.green), "a corner straight along an axis shows the axis too")
    }

    @Test("Hints never fire on the point being drawn from, and each axis has its own colour name and arrow")
    func housekeeping() {
        #expect(ModelerAxis.red.direction == Vec3(1, 0, 0))
        #expect(ModelerAxis.blue.direction == Vec3(0, 1, 0))
        #expect(ModelerAxis.green.direction == Vec3(0, 0, 1))
        #expect(Set(ModelerAxis.allCases.map(\.title)).count == 3)
        var session = ModelerSession(body: ModelerBody())
        session.setTool(.line)
        session.grid = 0
        _ = Self.click(&session, 0, 0)
        session.move(Self.ray(down: 0.01, 0.01), at: Self.at)
        #expect(session.inference?.guide == nil)
    }
}
