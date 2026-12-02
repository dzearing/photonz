import Accelerate
import AVFoundation
import Foundation
import PhotonzCore

/// Hears a piece of music: decodes it, and turns it into the frames
/// `MusicAnalysis` reads (the beats task, 2026-12-01).
///
/// The file is read once, forward, mixed to one channel at 22.05 kHz, and
/// each 1024 sample window (a step of 256, about 11.6 ms) goes through one
/// Fourier transform on Accelerate and straight into `MusicOnsetReader`, so
/// a song is never held as a spectrogram: what stays is sixteen numbers and
/// four more per frame, about 1.3 MB for three minutes, and that is let go
/// the moment the analysis is made.
public enum MusicListener {

    public static let sampleRate = 22_050.0
    public static let fftSize = 1024
    public static let hop = 256

    /// The music in a file, heard; nil when the file has no sound.
    public static func analyse(url: URL) async -> MusicAnalysis? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let duration = try? await asset.load(.duration), duration.seconds.isFinite else { return nil }
        let durationMS = Int((duration.seconds * 1000).rounded())
        if duration.seconds < shortestHeardWhole {
            guard let samples = await samples(url: url) else { return nil }
            return analyseLoop(samples: samples)
        }
        let handed = HandedTrack(track: track, asset: asset)
        return await OffThePool.run {
            let listening = Listening()
            guard (try? decode(handed.track, in: handed.asset, into: listening)) != nil else { return nil }
            return MusicAnalysis.make(listening.finished, durationMS: durationMS)
        }
    }

    /// The music in samples already in hand, one channel at `sampleRate`.
    public static func analyse(samples: [Float]) -> MusicAnalysis {
        let listening = Listening()
        samples.withUnsafeBufferPointer { listening.add($0) }
        let durationMS = Int((Double(samples.count) / sampleRate * 1000).rounded())
        return MusicAnalysis.make(listening.finished, durationMS: durationMS)
    }

    /// A sound shorter than this is heard as a loop, played round.
    public static let shortestHeardWhole = 8.0

    /// A short sound heard as the loop it is: played round to sixteen
    /// seconds, so its tempo has enough beats to be found, and kept only if
    /// it holds a whole number of bars at that tempo (an Apple Loop always
    /// does; a whoosh or a hit does not, and has no beat).
    public static func analyseLoop(samples: [Float]) -> MusicAnalysis {
        let durationMS = Int((Double(samples.count) / sampleRate * 1000).rounded())
        guard samples.count > Int(sampleRate) else { return MusicAnalysis.silent(durationMS: durationMS) }
        var round = samples
        while Double(round.count) < 16 * sampleRate || round.count < samples.count * 3 { round += samples }
        let heard = analyse(samples: round)
        guard let bpm = heard.bpm else { return MusicAnalysis.silent(durationMS: durationMS) }
        let bars = Double(durationMS) / 1000 / (60 / bpm * Double(heard.beatsPerBar))
        guard bars >= 0.95, abs(bars - bars.rounded()) < 0.04 else { return MusicAnalysis.silent(durationMS: durationMS) }
        // Its beats as heard the second time round, where nothing is at the
        // edge of the sound, put back on the file's own clock.
        let length = Double(samples.count) / sampleRate * 1000
        let second = heard.beatsMS.filter { Double($0) >= length - 30 && Double($0) < 2 * length - 30 }
            .map { max(0, Int((Double($0) - length).rounded())) }
        guard !second.isEmpty else { return MusicAnalysis.silent(durationMS: durationMS) }
        var loop = heard.cut(toMS: durationMS)
        loop.beatsMS = second
        // A loop that holds whole bars starts on a bar line: that is how a
        // loop is made, and with even kicks nothing else says where the bar is.
        let firstBar = second[0] < 60 ? 0 : (loop.beatsPerBar - second.count % loop.beatsPerBar) % loop.beatsPerBar
        loop.downbeats = Array(stride(from: firstBar, to: second.count, by: loop.beatsPerBar))
        loop.sections = loop.downbeats.isEmpty ? [] : [.init(kind: "groove", startBar: 0, endBar: loop.downbeats.count)]
        loop.tempos = [.init(startMS: second[0], bpm: bpm)]
        return loop
    }

    /// A file's sound, one channel at `sampleRate`: what the bench builds
    /// its songs out of.
    public static func samples(url: URL) async -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let handed = HandedTrack(track: track, asset: asset)
        return await OffThePool.run {
            var out: [Float] = []
            let reader = try? makeReader(handed.track, in: handed.asset)
            guard let (reader, output) = reader, reader.startReading() else { return nil }
            while let buffer = output.copyNextSampleBuffer() {
                appendSamples(of: buffer) { out.append(contentsOf: $0) }
            }
            return reader.status == .completed ? out : nil
        }
    }

    private static func makeReader(_ track: AVAssetTrack, in asset: AVAsset) throws
        -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        return (reader, output)
    }

    private static func decode(_ track: AVAssetTrack, in asset: AVAsset, into listening: Listening) throws {
        let (reader, output) = try makeReader(track, in: asset)
        guard reader.startReading() else { throw CocoaError(.fileReadCorruptFile) }
        while let buffer = output.copyNextSampleBuffer() {
            appendSamples(of: buffer) { listening.add($0) }
        }
        guard reader.status == .completed else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func appendSamples(of buffer: CMSampleBuffer, _ take: (UnsafeBufferPointer<Float>) -> Void) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == noErr, let pointer else { return }
        let count = length / MemoryLayout<Float>.size
        pointer.withMemoryRebound(to: Float.self, capacity: count) { floats in
            take(UnsafeBufferPointer(start: floats, count: count))
        }
    }

    /// Samples in, frames out, a window at a time. A class so the transform's
    /// setup is let go with it.
    final class Listening {
        private var reader = MusicOnsetReader(sampleRate: MusicListener.sampleRate, fftSize: MusicListener.fftSize,
                                              hop: MusicListener.hop)
        private var pending: [Float] = []
        private let window: [Float]
        private let setup: FFTSetup?
        private let log2n: vDSP_Length
        private var real: [Float]
        private var imaginary: [Float]
        private var magnitudes: [Float]

        init() {
            let n = MusicListener.fftSize
            window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
            log2n = vDSP_Length(log2(Double(n)))
            setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
            real = [Float](repeating: 0, count: n / 2)
            imaginary = [Float](repeating: 0, count: n / 2)
            magnitudes = [Float](repeating: 0, count: n / 2 + 1)
            pending.reserveCapacity(n * 4)
        }

        deinit { if let setup { vDSP_destroy_fftsetup(setup) } }

        func add(_ samples: UnsafeBufferPointer<Float>) {
            pending.append(contentsOf: samples)
            let n = MusicListener.fftSize, hop = MusicListener.hop
            var start = 0
            while pending.count - start >= n {
                frame(from: start)
                start += hop
            }
            if start > 0 { pending.removeFirst(start) }
        }

        private func frame(from start: Int) {
            let n = MusicListener.fftSize
            guard let setup else { return }
            var windowed = [Float](repeating: 0, count: n)
            pending.withUnsafeBufferPointer { all in
                let slice = UnsafeBufferPointer(rebasing: all[start..<(start + n)])
                vDSP.multiply(slice, window, result: &windowed)
            }
            let rms = vDSP.rootMeanSquare(windowed) / 0.61 // a Hann window keeps about 61 percent of the level
            real.withUnsafeMutableBufferPointer { re in
                imaginary.withUnsafeMutableBufferPointer { im in
                    guard let rp = re.baseAddress, let ip = im.baseAddress else { return }
                    var split = DSPSplitComplex(realp: rp, imagp: ip)
                    windowed.withUnsafeBufferPointer { w in
                        w.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { complex in
                            vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(n / 2))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    // vDSP's real transform is twice the true one, and a Hann
                    // window halves a sine's peak: dividing by n / 2 reads a
                    // full scale sine as about one.
                    let scale = 2 / Float(n)
                    magnitudes[0] = abs(rp[0]) * scale
                    magnitudes[n / 2] = abs(ip[0]) * scale
                    for k in 1..<(n / 2) { magnitudes[k] = sqrt(rp[k] * rp[k] + ip[k] * ip[k]) * scale }
                }
            }
            reader.add(magnitudes: magnitudes, rms: rms)
        }

        var finished: MusicFeatures { reader.finished }
    }
}
