import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A walk that films the probe's window across any stretch of its steps, and
/// drives the pointer through it at a hand's pace.
///
/// The user, 2026-12-16, of a reel of the modeler's day: "make sure it
/// includes not just screenshots but footage of usage". The walk camera
/// before this filmed one key or press for at most seven seconds, and every
/// walk drag landed in eight jumps a hundredth of a second apart, so there was
/// nothing a person could watch a feature being used in.
@Suite("Walks film real usage")
struct WalkFootageTests {
    private func decode(_ json: String) throws -> PlaytestScript {
        try PlaytestScript.decode(Data(json.utf8))
    }

    @Test("A drag along a curve passes every point it is given and never jumps")
    func alongACurve() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 40), CGPoint(x: 260, y: 200), CGPoint(x: 60, y: 260)]
        let path = HandGlide.along(points, seconds: 1)
        #expect(path.count >= 60 && path.last == points.last)
        for p in points.dropFirst() { #expect(path.contains { hypot($0.x - p.x, $0.y - p.y) < 8 }) }
        for (a, b) in zip(path, path.dropFirst()) { #expect(hypot(a.x - b.x, a.y - b.y) <= HandGlide.longestStep) }
    }

    @Test("filmStart names a take and its rate, size, part of the window and pointer; filmStop ends it")
    func parses() throws {
        let script = try decode("""
        { "steps": [
          { "do": "filmStart", "name": "blend", "fps": 30, "scale": 1, "region": [0, 52, 1200, 700],
            "chrome": false, "pointer": false },
          { "do": "filmStop", "name": "blend" },
          { "do": "filmStart", "name": "plain" },
          { "do": "filmStop" } ] }
        """)
        guard case .filmStart(let take) = script.steps[0], case .filmStop(let stop) = script.steps[1],
              case .filmStart(let plain) = script.steps[2], case .filmStop(let bare) = script.steps[3] else {
            Issue.record("filmStart and filmStop"); return
        }
        #expect(take == PlaytestFootage(name: "blend", fps: 30, scale: 1,
                                        region: CGRect(x: 0, y: 52, width: 1200, height: 700),
                                        chrome: false, pointer: false))
        #expect(stop == "blend")
        #expect(plain == PlaytestFootage(name: "plain"))
        #expect(plain.fps == 60 && plain.scale == nil && plain.region == nil && plain.chrome && plain.pointer)
        #expect(bare == nil)
        #expect(script.steps[0].name == "filmStart" && script.steps[1].name == "filmStop")
        #expect(PlaytestStep.names.contains("filmStart") && PlaytestStep.names.contains("filmStop"))
    }

    @Test("A take has a name, films at 30 or 60, at 1 to 3 pixels a point, over a real part of the window",
          arguments: [
              #"{ "do": "filmStart" }"#,
              #"{ "do": "filmStart", "name": "x", "fps": 24 }"#,
              #"{ "do": "filmStart", "name": "x", "scale": 4 }"#,
              #"{ "do": "filmStart", "name": "x", "region": [0, 0, 0, 100] }"#,
              #"{ "do": "filmStart", "name": "x", "region": [0, 0, 100] }"#,
          ])
    func refuses(_ step: String) {
        #expect(throws: PlaytestScriptError.self) { try decode(#"{ "steps": [ "# + step + " ] }") }
    }

    @Test("Filming a take needs no name looked up, so it survives a lock as a snapshot does")
    func survivesALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("filmStart"))
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("filmStop"))
    }

    @Test("seconds on a drag, move, click, pinch or modelling gesture is how long the hand takes, read per step")
    func handSeconds() throws {
        let script = try decode("""
        { "steps": [
          { "do": "drag", "from": [0, 0], "to": [100, 0], "seconds": 1.4 },
          { "do": "move", "at": [10, 10] },
          { "do": "move", "at": [10, 10], "seconds": 0.6 },
          { "do": "click", "at": [10, 10], "seconds": 0.5 },
          { "do": "modelerGesture", "gesture": "scroll", "at": [10, 10], "by": [120, 0], "seconds": 1.2 },
          { "do": "pinch", "to": 2, "seconds": 0.8 },
          { "do": "wait", "seconds": 2 } ] }
        """)
        #expect(script.handSeconds == [0: 1.4, 2: 0.6, 3: 0.5, 4: 1.2, 5: 0.8])
    }

    @Test("A hand's seconds are more than nothing and at most ten")
    func handSecondsBounded() {
        #expect(throws: PlaytestScriptError.self) {
            try decode(#"{ "steps": [ { "do": "drag", "from": [0, 0], "to": [1, 0], "seconds": 0 } ] }"#)
        }
        #expect(throws: PlaytestScriptError.self) {
            try decode(#"{ "steps": [ { "do": "move", "at": [0, 0], "seconds": 11 } ] }"#)
        }
    }

    @Test("A glide never moves more than 20 points (40 pixels on a Retina take) between two frames at 60 a second",
          arguments: [(10.0, 0.2), (300, 0.3), (900, 0.5), (1400, 1.0), (3000, 0.4), (600, 2.0)])
    func glideNeverJumps(distance: Double, seconds: Double) {
        let from = CGPoint(x: 50, y: 80)
        let to = CGPoint(x: 50 + distance * 0.8, y: 80 + distance * 0.6)
        let points = HandGlide.points(from: from, to: to, seconds: seconds)
        #expect(points.last == to)
        #expect(HandGlide.longestJump(from: from, through: points) <= HandGlide.longestStep)
        // At least the time asked for: a slow hand is never hurried.
        #expect(Double(points.count) >= (seconds * HandGlide.fps).rounded(.down))
    }

    @Test("A glide eases out of rest and into the landing, and bows a little off the straight line")
    func glideEases() {
        let from = CGPoint.zero, to = CGPoint(x: 600, y: 0)
        let points = HandGlide.points(from: from, to: to, seconds: 1)
        let steps = zip([from] + points, points).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let middle = steps[steps.count / 2]
        #expect(steps.first ?? 99 < middle / 4)
        #expect(steps.last ?? 99 < middle / 4)
        // A hand is not a ruler: the path bows, and comes back to land.
        #expect(points.contains { abs($0.y) > 2 })
        #expect(abs(points.last?.y ?? 1) < 0.001)
    }

    @Test("Travel time grows with distance, from a quick flick to about a second for the width of a screen")
    func travelSeconds() {
        #expect(HandGlide.travelSeconds(distance: 0) == 0)
        let near = HandGlide.travelSeconds(distance: 40)
        let far = HandGlide.travelSeconds(distance: 1500)
        #expect(near > 0.2 && near < 0.5)
        #expect(far > near && far <= 1.1)
    }

    @Test("Footage that never stalls and never shows a blank or half drawn frame passes")
    func cleanFootage() {
        let frames = (0..<120).map { i in
            FootageFrame(time: Double(i) / 60, spread: 40, topSpread: 35, bottomSpread: 30)
        }
        let report = FootageCheck.read(frames)
        #expect(report.passes)
        #expect(report.longestGapMS < 20)
        #expect(report.summary.contains("120 frames"))
    }

    @Test("A stretch over 100ms with no frame, a blank frame and a half drawn one each fail it, by frame")
    func badFootage() {
        var frames = (0..<60).map { i in
            FootageFrame(time: Double(i) / 60, spread: 40, topSpread: 35, bottomSpread: 30)
        }
        frames[10] = FootageFrame(time: frames[10].time, spread: 0.5, topSpread: 0.4, bottomSpread: 0.3)
        frames[20] = FootageFrame(time: frames[20].time, spread: 25, topSpread: 35, bottomSpread: 0.2)
        for i in 31..<60 { frames[i].time += 0.15 }
        let report = FootageCheck.read(frames)
        #expect(!report.passes)
        #expect(report.blank == [10])
        #expect(report.halfDrawn == [20])
        #expect(report.stalls.count == 1)
        #expect(report.stalls.first?.frame == 31)
        #expect(report.longestGapMS > 160)
    }

    @Test("A pointer that jumps more than 40 pixels between two frames fails the take, naming the frame")
    func pointerJump() {
        var frames = (0..<30).map { i in
            FootageFrame(time: Double(i) / 60, spread: 40, topSpread: 35, bottomSpread: 30, pointerJump: 12)
        }
        #expect(FootageCheck.read(frames).passes)
        #expect(FootageCheck.read(frames).longestPointerJump == 12)
        frames[17].pointerJump = 64
        let report = FootageCheck.read(frames)
        #expect(!report.passes)
        #expect(report.pointerJumps == [17])
        #expect(report.summary.contains("POINTER JUMPED"))
        #expect(HandGlide.longestStep * 2 <= FootageCheck.longestPointerJumpPixels)
    }

    @Test("A window that is meant to be flat on one half, both its neighbours too, is not half drawn")
    func flatHalfOnPurpose() {
        let frames = (0..<10).map { i in
            FootageFrame(time: Double(i) / 30, spread: 20, topSpread: 30, bottomSpread: 0.5)
        }
        #expect(FootageCheck.read(frames).halfDrawn.isEmpty)
    }
}
