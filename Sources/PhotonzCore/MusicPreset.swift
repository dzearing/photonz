import Foundation

/// A finished piece of music Photonz ships, ready to go under an edit with
/// no model and no wait: one take made by the built in music model, chosen by
/// the presets climb (`Scripts/music-presets/climb.py`) for passing the
/// presets' measured bar, and described here by its own bar lines and
/// sections so it can be fitted to any edit length (`fit`).
///
/// The audio lives beside the manifest in the app's resources; nothing here
/// holds samples.
public struct MusicPreset: Sendable, Codable, Equatable, Identifiable {
    /// How long before the edit's end the final ring must be quiet: one
    /// tenth, the block an ending is heard (and measured) in. A ring that
    /// would still sound inside it is faded.
    public static let quietAfterRing = 0.1

    /// A run of whole bars that plays one part of the plan: open, build, hit,
    /// breakdown, rebuild, lift, groove or end. `endBar` is one past its last.
    public struct Section: Sendable, Codable, Equatable {
        public let kind: String
        public let startBar: Int
        public let endBar: Int

        public init(kind: String, startBar: Int, endBar: Int) {
            self.kind = kind
            self.startBar = startBar
            self.endBar = endBar
        }
    }

    /// What the climb measured on the take it kept.
    public struct Measured: Sendable, Codable, Equatable {
        public var lufs: Double?
        public var truePeak: Double?
        public var jump: Double?
        public var keyShare: Double?
        public var score: Double?
        public var round: Int?
        public var seed: Int?
        public var passed: Bool?
        public var failed: [String]?
    }

    public let id: String
    /// The `MusicGenre` it was made from.
    public let genre: String
    public let name: String
    /// The audio's file name beside the manifest.
    public let file: String
    /// The audio's length, and where its sound has rung out.
    public let seconds: Double
    public let soundEnds: Double
    /// Beats a minute, nil for held tones with no beat to keep (Ambient).
    public let bpm: Double?
    public let beatsPerBar: Int
    /// The time of every bar line in the audio, first downbeat first: bar
    /// `i` plays from `bars[i]` for one bar.
    public let bars: [Double]
    public let sections: [Section]
    /// The bar the biggest moment lands on, nil for music with none.
    public let cueBar: Int?
    /// The bar its final hit lands on; from there it rings out to `soundEnds`.
    public let endBar: Int
    /// How long two pieces cross where they join: a few milliseconds for
    /// music with a beat, long for held tones.
    public let joinFade: Double
    public var key: String?
    public var measured: Measured?
    /// The final hit's ring, every 0.1 s from its downbeat, in dB under the
    /// music's loud level: where a ring may be cut without cutting a note.
    /// Nil when not measured, and the fit then cuts as little as it can.
    public var ringDb: [Double]?

    public init(id: String, genre: String, name: String, file: String, seconds: Double, soundEnds: Double,
                bpm: Double?, beatsPerBar: Int, bars: [Double], sections: [Section], cueBar: Int?, endBar: Int,
                joinFade: Double, key: String? = nil, measured: Measured? = nil) {
        self.id = id
        self.genre = genre
        self.name = name
        self.file = file
        self.seconds = seconds
        self.soundEnds = soundEnds
        self.bpm = bpm
        self.beatsPerBar = beatsPerBar
        self.bars = bars
        self.sections = sections
        self.cueBar = cueBar
        self.endBar = endBar
        self.joinFade = joinFade
        self.key = key
        self.measured = measured
    }

    /// One bar, seconds: the bar lines' own spacing.
    public var barSeconds: Double {
        if bars.count >= 2, let first = bars.first, let last = bars.last {
            return (last - first) / Double(bars.count - 1)
        }
        return Double(max(1, beatsPerBar)) * 60.0 / (bpm ?? 120)
    }

    public var beatSeconds: Double { barSeconds / Double(max(1, beatsPerBar)) }

    /// The section bar `bar` belongs to.
    public func section(ofBar bar: Int) -> Section? {
        sections.first { bar >= $0.startBar && bar < $0.endBar }
    }
}

/// The presets manifest the climb writes (`Resources/MusicPresets/presets.json`).
public struct MusicPresetLibrary: Sendable, Codable, Equatable {
    public var made: String?
    public var model: String?
    public var presets: [MusicPreset]

    public init(made: String? = nil, model: String? = nil, presets: [MusicPreset]) {
        self.made = made
        self.model = model
        self.presets = presets
    }
}
