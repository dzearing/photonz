import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// make_reel: a whole reel of an app laid out from its screenshots in one
/// call, the storyboard an agent then refines (task
/// `a-sizzle-reel-made-in-photonz-itself-not-as-an-h`).
@Suite("A whole reel laid out in one call")
struct AgentMakeReelTests {

    static func call(_ json: String) throws -> AgentMakeReel {
        guard case .makeReel(_, let call) = try AgentTools.request(
            tool: "make_reel", arguments: AgentJSON.parse(Data(json.utf8))).get() else {
            throw AgentToolError("not make_reel")
        }
        return call
    }

    static let four = """
        {"seconds": 30, "music": "epic", "backdrop": "Light Rays",
         "shots": [
           {"path": "/s/1.png", "focus": {"x": 0, "y": 0, "width": 900, "height": 600}, "headline": "Every pane", "line": "In order",
            "clicks": [{"x": 40, "y": 50}]},
           {"path": "/s/2.png", "headline": "One list", "handover": "whipPan"},
           {"historyIndex": 3, "headline": "See it all", "side": "center", "lengthSeconds": 8},
           {"path": "/s/4.png", "headline": "Beside your shell", "handover": "zoomThrough"}
         ],
         "end": {"text": "Ghoztty", "subtitle": "The terminal for many sessions"}}
        """

    @Test("make_reel is read into its shots, music, backdrop and end card")
    func reads() throws {
        let call = try Self.call(Self.four)
        #expect(call.lengthMS == 30000)
        #expect(call.music == "epic")
        #expect(call.backdrop == .lightRays)
        #expect(call.shots.count == 4)
        #expect(call.shots[0].source == .path("/s/1.png"))
        #expect(call.shots[0].focus == CGRect(x: 0, y: 0, width: 900, height: 600))
        #expect(call.shots[0].clicks == [AgentShotClick(x: 40, y: 50)])
        #expect(call.shots[1].handover == .whipPan)
        #expect(call.shots[2].source == .history(index: 3) && call.shots[2].side == .center && call.shots[2].lengthMS == 8000)
        #expect(call.end == AgentReelEnd(text: "Ghoztty", subtitle: "The terminal for many sessions", style: nil))
        #expect(call.lit)

        let bare = try Self.call(#"{"shots": [{"path": "/a.png"}], "backdrop": "none", "music": "none"}"#)
        #expect(bare.backdrop == nil && bare.music == nil && bare.end == nil && bare.lengthMS == nil)

        for bad in [
            #"{"shots": []}"#,
            #"{"shots": [{"headline": "no picture"}]}"#,
            #"{"shots": [{"path": "/a.png"}], "backdrop": "Plaid"}"#,
            #"{"shots": [{"path": "/a.png", "handover": "melt"}]}"#,
            #"{"shots": [{"path": "/a.png"}], "seconds": 400}"#,
            #"{"shots": [{"path": "/a.png"}], "end": {"subtitle": "no title"}}"#,
            #"{"shots": [{"path": "/a.png", "clicks": [{"x": 1}]}]}"#,
            #"{"shots": [{"path": "/a.png", "clicks": [{"x": 1, "y": 2, "seconds": 3}]}]}"#,
        ] {
            guard case .failure(let error) = AgentTools.request(tool: "make_reel", arguments: try AgentJSON.parse(Data(bad.utf8))) else {
                Issue.record("accepted \(bad)"); continue
            }
            #expect(error.message.hasPrefix("make_reel: "))
        }
    }

    @Test("the beats tile the reel end to end, the end card last, a beat's own length kept")
    func tiles() throws {
        let call = try Self.call(Self.four)
        let plan = call.plan()
        #expect(plan.totalMS == 30000)
        #expect(plan.beats.count == 4)
        #expect(plan.beats.first?.atMS == 0)
        for (a, b) in zip(plan.beats, plan.beats.dropFirst()) { #expect(a.atMS + a.lengthMS == b.atMS) }
        let last = try #require(plan.beats.last)
        #expect(last.atMS + last.lengthMS == plan.endAtMS)
        #expect((2000...4000).contains(plan.totalMS - plan.endAtMS))
        // Long enough to read its own words: a name and a five word line.
        #expect(plan.totalMS - plan.endAtMS >= 1300 + 280 * 6)
        let short = try Self.call(#"{"seconds": 30, "shots": [{"path": "/a.png"}], "end": {"text": "X"}}"#).plan()
        #expect(short.totalMS - short.endAtMS == 3000)
        #expect(plan.beats[2].lengthMS == 8000)
        // The rest share what is left evenly.
        let others = [plan.beats[0], plan.beats[1], plan.beats[3]].map(\.lengthMS)
        #expect((others.max() ?? 0) - (others.min() ?? 0) <= 1)

        // No end card: the beats run to the end.
        let open = try Self.call(#"{"seconds": 12, "shots": [{"path": "/a.png"}, {"path": "/b.png"}]}"#).plan()
        #expect(open.endAtMS == 12000 && open.beats.map(\.lengthMS) == [6000, 6000])

        // No length: about four seconds a beat and a held end card.
        let guessed = try Self.call(#"{"shots": [{"path": "/a.png"}, {"path": "/b.png"}, {"path": "/c.png"}], "end": {"text": "X"}}"#).plan()
        #expect((13000...17000).contains(guessed.totalMS))

        // A beat too short to read is refused rather than squeezed.
        guard case .failure = AgentTools.request(tool: "make_reel", arguments: try AgentJSON.parse(Data(
            #"{"seconds": 6, "shots": [{"path": "/a.png"}, {"path": "/b.png"}, {"path": "/c.png"}, {"path": "/d.png"}], "end": {"text": "X"}}"#.utf8)))
        else { Issue.record("four beats in six seconds with an end card was accepted"); return }
    }

    @Test("cuts move onto the music's nearest beat, never leaving a beat too short")
    func snaps() throws {
        let plan = try Self.call(Self.four).plan()
        // A 120 bpm grid: a beat every 0.5 s, offset so no planned cut is on one.
        let beats = stride(from: 0.13, through: 30, by: 0.5).map { $0 }
        let snapped = plan.snapped(toBeats: beats)
        #expect(snapped.beats.first?.atMS == 0)
        for (a, b) in zip(snapped.beats, snapped.beats.dropFirst()) {
            #expect(a.atMS + a.lengthMS == b.atMS)
            #expect(beats.contains { abs($0 * 1000 - Double(b.atMS)) < 1 })
        }
        let last = try #require(snapped.beats.last)
        #expect(last.atMS + last.lengthMS == snapped.endAtMS)
        #expect(beats.contains { abs($0 * 1000 - Double(snapped.endAtMS)) < 1 })
        #expect(snapped.beats.allSatisfy { $0.lengthMS >= AgentMakeReel.shortestBeatMS })
        // No beats: nothing moves.
        #expect(plan.snapped(toBeats: []) == plan)
    }

    @Test("each beat becomes the add_shot an agent would have sent, and its handover a transition on the cut")
    func shotCalls() throws {
        let call = try Self.call(Self.four)
        let plan = call.plan()
        let first = try #require(call.shotArguments(0, plan: plan, document: "d7").objectValue)
        #expect(first["document"]?.stringValue == "d7")
        #expect(first["path"]?.stringValue == "/s/1.png")
        #expect(first["seconds"]?.doubleValue == 0)
        #expect(first["lengthSeconds"]?.doubleValue == Double(plan.beats[0].lengthMS) / 1000)
        #expect(first["headline"]?.stringValue == "Every pane" && first["line"]?.stringValue == "In order")
        #expect(first["focus"]?["width"]?.doubleValue == 900)
        #expect(first["clicks"]?.arrayValue?.count == 1)
        let third = try #require(call.shotArguments(2, plan: plan, document: nil).objectValue)
        #expect(third["historyIndex"]?.intValue == 3 && third["side"]?.stringValue == "center" && third["document"] == nil)
        // The shot calls are read by add_shot's own door without a refusal.
        for index in call.shots.indices {
            #expect(throws: Never.self) { try AgentTools.request(tool: "add_shot", arguments: call.shotArguments(index, plan: plan, document: "d7")).get() }
        }
        // Fractions travel to every shot as add_shot's units.
        let fractional = try Self.call(#"{"units": "fraction", "shots": [{"path": "/a.png", "focus": {"x": 0.1, "y": 0.1, "width": 0.5, "height": 0.4}}]}"#)
        let args = fractional.shotArguments(0, plan: fractional.plan(), document: nil)
        #expect(args["units"]?.stringValue == "fraction")
        guard case .addShot(_, let shot) = try AgentTools.request(tool: "add_shot", arguments: args).get() else {
            Issue.record("not add_shot"); return
        }
        #expect(shot.fractions && shot.focus == CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.4))
        let handovers = call.handovers(plan: plan)
        #expect(handovers.map(\.kind) == [.whipPan, .zoomThrough])
        #expect(handovers.map(\.atMS) == [plan.beats[1].atMS, plan.beats[3].atMS])
    }
}
