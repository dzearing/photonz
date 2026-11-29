import Foundation
@testable import PhotonzCore
import Testing

/// **A silence is measured on the clock, not in the samples** (task
/// `sound-keeps-playing-after-the-mac-s-audio-output`).
///
/// A tap on a stopped engine is handed nothing at all, so a second of the
/// engine stopped is not a second of zeros in what was heard: it is two
/// buffers whose times are a second apart. Read off the samples alone, the
/// output change of 2026-11-28 looked like a 46 ms gap when the tone was gone
/// for a third of a second.
@Suite("Silences in what a tap heard, on the clock")
struct SoundSilenceInTimeTests {

    private static let rate = 1000.0
    private static func tone(_ count: Int) -> [Float] { Array(repeating: 0.5, count: count) }

    @Test("Buffers back to back with sound in them have no silence")
    func continuous() {
        let samples = Self.tone(300)
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 100, hostSeconds: 10.0, rate: Self.rate),
                       .init(index: 100, count: 100, hostSeconds: 10.1, rate: Self.rate),
                       .init(index: 200, count: 100, hostSeconds: 10.2, rate: Self.rate)]
        #expect(SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 10.0).isEmpty)
    }

    @Test("A hole between two buffers' times is a silence as long as the hole")
    func holeBetweenBuffers() {
        let samples = Self.tone(200)
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 100, hostSeconds: 10.0, rate: Self.rate),
                       .init(index: 100, count: 100, hostSeconds: 10.4, rate: Self.rate)]
        let found = SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 10.0)
        #expect(found.count == 1)
        #expect(abs((found.first?.fromSeconds ?? 0) - 10.1) < 0.006)
        #expect(abs((found.first?.lengthMS ?? 0) - 300) < 6)
    }

    @Test("Quiet samples inside a buffer are a silence too")
    func quietInside() {
        var samples = Self.tone(300)
        for index in 100..<150 { samples[index] = 0 }
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 300, hostSeconds: 5.0, rate: Self.rate)]
        let found = SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 5.0)
        #expect(found.count == 1)
        #expect(abs((found.first?.lengthMS ?? 0) - 50) < 6)
    }

    @Test("A silence ending before the moment asked about is left out")
    func before() {
        let samples = Self.tone(200)
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 100, hostSeconds: 10.0, rate: Self.rate),
                       .init(index: 100, count: 100, hostSeconds: 10.4, rate: Self.rate)]
        #expect(SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 10.45).isEmpty)
    }

    @Test("A gap of a few milliseconds is not a silence")
    func tinyGap() {
        let samples = Self.tone(200)
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 100, hostSeconds: 10.0, rate: Self.rate),
                       .init(index: 100, count: 100, hostSeconds: 10.104, rate: Self.rate)]
        #expect(SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 10.0).isEmpty)
    }

    @Test("Buffers at two rates are each read at their own")
    func twoRates() {
        let samples = Self.tone(300)
        let buffers = [SoundSilenceInTime.Buffer(index: 0, count: 100, hostSeconds: 10.0, rate: 1000),
                       .init(index: 100, count: 200, hostSeconds: 10.3, rate: 2000)]
        let found = SoundSilenceInTime.silences(samples: samples, buffers: buffers, from: 10.0)
        #expect(found.count == 1)
        #expect(abs((found.first?.lengthMS ?? 0) - 200) < 6)
        #expect(abs((SoundSilenceInTime.lastHeardSeconds(samples: samples, buffers: buffers) ?? 0) - 10.4) < 0.006)
    }
}
