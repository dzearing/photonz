import Foundation
@testable import PhotonzCore
import Testing

/// Delete in the modelling view takes whatever is picked, by SketchUp's rules
/// (the user, 2026-12-17: "i select a line, hit delete, doesn't get deleted").
@Suite("Delete removes what is picked in the modelling view")
struct ModelerDeleteTests {

    static func rect(_ x: Double, _ z: Double, _ w: Double, _ d: Double, y: Double = 0) -> [Vec3] {
        [Vec3(x, y, z), Vec3(x, y, z + d), Vec3(x + w, y, z + d), Vec3(x + w, y, z)]
    }

    /// x 0...4, y 0...2, z 0...3.
    static func block() throws -> ModelerBody {
        var b = ModelerBody()
        let f = try b.draw(.polygon(rect(0, 0, 4, 3)), on: .plane(.ground))
        try b.pushPull(f, by: 2)
        return b
    }

    static func face(_ b: ModelerBody, _ way: Vec3) throws -> Int {
        try #require(b.faces.keys.sorted().first { id in
            if case .plane(let p)? = b.faces[id]?.surface { return p.normal.dot(way) > 0.999 }
            return false
        })
    }

    static func edge(_ b: ModelerBody, at p: Vec3) throws -> Int { try #require(b.edge(nearest: p, within: 1e-6)) }

    static func openEdges(_ b: ModelerBody) -> Int { b.edgeUses().values.filter { $0.count == 1 }.count }

    // MARK: Lines and edges

    @Test("A loose line goes, and only it")
    func looseLine() throws {
        var b = ModelerBody()
        try b.drawEdges([Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, 1)], on: .ground)
        #expect(b.wires.count == 2)
        try b.delete([.edge(Self.edge(b, at: Vec3(1, 0, 0)))])
        #expect(b.wires.count == 1)
        #expect(b.vertices.count == 2)
        _ = try Self.edge(b, at: Vec3(2, 0, 0.5))
    }

    @Test("A line across a face goes, and the two pieces are one face again")
    func dividingLine() throws {
        let whole = try Self.block()
        var b = whole
        try b.drawEdges([Vec3(0, 2, 1), Vec3(4, 2, 2)], on: ModelerPlane(origin: Vec3(0, 2, 0), normal: Vec3(0, 1, 0)))
        #expect(b.faces.count == 7)
        try b.delete([.edge(Self.edge(b, at: Vec3(2, 2, 1.5)))])
        #expect(b.faces.count == 6)
        #expect(b.edges.count == 12)
        #expect(b.vertices.count == 8)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
        #expect(abs(b.volume() - whole.volume()) < 1e-9)
    }

    @Test("Crossing lines: deleting one arm leaves every other arm as it was")
    func oneArmOfACross() throws {
        var b = try Self.block()
        let top = ModelerPlane(origin: Vec3(0, 2, 0), normal: Vec3(0, 1, 0))
        try b.drawEdges([Vec3(0, 2, 1.5), Vec3(4, 2, 1.5)], on: top)
        try b.drawEdges([Vec3(2, 2, 0), Vec3(2, 2, 3)], on: top)
        #expect(b.faces.count == 9)
        try b.delete([.edge(Self.edge(b, at: Vec3(1, 2, 1.5)))])
        #expect(b.faces.count == 8)
        for p in [Vec3(3, 2, 1.5), Vec3(2, 2, 0.5), Vec3(2, 2, 2.5)] { _ = try Self.edge(b, at: p) }
        #expect(b.edge(nearest: Vec3(1, 2, 1.5), within: 0.5) == nil)
        // Two arms in line are one line now; picked with the last, both go.
        try b.delete([.edge(Self.edge(b, at: Vec3(2, 2, 0.5))), .edge(Self.edge(b, at: Vec3(3, 2, 1.5)))])
        #expect(b.faces.count == 6)
        #expect(b.check().isEmpty)
    }

    @Test("Two arms in line picked together with their crossing leave the third arm alone")
    func pickedArmsNeverTakeAnother() throws {
        var b = try Self.block()
        let top = ModelerPlane(origin: Vec3(0, 2, 0), normal: Vec3(0, 1, 0))
        try b.drawEdges([Vec3(0, 2, 1.5), Vec3(4, 2, 1.5)], on: top)
        try b.drawEdges([Vec3(2, 2, 0), Vec3(2, 2, 3)], on: top)
        // Both arms across and one up: the other up must stay, though it
        // would join the picked one into one line part way through.
        try b.delete([.edge(Self.edge(b, at: Vec3(1, 2, 1.5))), .edge(Self.edge(b, at: Vec3(3, 2, 1.5))),
                      .edge(Self.edge(b, at: Vec3(2, 2, 0.5)))])
        _ = try Self.edge(b, at: Vec3(2, 2, 2.5))
        #expect(b.edge(nearest: Vec3(2, 2, 0.5), within: 0.4) == nil)
        #expect(b.wires.count == 1)
        #expect(b.check().isEmpty)
    }

    @Test("One side of a window joins it to the wall; its other sides stay as lines that can close again")
    func oneSideOfAWindow() throws {
        var b = try Self.block()
        let wall = try Self.face(b, Vec3(0, 0, 1))
        try b.draw(.polygon([Vec3(1, 0.5, 3), Vec3(3, 0.5, 3), Vec3(3, 1.5, 3), Vec3(1, 1.5, 3)]), on: .face(wall))
        #expect(b.faces.count == 7)
        try b.delete([.edge(Self.edge(b, at: Vec3(2, 1.5, 3)))])
        #expect(b.faces.count == 6)
        #expect(b.wires.count == 3)
        #expect(b.check().isEmpty)
        #expect(abs(b.volume() - 24) < 1e-9)
        try b.drawEdges([Vec3(1, 1.5, 3), Vec3(3, 1.5, 3)], on: ModelerPlane(origin: Vec3(0, 0, 3), normal: Vec3(0, 0, 1)))
        #expect(b.faces.count == 7)
        #expect(b.wires.isEmpty)
    }

    @Test("An edge where two faces meet takes both, and the other edges stay")
    func boundingEdge() throws {
        var b = try Self.block()
        try b.delete([.edge(Self.edge(b, at: Vec3(2, 2, 3)))])
        #expect(b.faces.count == 4)
        #expect(b.edges.count == 11)
        #expect(b.vertices.count == 8)
        #expect(Self.openEdges(b) == 6)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
        #expect(ModelerBody(stored: b.stored()) == b)
    }

    @Test("The open solid can be drawn closed again")
    func openShellClosesAgain() throws {
        var b = try Self.block()
        try b.delete([.face(Self.face(b, Vec3(0, 1, 0)))])
        #expect(b.faces.count == 5)
        // Any one edge of the opening drawn over closes it, SketchUp's way.
        try b.drawEdges([Vec3(0, 2, 0), Vec3(4, 2, 0)], on: ModelerPlane(origin: Vec3(0, 2, 0), normal: Vec3(0, 1, 0)))
        #expect(b.faces.count == 6)
        #expect(abs(b.volume() - 24) < 1e-9)
        // Drawn on the plane seen from the other side too, and over an edge
        // of a closed solid nothing happens.
        try b.delete([.face(Self.face(b, Vec3(0, 0, 1)))])
        try b.drawEdges([Vec3(0, 0, 3), Vec3(4, 0, 3)], on: ModelerPlane(origin: Vec3(0, 0, 3), normal: Vec3(0, 0, -1)))
        #expect(b.faces.count == 6)
        #expect(abs(b.volume() - 24) < 1e-9)
        let closed = b
        #expect(try b.drawEdges([Vec3(0, 0, 3), Vec3(4, 0, 3)], on: ModelerPlane(origin: Vec3(0, 0, 3), normal: Vec3(0, 0, 1))).isEmpty)
        #expect(b == closed)
    }

    @Test("A sheet closed against a solid goes without leaving a second line on the solid's edge")
    func aSheetAgainstASolid() throws {
        var b = try Self.block()
        let made = try b.drawEdges([Vec3(0, 2, 3), Vec3(2, 3, 3), Vec3(4, 2, 3)], on: ModelerPlane(origin: Vec3(0, 0, 3), normal: Vec3(0, 0, 1)))
        try b.delete([.face(#require(made.first))])
        #expect(b.wires.count == 2)
        #expect(b.edges.count == 14)
        #expect(b.faces.count == 6)
    }

    // MARK: Faces and corners

    @Test("A face goes and leaves its edges")
    func aFace() throws {
        var b = try Self.block()
        try b.delete([.face(Self.face(b, Vec3(0, 1, 0)))])
        #expect(b.faces.count == 5)
        #expect(b.edges.count == 12)
        #expect(Self.openEdges(b) == 4)
        #expect(b.check().isEmpty)

        var sheet = ModelerBody()
        let f = try sheet.draw(.polygon(Self.rect(0, 0, 4, 3)), on: .plane(.ground))
        try sheet.delete([.face(f)])
        #expect(sheet.faces.isEmpty)
        #expect(sheet.wires.count == 4)
    }

    @Test("A corner takes the loose lines that end there, and nothing of a solid")
    func aCorner() throws {
        var b = try Self.block()
        try b.drawEdges([Vec3(4, 0, 0), Vec3(6, 0, 0), Vec3(6, 0, 1)], on: .ground)
        let solid = b.faces
        let v = try #require(b.vertices.first { ($0.value.position - Vec3(6, 0, 0)).length < 1e-9 }?.key)
        #expect(b.canDelete([.vertex(v)]))
        try b.delete([.vertex(v)])
        #expect(b.wires.isEmpty)
        #expect(b.faces == solid)
        let corner = try #require(b.vertices.first { ($0.value.position - Vec3(4, 2, 3)).length < 1e-9 }?.key)
        #expect(!b.canDelete([.vertex(corner)]))
        let before = b
        #expect(throws: ModelerError.nothingPicked) { try b.delete([.vertex(corner)]) }
        #expect(b == before)
    }

    // MARK: Round things

    @Test("Deleting a picked round makes the edge sharp; the solid keeps its faces")
    func aRound() throws {
        var b = try Self.block()
        let e = try Self.edge(b, at: Vec3(2, 2, 3))
        try b.soften([e], ModelerSoftening(.round, size: 0.2))
        let done = try b.delete([.edge(e)])
        #expect(done.madeSharp == [e])
        #expect(b == (try Self.block()))
    }

    @Test("A face of a fully rounded box goes, and every round still drawn is sound",
          arguments: [Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(0, -1, 0)])
    func aFaceOfARoundedBox(_ way: Vec3) throws {
        var b = try Self.block()
        try b.soften(b.softenableEdges(), ModelerSoftening(.round, size: 0.2))
        try b.run([.delete([.face(Self.face(b, way))])])
        #expect(b.faces.count == 5)
        // The four round the opening have one face now, so they are sharp.
        // The other eight are rounds still: a tray keeps its corners round.
        #expect(b.softenings?.count == 8)
        let drawn = b.softened(detail: .standard)
        #expect(drawn.isSound)
        #expect(drawn.dropped.isEmpty)
        #expect(b.isWhole(drawn))
        // And the open shell goes on being worked on.
        let side = try #require(b.faces.keys.sorted().first { !b.standsFlatOpposite($0, way) })
        try b.run([.draw(.circle(center: b.middleOfFace(side), radius: 0.3), on: .id(side))])
        #expect(b.faces.count == 6)
    }

    @Test("A whole rounded box picked goes whole")
    func wholeRoundedBox() throws {
        var b = try Self.block()
        try b.soften(b.softenableEdges(), ModelerSoftening(.round, size: 0.2))
        try b.delete(b.faces.keys.map { .face($0) } + b.edges.keys.map { .edge($0) })
        #expect(b == { var e = ModelerBody(); e.nextID = b.nextID; return e }())
    }

    @Test("A cylinder: its rim takes the cap and the side and leaves no seam; its seam alone stays")
    func aCylinder() throws {
        var c = ModelerBody()
        let f = try c.draw(.circle(centre: .zero, radius: 1), on: .plane(.ground))
        try c.pushPull(f, by: 2)
        let seam = try #require(c.edges.first { if case .line = $0.value.curve { true } else { false } }?.key)
        var b = c
        #expect(throws: ModelerError.roundSeam) { try b.delete([.edge(seam)]) }
        #expect(b == c)
        let rim = try #require(c.edges.first { abs(c.position($0.value.start).y - 2) < 1e-9 && $0.key != seam }?.key)
        try b.delete([.edge(rim)])
        #expect(b.faces.count == 1)
        #expect(b.edges.count == 1)
        #expect(b.wires.isEmpty)
        // The side on its own leaves both circles.
        b = c
        let side = try #require(c.faces.first { if case .cylinder = $0.value.surface { true } else { false } }?.key)
        try b.delete([.face(side)])
        #expect(b.faces.count == 2)
        #expect(b.edges.count == 2)
        #expect(b.check().isEmpty)
    }

    // MARK: Several at once, and steps

    @Test("Many picks go in one step, and the body before it is untouched to come back to")
    func manyAtOnce() throws {
        var b = try Self.block()
        try b.drawEdges([Vec3(0, 2, 1), Vec3(4, 2, 1)], on: ModelerPlane(origin: Vec3(0, 2, 0), normal: Vec3(0, 1, 0)))
        try b.drawEdges([Vec3(5, 0, 0), Vec3(6, 0, 0)], on: .ground)
        var s = ModelerSession(body: b)
        s.setTool(.select)
        s.pickExactly([.edge(try Self.edge(b, at: Vec3(2, 2, 1))), .face(try Self.face(b, Vec3(0, 0, 1))),
                       .edge(try Self.edge(b, at: Vec3(5.5, 0, 0)))])
        let going1 = s.deletePick()
        let steps = try #require(going1)
        #expect(steps.count == 1)
        var after = b
        try after.run(steps)
        #expect(after.faces.count == 5)
        #expect(after.wires.isEmpty)
        #expect(after.check().isEmpty)
        // Undo hands back the stored body: the same one, loose line and all.
        #expect(ModelerBody(stored: b.stored()) == b)
    }

    @Test("Everything picked and deleted leaves an empty body")
    func everything() throws {
        var b = try Self.block()
        try b.delete(b.faces.keys.map { .face($0) } + b.edges.keys.map { .edge($0) })
        #expect(b.faces.isEmpty && b.edges.isEmpty && b.vertices.isEmpty && b.looseEdges == nil)
    }

    @Test("The Delete key: a size being typed first, then nothing at all with nothing picked")
    func theKey() throws {
        let b = try Self.block()
        var s = ModelerSession(body: b)
        s.setTool(.select)
        let going2 = s.deletePick()
        #expect(going2 == nil)
        #expect(!s.canDeletePick)
        s.pickExactly([.face(try Self.face(b, Vec3(0, 1, 0)))])
        #expect(s.canDeletePick)
        // Mid-draw the pick is safe: Delete is the size's.
        s.draft = .circle(face: nil, plane: .ground, centre: .zero, rim: Vec3(1, 0, 0))
        _ = s.type("2")
        _ = s.type("5")
        #expect(!s.canDeletePick)
        let going3 = s.deletePick()
        #expect(going3 == nil)
        s.deleteTyped()
        #expect(s.typed == "2")
    }

    @Test("What Delete says: a round only made sharp, a corner faces need; a right-click keeps the pick it is in")
    func whatDeleteSays() throws {
        var b = try Self.block()
        let edge = try Self.edge(b, at: Vec3(2, 2, 3))
        try b.soften([edge], ModelerSoftening(.round, size: 0.2))
        let steps: [ModelerStep] = [.delete([.edge(edge)])]
        #expect(ModelerSession.deleteNotice(steps, before: b) == "Made sharp, edge kept")
        #expect(ModelerSession.deleteNotice([.delete([.vertex(1)])], before: b) == nil)
        var s = ModelerSession(body: try Self.block())
        s.setTool(.select)
        let (one, two) = (ModelerPick.face(s.body.faces.keys.min() ?? 0), ModelerPick.face(s.body.faces.keys.max() ?? 0))
        s.pickExactly([one, two])
        s.pickForDelete(one)
        #expect(s.picks == [one, two])
        s.pickExactly([two])
        s.pickForDelete(one)
        #expect(s.picks == [one])
        s.pickExactly([.vertex(s.body.vertices.keys.min() ?? 0)])
        let going4 = s.deletePick()
        #expect(going4 == nil)
        #expect(s.deleteRefusal == "Faces need that corner")
        #expect(!s.body.isBlank)
        #expect(ModelerBody().isBlank)
    }

    @Test("Delete on a smooth object: a picked face leaves an opening, all of it picked goes whole")
    func aSmoothObject() throws {
        var b = try Self.block()
        let cage = try b.smooth(solidWith: try Self.face(b, Vec3(0, 1, 0)))
        var s = ModelerSession(body: b)
        s.setTool(.select)
        let faces = Set(try #require(b.cages?[cage]).faces.indices)
        s.setCagePick(ModelerCagePick(cage: cage, faces: faces))
        let going5 = s.deletePick()
        #expect(going5 == [.cage(cage, .delete)])
        s.setCagePick(ModelerCagePick(cage: cage, faces: [0]))
        let going6 = s.deletePick()
        let steps = try #require(going6)
        #expect(steps == [.cage(cage, .deleteFaces([0]))])
        try b.run(steps)
        #expect(b.cages?[cage]?.openEdges.count == 4)
        // The faces left are numbered afresh: none of them is lit in its place.
        s.replaceBody(b)
        #expect(s.cagePick == nil)
    }

    @Test("model_solid deletes faces by id and edges by a point on each, in one step")
    func anAgentsStep() throws {
        func step(_ json: String) throws -> ModelerStep? {
            let all = #"{"steps": ["# + json + "]}"
            guard case .success(.modelSolid(_, let call)) = try AgentModelerTests.request(all) else { return nil }
            return call.steps.first
        }
        #expect(try step(#"{"delete": [3, 7]}"#) == .delete([.face(3), .face(7)]))
        #expect(try step(#"{"delete": 3, "edges": [[1, 2, 3]]}"#) == .delete([.face(3)], near: [Vec3(1, 2, 3)]))
        #expect(try step(#"{"delete": []}"#) == nil)
        var b = try Self.block()
        try b.run([.delete([], near: [Vec3(2, 2, 3)])])
        #expect(b.faces.count == 4)
        do {
            try b.run([.delete([], near: [Vec3(9, 9, 9)])])
            Issue.record("an edge that is not there was deleted")
        } catch let f as ModelerStepFailure {
            #expect(f.words.contains("no edge there"))
        }
    }
}

extension ModelerBody {
    func middleOfFace(_ id: Int) -> Vec3 {
        ComboFace(self, id)?.centre ?? .zero
    }
    func standsFlatOpposite(_ id: Int, _ way: Vec3) -> Bool {
        guard case .plane(let p)? = faces[id]?.surface else { return true }
        return abs(p.normal.dot(way)) > 0.5
    }
}
