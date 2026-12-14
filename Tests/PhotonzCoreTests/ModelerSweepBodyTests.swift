import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path on a body and for an agent: a sweep is a step like any other
/// (one undo with the rest, or none), kept as its curves so it can be
/// reshaped, drawn with the body under its own name, counted in its box and
/// volume, and read back with where it trimmed.
@Suite("Follow Path on a body")
struct ModelerSweepBodyTests {

    static let mouldingJSON = """
    {"steps": [{"followPath": {
      "profile": [[0,0], [0,-0.15], [0.02,-0.15], [0.035,-0.13], {"curve": [[0.035,-0.07], [0.05,-0.035], [0.09,-0.03]]}, [0.11,-0.01], [0.12,-0.01], [0.12,0]],
      "path": [[0,2.4,0], [4,2.4,0], [4,2.4,4], [0,2.4,4]],
      "closed": true
    }}]}
    """

    @Test("An agent sweeps a moulding round a room: one step, a sweep the body draws, measures and reads back")
    func agentSweepsAMoulding() throws {
        let call = try AgentModelerTests.call(Self.mouldingJSON)
        var body = ModelerBody()
        let made = try body.run(call.steps)
        #expect(body.sweeps?.count == 1)
        let id = try #require(made.first)
        #expect(body.sweeps?[id] != nil)
        let mesh = body.mesh()
        #expect(mesh.surfaceNames.contains("Sweep\(id)"))
        let (lo, hi) = try #require(body.bounds())
        #expect(abs(lo.y - 2.25) < 1e-6 && abs(hi.y - 2.4) < 1e-6)
        #expect(hi.x > 3.9 && hi.z > 3.9)
        #expect(body.volume() > 0)
        let read = ModelerRead(body)
        #expect(read.sweeps?.first?.id == id)
        #expect(read.sweeps?.first?.closed == true)
        #expect(read.sweeps?.first?.length == 16)
        // Kept as its curves: the stored body brings the sweep back.
        let back = try #require(ModelerBody(stored: body.stored()))
        #expect(back == body)
    }

    @Test("A body with no sweeps stores exactly as before")
    func noSweepsNoChange() throws {
        var body = ModelerBody()
        _ = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1), Vec3(0, 0, 1)]), on: .plane(.ground))
        let text = String(decoding: body.stored(), as: UTF8.self)
        #expect(!text.contains("sweeps"))
    }

    @Test("Reshaping a sweep changes it in place, one step; a reshape that would overlap itself changes nothing")
    func reshape() throws {
        var body = ModelerBody()
        let made = try body.run(try AgentModelerTests.call(Self.mouldingJSON).steps)
        let id = try #require(made.first)
        let before = body
        // Move the bend: the room becomes 5 m wide.
        let wider = Self.mouldingJSON.replacingOccurrences(of: "[4,2.4,0], [4,2.4,4]", with: "[5,2.4,0], [5,2.4,4]")
            .replacingOccurrences(of: "\"closed\": true", with: "\"closed\": true, \"reshape\": \(id)")
        try body.run(try AgentModelerTests.call(wider).steps)
        #expect(body.sweeps?.count == 1)
        #expect(ModelerRead(body).sweeps?.first?.length == 18)
        // A U-turn narrower than the moulding is refused with words, and the body is untouched.
        let narrow = """
        {"steps": [{"followPath": {"profile": [[0,0], [0,-0.15], [0.12,-0.15], [0.12,0]],
          "path": [[0,0,0], [1,0,0], [1,0,0.05], [0,0,0.05]], "reshape": \(id)}}]}
        """
        let after = body
        #expect(throws: ModelerStepFailure.self) { try body.run(try AgentModelerTests.call(narrow).steps) }
        #expect(body == after)
        do {
            try body.run(try AgentModelerTests.call(narrow).steps)
        } catch let f as ModelerStepFailure {
            #expect(f.words.contains("closer to itself than the profile reaches"))
        }
        #expect(body != before)
    }

    @Test("A spiral handrail by agent: a helix path held level")
    func spiralHandrail() throws {
        let json = """
        {"steps": [{"followPath": {"profile": {"circle": {"radius": 0.03}},
          "path": {"helix": {"center": [0,3,0], "radius": 1, "rise": -3, "turns": 2}}, "hold": "level"}}]}
        """
        var body = ModelerBody()
        try body.run(try AgentModelerTests.call(json).steps)
        let (lo, hi) = try #require(body.bounds())
        #expect(abs(lo.y - (-0.03)) < 1e-3 && abs(hi.y - 3.03) < 1e-3)
        #expect(ModelerRead(body).sweeps?.first?.hold == "level")
    }

    @Test("A pipe with a hole, along an S curve and an arc, left open at the ends")
    func openPipe() throws {
        let json = """
        {"steps": [{"followPath": {"profile": {"circle": {"radius": 0.05}}, "holes": [{"circle": {"radius": 0.04}}],
          "path": [[0,0.5,0], [0.5,0.5,0], {"curve": [[2,0.5,0], [0.5,0.5,2], [2,0.5,2]]}, {"arc": [[3,0.5,3], [2,0.5,4]]}], "open": true}}]}
        """
        var body = ModelerBody()
        try body.run(try AgentModelerTests.call(json).steps)
        #expect(body.sweeps?.first?.value.capped == false)
        #expect(body.sweeps?.first?.value.profile.holes.count == 1)
    }

    @Test("Mistakes in a followPath step say what a step looks like")
    func refusals() throws {
        let noPath = try AgentModelerTests.refusal(#"{"steps": [{"followPath": {"profile": [[0,0],[1,0],[1,1]]}}]}"#)
        #expect(noPath?.contains("path is a list") == true)
        let badProfile = try AgentModelerTests.refusal(#"{"steps": [{"followPath": {"profile": [[0,0,0]], "path": [[0,0,0],[1,0,0]]}}]}"#)
        #expect(badProfile?.contains("profile is") == true)
        let badHold = try AgentModelerTests.refusal(#"{"steps": [{"followPath": {"profile": {"circle": {"radius": 0.1}}, "path": [[0,0,0],[1,0,0]], "hold": "spin"}}]}"#)
        #expect(badHold?.contains("follow") == true, "\(badHold ?? "")")
    }
}
