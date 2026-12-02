import Foundation
@testable import PhotonzCore
import Testing

/// Photonz hears a song's tempo, beats, bars, sections and energy (the beats
/// task, 2026-12-01). These are the pure parts, each driven by features made
/// by hand so the answer is known exactly: the file decoding and the FFT live
/// in PhotonzMedia and are measured there against real loops.
@Suite("Music: beats, bars and build")
struct MusicBeatsTests {

    static let fps = 86.0

    /// Features with a click every `period` frames (from `start`), louder on
    /// every `accentEvery`th click, a chord change on every bar.
    static func clicks(frames: Int, period: Double, start: Double = 0, beatsPerBar: Int = 4,
                       downbeatOffset: Int = 0, loudness: (Int) -> Float = { _ in 0.3 }) -> MusicFeatures {
        var onset = [Float](repeating: 0.02, count: frames)
        var low = [Float](repeating: 0, count: frames)
        var high = [Float](repeating: 0, count: frames)
        var timbre = [Float](repeating: 0, count: frames * MusicFeatures.timbreWidth)
        var beat = 0
        var at = start
        var beatFrames: [Int] = []
        while Int(at.rounded()) < frames {
            let frame = Int(at.rounded())
            beatFrames.append(frame)
            onset[frame] = 1
            if frame + 1 < frames { onset[frame + 1] = 0.4 }
            let inBar = (beat - downbeatOffset + beatsPerBar * 100) % beatsPerBar
            low[frame] = inBar == 0 || inBar == 2 ? 1 : 0.2
            high[frame] = inBar == 1 || inBar == 3 ? 1 : 0.1
            beat += 1
            at += period
        }
        // A chord per bar: the pitch class moves on every downbeat.
        var bar = 0
        var beatIndex = 0
        for frame in 0..<frames {
            while beatIndex + 1 < beatFrames.count, beatFrames[beatIndex + 1] <= frame { beatIndex += 1 }
            let inBar = (beatIndex - downbeatOffset + beatsPerBar * 100) % beatsPerBar
            if beatIndex >= downbeatOffset { bar = (beatIndex - downbeatOffset) / beatsPerBar + 1 } else { bar = 0 }
            _ = inBar
            let pitch = (bar * 5) % 12
            timbre[frame * MusicFeatures.timbreWidth + pitch] = 1
        }
        return MusicFeatures(framesPerSecond: fps, firstFrameSeconds: 0, onset: onset, lowOnset: low,
                             highOnset: high, loudness: (0..<frames).map(loudness), timbre: timbre)
    }

    // MARK: Onset strength

    @Test("A sound starting after silence is an onset; a held sound is not")
    func onsetStrength() {
        var reader = MusicOnsetReader(sampleRate: 22050, fftSize: 1024, hop: 256)
        let bins = 513
        let quiet = [Float](repeating: 0, count: bins)
        let loud = [Float](repeating: 0.2, count: bins)
        for _ in 0..<5 { reader.add(magnitudes: quiet, rms: 0) }
        reader.add(magnitudes: loud, rms: 0.2)
        for _ in 0..<5 { reader.add(magnitudes: loud, rms: 0.2) }
        let features = reader.finished
        #expect(features.onset.count == 11)
        #expect(features.onset[5] > 0.5)
        #expect(features.onset[4] == 0)
        #expect(features.onset[7] < features.onset[5] * 0.05)
    }

    @Test("A kick is a low onset and a hat is a high one")
    func onsetBands() {
        var reader = MusicOnsetReader(sampleRate: 22050, fftSize: 1024, hop: 256)
        let bins = 513
        var kick = [Float](repeating: 0, count: bins)
        for bin in 2...6 { kick[bin] = 0.5 }
        var hat = [Float](repeating: 0, count: bins)
        for bin in 200...400 { hat[bin] = 0.1 }
        let quiet = [Float](repeating: 0, count: bins)
        reader.add(magnitudes: quiet, rms: 0)
        reader.add(magnitudes: kick, rms: 0.3)
        reader.add(magnitudes: quiet, rms: 0)
        reader.add(magnitudes: hat, rms: 0.1)
        let features = reader.finished
        #expect(features.lowOnset[1] > 0.2)
        #expect(features.highOnset[1] < 0.01)
        #expect(features.highOnset[3] > 0.03)
        #expect(features.lowOnset[3] < 0.01)
    }

    // MARK: Tempo

    @Test("The tempo of a steady click is found to within half a percent", arguments: [72.0, 96.0, 128.0, 140.0, 165.0])
    func tempo(bpm: Double) {
        let period = Self.fps * 60 / bpm
        let features = Self.clicks(frames: Int(Self.fps * 30), period: period)
        let analysis = MusicAnalysis.make(features, durationMS: 30_000)
        let found = try? #require(analysis.bpm)
        #expect(abs((found ?? 0) - bpm) / bpm < 0.005, "found \(found ?? 0) for \(bpm)")
        #expect(analysis.tempos.count == 1)
    }

    @Test("A tempo change is heard, and both tempos are named")
    func tempoChange() {
        let first = Self.clicks(frames: Int(Self.fps * 20), period: Self.fps * 60 / 100)
        let lastBeat = first.onset.lastIndex(of: 1) ?? 0
        let second = Self.clicks(frames: Int(Self.fps * 20), period: Self.fps * 60 / 128)
        var joined = first
        let cut = Int((30 * Self.fps * 60 / 100).rounded())
        _ = lastBeat
        joined.onset = Array(first.onset[..<cut]) + second.onset
        joined.lowOnset = Array(first.lowOnset[..<cut]) + second.lowOnset
        joined.highOnset = Array(first.highOnset[..<cut]) + second.highOnset
        joined.loudness = Array(first.loudness[..<cut]) + second.loudness
        joined.timbre = Array(first.timbre[..<(cut * MusicFeatures.timbreWidth)]) + second.timbre
        let ms = Int(Double(joined.onset.count) / Self.fps * 1000)
        let analysis = MusicAnalysis.make(joined, durationMS: ms)
        #expect(analysis.tempos.count == 2)
        let bpms = analysis.tempos.map(\.bpm)
        #expect(bpms.contains { abs($0 - 100) < 1.5 }, "\(bpms)")
        #expect(bpms.contains { abs($0 - 128) < 1.5 }, "\(bpms)")
        let change = analysis.tempos.last.map { Double($0.startMS) / 1000 } ?? 0
        #expect(abs(change - Double(cut) / Self.fps) < 2.5, "change heard at \(change)")
    }

    // MARK: Beats

    @Test("Every beat lands on its click, to within one frame")
    func beats() {
        let period = Self.fps * 60 / 117
        let features = Self.clicks(frames: Int(Self.fps * 20), period: period, start: 13)
        let analysis = MusicAnalysis.make(features, durationMS: 20_000)
        let truth = stride(from: 13.0, to: Double(features.count), by: period).map { $0 / Self.fps * 1000 }
        var hits = 0
        for want in truth where analysis.beatsMS.contains(where: { abs(Double($0) - want) <= 1000 / Self.fps + 1 }) {
            hits += 1
        }
        #expect(Double(hits) >= Double(truth.count) * 0.95, "\(hits) of \(truth.count)")
        #expect(analysis.beatsMS.count <= truth.count + 1)
    }

    @Test("Nothing is called a beat before the music starts")
    func silentLeadIn() {
        let period = Self.fps * 60 / 120
        let features = Self.clicks(frames: Int(Self.fps * 20), period: period, start: Self.fps * 5,
                                   loudness: { $0 < Int(Self.fps * 5) - 2 ? 0 : 0.3 })
        let analysis = MusicAnalysis.make(features, durationMS: 20_000)
        #expect((analysis.beatsMS.first ?? 0) >= 4_950)
    }

    // MARK: Bars

    @Test("Bars start where the harmony changes and the kick lands", arguments: [0, 1, 2, 3])
    func downbeats(offset: Int) {
        let period = Self.fps * 60 / 110
        let features = Self.clicks(frames: Int(Self.fps * 24), period: period, downbeatOffset: offset)
        let analysis = MusicAnalysis.make(features, durationMS: 24_000)
        #expect(analysis.beatsPerBar == 4)
        let truth = stride(from: Double(offset) * period, to: Double(features.count), by: period * 4)
            .map { $0 / Self.fps * 1000 }
        let bars = analysis.barsMS
        var right = 0
        for want in truth where bars.contains(where: { abs(Double($0) - want) <= 25 }) { right += 1 }
        #expect(Double(right) >= Double(truth.count) * 0.9, "\(right) of \(truth.count), bars \(bars.prefix(4))")
    }

    @Test("Three beats to the bar is heard as three")
    func waltz() {
        let period = Self.fps * 60 / 150
        let features = Self.clicks(frames: Int(Self.fps * 24), period: period, beatsPerBar: 3)
        let analysis = MusicAnalysis.make(features, durationMS: 24_000)
        #expect(analysis.beatsPerBar == 3)
    }

    // MARK: Sections and energy

    /// 32 bars at 120: eight quiet, eight louder, eight loudest, eight quiet,
    /// each with its own chord colour.
    static func arranged() -> MusicFeatures {
        let period = Self.fps * 60 / 120
        let frames = Int((period * 4 * 32).rounded()) + 4
        let levels: [Float] = [0.05, 0.2, 0.6, 0.08]
        var features = Self.clicks(frames: frames, period: period) { frame in
            levels[min(3, Int(Double(frame) / (period * 32)))]
        }
        for frame in 0..<frames {
            let part = min(3, Int(Double(frame) / (period * 32)))
            let base = frame * MusicFeatures.timbreWidth
            for band in 0..<4 { features.timbre[base + 12 + band] = band == part ? 2 : 0 }
            features.onset[frame] *= levels[part] * 3
        }
        return features
    }

    @Test("Sections change where the arrangement does, to the bar")
    func sections() {
        let features = Self.arranged()
        let analysis = MusicAnalysis.make(features, durationMS: Int(Double(features.count) / Self.fps * 1000))
        let starts = analysis.sections.map(\.startBar)
        #expect(starts.first == 0)
        for want in [8, 16, 24] {
            #expect(starts.contains { abs($0 - want) <= 1 }, "sections start at \(starts)")
        }
        #expect(analysis.sections.count <= 5, "\(analysis.sections)")
    }

    @Test("Sections are named by how much is going on: quiet first is the intro, the loudest the drop")
    func sectionNames() {
        let features = Self.arranged()
        let analysis = MusicAnalysis.make(features, durationMS: Int(Double(features.count) / Self.fps * 1000))
        let kinds = analysis.sections.map(\.kind)
        #expect(kinds.first == "intro", "\(kinds)")
        #expect(kinds.last == "outro", "\(kinds)")
        let loudest = analysis.sections.first { $0.startBar >= 15 && $0.startBar <= 17 }
        #expect(loudest?.kind == "drop", "\(kinds)")
        let before = analysis.sections.first { $0.startBar >= 7 && $0.startBar <= 9 }
        #expect(before?.kind == "build", "\(kinds)")
    }

    @Test("The energy curve rises and falls with the loudness, nought to one")
    func energy() throws {
        let features = Self.arranged()
        let analysis = MusicAnalysis.make(features, durationMS: Int(Double(features.count) / Self.fps * 1000))
        let bars = analysis.barEnergy
        #expect(bars.count == analysis.barsMS.count)
        try #require(bars.count >= 29, "\(bars.count) bars, beats \(analysis.beatsMS.count) bpm \(analysis.bpm ?? 0)")
        #expect(bars.allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(bars[2] < bars[10])
        #expect(bars[10] < bars[20])
        #expect(bars[28] < bars[20])
        #expect((bars.max() ?? 0) > 0.95)
    }

    @Test("Held tones with no beat have no tempo and no bars, and say so")
    func noBeat() {
        let frames = Int(Self.fps * 20)
        let features = MusicFeatures(framesPerSecond: Self.fps, firstFrameSeconds: 0,
                                     onset: [Float](repeating: 0.01, count: frames),
                                     lowOnset: [Float](repeating: 0, count: frames),
                                     highOnset: [Float](repeating: 0, count: frames),
                                     loudness: [Float](repeating: 0.2, count: frames),
                                     timbre: [Float](repeating: 0.1, count: frames * MusicFeatures.timbreWidth))
        let analysis = MusicAnalysis.make(features, durationMS: 20_000)
        #expect(analysis.bpm == nil)
        #expect(analysis.beatsMS.isEmpty)
        #expect(!analysis.energy.isEmpty)
    }

    @Test("An analysis is kept as a small file and reads back the same")
    func roundTrip() throws {
        let features = Self.arranged()
        let analysis = MusicAnalysis.make(features, durationMS: Int(Double(features.count) / Self.fps * 1000))
        let data = try JSONEncoder().encode(analysis)
        #expect(data.count < 16_000)
        #expect(try JSONDecoder().decode(MusicAnalysis.self, from: data) == analysis)
    }
}
