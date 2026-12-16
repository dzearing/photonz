import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A blend stays editable after it is made: with Select over it, the points
/// of EVERY shape it blends through show where that shape stands (the start
/// shape, a middle one, the end one), beside its path points, and dragging
/// one reshapes that shape across its own plane; the solid follows live and
/// the drag lands as one step that undoes whole. The task's words: "moving a
/// point on either end shape or on the path updates the solid".
@Suite("Follow Path blends: reshaping an end shape after the blend")
struct ModelerBlendReshapeTests {

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-9) -> Bool { (a - b).length <= tol }

    /// The user's upright square and circle joined by a U, blended.
    static func uprightBlend() throws -> (ModelerBody, Int, corners: [Vec3]) {
        var (body, square, _, path, corners) = try ModelerBlendFacingTests.upright()
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        return (body, made.sweep, corners)
    }

    @Test("A blend's handles: its path points, the start shape's points where it was drawn, then the end shape's points where it was drawn")
    func handlesOfEveryShape() throws {
        let (body, id, corners) = try Self.uprightBlend()
        let sweep = try #require(body.sweeps?[id])
        let blend = try #require(sweep.blend)
        let h = sweep.handles
        let n = sweep.pathHandleCount
        let startCount = sweep.profile.anchors.count
        let endCount = blend.sections[0].profile.anchors.count
        #expect(h.count == n + startCount + endCount)
        // The square's points are its four drawn corners.
        for k in 0..<startCount {
            #expect(corners.contains { Self.near($0, h[n + k], 1e-6) }, "start handle \(k) \(h[n + k])")
        }
        // The circle's points lie on the drawn circle: 15 cm from its centre, in its plane.
        for k in 0..<endCount {
            let p = h[n + startCount + k]
            #expect(abs(p.z) < 1e-6, "end handle \(k) off the circle's plane: \(p)")
            #expect(abs((p - Vec3(1, 0.4, 0)).length - 0.15) < 1e-6, "end handle \(k) off the circle: \(p)")
        }
        // Each shape handle moves on its own shape's plane; a path handle on none.
        let endPlane = try #require(sweep.handlePlane(n + startCount))
        #expect(abs(abs(endPlane.normal.z) - 1) < 1e-9)
        #expect(sweep.handlePlane(0) == nil)
        // The outlines drawn while reshaping: both shapes, closed, where they were drawn.
        let outlines = sweep.shapeOutlines
        #expect(outlines.count == 2)
        #expect(outlines[1].allSatisfy { abs($0.z) < 1e-6 && abs(($0 - Vec3(1, 0.4, 0)).length - 0.15) < 1e-4 })
    }

    @Test("Dragging a point of the end shape reshapes that shape on its own plane only, and the end cap follows it exactly")
    func movingTheEndShape() throws {
        let (body, id, _) = try Self.uprightBlend()
        let sweep = try #require(body.sweeps?[id])
        let n = sweep.pathHandleCount
        let k = n + sweep.profile.anchors.count
        let before = sweep.handles[k]
        // Out 5 cm across the circle's plane, and 30 cm off it, which is ignored.
        let out = (before - Vec3(1, 0.4, 0)).normalized
        let moved = sweep.moving(handle: k, by: out * 0.05 + Vec3(0, 0, 0.3))
        #expect(moved.path == sweep.path)
        #expect(moved.profile == sweep.profile)
        #expect(moved.blend?.sections[0].profile != sweep.blend?.sections[0].profile)
        let after = moved.handles[k]
        #expect(Self.near(after, before + out * 0.05, 1e-9))
        // The start shape's handles did not move.
        for j in n..<k { #expect(Self.near(moved.handles[j], sweep.handles[j])) }
        // Still a sound tube, and its end cap reaches the moved point, still in the circle's plane.
        let m = try moved.validated()
        ModelerBlendFacingTests.expectSound(m, "after moving the end shape")
        #expect(m.positions.contains { Self.near($0, after, 1e-4) })
        #expect(m.positions.allSatisfy { $0.z > -1e-4 })
    }

    @Test("A blend whose end shape is stood square to the path: its handles stand where the path ends and move on that cross-section")
    func squareToThePath() throws {
        let square = ModelerProfile(outline: .polygon([ModelerXY(-0.1, -0.1), ModelerXY(0.1, -0.1), ModelerXY(0.1, 0.1),
                                                       ModelerXY(-0.1, 0.1)]))
        let circle = ModelerProfile(outline: .circle(centre: ModelerXY(0, 0), radius: 0.1))
        let sweep = ModelerSweep(profile: square,
                                 path: ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(1, 0, 0))]),
                                 hold: .level, blend: ModelerBlend(sections: [ModelerBlendSection(profile: circle, at: 1)]))
        let n = sweep.pathHandleCount
        let h = sweep.handles
        #expect(h.count == n + 4 + circle.anchors.count)
        for p in h[(n + 4)...] {
            #expect(abs(p.x - 1) < 1e-9)
            #expect(abs(hypot(p.y, p.z) - 0.1) < 1e-9)
        }
        let k = n + 4
        let plane = try #require(sweep.handlePlane(k))
        #expect(abs(abs(plane.normal.x) - 1) < 1e-9)
        let moved = sweep.moving(handle: k, by: Vec3(5, 0.02, 0))
        #expect(Self.near(moved.handles[k], h[k] + Vec3(0, 0.02, 0)))
    }

    @Test("A middle shape's points stand where it stands along the path")
    func middleShape() throws {
        let square = ModelerProfile(outline: .polygon([ModelerXY(-0.1, -0.1), ModelerXY(0.1, -0.1), ModelerXY(0.1, 0.1),
                                                       ModelerXY(-0.1, 0.1)]))
        let circle = ModelerProfile(outline: .circle(centre: ModelerXY(0, 0), radius: 0.1))
        let sweep = ModelerSweep(profile: square,
                                 path: ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(2, 0, 0))]),
                                 hold: .level, blend: ModelerBlend(sections: [ModelerBlendSection(profile: circle, at: 0.5),
                                                                              ModelerBlendSection(profile: square, at: 1)]))
        let n = sweep.pathHandleCount
        let h = sweep.handles
        #expect(h.count == n + 4 + circle.anchors.count + 4)
        for p in h[(n + 4)..<(n + 4 + circle.anchors.count)] { #expect(abs(p.x - 1) < 1e-9) }
        for p in h[(n + 4 + circle.anchors.count)...] { #expect(abs(p.x - 2) < 1e-9) }
        #expect(sweep.shapeOutlines.count == 3)
    }

    /// The upright blend in a session, seen from the front and a little
    /// above, so the circle faces the view.
    static func session() throws -> (ModelerSession, Int) {
        let (body, id, _) = try Self.uprightBlend()
        var s = ModelerSession(body: body)
        s.camera = ModelerCamera(target: Vec3(0.5, 0.4, 0.3), yaw: 0.15, pitch: 0.2, distance: 3)
        s.grid = 0
        return (s, id)
    }

    @Test("With Select, a point of the end shape is found under the pointer; dragging it reshapes the blend live and lands as one step that undoes whole")
    func dragTheEndShape() throws {
        var (s, id) = try Self.session()
        s.setTool(.select)
        let sweep = try #require(s.body.sweeps?[id])
        let k = sweep.pathHandleCount + sweep.profile.anchors.count
        let point = sweep.handles[k]
        let view = ModelerSweepProfileReshapeTests.view
        let pt = try #require(s.camera.project(point, in: view))
        let ray = s.camera.ray(at: pt, in: view)
        s.move(ray, at: pt)
        #expect(s.hoverJoint == ModelerSweepJoint(sweep: id, anchor: k))
        _ = s.press(ray, at: pt)
        let out = (point - Vec3(1, 0.4, 0)).normalized
        let to = point + out * 0.05
        let p2 = try #require(s.camera.project(to, in: view))
        let r2 = s.camera.ray(at: p2, in: view)
        s.drag(r2, at: p2)
        let preview = try #require(s.preview?.sweeps?[id])
        #expect(preview.blend?.sections[0].profile != sweep.blend?.sections[0].profile)
        #expect(Self.near(preview.handles[k], to, 0.002))
        let released = s.release(r2, at: p2)
        let steps = try #require(released)
        guard case .followPath(let reshaped, let reshape)? = steps.first, steps.count == 1 else {
            Issue.record("not one reshape: \(steps)")
            return
        }
        #expect(reshape == id)
        var body = s.body
        try body.run(steps)
        #expect(body.sweeps?[id]?.blend == reshaped.blend)
        #expect(body.check().isEmpty)
    }
}
