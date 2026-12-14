import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Picking points, edges and faces in the modelling view (`ModelerPicking`):
/// a pick mode picks only its kind, Shift adds and Command takes away, a
/// double click picks an edge's loop or a face with its edges, a triple click
/// everything joined, and switching modes turns the pick into the new kind.
struct ModelerPickingTests {

    /// A 2 by 2 floor at the origin pulled up 1: x and z from -1 to 1, y 0 to 1.
    static func block(at x: Double = 0) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(x, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func face(_ body: ModelerBody, normal n: Vec3) throws -> Int {
        try #require(body.faces.keys.sorted().first { id in
            if case .plane(let p)? = body.faces[id]?.surface { return p.normal.dot(n) > 0.99 }
            return false
        })
    }

    static func edge(_ body: ModelerBody, from a: Vec3, to b: Vec3) throws -> Int {
        try #require(body.edges.keys.sorted().first { id in
            guard let e = body.edges[id] else { return false }
            let p = body.position(e.start), q = body.position(e.end)
            return ((p - a).length < 1e-6 && (q - b).length < 1e-6) || ((p - b).length < 1e-6 && (q - a).length < 1e-6)
        })
    }

    static func vertex(_ body: ModelerBody, _ p: Vec3) throws -> Int {
        try #require(body.vertices.keys.sorted().first { (body.vertices[$0]?.position ?? .zero) == p })
    }

    /// A ray straight down onto `(x, z)`.
    static func down(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 5, z), direction: Vec3(0, -1, 0))
    }

    /// The block with its four sides cut across at half height: a band of
    /// four edges round it, every corner on the band where four edges meet.
    static func banded() throws -> ModelerBody {
        var body = try block()
        let sides: [(Vec3, Vec3, Vec3)] = [
            (Vec3(1, 0, 0), Vec3(1, 0.5, -1), Vec3(1, 0.5, 1)),
            (Vec3(0, 0, 1), Vec3(1, 0.5, 1), Vec3(-1, 0.5, 1)),
            (Vec3(-1, 0, 0), Vec3(-1, 0.5, 1), Vec3(-1, 0.5, -1)),
            (Vec3(0, 0, -1), Vec3(-1, 0.5, -1), Vec3(1, 0.5, -1)),
        ]
        for (n, a, b) in sides {
            let id = try face(body, normal: n)
            _ = try body.split(id, from: a, to: b)
        }
        return body
    }

    // MARK: Loops

    @Test("A double click on a box's edge picks the loop round the face nearest the eye: a box's corner has only three edges")
    func aBoxEdgeLoopsRoundItsFace() throws {
        let body = try Self.block()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        let front = try Self.face(body, normal: Vec3(0, 0, 1))
        let edge = try Self.edge(body, from: Vec3(-1, 1, 1), to: Vec3(1, 1, 1))
        #expect(Set(ModelerPicking.loop(from: edge, near: top, in: body)) == ModelerPickFacts.edges(of: top, in: body))
        #expect(Set(ModelerPicking.loop(from: edge, near: front, in: body)) == ModelerPickFacts.edges(of: front, in: body))
    }

    @Test("Across corners where four edges meet the loop runs straight on: the band round a box cut across its sides")
    func aBandIsOneLoop() throws {
        let body = try Self.banded()
        #expect(body.faces.count == 10)
        let band = try Self.edge(body, from: Vec3(1, 0.5, -1), to: Vec3(1, 0.5, 1))
        let loop = ModelerPicking.loop(from: band, near: nil, in: body)
        #expect(loop.count == 4)
        for id in loop {
            let pts = body.points(ofEdge: id)
            #expect(pts.allSatisfy { abs($0.y - 0.5) < 1e-6 }, "every edge of the loop is on the band")
        }
    }

    @Test("A push-pull with Option leaves the old outline round the solid: a double click on it picks the whole band")
    func aCopiedPushLeavesABand() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 3, height: 2), on: nil),
                      .pushPull(.last, by: 0.8, newFace: false),
                      .pushPull(.last, by: 0.8, newFace: true)])
        let band = try Self.edge(body, from: Vec3(1.5, 0.8, -1), to: Vec3(1.5, 0.8, 1))
        let loop = ModelerPicking.loop(from: band, near: nil, in: body)
        #expect(loop.count == 4)
        #expect(loop.allSatisfy { id in body.points(ofEdge: id).allSatisfy { abs($0.y - 0.8) < 1e-6 } })
    }

    @Test("An edge of a rectangle drawn inside a face loops round that rectangle")
    func anInsetRectangleIsItsOwnLoop() throws {
        var body = try Self.block()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        try body.run([.draw(.rectangle(center: Vec3(0, 1, 0), width: 1, height: 1), on: .id(top))])
        let edge = try Self.edge(body, from: Vec3(-0.5, 1, 0.5), to: Vec3(0.5, 1, 0.5))
        let loop = ModelerPicking.loop(from: edge, near: top, in: body)
        #expect(loop.count == 4)
        #expect(loop.allSatisfy { id in body.points(ofEdge: id).allSatisfy { abs($0.x) <= 0.5 + 1e-6 && abs($0.z) <= 0.5 + 1e-6 } })
    }

    @Test("Everything joined: a triple click on one of two boxes picks that box's eight corners, twelve edges and six faces")
    func connectedStaysOnItsPiece() throws {
        var body = try Self.block()
        try body.run([.draw(.rectangle(center: Vec3(5, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        let all = ModelerPicking.connected(to: .face(top), in: body)
        #expect(all.vertices.count == 8)
        #expect(all.edges.count == 12)
        #expect(all.faces.count == 6)
    }

    // MARK: Modes

    @Test("With no pick mode Select picks an edge, else a face, as before; a mode picks only its kind")
    func modesPickOnlyTheirKind() throws {
        let body = try Self.block()
        var s = ModelerSession(body: body)
        #expect(s.tool == .select)
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        s.pick(Self.down(0, 0))
        #expect(s.picks == [.face(top)])
        s.pick(Self.down(0, 0.995))
        guard case .edge? = s.picked else { Issue.record("an edge near the pointer is picked first"); return }

        s.setPickMode(.edge)
        s.pick(Self.down(0, 0))
        #expect(s.picks.isEmpty, "edge mode picks no face")

        s.setPickMode(.face)
        s.pick(Self.down(0, 0.995))
        #expect(s.picks == [.face(top)], "face mode picks the face even beside an edge")

        s.setPickMode(.vertex)
        s.pick(Self.down(0.98, 0.98))
        #expect(s.picks == [.vertex(try Self.vertex(body, Vec3(1, 1, 1)))])
        s.pick(Self.down(0, 0))
        #expect(s.picks.isEmpty, "point mode picks nothing far from a corner")
    }

    @Test("The pointer lights only what a click would pick, and only in a pick mode")
    func hoverFollowsTheMode() throws {
        let body = try Self.block()
        var s = ModelerSession(body: body)
        s.move(Self.down(0.98, 0.98), at: .zero)
        #expect(s.hoverPick == nil)
        s.setPickMode(.vertex)
        s.move(Self.down(0.98, 0.98), at: .zero)
        #expect(s.hoverPick == .vertex(try Self.vertex(body, Vec3(1, 1, 1))))
        s.setPickMode(.face)
        s.move(Self.down(0.98, 0.98), at: .zero)
        #expect(s.hoverPick == .face(try Self.face(body, normal: Vec3(0, 1, 0))))
    }

    @Test("Shift adds to the pick, Command takes away, and a plain click on nothing lets it all go")
    func shiftAddsCommandRemoves() throws {
        let body = try Self.block()
        var s = ModelerSession(body: body)
        s.setPickMode(.vertex)
        s.pick(Self.down(0.98, 0.98))
        s.pick(Self.down(-0.98, 0.98), .add)
        s.pick(Self.down(-0.98, -0.98), .add)
        #expect(s.picks.count == 3)
        s.pick(Self.down(-0.98, 0.98), .add)
        #expect(s.picks.count == 3, "adding what is picked keeps one of it")
        s.pick(Self.down(-0.98, 0.98), .remove)
        #expect(s.picks.count == 2)
        #expect(s.picked == .vertex(try Self.vertex(body, Vec3(-1, 1, -1))))
        s.pick(Self.down(30, 30))
        #expect(s.picks.isEmpty)
    }

    @Test("Double click: an edge's loop, a face with its edges, and in a mode the same as that kind")
    func doubleClickPicksLoops() throws {
        let body = try Self.block()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        let topEdges = ModelerPickFacts.edges(of: top, in: body)
        var s = ModelerSession(body: body)
        s.pickLoop(Self.down(0, 0.995))
        #expect(Set(s.picks) == Set(topEdges.map { ModelerPick.edge($0) }))
        s.pickLoop(Self.down(0, 0))
        #expect(Set(s.picks) == Set([ModelerPick.face(top)] + topEdges.map { .edge($0) }))

        s.setPickMode(.vertex)
        s.pickLoop(Self.down(0.98, 0.98))
        #expect(s.picks.count == 4)
        #expect(s.picks.allSatisfy { if case .vertex = $0 { true } else { false } })

        s.setPickMode(.face)
        s.pickLoop(Self.down(0, 0))
        #expect(s.picks == [.face(top)])

        // Shift adds a second loop to the first.
        s.setPickMode(.edge)
        var banded = ModelerSession(body: try Self.banded())
        banded.setPickMode(.edge)
        let side = ModelerRay(origin: Vec3(5, 0.5, 0.3), direction: Vec3(-1, 0, 0))
        banded.pickLoop(side)
        #expect(banded.picks.count == 4)
        banded.pickLoop(Self.down(0, 0.995), .add)
        #expect(banded.picks.count == 8)
    }

    @Test("Triple click picks everything joined to what is under the pointer, as the mode's kind")
    func tripleClickPicksThePiece() throws {
        var s = ModelerSession(body: try Self.block())
        s.pickConnected(Self.down(0, 0))
        #expect(ModelerPickCount(s.picks) == {
            var c = ModelerPickCount([])
            c.faces = 6
            c.edges = 12
            return c
        }())
        s.setPickMode(.vertex)
        s.pickConnected(Self.down(0.98, 0.98))
        #expect(s.picks.count == 8)
    }

    @Test("Switching modes turns the pick into the new kind: a face into its edges or corners, and back")
    func switchingModesConverts() throws {
        let body = try Self.block()
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        var s = ModelerSession(body: body)
        s.setPickMode(.face)
        s.pick(Self.down(0, 0))
        s.setPickMode(.edge)
        #expect(Set(s.picks) == Set(ModelerPickFacts.edges(of: top, in: body).map { ModelerPick.edge($0) }))
        s.setPickMode(.vertex)
        #expect(s.picks.count == 4)
        s.setPickMode(.face)
        #expect(s.picks == [.face(top)])
        s.setPickMode(nil)
        #expect(s.picks == [.face(top)], "no mode leaves the pick as it is")
    }

    @Test("Frame Selection frames every pick, and picks follow an edit")
    func boundsAndFollowing() throws {
        let body = try Self.block()
        var s = ModelerSession(body: body)
        s.setPickMode(.vertex)
        s.pick(Self.down(0.98, 0.98))
        s.pick(Self.down(-0.98, -0.98), .add)
        let (lo, hi) = try #require(s.pickedBounds())
        #expect(lo == Vec3(-1, 1, -1))
        #expect(hi == Vec3(1, 1, 1))
        var grown = body
        try grown.run([.draw(.rectangle(center: Vec3(5, 0, 0), width: 1, height: 1), on: nil)])
        s.replaceBody(grown)
        #expect(s.picks.count == 2)
    }

    // MARK: Seeing corners

    @Test("Point mode draws the corners the camera sees: seven of a box's eight, all eight see-through")
    func visibleCorners() throws {
        let body = try Self.block()
        let (lo, hi) = try #require(body.bounds())
        let camera = ModelerCamera.framing(lo, hi)
        let picker = ModelerPicker(body)
        let size = CGSize(width: 800, height: 600)
        #expect(picker.visibleVertices(camera: camera, in: size, throughFaces: false).count == 7)
        #expect(picker.visibleVertices(camera: camera, in: size, throughFaces: true).count == 8)
    }

    // MARK: Panel

    @Test("The panel tells a point by its place and several picks by how many of each")
    func factsForPointsAndSeveral() throws {
        let body = try Self.block()
        let v = try Self.vertex(body, Vec3(1, 1, 1))
        guard case .vertex(let f) = ModelerPickFacts.facts(of: [.vertex(v)], in: body) else {
            Issue.record("a point")
            return
        }
        #expect(ModelerPickFacts.pointText(f.position) == "1, 1, 1 m")
        let top = try Self.face(body, normal: Vec3(0, 1, 0))
        let picks = [ModelerPick.face(top)] + ModelerPickFacts.edges(of: top, in: body).sorted().map { ModelerPick.edge($0) }
        guard case .several(let many) = ModelerPickFacts.facts(of: picks, in: body) else {
            Issue.record("several")
            return
        }
        #expect(ModelerPickFacts.countText(many) == "1 face, 4 edges")
        #expect(abs(many.length - 8) < 1e-9)
    }
}
