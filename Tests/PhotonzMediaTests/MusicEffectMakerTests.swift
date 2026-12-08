import Accelerate
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// Cutting a tap, whoosh, riser or hit out of a song
/// (`MusicEffectMaker`, task `sound-effects-made-from-the-video-s-own-music-a`).
/// The song here is made up: a chord that changes every half second, a bass
/// note under it, and a hat, clap and kick that vary hit to hit, the way a
/// real one does.
@Suite("Sound effects cut from a song")
struct MusicEffectMakerTests {

    static let rate = 24_000.0

    /// Ten seconds of a made-up song, two channels.
    static let song: [[Float]] = {
        let n = Int(rate * 10)
        var left = [Float](repeating: 0, count: n), right = left
        var random = Seeded(seed: 11)
        let scale = [220.0, 246.9, 277.2, 293.7, 329.6, 370.0, 415.3]
        let chordLength = Int(rate / 2)
        for c in 0..<(n / chordLength) {
            let root = Int(random.uniform(0, 7)) % 7
            let notes = [scale[root], scale[(root + 2) % 7] * 1.0, scale[(root + 4) % 7] * 2]
            let bass = scale[root] / 4
            for i in 0..<chordLength {
                let t = Double(i) / rate
                let attack = min(1, t / 0.01) * exp(-t * 2.5)
                var v = 0.0
                for (k, f) in notes.enumerated() {
                    v += 0.08 * sin(2 * .pi * f * t + Double(k)) + 0.03 * sin(2 * .pi * 2 * f * t)
                }
                v = v * attack + 0.15 * sin(2 * .pi * bass * t) * (0.6 + 0.4 * attack)
                left[c * chordLength + i] += Float(v)
                right[c * chordLength + i] += Float(v * 0.9)
            }
        }
        // Drums: a hat every quarter second, a clap every second, a kick
        // every half; each hit its own noise and level.
        let step = Int(rate / 4)
        for h in 0..<(n / step) {
            let level = random.uniform(0.15, 0.35)
            let isClap = h % 4 == 2
            let length = Int(rate * (isClap ? 0.12 : 0.04))
            var lowpass = 0.0
            for i in 0..<length where h * step + i < n {
                let t = Double(i) / rate
                let white = random.gaussian()
                lowpass += 0.5 * (white - lowpass)
                let bright = isClap ? white - 0.5 * lowpass : white - lowpass
                let v = level * bright * exp(-t / (isClap ? 0.03 : 0.008))
                left[h * step + i] += Float(v)
                right[h * step + i] += Float(v * random.uniform(0.7, 1))
            }
            if h % 2 == 0 {
                for i in 0..<Int(rate * 0.15) where h * step + i < n {
                    let t = Double(i) / rate
                    let v = 0.4 * sin(2 * .pi * (50 + 80 * exp(-t * 30)) * t) * exp(-t * 18)
                    left[h * step + i] += Float(v)
                    right[h * step + i] += Float(v)
                }
            }
        }
        return [left, right]
    }()

    /// Read and split once for every test: the split is the slow part.
    static let split: MusicEffectMaker.Song? = try? MusicEffectMaker.Song(channels: song, sampleRate: rate, startMS: 0)

    static func make(_ kind: MusicEffectKind, variant: Int, at sourceMS: Int = 5_000,
                     avoiding: [Int] = []) throws -> MusicEffectMaker.Made {
        try MusicEffectMaker.make(.init(kind: kind, variant: variant, sourceMS: sourceMS, avoidingSourceMS: avoiding),
                                  from: try #require(split))
    }

    /// The highest normalised cross correlation of two effects within 50 ms.
    static func likeness(_ a: [[Float]], _ b: [[Float]]) -> Double {
        let x = vDSP.multiply(0.5, vDSP.add(a[0], a[1])), y = vDSP.multiply(0.5, vDSP.add(b[0], b[1]))
        let ex = Double(vDSP.sumOfSquares(x)), ey = Double(vDSP.sumOfSquares(y))
        guard ex > 0, ey > 0 else { return 0 }
        // Correlated by transform, as Scripts/reel-sfx/measure.py does.
        let size = Spectrum.size(atLeast: x.count + y.count)
        let fx = Spectrum(x, size: size), fy = Spectrum(y, size: size)
        var conj = fy
        conj.imaginary = vDSP.multiply(-1, fy.imaginary)
        let c = fx.times(conj).signal()
        let lag = Int(0.05 * rate)
        var best = 0.0
        for i in 0...lag { best = max(best, Double(abs(c[i]))) }
        for i in (size - lag)..<size { best = max(best, Double(abs(c[i]))) }
        return best / (ex * ey).squareRoot()
    }

    @Test("A real transform and back gives the signal again")
    func roundTrip() {
        let signal = (0..<1_024).map { Float(sin(Double($0) * 0.37) + 0.2 * cos(Double($0) * 1.9)) }
        let fft = RealFFT(size: 1_024)
        let (re, im) = fft.forward(signal)
        let back = fft.inverse(real: re, imaginary: im)
        let error = zip(signal, back).map { abs($0 - $1) }.max() ?? 1
        #expect(error < 1e-4)
        // The short time split puts a signal back as it was, too.
        let again = ShortTime.inverse(ShortTime.forward(signal), length: signal.count)
        #expect((zip(signal, again).map { abs($0 - $1) }.max() ?? 1) < 1e-3)
    }

    @Test("Split into drums, bass and the rest, the three add back up to the song")
    func split() {
        let piece = Self.song.map { Array($0[0..<Int(Self.rate * 3)]) }
        let parts = MusicEffectMaker.Parts(split: piece, rate: Self.rate)
        var error: Float = 0
        for i in stride(from: 0, to: piece[0].count, by: 7) {
            error = max(error, abs(parts.drums[0][i] + parts.bass[0][i] + parts.rest[0][i] - piece[0][i]))
        }
        #expect(error < 0.01)
        // The drums hold the hats: more of their energy is high.
        #expect(MusicEffectMaker.topShareDB(parts.drums, rate: Self.rate, cut: 3_000)
                > MusicEffectMaker.topShareDB(parts.rest, rate: Self.rate, cut: 3_000) + 6)
    }

    @Test("Each kind is cut, lands where it should, and sits at its level against the song",
          arguments: MusicEffectKind.allCases)
    func kinds(kind: MusicEffectKind) throws {
        let made = try Self.make(kind, variant: 0)
        #expect(made.channels.count == 2)
        #expect(made.durationMS > 60 && made.durationMS < 4_500)
        switch kind.landing {
        case .start: #expect(made.landMS == 0)
        // A riser ends on the moment; its room rings on after it.
        case .end: #expect(abs(made.landMS - (made.durationMS - 650)) <= 2)
        case .peak: #expect(made.landMS > made.durationMS / 3 && made.landMS < made.durationMS)
        }
        // Heard at its gain against the song under it, it lands at its level.
        let gain = Float(pow(10, made.clipGainDB / 20))
        let effect = made.channels.map { vDSP.multiply(gain, $0) }
        let start = 5 * Int(Self.rate) - Int(Double(made.landMS) / 1000 * Self.rate)
        let under = Self.song.map { channel in
            (0..<effect[0].count).map { i in start + i >= 0 && start + i < channel.count ? channel[start + i] : 0 }
        }
        let reading = try #require(MusicEffectLevel.loudest(effect: effect, music: under, sampleRate: Self.rate))
        #expect(abs(reading.effectLUFS - reading.musicLUFS - kind.overDB) < 0.5)
        let window = Int(0.4 * Self.rate)
        let a = reading.startFrame, b = min(effect[0].count, a + window)
        let bright = MusicEffectMaker.topShareDB(effect.map { Array($0[a..<b]) }, rate: Self.rate)
            - MusicEffectMaker.topShareDB(under.map { Array($0[a..<b]) }, rate: Self.rate)
        #expect(bright <= 6)
        #expect(!made.said.isEmpty)
    }

    @Test("No two of a kind are the same sound: four in a row correlate under 0.9",
          arguments: MusicEffectKind.allCases)
    func different(kind: MusicEffectKind) throws {
        var used: [Int] = []
        var made: [MusicEffectMaker.Made] = []
        for variant in 0..<4 {
            let one = try Self.make(kind, variant: variant, avoiding: used)
            used.append(one.sourceMS)
            made.append(one)
        }
        for i in made.indices {
            for j in made.indices where j > i {
                let like = Self.likeness(made[i].channels, made[j].channels)
                #expect(like < 0.9, "\(kind) \(i) and \(j) correlate \(like)")
            }
        }
    }

    @Test("The same request makes the same sound")
    func same() throws {
        let a = try Self.make(.whoosh, variant: 1), b = try Self.make(.whoosh, variant: 1)
        #expect(a.channels == b.channels)
        #expect(a.sourceMS == b.sourceMS)
    }

    @Test("A wav of it is 16 bit stereo at the song's rate")
    func wav() throws {
        let made = try Self.make(.tap, variant: 0)
        let data = MusicEffectMaker.wav(made)
        #expect(data.count == 44 + made.channels[0].count * 4)
        #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
    }
}
