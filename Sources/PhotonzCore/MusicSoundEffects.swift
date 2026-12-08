import Foundation

// Sound effects cut from the video's own music (task
// `sound-effects-made-from-the-video-s-own-music-a`, the method proven in
// `Scripts/reel-sfx/` on the Edge ad, 2026-11-30).
//
// A tap, whoosh, riser or hit laid on a video is cut from the music already
// on its timeline: a pluck or drum hit of it, its pads reversed and swept,
// the chord it plays at the moment reversed into a swell, its own downbeat an
// octave down. So it is in the song's key and sound, and never a bare
// synthesised beep or noise that jumps out (the user, 2026-11-30:
// "repetitive, don't really fit, don't sound like the medium, too jarring").
//
// This file is the pure half: which kinds there are and where each lands,
// what the song is doing at a moment, which moment of the song to cut from,
// how loud to set the result against the music, and the track it goes on.
// The cutting is `PhotonzMedia/MusicEffectMaker.swift`.

/// The four effects an editor reaches for.
public enum MusicEffectKind: String, CaseIterable, Codable, Sendable, Identifiable {
    /// A pluck or drum hit of the song: a press, a send, a small thing landing.
    case tap
    /// The song's pads reversed and swept: something passing, a cut.
    case whoosh
    /// The chord playing at the moment, reversed into a swell that ends on it.
    case riser
    /// The song's own downbeat an octave down, its chord ringing out.
    case hit

    public var id: String { rawValue }

    /// What the menu calls it.
    public var title: String {
        switch self {
        case .tap: "Tap"
        case .whoosh: "Whoosh"
        case .riser: "Riser"
        case .hit: "Hit"
        }
    }

    /// Where on the effect the moment it is laid at falls.
    public enum Landing: Sendable, Hashable {
        /// Its first sound is on the moment.
        case start
        /// Its loudest instant is on the moment: a whoosh onto a cut.
        case peak
        /// It ends on the moment: a riser into a hit.
        case end
    }

    public var landing: Landing {
        switch self {
        case .tap, .hit: .start
        case .whoosh: .peak
        case .riser: .end
        }
    }

    /// Its loudest 400 ms against the music's same 400 ms, in dB: a tap
    /// sits under the song, a hit just over it (`Scripts/reel-sfx/README.md`,
    /// rule 4).
    public var overDB: Double {
        switch self {
        case .tap: -5
        case .whoosh: -4
        case .riser: 0
        case .hit: 2
        }
    }

    /// A kind from the words an agent or a person might use for it.
    public init?(said words: String) {
        let word = words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch word {
        case "tap", "click", "tick", "pluck", "pop": self = .tap
        case "whoosh", "swoosh", "swish", "woosh": self = .whoosh
        case "riser", "rise", "swell", "build", "reverse swell": self = .riser
        case "hit", "impact", "boom", "downbeat", "slam": self = .hit
        default: return nil
        }
    }
}

/// Set on a sound that was cut from the music: what it is and where in the
/// song it came from, so the next one is cut from somewhere else.
public struct MusicEffectLink: Hashable, Codable, Sendable {
    public var kind: MusicEffectKind
    /// The song's file (its `SoundRef` id).
    public var music: UUID
    /// Where in the song's file its material came from.
    public var sourceMS: Int
    /// The moment it was laid at, on the video's clock.
    public var landsAtMS: Int
    /// How many of its kind had been cut from this song before it.
    public var variant: Int

    public init(kind: MusicEffectKind, music: UUID, sourceMS: Int, landsAtMS: Int, variant: Int = 0) {
        self.kind = kind
        self.music = music
        self.sourceMS = sourceMS
        self.landsAtMS = landsAtMS
        self.variant = variant
    }

    /// The track the effects go on, under the music.
    public static let trackName = "Sound Effects"
}

/// The song as it is heard at one moment of a video.
public struct MusicHeard: Hashable, Sendable {
    /// The song's file.
    public var sound: SoundRef
    /// Where in the file the moment is.
    public var sourceMS: Int
    /// How loud it plays there, fader, level line and gain together.
    public var gainDB: Double
    /// How fast the file is read there (1 is as recorded).
    public var speed: Double
    /// The moment is before or after the song plays; `sourceMS` is the
    /// nearest moment of it that does.
    public var isOutside: Bool
}

extension PhotonzDocument {

    /// What the song on `musicLayer` is doing at `ms`: which bit of its file
    /// is heard and how loud. Where the song is not playing at `ms`, the
    /// nearest moment of it that is. Nil when it is never heard.
    public func musicHeard(atMS ms: Int, musicLayer: UUID) -> MusicHeard? {
        guard let layer = layer(id: musicLayer), let sound = layer.sound else { return nil }
        let pieces = audioMix().filter { $0.layerID == musicLayer && $0.voice == 0 && $0.stems == nil }
        // A song playing as its stems is read off its pieces' timing alone.
        let timing = pieces.isEmpty
            ? audioMix().filter { $0.layerID == musicLayer && $0.voice == 0 } : pieces
        guard !timing.isEmpty else { return nil }
        let inside = timing.first { $0.contains(ms: ms) }
        let segment = inside ?? timing.min { distance(ms, $0) < distance(ms, $1) }
        guard let segment else { return nil }
        let at = min(max(ms, segment.startMS), segment.endMS - 1)
        let speed = Double(segment.speedPercent) / 100
        let offset = Int((Double(at - segment.startMS) * speed).rounded())
        let gain = max(segment.gain(atMS: at), 1e-6)
        return MusicHeard(sound: sound, sourceMS: segment.sourceInMS + offset,
                          gainDB: 20 * log10(gain), speed: speed, isOutside: inside == nil)
    }

    private func distance(_ ms: Int, _ segment: AudioMixSegment) -> Int {
        ms < segment.startMS ? segment.startMS - ms : max(0, ms - segment.endMS + 1)
    }

    /// Every effect cut from one song.
    public func musicEffectLinks(music: UUID) -> [MusicEffectLink] {
        allLayers.compactMap(\.musicEffect).filter { $0.music == music }
    }

    /// How many of `kind` were already cut from the song: the next one is
    /// this variant.
    public func musicEffectVariant(_ kind: MusicEffectKind, music: UUID) -> Int {
        musicEffectLinks(music: music).filter { $0.kind == kind }.count
    }

    /// Where in the song every effect cut from it came from.
    public func musicEffectSourcesMS(music: UUID) -> [Int] {
        musicEffectLinks(music: music).map(\.sourceMS)
    }

    /// Lay an effect so the moment it is for (`link.landsAtMS`) falls `landMS`
    /// into it, on a Sound Effects track (a new one where none has room),
    /// with `clipGainDB` as its gain so it sits at its level against the
    /// music. An effect that would start before the video does loses its
    /// head, never its landing. Answers the new layer.
    @discardableResult
    public mutating func placeMusicEffect(_ sound: SoundRef, link: MusicEffectLink, landMS: Int,
                                          clipGainDB: Double) -> UUID? {
        let length = max(LayerTime.shortestMS, sound.durationMS)
        let start = link.landsAtMS - max(0, landMS)
        let head = max(0, -start)
        guard head < length else { return nil }
        let time = LayerTime(inMS: max(0, start), outMS: start + length,
                             sourceInMS: head, sourceLengthMS: sound.durationMS)
        var layer = Layer.sound(sound, name: link.kind.title, time: time)
        layer.musicEffect = link
        layer.soundLevel = AudioLevel(clipGainDB: clipGainDB)
        // On its track from the start, so no track of its own is made and
        // left empty on the way.
        layer.trackID = effectsTrack(for: time.inMS..<max(time.inMS + 1, time.outMS))
        let id = layer.id
        addLayer(layer)
        restackByTracks()
        if let written = durationMS, written < time.outMS { durationMS = time.outMS }
        return id
    }

    /// The first Sound Effects track with nothing on it over `span`, or a
    /// new one under the rest.
    private mutating func effectsTrack(for span: Range<Int>) -> UUID {
        materializeTracks()
        let layout = trackLayout()
        let free = timelineTracks.first { track in
            track.kind == .audio && track.attachedTo == nil && !track.isLocked
                && track.name.hasPrefix(MusicEffectLink.trackName)
                && (layout.clips[track.id] ?? []).allSatisfy { id in
                    guard let other = layer(id: id) else { return true }
                    return !clipSpan(other, movedTo: nil).overlaps(span)
                }
        }
        return free?.id ?? addTrack(.audio, named: MusicEffectLink.trackName)
    }
}

/// Choosing the moment of the song an effect is cut from.
public enum MusicEffectPicking {

    /// A moment that could be cut from, and how good it would be.
    public struct Candidate: Hashable, Sendable {
        public var score: Double
        public var seconds: Double

        public init(score: Double, seconds: Double) {
            self.score = score
            self.seconds = seconds
        }
    }

    /// The clear attacks in an envelope of short blocks (their power in dB):
    /// a block 9 dB over the mean of the 8 before it, no quieter than the
    /// next, within 40 dB of the loudest, at least `minimumGapBlocks` after
    /// the last one found. Answers block indices.
    public static func onsets(blockDB: [Double], minimumGapBlocks: Int) -> [Int] {
        guard blockDB.count > 9, let loudest = blockDB.max() else { return [] }
        var found: [Int] = []
        var before = blockDB[0..<8].reduce(0, +)
        for i in 8..<(blockDB.count - 1) {
            let mean = before / 8
            if blockDB[i] - mean > 9, blockDB[i] >= blockDB[i + 1] - 1, blockDB[i] > loudest - 40,
               found.last.map({ i - $0 >= minimumGapBlocks }) ?? true {
                found.append(i)
            }
            before += blockDB[i] - blockDB[i - 8]
        }
        return found
    }

    /// The best candidate at least `apart` seconds from every moment
    /// already used. Where every one has been used, the `turn`th best, so
    /// the next effect is still a different moment from the last.
    public static func choose(_ candidates: [Candidate], avoiding used: [Double], apart: Double,
                              turn: Int = 0) -> Double? {
        let ranked = candidates.sorted { ($0.score, -$0.seconds) > ($1.score, -$1.seconds) }
        if let fresh = ranked.first(where: { c in used.allSatisfy { abs($0 - c.seconds) >= apart } }) {
            return fresh.seconds
        }
        guard !ranked.isEmpty else { return nil }
        return ranked[max(0, turn) % ranked.count].seconds
    }
}

/// Setting an effect's level against the music, the way the reel method
/// measures it: both K-weighted (BS.1770), in the effect's loudest 400 ms.
public enum MusicEffectLevel {

    public struct Reading: Hashable, Sendable {
        public var effectLUFS: Double
        public var musicLUFS: Double
        /// Where the loudest window starts, in frames.
        public var startFrame: Int
    }

    public static let windowSeconds = 0.4
    /// Where the music is silent under the effect, it is set as if over
    /// music at this loudness: a quiet song's level.
    public static let quietMusicLUFS = -24.0

    /// The loudest `windowSeconds` of `effect` and the music's loudness in
    /// the same window. Channels are arrays of equal length (the music as it
    /// plays under the effect, frame for frame). Nil for an effect with no
    /// sound in it.
    public static func loudest(effect: [[Float]], music: [[Float]], sampleRate: Double) -> Reading? {
        let frames = min(effect.map(\.count).min() ?? 0, music.map(\.count).min() ?? 0)
        guard frames > 0 else { return nil }
        let k = kWeightedPower(effect, frames: frames, sampleRate: sampleRate)
        let m = kWeightedPower(music, frames: frames, sampleRate: sampleRate)
        let window = min(frames, max(1, Int(windowSeconds * sampleRate)))
        let hop = max(1, Int(sampleRate / 20))
        func sum(_ cumulative: [Double], _ a: Int) -> Double { cumulative[a + window] - cumulative[a] }
        var best = -1.0, bestStart = 0
        var start = 0
        while start + window <= frames {
            let v = sum(k, start)
            if v > best { best = v; bestStart = start }
            if start + window == frames { break }
            start = min(start + hop, frames - window)
        }
        guard best > 0 else { return nil }
        let effectLUFS = LoudnessMeter.lufs(ofPower: best / Double(window))
        let musicPower = sum(m, bestStart) / Double(window)
        let musicLUFS = musicPower > 0 ? max(LoudnessMeter.lufs(ofPower: musicPower), quietMusicLUFS) : quietMusicLUFS
        return Reading(effectLUFS: effectLUFS, musicLUFS: musicLUFS, startFrame: bestStart)
    }

    /// The gain (dB) that puts the effect `over` dB against the music.
    public static func gainDB(_ reading: Reading, over: Double) -> Double {
        over - (reading.effectLUFS - reading.musicLUFS)
    }

    /// The running sum of the K-weighted power over every channel, one entry
    /// more than `frames`.
    static func kWeightedPower(_ channels: [[Float]], frames: Int, sampleRate: Double) -> [Double] {
        var total = [Double](repeating: 0, count: frames + 1)
        var power = [Double](repeating: 0, count: frames)
        for channel in channels {
            var (shelf, pass) = LoudnessMeter.kWeighting(sampleRate: sampleRate)
            for i in 0..<frames {
                let y = pass.process(shelf.process(Double(channel[i])))
                power[i] += y * y
            }
        }
        for i in 0..<frames { total[i + 1] = total[i] + power[i] }
        return total
    }
}
