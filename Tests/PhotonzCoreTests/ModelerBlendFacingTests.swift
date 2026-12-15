import Foundation
@testable import PhotonzCore
import Testing

/// A blend keeps every shape where and how it was drawn (the user,
/// 2026-12-15: "The ends should not change the orientation of the 2
/// shapes"): an upright square and an upright circle side by side, joined
/// by a U shaped path that leaves one face and arrives at the other, make a
/// U shaped tube whose two end faces are exactly the drawn shapes. A path
/// that runs along a shape (within 5 degrees of lying in its plane) is
/// refused with a plain reason, never answered by turning the shape.
@Suite("Follow Path blends keep each shape as it was drawn")
struct ModelerBlendFacingTests {

    /// The plane facing `normal` through `origin`.
    static func plane(_ origin: Vec3, _ normal: Vec3) -> ModelerPlane {
        let n = normal.normalized
        let u = abs(n.y) < 0.9 ? Vec3(0, 1, 0).cross(n).normalized : Vec3(1, 0, 0)
        return ModelerPlane(origin: origin, normal: n, u: u)
    }

    /// A square of side `side` centred on `centre`, in the plane facing `normal`.
    static func squareCorners(_ centre: Vec3, _ normal: Vec3, side: Double) -> [Vec3] {
        let p = plane(centre, normal)
        let v = p.normal.cross(p.u).normalized
        let h = side / 2
        return [centre + p.u * -h + v * -h, centre + p.u * h + v * -h, centre + p.u * h + v * h, centre + p.u * -h + v * h]
    }

    /// The user's case: a 30 cm square and a 15 cm radius circle standing
    /// upright side by side (both facing +z, a metre apart), and a U shaped
    /// Bezier from the square's middle, out of its face, round and back
    /// into the circle's middle.
    static func upright() throws -> (ModelerBody, square: Int, circle: Int, path: Int, corners: [Vec3]) {
        var body = ModelerBody()
        let corners = squareCorners(Vec3(0, 0.4, 0), Vec3(0, 0, 1), side: 0.3)
        let square = try body.draw(.polygon(corners), on: .plane(plane(Vec3(0, 0.4, 0), Vec3(0, 0, 1))))
        let circle = try body.draw(.circle(centre: Vec3(1, 0.4, 0), radius: 0.15), on: .plane(plane(Vec3(1, 0.4, 0), Vec3(0, 0, 1))))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0.4, 0), segments: [
            .curve(Vec3(0, 0.4, 1.2), Vec3(1, 0.4, 1.2), to: Vec3(1, 0.4, 0)),
        ]))
        return (body, square, circle, path, corners)
    }

    /// The end cap's points: those of the mesh lying on the plane.
    static func onPlane(_ m: ModelerSweepMesh, _ p: ModelerPlane, within: Double = 1e-4) -> [Vec3] {
        m.positions.filter { abs(p.distance(to: $0)) < within }
    }

    static func expectSound(_ m: ModelerSweepMesh, _ what: Comment) {
        let size = ModelerSweep.extent(m.positions)
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        #expect(sound.watertight, what)
        #expect(sound.tangledEdges == 0, what)
        #expect(sound.volume > 0, what)
        #expect(ModelerMeshSoundness.crossings(m.corners, size: size) == 0, what)
    }

    @Test("Upright square and circle joined by a U: a U shaped tube whose end faces are the drawn shapes to 0.1 mm, at every detail")
    func uprightU() throws {
        var (body, square, _, path, corners) = try Self.upright()
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        #expect(!made.stoodSquare)
        #expect(body.faces.isEmpty && body.paths == nil)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.blend?.startFacing != nil && sweep.blend?.sections.first?.facing != nil)
        for detail in [ModelerDetail.coarse, .standard, ModelerDetail(chord: 0.0001, maxAngle: .pi / 180)] {
            let m = try sweep.mesh(detail: detail)
            Self.expectSound(m, "U at \(detail)")
            // The square's corners, exactly where they were drawn.
            for c in corners {
                #expect(m.positions.contains { ($0 - c).length < 1e-4 }, "square corner \(c) at \(detail)")
            }
            // The tube reaches out in front of both faces, never behind them.
            #expect(m.positions.allSatisfy { $0.z > -1e-4 })
            #expect((m.positions.map(\.z).max() ?? 0) > 0.7)
            // Every point at the start lies in the square's plane and inside the square.
            let start = m.positions.filter { abs($0.z) < 1e-4 && $0.x < 0.5 }
            #expect(start.count >= 4)
            #expect(start.allSatisfy { abs($0.x) <= 0.15 + 1e-4 && abs($0.y - 0.4) <= 0.15 + 1e-4 })
            // The end: the circle as drawn, upright at z 0 round (1, 0.4).
            let end = m.positions.filter { abs($0.z) < 1e-4 && $0.x > 0.5 }
            let rim = end.filter { hypot($0.x - 1, $0.y - 0.4) > 0.149 }
            #expect(rim.count > 20)
            #expect(rim.allSatisfy { abs(hypot($0.x - 1, $0.y - 0.4) - 0.15) <= detail.chord + 1e-4 })
            #expect(end.allSatisfy { hypot($0.x - 1, $0.y - 0.4) <= 0.15 + 1e-4 })
        }
        _ = try sweep.validated()
    }

    @Test("As drawn by hand: a square and a circle standing on the ground, a U from the square's corner to the circle's edge; both kept exactly")
    func byHandFromEdgeToEdge() throws {
        var body = ModelerBody()
        let corners = [Vec3(0, 0, 0), Vec3(0.5, 0, 0), Vec3(0.5, 0.5, 0), Vec3(0, 0.5, 0)]
        let square = try body.addPath(ModelerSweepPath(start: corners[0], segments: corners.dropFirst().map { .line(to: $0) } + [.line(to: corners[0])], closed: true))
        _ = try body.addPath(ModelerSweepPath(start: Vec3(2.25, 0, 0), segments: [
            .arc(through: Vec3(2, 0.25, 0), to: Vec3(1.75, 0, 0)), .arc(through: Vec3(2, -0.25, 0), to: Vec3(2.25, 0, 0)),
        ], closed: true))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0.5, 0, 0), segments: [
            .curve(Vec3(0.5, 0, 1), Vec3(1.75, 0, 1), to: Vec3(1.75, 0, 0)),
        ]))
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        let m = try #require(body.sweeps?[made.sweep]).validated()
        Self.expectSound(m, "by hand")
        for c in corners { #expect(m.positions.contains { ($0 - c).length < 1e-4 }, "corner \(c)") }
        let rim = m.positions.filter { abs($0.z) < 1e-4 && $0.x > 1.2 && hypot($0.x - 2, $0.y) > 0.249 }
        #expect(rim.count > 20)
        #expect(rim.allSatisfy { abs(hypot($0.x - 2, $0.y) - 0.25) <= ModelerDetail.standard.chord + 1e-4 })
    }

    @Test("A path that leaves the face at an angle: the end caps still lie exactly on the drawn shapes, and the solid is sound")
    func angled() throws {
        var body = ModelerBody()
        let corners = Self.squareCorners(Vec3(0, 0.4, 0), Vec3(0, 0, 1), side: 0.2)
        let square = try body.draw(.polygon(corners), on: .plane(Self.plane(Vec3(0, 0.4, 0), Vec3(0, 0, 1))))
        // The circle stands facing +x at the far end; the path leaves the
        // square 35 degrees off its normal and meets the circle 25 degrees off.
        let a = 35 * Double.pi / 180
        let endCentre = Vec3(1.4, 0.4, 0.9)
        let circle = try body.draw(.circle(centre: endCentre, radius: 0.12), on: .plane(Self.plane(endCentre, Vec3(1, 0, 0))))
        let b = 25 * Double.pi / 180
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0.4, 0), segments: [
            .curve(Vec3(0.5 * sin(a), 0.4, 0.5 * cos(a)), endCentre - Vec3(0.5 * cos(b), 0, -0.5 * sin(b)), to: endCentre),
        ]))
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.blended == 1)
        let sweep = try #require(body.sweeps?[made.sweep])
        let m = try sweep.validated()
        Self.expectSound(m, "angled")
        for c in corners { #expect(m.positions.contains { ($0 - c).length < 1e-4 }, "corner \(c)") }
        let end = Self.onPlane(m, Self.plane(endCentre, Vec3(1, 0, 0)))
        let rim = end.filter { ($0 - endCentre).length > 0.119 }
        #expect(rim.count > 20)
        #expect(rim.allSatisfy { abs(($0 - endCentre).length - 0.12) <= ModelerDetail.standard.chord + 1e-4 })
        #expect(body.faces[circle] == nil)
    }

    /// A small square facing +z at the origin and a small circle a long
    /// way off, joined by a straight path leaving the square `startAngle`
    /// out of its plane and arriving at the circle `endAngle` out of its.
    static func straight(startAngle: Double, endAngle: Double) throws -> (ModelerBody, square: Int, path: Int) {
        var body = ModelerBody()
        let a = startAngle * Double.pi / 180
        let d = Vec3(cos(a), 0, sin(a))
        let o = Vec3(0, 0.5, 0)
        let square = try body.draw(.polygon(squareCorners(o, Vec3(0, 0, 1), side: 0.02)), on: .plane(plane(o, Vec3(0, 0, 1))))
        let end = o + d * 3
        // The circle's normal makes `endAngle` with the path: turned from d
        // about y.
        let b = (90 - endAngle) * Double.pi / 180
        let n = ModelerCurveSampler.rotate(d, about: Vec3(0, 1, 0), by: b)
        _ = try body.draw(.circle(centre: end, radius: 0.012), on: .plane(plane(end, n)))
        let path = try body.addPath(ModelerSweepPath(start: o, segments: [.line(to: end)]))
        return (body, square, path)
    }

    @Test("A path within 5 degrees of lying in an end face is refused for that end, live and on the click; 5.1 and 90 degrees build",
          arguments: [(0.0, true), (4.9, true), (5.1, false), (90.0, false)])
    func parallelRefused(angle: Double, refused: Bool) throws {
        for end in [ModelerPathEnd.start, .end] {
            var (body, square, path) = try Self.straight(startAngle: end == .start ? angle : 90, endAngle: end == .end ? angle : 90)
            let before = body
            let live = body.followRefusal(face: square, along: .path(path), hold: .follow)
            if refused {
                #expect(live?.end == end, "\(angle) degrees at the \(end)")
                #expect(throws: ModelerError.pathAlongFace(end)) {
                    try body.followPath(face: square, along: .path(path), hold: .follow)
                }
                #expect(body == before, "nothing changes")
            } else {
                #expect(live == nil, "\(angle) degrees at the \(end)")
                let made = try body.followPath(face: square, along: .path(path), hold: .follow)
                #expect(made.blended == 1)
                _ = try #require(body.sweeps?[made.sweep]).validated()
            }
        }
    }

    @Test("Two shapes flat on the ground joined by a flat line: refused at the start with a plain sentence, nothing turned")
    func flatOnTheGroundRefused() throws {
        var body = ModelerBody()
        let square = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(0.2, 0, 0), Vec3(0.2, 0, 0.2), Vec3(0, 0, 0.2)]), on: .plane(.ground))
        _ = try body.draw(.circle(centre: Vec3(0.1, 0, -1.15), radius: 0.15), on: .plane(.ground))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [.line(to: Vec3(0.1, 0, -1))]))
        let before = body
        #expect(body.followRefusal(face: square, along: .path(path), hold: .level)?.end == .start)
        #expect(throws: ModelerError.pathAlongFace(.start)) { try body.followPath(face: square, along: .path(path), hold: .level) }
        #expect(body == before)
        #expect(ModelerSession.label(for: .pathAlongFace(.start)) == "Path must leave the start face")
        // For an agent, the step is refused with the sentence.
        let words = ModelerBody.alongFaceSentence(.end)
        #expect(words.contains("the shape at its end") && words.contains("draw the path so it leaves that face"))
        #expect(!words.contains("—"))
    }

    @Test("An agent gets the refusal as a sentence naming the end")
    func agentRefusal() throws {
        var body = ModelerBody()
        let call = try AgentModelerTests.call("""
        {"steps": [
          {"draw": "polygon", "points": [[0,0,0], [0.2,0,0], [0.2,0,0.2], [0,0,0.2]]},
          {"draw": "circle", "center": [0.1,0,-1.15], "radius": 0.15},
          {"drawPath": [[0.1,0,0], [0.1,0,-1]]}
        ]}
        """)
        let ids = try body.run(call.steps)
        let step = ModelerStep.followFace(.id(ids[0]), along: .path(ids[2]), hold: .level, capped: true)
        do {
            try body.run([step])
            Issue.record("a flat path along the ground blended")
        } catch let failure as ModelerStepFailure {
            #expect(failure.words.contains("the path runs along the shape at its start"), "\(failure.words)")
        }
    }

    @Test("A plain sweep with nothing at its end still stands its face square, as before")
    func plainSweepUnchanged() throws {
        var body = ModelerBody()
        let square = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(0.2, 0, 0), Vec3(0.2, 0, 0.2), Vec3(0, 0, 0.2)]), on: .plane(.ground))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0.1, 0, 0), segments: [.line(to: Vec3(0.1, 0, -1))]))
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        #expect(made.stoodSquare && made.blended == 0)
    }

    @Test("A kept facing survives saving: an old blend with none reads square to the path")
    func codable() throws {
        var (body, square, _, path, _) = try Self.upright()
        let made = try body.followPath(face: square, along: .path(path), hold: .level)
        let sweep = try #require(body.sweeps?[made.sweep])
        let back = try JSONDecoder().decode(ModelerSweep.self, from: JSONEncoder().encode(sweep))
        #expect(back == sweep)
        var old = sweep
        old.blend?.startFacing = nil
        for k in old.blend?.sections.indices ?? 0..<0 { old.blend?.sections[k].facing = nil }
        let json = try JSONEncoder().encode(old)
        #expect(!(String(data: json, encoding: .utf8) ?? "").contains("facing"))
        #expect(try JSONDecoder().decode(ModelerSweep.self, from: json).blend?.keepsFacing == false)
    }
}
