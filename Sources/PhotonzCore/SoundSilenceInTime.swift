import Foundation

/// The silences in what a tap on an audio engine heard, on the host clock.
///
/// A tap on a stopped engine is handed nothing, so the time the engine is
/// stopped is not in the samples at all: it is the distance between two
/// buffers' times. So a silence is read here off each buffer's own time and
/// rate, not off where it falls in the samples: a hole between buffers counts
/// as long as it is, and so does a quiet stretch inside one. What a walk
/// reads to say how long the sound was gone when the Mac's output changed
/// (task `sound-keeps-playing-after-the-mac-s-audio-output`).
public enum SoundSilenceInTime {

    /// One buffer the tap was handed: where it starts in the samples, how
    /// many it holds, when its first sample was rendered (seconds on the host
    /// clock) and the rate it was taken at.
    public struct Buffer: Sendable, Equatable {
        public let index: Int
        public let count: Int
        public let hostSeconds: Double
        public let rate: Double

        public init(index: Int, count: Int, hostSeconds: Double, rate: Double) {
            self.index = index
            self.count = count
            self.hostSeconds = hostSeconds
            self.rate = rate
        }
    }

    public struct Silence: Sendable, Equatable {
        public let fromSeconds: Double
        public let toSeconds: Double
        public var lengthMS: Double { (toSeconds - fromSeconds) * 1000 }
    }

    /// How quiet counts as silence: -45 dB, `SoundDropouts`' own floor.
    public static let floor: Float = 0.0056
    /// Each buffer is read in slices this long.
    static let sliceSeconds = 0.002
    /// The shortest silence worth naming, as `SoundDropouts` has it.
    public static let shortestMS = 10.0

    /// Every silence over `shortestMS` that ends after `from` (host seconds).
    public static func silences(samples: [Float], buffers: [Buffer], from: Double) -> [Silence] {
        var found: [Silence] = []
        var lastSound: Double?
        for slice in slices(samples: samples, buffers: buffers) where slice.audible {
            if let lastSound, slice.at - lastSound > shortestMS / 1000, slice.at > from {
                found.append(Silence(fromSeconds: lastSound, toSeconds: slice.at))
            }
            lastSound = slice.end
        }
        return found
    }

    /// When the last sound in what was heard ended, in host seconds.
    public static func lastHeardSeconds(samples: [Float], buffers: [Buffer]) -> Double? {
        slices(samples: samples, buffers: buffers).last(where: \.audible)?.end
    }

    private struct Slice {
        let at: Double
        let end: Double
        let audible: Bool
    }

    private static func slices(samples: [Float], buffers: [Buffer]) -> [Slice] {
        var out: [Slice] = []
        for buffer in buffers.sorted(by: { $0.hostSeconds < $1.hostSeconds }) where buffer.rate > 0 {
            let step = max(1, Int(sliceSeconds * buffer.rate))
            var offset = 0
            while offset < buffer.count {
                let start = buffer.index + offset
                let stop = min(buffer.index + buffer.count, start + step, samples.count)
                guard start < stop else { break }
                let loud = samples[start..<stop].contains { abs($0) > floor }
                let at = buffer.hostSeconds + Double(offset) / buffer.rate
                out.append(Slice(at: at, end: at + Double(stop - start) / buffer.rate, audible: loud))
                offset += step
            }
        }
        return out
    }
}
