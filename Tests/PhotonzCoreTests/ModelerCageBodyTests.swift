import Foundation
@testable import PhotonzCore
import Testing

/// Smooth objects in a body: a drawn box turned into a cage, drawn as its
/// smooth surface (one surface `Cage<id>`), kept and read back, and shaped by
/// model_solid's smooth and cage steps.
struct ModelerCageBodyTests {

    static let box: [ModelerStep] = [
        .draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
        .pushPull(.last, by: 2, newFace: false),
    ]

    static func smoothBox() throws -> (ModelerBody, Int) {
        var body = ModelerBody()
        let made = try body.run(box + [.smooth(.last)])
        return (body, made[2])
    }

    @Test("Smooth turns a drawn box into a cage of 8 points and 6 faces; the faces leave the body")
    func smoothABox() throws {
        let (body, id) = try Self.smoothBox()
        #expect(body.faces.isEmpty)
        #expect(body.edges.isEmpty && body.vertices.isEmpty)
        let cage = try #require(body.cages?[id])
        #expect(cage.points.count == 8 && cage.faces.count == 6 && cage.isClosed)
        #expect(abs(cage.cageVolume - 8) < 1e-9)
        #expect(body.check().isEmpty)
        // Its surface is rounder than the box: less volume, still inside.
        let v = body.volume()
        #expect(v > 2 && v < 8)
        let (lo, hi) = try #require(body.bounds())
        #expect(lo.y > -1e-9 && hi.y < 2)
    }

    @Test("The body's mesh draws the cage as one surface Cage<id>, at the view's level or the render's")
    func meshes() throws {
        var (body, id) = try Self.smoothBox()
        try body.editCage(id) { $0.viewLevel = 1; $0.renderLevel = 3 }
        let view = body.mesh(cageLevel: .view)
        let render = body.mesh()
        #expect(view.surfaces.contains { $0.name == "Cage\(id)" })
        #expect(render.triangleCount > view.triangleCount)
        #expect(body.cageLines().count == 12)
    }

    @Test("A body with a cage is kept and read back as it was; one without stores no cages")
    func stored() throws {
        var (body, id) = try Self.smoothBox()
        try body.editCage(id) { $0.setCrease(ModelerCage.EdgeKey(0, 1), 1) }
        let back = try #require(ModelerBody(stored: body.stored()))
        #expect(back == body)
        var plain = ModelerBody()
        try plain.run(Self.box)
        #expect(!String(decoding: plain.stored(), as: UTF8.self).contains("cages"))
    }

    @Test("A solid with a round face is not smoothed, and says why")
    func refusesRound() throws {
        var body = ModelerBody()
        let made = try body.run([.draw(.circle(center: .zero, radius: 1), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let before = body
        #expect(throws: ModelerStepFailure.self) { try body.run([.smooth(.id(made[1]))]) }
        #expect(body == before)
        do {
            try body.run([.smooth(.id(made[1]))])
        } catch let f as ModelerStepFailure {
            #expect(f.words.contains("round") || f.words.contains("curved"))
        }
    }

    @Test("Cage steps shape it: extrude, loop cut, crease and levels, all one run; a bad step undoes the run")
    func cageSteps() throws {
        var (body, id) = try Self.smoothBox()
        let top = try #require(body.cages?[id]?.faces.indices.first { body.cages?[id]?.normal(of: $0).y ?? 0 > 0.9 })
        try body.run([
            .cage(id, .extrude(faces: [top], distance: 1)),
            .cage(nil, .crease(edges: [ModelerCage.EdgeKey(0, 1)], points: [], weight: 1)),
            .cage(nil, .loopCut(ModelerCage.EdgeKey(0, 1), count: 2)),
            .cage(nil, .levels(view: 1, render: 4)),
        ])
        let c = try #require(body.cages?[id])
        #expect(c.faces.count > 10)
        #expect(c.creases.count == 3) // the creased edge, cut in three
        #expect(c.viewLevel == 1 && c.renderLevel == 4)
        let before = body
        #expect(throws: ModelerStepFailure.self) {
            try body.run([.cage(id, .extrude(faces: [0], distance: 1)), .cage(id, .bridge(0, 0))])
        }
        #expect(body == before)
        #expect(throws: ModelerStepFailure.self) { try body.run([.cage(id + 50, .levels(view: 1, render: nil))]) }
        try body.run([.cage(id, .delete)])
        #expect(body.cages == nil)
    }

    @Test("model_solid reads smooth and cage steps")
    func reads() throws {
        let call = try AgentModelerTests.call(#"""
            {"layer": "L", "steps": [
              {"smooth": "last"},
              {"cage": "last", "do": "extrude", "faces": [1], "distance": 0.5},
              {"cage": 4, "do": "extrude", "edges": [[0, 1]], "by": [0, 0, 1]},
              {"cage": 4, "do": "loopCut", "edge": [0, 1], "count": 3},
              {"cage": 4, "do": "crease", "edges": [[0, 1], [1, 3]], "weight": 1},
              {"cage": 4, "do": "move", "points": [2, 3], "by": [0, 0.1, 0]},
              {"cage": 4, "do": "scale", "faces": [2], "center": [0, 0, 0], "factor": 1.2},
              {"cage": 4, "do": "slide", "edges": [[8, 9], [9, 10]], "factor": -0.5},
              {"cage": 4, "do": "bridge", "faces": [3, 7]},
              {"cage": 4, "do": "delete", "faces": [2, 3]},
              {"cage": 4, "do": "dissolve", "points": [5]},
              {"cage": 4, "do": "levels", "view": 1, "render": 3}
            ]}
            """#)
        #expect(call.steps[0] == .smooth(.last))
        #expect(call.steps[1] == .cage(nil, .extrude(faces: [1], distance: 0.5)))
        #expect(call.steps[2] == .cage(4, .extrudeEdges([ModelerCage.EdgeKey(0, 1)], by: Vec3(0, 0, 1))))
        #expect(call.steps[3] == .cage(4, .loopCut(ModelerCage.EdgeKey(0, 1), count: 3)))
        #expect(call.steps[4] == .cage(4, .crease(edges: [ModelerCage.EdgeKey(0, 1), ModelerCage.EdgeKey(1, 3)], points: [], weight: 1)))
        #expect(call.steps[5] == .cage(4, .transform(points: [2, 3], faces: [], edges: [], .move(Vec3(0, 0.1, 0)))))
        #expect(call.steps[8] == .cage(4, .bridge(3, 7)))
        #expect(call.steps[9] == .cage(4, .deleteFaces([2, 3])))
        #expect(call.steps[11] == .cage(4, .levels(view: 1, render: 3)))
        // Points named by mistake never take the whole object with them.
        #expect(try AgentModelerTests.refusal(#"{"steps": [{"cage": 4, "do": "delete", "points": [1]}]}"#)?.contains("dissolve") == true)
        let fold = try AgentModelerTests.refusal(#"{"steps": [{"cage": 4, "do": "fold"}]}"#)

        #expect(fold?.contains("loopCut") == true)
        #expect(try AgentModelerTests.refusal(#"{"steps": [{"cage": 4, "do": "inset", "faces": [1]}]}"#)?.contains("inset") == true)
    }

    @Test("The answer lists each smooth object with its points, faces, creases and levels")
    func answer() throws {
        var (body, id) = try Self.smoothBox()
        try body.run([.cage(id, .crease(edges: [ModelerCage.EdgeKey(0, 1)], points: [2], weight: 0.5))])
        let read = ModelerRead(body)
        let c = try #require(read.cages?.first)
        #expect(c.id == id && c.pointCount == 8 && c.faceCount == 6 && c.closed)
        #expect(c.points?.count == 8 && c.faces?.count == 6)
        #expect(c.creases == [[0, 1, 0.5]])
        #expect(c.pointCreases == [[2, 0.5]])
        #expect(c.volume > 2 && c.volume < 8)
        #expect(read.faces.isEmpty)
    }

    @Test("The car walk's own steps build a sound car body: closed, watertight, a hard shoulder line, a cab above the body")
    func carWalk() throws {
        let walk = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/playtest/modeler-cage-car-walk.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: walk)) as? [String: Any])
        let steps = try #require(json["steps"] as? [[String: Any]])
        var body = ModelerBody()
        var calls = 0
        for step in steps where step["tool"] as? String == "model_solid" {
            let args = try #require(step["arguments"] as? String)
            let call = try AgentModelerTests.call(args)
            try body.run(call.steps)
            calls += 1
        }
        #expect(calls == 3)
        let (id, cage) = try #require(body.cages?.first)
        #expect(cage.isClosed && cage.problems().isEmpty)
        #expect(cage.creases.count == 10)
        let m = try #require(body.cageMeshes(.render).first { $0.0 == id }?.1)
        let s = ModelerMeshSoundness(triangles: m.corners, size: 4)
        #expect(s.watertight && s.volume > 4)
        // The shoulder crease breaks the shading: corners doubled along it.
        #expect(m.positions.count > m.surfacePoints.count)
        let (lo, hi) = try #require(body.bounds())
        #expect(hi.y > 1.3 && lo.y >= 0 && hi.x - lo.x > 3.8)
    }
}
