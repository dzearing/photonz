import Foundation

// Music in stems (`docs/design/music-model.md`, "Stems"): a piece of music
// that carries its parts as separate files that add back up to it, so the
// drums can be dropped under a quiet shot and the bass brought in on a reveal,
// each at its own level, on the timeline.
//
// The parts come from separating the ONE take (Demucs, MIT), never from
// generating each part apart: only separation gives parts of the same music
// that add back to it (measured 2026-12-03, `queue/audits/2026-12-03-music-
// comes-as-stems.json`). So the stems play IN PLACE of the take: untouched,
// the four of them are the take, and the clip sounds exactly as it did.
//
// Like Final Cut's audio components, the clip stays one clip: a move, a trim
// or a cut takes every stem with it, and a stem's level points are measured
// from the clip's own start, as the clip's are.

/// Which part of the music a stem is.
public enum SoundStemPart: String, Codable, Sendable, CaseIterable, Hashable {
    case drums, bass, chords, lead

    /// What a person calls it, on a lane and in a menu.
    public var name: String {
        switch self {
        case .drums: "Drums"
        case .bass: "Bass"
        case .chords: "Chords and pads"
        case .lead: "Lead and voices"
        }
    }

    /// The word on its lane, where the gutter has room for one.
    public var shortName: String {
        switch self {
        case .drums: "Drums"
        case .bass: "Bass"
        case .chords: "Chords"
        case .lead: "Lead"
        }
    }

    /// A part from the separation's own word for it (Demucs: drums, bass,
    /// other, vocals) or from a person's or an agent's.
    public init?(word: String) {
        switch word.trimmingCharacters(in: .whitespaces).lowercased() {
        case "drums", "drum", "percussion": self = .drums
        case "bass": self = .bass
        case "other", "chords", "chords and pads", "pads", "harmony": self = .chords
        case "vocals", "vocal", "voices", "lead", "lead and voices", "melody": self = .lead
        default: return nil
        }
    }
}

/// One part of a piece of music: its own file, the length of the take, in
/// time with it to the sample.
public struct SoundStem: Hashable, Codable, Sendable, Identifiable {
    public let part: SoundStemPart
    public let sound: SoundRef
    /// Its own level and shape, on top of the clip's. Nil plays it as it was
    /// separated.
    public var level: AudioLevel?
    /// Nil, and so false, until somebody mutes or solos it.
    public var muted: Bool?
    public var soloed: Bool?

    public init(part: SoundStemPart, sound: SoundRef, level: AudioLevel? = nil,
                muted: Bool? = nil, soloed: Bool? = nil) {
        self.part = part
        self.sound = sound
        self.level = level
        self.muted = muted
        self.soloed = soloed
    }

    public var id: SoundStemPart { part }
    public var isMuted: Bool { muted == true }
    public var isSoloed: Bool { soloed == true }
}

/// What a stem's piece of the mix needs to be measured as part of its take:
/// the take the stems add up to, and every stem of it, heard or not.
public struct SoundStemShare: Hashable, Sendable {
    public let whole: SoundRef
    public let parts: [SoundRef]

    public init(whole: SoundRef, parts: [SoundRef]) {
        self.whole = whole
        self.parts = parts
    }
}

extension Layer {

    /// The stems that are heard: not muted, and soloed when any is. A stem
    /// both muted and soloed stays quiet, as in every mixer.
    public var heardStems: [SoundStem] {
        guard let stems = soundStems else { return [] }
        let soloing = stems.contains(where: \.isSoloed)
        return stems.filter { !$0.isMuted && (!soloing || $0.isSoloed) && !($0.level?.isSilent ?? false) }
    }

    public func stem(_ part: SoundStemPart) -> SoundStem? {
        soundStems?.first { $0.part == part }
    }

    /// What a stem plays as: its file, or the copy of it made with the
    /// clip's effects on, as `playedSound` is for the take.
    public func playedSound(of stem: SoundStem) -> SoundRef {
        guard let level = soundLevel, let pieces = clipPieces else { return stem.sound }
        let reduction = level.activeNoiseReduction
        let eq = level.activeEQ, compressor = level.activeCompressor
        guard reduction != nil || eq != nil || compressor != nil else { return stem.sound }
        return stem.sound.shaped(reduction: reduction,
                                 learningFrom: reduction == nil ? [] : AudioNormalize.sourceRangesMS(playedBy: pieces),
                                 eq: eq, compressor: compressor)
    }

    /// Mute or unmute one stem. False written back as nothing.
    public mutating func setStem(_ part: SoundStemPart, muted: Bool) {
        changeStem(part) { $0.muted = muted ? true : nil }
    }

    public mutating func setStem(_ part: SoundStemPart, soloed: Bool) {
        changeStem(part) { $0.soloed = soloed ? true : nil }
    }

    /// Set one stem's level. One nobody has shaped is written back as nothing.
    public mutating func setStem(_ part: SoundStemPart, level: AudioLevel) {
        changeStem(part) { $0.level = level == AudioLevel() ? nil : level }
    }

    /// Put a stem back as changed (set_sound with a stem).
    public mutating func replaceStem(_ stem: SoundStem) {
        changeStem(stem.part) { $0 = stem }
    }

    private mutating func changeStem(_ part: SoundStemPart, _ change: (inout SoundStem) -> Void) {
        guard var stems = soundStems, let index = stems.firstIndex(where: { $0.part == part }) else { return }
        change(&stems[index])
        soundStems = stems
    }
}

extension AudioMixSegment {

    /// Every file this piece's loudness is read from: its own, and for a
    /// stem its take and every stem of it (`AudioHeadroomReader`).
    public var soundsToMeasure: [SoundRef] {
        guard let stems else { return [sound] }
        var all = [sound, stems.whole]
        for part in stems.parts where !all.contains(part) { all.append(part) }
        return all
    }
}

extension PhotonzDocument {

    /// The mix with each piece of a stemmed clip played as its heard stems:
    /// one piece per stem, at the clip's level times the stem's, each on a
    /// voice of its own so a player keeps a fader per stem. Transitions have
    /// already shaped the pieces, so every stem carries the same shape.
    static func playingStems(of stemmed: [UUID: (layer: Layer, inMS: Int)],
                             in mix: [AudioMixSegment]) -> [AudioMixSegment] {
        guard !stemmed.isEmpty else { return mix }
        var out: [AudioMixSegment] = []
        out.reserveCapacity(mix.count + stemmed.count * 3)
        for segment in mix {
            guard let (layer, inMS) = stemmed[segment.layerID], let stems = layer.soundStems,
                  let whole = layer.sound else {
                out.append(segment)
                continue
            }
            // The clip's EQ, compressor and noise cleaning are heard on every
            // stem, each from its own shaped copy, the way the take would be.
            let played = stems.map { layer.playedSound(of: $0) }
            let share = SoundStemShare(whole: layer.playedSound ?? whole, parts: played)
            let heard = Set(layer.heardStems.map(\.part))
            for (index, stem) in stems.enumerated() where heard.contains(stem.part) {
                out.append(AudioMixSegment(
                    layerID: segment.layerID, sound: played[index],
                    startMS: segment.startMS, lengthMS: segment.lengthMS,
                    sourceInMS: segment.sourceInMS, sourceLengthMS: segment.sourceLengthMS,
                    speedPercent: segment.speedPercent,
                    ramps: stem.level.map { Self.ramps(segment.ramps, times: $0, layerInMS: inMS) } ?? segment.ramps,
                    // Each stem keeps the voice its part always has, so muting
                    // one never moves another onto a different fader.
                    voice: segment.voice + 2 * index,
                    stems: share))
            }
        }
        return out
    }

    /// Ramps multiplied by a level measured from the layer's start: every
    /// corner of either becomes a boundary.
    static func ramps(_ ramps: [AudioGainRamp], times level: AudioLevel, layerInMS: Int) -> [AudioGainRamp] {
        guard let first = ramps.first, let last = ramps.last else { return ramps }
        let from = first.fromMS, to = last.toMS
        let boost = level.clipGain
        func gain(_ ms: Int) -> Double {
            let ramp = ramps.last(where: { $0.fromMS <= ms }) ?? first
            return ramp.gain(atMS: ms) * level.gain(atLayerMS: ms - layerInMS) * boost
        }
        var moments = Set(ramps.flatMap { [$0.fromMS, $0.toMS] })
        for moment in level.moments(fromMS: from - layerInMS, toMS: to - layerInMS) {
            moments.insert(moment + layerInMS)
        }
        let sorted = moments.filter { $0 >= from && $0 <= to }.sorted()
        guard sorted.count > 1 else {
            let g = gain(from)
            return [AudioGainRamp(fromMS: from, toMS: to, fromGain: g, toGain: g)]
        }
        return (0..<(sorted.count - 1)).map { index in
            let a = sorted[index], b = sorted[index + 1]
            // Read just inside each end, so a step at a ramp's edge belongs
            // to the ramp it starts.
            let ramp = ramps.last(where: { $0.fromMS <= a }) ?? first
            return AudioGainRamp(fromMS: a, toMS: b,
                                 fromGain: ramp.gain(atMS: a) * level.gain(atLayerMS: a - layerInMS) * boost,
                                 toGain: ramp.gain(atMS: b) * level.gain(atLayerMS: b - layerInMS) * boost)
        }
    }
}
