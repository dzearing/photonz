import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// Bars thrown away out of a piece of music, read back from the real mix
/// (`MusicJoinSeam`): the join is as quiet in its top as the music either side
/// of it, where the same join butted together clicks.
///
/// The measure is the music study's (`Scripts/music-model/stems.py`,
/// `seam_db`): the loudest few milliseconds of the first difference (a gentle
/// high pass) around the join, against the same reading of the take at the two
/// moments it joins. A join the ear cannot find reads 0 dB or under.
@Suite("A bar cut out of the music exports with no click", .serialized)
struct MusicJoinSeamExportTests {

    static let folder = TestTone.scratch()
    static let seconds = 6.0
    static let rate = 48_000.0

    /// Two notes held, at a level a cue sits at: the wave is nowhere near
    /// nought at either side of the join, so a hard cut steps.
    static func music(_ t: Double) -> Double {
        0.4 * sin(2 * .pi * 220 * t) + 0.2 * sin(2 * .pi * 331 * t + 0.7)
    }

    static func write(_ name: String, _ sample: (Double) -> Double) throws -> URL {
        let url = folder.appendingPathComponent("\(name).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let count = AVAudioFrameCount(seconds * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<Int(count) { samples[index] = Float(sample(Double(index) / rate)) }
        try file.write(from: buffer)
        return url
    }

    /// The loudest 1.5 ms of the squared first difference from 12 ms before
    /// `at` to 6 ms after it.
    static func top(_ m: [Double], at: Int) -> Double {
        let win = Int(0.006 * rate), seam = Int(0.012 * rate), step = Int(0.0015 * rate)
        let a = max(1, at - seam - win), b = min(m.count, at + win)
        var best = 0.0
        var i = a
        while i + step <= b {
            var sum = 0.0
            for j in i..<(i + step) { let d = m[j] - m[j - 1]; sum += d * d }
            best = max(best, sum / Double(step))
            i += step
        }
        return best + 1e-20
    }

    /// The join at `joinMS` of the mix against the take at the two moments
    /// it joins, in dB.
    static func seamDB(_ mixed: VideoWatch.Sound, joinMS: Int, fromMS: Int, toMS: Int) -> Double {
        let left = stride(from: 0, to: mixed.samples.count, by: 2).map { Double(mixed.samples[$0]) }
        let take = (0..<Int(seconds * rate)).map { music(Double($0) / rate) }
        let at = Int(Double(joinMS) / 1000 * rate)
        let ref = max(top(take, at: Int(Double(fromMS) / 1000 * rate)), top(take, at: Int(Double(toMS) / 1000 * rate)))
        return 10 * log10(top(left, at: at) / ref)
    }

    @Test("Bars thrown away join with no click, where the same join butted together clicks")
    func barsThrownAwayDoNotClick() async throws {
        let url = try Self.write("music-join", Self.music)
        let take = SoundRef(durationMS: Int(Self.seconds * 1000))
        let urls = [take.id: url]
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let id = doc.addSound(take, name: "Music", atMS: 0, stoppingWithThePicture: false)
        // Out at 1.000 s, back in at 2.507 s: mid-swing on both sides.
        let cutA = doc.splitClip(id, atMS: 1000)
        let cutB = doc.splitClip(id, atMS: 2507)
        let removed = doc.removeClipPiece(id, at: 1)
        #expect(cutA && cutB && removed)

        // Butted together, as every join played until now.
        let flat = [AudioGainRamp(fromMS: 0, toMS: 1000, fromGain: 1, toGain: 1)]
        let butted = [
            AudioMixSegment(layerID: id, sound: take, startMS: 0, lengthMS: 1000, sourceInMS: 0,
                            sourceLengthMS: 1000, speedPercent: 100, ramps: flat),
            AudioMixSegment(layerID: id, sound: take, startMS: 1000, lengthMS: 3493, sourceInMS: 2507,
                            sourceLengthMS: 3493, speedPercent: 100,
                            ramps: [AudioGainRamp(fromMS: 1000, toMS: 4493, fromGain: 1, toGain: 1)]),
        ]
        let hard = try await AudioMixdown.samples(of: butted, urls: urls, lengthMS: 4493, rate: Self.rate)
        let hardDB = Self.seamDB(hard, joinMS: 1000, fromMS: 1000, toMS: 2507)
        #expect(hardDB > 6, "a hard join read \(hardDB) dB")

        let crossed = try await AudioMixdown.samples(of: doc.audioMix(), urls: urls, lengthMS: 4493, rate: Self.rate)
        let crossedDB = Self.seamDB(crossed, joinMS: 1000, fromMS: 1000, toMS: 2507)
        #expect(crossedDB <= 0.5, "the join read \(crossedDB) dB against the take")
        print("music join seam: butted \(hardDB) dB, crossed \(crossedDB) dB")
        // And the music after the join plays at the level it was made at.
        func rms(_ sound: VideoWatch.Sound, _ from: Double, _ to: Double) -> Double {
            let a = Int(from * Self.rate) * 2, b = Int(to * Self.rate) * 2
            let part = sound.samples[a..<b].map { Double($0) * Double($0) }
            return 10 * log10(part.reduce(0, +) / Double(part.count) + 1e-20)
        }
        for (from, to) in [(0.5, 0.9), (1.05, 1.3), (1.3, 1.8), (2.0, 3.0), (3.5, 4.3)] {
            print("level \(from)-\(to): butted \(rms(hard, from, to)) crossed \(rms(crossed, from, to))")
        }
        #expect(abs(rms(crossed, 1.05, 1.5) - rms(crossed, 0.5, 0.9)) < 1, "the music after the join changed level")
    }

    /// The RMS of the left channel from `from` to `to` seconds, in dB.
    static func level(_ sound: VideoWatch.Sound, _ from: Double, _ to: Double) -> Double {
        let a = Int(from * rate) * 2, b = Int(to * rate) * 2
        var sum = 0.0
        for index in stride(from: a, to: b, by: 2) { sum += Double(sound.samples[index] * sound.samples[index]) }
        return 10 * log10(sum / Double((b - a) / 2) + 1e-20)
    }

    @Test("A bar played again from the very start of the file plays at its level after the join")
    func aBarPlayedAgainFromTheStartKeepsItsLevel() async throws {
        let url = try Self.write("music-again", Self.music)
        let take = SoundRef(durationMS: Int(Self.seconds * 1000))
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let id = doc.addSound(take, name: "Music", atMS: 0, stoppingWithThePicture: false)
        let cut = doc.splitClip(id, atMS: 1000)
        let again = doc.repeatClipPiece(id, at: 0)
        #expect(cut && again)
        let mixed = try await AudioMixdown.samples(of: doc.audioMix(), urls: [take.id: url], lengthMS: 7000,
                                                   rate: Self.rate)
        let before = Self.level(mixed, 0.3, 0.9)
        for (from, to) in [(1.05, 1.5), (1.5, 1.95), (2.05, 2.9), (3.5, 4.5)] {
            let after = Self.level(mixed, from, to)
            #expect(abs(after - before) < 1, "\(from) to \(to) s read \(after) dB against \(before) before the join")
        }
    }
}
