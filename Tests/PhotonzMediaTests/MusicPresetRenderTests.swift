import AVFoundation
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// A preset's fit becomes one sound file that plays exactly the fit's pieces,
/// each where the fit says, with no click at a join and the edit's length to
/// the sample.
@Suite("Music presets: one file from a fit")
struct MusicPresetRenderTests {

    static let rate = 8_000.0

    /// A "source" whose every sample says its own time: a ramp of t / 100.
    static func ramp(seconds: Double) -> [[Float]] {
        let n = Int(seconds * rate)
        let one = (0..<n).map { Float(Double($0) / rate / 100) }
        return [one, one]
    }

    static func epic() -> MusicPreset {
        let bar = 4 * 60.0 / 110.0
        let bars = (0..<27).map { 0.727 + Double($0) * bar }
        return MusicPreset(id: "epic", genre: "epic", name: "Epic", file: "epic.m4a", seconds: 60, soundEnds: 59.95,
                           bpm: 110, beatsPerBar: 4, bars: bars,
                           sections: [.init(kind: "open", startBar: 0, endBar: 2), .init(kind: "build", startBar: 2, endBar: 6),
                                      .init(kind: "hit", startBar: 6, endBar: 10),
                                      .init(kind: "breakdown", startBar: 10, endBar: 14),
                                      .init(kind: "rebuild", startBar: 14, endBar: 18),
                                      .init(kind: "lift", startBar: 18, endBar: 26), .init(kind: "end", startBar: 26, endBar: 27)],
                           cueBar: 18, endBar: 26, joinFade: 0.012)
    }

    @Test(arguments: [15.0, 30.0, 45.0])
    func everyPieceIsHeardWhereTheFitPutsIt(seconds: Double) throws {
        let fit = try #require(Self.epic().fit(seconds: seconds, cueAt: nil))
        let out = MusicPresetRender.render(fit, samples: Self.ramp(seconds: 60), sampleRate: Self.rate)
        #expect(out.count == 2)
        #expect(out[0].count == Int(seconds * Self.rate))
        for piece in fit.pieces {
            // Inside each piece, away from its fades, the source plays as it is.
            let mid = piece.at + min(piece.length / 2, 0.5)
            let o = Int((mid * Self.rate).rounded())
            guard o < out[0].count - Int(fit.fadeOut * Self.rate) - 1 else { continue }
            let heard = Double(out[0][o]) * 100
            #expect(abs(heard - (piece.from + mid - piece.at)) < 0.01, "at \(mid)")
            // The downbeat after a join is the incoming piece at full level.
            let start = Int((piece.at * Self.rate).rounded())
            #expect(abs(Double(out[1][start]) * 100 - piece.from) < 0.01)
        }
    }

    @Test func aJoinCrossesOverInsteadOfClicking() throws {
        let fit = try #require(Self.epic().fit(seconds: 30, cueAt: 20))
        let join = try #require(fit.joins.first)
        let out = MusicPresetRender.render(fit, samples: Self.ramp(seconds: 60), sampleRate: Self.rate)[0]
        let at = Int((join * Self.rate).rounded())
        let span = Int(fit.joinFade * Self.rate)
        // Across the crossfade every step is small next to the jump between pieces.
        let before = Double(out[at - span - 1]), after = Double(out[at])
        let jump = abs(after - before)
        #expect(jump > 0.01)
        for k in (at - span)...at {
            #expect(abs(Double(out[k]) - Double(out[k - 1])) < jump / 2, "step at \(k)")
        }
    }

    @Test func aJoinOntoTheSourcesFirstSampleStillCrosses() throws {
        // Two pieces, the second from the source's very start: nothing before
        // it to cross from, so the two meet with a short dip, never a step.
        let fit = MusicPresetFit(seconds: 4, pieces: [.init(from: 10, to: 12, at: 0), .init(from: 0, to: 2, at: 2)],
                                 joins: [2], joinFade: 0.012, cueAt: nil, endAt: 2, fadeOut: 0, firstDownbeat: 0,
                                 barSeconds: 2, beatsPerBar: 4, sections: [])
        let n = Int(20 * Self.rate)
        // The source's first three seconds sit at -0.5, the rest at +0.5: a hard
        // cut from second 12 to second 0 steps by 1.
        let two = (0..<n).map { $0 < Int(3 * Self.rate) ? Float(-0.5) : Float(0.5) }
        let out = MusicPresetRender.render(fit, samples: [two, two], sampleRate: Self.rate)[0]
        var worst: Float = 0
        for k in 1..<out.count { worst = max(worst, abs(out[k] - out[k - 1])) }
        // Crossed over 12 ms (96 samples here) no sample steps by more than a
        // few hundredths.
        #expect(worst < 0.05, "a step of \(worst)")
    }

    /// A fit that fades down (its final hit would not land) falls evenly to
    /// the ear over its fade: linear in dB, half way 30 dB down, silent at
    /// the end, and no 10 ms step of more than 1 dB on the way.
    @Test func aFadeDownFallsEvenlyInDecibels() throws {
        let fit = MusicPresetFit(seconds: 10, pieces: [.init(from: 0, to: 10, at: 0)], joins: [], joinFade: 0.012,
                                 cueAt: nil, endAt: 10, fadeOut: 4, firstDownbeat: 0, barSeconds: 2, beatsPerBar: 4,
                                 sections: [], fadesDown: true)
        let n = Int(12 * Self.rate)
        let one = [Float](repeating: 0.5, count: n)
        let out = MusicPresetRender.render(fit, samples: [one, one], sampleRate: Self.rate)[0]
        func db(_ t: Double) -> Double {
            20 * log10(max(Double(out[min(out.count - 1, Int((t * Self.rate).rounded()))]) / 0.5, 1e-9))
        }
        #expect(abs(db(5.9)) < 0.01)
        #expect(abs(db(8.0) + 30) < 0.5)
        #expect(abs(db(9.0) + 45) < 0.5)
        #expect(out.last == 0)
        var last = db(6.0)
        for k in stride(from: 6.01, to: 9.99, by: 0.01) {
            let now = db(k)
            #expect(last - now <= 1.0, "a step of \(last - now) dB at \(k)")
            last = now
        }
    }

    @Test func writesAFileOfTheEditsLength() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("preset-render-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100.0,
                                       AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false]
        do {
            let file = try AVAudioFile(forWriting: source, settings: settings)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 60))
            buffer.frameLength = 44_100 * 60
            for c in 0..<2 {
                let p = try #require(buffer.floatChannelData?[c])
                for i in 0..<Int(buffer.frameLength) { p[i] = Float(sin(Double(i) * 0.05)) * 0.5 }
            }
            try file.write(from: buffer)
        }
        let fit = try #require(Self.epic().fit(seconds: 30, cueAt: nil))
        let out = dir.appendingPathComponent("fit.wav")
        try MusicPresetRender.write(fit, from: source, to: out)
        let back = try AVAudioFile(forReading: out)
        #expect(abs(Double(back.length) / back.processingFormat.sampleRate - 30) < 0.001)
        #expect(back.processingFormat.channelCount == 2)
    }
}
