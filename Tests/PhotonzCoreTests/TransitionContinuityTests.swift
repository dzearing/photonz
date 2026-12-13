import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// The rule of task `every-transition-is-one-continuous-tween-nothing`, as
/// numbers: a piece of a transition, sampled frame by frame, never pops,
/// never goes back and forth, never has its clip switched on or off and never
/// snaps out of a blur.
@Suite("Transition continuity: nothing pops, flickers, clips on and off or snaps out of blur")
struct TransitionContinuityTests {

    /// A piece at full strength filling the middle of the frame.
    static func steady(_ count: Int, coverage: Double = 0.2) -> [ContinuitySample] {
        Array(repeating: ContinuitySample(opacity: 1, coverage: coverage, centre: CGPoint(x: 0.5, y: 0.5),
                                          extent: CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.5),
                                          brightness: 0.4, sharpness: 0.1),
              count: count)
    }

    static func eased(_ i: Int, of n: Int) -> Double {
        let x = Double(i) / Double(n)
        return x * x * (3 - 2 * x)
    }

    @Test("A piece fading and sliding out over the transition on an eased curve passes")
    func smoothPasses() {
        let n = 24
        let samples = (0...n).map { i -> ContinuitySample in
            let p = Self.eased(i, of: n)
            return ContinuitySample(opacity: 1 - p, coverage: 0.2 * (1 - p),
                                    centre: CGPoint(x: 0.5 - 0.3 * p, y: 0.5),
                                    extent: CGRect(x: 0.3 - 0.3 * p, y: 0.3, width: 0.4, height: 0.5),
                                    brightness: 0.4 - 0.1 * p, sharpness: 0.1)
        }
        let piece = ContinuityPiece(name: "Out", frameMS: (0...n).map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).isEmpty)
    }

    @Test("A piece left whole until it vanishes in one frame is a pop (the BeepBox grid)")
    func vanishingIsAPop() {
        var samples = Self.steady(20)
        samples += [ContinuitySample.absent, .absent, .absent]
        let piece = ContinuityPiece(name: "Shot 1", frameMS: (0..<23).map { $0 * 33 }, samples: samples)
        let faults = TransitionContinuity.faults(in: piece)
        #expect(faults.contains { $0.kind == .pop && $0.frame == 20 })
    }

    @Test("Opacity that goes 0.6, 1, 0.8, 1 reverses and fails")
    func opacityBackAndForth() {
        let values = [0, 0.2, 0.4, 0.6, 1, 0.8, 1, 1, 1]
        let samples = values.map { v -> ContinuitySample in
            var s = Self.steady(1)[0]
            s.opacity = v
            s.coverage = 0.2 * v
            return s
        }
        let piece = ContinuityPiece(name: "In", frameMS: values.indices.map { $0 * 33 }, samples: samples)
        let faults = TransitionContinuity.faults(in: piece)
        #expect(faults.contains { $0.kind == .reversal && $0.property == .opacity })
    }

    @Test("Brightness darker, lighter, darker frame to frame is a flicker")
    func brightnessFlicker() {
        let values = [0.4, 0.4, 0.3, 0.42, 0.31, 0.41, 0.4, 0.4]
        let samples = values.map { v -> ContinuitySample in
            var s = Self.steady(1)[0]
            s.brightness = v
            return s
        }
        let piece = ContinuityPiece(name: "In", frameMS: values.indices.map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).contains { $0.property == .brightness })
    }

    @Test("A clip that switches on cuts the extent in one frame and fails")
    func clipSwitchesOn() {
        var samples = Self.steady(12)
        for i in 6..<12 {
            samples[i].extent = CGRect(x: 0.3, y: 0.3, width: 0.25, height: 0.5)
            samples[i].coverage = 0.125
        }
        let piece = ContinuityPiece(name: "Shot 3", frameMS: (0..<12).map { $0 * 33 }, samples: samples)
        let faults = TransitionContinuity.faults(in: piece)
        #expect(faults.contains { $0.frame == 6 && ($0.property == .extent || $0.property == .coverage) })
    }

    @Test("Blur that drops to nothing in one frame is a snap; easing out is not")
    func blurSnap() {
        var snapped = Self.steady(14)
        for i in 0..<14 { snapped[i].sharpness = i < 10 ? 0.02 + 0.002 * Double(i) : 0.1 }
        let bad = ContinuityPiece(name: "Shot 4", frameMS: (0..<14).map { $0 * 33 }, samples: snapped)
        #expect(TransitionContinuity.faults(in: bad).contains { $0.property == .sharpness && $0.frame == 10 })

        var eased = Self.steady(14)
        for i in 0..<14 { eased[i].sharpness = 0.02 + 0.08 * Self.eased(i, of: 13) }
        let good = ContinuityPiece(name: "Shot 4", frameMS: (0..<14).map { $0 * 33 }, samples: eased)
        #expect(TransitionContinuity.faults(in: good).isEmpty)
    }

    @Test("A move that starts from rest and runs on is not a pop, however quick its first step")
    func quickStartIsNotAPop() {
        // An ease out: the biggest step is the first, each after it shorter.
        let xs = (0..<16).map { i -> Double in i < 4 ? 0.5 : 0.5 - 0.3 * (1 - pow(0.75, Double(i - 3))) }
        let samples = xs.map { x -> ContinuitySample in
            var s = Self.steady(1)[0]
            s.centre.x = x
            s.extent.origin.x = x - 0.2
            return s
        }
        let piece = ContinuityPiece(name: "Move", frameMS: xs.indices.map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).isEmpty)
    }

    @Test("A piece too small to see coming or going is not a pop")
    func tinyPiecesAreQuiet() {
        var samples = Self.steady(6, coverage: 0.0005)
        for i in samples.indices { samples[i].extent = CGRect(x: 0.5, y: 0.5, width: 0.01, height: 0.01) }
        samples += [.absent]
        let piece = ContinuityPiece(name: "Speck", frameMS: (0..<7).map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).isEmpty)
    }

    @Test("Each fault says the piece, the frame's moment and the values either side, in words")
    func faultsReadAsWords() throws {
        var samples = Self.steady(8)
        samples += [.absent]
        let piece = ContinuityPiece(name: "Shot 1", frameMS: (0..<9).map { 4400 + $0 * 33 }, samples: samples)
        let fault = try #require(TransitionContinuity.faults(in: piece).first)
        #expect(fault.ms == 4664)
        #expect(fault.summary.contains("Shot 1"))
        #expect(fault.summary.contains("4.664"))
    }

    @Test("A word rising through its line's mask widens the box at once but is not a clip switching")
    func wordRevealIsNotAClip() {
        var samples = Self.steady(8, coverage: 0.006)
        for i in samples.indices {
            samples[i].extent = CGRect(x: 0.6, y: 0.4, width: i < 4 ? 0.1 : 0.2, height: 0.05)
            samples[i].coverage = 0.006 + 0.0006 * Double(i)
        }
        let piece = ContinuityPiece(name: "Headline", frameMS: (0..<8).map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).isEmpty)
    }

    @Test("Crispness is never compared where it could not be read")
    func unreadableSharpnessIsSkipped() {
        var samples = Self.steady(8)
        for i in 0..<4 { samples[i].sharpness = -1; samples[i].opacity = 0.2 + 0.05 * Double(i) }
        for i in 4..<8 { samples[i].opacity = 1 }
        let piece = ContinuityPiece(name: "In", frameMS: (0..<8).map { $0 * 33 }, samples: samples)
        #expect(!TransitionContinuity.faults(in: piece).contains { $0.property == .sharpness })
    }
}

extension TransitionContinuityTests {
    @Test("A swell of light that comes and goes inside the transition may rise and fall once")
    func swellMayTurnOnce() {
        let values = [0, 0, 0.2, 0.4, 0.45, 0.3, 0.1, 0, 0]
        let samples = values.map { v -> ContinuitySample in
            guard v > 0 else { return .absent }
            var s = Self.steady(1)[0]
            s.opacity = v
            s.coverage = 0.1 * v
            return s
        }
        let piece = ContinuityPiece(name: "Light", frameMS: values.indices.map { $0 * 33 }, samples: samples)
        #expect(!TransitionContinuity.faults(in: piece).contains { $0.kind == .reversal })
    }
}

extension TransitionContinuityTests {
    @Test("Light changing while a piece slides into the frame from its edge is not a flicker")
    func lightWhileEntering() {
        let cover = [0.0, 0.0, 0.014, 0.09, 0.2, 0.25, 0.25]
        let light = [0.0, 0.0, 0.13, 0.2, 0.22, 0.21, 0.21]
        let samples = cover.indices.map { i -> ContinuitySample in
            guard cover[i] > 0 else { return .absent }
            var s = Self.steady(1)[0]
            s.coverage = cover[i]
            s.brightness = light[i]
            s.opacity = min(1, cover[i] * 5)
            return s
        }
        let piece = ContinuityPiece(name: "In", frameMS: cover.indices.map { $0 * 33 }, samples: samples)
        #expect(!TransitionContinuity.faults(in: piece).contains { $0.property == .brightness })
    }

    @Test("A piece that darkens in one frame while it holds its place is a flicker")
    func lightJumpInPlace() {
        let light = [0.3, 0.3, 0.3, 0.3, 0.18, 0.18, 0.18]
        let samples = light.map { v -> ContinuitySample in
            var s = Self.steady(1)[0]
            s.brightness = v
            return s
        }
        let piece = ContinuityPiece(name: "Card", frameMS: light.indices.map { $0 * 33 }, samples: samples)
        #expect(TransitionContinuity.faults(in: piece).contains { $0.property == .brightness && $0.kind == .pop })
    }
}

extension TransitionContinuityTests {
    @Test("A curve's clock read back off its progress lands where the curve was asked")
    func curveTimeRoundTrips() {
        for curve in [EasingCurve.linear, .easeInOut, .custom(x1: 0.65, y1: 0, x2: 0.35, y2: 1)] {
            for t in stride(from: 0.0, through: 1.0, by: 0.1) {
                #expect(abs(curve.time(reaching: curve.value(at: t)) - t) < 0.001)
            }
        }
    }
}

extension TransitionContinuityTests {
    @Test("A rushing move its own smear spans is not a jump; the same move unsmeared is")
    func smearedMoveIsContinuous() {
        let xs = [0.5, 0.49, 0.47, 0.44, 0.36, 0.33, 0.31, 0.3]
        func piece(smear: Double) -> ContinuityPiece {
            let samples = xs.map { x -> ContinuitySample in
                var s = Self.steady(1)[0]
                s.centre.x = x
                s.smear = smear
                return s
            }
            return ContinuityPiece(name: "Card", frameMS: xs.indices.map { $0 * 33 }, samples: samples)
        }
        #expect(TransitionContinuity.faults(in: piece(smear: 0)).contains { $0.property == .position })
        #expect(TransitionContinuity.faults(in: piece(smear: 0.09)).isEmpty)
    }
}

extension TransitionContinuityTests {
    @Test("watch_video says a weird frame in plain words, naming the transition and the piece")
    func watchSaysWeirdFrames() {
        let weird = VideoWatchReport.WeirdFrame(transition: "push in depth at 4.75 s", piece: "Shot 1",
                                                atSeconds: 5.17,
                                                what: "Shot 1: coverage jumps 0.081 to 0.000 in one frame at 5.167 s")
        let said = VideoWatchReport.problems(
            motion: VideoWatchReport.Motion(hitches: [], blanks: [], busiestSeconds: nil), cuts: [], text: [],
            sound: nil, weirdFrames: [weird])
        #expect(said.count == 1)
        #expect(said.first?.contains("push in depth at 4.75 s") == true)
        #expect(said.first?.contains("Shot 1: coverage jumps") == true)
    }
}
