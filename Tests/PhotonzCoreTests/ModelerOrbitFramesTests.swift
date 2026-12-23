import Foundation
import Testing
import PhotonzCore

@Suite("What an orbit delivered, frame by frame")
struct ModelerOrbitFramesTests {
    let r120 = 1000.0 / 120

    @Test("A frame at every refresh is the display's full rate with nothing dropped")
    func everyRefresh() {
        let renders = (0..<600).map { Double($0) * r120 }
        let f = ModelerOrbitFrames(rendersAtMS: renders, eventsAtMS: renders, refreshMS: r120)
        #expect(abs(f.fps - 120) < 0.5)
        #expect(f.dropped == 0)
        #expect(abs(f.p99MS - r120) < 0.01)
        #expect(f.meets(fps: 118, p99MS: 8.4))
    }

    @Test("Every other refresh is 60 a second and drops a frame per frame shown")
    func capAtSixty() {
        let renders = (0..<300).map { Double($0) * r120 * 2 }
        let f = ModelerOrbitFrames(rendersAtMS: renders, eventsAtMS: (0..<600).map { Double($0) * r120 }, refreshMS: r120)
        #expect(abs(f.fps - 60) < 0.5)
        #expect(f.dropped == 299)
        #expect(abs(f.p50MS - r120 * 2) < 0.01)
        #expect(!f.meets(fps: 118, p99MS: 8.4))
    }

    @Test("One long hitch shows in the p99 and the worst, not the median")
    func oneHitch() {
        var renders = (0..<200).map { Double($0) * r120 }
        renders += (0..<200).map { Double($0 + 205) * r120 }
        let f = ModelerOrbitFrames(rendersAtMS: renders, eventsAtMS: renders, refreshMS: r120)
        #expect(abs(f.p50MS - r120) < 0.01)
        #expect(abs(f.worstMS - r120 * 6) < 0.01)
        #expect(f.dropped == 5)
    }

    @Test("Input to frame is from each event to the first frame drawn after it")
    func inputToFrame() {
        // A frame every refresh, each event 3 ms before the next frame.
        let renders = (1...100).map { Double($0) * r120 }
        let events = renders.map { $0 - 3 }
        let f = ModelerOrbitFrames(rendersAtMS: renders, eventsAtMS: events, refreshMS: r120)
        #expect(abs(f.inputP50MS - 3) < 0.01)
        #expect(abs(f.inputP99MS - 3) < 0.01)
        // To the glass: one more refresh for the frame to be shown.
        #expect(abs(f.inputToGlassP99MS - (3 + r120)) < 0.01)
    }

    @Test("Nothing drawn reads as nothing, never as a pass")
    func nothing() {
        let f = ModelerOrbitFrames(rendersAtMS: [], eventsAtMS: [1, 2, 3], refreshMS: r120)
        #expect(f.frames == 0)
        #expect(!f.meets(fps: 1, p99MS: 1000))
        #expect(f.summary.contains("0 frames"))
    }
}

@Suite("A walk asks a modelling gesture to measure its frames")
struct ModelerGestureMeasureTests {
    @Test("measureFrames is read, and off unless asked")
    func reads() throws {
        let script = try PlaytestScript.decode(Data("""
        { "steps": [
          { "do": "modelerGesture", "gesture": "scroll", "at": [10, 10], "by": [600, 0], "seconds": 5, "measureFrames": true },
          { "do": "modelerGesture", "gesture": "scroll", "at": [10, 10], "by": [60, 0] } ] }
        """.utf8))
        guard case .modelerGesture(let measured) = script.steps[0], case .modelerGesture(let plain) = script.steps[1] else {
            Issue.record("not modelling gestures")
            return
        }
        #expect(measured.measureFrames)
        #expect(!plain.measureFrames)
    }

    @Test("A left drag, a cage point's, and a hover are only ever measured ones",
          arguments: [PlaytestModelerGesture.Kind.leftDrag, .hover])
    func onlyMeasured(kind: PlaytestModelerGesture.Kind) throws {
        func script(_ more: String) -> Data {
            Data("{ \"steps\": [ { \"do\": \"modelerGesture\", \"gesture\": \"\(kind.rawValue)\", \"at\": [10, 10], \"by\": [60, 0]\(more) } ] }".utf8)
        }
        guard case .modelerGesture(let g) = try PlaytestScript.decode(script(", \"measureFrames\": true")).steps[0] else {
            Issue.record("not a modelling gesture")
            return
        }
        #expect(g.kind == kind)
        #expect(throws: (any Error).self) { try PlaytestScript.decode(script("")) }
    }
}
