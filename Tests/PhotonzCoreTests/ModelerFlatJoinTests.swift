import Foundation
@testable import PhotonzCore
import Testing

/// Two flat shapes and the path between them all lying in one plane (a
/// square and a circle on the ground, joined by a line on the ground):
/// Follow Path builds ONE flat face joining them, the square, the circle
/// and a band whose sides run from the square's edges to the circle's
/// (the user, 2026-12-15: "take shape one and connect it to shape 2 as a 2d
/// plane where the edge of the square connects to the edges of the
/// rectangle"). Only the mixed case (one end flat to the path, the other
/// not) is refused, naming the flat end.
@Suite("Follow Path joins flat shapes in one plane into one face")
struct ModelerFlatJoinTests {

    /// The user's picture: a 20 cm square on the ground, a 15 cm radius
    /// circle a metre on, and a line on the ground from the middle of the
    /// square's near edge to the circle's near edge. `tilt` stands the
    /// circle up about the line across the path through its near edge.
    static func userPicture(tilt: Double = 0, squareTilt: Double = 0,
                            path: ModelerSweepPath? = nil) throws -> (ModelerBody, square: Int, circle: Int, path: Int) {
        var body = ModelerBody()
        let a = squareTilt * Double.pi / 180
        // The square, turned up about its near edge (the x axis).
        let sq = [Vec3(0, 0, 0), Vec3(0.2, 0, 0), Vec3(0.2, 0.2 * sin(a), 0.2 * cos(a)), Vec3(0, 0.2 * sin(a), 0.2 * cos(a))]
        let squareNormal = Vec3(0, cos(a), -sin(a))
        let square = try body.draw(.polygon(sq), on: .plane(ModelerPlane(origin: .zero, normal: squareNormal, u: Vec3(1, 0, 0))))
        let b = tilt * Double.pi / 180
        // The circle turned up about the line across its near edge (z -1).
        let rim = Vec3(0.1, 0, -1)
        let centre = rim + Vec3(0, 0.15 * sin(b), -0.15 * cos(b))
        let circleNormal = Vec3(0, cos(b), sin(b))
        let circle = try body.draw(.circle(centre: centre, radius: 0.15),
                                   on: .plane(ModelerPlane(origin: centre, normal: circleNormal, u: Vec3(1, 0, 0))))
        let p = try body.addPath(path ?? ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [.line(to: rim)]))
        return (body, square, circle, p)
    }

    /// The area of a flat closed path, measured finely.
    static func area(_ shape: ModelerSweepPath) throws -> Double {
        let plane = try #require(shape.flatPlane())
        let pts = shape.joints(detail: .exact).points.map(plane.local)
        return abs(ModelerTriangulate.signedArea(pts))
    }

    /// The convex hull of points in the ground plane (x, z), and its area.
    static func hullArea(_ pts: [(Double, Double)]) -> Double {
        let p = pts.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        func cross(_ o: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
            (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
        }
        var lower: [(Double, Double)] = [], upper: [(Double, Double)] = []
        for q in p {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
            lower.append(q)
        }
        for q in p.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
            upper.append(q)
        }
        let hull = Array(lower.dropLast() + upper.dropLast())
        return abs(ModelerTriangulate.signedArea(hull))
    }

    @Test("The user's picture, all flat: one flat face, its area the square plus the circle plus the band between, nothing overlapping")
    func coplanarStraight() throws {
        var (body, square, _, path) = try Self.userPicture()
        #expect(body.followRefusal(face: square, along: .path(path), hold: .level) == nil, "not marked refused while picking")
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.joined)
        #expect(body.faces.isEmpty && (body.sweeps ?? [:]).isEmpty, "no volume: the shapes and the path are taken in")
        #expect(body.paths?.count == 1)
        let shape = try #require(body.paths?[made.sweep])
        let plane = try #require(shape.flatPlane())
        #expect(abs(abs(plane.normal.y) - 1) < 1e-9, "flat on the ground")
        let flat = shape.joints(detail: .exact).points.map(plane.local)
        #expect(!ModelerTriangulate.crossesItself(flat), "no overlaps or seams")
        // Square plus the hull of the square's near edge and the circle: the
        // band runs from the square's near corners to the circle's sides.
        let circle = (0..<720).map { i -> (Double, Double) in
            let t = Double(i) / 720 * 2 * .pi
            return (0.1 + 0.15 * cos(t), -1.15 + 0.15 * sin(t))
        }
        let expected = 0.04 + Self.hullArea(circle + [(0, 0), (0.2, 0)])
        let got = try Self.area(shape)
        #expect(abs(got - expected) / expected < 0.005, "area \(got) against \(expected)")
        // The far corners of the square and the far side of the circle are on it.
        let pts = shape.joints(detail: .standard).points
        for c in [Vec3(0, 0, 0.2), Vec3(0.2, 0, 0.2), Vec3(0, 0, 0), Vec3(0.2, 0, 0)] {
            #expect(pts.contains { ($0 - c).length < 1e-6 }, "square corner \(c)")
        }
        #expect(pts.contains { ($0 - Vec3(0.1, 0, -1.3)).length < 6e-3 }, "the circle's far side")
        // Straight path: the band's sides are straight lines, the circle stays arcs.
        #expect(shape.segments.contains { if case .arc = $0 { true } else { false } })
        #expect(!shape.segments.contains { if case .curve = $0 { true } else { false } })
    }

    @Test("Along an S curve on the ground: one flat face that follows the curve, holding the square and the circle whole")
    func coplanarS() throws {
        let s = ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [
            .curve(Vec3(0.1, 0, -0.5), Vec3(0.6, 0, -0.5), to: Vec3(0.6, 0, -1)),
        ])
        var body = ModelerBody()
        _ = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(0.2, 0, 0), Vec3(0.2, 0, 0.2), Vec3(0, 0, 0.2)]), on: .plane(.ground))
        let square = try #require(body.faces.keys.first)
        _ = try body.draw(.circle(centre: Vec3(0.6, 0, -1.15), radius: 0.15), on: .plane(.ground))
        let path = try body.addPath(s)
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.joined)
        let shape = try #require(body.paths?[made.sweep])
        let plane = try #require(shape.flatPlane())
        let flat = shape.joints(detail: .exact).points.map(plane.local)
        #expect(!ModelerTriangulate.crossesItself(flat))
        // Both shapes lie inside it, whole.
        func inside(_ p: Vec3) -> Bool { ModelerTriangulate.contains(flat, plane.local(p), strictly: false) }
        for c in [Vec3(0.01, 0, 0.19), Vec3(0.19, 0, 0.19), Vec3(0.1, 0, 0.1)] { #expect(inside(c), "square \(c)") }
        for i in 0..<36 {
            let t = Double(i) / 36 * 2 * .pi
            #expect(inside(Vec3(0.6 + 0.149 * cos(t), 0, -1.15 + 0.149 * sin(t))), "circle at \(i)")
        }
        // The band follows the path: its middle is covered.
        for t in stride(from: 0.1, through: 0.9, by: 0.1) {
            let p = try #require(ModelerSweep.frame(of: s, hold: .level, at: t)).origin
            #expect(inside(p), "path at \(t)")
        }
        let area = try Self.area(shape)
        #expect(area > 0.04 + .pi * 0.0225 + 0.15, "a band joins them: \(area)")
        // A curved path: the band's sides are curves.
        #expect(shape.segments.contains { if case .curve = $0 { true } else { false } })
    }

    @Test("One end tilted out of the plane: 4.9 degrees still counts as flat and joins; 5.1 degrees is refused naming the flat end",
          arguments: [(4.9, true), (5.1, false)])
    func tiltedEnd(degrees: Double, joins: Bool) throws {
        var (body, square, _, path) = try Self.userPicture(tilt: degrees)
        let before = body
        if joins {
            #expect(body.followRefusal(face: square, along: .path(path), hold: .level) == nil)
            let made = try body.followPath(face: square, along: .path(path), hold: .level)
            #expect(made.joined)
            let shape = try #require(body.paths?[made.sweep])
            #expect(shape.flatPlane() != nil)
        } else {
            #expect(body.followRefusal(face: square, along: .path(path), hold: .level)?.end == .start)
            #expect(throws: ModelerError.pathAlongFace(.start)) {
                try body.followPath(face: square, along: .path(path), hold: .level)
            }
            #expect(body == before, "nothing built or turned")
        }
    }

    @Test("Mixed the other way round: the square tilted up, the circle flat on the ground, refused naming the end")
    func mixedNamesTheFlatEnd() throws {
        var (body, square, _, path) = try Self.userPicture(squareTilt: 20)
        let before = body
        #expect(body.followRefusal(face: square, along: .path(path), hold: .level)?.end == .end)
        #expect(throws: ModelerError.pathAlongFace(.end)) {
            try body.followPath(face: square, along: .path(path), hold: .level)
        }
        #expect(body == before)
    }

    @Test("The same straight line with both faces tilted up 20 degrees: a closed solid with real volume, its ends the drawn shapes")
    func bothTilted() throws {
        var (body, square, _, path) = try Self.userPicture(tilt: 20, squareTilt: 20)
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(!made.joined && made.blended == 1)
        let m = try #require(body.sweeps?[made.sweep]).validated()
        ModelerBlendFacingTests.expectSound(m, "both tilted")
        let a = 20 * Double.pi / 180
        for c in [Vec3(0, 0, 0), Vec3(0.2, 0, 0), Vec3(0.2, 0.2 * sin(a), 0.2 * cos(a)), Vec3(0, 0.2 * sin(a), 0.2 * cos(a))] {
            #expect(m.positions.contains { ($0 - c).length < 1e-4 }, "square corner \(c)")
        }
        let centre = Vec3(0.1, 0.15 * sin(a), -1 - 0.15 * cos(a))
        let plane = ModelerPlane(origin: centre, normal: Vec3(0, cos(a), sin(a)))
        let rim = ModelerBlendFacingTests.onPlane(m, plane).filter { ($0 - centre).length > 0.149 }
        #expect(rim.count > 20)
        #expect(rim.allSatisfy { abs(($0 - centre).length - 0.15) <= ModelerDetail.standard.chord + 1e-4 })
    }

    @Test("A flat square and circle joined by a path that rises off the ground between them is refused, not flattened")
    func flatEndsPathLeavesThePlane() throws {
        let arch = ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [
            .curve(Vec3(0.1, 0.5, -0.3), Vec3(0.1, 0.5, -0.7), to: Vec3(0.1, 0, -1)),
        ])
        var (body, square, _, path) = try Self.userPicture(path: arch)
        // The arch leaves the square's face steeply, so this is a blend,
        // not a flat join; it is the meeting at each end that decides.
        let refused = body.followRefusal(face: square, along: .path(path), hold: .level)
        if refused == nil {
            let made = try body.followPath(face: square, along: .path(path), hold: .level)
            #expect(!made.joined)
        }
        // A path that runs flat along the ground out of the square, rises,
        // and comes back flat into the circle is refused.
        let lifted = ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [
            .line(to: Vec3(0.1, 0, -0.2)), .curve(Vec3(0.1, 0, -0.5), Vec3(0.1, 0.3, -0.5), to: Vec3(0.1, 0.3, -0.6)),
            .curve(Vec3(0.1, 0.3, -0.7), Vec3(0.1, 0, -0.6), to: Vec3(0.1, 0, -0.8)), .line(to: Vec3(0.1, 0, -1)),
        ])
        var (b2, sq2, _, p2) = try Self.userPicture(path: lifted)
        let before = b2
        #expect(b2.followRefusal(face: sq2, along: .path(p2), hold: .level) != nil)
        #expect(throws: ModelerError.self) { try b2.followPath(face: sq2, along: .path(p2), hold: .level) }
        #expect(b2 == before)
    }

    @Test("For an agent: the all-flat case answers with the joined shape; the mixed case is refused with the sentence")
    func agent() throws {
        var body = ModelerBody()
        let call = try AgentModelerTests.call("""
        {"steps": [
          {"draw": "polygon", "points": [[0,0,0], [0.2,0,0], [0.2,0,0.2], [0,0,0.2]]},
          {"draw": "circle", "center": [0.1,0,-1.15], "radius": 0.15},
          {"drawPath": [[0.1,0,0], [0.1,0,-1]]}
        ]}
        """)
        let ids = try body.run(call.steps)
        let made = try body.run([ModelerStep.followFace(.id(ids[0]), along: .path(ids[2]), hold: .level, capped: true)])
        let id = try #require(made.last)
        #expect(body.isShape(id))
        #expect(body.faces.isEmpty)

        var (mixed, square, _, path) = try Self.userPicture(tilt: 30)
        do {
            try mixed.run([ModelerStep.followFace(.id(square), along: .path(path), hold: .level, capped: true)])
            Issue.record("a mixed flat and tilted pair joined")
        } catch let failure as ModelerStepFailure {
            #expect(failure.words.contains("the shape at its start"), "\(failure.words)")
        }
    }

    @Test("The notice after a join by hand says it joined two shapes")
    func notice() throws {
        let (before, square, _, path) = try Self.userPicture()
        var after = before
        let step = ModelerStep.followFace(.id(square), along: .path(path), hold: .level, capped: true)
        try after.run([step])
        #expect(ModelerSession.followNotice([step], before: before, after: after) == "Joined 2 shapes")
    }

    @Test("A joined flat shape counts in the model's size and in Frame All, though it is a drawn shape and not a face")
    func framed() throws {
        var (body, square, _, path) = try Self.userPicture()
        _ = try body.followPath(face: square, along: .path(path), hold: .level)
        let (lo, hi) = try #require(body.bounds())
        #expect(body.framingBounds().map { $0.0 == lo && $0.1 == hi } == true)
        #expect(lo.z < -1.29 && hi.z > 0.19 && lo.x < -0.04 && hi.x > 0.24)
    }
}
