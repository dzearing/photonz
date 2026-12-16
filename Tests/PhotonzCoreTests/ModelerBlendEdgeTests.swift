import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path's ends need not be shapes (the user, 2026-12-15: "if you say
/// had a single line as shape 1, with a line at it's midpoint conencted to
/// an upright square, \"follow\" would create a 3d wedge. So it's not just
/// shape to shape, it could be edge to shape, or even edge to edge to create
/// a quad"). An end can be a single drawn line or curve, met by the path
/// anywhere along it; it is kept exactly where it was drawn:
///
/// * a line to a shape is a closed wedge whose sharp edge is the line;
/// * a line to a line is a four sided panel, flat when the two lines and the
///   path lie in one plane (one flat shape), twisted when they do not;
/// * a line to a curve is a smooth open sheet whose edges are the two.
@Suite("Follow Path from a line or a curve: wedges, quads and sheets")
struct ModelerBlendEdgeTests {

    static func line(_ a: Vec3, _ b: Vec3) -> ModelerSweepPath {
        ModelerSweepPath(start: a, segments: [.line(to: b)])
    }

    /// The user's wedge: a 50 cm line lying on the ground along x, a 50 cm
    /// square standing upright a metre away facing it, its bottom edge on
    /// the ground, and a path along the ground from the line's middle to the
    /// middle of the square's bottom edge.
    static func wedge(pathFrom: Vec3 = Vec3(0, 0, 0)) throws -> (ModelerBody, edge: Int, square: Int, path: Int, corners: [Vec3]) {
        var body = ModelerBody()
        let edge = try body.addPath(line(Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)))
        let corners = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0.5, 1), Vec3(-0.25, 0.5, 1)]
        let square = try body.addPath(ModelerSweepPath(start: corners[0], segments: corners.dropFirst().map { .line(to: $0) } + [.line(to: corners[0])], closed: true))
        let path = try body.addPath(line(pathFrom, Vec3(pathFrom.x, 0, 1)))
        return (body, edge, square, path, corners)
    }

    static func expectSolid(_ m: ModelerSweepMesh, _ what: Comment) {
        let size = ModelerSweep.extent(m.positions)
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        #expect(sound.openEdges == 0, what)
        #expect(sound.tangledEdges == 0, what)
        #expect(sound.volume > 0, what)
        #expect(ModelerMeshSoundness.crossings(m.corners, size: size) == 0, what)
    }

    /// The wedge's sharp edge is the drawn line and its back is the drawn square.
    static func expectWedge(_ m: ModelerSweepMesh, corners: [Vec3], _ what: Comment) {
        expectSolid(m, what)
        let ridge = m.positions.filter { $0.z < 1e-4 }
        #expect(ridge.count >= 2, what)
        #expect(ridge.allSatisfy { abs($0.y) < 1e-4 && abs($0.z) < 1e-4 && abs($0.x) <= 0.25 + 1e-4 }, what)
        for end in [Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)] {
            #expect(m.positions.contains { ($0 - end).length < 1e-4 }, "line end \(end): \(what)")
        }
        for c in corners { #expect(m.positions.contains { ($0 - c).length < 1e-4 }, "square corner \(c): \(what)") }
        let back = m.positions.filter { abs($0.z - 1) < 1e-4 }
        #expect(back.allSatisfy { abs($0.x) <= 0.25 + 1e-4 && $0.y >= -1e-4 && $0.y <= 0.5 + 1e-4 }, what)
        // Nothing past the line or the square.
        #expect(m.positions.allSatisfy { $0.z >= -1e-4 && $0.z <= 1 + 1e-4 }, what)
    }

    @Test("A line on the ground, a path from its middle to an upright square: a closed wedge, the line its sharp edge, the square its back, at every detail")
    func lineToSquareIsAWedge() throws {
        var (body, edge, _, path, corners) = try Self.wedge()
        let made = try body.followPath(face: edge, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        #expect(!made.joined)
        #expect(body.paths == nil, "the line, the square and the path are taken in")
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.capped)
        for detail in [ModelerDetail.coarse, .standard, ModelerDetail(chord: 0.0001, maxAngle: .pi / 180)] {
            Self.expectWedge(try sweep.mesh(detail: detail), corners: corners, "wedge at \(detail)")
        }
        _ = try sweep.validated()
        #expect(body.volume() > 0.01)
        // The wedge's two sides are flat, shaded flat (within about a degree).
        let m = try sweep.mesh()
        for (x, n) in [(-0.25, Vec3(-1, 0, 0)), (0.25, Vec3(1, 0, 0))] {
            let side = m.triangles.filter { t in [t.0, t.1, t.2].allSatisfy { abs(m.positions[$0].x - x) < 1e-6 } }
            #expect(!side.isEmpty)
            for t in side { for i in [t.0, t.1, t.2] { #expect((m.normals[i] - n).length < 0.02, "side at x \(x): normal \(m.normals[i])") } }
        }
    }

    @Test("The path may meet the line anywhere: at its end, or a third of the way along")
    func lineMetAnywhere() throws {
        for from in [Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0), Vec3(-0.0833, 0, 0)] {
            var (body, edge, _, path, corners) = try Self.wedge(pathFrom: from)
            let made = try body.followPath(face: edge, along: .path(path), hold: .level)
            let m = try #require(body.sweeps?[made.sweep]).validated()
            Self.expectWedge(m, corners: corners, "path from \(from)")
        }
    }

    @Test("Starting from the square instead: the same wedge, the path walked back to the line")
    func squareToLine() throws {
        var (body, _, square, path, corners) = try Self.wedge()
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        let m = try #require(body.sweeps?[made.sweep]).validated()
        Self.expectWedge(m, corners: corners, "square to line")
    }

    @Test("Two parallel lines joined by a path: one flat four sided shape whose corners are the lines' ends")
    func parallelLinesMakeAFlatQuad() throws {
        var body = ModelerBody()
        // On a slope: the first line on the ground, the second 60 cm up and a metre back.
        let a = try body.addPath(Self.line(Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0)))
        _ = try body.addPath(Self.line(Vec3(-0.3, 0.6, 1), Vec3(0.3, 0.6, 1)))
        let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0.6, 1)))
        let made = try body.followPath(face: a, along: .path(path), hold: .level)
        #expect(made.joined)
        let shape = try #require(body.paths?[made.sweep])
        #expect(body.isShape(made.sweep))
        #expect((body.paths ?? [:]).count == 1 && body.sweeps == nil)
        let anchors = shape.anchors
        for end in [Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0), Vec3(-0.3, 0.6, 1), Vec3(0.3, 0.6, 1)] {
            #expect(anchors.contains { ($0 - end).length < 1e-6 }, "corner \(end)")
        }
        #expect(anchors.count == 4)
        // A trapezoid: (1 + 0.6) / 2 wide, as tall as the slope is long.
        let pts = shape.joints(detail: .standard).points
        let plane = try #require(shape.flatPlane())
        let area = abs(ModelerTriangulate.signedArea(pts.map(plane.local)))
        #expect(abs(area - 0.8 * (1 + 0.36).squareRoot()) < 1e-6)
    }

    @Test("Two lines that do not lie in one plane: a twisted four sided panel, open, its corners the lines' ends")
    func skewLinesMakeATwistedPanel() throws {
        var body = ModelerBody()
        let a = try body.addPath(Self.line(Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0)))
        // Upright, a metre on.
        _ = try body.addPath(Self.line(Vec3(0, 0, 1), Vec3(0, 0.8, 1)))
        let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1)))
        let made = try body.followPath(face: a, along: .path(path), hold: .level)
        #expect(made.blended == 1 && !made.joined)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(!sweep.capped, "a panel is an open sheet")
        let m = try sweep.validated()
        let size = ModelerSweep.extent(m.positions)
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        #expect(sound.tangledEdges == 0)
        #expect(ModelerMeshSoundness.crossings(m.corners, size: size) == 0)
        for end in [Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0), Vec3(0, 0, 1), Vec3(0, 0.8, 1)] {
            #expect(m.positions.contains { ($0 - end).length < 1e-4 }, "corner \(end)")
        }
        // One sheet, not two laid on each other: its area is about a twisted
        // quad's, never twice it.
        let area = m.corners.reduce(0) { $0 + ($1.1 - $1.0).cross($1.2 - $1.0).length / 2 }
        #expect(area > 0.5 && area < 1.2, "area \(area)")
        // Every point at the line's end lies on the line, at the other on the upright.
        #expect(m.positions.filter { $0.z < 1e-4 }.allSatisfy { abs($0.y) < 1e-4 && abs($0.x) <= 0.5 + 1e-4 })
        #expect(m.positions.filter { $0.z > 1 - 1e-4 }.allSatisfy { abs($0.x) < 1e-4 && $0.y > -1e-4 && $0.y < 0.8 + 1e-4 })
        #expect(body.volume() == 0, "an open sheet holds no volume")
    }

    @Test("The user's panel: a straight edge on the ground and a Bezier arch a metre on make a smooth open sheet whose far edge is the true curve")
    func lineToCurveIsASmoothSheet() throws {
        var body = ModelerBody()
        let a = try body.addPath(Self.line(Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0)))
        let arch = ModelerSweepPath(start: Vec3(-0.5, 0, 1), segments: [.curve(Vec3(-0.5, 0.5, 1), Vec3(0.5, 0.5, 1), to: Vec3(0.5, 0, 1))])
        _ = try body.addPath(arch)
        // The arch's middle is at 37.5 cm.
        let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0.375, 1)))
        let made = try body.followPath(face: a, along: .path(path), hold: .level)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(!sweep.capped)
        func bezier(_ t: Double) -> Vec3 {
            let v = 1 - t
            return Vec3(-0.5, 0, 1) * (v * v * v) + Vec3(-0.5, 0.5, 1) * (3 * v * v * t) + Vec3(0.5, 0.5, 1) * (3 * v * t * t) + Vec3(0.5, 0, 1) * (t * t * t)
        }
        let curve = (0...2000).map { bezier(Double($0) / 2000) }
        for detail in [ModelerDetail.standard, ModelerDetail(chord: 0.0001, maxAngle: .pi / 180)] {
            let m = try sweep.mesh(detail: detail)
            let size = ModelerSweep.extent(m.positions)
            #expect(ModelerMeshSoundness(mesh: m, size: size).tangledEdges == 0)
            #expect(ModelerMeshSoundness.crossings(m.corners, size: size) == 0)
            let far = m.positions.filter { $0.z > 1 - 1e-4 }
            #expect(far.count >= 20, "the arch is drawn finely at \(detail)")
            // On the true curve.
            #expect(far.allSatisfy { p in curve.contains { ($0 - p).length < 2e-3 } }, "far edge on the arch at \(detail)")
            // Smooth: no fold, each sample's normal agrees with its neighbours'.
            #expect(m.normals.allSatisfy { $0.length > 0.99 })
        }
    }

    @Test("A line and a flat square on the ground joined by a path on the ground: one flat shape")
    func lineAndFlatSquareJoinFlat() throws {
        var body = ModelerBody()
        let a = try body.addPath(Self.line(Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)))
        let sq = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0, 1.5), Vec3(-0.25, 0, 1.5)]
        _ = try body.addPath(ModelerSweepPath(start: sq[0], segments: sq.dropFirst().map { .line(to: $0) } + [.line(to: sq[0])], closed: true))
        let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1)))
        let made = try body.followPath(face: a, along: .path(path), hold: .level)
        #expect(made.joined)
        let shape = try #require(body.paths?[made.sweep])
        let plane = try #require(shape.flatPlane())
        #expect(abs(abs(plane.normal.y) - 1) < 1e-9)
        let area = abs(ModelerTriangulate.signedArea(shape.joints(detail: .standard).points.map(plane.local)))
        #expect(abs(area - 0.75) < 1e-6, "a 50 by 150 cm rectangle, area \(area)")
    }

    @Test("A path running along the line (within 5 degrees of it) is refused with a plain sentence, and nothing changes")
    func pathAlongTheLineIsRefused() throws {
        for degrees in [0.0, 4.9] {
            var body = ModelerBody()
            let a = try body.addPath(Self.line(Vec3(-0.5, 0, 0), Vec3(0, 0, 0)))
            let corners = [Vec3(1, 0, -0.25), Vec3(1, 0, 0.25), Vec3(1, 0.5, 0.25), Vec3(1, 0.5, -0.25)]
            _ = try body.addPath(ModelerSweepPath(start: corners[0], segments: corners.dropFirst().map { .line(to: $0) } + [.line(to: corners[0])], closed: true))
            let r = degrees * Double.pi / 180
            let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(1, 0, 0) + Vec3(0, 0, tan(r))))
            let before = body
            #expect(throws: ModelerError.pathAlongFace(.start), "at \(degrees) degrees") {
                try body.followPath(face: a, along: .path(path), hold: .level)
            }
            #expect(body == before)
        }
    }

    @Test("A path that only ends where another path carries on (along it) leaves that path alone: the shape is carried by itself")
    func aContinuingPathIsNotAnEnd() throws {
        var body = ModelerBody()
        let sq = [Vec3(-0.1, 0, 0), Vec3(0.1, 0, 0), Vec3(0.1, 0.2, 0), Vec3(-0.1, 0.2, 0)]
        let square = try body.addPath(ModelerSweepPath(start: sq[0], segments: sq.dropFirst().map { .line(to: $0) } + [.line(to: sq[0])], closed: true))
        let path = try body.addPath(Self.line(Vec3(0, 0.1, 0), Vec3(0, 0.1, 1)))
        let onward = try body.addPath(Self.line(Vec3(0, 0.1, 1), Vec3(0, 0.1, 2)))
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.blended == 0)
        #expect(body.paths?[onward] != nil)
    }

    @Test("A line alone with nowhere to blend is refused with a reason, not made into nothing")
    func aLoneLineIsRefused() throws {
        var body = ModelerBody()
        let a = try body.addPath(Self.line(Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0)))
        let path = try body.addPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1)))
        #expect(throws: ModelerError.self) { try body.followPath(face: a, along: .path(path), hold: .level) }
        #expect(body.paths?.count == 2)
    }

    @Test("An agent: drawPath a line, a square and the path, then followPath with the line's id as the profile")
    func agentWedge() throws {
        var body = ModelerBody()
        let corners = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0.5, 1), Vec3(-0.25, 0.5, 1)]
        let made = try body.run([
            .drawPath(Self.line(Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0))),
            .drawPath(ModelerSweepPath(start: corners[0], segments: corners.dropFirst().map { .line(to: $0) }, closed: true)),
            .drawPath(Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1))),
        ])
        let ids = try body.run([.followFace(.id(made[0]), along: .path(made[2]), hold: .level, capped: true, into: .found, ease: .even)])
        let id = try #require(ids.first)
        let m = try #require(body.sweeps?[id]).validated()
        Self.expectWedge(m, corners: corners, "agent")
    }
}
