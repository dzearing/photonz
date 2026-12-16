import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path from a line to a shape matches the shape by the line's two
/// ends, not by how far round each outline a point lies (the user,
/// 2026-12-16, of a line and an upright square: "I expected the bottom
/// corners of the square to line to the edges of the target line ... It's
/// not a wedge!"). The shape's corners on one side of its middle (along the
/// line) all run to that end of the line, the edges between them shrink to
/// it, and the two stretches left run along the line, out and back. A
/// smooth shape runs from its two points furthest along the line, spread
/// evenly between them.
@Suite("Follow Path from a line: the shape's corners run to the line's ends")
struct ModelerBlendCornerTests {

    static func line(_ a: Vec3, _ b: Vec3) -> ModelerSweepPath {
        ModelerSweepPath(start: a, segments: [.line(to: b)])
    }

    static func loop(_ pts: [Vec3]) -> ModelerSweepPath {
        ModelerSweepPath(start: pts[0], segments: pts.dropFirst().map { .line(to: $0) } + [.line(to: pts[0])], closed: true)
    }

    /// A 50 cm line on the ground along x, a shape a metre on, and a path
    /// along the ground from the line's middle to `meet`; the mesh at
    /// `detail`.
    static func sweep(to shape: ModelerSweepPath, meet: Vec3, from: Bool = true,
                      detail: ModelerDetail = .standard) throws -> ModelerSweepMesh {
        var body = ModelerBody()
        let edge = try body.addPath(line(Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)))
        let other = try body.addPath(shape)
        let path = try body.addPath(line(Vec3(0, 0, 0), meet))
        let made = try body.followPath(face: from ? edge : other, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        return try #require(body.sweeps?[made.sweep]).mesh(detail: detail)
    }

    /// Where on the line each of `corners` runs to: the point at the line's
    /// end of the corner's own column.
    static func landing(_ m: ModelerSweepMesh, _ corners: [Vec3]) throws -> [[Vec3]] {
        let line = try #require(m.tracks.first?.first?.z ?? 1 < 0.5 ? m.tracks.first : m.tracks.last)
        let far = try #require(m.tracks.first?.first?.z ?? 1 < 0.5 ? m.tracks.last : m.tracks.first)
        return corners.map { c in far.indices.filter { (far[$0] - c).length < 1e-6 }.map { line[$0] } }
    }

    /// The flat faces of a mesh: its triangles grouped by plane, within
    /// `degrees`.
    static func faces(_ m: ModelerSweepMesh, degrees: Double = 0.01) -> [[(Vec3, Vec3, Vec3)]] {
        var groups: [(n: Vec3, d: Double, tris: [(Vec3, Vec3, Vec3)])] = []
        let cosTol = cos(degrees * .pi / 180)
        for t in m.corners {
            let c = (t.1 - t.0).cross(t.2 - t.0)
            guard c.length > 1e-10 else { continue }
            let n = c.normalized, d = n.dot(t.0)
            if let g = groups.firstIndex(where: { $0.n.dot(n) > cosTol && abs($0.d - d) < 1e-6 }) {
                groups[g].tris.append(t)
            } else {
                groups.append((n, d, [t]))
            }
        }
        return groups.map(\.tris)
    }

    @Test("The user's wedge: each corner of an upright square runs to an end of the line, never its middle, at every detail")
    func squareCornersMeetTheLinesEnds() throws {
        let sq = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0.5, 1), Vec3(-0.25, 0.5, 1)]
        for detail in [ModelerDetail.coarse, .standard, ModelerDetail(chord: 0.0001, maxAngle: .pi / 180)] {
            for from in [true, false] {
                let m = try Self.sweep(to: Self.loop(sq), meet: Vec3(0, 0, 1), from: from, detail: detail)
                let landed = try Self.landing(m, sq)
                for (c, at) in zip(sq, landed) {
                    #expect(!at.isEmpty, "corner \(c) has a column")
                    let end = Vec3(c.x, 0, 0)
                    for p in at { #expect((p - end).length < 1e-4, "corner \(c) runs to \(p), not the line's end \(end), \(detail) from line \(from)") }
                }
            }
        }
    }

    @Test("The user's wedge is five flat faces, two triangles and three four sided ones, with no crease")
    func wedgeHasFiveFlatFaces() throws {
        let sq = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0.5, 1), Vec3(-0.25, 0.5, 1)]
        let m = try Self.sweep(to: Self.loop(sq), meet: Vec3(0, 0, 1))
        let faces = Self.faces(m)
        #expect(faces.count == 5, "\(faces.count) faces")
        // How many of the line's ends and the square's corners each face holds.
        let marks = sq + [Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)]
        let sides = faces.map { f in marks.filter { p in f.contains { ($0.0 - p).length < 1e-6 || ($0.1 - p).length < 1e-6 || ($0.2 - p).length < 1e-6 } }.count }
        #expect(sides.sorted() == [3, 3, 4, 4, 4], "\(sides)")
    }

    @Test("A wide rectangle to a shorter line: its two short sides shrink to the line's ends")
    func rectangleToLine() throws {
        let r = [Vec3(-0.4, 0, 1), Vec3(0.4, 0, 1), Vec3(0.4, 0.3, 1), Vec3(-0.4, 0.3, 1)]
        let m = try Self.sweep(to: Self.loop(r), meet: Vec3(0, 0, 1))
        for (c, at) in zip(r, try Self.landing(m, r)) {
            #expect(!at.isEmpty)
            for p in at { #expect((p - Vec3(c.x < 0 ? -0.25 : 0.25, 0, 0)).length < 1e-4, "corner \(c) runs to \(p)") }
        }
        #expect(Self.faces(m).count == 5)
        ModelerBlendEdgeTests.expectSolid(m, "rectangle")
    }

    @Test("A circle to a line: its left and right points meet the line's ends, and each half spreads evenly along the line")
    func circleToLine() throws {
        // A circle of 25 cm radius, centred where the path meets it.
        let k = 0.5522847498 * 0.25
        let c = Vec3(0, 0.25, 1)
        let circle = ModelerSweepPath(start: c + Vec3(0.25, 0, 0), segments: [
            .curve(c + Vec3(0.25, k, 0), c + Vec3(k, 0.25, 0), to: c + Vec3(0, 0.25, 0)),
            .curve(c + Vec3(-k, 0.25, 0), c + Vec3(-0.25, k, 0), to: c + Vec3(-0.25, 0, 0)),
            .curve(c + Vec3(-0.25, -k, 0), c + Vec3(-k, -0.25, 0), to: c + Vec3(0, -0.25, 0)),
            .curve(c + Vec3(k, -0.25, 0), c + Vec3(0.25, -k, 0), to: c + Vec3(0.25, 0, 0)),
        ], closed: true)
        let m = try Self.sweep(to: circle, meet: Vec3(0, 0.25, 1))
        ModelerBlendEdgeTests.expectSolid(m, "circle")
        let line = try #require(m.tracks.first), far = try #require(m.tracks.last)
        #expect(far.count >= 24)
        for j in far.indices {
            // How far round its half (from the left point) the circle's point is,
            // against how far along the line its column meets it.
            let q = far[j] - c
            let half = acos(max(-1, min(1, -q.x / 0.25))) / .pi
            let along = (line[j].x + 0.25) / 0.5
            #expect(abs(half - along) < 0.01, "column \(j): circle at \(half) of its half, line at \(along)")
            #expect(abs(line[j].y) < 1e-9 && abs(line[j].z) < 1e-9)
        }
    }

    @Test("A square turned 30 degrees about the path: its corners run to the nearer end, and the solid is sound")
    func turnedThirty() throws {
        let m = try Self.turnedSquare(degrees: 30)
        ModelerBlendEdgeTests.expectSolid(m.mesh, "30 degrees")
        for (c, at) in zip(m.corners, try Self.landing(m.mesh, m.corners)) {
            #expect(!at.isEmpty)
            for p in at { #expect((p - Vec3(c.x < 0 ? -0.25 : 0.25, 0, 0)).length < 1e-4, "corner \(c) runs to \(p)") }
        }
        // Each end of the line and the two corners that run to it are one
        // flat three sided face; the two sides between twist.
        let faces = Self.faces(m.mesh)
        for e in [Vec3(-0.25, 0, 0), Vec3(0.25, 0, 0)] {
            let three = [e] + m.corners.filter { ($0.x < 0) == (e.x < 0) }
            #expect(three.count == 3)
            let holds = faces.contains { f in three.allSatisfy { p in f.contains { ($0.0 - p).length < 1e-6 || ($0.1 - p).length < 1e-6 || ($0.2 - p).length < 1e-6 } } }
            #expect(holds, "a flat face holds \(three)")
        }
    }

    @Test("A square turned 45 degrees (a diamond): its left and right corners meet the line's ends, its top and bottom the line's middle")
    func turnedFortyFive() throws {
        let m = try Self.turnedSquare(degrees: 45)
        ModelerBlendEdgeTests.expectSolid(m.mesh, "45 degrees")
        for (c, at) in zip(m.corners, try Self.landing(m.mesh, m.corners)) {
            #expect(!at.isEmpty)
            let want = abs(c.x) < 1e-6 ? Vec3(0, 0, 0) : Vec3(c.x < 0 ? -0.25 : 0.25, 0, 0)
            for p in at { #expect((p - want).length < 1e-4, "corner \(c) runs to \(p), want \(want)") }
        }
    }

    /// A 50 cm square centred on the path a metre on (the path level and
    /// square to it), turned about the path.
    static func turnedSquare(degrees: Double) throws -> (mesh: ModelerSweepMesh, corners: [Vec3]) {
        let a = degrees * .pi / 180
        let centre = Vec3(0, 0, 1)
        let corners = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { p in
            let x = p.0 * 0.25, y = p.1 * 0.25
            return centre + Vec3(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a), 0)
        }
        return (try sweep(to: loop(corners), meet: centre), corners)
    }

    @Test("Starting from a square lying across the path: its corners run to the line at the far end, each to its nearer end")
    func lineBetweenTwoShapes() throws {
        var body = ModelerBody()
        let sq = [Vec3(-0.25, -0.25, 0), Vec3(0.25, -0.25, 0), Vec3(0.25, 0.25, 0), Vec3(-0.25, 0.25, 0)]
        let square = try body.addPath(Self.loop(sq))
        _ = try body.addPath(Self.line(Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1)))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(0, 0, 1))]))
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        let m = try #require(body.sweeps?[made.sweep]).validated()
        ModelerBlendEdgeTests.expectSolid(m, "square to line")
        let first = try #require(m.tracks.first), last = try #require(m.tracks.last)
        for c in sq {
            let at = first.indices.filter { (first[$0] - c).length < 1e-6 }.map { last[$0] }
            #expect(!at.isEmpty)
            for p in at { #expect((p - Vec3(c.x < 0 ? -0.25 : 0.25, 0, 1)).length < 1e-4, "corner \(c) runs to \(p)") }
        }
    }

    @Test("A sweep's answer says how many flat faces it is: the wedge 5, a square carried straight 6, a twisted or round one none")
    func flatFacesInTheAnswer() throws {
        let sq = [Vec3(-0.25, 0, 1), Vec3(0.25, 0, 1), Vec3(0.25, 0.5, 1), Vec3(-0.25, 0.5, 1)]
        #expect(try Self.sweep(to: Self.loop(sq), meet: Vec3(0, 0, 1)).flatFaces() == 5)
        #expect(try Self.turnedSquare(degrees: 30).mesh.flatFaces() == nil, "its two long sides twist")
        let box = ModelerSweep(profile: ModelerProfile(outline: ModelerProfileLoop(start: ModelerXY(0, 0), segments: [
            .line(to: ModelerXY(0.4, 0)), .line(to: ModelerXY(0.4, 0.2)), .line(to: ModelerXY(0, 0.2)), .line(to: ModelerXY(0, 0)),
        ])), path: Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1)))
        #expect(try box.mesh().flatFaces() == 6)
        let rod = ModelerSweep(profile: ModelerProfile(outline: ModelerProfileLoop(start: ModelerXY(0.1, 0), segments: [
            .arc(through: ModelerXY(0, 0.1), to: ModelerXY(-0.1, 0)), .arc(through: ModelerXY(0, -0.1), to: ModelerXY(0.1, 0)),
        ])), path: Self.line(Vec3(0, 0, 0), Vec3(0, 0, 1)))
        #expect(try rod.mesh().flatFaces() == nil, "round")
    }

    @Test("An S curve on the ground into an arch along a curved path: one open sheet, its two ends a rounding apart still the line's ends")
    func curveToCurveSheet() throws {
        var body = ModelerBody()
        let s = try body.addPath(ModelerSweepPath(start: Vec3(-0.5, 0, 0), segments: [.curve(Vec3(-0.2, 0, 0.25), Vec3(0.2, 0, -0.25), to: Vec3(0.5, 0, 0))]))
        _ = try body.addPath(ModelerSweepPath(start: Vec3(-0.5, 0, 1.2), segments: [.curve(Vec3(-0.5, 0.6, 1.2), Vec3(0.5, 0.6, 1.2), to: Vec3(0.5, 0, 1.2))]))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.curve(Vec3(0, 0, 0.6), Vec3(0, 0.2, 1.0), to: Vec3(0, 0.45, 1.2))]))
        let made = try body.followPath(face: s, along: .path(path), hold: .level)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(!sweep.capped)
        let m = try sweep.validated()
        for end in [Vec3(-0.5, 0, 0), Vec3(0.5, 0, 0), Vec3(-0.5, 0, 1.2), Vec3(0.5, 0, 1.2)] {
            #expect(m.positions.contains { ($0 - end).length < 1e-4 }, "corner \(end)")
        }
    }
}
