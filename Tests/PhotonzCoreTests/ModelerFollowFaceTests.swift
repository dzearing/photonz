import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path by hand: a face drawn in the model is the profile, and a path
/// drawn on its own (or a face's outline) is where it goes. The face is stood
/// square to the path's start when it is not already, its arcs stay true
/// curves and its holes stay holes, and the lone face and path it used are
/// taken in by the sweep, all in one step.
@Suite("Follow Path from a drawn face")
struct ModelerFollowFaceTests {

    /// An L moulding on the ground at the origin, 10 cm by 10 cm, 2 cm thick.
    static let lShape = [Vec3(0, 0, 0), Vec3(0.1, 0, 0), Vec3(0.1, 0, 0.02), Vec3(0.02, 0, 0.02),
                         Vec3(0.02, 0, 0.1), Vec3(0, 0, 0.1)]
    static let lArea = 0.1 * 0.02 + 0.02 * 0.08

    static func profileOnGround() throws -> (ModelerBody, Int) {
        var body = ModelerBody()
        let face = try body.draw(.polygon(lShape), on: .plane(.ground))
        return (body, face)
    }

    static func sound(_ body: ModelerBody, _ id: Int) throws -> ModelerMeshSoundness {
        let sweep = try #require(body.sweeps?[id])
        let m = try sweep.mesh()
        return ModelerMeshSoundness(triangles: m.corners, size: ModelerSweep.extent(m.positions))
    }

    static func area(_ loop: ModelerProfileLoop) -> Double {
        abs(ModelerTriangulate.signedArea(loop.points(detail: .exact).points.map { ($0.x, $0.y) }))
    }

    @Test("A face swept up a path drawn from its corner: the start of the sweep is the face where it was, and the face and path are taken in")
    func squareProfileUpAndAlong() throws {
        var (body, face) = try Self.profileOnGround()
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(0, 1, 0)),
                                                                                        .line(to: Vec3(1, 1, 0))]))
        let made = try body.followPath(face: face, along: .path(path), hold: .level)
        #expect(made.stoodSquare == false)
        #expect(body.faces[face] == nil)
        #expect(body.paths == nil)
        #expect(body.edges.isEmpty && body.vertices.isEmpty)
        let sound = try Self.sound(body, made.sweep)
        #expect(sound.watertight && sound.slivers == 0)
        // The start cap lies exactly where the face was.
        let m = try #require(try body.sweeps?[made.sweep]?.mesh())
        for corner in Self.lShape {
            #expect(m.positions.contains { ($0 - corner).length < 1e-9 }, "corner \(corner) missing from the start")
        }
        #expect(abs(Self.area(try #require(body.sweeps?[made.sweep]?.profile.outline)) - Self.lArea) < 1e-12)
    }

    @Test("A face lying along its path is stood square at the path's start, keeping its shape, and says so")
    func standsSquare() throws {
        var (body, face) = try Self.profileOnGround()
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(-2, 0, 0))]))
        let made = try body.followPath(face: face, along: .path(path), hold: .follow)
        #expect(made.stoodSquare)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(abs(Self.area(sweep.profile.outline) - Self.lArea) < 1e-12)
        let m = try sweep.mesh()
        // The start cap stands on the plane x = 0, square to the path.
        let start = m.positions.filter { abs($0.x) < 1e-9 }
        #expect(start.count >= Self.lShape.count)
        #expect(try Self.sound(body, made.sweep).watertight)
        // The volume is the face's area times the length.
        #expect(abs(body.volume() - Self.lArea * 2) < 1e-9)
    }

    @Test("A circle keeps its true curve as the profile, and its volume is pi r squared times the length")
    func circleStaysACurve() throws {
        var body = ModelerBody()
        let face = try body.draw(.circle(centre: Vec3(0, 0, 0), radius: 0.05), on: .plane(.ground))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(0, 2, 0))]))
        let made = try body.followPath(face: face, along: .path(path), hold: .follow)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.profile.outline.segments.allSatisfy { if case .arc = $0 { true } else { false } })
        let volume = Double.pi * 0.05 * 0.05 * 2
        #expect(abs(body.volume() - volume) / volume < 0.01)
    }

    @Test("A face with a hole sweeps into a pipe; the disc left in the hole stays where it was")
    func holeStaysAHole() throws {
        var body = ModelerBody()
        let outer = try body.draw(.circle(centre: Vec3(0, 0, 0), radius: 0.05), on: .plane(.ground))
        let disc = try body.draw(.circle(centre: Vec3(0, 0, 0), radius: 0.04), on: .face(outer))
        let ring = try #require(body.faces.keys.first { $0 != disc && body.faces[$0]?.loops.count == 2 })
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0.045, 0, 0), segments: [.line(to: Vec3(0.045, 1, 0))]))
        let made = try body.followPath(face: ring, along: .path(path), hold: .follow)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.profile.holes.count == 1)
        #expect(body.faces[disc] != nil)
        #expect(body.faces[ring] == nil)
        #expect(try Self.sound(body, made.sweep).watertight)
        let volume = Double.pi * (0.05 * 0.05 - 0.04 * 0.04)
        let swept = try sweep.mesh()
        let v = swept.triangles.reduce(0) { $0 + swept.positions[$1.0].dot(swept.positions[$1.1].cross(swept.positions[$1.2])) / 6 }
        #expect(abs(v - volume) / volume < 0.01)
    }

    @Test("A moulding round a room's outline: the path is the face's loop, started where the profile touches it, closed with no seam")
    func roundAFacesOutline() throws {
        var body = ModelerBody()
        let room = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 4), Vec3(0, 0, 4)]), on: .plane(.ground))
        // Standing in the plane x = 2, touching the room's near side, outside it.
        let profile = try body.draw(.polygon([Vec3(2, 0, 0), Vec3(2, 0.1, 0), Vec3(2, 0.1, -0.02), Vec3(2, 0.02, -0.1),
                                              Vec3(2, 0, -0.1)]), on: nil)
        let made = try body.followPath(face: profile, along: .loop(room), hold: .level)
        #expect(made.stoodSquare == false)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.path.closed)
        #expect((sweep.path.start - Vec3(2, 0, 0)).length < 1e-9)
        #expect(body.faces[room] != nil, "the room's floor stays")
        #expect(body.faces[profile] == nil)
        let sound = try Self.sound(body, made.sweep)
        #expect(sound.watertight && sound.slivers == 0)
        // It runs round the outside: its box reaches 10 cm past the room on every side.
        let (lo, hi) = try #require(body.bounds())
        #expect(abs(lo.x + 0.1) < 1e-6 && abs(lo.z + 0.1) < 1e-6 && abs(hi.x - 4.1) < 1e-6 && abs(hi.z - 4.1) < 1e-6)
    }

    @Test("A round face's outline is a path of true arcs, started wherever the profile touches it")
    func roundAFacesCurvedOutline() throws {
        var body = ModelerBody()
        let table = try body.draw(.circle(centre: Vec3(0, 0, 0), radius: 1), on: .plane(.ground))
        let profile = try body.draw(.polygon([Vec3(0, 0, 1), Vec3(0, 0.05, 1), Vec3(0, 0.05, 1.03), Vec3(0, 0, 1.03)]), on: nil)
        let made = try body.followPath(face: profile, along: .loop(table), hold: .follow)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.path.segments.allSatisfy { if case .arc = $0 { true } else { false } })
        #expect((sweep.path.start - Vec3(0, 0, 1)).length < 1e-9)
        #expect(try Self.sound(body, made.sweep).watertight)
    }

    @Test("A face that is part of a closed solid stays; the sweep starts from it")
    func faceOfASolidStays() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 0.2, height: 0.2), on: nil),
                      .pushPull(.last, by: 0.2, newFace: false)])
        let top = try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 }
            return false
        }?.key)
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0.2, 0), segments: [.line(to: Vec3(0, 1, 0))]))
        let faces = body.faces.count
        let made = try body.followPath(face: top, along: .path(path), hold: .follow)
        #expect(body.faces.count == faces)
        #expect(body.sweeps?[made.sweep] != nil)
        #expect(body.check().isEmpty)
    }

    @Test("A path that overlaps itself under the profile is refused and nothing changes")
    func refusedLeavesAllAsItWas() throws {
        var (body, face) = try Self.profileOnGround()
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
            .line(to: Vec3(0, 1, 0)), .line(to: Vec3(0.01, 1, 0)), .line(to: Vec3(0.01, 0.2, 0))]))
        let before = body
        #expect(throws: ModelerError.self) { try body.followPath(face: face, along: .path(path), hold: .follow) }
        #expect(body == before)
    }

    @Test("Paths are kept with the body, drawn as lines, and a body without any stores as before")
    func pathsKept() throws {
        var body = ModelerBody()
        let plain = String(decoding: body.stored(), as: UTF8.self)
        #expect(!plain.contains("paths"))
        let id = try body.addPath(.helix(centre: Vec3(0, 3, 0), radius: 1, rise: -3, turns: 2))
        let back = try #require(ModelerBody(stored: body.stored()))
        #expect(back == body)
        #expect(body.paths?[id] != nil)
        #expect(!body.edgeLines(detail: .standard).isEmpty)
        #expect(body.path(nearest: Vec3(1, 3, 0), within: 0.01) == id)
        #expect(body.path(nearest: Vec3(5, 3, 0), within: 0.01) == nil)
        // A path needs two distinct points.
        #expect(throws: ModelerError.self) { try body.addPath(ModelerSweepPath(start: .zero, segments: [.line(to: .zero)])) }
        try body.removePath(id)
        #expect(body.paths == nil)
    }

    @Test("Steps: a path drawn, then a face followed along it, as one undo each; an agent says the same in JSON")
    func asSteps() throws {
        var (body, face) = try Self.profileOnGround()
        let pathMade = try body.run([.drawPath(ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(0, 1, 0))]))])
        let pid = try #require(pathMade.first)
        #expect(body.paths?[pid] != nil)
        #expect(ModelerRead(body).paths?.first?.id == pid)
        let swept = try body.run([.followFace(.id(face), along: .path(pid), hold: .follow, capped: true)])
        #expect(body.sweeps?[try #require(swept.first)] != nil)

        // The same by JSON: a face's id as the profile, a drawn path's id, or a face's loop.
        var other = ModelerBody()
        let room = try other.draw(.polygon([Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 4), Vec3(0, 0, 4)]), on: .plane(.ground))
        let prof = try other.draw(.polygon([Vec3(2, 0, 0), Vec3(2, 0.1, 0), Vec3(2, 0.1, -0.1), Vec3(2, 0, -0.1)]), on: nil)
        let call = try AgentModelerTests.call("""
        {"steps": [{"followPath": {"profile": \(prof), "path": {"loop": \(room)}, "hold": "level"}}]}
        """)
        try other.run(call.steps)
        #expect(other.sweeps?.count == 1)
        let drawn = try AgentModelerTests.call("""
        {"steps": [{"drawPath": [[0,0,0], [0,1,0], {"arc": [[0.5,1.5,0], [1,1,0]]}]}]}
        """)
        let pids = try other.run(drawn.steps)
        #expect(other.paths?[try #require(pids.first)] != nil)
        let helix = try AgentModelerTests.call("""
        {"steps": [{"drawPath": {"helix": {"center": [0,3,0], "radius": 1, "rise": -3, "turns": 2}}}]}
        """)
        #expect(try other.run(helix.steps).count == 1)
    }
}
