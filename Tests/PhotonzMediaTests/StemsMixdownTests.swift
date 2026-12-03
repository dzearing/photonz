import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// Music in stems exports as the music it is (`SoundStems.swift`).
///
/// Stems add back up to their take, so the export reads them as their take's
/// share of its loudness. Counted one by one, two stems whose peaks fall at
/// the same moment with opposite signs read twice as loud as the take they
/// make, and the whole mix would be held down for nothing: real file, real
/// export, read back.
@Suite("Music in stems exports as loud as its take", .serialized)
struct StemsMixdownTests {

    static let folder = TestTone.scratch()
    static let seconds = 6.0

    /// A mono 16 bit WAV of `sample(secondsIn)`, as the music model writes.
    static func write(_ name: String, _ sample: (Double) -> Double) throws -> URL {
        let url = folder.appendingPathComponent("\(name).wav")
        let rate = TestTone.sampleRate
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

    static func wave(_ hz: Double, _ t: Double) -> Double { sin(2 * .pi * hz * t) }

    static func written(_ doc: PhotonzDocument, urls: [UUID: URL], _ name: String) async throws -> (Float, AudioHeadroom) {
        let out = folder.appendingPathComponent("\(name)-out.m4a")
        let headroom = try await AudioMixdown.write(doc.audioMix(), urls: urls, to: out)
        let wave = try #require(await SoundFile.read(at: out)).waveform
        let lo = 1000 / Waveform.bucketMS, hi = 5000 / Waveform.bucketMS
        return (wave.peaks[lo..<hi].reduce(0, +) / Float(hi - lo), headroom)
    }

    @Test("Stems whose own peaks add past full scale export as loud as the take they add up to")
    func stemsExportAsTheirTake() async throws {
        // The drums and the chords cancel where they meet: each peaks high,
        // the take they make peaks at about half scale.
        let takeURL = try Self.write("take") { 0.3 * Self.wave(440, $0) + 0.2 * Self.wave(660, $0) }
        let drumsURL = try Self.write("take-drums") { 0.6 * Self.wave(440, $0) }
        let chordsURL = try Self.write("take-chords") { -0.3 * Self.wave(440, $0) + 0.2 * Self.wave(660, $0) }
        let ms = Int(Self.seconds * 1000)
        let take = SoundRef(durationMS: ms), drums = SoundRef(durationMS: ms), chords = SoundRef(durationMS: ms)
        let urls = [take.id: takeURL, drums.id: drumsURL, chords.id: chordsURL]

        var plain = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        _ = plain.addSound(take, name: "Music", atMS: 0, stoppingWithThePicture: false)
        var stemmed = plain
        let id = try #require(stemmed.layers.first?.id)
        stemmed.updateLayer(id: id) {
            $0.soundStems = [SoundStem(part: .drums, sound: drums), SoundStem(part: .chords, sound: chords)]
        }

        let (asTake, takeRoom) = try await Self.written(plain, urls: urls, "as-take")
        let (asStems, stemsRoom) = try await Self.written(stemmed, urls: urls, "as-stems")
        #expect(!takeRoom.isOver)
        #expect(!stemsRoom.isOver, "the stems read \(stemsRoom.peak), their own peaks added")
        #expect(abs(stemsRoom.peak - takeRoom.peak) < 0.05)
        #expect(asTake > 0.2)
        #expect(abs(asStems - asTake) / asTake < 0.03, "take \(asTake), stems \(asStems)")

        // The drums muted: the chords alone, which here peak as the take
        // does, at the same level and with nothing held down.
        stemmed.updateLayer(id: id) { $0.setStem(.drums, muted: true) }
        let (chordsOnly, chordsRoom) = try await Self.written(stemmed, urls: urls, "chords-only")
        #expect(!chordsRoom.isOver)
        #expect(abs(chordsOnly - asTake) / asTake < 0.05, "take \(asTake), chords \(chordsOnly)")
    }
}
