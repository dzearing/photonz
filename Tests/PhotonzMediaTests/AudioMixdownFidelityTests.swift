import Accelerate
import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// **Music leaves the app as crisp as it went in.**
///
/// Until 2026-12-10 every mix (and so every video's sound) was written by the
/// export session's Apple M4A preset at its default rate: reels the app
/// exported carried AAC at 128 to 165 kbps, the encoder's low pass took the
/// top octave off, and the user heard the music as "low bit rate ... muffled
/// and not crisp" (music-sounds-crisp-and-open-our-processing-stops). The mix
/// is now written as AAC at 256 kbps, 48 kHz stereo, and these tests take the
/// written file apart again to prove it.
@Suite("A mix is written at music quality", .serialized)
struct AudioMixdownFidelityTests {

    static let folder = TestTone.scratch()
    static let rate: Double = 44_100

    /// Ten seconds of a bright stereo test sound, as 16 bit WAV so nothing in
    /// the source is already lost to an encoder: a 220 Hz body, a 6 kHz line
    /// and an 18 kHz line, the top octave a dull encoder cuts away.
    static func bright() throws -> URL {
        let url = folder.appendingPathComponent("bright.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let total = Int(10 * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)))
        buffer.frameLength = AVAudioFrameCount(total)
        let data = try #require(buffer.floatChannelData)
        for i in 0..<total {
            let t = Double(i) / rate
            let body = 0.4 * sin(2 * .pi * 220 * t)
            let mid = 0.1 * sin(2 * .pi * 6000 * t)
            let air = 0.05 * sin(2 * .pi * 18_000 * t)
            data[0][i] = Float(body + mid + air)
            data[1][i] = Float(body - mid + air)
        }
        try file.write(from: buffer)
        return url
    }

    static func written() async throws -> URL {
        let source = try bright()
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let sound = SoundRef(durationMS: 10_000)
        _ = doc.addSound(sound, name: "music", atMS: 0)
        let out = folder.appendingPathComponent("bright-out.m4a")
        try await AudioMixdown.write(doc.audioMix(), urls: [sound.id: source], to: out)
        return out
    }

    @Test("A mix is written as AAC at 256 kbps or more, 48 kHz stereo")
    func musicQualityEncoding() async throws {
        let out = try await Self.written()
        let asset = AVURLAsset(url: out)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let descriptions = try await track.load(.formatDescriptions)
        let description = try #require(descriptions.first)
        let basic = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee)
        #expect(basic.mFormatID == kAudioFormatMPEG4AAC)
        #expect(basic.mSampleRate == 48_000)
        #expect(basic.mChannelsPerFrame == 2)
        let bits = try await track.load(.estimatedDataRate)
        #expect(bits >= 250_000, "the mix was written at \(Int(bits / 1000)) kbps")
    }

    @Test("The top octave survives the export: an 18 kHz line comes out within 3 dB of how it went in")
    func topOctaveSurvives() async throws {
        let out = try await Self.written()
        let file = try AVAudioFile(forReading: out)
        let frames = AVAudioFrameCount(file.length)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        try file.read(into: buffer)
        let left = try #require(buffer.floatChannelData?[0])
        let sr = file.processingFormat.sampleRate
        // Two seconds from the middle, measured against the 220 Hz body by
        // projecting onto each line (a single bin DFT), so the encoder's
        // overall level does not matter.
        let start = Int(4 * sr), n = Int(2 * sr)
        func level(_ hz: Double) -> Double {
            var re = 0.0, im = 0.0
            for k in 0..<n {
                let w = 2 * Double.pi * hz * Double(k) / sr
                let v = Double(left[start + k])
                re += v * cos(w)
                im -= v * sin(w)
            }
            return 2 * sqrt(re * re + im * im) / Double(n)
        }
        let body = level(220), air = level(18_000)
        let ratioDB = 20 * log10(max(air, 1e-9) / body)
        // In: 0.05 against 0.4, -18.1 dB.
        #expect(abs(ratioDB - 20 * log10(0.05 / 0.4)) < 3, "18 kHz against the body: \(ratioDB) dB")
    }
}
