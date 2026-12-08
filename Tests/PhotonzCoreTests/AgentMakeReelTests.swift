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

        // The card's own look in the same call, rather than restyled after.
        let styled = try Self.call(#"{"shots": [{"path": "/a.png"}], "end": {"text": "X", "theme": "Night", "background": "lightRays"}}"#)
        #expect(styled.end?.theme == "Night" && styled.end?.background == "lightRays")

        let bare = try Self.call(#"{"shots": [{"path": "/a.png"}], "backdrop": "none", "music": "none"}"#)
        #expect(bare.backdrop == nil && bare.music == nil && bare.end == nil && bare.lengthMS == nil)

        for bad in [
            #"{"shots": []}"#,
            #"{"shots": [{"headline": "no picture"}]}"#,
            #"{"shots": [{"path": "/a.png"}], "backdrop": "Plaid"}"#,
            #"{"shots": [{"path": "/a.png", "handover": "melt"}]}"#,
            #"{"shots": [{"path": "/a.png"}], "seconds": 400}"#,
            #"{"shots": [{"path": "/a.png"}], "end": {"subtitle": "no title"}}"#,
            #"{"shots": [{"path": "/a.png"}], "end": {"text": "X", "theme": "Plaid"}}"#,
            #"{"shots": [{"path": "/a.png"}], "end": {"text": "X", "background": "fog"}}"#,
            #"{"shots": [{"path": "/a.png", "clicks": [{"x": 1}]}]}"#,
            #"{"shots": [{"path": "/a.png", "clicks": [{"x": 1, "y": 2, "seconds": 3}]}]}"#,
        ] {
            guard case .failure(let error) = AgentTools.request(tool: "make_reel", arguments: try AgentJSON.parse(Data(bad.utf8))) else {
                Issue.record("accepted \(bad)"); continue
            }
            #expect(error.message.hasPrefix("make_reel: "))
        }
    }

    @Test("a card the sound does not lift gets the music sunk before it and back on it, in a call set_sound takes")
    func liftDip() throws {
        #expect(AgentMakeReel.saysNoLift(["2 lines of type off the beat: 26.47 s (+0.06 s).",
                                          "The sound does not lift at the reveal at 26.41 s: the second after it is -0.4 LU against the two before."]))
        #expect(!AgentMakeReel.saysNoLift(["The mix is -11.5 LUFS; online video sits at -14 (too loud)."]))
        let dip = try #require(AgentMakeReel.liftDip(cardMS: 26410, document: "d1", clip: "C"))
        let level = try #require(dip["level"]?.arrayValue)
        let at = level.compactMap { $0["seconds"]?.doubleValue }, dB = level.compactMap { $0["dB"]?.doubleValue }
        #expect(at == at.sorted() && at.last == 26.41)
        #expect(dB.last == 0 && (dB.min() ?? 0) <= -3, "back to full on the card, a few dB under before it")
        guard case .success = AgentTools.request(tool: "set_sound", arguments: dip) else {
            Issue.record("set_sound refused \(dip)"); return
        }
        #expect(AgentMakeReel.liftDip(cardMS: 1000, document: "d1", clip: "C") == nil)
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

        // Every beat timed, together short of the reel: they stretch in
        // proportion so the card keeps its share (round 15's agents timed
        // 24.5 s of a 30 s reel and left a 5.5 s card judges called long).
        let timed = try Self.call("""
            {"seconds": 30, "end": {"text": "GitHub", "subtitle": "Where software is built together"},
             "shots": [{"path": "/a.png", "lengthSeconds": 6.5}, {"path": "/b.png", "lengthSeconds": 5.5},
                       {"path": "/c.png", "lengthSeconds": 6}, {"path": "/d.png", "lengthSeconds": 6.5}]}
            """).plan()
        #expect((2000...4000).contains(timed.totalMS - timed.endAtMS), "card \(timed.totalMS - timed.endAtMS) ms")
        #expect(timed.beats.map(\.lengthMS).reduce(0, +) == timed.endAtMS)
        #expect(timed.beats[0].lengthMS > timed.beats[1].lengthMS && timed.beats[1].lengthMS < timed.beats[2].lengthMS)
        #expect(abs(Double(timed.beats[0].lengthMS) / Double(timed.beats[1].lengthMS) - 6.5 / 5.5) < 0.01)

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

    @Test("the end card lands on the music's own peak, wherever the beats put it")
    func endOnThePeak() throws {
        let plan = try Self.call(Self.four).plan()
        let beats = stride(from: 0.13, through: 30, by: 0.5).map { $0 }
        let snapped = plan.snapped(toBeats: beats)
        // The music's hit came out 120 ms before the snapped end card start
        // (watch_video: "No hit lands on the reveal ... -0.12 s off").
        let peak = snapped.endAtMS - 120
        let landed = snapped.endingOn(peakMS: peak)
        #expect(landed.endAtMS == peak)
        let last = try #require(landed.beats.last)
        #expect(last.atMS + last.lengthMS == peak)
        #expect(landed.beats.dropLast() == snapped.beats.dropLast())
        // A peak too far away, or one that would crush the last beat or the
        // card, leaves the plan alone.
        #expect(snapped.endingOn(peakMS: snapped.endAtMS - 3000) == snapped)
        #expect(snapped.endingOn(peakMS: snapped.totalMS - 200) == snapped)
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

    // MARK: - The dive

    @Test("Once its words are read, a beat's camera dives in on its detail until the cut, and is back for the next beat")
    func dives() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let beat = AgentMakeReel.Plan.Beat(atMS: 4000, lengthMS: 4400)
        let target = CGPoint(x: 1400, y: 420)
        let dive = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .right, canvas: canvas))
        // The words have had two seconds or more on screen first.
        #expect(dive.fromMS >= beat.atMS + 2000 && dive.toMS == beat.atMS + beat.lengthMS)
        #expect(dive.toMS - dive.fromMS >= 1000)
        // In toward the detail: nearer, and slid its way, short of centring it.
        #expect(dive.depth > 200)
        #expect(dive.x > 0 && dive.x < target.x - canvas.width / 2)
        #expect(dive.y < 0 && dive.y > target.y - canvas.height / 2)
        // A close beat is already big: it dives less far.
        let close = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .close, canvas: canvas))
        #expect(close.depth < dive.depth)
        // A detail at the frame's edge is aimed at from inside it.
        let edge = try #require(AgentMakeReel.dive(beat: beat, target: CGPoint(x: 1915, y: 1075), side: .right, canvas: canvas))
        #expect(edge.x > 0 && edge.y > 0 && edge.x < 0.36 * canvas.width && edge.y < 0.31 * canvas.height)
        // However far it slides, the frame never sees past the canvas's own
        // edge (the backdrop), on any beat or detail: a dive aimed at a far
        // corner once showed a hard black strip down the frame's side.
        for side in [ShotSide.right, .close] {
            for spot in [target, CGPoint(x: 1915, y: 1075), CGPoint(x: 0, y: 0), CGPoint(x: 1800, y: 100)] {
                let far = try #require(AgentMakeReel.dive(beat: beat, target: spot, side: side, canvas: canvas))
                var camera = SceneCamera.default
                camera.depth = far.depth
                camera.x = far.x
                camera.y = far.y
                let seen = Projection3D(camera: camera, canvas: canvas)
                let corners = [CGPoint.zero, CGPoint(x: canvas.width, y: 0), CGPoint(x: 0, y: canvas.height),
                               CGPoint(x: canvas.width, y: canvas.height)]
                    .compactMap { seen.project(Point3D(x: Double($0.x), y: Double($0.y), z: 0)) }
                let covered = corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                #expect(covered.contains(CGRect(origin: .zero, size: canvas)), "\(side) at \(spot): \(covered)")
            }
        }
        // Too short a beat to read and then dive just holds.
        #expect(AgentMakeReel.dive(beat: .init(atMS: 0, lengthMS: 3000), target: target, side: .right, canvas: canvas) == nil)

        // As set_camera calls, on a 12 s video: still until the dive, all the
        // way in just before the cut, and back at the cut.
        var document = PhotonzDocument(canvasSize: canvas, layers: [])
        document.durationMS = 12000
        for args in AgentMakeReel.cameraCalls(for: dive, document: "d1") {
            guard case .setCamera(let named, let call) = try AgentTools.request(tool: "set_camera", arguments: args).get() else {
                Issue.record("not set_camera"); continue
            }
            #expect(named == "d1")
            _ = try document.agentSetCamera(call).get()
        }
        func depth(_ ms: Int) -> Double { document.cameraValue(.cameraDepth, atDocumentTimeMS: ms) ?? 0 }
        #expect(depth(beat.atMS + 500) == 0 && depth(dive.fromMS) == 0)
        let midway = depth((dive.fromMS + dive.toMS) / 2)
        #expect(midway > 0 && midway < dive.depth)
        #expect(abs(depth(dive.toMS - 41) - dive.depth) < dive.depth * 0.05)
        #expect(depth(dive.toMS) == 0 && depth(dive.toMS + 1500) == 0)
        #expect(abs((document.cameraValue(.cameraX, atDocumentTimeMS: dive.toMS - 41) ?? 0) - dive.x) < 12)

        // The words fade out as the dive starts, through set_keys.
        let fade = AgentMakeReel.wordsFade(for: dive, layer: UUID().uuidString, document: "d1")
        guard case .setKeys(_, let keys) = try AgentTools.request(tool: "set_keys", arguments: fade).get() else {
            Issue.record("not set_keys"); return
        }
        #expect(keys.property == .opacity && keys.keys.count == 2)
        #expect(keys.keys.allSatisfy { $0.atMS >= dive.fromMS - 400 && $0.atMS <= dive.fromMS + 400 })
    }

    @Test("A dive goes as deep as its screenshot stays sharp: deeper on a sharp one, short of soft on a small one")
    func divesAsFarAsSharp() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let beat = AgentMakeReel.Plan.Beat(atMS: 4000, lengthMS: 4400)
        let target = CGPoint(x: 1300, y: 460)
        let usual = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .right, canvas: canvas))
        let eye = Projection3D(camera: nil, canvas: canvas).eyeDistance
        // How much bigger the screen is seen at the dive's deepest.
        func zoom(_ dive: ReelDive) -> Double {
            (eye - AgentMakeReel.screenDepth) / (eye - AgentMakeReel.screenDepth - dive.depth)
        }
        // A retina panel with room to grow: the detail is brought in close
        // enough to read (the judges of a page of small text, 2026-12-07:
        // "push in close on one readable detail"), never past soft.
        let sharp = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .right, canvas: canvas, sharpZoom: 2.4))
        #expect(sharp.depth > usual.depth)
        #expect(zoom(sharp) >= 1.6 && zoom(sharp) <= AgentMakeReel.deepestDive + 0.01)
        let roomy = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .right, canvas: canvas, sharpZoom: 1.5))
        #expect(zoom(roomy) <= 1.5 * ShotLayout.softestStretch + 0.01 && roomy.depth < sharp.depth)
        // A screen already at its sharp size still moves, a little.
        let soft = try #require(AgentMakeReel.dive(beat: beat, target: target, side: .right, canvas: canvas, sharpZoom: 0.8))
        #expect(soft.depth > 0 && soft.depth < usual.depth)
        // Deeper, it centres the detail more nearly, and still never sees
        // past the canvas's edge.
        #expect(sharp.x > usual.x)
        for spot in [target, CGPoint(x: 1915, y: 1075), CGPoint(x: 0, y: 0)] {
            let far = try #require(AgentMakeReel.dive(beat: beat, target: spot, side: .right, canvas: canvas, sharpZoom: 2.4))
            #expect(AgentMakeReel.covers(canvas: canvas, depth: far.depth, x: far.x, y: far.y))
        }
    }

    @Test("A dive waits until the beat's words have been on screen long enough to read")
    func diveWaitsForTheWords() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let beat = AgentMakeReel.Plan.Beat(atMS: 10000, lengthMS: 5000)
        // Nine words need 0.35 + 9 x 0.25 = 2.6 s by watch_video's own rule;
        // the dive's fade at 2 s cut such lines short (2026-12-08).
        let read = AgentMakeReel.readMS(headline: "Every pane, in order", line: "The banner keeps up as the work moves on")
        #expect(read >= Int(VideoWatch.secondsToRead(words: 9) * 1000))
        let dive = try #require(AgentMakeReel.dive(beat: beat, target: CGPoint(x: 1200, y: 500), side: .right,
                                                   canvas: canvas, readMS: read))
        #expect(dive.fromMS - 250 >= beat.atMS + read)
        // Words too long to read and then dive: it holds instead.
        #expect(AgentMakeReel.dive(beat: .init(atMS: 0, lengthMS: 3400), target: CGPoint(x: 1200, y: 500), side: .right,
                                   canvas: canvas, readMS: read) == nil)
    }

    @Test("make_reel dives by default, holds with dive false, and never dives into a handover")
    func diveSwitch() throws {
        #expect(try Self.call(#"{"shots": [{"path": "/a.png"}]}"#).dive)
        #expect(try !Self.call(#"{"dive": false, "shots": [{"path": "/a.png"}]}"#).dive)
        // The camera springing back inside a whip read as a blink: the beat
        // before a designed handover holds instead.
        let call = try Self.call(#"{"shots": [{"path": "/a.png"}, {"path": "/b.png", "handover": "whipPan"}, {"path": "/c.png"}]}"#)
        #expect(call.divesInto(0) == false && call.divesInto(1) && call.divesInto(2))
        var off = call
        off.dive = false
        #expect(!off.divesInto(2))
    }
}
