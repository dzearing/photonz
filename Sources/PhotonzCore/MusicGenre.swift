import Foundation

/// A kind of music Make Music offers with a click: its name in the sheet's
/// Genre menu, the words it asks the model for, and its usual tempo.
///
/// The list is the sizzle set the user named on 2026-11-29 ("things a sizzle
/// reel would use ... modern, epic commercials, not kids toys commercials"),
/// tense epic split from dark epic the same day (anticipation before
/// something massive hits, never horror). Every genre but those two and
/// trance asks for an uplifting major key (the user, 2026-11-29: the
/// emotional epic music under a reel "is depressing"); trance asks for a
/// driving, cinematic, restrained sound instead, because the user heard
/// major key trance as "happy major trance which isn't really going to fit
/// into any sizzle reel". The epic genres ask for modern hybrid epic
/// (pulsing synths, big drums, low end, a few cinematic strings), the sound
/// under the brand references, never a film orchestra (the user, 2026-11-30,
/// on the Copilot ad: "the epic syphonic orchestra? wrong music"), and no
/// genre asks for filter sweeps: the user never wants music muffled (the
/// same day). Tense epic, heroic epic and dubstep ask for steady energy
/// from the first bar rather than a build or a drop of the model's own:
/// the reel plan builds by letting parts in, and a build the model writes
/// lands where it likes, so their takes met the plan (the phrase line
/// apart) in 9 of 18 tries with these words and 0 of 17 with the old
/// (2026-12-01). The words are general production
/// language for the genre, never a stored track, and any words still do:
/// the menu only fills the request field.
///
/// The music quality score's fixed request set
/// (`Scripts/music-score/prompts.json`) is this list word for word, so the
/// eval judges what a person picks (`MusicGenreTests`).
public struct MusicGenre: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let words: String
    /// Beats a minute, nil to leave it to the model (the field reads Auto).
    public let bpm: Double?
    /// Whether it builds to a drop. Ambient does not (the user, 2026-11-29:
    /// spa-like background tones, no crescendo), so picking it sets the
    /// sheet's Peak to None and no drop is steered.
    public let builds: Bool

    public init(id: String, name: String, words: String, bpm: Double?, builds: Bool = true) {
        self.id = id
        self.name = name
        self.words = words
        self.bpm = bpm
        self.builds = builds
    }

    public static let sizzle: [MusicGenre] = [
        MusicGenre(id: "energetic", name: "Energetic",
                   words: "energetic upbeat electronic pop for a product launch, happy and uplifting, bright major key chords, "
                       + "driving four on the floor kick, punchy big drums, bouncy synth bass, bright catchy synth lead, "
                       + "risers into a big hit, confident and fast, instrumental",
                   bpm: 128),
        MusicGenre(id: "epic", name: "Epic",
                   words: "epic modern hybrid trailer for a tech launch, pulsing synth ostinato, big punchy hybrid drums, "
                       + "deep sub bass, wide modern synths, a few cinematic strings, risers and impacts, "
                       + "builds layer by layer to a powerful climax, proud and uplifting, major key, "
                       + "crisp ticking hi-hats and a bright shimmering synth arpeggio from the first bar, instrumental",
                   bpm: 110),
        MusicGenre(id: "dance", name: "Dance",
                   words: "uplifting modern dance pop with a house groove, happy and euphoric, bright major key synth and "
                       + "piano chords, four on the floor kick, sidechained, bouncy bass, claps, catchy bright lead, "
                       + "polished production, instrumental",
                   bpm: 124),
        MusicGenre(id: "fun", name: "Fun",
                   words: "fun modern upbeat electronic pop, one catchy synth hook repeated throughout, punchy beat, "
                       + "bouncy synth bass, claps, confident and stylish, major key, polished production, instrumental",
                   bpm: 118),
        MusicGenre(id: "tense-epic", name: "Tense epic",
                   words: "epic modern anticipation, driving synth bass ostinato, ticking pulse, "
                       + "rising synths and a few low strings, hybrid drums with steady momentum from the first bar, "
                       + "confident and exciting, instrumental",
                   bpm: 120),
        MusicGenre(id: "dark-epic", name: "Dark epic",
                   words: "dark epic modern hybrid trailer, heavy hybrid drums, deep distorted synth bass, "
                       + "a few low strings, powerful and relentless, huge impacts, instrumental",
                   bpm: 100),
        MusicGenre(id: "emotional-epic", name: "Emotional epic",
                   words: "emotional modern cinematic electronic, warm piano and wide synth pads, pulsing synth arpeggio, "
                       + "a few cinematic strings, big punchy drums enter, deep sub bass, hopeful and proud, major key, "
                       + "builds to an uplifting powerful climax, "
                       + "crisp ticking hi-hats and a bright shimmering synth arpeggio from the first bar, instrumental",
                   bpm: 90),
        MusicGenre(id: "heroic-epic", name: "Heroic epic",
                   words: "heroic modern hybrid epic, driving pulsing synth bass, bold bright synth stabs, "
                       + "big hybrid drums, a few cinematic strings, triumphant and powerful, major key, "
                       + "steady driving energy from the first bar, instrumental",
                   bpm: 120),
        MusicGenre(id: "dubstep", name: "Dubstep",
                   words: "modern melodic dubstep, euphoric and uplifting, bright major key synth chords, heavy sub bass, "
                       + "growling wobble bass, half time drums, big and uplifting, instrumental",
                   bpm: 140),
        MusicGenre(id: "trance", name: "Trance",
                   words: "driving modern cinematic trance, pulsing rolling bassline, tight drums, wide evolving synths, "
                       + "restrained and polished, builds with risers as the drums arrive, confident, instrumental",
                   bpm: 138),
        MusicGenre(id: "ambient", name: "Ambient",
                   words: "calm soothing spa-like ambient background, soft warm sustained synth pads and airy textures, "
                       + "smooth long legato tones with gentle slow attacks, over a warm deep low pad, clean modern production, "
                       + "slow and minimal, steady and even, hopeful, major key, no drums, instrumental",
                   bpm: nil, builds: false),
        MusicGenre(id: "drum-and-bass", name: "Drum and bass",
                   words: "subtle liquid drum and bass, smooth steady rolling groove, warm sub bass, atmospheric pads, "
                       + "builds with risers into a fuller section, hopeful, major key, instrumental",
                   bpm: 172),
        MusicGenre(id: "electronic", name: "Electronic",
                   words: "modern electronic, one catchy synth hook, warm punchy synth bass, crisp drums, sidechained pads, "
                       + "sleek and exciting, major key, instrumental",
                   bpm: 122),
    ]
}
