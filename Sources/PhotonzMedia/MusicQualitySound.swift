import AVFoundation
import Foundation

/// How a mix is written when it leaves the app: AAC at 256 kbps, 48 kHz
/// stereo, the rate music stores sell at.
///
/// Until 2026-12-10 the mix went through the export session's Apple M4A
/// preset, whose default rate follows the content: reels the app exported
/// carried 128 to 165 kbps, a test tone 77, and its low pass took an 18 kHz
/// line down 10.6 dB. That is the "low bit rate ... not crisp" the user heard
/// (music-sounds-crisp-and-open-our-processing-stops). The mix is now read
/// out of the composition as float samples, with its volume ramps, and
/// written by an asset writer at a rate that keeps the top octave.
enum MusicQualitySound {

    static let sampleRate: Double = 48_000
    static let bitsPerSecond = 256_000

    enum Failure: Error { case noSound, couldNotRead, couldNotWrite(String) }

    /// The sound of `asset`, through `audioMix` when given, written to
    /// `destination` as an m4a.
    static func write(_ asset: AVAsset, audioMix: AVAudioMix?, to destination: URL) async throws {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Failure.noSound }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        output.audioMix = audioMix
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.couldNotRead }
        reader.add(output)

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: bitsPerSecond,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Constant,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw Failure.couldNotWrite("the encoder refused the settings") }
        writer.add(input)

        guard reader.startReading() else { throw Failure.couldNotRead }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw Failure.couldNotWrite(writer.error.map(String.init(describing:)) ?? "it would not start")
        }
        writer.startSession(atSourceTime: .zero)
        do {
            while let buffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                // A writer that has failed is never ready again.
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else {
                        throw Failure.couldNotWrite(writer.error.map(String.init(describing:)) ?? "it stopped")
                    }
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard input.append(buffer) else {
                    throw Failure.couldNotWrite(writer.error.map(String.init(describing:)) ?? "a buffer was refused")
                }
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        guard reader.status == .completed else {
            writer.cancelWriting()
            throw Failure.couldNotRead
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw Failure.couldNotWrite(writer.error.map(String.init(describing:)) ?? "it did not finish")
        }
    }
}
