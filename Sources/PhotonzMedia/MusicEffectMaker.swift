import Accelerate
import AVFoundation
import Foundation
import PhotonzCore

/// A tap, whoosh, riser or hit cut from the song under a video
/// (`PhotonzCore/MusicSoundEffects.swift`), ported from the reel method in
/// `Scripts/reel-sfx/derive.py` and `score.py`, which beat the music model
/// and a CC0 library on key fit and tone for every kind on the Edge ad
/// (2026-11-30).
///
/// The song is read for twelve seconds round the moment, split into its
/// drums, its bass and the rest (the median split the music chain uses),
/// and the effect is made from those:
///
/// * tap: one pluck of the rest (a chord's attack, an octave up every other
///   time) or one clean drum hit, nudged a semitone or two;
/// * whoosh: a stretch of the rest's pads reversed, swelled and swept
///   through a moving band, so it rises in the song's own harmony;
/// * riser: the chord playing at the moment, reversed into a swell that ends
///   on it, its band widening;
/// * hit: the drums and bass of a strong attack an octave down, under the
///   rest of that moment ringing out.
///
/// Each is then voiced half way toward the music's own tone round the
/// moment, put in one short room, held to no more than 3 dB brighter above
/// 4 kHz than the music, and given the gain that sets its loudest 400 ms at
/// its kind's level against the music there (`MusicEffectKind.overDB`).
/// Nothing here knows a particular song.
public enum MusicEffectMaker {

    public struct Request: Sendable {
        public var kind: MusicEffectKind
        /// How many of its kind were cut from this song before.
        public var variant: Int
        /// Where in the song's file the moment is.
        public var sourceMS: Int
        /// How loud the song plays at the moment (dB), fader and gain.
        public var musicGainDB: Double
        /// Moments of the song already cut from, so this one is different.
        public var avoidingSourceMS: [Int]
        /// A whoosh this long, where something asks for one (a title's
        /// headline coming in); nil lets it choose.
        public var lengthMS: Int?

        public init(kind: MusicEffectKind, variant: Int = 0, sourceMS: Int, musicGainDB: Double = 0,
                    avoidingSourceMS: [Int] = [], lengthMS: Int? = nil) {
            self.kind = kind
            self.variant = max(0, variant)
            self.sourceMS = max(0, sourceMS)
            self.musicGainDB = musicGainDB
            self.avoidingSourceMS = avoidingSourceMS
            self.lengthMS = lengthMS
        }
    }

    public struct Made: Sendable {
        /// Two channels of equal length.
        public var channels: [[Float]]
        public var sampleRate: Double
        /// Where in it the moment falls.
        public var landMS: Int
        /// Where in the song its material came from.
        public var sourceMS: Int
        /// The gain that sets it at its level against the music.
        public var clipGainDB: Double
        /// Where it came from, in words.
        public var said: String

        public var durationMS: Int {
            Int((Double(channels.first?.count ?? 0) / sampleRate * 1000).rounded())
        }
    }

    public enum MakeError: Error, Sendable { case unreadable, tooShort }

    /// How much of the song either side of the moment is read.
    static let readAroundSeconds = 6.0
    static let roomLevelDB = -20.0
    static let roomDecaySeconds = 0.6
    /// The brightest an effect may be above 4 kHz against the music (dB).
    /// The bar is 6; 3 leaves room for an export's own coding noise.
    static let brightestDB = 3.0
    static let peak: Float = 0.89

    // MARK: Reading the song

    /// A stretch of the song, read and split once, that several effects can
    /// be cut from.
    public struct Song: Sendable {
        let channels: [[Float]]
        let rate: Double
        /// Where in the song's file it starts.
        let startMS: Int
        let parts: Parts

        /// Two channels of the song, `startMS` into its file.
        public init(channels: [[Float]], sampleRate: Double, startMS: Int) throws {
            guard channels.count == 2, channels[0].count > Int(sampleRate * 0.5),
                  channels[1].count == channels[0].count else { throw MakeError.tooShort }
            self.channels = channels
            rate = sampleRate
            self.startMS = startMS
            parts = Parts(split: channels, rate: sampleRate)
        }

        /// The song in `url`, read for `readAroundSeconds` either side of
        /// `aroundMS` of its file.
        public init(url: URL, aroundMS: Int) throws {
            let file: AVAudioFile
            do { file = try AVAudioFile(forReading: url) } catch { throw MakeError.unreadable }
            let rate = file.processingFormat.sampleRate
            let moment = AVAudioFramePosition(Double(max(0, aroundMS)) / 1000 * rate)
            let first = max(0, moment - AVAudioFramePosition(readAroundSeconds * rate))
            let last = min(file.length, moment + AVAudioFramePosition(readAroundSeconds * rate))
            guard last - first > AVAudioFramePosition(rate * 0.5),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                frameCapacity: AVAudioFrameCount(last - first)) else {
                throw MakeError.tooShort
            }
            file.framePosition = first
            do { try file.read(into: buffer, frameCount: AVAudioFrameCount(last - first)) } catch {
                throw MakeError.unreadable
            }
            guard let data = buffer.floatChannelData else { throw MakeError.unreadable }
            let frames = Int(buffer.frameLength)
            let left = Array(UnsafeBufferPointer(start: data[0], count: frames))
            let right = buffer.format.channelCount > 1 ? Array(UnsafeBufferPointer(start: data[1], count: frames)) : left
            try self.init(channels: [left, right], sampleRate: rate,
                          startMS: Int((Double(first) / rate * 1000).rounded()))
        }

        /// Whether a moment of the song's file is far enough inside this
        /// stretch to cut from.
        public func holds(sourceMS: Int) -> Bool {
            let end = startMS + Int(Double(channels[0].count) / rate * 1000)
            return sourceMS >= startMS + 500 && sourceMS <= end - 3_500
                || (startMS == 0 && sourceMS < 500)
        }
    }

    /// Cut effects from the song in `url`, off Swift's shared threads (the
    /// read and the split block for a moment). Effects whose moments lie close
    /// together share one read and one split, and each avoids the moments of
    /// the song the ones before it were cut from.
    public static func making(_ requests: [Request], from url: URL) async throws -> [Made] {
        try await OffThePool.run {
            var song: Song?
            var cut: [Int] = []
            return try requests.map { asked in
                var request = asked
                request.avoidingSourceMS += cut
                if song?.holds(sourceMS: request.sourceMS) != true {
                    song = try Song(url: url, aroundMS: request.sourceMS)
                }
                guard let song else { throw MakeError.unreadable }
                let made = try make(request, from: song)
                cut.append(made.sourceMS)
                return made
            }
        }
    }

    /// Several made effects laid into one stretch `lengthMS` long, each
    /// starting at its `startMS` and at its own gain: a title's whoosh and
    /// taps as the one sound its bar plays. Brought down whole where the
    /// sum would clip, and its last 30 ms faded so a ringing tail never
    /// stops on a click.
    public static func laidTogether(_ effects: [(made: Made, startMS: Int)], lengthMS: Int) -> Made? {
        guard let rate = effects.first?.made.sampleRate, lengthMS > 0 else { return nil }
        let frames = Int(Double(lengthMS) / 1000 * rate)
        var out = [[Float]](repeating: [Float](repeating: 0, count: frames), count: 2)
        for (made, startMS) in effects where made.sampleRate == rate {
            let gain = Float(pow(10, made.clipGainDB / 20))
            let start = Int(Double(startMS) / 1000 * rate)
            for c in 0..<2 {
                let channel = made.channels[min(c, made.channels.count - 1)]
                for i in channel.indices {
                    let j = start + i
                    guard j >= 0 else { continue }
                    guard j < frames else { break }
                    out[c][j] += channel[i] * gain
                }
            }
        }
        let loudest = out.map { vDSP.maximumMagnitude($0) }.max() ?? 0
        if loudest > peak { out = out.map { vDSP.multiply(peak / loudest, $0) } }
        let fade = min(frames, Int(0.03 * rate))
        for c in 0..<2 {
            for k in 0..<fade { out[c][frames - 1 - k] *= Float(k) / Float(max(1, fade)) }
        }
        return Made(channels: out, sampleRate: rate, landMS: 0, sourceMS: effects.first?.made.sourceMS ?? 0,
                    clipGainDB: 0, said: effects.map(\.made.said).joined(separator: "; "))
    }

    /// Cut one effect from the song in `url`.
    public static func make(_ request: Request, from url: URL) throws -> Made {
        try make(request, from: Song(url: url, aroundMS: request.sourceMS))
    }

    /// Cut one effect from `song` (two channels), which starts `songStartMS`
    /// into the song's file.
    public static func make(_ request: Request, song: [[Float]], sampleRate rate: Double,
                            songStartMS: Int) throws -> Made {
        try make(request, from: Song(channels: song, sampleRate: rate, startMS: songStartMS))
    }

    /// Cut one effect from a stretch of song already read.
    public static func make(_ request: Request, from song: Song) throws -> Made {
        let rate = song.rate
        let moment = Double(request.sourceMS - song.startMS) / 1000
        let used = request.avoidingSourceMS.map { Double($0 - song.startMS) / 1000 }
        var random = Seeded(seed: UInt64(request.sourceMS) &* 31 &+ UInt64(request.variant) &* 7_919
                            &+ UInt64(MusicEffectKind.allCases.firstIndex(of: request.kind) ?? 0) &* 104_729)
        let cut: Cut
        switch request.kind {
        case .tap: cut = tap(song.parts, variant: request.variant, used: used, random: &random)
        case .whoosh: cut = whoosh(song.parts, variant: request.variant, used: used, moment: moment,
                                   lengthMS: request.lengthMS, random: &random)
        case .riser: cut = riser(song.parts, variant: request.variant, moment: moment)
        case .hit: cut = hit(song.parts, variant: request.variant, used: used, moment: moment)
        }
        guard cut.sound.first?.count ?? 0 > Int(rate * 0.02) else { throw MakeError.tooShort }
        let landing = landSeconds(cut.sound, kind: request.kind, rate: rate)
        // The music as it plays under the effect, frame for frame, at its gain.
        let musicGain = Float(pow(10, request.musicGainDB / 20))
        func musicUnder(_ length: Int) -> [[Float]] {
            let start = Int(((moment - landing) * rate).rounded())
            return song.channels.map { channel in
                (0..<length).map { i in
                    let j = start + i
                    return j >= 0 && j < channel.count ? channel[j] * musicGain : 0
                }
            }
        }
        // Voiced half way toward the song's tone in the two seconds round it.
        let around = Int(rate)
        let a = max(0, Int(moment * rate) - around), b = min(song.channels[0].count, Int(moment * rate) + around)
        var sound = voiced(cut.sound, toward: song.channels.map { Array($0[a..<max(a, b)]) }, rate: rate)
        sound = room(sound, rate: rate)
        sound = normalized(sound, to: peak)
        // No brighter than the music above 4 kHz, then the level.
        var gainDB = 0.0
        for pass in 0..<5 {
            let under = musicUnder(sound[0].count)
            guard let reading = MusicEffectLevel.loudest(effect: sound, music: under, sampleRate: rate) else { break }
            let window = Int(MusicEffectLevel.windowSeconds * rate)
            let lo = reading.startFrame, hi = min(sound[0].count, lo + window)
            let bright = topShareDB(sound.map { Array($0[lo..<hi]) }, rate: rate)
                - topShareDB(under.map { Array($0[lo..<hi]) }, rate: rate)
            gainDB = MusicEffectLevel.gainDB(reading, over: request.kind.overDB)
            guard bright > brightestDB, pass < 4 else { break }
            sound = normalized(shelf(sound, dB: -(bright - brightestDB + 0.5), rate: rate), to: peak)
        }
        let sourceMS = song.startMS + Int((cut.from * 1000).rounded())
        return Made(channels: sound, sampleRate: rate, landMS: Int((landing * 1000).rounded()),
                    sourceMS: max(0, sourceMS), clipGainDB: min(max(gainDB, -48), 48), said: cut.said)
    }

    /// Where the moment falls in a made effect, in seconds.
    static func landSeconds(_ sound: [[Float]], kind: MusicEffectKind, rate: Double) -> Double {
        switch kind.landing {
        case .start: return 0
        case .end: return Double(sound[0].count) / rate
        case .peak:
            let block = max(1, Int(rate * 0.01))
            var best = -1.0, at = 0
            var i = 0
            while i < sound[0].count {
                let end = min(sound[0].count, i + block)
                var e = 0.0
                for j in i..<end {
                    let m = Double(sound[0][j] + sound[1][j]) / 2
                    e += m * m
                }
                if e > best { best = e; at = i }
                i = end
            }
            return Double(at) / rate
        }
    }

    // MARK: The kinds

    struct Cut {
        var sound: [[Float]]
        /// Seconds into what was read.
        var from: Double
        var said: String
    }

    static func tap(_ parts: Parts, variant: Int, used: [Double], random: inout Seeded) -> Cut {
        let rate = parts.rate
        func pluck() -> Cut? {
            let candidates = onsets(parts.rest, rate: rate, gap: 0.2).compactMap { t -> MusicEffectPicking.Candidate? in
                let s = segment(parts.rest, at: t, length: 0.2, rate: rate)
                guard s[0].count >= Int(0.19 * rate) else { return nil }
                let pre = segment(parts.rest, at: max(0, t - 0.05), length: 0.045, rate: rate)
                return .init(score: loudDB(s) - loudDB(pre), seconds: t)
            }
            guard let t = MusicEffectPicking.choose(candidates, avoiding: used, apart: 1, turn: variant) else {
                return nil
            }
            let ratio = (variant / 2) % 2 == 0 ? 1.0 : 2.0
            let y = fade(repitch(segment(parts.rest, at: t, length: 0.2 * ratio, rate: rate), ratio),
                         fadeOutShare: 0.8, curve: 2.5, rate: rate)
            return Cut(sound: y, from: t, said: String(format: "a pluck of the song's own chords at %.2f s", t)
                       + (ratio == 2 ? ", an octave up" : ""))
        }
        func drum() -> Cut? {
            let candidates = onsets(parts.drums, rate: rate, gap: 0.08).compactMap { t -> MusicEffectPicking.Candidate? in
                let s = segment(parts.drums, at: t, length: 0.09, rate: rate)
                guard s[0].count >= Int(0.08 * rate) else { return nil }
                let pre = segment(parts.drums, at: max(0, t - 0.04), length: 0.035, rate: rate)
                return .init(score: topShareDB(s, rate: rate, cut: 3_000) + 0.5 * (loudDB(s) - loudDB(pre)),
                             seconds: t)
            }
            guard let t = MusicEffectPicking.choose(candidates, avoiding: used, apart: 1, turn: variant) else {
                return nil
            }
            let semitones = random.uniform(-2, 2)
            let y = fade(repitch(segment(parts.drums, at: t, length: 0.09, rate: rate), pow(2, semitones / 12)),
                         fadeOutShare: 0.6, curve: 3, rate: rate)
            return Cut(sound: y, from: t, said: String(format: "a drum hit of the song at %.2f s, %+.1f semitones",
                                                       t, semitones))
        }
        let first = variant % 2 == 0 ? pluck() : drum()
        if let first { return first }
        if let other = variant % 2 == 0 ? drum() : pluck() { return other }
        // A song with no clear attack at all: its first fifth of a second.
        return Cut(sound: fade(segment(parts.rest, at: 0, length: 0.2, rate: rate), fadeOutShare: 0.8, curve: 2.5,
                               rate: rate), from: 0, said: "the song's own opening")
    }

    static func whoosh(_ parts: Parts, variant: Int, used: [Double], moment: Double, lengthMS: Int?,
                       random: inout Seeded) -> Cut {
        let rate = parts.rate
        let length = lengthMS.map { min(max(Double($0) / 1000, 0.25), 2.0) } ?? random.uniform(0.5, 0.85)
        let starts = sustained(parts.rest, length: 0.9, rate: rate)
        let from = MusicEffectPicking.choose(starts, avoiding: used, apart: 0.9, turn: variant) ?? max(0, moment - 1)
        var y = segment(parts.rest, at: from, length: length, rate: rate).map { Array($0.reversed()) }
        let up = variant % 2 == 0
        let swept = up ? sweep(y, from: 400, to: 5_000, width: 3, rate: rate)
                       : sweep(y, from: 4_000, to: 500, width: 3, rate: rate)
        y = zip(swept, y).map { s, d in zip(s, d).map { $0 + 0.35 * $1 } }
        let n = y[0].count
        let crest = 0.8
        for i in 0..<n {
            let t = Double(i) / Double(max(1, n - 1))
            let e = t < crest ? pow(t / crest, 2) : pow(max(0, 1 - (t - crest) / (1 - crest)), 1.5)
            y[0][i] *= Float(e)
            y[1][i] *= Float(e)
        }
        return Cut(sound: fade(y, fadeOutShare: 0.05, curve: 3, rate: rate), from: from,
                   said: String(format: "the song's own pads at %.2f s, reversed, swept %@", from, up ? "up" : "down"))
    }

    static func riser(_ parts: Parts, variant: Int, moment: Double) -> Cut {
        let rate = parts.rate
        let length = [2.0, 1.6, 2.4, 1.8][variant % 4]
        let from = moment + 0.02 + 0.47 * Double((variant / 2) % 3)
        let mix = zip(parts.rest, parts.drums).map { r, d in zip(r, d).map { $0 + 0.3 * $1 } }
        var y = segment(mix, at: from, length: length, rate: rate).map { Array($0.reversed()) }
        y = sweep(y, from: 300, to: 6_000, width: 2.5 + 0.5 * Double(variant % 2), rate: rate)
        let n = y[0].count
        let tail = min(n, Int(0.01 * rate))
        for i in 0..<n {
            var e = Float(pow(Double(i) / Double(max(1, n - 1)), 2.2))
            if i >= n - tail { e *= Float(n - 1 - i) / Float(max(1, tail)) }
            y[0][i] *= e
            y[1][i] *= e
        }
        return Cut(sound: y, from: from, said: String(format: "the song's own chord at %.2f s, reversed into a swell of %.1f s",
                                                      from, length))
    }

    static func hit(_ parts: Parts, variant: Int, used: [Double], moment: Double) -> Cut {
        let rate = parts.rate
        let low = zip(parts.drums, parts.bass).map { d, b in zip(d, b).map { $0 + $1 } }
        let attacks = onsets(parts.drums, rate: rate, gap: 0.1)
        // The attack on the moment leads where there is one; then the strongest.
        var candidates = attacks.map { t in
            MusicEffectPicking.Candidate(score: loudDB(segment(low, at: t, length: 0.2, rate: rate)), seconds: t)
        }
        if let near = attacks.min(by: { abs($0 - moment) < abs($1 - moment) }), abs(near - moment) < 0.15 {
            candidates.append(.init(score: .infinity, seconds: near))
        }
        let at = MusicEffectPicking.choose(candidates, avoiding: used, apart: 0.5, turn: variant) ?? moment
        let down = repitch(segment(low, at: at, length: 0.5, rate: rate), 0.5)
        let ringLength = [2.5, 2.0, 3.0, 2.2][variant % 4]
        let decay = [3.0, 4.0, 2.5, 3.5][variant % 4]
        var ring = segment(parts.rest, at: at, length: ringLength, rate: rate)
        let n = ring[0].count
        for i in 0..<n {
            let e = Float(exp(-Double(i) / Double(max(1, n)) * decay))
            ring[0][i] *= e
            ring[1][i] *= e
        }
        let lowPart = normalized(down, to: 0.6), ringPart = normalized(ring, to: 0.45)
        let length = max(lowPart[0].count, n)
        var y = [[Float]](repeating: [Float](repeating: 0, count: length), count: 2)
        for c in 0..<2 {
            for i in 0..<lowPart[c].count { y[c][i] += lowPart[c][i] }
            for i in 0..<n { y[c][i] += ringPart[c][i] }
        }
        return Cut(sound: fade(y, fadeOutShare: 0.3, curve: 2, rate: rate), from: at,
                   said: String(format: "the song's own attack at %.2f s: its drums and bass an octave down under its chord ringing out", at))
    }

    // MARK: Finding moments

    /// The clear attacks in `y`, in seconds.
    static func onsets(_ y: [[Float]], rate: Double, gap: Double) -> [Double] {
        let block = max(1, Int(0.005 * rate))
        let n = y[0].count
        var db: [Double] = []
        db.reserveCapacity(n / block + 1)
        var i = 0
        while i < n {
            let end = min(n, i + block)
            var e = 0.0
            for j in i..<end {
                let m = Double(y[0][j] + y[1][j]) / 2
                e += m * m
            }
            db.append(10 * log10(e / Double(block) + 1e-12))
            i = end
        }
        let gapBlocks = max(1, Int((gap / 0.005).rounded()))
        return MusicEffectPicking.onsets(blockDB: db, minimumGapBlocks: gapBlocks)
            .map { Double($0 * block) / rate }
    }

    /// Starts of the loudest, steadiest stretches of `length` (the pads).
    static func sustained(_ y: [[Float]], length: Double, rate: Double) -> [MusicEffectPicking.Candidate] {
        let total = Double(y[0].count) / rate
        var out: [MusicEffectPicking.Candidate] = []
        var s = 0.25
        while s + length < total - 0.25 {
            let seg = segment(y, at: s, length: length, rate: rate)
            var tenths: [Double] = []
            var k = 0.0
            while k + 0.1 <= length {
                let a = Int(k * rate), b = min(seg[0].count, Int((k + 0.1) * rate))
                if b > a { tenths.append(loudDB(seg.map { Array($0[a..<b]) })) }
                k += 0.1
            }
            let mean = tenths.reduce(0, +) / Double(max(1, tenths.count))
            let spread = sqrt(tenths.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(1, tenths.count)))
            out.append(.init(score: loudDB(seg) - 0.5 * spread, seconds: s))
            s += 0.25
        }
        return out
    }

    // MARK: Small pieces

    static func segment(_ y: [[Float]], at t: Double, length: Double, rate: Double) -> [[Float]] {
        let a = max(0, Int(t * rate) - Int(0.003 * rate))
        let b = min(y[0].count, a + Int(length * rate))
        guard b > a else { return [[], []] }
        return y.map { Array($0[a..<b]) }
    }

    static func fade(_ y: [[Float]], fadeIn: Double = 0.003, fadeOutShare: Double, curve: Double,
                     rate: Double) -> [[Float]] {
        var y = y
        let n = y[0].count
        guard n > 1 else { return y }
        let i = min(n, max(1, Int(fadeIn * rate)))
        let o = min(n, max(1, Int(fadeOutShare * Double(n))))
        for c in y.indices {
            for k in 0..<i { y[c][k] *= Float(k) / Float(i) }
            for k in 0..<o {
                let share = 1 - Double(k) / Double(max(1, o - 1))
                y[c][n - o + k] *= Float(pow(share, curve))
            }
        }
        return y
    }

    /// Played `ratio` times faster: higher by that ratio, and shorter.
    static func repitch(_ y: [[Float]], _ ratio: Double) -> [[Float]] {
        let n = y[0].count
        let m = max(2, Int(Double(n) / ratio))
        return y.map { channel in
            (0..<m).map { k in
                let x = Double(k) * ratio
                let i = Int(x)
                guard i + 1 < n else { return channel[min(max(0, i), n - 1)] }
                let f = Float(x - Double(i))
                return channel[i] * (1 - f) + channel[i + 1] * f
            }
        }
    }

    static func loudDB(_ y: [[Float]]) -> Double {
        let n = y.first?.count ?? 0
        guard n > 0 else { return -120 }
        var total = 0.0
        for channel in y { total += Double(vDSP.sumOfSquares(channel)) }
        return 10 * log10(total / Double(n * y.count) + 1e-12)
    }

    static func normalized(_ y: [[Float]], to level: Float) -> [[Float]] {
        let loudest = y.map { vDSP.maximumMagnitude($0) }.max() ?? 0
        guard loudest > 0 else { return y }
        return y.map { vDSP.multiply(level / loudest, $0) }
    }

    // MARK: Tone and room

    /// The six bands the music chain masters by (`master.BANDS`).
    static let bands: [(low: Double, high: Double)] = [(20, 60), (60, 250), (250, 1_000), (1_000, 4_000),
                                                       (4_000, 8_000), (8_000, 16_000)]

    /// Each band's share of the energy, in dB.
    static func bandShares(_ y: [[Float]], rate: Double) -> [Double] {
        let mono = monoWindowed(y)
        guard !mono.isEmpty else { return bands.map { _ in -120 } }
        let power = Spectrum.power(mono)
        let step = rate / Double((power.count - 1) * 2)
        let total = power.reduce(0, +) + 1e-20
        return bands.map { band in
            var sum = 0.0
            for (k, p) in power.enumerated() where Double(k) * step >= band.low && Double(k) * step < band.high {
                sum += p
            }
            return 10 * log10(sum / total + 1e-12)
        }
    }

    /// Each band moved half way toward the music's balance: at most 6 dB
    /// down and 3 up, and a band the effect does not play is left alone.
    static func voiced(_ y: [[Float]], toward music: [[Float]], rate: Double) -> [[Float]] {
        let e = bandShares(y, rate: rate), m = bandShares(music, rate: rate)
        let gains = zip(e, m).map { e, m in e < -40 ? 0 : min(max(0.5 * (m - e), -6), 3) }
        let centres = bands.map { log(sqrt($0.low * $0.high)) }
        return filtered(y, rate: rate) { f in
            let x = log(max(f, 1))
            let g: Double
            if x <= centres[0] {
                g = gains[0]
            } else if x >= centres[centres.count - 1] {
                g = gains[gains.count - 1]
            } else {
                let k = centres.lastIndex { $0 <= x } ?? 0
                let share = (x - centres[k]) / (centres[k + 1] - centres[k])
                g = gains[k] + (gains[k + 1] - gains[k]) * share
            }
            return pow(10, g / 20)
        }
    }

    /// A shelf `dB` deep from 2 kHz to 4 kHz and above.
    static func shelf(_ y: [[Float]], dB: Double, at: Double = 4_000, rate: Double) -> [[Float]] {
        filtered(y, rate: rate) { f in
            pow(10, dB * min(max(log2(max(f, 1) / (at / 2)), 0), 1) / 20)
        }
    }

    /// One short room for every effect: decorrelated noise falling 60 dB
    /// over `roomDecaySeconds`, 20 ms late, its lows and top taken off, 20
    /// dB under. The effect gains a tail as long as the room.
    static func room(_ y: [[Float]], rate: Double) -> [[Float]] {
        let tail = Int((roomDecaySeconds + 0.05) * rate)
        let dry = y.map { $0 + [Float](repeating: 0, count: tail) }
        let n = dry[0].count
        let irLength = Int(roomDecaySeconds * rate)
        let late = Int(0.02 * rate)
        var noise = Seeded(seed: 7)
        let size = Spectrum.size(atLeast: n + irLength + late)
        let wet: [[Float]] = dry.map { channel in
            var ir = [Float](repeating: 0, count: irLength + late)
            for i in 0..<irLength {
                ir[late + i] = Float(noise.gaussian() * exp(-6.9 * Double(i) / rate / roomDecaySeconds))
            }
            let x = Spectrum(channel, size: size), h = Spectrum(ir, size: size)
            let shaped = x.times(h).shaped(rate: rate) { f in
                let f = max(f, 1e-3)
                return 1 / sqrt(1 + pow(300 / f, 4)) / sqrt(1 + pow(f / 7_000, 4))
            }
            return Array(shaped.signal().prefix(n))
        }
        let rms = { (z: [[Float]]) -> Float in sqrt(Float(pow(10, loudDB(z) / 10))) }
        let scale = rms(dry) / max(rms(wet), 1e-9) * Float(pow(10, roomLevelDB / 20))
        return zip(dry, wet).map { d, w in vDSP.add(d, vDSP.multiply(scale, w)) }
    }

    /// A band `width` octaves wide moving from `from` to `to` Hz across `y`.
    static func sweep(_ y: [[Float]], from low: Double, to high: Double, width: Double, rate: Double) -> [[Float]] {
        let n = y[0].count
        let bins = ShortTime.bins
        let step = rate / Double(ShortTime.size)
        let octaveOf: [Double] = (0..<bins).map { log2(max(Double($0) * step, 1)) }
        return y.map { channel in
            var spectra = ShortTime.forward(channel)
            let count = spectra.frames
            var mask = [Float](repeating: 0, count: count * bins)
            for f in 0..<count {
                let share = count > 1 ? Double(f) / Double(count - 1) : 0
                let centre = log2(low) + (log2(high) - log2(low)) * share
                for k in 0..<bins {
                    let o = (octaveOf[k] - centre) / (width / 2)
                    mask[f * bins + k] = Float(exp(-0.5 * o * o))
                }
            }
            spectra.scale(by: mask)
            return ShortTime.inverse(spectra, length: n)
        }
    }

    /// How much more of its energy sits above `cut` (dB of the whole).
    static func topShareDB(_ y: [[Float]], rate: Double, cut: Double = 4_000) -> Double {
        let mono = monoWindowed(y)
        guard !mono.isEmpty, mono.contains(where: { $0 != 0 }) else { return -60 }
        let power = Spectrum.power(mono)
        let step = rate / Double((power.count - 1) * 2)
        let total = power.reduce(0, +)
        let top = power.enumerated().reduce(0.0) { Double($1.offset) * step >= cut ? $0 + $1.element : $0 }
        return 10 * log10(max(top / max(total, 1e-20), 1e-12))
    }

    static func monoWindowed(_ y: [[Float]]) -> [Float] {
        let n = y.first?.count ?? 0
        guard n > 1 else { return [] }
        let mono = vDSP.multiply(0.5, vDSP.add(y[0], y.count > 1 ? y[1] : y[0]))
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        return vDSP.multiply(mono, window)
    }

    /// `y` through a zero phase filter whose gain at each frequency is `gain`.
    static func filtered(_ y: [[Float]], rate: Double, gain: (Double) -> Double) -> [[Float]] {
        let n = y[0].count
        let size = Spectrum.size(atLeast: n)
        return y.map { Array(Spectrum($0, size: size).shaped(rate: rate, gain).signal().prefix(n)) }
    }

    // MARK: Wav

    /// The effect as a 16 bit stereo WAV file.
    public static func wav(_ made: Made) -> Data {
        let frames = made.channels.first?.count ?? 0
        let rate = UInt32(made.sampleRate.rounded())
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(frames * 4)
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(2))
        append(rate)
        append(rate * 4)
        append(UInt16(4))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(bytes)
        data.reserveCapacity(data.count + frames * 4)
        for i in 0..<frames {
            for c in 0..<2 {
                let sample = made.channels[min(c, made.channels.count - 1)][i]
                append(Int16((max(-1, min(1, sample)) * Float(Int16.max)).rounded()))
            }
        }
        return data
    }
}

// MARK: - The song in parts

extension MusicEffectMaker {

    /// The song split into its drums (what clicks across frequency), its bass
    /// (what holds under about 150 Hz) and the rest, by the soft median split
    /// the music chain uses (`Scripts/music-model/shape.py`).
    struct Parts {
        let rate: Double
        let drums: [[Float]]
        let bass: [[Float]]
        let rest: [[Float]]

        init(split song: [[Float]], rate: Double) {
            self.rate = rate
            let n = song[0].count
            let left = ShortTime.forward(song[0]), right = ShortTime.forward(song[1])
            let bins = ShortTime.bins
            let step = rate / Double(ShortTime.size)
            // The mid's magnitude, frames by bins.
            let midRe = vDSP.multiply(0.5, vDSP.add(left.real, right.real))
            let midIm = vDSP.multiply(0.5, vDSP.add(left.imaginary, right.imaginary))
            let mid = vForce.sqrt(vDSP.add(vDSP.square(midRe), vDSP.square(midIm)))
            let percussive = Self.percussiveMask(mid, frames: left.frames, bins: bins, binHz: step)
            let lowOfBin: [Float] = (0..<bins).map { k in
                let f = max(Double(k) * step, 1)
                return Float(min(max((log(180) - log(f)) / (log(180) - log(110)), 0), 1))
            }
            let low = [Float]((0..<left.frames).map { _ in lowOfBin }.joined())
            let held = vDSP.add(1, vDSP.multiply(-1, percussive))     // 1 - p
            let bassShare = vDSP.multiply(held, low)
            let restShare = vDSP.subtract(held, bassShare)
            func masked(_ spectra: ShortTime.Spectra, _ share: [Float]) -> [Float] {
                var out = spectra
                out.scale(by: share)
                return ShortTime.inverse(out, length: n)
            }
            drums = [left, right].map { masked($0, percussive) }
            bass = [left, right].map { masked($0, bassShare) }
            rest = [left, right].map { masked($0, restShare) }
        }

        /// The share of each bin that is drums: a median of 17 across time
        /// is what holds, a median of 17 across frequency is what clicks.
        /// Bins above 2 kHz are pooled in fours first, as the chain does.
        static func percussiveMask(_ mid: [Float], frames: Int, bins: Int, binHz: Double) -> [Float] {
            guard frames > 0 else { return [] }
            let cut = min(bins, Int((2_000 / binHz).rounded(.up)))
            let pooledTop = (bins - cut) / 4
            let width = cut + pooledTop + (bins - cut - pooledTop * 4)
            // The column of the pooled grid each real bin reads.
            let column: [Int] = (0..<bins).map { k in
                if k < cut { return k }
                let p = (k - cut) / 4
                return p < pooledTop ? cut + p : cut + pooledTop + (k - cut - pooledTop * 4)
            }
            var counts = [Float](repeating: 0, count: width)
            for k in 0..<bins { counts[column[k]] += 1 }
            var pooled = [Float](repeating: 0, count: frames * width)
            var mask = [Float](repeating: 0, count: frames * bins)
            pooled.withUnsafeMutableBufferPointer { pooled in
                mid.withUnsafeBufferPointer { mid in
                    for f in 0..<frames {
                        for k in 0..<bins { pooled[f * width + column[k]] += mid[f * bins + k] }
                        for c in 0..<width { pooled[f * width + c] /= max(1, counts[c]) }
                    }
                }
                var small = [Float](repeating: 0, count: frames * width)
                small.withUnsafeMutableBufferPointer { small in
                    var window = [Float](repeating: 0, count: 17)
                    window.withUnsafeMutableBufferPointer { window in
                        for f in 0..<frames {
                            for c in 0..<width {
                                for j in 0..<17 {
                                    window[j] = pooled[min(max(f + j - 8, 0), frames - 1) * width + c]
                                }
                                let held = median17(window)
                                for j in 0..<17 {
                                    window[j] = pooled[f * width + min(max(c + j - 8, 0), width - 1)]
                                }
                                let clicked = median17(window)
                                small[f * width + c] = clicked * clicked / max(held * held + clicked * clicked, 1e-12)
                            }
                        }
                    }
                    mask.withUnsafeMutableBufferPointer { mask in
                        for f in 0..<frames {
                            for k in 0..<bins { mask[f * bins + k] = small[f * width + column[k]] }
                        }
                    }
                }
            }
            return mask
        }

        static func median17(_ values: UnsafeMutableBufferPointer<Float>) -> Float {
            // Insertion sort: seventeen numbers, cheaper than anything clever.
            for i in 1..<17 {
                let v = values[i]
                var j = i - 1
                while j >= 0, values[j] > v {
                    values[j + 1] = values[j]
                    j -= 1
                }
                values[j + 1] = v
            }
            return values[8]
        }
    }
}

// MARK: - Transforms

/// A whole signal's spectrum, for filtering and convolving at once.
struct Spectrum {
    var real: [Float]
    var imaginary: [Float]
    let size: Int

    static func size(atLeast n: Int) -> Int {
        var size = 2
        while size < n { size <<= 1 }
        return size
    }

    init(_ signal: [Float], size: Int) {
        self.size = size
        var padded = [Float](repeating: 0, count: size)
        for i in 0..<min(size, signal.count) { padded[i] = signal[i] }
        (real, imaginary) = RealFFT.forward(padded)
    }

    private init(real: [Float], imaginary: [Float], size: Int) {
        self.real = real
        self.imaginary = imaginary
        self.size = size
    }

    func times(_ other: Spectrum) -> Spectrum {
        var re = real, im = imaginary
        for k in re.indices {
            re[k] = real[k] * other.real[k] - imaginary[k] * other.imaginary[k]
            im[k] = real[k] * other.imaginary[k] + imaginary[k] * other.real[k]
        }
        return Spectrum(real: re, imaginary: im, size: size)
    }

    func shaped(rate: Double, _ gain: (Double) -> Double) -> Spectrum {
        var re = real, im = imaginary
        let step = rate / Double(size)
        for k in re.indices {
            let g = Float(gain(Double(k) * step))
            re[k] *= g
            im[k] *= g
        }
        return Spectrum(real: re, imaginary: im, size: size)
    }

    func signal() -> [Float] { RealFFT.inverse(real: real, imaginary: imaginary, size: size) }

    /// The power in each bin of `signal`, zero padded to a power of two.
    static func power(_ signal: [Float]) -> [Double] {
        let s = Spectrum(signal, size: size(atLeast: signal.count))
        return zip(s.real, s.imaginary).map { Double($0 * $0 + $1 * $1) }
    }
}

/// A real signal's transform and back, through vDSP: `size / 2 + 1` bins of
/// the true DFT (DC first, Nyquist last).
///
/// `@unchecked Sendable`: the setup is made once and only read after, and
/// vDSP allows one setup to be used by several transforms at once.
final class RealFFT: @unchecked Sendable {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup?

    init(size: Int) {
        self.size = size
        log2n = vDSP_Length(log2(Double(size)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    }

    deinit { if let setup { vDSP_destroy_fftsetup(setup) } }

    /// The one every short time frame uses.
    static let frames = RealFFT(size: ShortTime.size)

    static func forward(_ signal: [Float]) -> (real: [Float], imaginary: [Float]) {
        (signal.count == ShortTime.size ? frames : RealFFT(size: signal.count)).forward(signal)
    }

    static func inverse(real: [Float], imaginary: [Float], size n: Int) -> [Float] {
        (n == ShortTime.size ? frames : RealFFT(size: n)).inverse(real: real, imaginary: imaginary)
    }

    func forward(_ signal: [Float]) -> (real: [Float], imaginary: [Float]) {
        let half = size / 2
        var real = [Float](repeating: 0, count: half + 1), imaginary = [Float](repeating: 0, count: half + 1)
        guard let setup, signal.count == size else { return (real, imaginary) }
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                guard let r = rp.baseAddress, let i = ip.baseAddress else { return }
                var split = DSPSplitComplex(realp: r, imagp: i)
                signal.withUnsafeBufferPointer { sp in
                    sp.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }
        // vDSP's real transform is twice the true one, and packs Nyquist
        // into the first imaginary.
        real[0] = re[0] / 2
        real[half] = im[0] / 2
        for k in 1..<half {
            real[k] = re[k] / 2
            imaginary[k] = im[k] / 2
        }
        return (real, imaginary)
    }

    func inverse(real: [Float], imaginary: [Float]) -> [Float] {
        let half = size / 2
        var out = [Float](repeating: 0, count: size)
        guard let setup, real.count == half + 1, imaginary.count == half + 1 else { return out }
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        re[0] = real[0]
        im[0] = real[half]
        for k in 1..<half {
            re[k] = real[k]
            im[k] = imaginary[k]
        }
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                guard let r = rp.baseAddress, let i = ip.baseAddress else { return }
                var split = DSPSplitComplex(realp: r, imagp: i)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                out.withUnsafeMutableBufferPointer { op in
                    op.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                        vDSP_ztoc(&split, 1, complex, 2, vDSP_Length(half))
                    }
                }
            }
        }
        // The packed inverse gives back n times the signal.
        return vDSP.multiply(1 / Float(size), out)
    }
}

/// The short time transform the music chain splits by: 2048 point Hann
/// frames every 512 samples, centred, put back by overlap and add.
enum ShortTime {
    static let size = 2_048
    static let hop = 512
    static let bins = size / 2 + 1

    /// Every frame's bins, frame after frame.
    struct Spectra {
        let frames: Int
        var real: [Float]
        var imaginary: [Float]

        mutating func scale(by share: [Float]) {
            real = vDSP.multiply(real, share)
            imaginary = vDSP.multiply(imaginary, share)
        }
    }

    static let window: [Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size))) }

    static func forward(_ x: [Float]) -> Spectra {
        let pad = size / 2
        let padded = [Float](repeating: 0, count: pad) + x + [Float](repeating: 0, count: pad + size)
        let count = 1 + x.count / hop
        var real = [Float](), imaginary = [Float]()
        real.reserveCapacity(count * bins)
        imaginary.reserveCapacity(count * bins)
        for f in 0..<count {
            let frame = vDSP.multiply(padded[(f * hop)..<(f * hop + size)], window)
            let (re, im) = RealFFT.frames.forward(frame)
            real += re
            imaginary += im
        }
        return Spectra(frames: count, real: real, imaginary: imaginary)
    }

    static func inverse(_ spectra: Spectra, length: Int) -> [Float] {
        let pad = size / 2
        var out = [Float](repeating: 0, count: spectra.frames * hop + size)
        var norm = [Float](repeating: 0, count: out.count)
        let squared = vDSP.square(window)
        for f in 0..<spectra.frames {
            let range = (f * bins)..<((f + 1) * bins)
            let back = vDSP.multiply(RealFFT.frames.inverse(real: Array(spectra.real[range]),
                                                            imaginary: Array(spectra.imaginary[range])), window)
            let at = f * hop
            out.withUnsafeMutableBufferPointer { out in
                norm.withUnsafeMutableBufferPointer { norm in
                    for i in 0..<size {
                        out[at + i] += back[i]
                        norm[at + i] += squared[i]
                    }
                }
            }
        }
        let start = min(pad, out.count), end = min(out.count, pad + length)
        var result = vDSP.divide(Array(out[start..<end]), vDSP.clip(Array(norm[start..<end]), to: 1e-8...Float.greatestFiniteMagnitude))
        if result.count < length { result += [Float](repeating: 0, count: length - result.count) }
        return result
    }
}

/// Numbers from a seed: the same request makes the same effect.
struct Seeded {
    var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    /// From `low` up to `high`.
    mutating func uniform(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * Double(next() >> 11) / Double(1 << 53)
    }

    /// From a normal spread, mean 0, deviation 1.
    mutating func gaussian() -> Double {
        let u = max(uniform(0, 1), 1e-12), v = uniform(0, 1)
        return sqrt(-2 * log(u)) * cos(2 * .pi * v)
    }
}
