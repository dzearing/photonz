import Foundation
import Testing
@testable import PhotonzCore

/// A walk that stays up and takes further steps as they are written
/// (`PlaytestLive`), which is how a tester uses the app by hand.
@Suite("A live playtest")
struct PlaytestLiveTests {
    private func decode(_ json: String) throws -> PlaytestScript {
        try PlaytestScript.decode(Data(json.utf8))
    }

    @Test("An ordinary walk is not live")
    func ordinaryWalk() throws {
        let walk = try decode(#"{"steps": [{"do": "wait", "seconds": 1}]}"#)
        #expect(walk.live == nil)
        #expect(walk.liveDirectory(besides: URL(fileURLWithPath: "/tmp/a/walk.json")) == nil)
    }

    @Test("The folder is absolute, or beside the script")
    func folder() throws {
        let script = URL(fileURLWithPath: "/tmp/a/walk.json")
        #expect(try decode(#"{"live": "/tmp/b", "steps": []}"#).liveDirectory(besides: script)?.path == "/tmp/b")
        #expect(try decode(#"{"live": "asks", "steps": []}"#).liveDirectory(besides: script)?.path == "/tmp/a/asks")
    }

    @Test("A live folder that is not a name is refused", arguments: ["\"\"", "true", "3"])
    func badFolder(value: String) {
        #expect(throws: PlaytestScriptError.self) { try decode("{\"live\": \(value), \"steps\": []}") }
    }

    @Test("Asks and answers never share a name")
    func names() {
        #expect(PlaytestLive.askName(3) == "3.json")
        #expect(PlaytestLive.answerName(3) == "3.done.json")
        #expect(PlaytestLive.askName(3) != PlaytestLive.answerName(3))
    }

    @Test("A batch says steps and nothing a walk already settled")
    func batches() throws {
        #expect(PlaytestLive.trouble(with: try decode(#"{"steps": [{"do": "wait", "seconds": 1}]}"#)) == nil)
        for bad in [#"{"steps": []}"#,
                    #"{"out": "/tmp/x", "steps": [{"do": "wait", "seconds": 1}]}"#,
                    #"{"live": "/tmp/x", "steps": [{"do": "wait", "seconds": 1}]}"#,
                    #"{"setup": {"forget": ["all"]}, "steps": [{"do": "wait", "seconds": 1}]}"#] {
            #expect(PlaytestLive.trouble(with: try decode(bad)) != nil, "\(bad)")
        }
    }
}
