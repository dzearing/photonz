import AVFoundation
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// Photonz hears a drum track it made itself, where every beat and bar is
/// known to the sample (the beats task, 2026-12-01). Real music is measured
/// in `MusicBeatsBenchTests` against Apple Loops.
@Suite("Music: hearing a file")
struct MusicListenerTests {

    static let rate = MusicListener.sampleRate

    /// A kick on 1 and 3, a snare on 2 and 4, hats on every eighth and a bass
    /// note that changes every bar, from `lead` seconds of silence on.
    static func drums(bpm: Double, seconds: Double, lead: Double = 0) -> [Float] {
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        var seed: UInt32 = 12345
        func noise() -> Float {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24) * 2 - 1
        }
        let beat = 60 / bpm
        var k = 0
        while lead + Double(k) * beat / 2 < seconds {
            let at = Int((lead + Double(k) * beat / 2) * rate)
            let onBeat = k % 2 == 0, beatIndex = k / 2
            if onBeat, beatIndex % 2 == 0 {
                for i in 0..<Int(0.15 * rate) where at + i < n {
                    let t = Double(i) / rate
                    out[at + i] += Float(sin(2 * .pi * 60 * t) * exp(-t * 25)) * 0.9
                }
            }
            if onBeat, beatIndex % 2 == 1 {
                for i in 0..<Int(0.12 * rate) where at + i < n {
                    out[at + i] += noise() * Float(exp(-Double(i) / rate * 30)) * 0.5
                }
            }
            for i in 0..<Int(0.03 * rate) where at + i < n {
                out[at + i] += noise() * Float(exp(-Double(i) / rate * 150)) * 0.15
            }
            if onBeat, beatIndex % 4 == 0 {
                let pitch = [110.0, 146.83, 130.81, 98.0][(beatIndex / 4) % 4]
                for i in 0..<Int(beat * 4 * rate) where at + i < n {
                    out[at + i] += Float(sin(2 * .pi * pitch * Double(i) / rate)) * 0.2
                }
            }
            k += 1
        }
        return out
    }

    static func score(_ analysis: MusicAnalysis, bpm: Double, seconds: Double, lead: Double = 0)
        -> (beats: Double, bars: Double) {
        let beat = 60 / bpm
        let truth = stride(from: lead, to: seconds - 0.05, by: beat).map { $0 * 1000 }
        let downbeats = stride(from: lead, to: seconds - 0.05, by: beat * 4).map { $0 * 1000 }
        let found = analysis.beatsMS.map(Double.init), bars = analysis.barsMS.map(Double.init)
        let hits = truth.filter { t in found.contains { abs($0 - t) <= 20 } }.count
        let barHits = downbeats.filter { t in bars.contains { abs($0 - t) <= 20 } }.count
        return (Double(hits) / Double(truth.count), Double(barHits) / Double(downbeats.count))
    }

    @Test("Every beat and every bar of a drum track is heard within 20 ms", arguments: [96.0, 128.0])
    func drumTrack(bpm: Double) {
        let analysis = MusicListener.analyse(samples: Self.drums(bpm: bpm, seconds: 40))
        #expect(abs((analysis.bpm ?? 0) - bpm) < 0.5, "heard \(analysis.bpm ?? 0)")
        let (beats, bars) = Self.score(analysis, bpm: bpm, seconds: 40)
        #expect(beats >= 0.95, "beats \(beats)")
        #expect(bars >= 0.9, "bars \(bars)")
    }

    @Test("A quiet lead in is not counted, and the beats start where the drums do")
    func leadIn() {
        let analysis = MusicListener.analyse(samples: Self.drums(bpm: 110, seconds: 30, lead: 3))
        #expect((analysis.beatsMS.first ?? 0) >= 2_980)
        let (beats, _) = Self.score(analysis, bpm: 110, seconds: 30, lead: 3)
        #expect(beats >= 0.95, "beats \(beats)")
    }

    @Test("A two bar loop is heard as the loop it is: its beats, and its bars from its first sample")
    func shortLoop() {
        let bpm = 128.0
        let loop = Array(Self.drums(bpm: bpm, seconds: 8 * 60 / bpm))
        let heard = MusicListener.analyseLoop(samples: loop)
        #expect(abs((heard.bpm ?? 0) - bpm) < 0.5)
        #expect(heard.beatsMS.count == 8)
        #expect(heard.barsMS.first.map { $0 < 20 } == true)
        #expect(heard.barsMS.count == 2)
    }

    @Test("A one off hit has no beat, however it is played round")
    func oneOffHit() {
        var hit = [Float](repeating: 0, count: Int(1.7 * Self.rate))
        for i in 0..<Int(0.4 * Self.rate) { hit[i] = Float(sin(Double(i) * 0.05) * exp(-Double(i) / Self.rate * 6)) }
        #expect(MusicListener.analyseLoop(samples: hit).bpm == nil)
    }

    @Test("A file is heard off the main thread and its answer matches the samples'")
    func file() async throws {
        let samples = Self.drums(bpm: 120, seconds: 30)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("beats-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: samples.count)
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let heard = try #require(await MusicListener.analyse(url: url))
        #expect(abs((heard.bpm ?? 0) - 120) < 0.5)
        #expect(abs(heard.durationMS - 30_000) <= 5)
        let (beats, bars) = Self.score(heard, bpm: 120, seconds: 30)
        #expect(beats >= 0.95)
        #expect(bars >= 0.9)
    }
}
