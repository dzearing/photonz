import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Reshaping a sweep's profile after it is made: with Select over a sweep its
/// profile's corners show where the sweep starts, beside its path points, and
/// dragging one moves it across the starting cross-section; the whole sweep
/// follows, live, and lands as one step. SketchUp's Follow Me cannot do this
/// at all: its sweep is plain faces once made.
@Suite("Modeler: reshaping a sweep's profile")
struct ModelerSweepProfileReshapeTests {

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-9) -> Bool { (a - b).length <= tol }
    static func near(_ a: ModelerXY, _ b: ModelerXY, _ tol: Double = 1e-9) -> Bool {
        abs(a.x - b.x) <= tol && abs(a.y - b.y) <= tol
    }

    @Test("A profile's points: the start and every stretch's end, a loop that ends back on its start not counted twice")
    func profileAnchors() {
        let square = ModelerProfileLoop.polygon([ModelerXY(0, 0), ModelerXY(1, 0), ModelerXY(1, 1), ModelerXY(0, 1)])
        #expect(square.anchors == [ModelerXY(0, 0), ModelerXY(1, 0), ModelerXY(1, 1), ModelerXY(0, 1)])
        let circle = ModelerProfileLoop.circle(centre: ModelerXY(0, 0), radius: 1)
        #expect(circle.anchors.count == 2)
        let pipe = ModelerProfile(outline: square, holes: [circle])
        #expect(pipe.anchors.count == 6)
    }

    @Test("Moving a profile point takes the handles beside it along, and a loop's closing stretch follows its start")
    func movingAProfilePoint() {
        let loop = ModelerProfileLoop(start: ModelerXY(0, 0), segments: [
            .line(to: ModelerXY(1, 0)),
            .curve(ModelerXY(1, 0.5), ModelerXY(0.5, 1), to: ModelerXY(0, 1)),
        ])
        let moved = loop.moving(anchor: 2, by: ModelerXY(0.1, 0.2))
        #expect(moved.segments[1] == .curve(ModelerXY(1, 0.5), ModelerXY(0.6, 1.2), to: ModelerXY(0.1, 1.2)))
        #expect(moved.segments[0] == loop.segments[0] && moved.start == loop.start)
        let m1 = loop.moving(anchor: 1, by: ModelerXY(0.1, 0))
        #expect(m1.segments[0] == .line(to: ModelerXY(1.1, 0)))
        #expect(m1.segments[1] == .curve(ModelerXY(1.1, 0.5), ModelerXY(0.5, 1), to: ModelerXY(0, 1)))

        // A circle ends back on its start: moving the start moves that end too.
        let circle = ModelerProfileLoop.circle(centre: ModelerXY(0, 0), radius: 1)
        let c0 = circle.moving(anchor: 0, by: ModelerXY(0.5, 0))
        #expect(c0.start == ModelerXY(1.5, 0))
        guard case .arc(_, let end)? = c0.segments.last else { Issue.record("not an arc"); return }
        #expect(end == ModelerXY(1.5, 0))

        // Holes are counted after the outline.
        let pipe = ModelerProfile(outline: loop, holes: [circle])
        let p = pipe.moving(anchor: 3, by: ModelerXY(0, -0.1))
        #expect(p.outline == loop)
        #expect(p.holes[0].start == ModelerXY(1, -0.1))
    }

    /// A 4 cm by 6 cm moulding along a straight run then a square turn, level.
    static func moulding() -> ModelerSweep {
        ModelerSweep(profile: ModelerProfile(outline: .polygon([ModelerXY(0, 0), ModelerXY(0.04, 0), ModelerXY(0.04, 0.06),
                                                                ModelerXY(0, 0.06)])),
                     path: ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(1, 0, 0)), .line(to: Vec3(1, 0, 1))]),
                     hold: .level)
    }

    @Test("A sweep's handles are its path points, then its profile's points standing where the sweep starts")
    func handlesStandAtTheStart() throws {
        let sweep = Self.moulding()
        let h = sweep.handles
        #expect(h.count == 3 + 4)
        #expect(sweep.pathHandleCount == 3)
        let frame = try #require(ModelerSweep.startFrame(of: sweep.path, hold: sweep.hold))
        for (k, p) in sweep.profile.anchors.enumerated() {
            #expect(Self.near(h[3 + k], frame.origin + frame.across * p.x + frame.up * p.y))
        }
        // Level: the profile's up is straight up.
        #expect(Self.near(h[3 + 3], Vec3(0, 0.06, 0)))
        // The plane a profile handle moves on is the starting cross-section.
        let plane = try #require(sweep.handlePlane(3 + 2))
        #expect(abs(abs(plane.normal.dot(frame.along)) - 1) < 1e-9)
        #expect(Self.near(plane.project(h[5]), h[5]))
        #expect(sweep.handlePlane(1) == nil)
    }

    @Test("Moving a profile handle reshapes the profile only; moving a path handle reshapes the path only")
    func movingHandles() throws {
        let sweep = Self.moulding()
        let frame = try #require(ModelerSweep.startFrame(of: sweep.path, hold: sweep.hold))
        // Pull the top outer corner 2 cm further up.
        let up = sweep.moving(handle: 3 + 2, by: frame.up * 0.02 + frame.along * 0.5)
        #expect(up.path == sweep.path && up.hold == sweep.hold)
        #expect(Self.near(up.profile.anchors[2], ModelerXY(0.04, 0.08)))
        let along = sweep.moving(handle: 1, by: Vec3(0.2, 0, 0))
        #expect(along.profile == sweep.profile)
        #expect(Self.near(along.path.anchors[1], Vec3(1.2, 0, 0)))
        // Out of range changes nothing.
        #expect(sweep.moving(handle: 99, by: Vec3(1, 1, 1)) == sweep)
        // The reshaped sweep is sound and taller.
        let mesh = try up.mesh()
        let top = mesh.positions.map(\.y).max() ?? 0
        #expect(abs(top - 0.08) < 1e-6)
    }

    /// The moulding in a body, seen from the side and a little above, so its
    /// starting cross-section faces the view.
    static func session() throws -> (ModelerSession, Int) {
        var body = ModelerBody()
        let id = try body.addSweep(Self.moulding())
        var s = ModelerSession(body: body)
        s.camera = ModelerCamera(target: Vec3(0, 0.03, 0), yaw: -.pi / 2 + 0.25, pitch: 0.25, distance: 0.6)
        s.grid = 0
        return (s, id)
    }

    static let view = CGSize(width: 800, height: 600)

    static func aim(_ s: ModelerSession, _ p: Vec3) throws -> (ModelerRay, CGPoint) {
        let pt = try #require(s.camera.project(p, in: view))
        return (s.camera.ray(at: pt, in: view), pt)
    }

    @Test("With Select, a profile corner of a sweep is found under the pointer; dragging it reshapes the sweep live and lands as one step that undoes whole")
    func dragAProfileCorner() throws {
        var (s, id) = try Self.session()
        s.setTool(.select)
        let sweep = try #require(s.body.sweeps?[id])
        let corner = sweep.handles[3 + 2]
        let (ray, pt) = try Self.aim(s, corner)
        s.move(ray, at: pt)
        #expect(s.hoverJoint == ModelerSweepJoint(sweep: id, anchor: 3 + 2))
        #expect(s.pressesSomething)
        _ = s.press(ray, at: pt)
        let to = corner + Vec3(0, 0.02, 0)
        let (r2, p2) = try Self.aim(s, to)
        s.drag(r2, at: p2)
        let preview = try #require(s.preview?.sweeps?[id])
        #expect(preview.profile.anchors[2].y > 0.07)
        #expect(preview.path == sweep.path)
        let released = s.release(r2, at: p2)
        let steps = try #require(released)
        guard case .followPath(let reshaped, let reshape)? = steps.first, steps.count == 1 else {
            Issue.record("not one reshape: \(steps)")
            return
        }
        #expect(reshape == id)
        #expect(Self.near(reshaped.profile.anchors[2], ModelerXY(0.04, 0.08), 0.002))
        #expect(reshaped.path == sweep.path)
        var body = s.body
        try body.run(steps)
        #expect(body.sweeps?[id]?.profile == reshaped.profile)
        #expect(body.check().isEmpty)
    }

    @Test("A profile corner dragged so the profile would cross itself keeps the last sound shape")
    func aCrossedProfileIsRefused() throws {
        var (s, id) = try Self.session()
        s.setTool(.select)
        let sweep = try #require(s.body.sweeps?[id])
        // Drag the top outer corner down through the bottom edge and past it.
        let corner = sweep.handles[3 + 2]
        let (ray, pt) = try Self.aim(s, corner)
        s.move(ray, at: pt)
        _ = s.press(ray, at: pt)
        let to = sweep.handles[3 + 0] + Vec3(0, -0.03, 0)
        let (r2, p2) = try Self.aim(s, to)
        s.drag(r2, at: p2)
        if let shown = s.preview?.sweeps?[id] {
            let pts = shown.profile.outline.points(detail: .standard).points.map { ($0.x, $0.y) }
            #expect(!ModelerTriangulate.crossesItself(pts))
        }
        // The kernel itself refuses a profile that crosses itself.
        var bow = sweep
        bow.profile = ModelerProfile(outline: .polygon([ModelerXY(0, 0), ModelerXY(0.04, 0.06), ModelerXY(0.04, 0),
                                                        ModelerXY(0, 0.06)]))
        #expect(throws: ModelerError.self) { _ = try bow.mesh() }
    }
}
