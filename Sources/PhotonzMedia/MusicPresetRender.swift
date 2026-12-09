import AVFoundation
import Foundation
import PhotonzCore

/// Plays a music preset's fit into one sound file, so a preset goes under an
/// edit as ONE clip on one track (the music presets task: "a music preset is
/// one clip on one track, not one track per piece").
///
/// Each piece of the fit is copied to its place. Where two pieces join, the
/// incoming piece starts `joinFade` early, crossing the outgoing one at equal gain,
/// so the new bar's downbeat lands at full level exactly on the bar line and
/// nothing clicks. The ring is faded only over the last `fadeOut` seconds the
/// fit asks for; a fit that fades down (its final hit would not land) falls
/// over its fade evenly in dB. Nothing is stretched, pitched or re-mastered.
public enum MusicPresetRender {

    public enum Failure: Error { case unreadable, noFormat, noBuffer }

    /// How far down a fade down falls before its last sample: the
    /// generator's own (`shape.FADE_FLOOR_DB`).
    static let fadeFloorDB: Float = -60

    /// The fit of the audio at `source`, written to `out` as 16 bit WAV.
    public static func write(_ fit: MusicPresetFit, from source: URL, to out: URL) throws {
        let file = try AVAudioFile(forReading: source)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, frames)) else {
            throw Failure.noBuffer
        }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData else { throw Failure.unreadable }
        let channels = Int(format.channelCount)
        let length = Int(buffer.frameLength)
        let samples = (0..<channels).map { c in Array(UnsafeBufferPointer(start: data[c], count: length)) }
        let played = render(fit, samples: samples, sampleRate: format.sampleRate)

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        try? FileManager.default.removeItem(at: out)
        let written = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32,
                                      interleaved: false)
        guard let outFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate,
                                            channels: AVAudioChannelCount(channels)) else { throw Failure.noFormat }
        let count = played.first?.count ?? 0
        let chunk = 44_100
        var at = 0
        while at < count {
            let n = min(chunk, count - at)
            guard let part = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(n)),
                  let into = part.floatChannelData else { throw Failure.noBuffer }
            part.frameLength = AVAudioFrameCount(n)
            for c in 0..<channels {
                played[c].withUnsafeBufferPointer { from in
                    guard let base = from.baseAddress else { return }
                    into[c].update(from: base + at, count: n)
                }
            }
            try written.write(from: part)
            at += n
        }
    }

    /// The fit played from `samples` (one array per channel): exactly
    /// `fit.seconds` long.
    public static func render(_ fit: MusicPresetFit, samples: [[Float]], sampleRate: Double) -> [[Float]] {
        let total = Int((fit.seconds * sampleRate).rounded())
        let fade = max(0, Int((fit.joinFade * sampleRate).rounded()))
        var out = samples.map { _ in [Float](repeating: 0, count: total) }
        for (index, piece) in fit.pieces.enumerated() {
            let at = Int((piece.at * sampleRate).rounded())
            let from = Int((piece.from * sampleRate).rounded())
            let to = Int((piece.to * sampleRate).rounded())
            // An incoming piece starts `fade` early, under the one before it.
            // One with nothing before it in the source (its very first sample)
            // cannot: the outgoing fades out into the join and it fades in
            // from it instead, a 12 ms dip rather than a step.
            let canCross = index == 0 || min(from, at) >= fade
            let early = index == 0 || !canCross ? 0 : fade
            let fadeIn = index > 0 && !canCross ? fade : 0
            if fadeIn > 0 {
                for c in out.indices {
                    for k in 0..<fadeIn {
                        let o = at - fadeIn + k
                        guard o >= 0, o < total else { continue }
                        out[c][o] *= 1 - Float(k) / Float(fadeIn)
                    }
                }
            }
            for c in out.indices {
                let source = samples[c]
                for k in -early..<(to - from) {
                    let o = at + k, s = from + k
                    guard o >= 0, o < total, s >= 0, s < source.count else { continue }
                    if k < 0 {
                        // Equal gain: two stretches of one song are alike, and
                        // an equal power cross lifted them by up to 3 dB right
                        // before the downbeat (0.9 dB over the master's true
                        // peak on a dance preset, 2026-12-01).
                        let x = Float(k + early) / Float(max(1, early))
                        out[c][o] = out[c][o] * (1 - x) + source[s] * x
                    } else if k < fadeIn {
                        out[c][o] = source[s] * Float(k) / Float(fadeIn)
                    } else {
                        out[c][o] = source[s]
                    }
                }
            }
        }
        let tail = Int((fit.fadeOut * sampleRate).rounded())
        if tail > 0 {
            for c in out.indices {
                for k in 0..<min(tail, total) {
                    let o = total - tail + k
                    guard o >= 0 else { continue }
                    let x = Float(k) / Float(tail)
                    // A fade down falls evenly to the ear: a straight line
                    // in dB to fadeFloorDB, silent on its last sample. The
                    // last of a ring is already quiet, so a quarter cosine.
                    out[c][o] *= fit.fadesDown ? (o == total - 1 ? 0 : pow(10, Self.fadeFloorDB * x / 20))
                        : cos(x * .pi / 2)
                }
            }
        }
        return out
    }
}
