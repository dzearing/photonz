import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path that blends: a sweep whose profile turns into other shapes
/// placed along its path (a square into a circle), matched by length round
/// each outline with their starts lined up, eased where the change happens,
/// and smooth through a middle shape. Each blend is a sound solid.
@Suite("Follow Path blends one shape into another")
struct ModelerBlendTests {

    static func square(_ a: Double) -> ModelerProfile {
        ModelerProfile(outline: .polygon([ModelerXY(-a, -a), ModelerXY(a, -a), ModelerXY(a, a), ModelerXY(-a, a)]))
    }

    static func circle(_ r: Double) -> ModelerProfile {
        ModelerProfile(outline: .circle(centre: ModelerXY(0, 0), radius: r))
    }

    static func rectangle(_ w: Double, _ h: Double) -> ModelerProfile {
        ModelerProfile(outline: .polygon([ModelerXY(-w / 2, -h / 2), ModelerXY(w / 2, -h / 2), ModelerXY(w / 2, h / 2), ModelerXY(-w / 2, h / 2)]))
    }

    /// A five pointed star: ten corners.
    static func star(_ outer: Double, _ inner: Double) -> ModelerProfile {
        let pts = (0..<10).map { k -> ModelerXY in
            let a = Double.pi / 2 + Double(k) * Double.pi / 5
            let r = k % 2 == 0 ? outer : inner
            return ModelerXY(r * cos(a), r * sin(a))
        }
        return ModelerProfile(outline: .polygon(pts))
    }

    /// A triangle with its corners rounded by Bezier curves.
    static func roundedTriangle(_ r: Double) -> ModelerProfile {
        let v = (0..<3).map { k -> ModelerXY in
            let a = Double.pi / 2 + Double(k) * 2 * Double.pi / 3
            return ModelerXY(r * cos(a), r * sin(a))
        }
        func lerp(_ a: ModelerXY, _ b: ModelerXY, _ t: Double) -> ModelerXY { ModelerXY(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t) }
        var segs: [ModelerProfileSegment] = []
        let start = lerp(v[0], v[1], 0.2)
        for k in 0..<3 {
            let a = v[k], b = v[(k + 1) % 3], c = v[(k + 2) % 3]
            segs.append(.line(to: lerp(a, b, 0.8)))
            segs.append(.curve(lerp(a, b, 0.93), lerp(b, c, 0.07), to: lerp(b, c, 0.2)))
        }
        return ModelerProfile(outline: ModelerProfileLoop(start: start, segments: segs))
    }

    static let straight = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(0, 0, -1))])
    static let sBend = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.curve(Vec3(0, 0, -0.6), Vec3(0.8, 0, -0.4), to: Vec3(0.8, 0, -1))])
    static let bend90 = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(0, 0, -1)), .line(to: Vec3(1, 0, -1))])

    static func blend(_ a: ModelerProfile, _ b: ModelerProfile, along path: ModelerSweepPath = straight,
                      ease: ModelerBlendEase = .even, turn: Double = 0) -> ModelerSweep {
        ModelerSweep(profile: a, path: path, blend: ModelerBlend(sections: [ModelerBlendSection(profile: b, at: 1, turn: turn)], ease: ease))
    }

    /// Watertight, nothing inside out, nothing passing through anything.
    static func expectSound(_ sweep: ModelerSweep, _ what: Comment) throws {
        let m = try sweep.mesh()
        let size = ModelerSweep.extent(m.positions)
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        #expect(sound.openEdges == 0, what)
        #expect(sound.tangledEdges == 0, what)
        #expect(sound.volume > 0, what)
        #expect(ModelerMeshSoundness.crossings(m.corners, size: size) == 0, what)
        _ = try sweep.validated()
    }

    /// The mesh's points lying on the cross-section square to the path at z.
    static func section(_ m: ModelerSweepMesh, z: Double) -> [Vec3] {
        m.positions.filter { abs($0.z - z) < 1e-9 }
    }

    @Test("A square into a circle along a straight line: sound, the start is the square and the end the circle")
    func squareToCircle() throws {
        let sweep = Self.blend(Self.square(0.1), Self.circle(0.15))
        try Self.expectSound(sweep, "square to circle")
        let m = try sweep.mesh()
        for corner in [Vec3(-0.1, -0.1, 0), Vec3(0.1, -0.1, 0), Vec3(0.1, 0.1, 0), Vec3(-0.1, 0.1, 0)] {
            #expect(m.positions.contains { ($0 - corner).length < 1e-9 }, "square corner \(corner) missing at the start")
        }
        let end = Self.section(m, z: -1)
        #expect(end.count > 20)
        // Every point of the end's rim lies on the circle (the cap's middles inside it).
        let rim = end.filter { hypot($0.x, $0.y) > 0.149 }
        #expect(rim.count > 20)
        #expect(rim.allSatisfy { abs(hypot($0.x, $0.y) - 0.15) < 1e-9 })
        #expect(end.allSatisfy { hypot($0.x, $0.y) < 0.15 + 1e-9 })
    }

    @Test("Matched by length round the outline with starts lined up: each square corner runs to the circle at its own direction, no twist")
    func noTwist() throws {
        let match = try ModelerBlendMatch(start: Self.square(0.1),
                                          blend: ModelerBlend(sections: [ModelerBlendSection(profile: Self.circle(0.15), at: 1)]),
                                          detail: .standard)
        #expect(match.rows.count == 2)
        #expect(match.rows[0].count == match.rows[1].count)
        var corners = 0
        for (c, p) in match.rows[0].enumerated() where match.corner[0][c] {
            corners += 1
            let q = match.rows[1][c]
            let turn = abs(remainder(atan2(q.y, q.x) - atan2(p.y, p.x), 2 * .pi))
            #expect(turn < 2 * .pi / 180, "corner \(p) runs to \(q)")
        }
        #expect(corners == 4)
        // Every column turns less than an eighth of the way round.
        for c in match.rows[0].indices {
            let p = match.rows[0][c], q = match.rows[1][c]
            #expect(abs(remainder(atan2(q.y, q.x) - atan2(p.y, p.x), 2 * .pi)) < .pi / 4 + 1e-9)
        }
    }

    @Test("A turned seam turns the match round the outline")
    func turnedSeam() throws {
        let blend = ModelerBlend(sections: [ModelerBlendSection(profile: Self.circle(0.15), at: 1, turn: 0.125)])
        let match = try ModelerBlendMatch(start: Self.square(0.1), blend: blend, detail: .standard)
        let c = try #require(match.corner[0].firstIndex(of: true))
        let p = match.rows[0][c], q = match.rows[1][c]
        let turn = abs(remainder(atan2(q.y, q.x) - atan2(p.y, p.x), 2 * .pi))
        #expect(abs(turn - .pi / 4) < 2 * .pi / 180)
        try Self.expectSound(Self.blend(Self.square(0.1), Self.circle(0.15), turn: 0.05), "a little turned")
    }

    @Test("The same blend along an S Bezier and round a 90 degree bend is sound")
    func alongCurves() throws {
        try Self.expectSound(Self.blend(Self.square(0.1), Self.circle(0.15), along: Self.sBend), "S bend")
        try Self.expectSound(Self.blend(Self.square(0.1), Self.circle(0.15), along: Self.bend90), "90 degree bend")
    }

    @Test("A circle into a star: different counts, curves against corners, sound")
    func circleToStar() throws {
        try Self.expectSound(Self.blend(Self.circle(0.1), Self.star(0.2, 0.08)), "circle to star")
    }

    @Test("A small circle into a large rectangle, the flaring duct, is sound")
    func duct() throws {
        try Self.expectSound(Self.blend(Self.circle(0.05), Self.rectangle(0.6, 0.3)), "duct")
    }

    @Test("Three shapes: square, circle, rounded triangle, passed in order and smooth through the middle")
    func threeShapes() throws {
        let sweep = ModelerSweep(profile: Self.square(0.1), path: Self.straight, blend: ModelerBlend(sections: [
            ModelerBlendSection(profile: Self.circle(0.15), at: 0.5),
            ModelerBlendSection(profile: Self.roundedTriangle(0.2), at: 1),
        ]))
        try Self.expectSound(sweep, "three shapes")
        let match = try ModelerBlendMatch(start: sweep.profile, blend: try #require(sweep.blend), detail: .standard)
        // The middle shape is passed through exactly.
        let mid = match.shape(at: 0.5)
        for (p, q) in zip(mid, match.rows[1]) { #expect(abs(p.x - q.x) < 1e-12 && abs(p.y - q.y) < 1e-12) }
        // No kink: each column's slope just before the middle matches just after.
        let h = 1e-5
        for c in mid.indices {
            let before = match.shape(at: 0.5 - h)[c], after = match.shape(at: 0.5 + h)[c]
            let s1 = ModelerXY((mid[c].x - before.x) / h, (mid[c].y - before.y) / h)
            let s2 = ModelerXY((after.x - mid[c].x) / h, (after.y - mid[c].y) / h)
            #expect(hypot(s1.x - s2.x, s1.y - s2.y) < 1e-3 * max(1, hypot(s1.x, s1.y)), "column \(c) kinks: \(s1) then \(s2)")
        }
    }

    @Test("The blend curve decides where the change happens: ease in stays near the start shape longer, ease out leaves it sooner")
    func easing() throws {
        func distance(_ ease: ModelerBlendEase) throws -> Double {
            let match = try ModelerBlendMatch(start: Self.square(0.1),
                                              blend: ModelerBlend(sections: [ModelerBlendSection(profile: Self.circle(0.15), at: 1)], ease: ease),
                                              detail: .standard)
            let s = match.shape(at: 0.25)
            return zip(s, match.rows[0]).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) }
        }
        let even = try distance(.even), easeIn = try distance(.easeIn), easeOut = try distance(.easeOut)
        #expect(easeIn < even * 0.5)
        #expect(easeOut > even * 1.5)
        for ease in ModelerBlendEase.allCases {
            try Self.expectSound(Self.blend(Self.square(0.1), Self.circle(0.15), ease: ease), "\(ease)")
        }
    }

    @Test("A square's corners are creases that soften into the circle: split shading at the square, one normal at the circle")
    func creasesSoften() throws {
        let m = try Self.blend(Self.square(0.1), Self.circle(0.15)).mesh()
        // At the circle end the two sides of a corner column share a normal.
        let corner = Vec3(0.15 * cos(.pi / 4), 0.15 * sin(.pi / 4), -1)
        let at = m.positions.indices.filter { (m.positions[$0] - corner).length < 1e-6 }
        let side = at.filter { abs(m.normals[$0].z) < 0.9 }
        #expect(side.count >= 2)
        if side.count >= 2 { #expect(m.normals[side[0]].dot(m.normals[side[1]]) > 0.9999) }
        // At the square, the corner's two sides face apart.
        let sq = m.positions.indices.filter { (m.positions[$0] - Vec3(0.1, 0.1, 0)).length < 1e-9 && abs(m.normals[$0].z) < 0.9 }
        #expect(sq.count >= 2)
        if sq.count >= 2 { #expect(m.normals[sq[0]].dot(m.normals[sq[1]]) < 0.5) }
    }

    @Test("A blend's cap meets its sides point for point, though the square is read at the circle's places")
    func capPointForPoint() throws {
        let loop = Self.square(0.1).outline.points(detail: .standard).points
        // A square read with extra points on its sides.
        var dense: [ModelerXY] = []
        for k in 0..<4 {
            let a = loop[k], b = loop[(k + 1) % 4]
            for i in 0..<5 { dense.append(ModelerXY(a.x + (b.x - a.x) * Double(i) / 5, a.y + (b.y - a.y) * Double(i) / 5)) }
        }
        let cap = ModelerSweep.capTriangles(dense)
        var edges: [Int: Int] = [:]
        for t in cap.triangles { for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] where a < dense.count && b < dense.count { edges[a * 1000 + b, default: 0] += 1 } }
        for k in dense.indices { #expect(edges[k * 1000 + (k + 1) % dense.count] == 1, "side \(k) is not met") }
        let area = cap.triangles.reduce(0.0) { sum, t in
            sum + ModelerTriangulate.signedArea([cap.points[t.0], cap.points[t.1], cap.points[t.2]].map { ($0.x, $0.y) })
        }
        #expect(abs(area - 0.04) < 1e-12)
    }

    @Test("A shape with a hole, or a closed path, is refused with a reason")
    func refused() throws {
        let holed = ModelerProfile(outline: Self.square(0.2).outline, holes: [Self.square(0.05).outline])
        #expect(throws: ModelerError.self) { try Self.blend(holed, Self.circle(0.1)).mesh() }
        let ring = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(1, 0, 0)), .line(to: Vec3(1, 0, -1)), .line(to: Vec3(0, 0, -1))], closed: true)
        #expect(throws: ModelerError.self) { try Self.blend(Self.square(0.1), Self.circle(0.1), along: ring).mesh() }
    }

    @Test("A sweep saved before blends existed still reads, with no blend")
    func oldSweepsRead() throws {
        let plain = ModelerSweep(profile: Self.square(0.1), path: Self.straight)
        var json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!json.contains("blend"))
        json = json.replacingOccurrences(of: ",\"blend\":null", with: "")
        let back = try JSONDecoder().decode(ModelerSweep.self, from: Data(json.utf8))
        #expect(back == plain && back.blend == nil)
        let blended = Self.blend(Self.square(0.1), Self.circle(0.1), ease: .easeOut)
        #expect(try JSONDecoder().decode(ModelerSweep.self, from: JSONEncoder().encode(blended)) == blended)
    }
}

/// The user's workflow by hand: a square and a circle drawn on the ground, a
/// path from the square's edge to the circle's edge, Follow Path.
@Suite("Follow Path picks up the shape at the path's end")
struct ModelerFollowBlendTests {

    /// A 20 cm square standing upright (facing +z), a 15 cm circle standing
    /// a metre behind it facing the same way, and a path from the square's
    /// middle straight back to the circle's middle, leaving one face and
    /// arriving at the other.
    static func scene(pathFromCircle: Bool = false) throws -> (ModelerBody, square: Int, circle: Int, path: Int) {
        var body = ModelerBody()
        let facingZ = { (o: Vec3) in ModelerPlane(origin: o, normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0)) }
        let square = try body.draw(.polygon([Vec3(0, 0.1, 0), Vec3(0.2, 0.1, 0), Vec3(0.2, 0.3, 0), Vec3(0, 0.3, 0)]),
                                   on: .plane(facingZ(Vec3(0, 0.1, 0))))
        let circle = try body.draw(.circle(centre: Vec3(0.1, 0.2, -1), radius: 0.15), on: .plane(facingZ(Vec3(0.1, 0.2, -1))))
        let a = Vec3(0.1, 0.2, 0), b = Vec3(0.1, 0.2, -1)
        let path = try body.addPath(ModelerSweepPath(start: pathFromCircle ? b : a, segments: [.line(to: pathFromCircle ? a : b)]))
        return (body, square, circle, path)
    }

    @Test("Today's Follow Path ignored the circle; now the solid turns from the square into it, and both shapes and the path are taken in")
    func squareIntoCircle() throws {
        var (body, square, circle, path) = try Self.scene()
        var plain = body
        // Without blending (what Follow Path did before): a square prism, the circle left lying there.
        let old = try plain.followPath(face: square, along: .path(path), hold: .follow, into: .none)
        #expect(old.blended == 0 && plain.faces[circle] != nil)

        let made = try body.followPath(face: square, along: .path(path), hold: .follow)
        #expect(made.blended == 1)
        #expect(body.faces.isEmpty && body.paths == nil)
        let sweep = try #require(body.sweeps?[made.sweep])
        let m = try sweep.validated()
        let size = ModelerSweep.extent(m.positions)
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        #expect(sound.watertight && sound.volume > 0)
        // The start is the square where it was drawn; the end the circle where it was drawn.
        for corner in [Vec3(0, 0.1, 0), Vec3(0.2, 0.1, 0), Vec3(0.2, 0.3, 0), Vec3(0, 0.3, 0)] {
            #expect(m.positions.contains { ($0 - corner).length < 1e-9 }, "square corner \(corner)")
        }
        let rim = m.positions.filter { abs($0.z + 1) < 1e-9 && hypot($0.x - 0.1, $0.y - 0.2) > 0.149 }
        #expect(rim.count > 20)
        // On the circle to within the drawing's own chord (a square's corner
        // read between two of the circle's samples lies on their chord).
        #expect(rim.allSatisfy { abs(hypot($0.x - 0.1, $0.y - 0.2) - 0.15) <= ModelerDetail.standard.chord + 1e-9 })
    }

    @Test("A path drawn from the circle to the square is walked from the square")
    func pathDrawnBackwards() throws {
        var (body, square, _, path) = try Self.scene(pathFromCircle: true)
        let made = try body.followPath(face: square, along: .path(path), hold: .follow)
        #expect(made.blended == 1)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect((sweep.path.start - Vec3(0.1, 0.2, 0)).length < 1e-12)
        #expect(try sweep.validated().triangles.count > 0)
    }

    @Test("A shape drawn with the Pen blends as a face does, and a shape in the middle of the path is passed through")
    func shapesAndMiddles() throws {
        var body = ModelerBody()
        let square = try body.draw(.polygon([Vec3(-0.1, 0, 0), Vec3(0.1, 0, 0), Vec3(0.1, 0.2, 0), Vec3(-0.1, 0.2, 0)]),
                                   on: .plane(ModelerPlane(origin: .zero, normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))))
        // A circle standing across the path half way, drawn as a closed Pen shape.
        let r = 0.15
        let mid = try body.addPath(ModelerSweepPath(start: Vec3(r, 0.1, -0.5), segments: [
            .arc(through: Vec3(0, 0.1 + r, -0.5), to: Vec3(-r, 0.1, -0.5)),
            .arc(through: Vec3(0, 0.1 - r, -0.5), to: Vec3(r, 0.1, -0.5)),
        ], closed: true))
        #expect(body.isShape(mid))
        let end = try body.draw(.polygon([Vec3(-0.05, 0.05, -1), Vec3(0.05, 0.05, -1), Vec3(0.05, 0.15, -1), Vec3(-0.05, 0.15, -1)]),
                                on: .plane(ModelerPlane(origin: Vec3(0, 0, -1), normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))))
        let path = try body.addPath(ModelerSweepPath(start: Vec3(0, 0.1, 0), segments: [.line(to: Vec3(0, 0.1, -1))]))
        let made = try body.followPath(face: square, along: .path(path), hold: .follow)
        #expect(made.blended == 2)
        let sweep = try #require(body.sweeps?[made.sweep])
        #expect(sweep.blend?.sections.map(\.at) == [0.5, 1])
        #expect(body.paths == nil && body.faces[end] == nil)
        #expect(try sweep.validated().triangles.count > 0)
    }
}

@Suite("Blends for an agent, and kept through a hold switch")
struct ModelerBlendStepTests {

    static let squareCirclePath = """
    {"steps": [
      {"draw": "polygon", "on": "air", "points": [[0,0.1,0], [0.2,0.1,0], [0.2,0.3,0], [0,0.3,0]]},
      {"drawPath": [[0.25,0.2,-1], {"arc": [[0.1,0.35,-1], [-0.05,0.2,-1]]}, {"arc": [[0.1,0.05,-1], [0.25,0.2,-1]]}], "closed": true},
      {"drawPath": [[0.1,0.2,0], [0.1,0.2,-1]]},
      {"followPath": {"profile": 1, "path": 2, "ease": "easeInOut"}}
    ]}
    """

    @Test("An agent draws a square, a circle and a path between them, and followPath blends; the answer says so, and blend resets the ease and turns the seam")
    func agentBlends() throws {
        let call = try AgentModelerTests.call(Self.squareCirclePath)
        guard case .followFace(_, _, _, _, let into, let ease, _)? = call.steps.last else {
            Issue.record("not a followPath step")
            return
        }
        #expect(into == .found && ease == .easeInOut)
        var body = ModelerBody()
        // Ids as the agent sees them: the steps' answers.
        var steps = call.steps
        let firsts = try body.run(Array(steps.prefix(3)))
        steps[3] = .followFace(.id(firsts[0]), along: .path(firsts[2]), hold: .follow, capped: true, into: .found, ease: .easeInOut)
        let made = try body.run([steps[3]])
        let id = try #require(made.first)
        #expect(body.sweeps?[id]?.blend?.sections.count == 1)
        #expect(body.faces.isEmpty)
        let read = ModelerRead(body)
        #expect(read.sweeps?.first?.blendsInto == 1 && read.sweeps?.first?.ease == "easeInOut")

        let reset = try AgentModelerTests.call(#"{"steps": [{"blend": \#(id), "ease": "easeOut", "turn": 0.0625}]}"#)
        #expect(reset.steps == [.blendSweep(id, ease: .easeOut, turns: [0.0625])])
        try body.run(reset.steps)
        #expect(body.sweeps?[id]?.blend?.ease == .easeOut)
        #expect(body.sweeps?[id]?.blend?.sections.first?.turn == 0.0625)
        // A sweep with no blend refuses, and nothing changes.
        #expect(throws: (any Error).self) { try AgentModelerTests.call(#"{"steps": [{"blend": 1}]}"#) }
    }

    @Test("into none carries the square unchanged and leaves the circle lying there")
    func intoNone() throws {
        let call = try AgentModelerTests.call(#"{"steps": [{"followPath": {"profile": 1, "path": 2, "into": "none"}}]}"#)
        guard case .followFace(_, _, _, _, let into, _, _)? = call.steps.first else { Issue.record("not followPath"); return }
        #expect(into == ModelerBlendInto.none)
    }

    @Test("Switching a blended sweep's hold keeps every shape where it stands")
    func holdSwitchKeepsShapes() throws {
        var (body, square, _, path) = try ModelerFollowBlendTests.scene()
        let made = try body.followPath(face: square, along: .path(path), hold: .follow)
        let before = try #require(body.sweeps?[made.sweep]).mesh()
        let step = try #require(body.switchingHold(of: made.sweep))
        try body.run([step])
        #expect(body.sweeps?[made.sweep]?.hold == .level)
        let after = try #require(body.sweeps?[made.sweep]).mesh()
        let end = before.positions.filter { abs($0.z + 1) < 1e-9 }
        #expect(end.count > 20)
        for p in end { #expect(after.positions.contains { ($0 - p).length < 1e-6 }) }
    }

    @Test("The notice after Follow Path says it blended")
    func notice() {
        #expect(ModelerSession.followNotice(stoodSquare: true, trims: 0, blended: 1) == "Blended 2 shapes")
    }
}
