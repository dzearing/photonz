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
    /// What an entry is: music with a beat to keep, a bed (held music with
    /// no beat grid: abstract piano, drones, pads) or a soundscape (sound
    /// with no music at all: wind, waves, rain, a room). A bed and a
    /// soundscape skip bars and the drop plan; a soundscape also loops with
    /// no seam, however long it is made (Scripts/music-model/compose.py).
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case music, bed, soundscape
    }

    /// How much it asks for attention: low sits under a voice, high carries
    /// a reel on its own.
    public enum Energy: String, Sendable, Codable, CaseIterable {
        case low, medium, high
    }

    public let id: String
    public let name: String
    public let words: String
    /// Beats a minute, nil to leave it to the model (the field reads Auto).
    public let bpm: Double?
    /// Whether it builds to a drop. Ambient does not (the user, 2026-11-29:
    /// spa-like background tones, no crescendo), so picking it sets the
    /// sheet's Peak to None and no drop is steered.
    public let builds: Bool
    /// The `MusicFamily` it is filed under.
    public let family: String
    public let kind: Kind
    public let energy: Energy
    /// What it usually goes under, a short label ("Product launch").
    public let usedUnder: String

    public init(id: String, name: String, words: String, bpm: Double?, builds: Bool = true,
                family: String = "electronic", kind: Kind = .music, energy: Energy = .high,
                usedUnder: String = "") {
        self.id = id
        self.name = name
        self.words = words
        self.bpm = bpm
        self.builds = builds
        self.family = family
        self.kind = kind
        self.energy = energy
        self.usedUnder = usedUnder
    }

    public static let sizzle: [MusicGenre] = [
        MusicGenre(id: "energetic", name: "Energetic",
                   words: "energetic upbeat electronic pop for a product launch, happy and uplifting, bright major key chords, "
                       + "driving four on the floor kick, punchy big drums, bouncy synth bass, bright catchy synth lead, "
                       + "risers into a big hit, confident and fast, instrumental",
                   bpm: 128, usedUnder: "Product launch"),
        MusicGenre(id: "epic", name: "Epic",
                   words: "epic modern hybrid trailer for a tech launch, pulsing synth ostinato, big punchy hybrid drums, "
                       + "deep sub bass, wide modern synths, a few cinematic strings, risers and impacts, "
                       + "builds layer by layer to a powerful climax, proud and uplifting, major key, "
                       + "crisp ticking hi-hats and a bright shimmering synth arpeggio from the first bar, instrumental",
                   bpm: 110, family: "epic", usedUnder: "Trailer, launch reveal"),
        MusicGenre(id: "dance", name: "Dance",
                   words: "uplifting modern dance pop with a house groove, happy and euphoric, bright major key synth and "
                       + "piano chords, four on the floor kick, sidechained, bouncy bass, claps, catchy bright lead, "
                       + "polished production, instrumental",
                   bpm: 124, usedUnder: "Event, fashion, party"),
        MusicGenre(id: "tense-epic", name: "Tense epic",
                   words: "epic modern anticipation, driving synth bass ostinato, ticking pulse, "
                       + "rising synths and a few low strings, hybrid drums with steady momentum from the first bar, "
                       + "confident and exciting, instrumental",
                   bpm: 120, family: "epic", usedUnder: "Countdown, teaser"),
        MusicGenre(id: "dark-epic", name: "Dark epic",
                   words: "dark epic modern hybrid trailer, heavy hybrid drums, deep distorted synth bass, "
                       + "a few low strings, powerful and relentless, huge impacts, instrumental",
                   bpm: 100, family: "epic", usedUnder: "Game, action trailer"),
        MusicGenre(id: "emotional-epic", name: "Emotional epic",
                   words: "emotional modern cinematic electronic, warm piano and wide synth pads, pulsing synth arpeggio, "
                       + "a few cinematic strings, big punchy drums enter, deep sub bass, hopeful and proud, major key, "
                       + "builds to an uplifting powerful climax, "
                       + "crisp ticking hi-hats and a bright shimmering synth arpeggio from the first bar, instrumental",
                   bpm: 90, family: "epic", usedUnder: "Brand story, finale"),
        MusicGenre(id: "heroic-epic", name: "Heroic epic",
                   words: "heroic modern hybrid epic, driving pulsing synth bass, bold bright synth stabs, "
                       + "big hybrid drums, a few cinematic strings, triumphant and powerful, major key, "
                       + "steady driving energy from the first bar, instrumental",
                   bpm: 120, family: "epic", usedUnder: "Sport, achievement"),
        MusicGenre(id: "dubstep", name: "Dubstep",
                   words: "aggressive dark dubstep, menacing minor key synths, heavy distorted growl bass, deep sub bass, "
                       + "hard half time drums, gritty, edgy, cinematic and epic, instrumental",
                   bpm: 140, usedUnder: "Gaming, extreme sport"),
        MusicGenre(id: "trance", name: "Trance",
                   words: "driving modern cinematic trance, pulsing rolling bassline, tight drums, wide evolving synths, "
                       + "restrained and polished, builds with risers as the drums arrive, confident, instrumental",
                   bpm: 138, usedUnder: "Tech reveal, drive"),
        MusicGenre(id: "ambient", name: "Ambient",
                   words: "calm soothing spa-like ambient background, soft warm sustained synth pads and airy textures, "
                       + "smooth long legato tones with gentle slow attacks, over a warm deep low pad, clean modern production, "
                       + "slow and minimal, steady and even, hopeful, major key, no drums, instrumental",
                   bpm: nil, builds: false, family: "ambient", kind: .bed, energy: .low, usedUnder: "Spa, wellness, screens"),
        MusicGenre(id: "drum-and-bass", name: "Drum and bass",
                   words: "subtle liquid drum and bass, smooth steady rolling groove, warm sub bass, atmospheric pads, "
                       + "builds with risers into a fuller section, hopeful, major key, instrumental",
                   bpm: 172, energy: .medium, usedUnder: "Tech, motion graphics"),
        MusicGenre(id: "electronic", name: "Electronic",
                   words: "modern electronic, one catchy synth hook, warm punchy synth bass, crisp drums, sidechained pads, "
                       + "sleek and exciting, major key, instrumental",
                   bpm: 122, energy: .medium, usedUnder: "Tech, product demo"),
    ]

    /// Every entry the Genre menu offers, family by family
    /// (`MusicFamily.all`): the sizzle set above and the depth the user asked
    /// for on 2026-12-03 ("piano abstract, quiet low tones, soft wind and
    /// relaxing beach sounds"), filed the way production music libraries
    /// file theirs. Like the sizzle set, an entry is general production (or
    /// field recording) language for its kind, never a stored track or sound:
    /// everything is made per request by the model.
    public static var catalog: [MusicGenre] { MusicFamily.all.flatMap(\.genres) }

    static let piano: [MusicGenre] = [
        MusicGenre(id: "abstract-piano", name: "Abstract piano",
                   words: "abstract solo piano in the low register, left hand only, deep dark low octave notes, "
                       + "soft open fifths and gentle unresolved chords, sparse and searching, long pauses and space "
                       + "between phrases, no high notes, soft sustain pedal, slow and quiet, instrumental",
                   bpm: nil, builds: false, family: "piano", kind: .bed, energy: .low, usedUnder: "Art, reflection, titles"),
        MusicGenre(id: "minimal-piano", name: "Minimal piano",
                   words: "minimal solo piano, one simple repeating broken chord pattern, soft and clear, calm and hopeful, "
                       + "major key, gentle and steady, intimate close recording, instrumental",
                   bpm: 72, builds: false, family: "piano", energy: .low, usedUnder: "Product detail, voice over"),
        MusicGenre(id: "neo-classical-piano", name: "Neo-classical piano",
                   words: "neo-classical piano with soft cello, flowing arpeggios, warm and emotional, hopeful, major key, "
                       + "elegant and modern, intimate recording, instrumental",
                   bpm: 80, builds: false, family: "piano", energy: .medium, usedUnder: "Brand story, portrait"),
        MusicGenre(id: "felt-piano", name: "Warm felt piano",
                   words: "warm felt piano, soft muted hammers, close and intimate, gentle slow chords with soft tape warmth, "
                       + "calm and tender, major key, instrumental",
                   bpm: 66, builds: false, family: "piano", energy: .low, usedUnder: "Calm tutorial, wellness"),
        MusicGenre(id: "piano-and-strings", name: "Piano and strings",
                   words: "gentle piano with a soft string ensemble, warm and heartfelt, slowly growing, hopeful, major key, "
                       + "instrumental",
                   bpm: 76, builds: false, family: "piano", energy: .medium, usedUnder: "Thank you, story, charity"),
    ]

    static let ambientFamily: [MusicGenre] = [
        MusicGenre(id: "low-drones", name: "Low drones",
                   words: "quiet deep low tones, a sustained warm low drone with slow evolving harmonics, very still, "
                       + "no melody, no drums, no rhythm, minimal, instrumental",
                   bpm: nil, builds: false, family: "ambient", kind: .bed, energy: .low, usedUnder: "Under a voice, tension bed"),
        MusicGenre(id: "warm-pads", name: "Warm pads",
                   words: "warm evolving synth pads, slow soft swells, gentle and airy, calm and hopeful, major key, "
                       + "no drums, instrumental",
                   bpm: nil, builds: false, family: "ambient", kind: .bed, energy: .low, usedUnder: "Screens, interface demo"),
        MusicGenre(id: "dark-ambient", name: "Dark ambient",
                   words: "dark ambient, low ominous drones, distant metallic textures, slow and unsettling, "
                       + "no drums, no melody, instrumental",
                   bpm: nil, builds: false, family: "ambient", kind: .bed, energy: .low, usedUnder: "Mystery, security, night"),
        MusicGenre(id: "space-ambient", name: "Space ambient",
                   words: "spacious cosmic ambient, slow shimmering high textures over a deep low pad, vast and calm, "
                       + "wonder, no drums, instrumental",
                   bpm: nil, builds: false, family: "ambient", kind: .bed, energy: .low, usedUnder: "Science, space, data"),
    ]

    static let soundscapes: [MusicGenre] = [
        MusicGenre(id: "wind", name: "Soft wind",
                   words: "field recording of soft wind, gentle gusts through grass and trees, natural and calm, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Landscape, open space"),
        MusicGenre(id: "beach", name: "Beach and waves",
                   words: "field recording of a quiet beach, gentle waves rolling onto sand, soft surf, relaxing, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Travel, relaxation"),
        MusicGenre(id: "rain", name: "Rain",
                   words: "field recording of steady gentle rain, soft patter on leaves and a window, relaxing, "
                       + "no thunder, no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Cozy, focus, sleep"),
        MusicGenre(id: "forest", name: "Forest",
                   words: "field recording of a calm forest in the morning, birdsong, rustling leaves, gentle breeze, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Nature, outdoors"),
        MusicGenre(id: "stream", name: "Stream",
                   words: "field recording of a small stream, clear water flowing over stones, calm and close, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Calm, wellness"),
        MusicGenre(id: "night", name: "Night crickets",
                   words: "field recording of a warm summer night, crickets and distant insects, still air, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Evening, camping"),
        MusicGenre(id: "city", name: "City street",
                   words: "field recording of a city street, distant traffic, footsteps and voices far away, "
                       + "urban ambience, no music, no instruments",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Urban, commute"),
        MusicGenre(id: "cafe", name: "Café",
                   words: "field recording of a cozy cafe, quiet chatter, cups and spoons, an espresso machine far off, "
                       + "no music, no instruments, ambience",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Lifestyle, interview"),
        MusicGenre(id: "room-tone", name: "Room tone",
                   words: "room tone, the quiet hum of an empty room, very soft air and distant ventilation, "
                       + "almost silent, no voices, no music, no instruments",
                   bpm: nil, builds: false, family: "soundscapes", kind: .soundscape, energy: .low, usedUnder: "Gaps in dialogue"),
    ]

    static let chill: [MusicGenre] = [
        MusicGenre(id: "lofi", name: "Lo-fi hip hop",
                   words: "lo-fi hip hop beat, dusty swung drums, warm jazzy electric piano chords, soft vinyl crackle, "
                       + "mellow bass, relaxed and cozy, instrumental",
                   bpm: 80, builds: false, family: "chill", energy: .low, usedUnder: "Study, vlog, coding"),
        MusicGenre(id: "chillhop", name: "Chillhop",
                   words: "chillhop, laid back boom bap drums, smooth jazz guitar and rhodes, warm bass, sunny and relaxed, "
                       + "major key, instrumental",
                   bpm: 90, builds: false, family: "chill", energy: .medium, usedUnder: "Lifestyle, food, vlog"),
        MusicGenre(id: "chillwave", name: "Chillwave",
                   words: "chillwave, hazy retro synths, soft four on the floor beat, dreamy warm pads, nostalgic and bright, "
                       + "instrumental",
                   bpm: 100, builds: false, family: "chill", energy: .medium, usedUnder: "Summer, retro, fashion"),
        MusicGenre(id: "downtempo", name: "Downtempo",
                   words: "downtempo electronic, slow deep groove, soft warm synths and gentle percussion, smooth and relaxed, "
                       + "instrumental",
                   bpm: 95, builds: false, family: "chill", energy: .medium, usedUnder: "Design, architecture"),
    ]

    static let acoustic: [MusicGenre] = [
        MusicGenre(id: "acoustic", name: "Acoustic guitar",
                   words: "warm acoustic guitar, bright fingerpicked chords, light percussion, positive and natural, "
                       + "major key, instrumental",
                   bpm: 100, builds: false, family: "acoustic", energy: .medium, usedUnder: "Family, home, small business"),
        MusicGenre(id: "indie-folk", name: "Indie folk",
                   words: "uplifting indie folk, strummed acoustic guitar, handclaps and stomps, bright bells and warm bass, "
                       + "sunny and hopeful, major key, instrumental",
                   bpm: 112, family: "acoustic", energy: .medium, usedUnder: "Travel, community"),
        MusicGenre(id: "ukulele", name: "Ukulele",
                   words: "happy ukulele, light whistled melody, claps and soft shaker, playful and sunny, major key, "
                       + "instrumental",
                   bpm: 110, builds: false, family: "acoustic", energy: .medium, usedUnder: "How-to, cooking, kids"),
        MusicGenre(id: "solo-guitar", name: "Solo guitar",
                   words: "gentle solo fingerstyle acoustic guitar, warm and intimate, calm and reflective, close recording, "
                       + "instrumental",
                   bpm: 80, builds: false, family: "acoustic", energy: .low, usedUnder: "Interview, portrait"),
    ]

    static let underscore: [MusicGenre] = [
        MusicGenre(id: "underscore", name: "Cinematic underscore",
                   words: "soft cinematic underscore, warm low strings, gentle piano notes, subtle pulse, restrained and hopeful, "
                       + "sits under a voice, instrumental",
                   bpm: 80, builds: false, family: "underscore", energy: .low, usedUnder: "Under a voice, explainer"),
        MusicGenre(id: "documentary", name: "Documentary",
                   words: "documentary underscore, light pulsing strings and soft marimba, curious and thoughtful, "
                       + "steady and understated, instrumental",
                   bpm: 100, builds: false, family: "underscore", energy: .low, usedUnder: "Documentary, case study"),
        MusicGenre(id: "emotional-strings", name: "Emotional strings",
                   words: "emotional string ensemble, slow warm legato cellos and violins, tender and moving, hopeful, "
                       + "instrumental",
                   bpm: 70, builds: false, family: "underscore", energy: .medium, usedUnder: "Memorial, story, finale"),
        MusicGenre(id: "wonder", name: "Wonder",
                   words: "magical wonder underscore, twinkling celesta and harp, soft strings, gentle and curious, major key, "
                       + "instrumental",
                   bpm: 90, builds: false, family: "underscore", energy: .low, usedUnder: "Discovery, holiday, reveal"),
        MusicGenre(id: "tension-underscore", name: "Tension underscore",
                   words: "subtle tension underscore, low pulsing strings and soft ticking, restrained and suspenseful, "
                       + "sits under a voice, instrumental",
                   bpm: 100, builds: false, family: "underscore", energy: .low, usedUnder: "Problem statement"),
    ]

    static let corporate: [MusicGenre] = [
        MusicGenre(id: "corporate", name: "Corporate uplifting",
                   words: "uplifting corporate, bright piano and plucked guitar, light claps and steady kick, "
                       + "positive and confident, major key, instrumental",
                   bpm: 110, family: "corporate", energy: .medium, usedUnder: "Company, presentation"),
        MusicGenre(id: "tech", name: "Tech minimal",
                   words: "minimal modern tech, clean soft plucked synth pattern, light gentle beat, sleek and focused, "
                       + "sits under a voice, instrumental",
                   bpm: 115, builds: false, family: "corporate", energy: .low, usedUnder: "Software demo, walkthrough"),
        MusicGenre(id: "inspiring", name: "Inspiring",
                   words: "inspiring cinematic pop, piano ostinato, warm strings and growing drums, hopeful and bright, "
                       + "major key, instrumental",
                   bpm: 100, family: "corporate", energy: .medium, usedUnder: "Mission, keynote opener"),
        MusicGenre(id: "motivational", name: "Motivational",
                   words: "motivational upbeat pop rock, driving electric guitars and drums, confident and bright, major key, "
                       + "instrumental",
                   bpm: 125, family: "corporate", energy: .high, usedUnder: "Fitness, sales, recap"),
    ]

    /// The entry `words` names, by id or name, any case or spacing.
    public static func named(_ words: String) -> MusicGenre? {
        let asked = plain(words)
        return catalog.first { plain($0.id) == asked || plain($0.name) == asked }
    }

    /// The entry whose words the request holds word for word, nil for words
    /// of the person's own.
    public static func holding(words: String) -> MusicGenre? {
        catalog.first { $0.words == words }
    }

    /// The entries `query` finds, best first: every word of it in the
    /// entry's name, its family's name, its words or what it goes under.
    /// An exact name first, then names, then families, then the rest, each
    /// in the menu's order. Hyphens are ignored, so lo-fi finds lofi. A
    /// mood's word finds what says it another way (`moods`).
    public static func search(_ query: String) -> [MusicGenre] {
        let tokens = squashed(query).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return [] }
        let families = Dictionary(uniqueKeysWithValues: MusicFamily.all.map { ($0.id, squashed($0.name)) })
        func has(_ text: String) -> Bool {
            tokens.allSatisfy { text.contains($0) || (moods[$0] ?? []).contains { text.contains($0) } }
        }
        var ranked: [(rank: Int, order: Int, genre: MusicGenre)] = []
        for (order, g) in catalog.enumerated() {
            let name = squashed(g.name)
            let family = families[g.family] ?? ""
            let rank: Int
            if name == tokens.joined(separator: " ") { rank = 0 }
            else if has(name) { rank = 1 }
            else if has(family) { rank = 2 }
            else if has([name, family, squashed(g.words), squashed(g.usedUnder), g.id].joined(separator: " ")) { rank = 3 }
            else { continue }
            ranked.append((rank, order, g))
        }
        return ranked.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map(\.genre)
    }

    /// Words a person searches by that few entries say outright, each with
    /// the words of the entries it means.
    static let moods = ["fun": ["playful", "party", "happy"], "playful": ["party", "happy"]]

    /// The ids of the entries with the mood `query` names; none when it is
    /// not a mood's word.
    static func ofMood(_ query: String) -> Set<String> {
        moods[squashed(query)] == nil ? [] : Set(search(query).map(\.id))
    }

    static func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "-", with: " ").split(separator: " ").joined(separator: " ")
    }

    /// Lowercased, hyphens dropped, accents folded, runs of anything else one space.
    static func squashed(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased().replacingOccurrences(of: "-", with: "")
        let spaced = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }
}

/// Music taken off the shelf for good, each with what plays in its place when
/// an older plan, script or agent still asks for it by name. An edit made
/// with it keeps the sound it already has.
///
/// Fun (the user, 2026-12-19, on three ad drafts scored with it: "i never
/// want to hear that again, it's the worst music") gives way to Dance: the
/// upbeat cue nearest its tempo bar Electronic, which is built on the same
/// one repeated hook, and not Energetic, the cue measured closest to it in
/// sound (Scripts/music-score/variety.py).
public enum RetiredMusic {
    /// A retired id and the id that stands in for it.
    public static let standIns = ["fun": "dance"]

    /// What stands in for the retired music `words` names, any case or
    /// spacing, and the sentence that says so; nil for anything else.
    public static func standIn(for words: String) -> (id: String, note: String)? {
        guard let id = standIns[MusicGenre.plain(words)] else { return nil }
        return (id, note(for: words, plays: MusicGenre.named(id)?.name ?? id))
    }

    static func note(for words: String, plays name: String) -> String {
        "The \(MusicGenre.plain(words).capitalized) cue is retired, so \(name) plays instead."
    }
}

/// A family of the Genre menu: its first step, the way production music
/// libraries file their catalogues (Piano, Ambient, Soundscapes, ...).
public struct MusicFamily: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let genres: [MusicGenre]

    public static let all: [MusicFamily] = {
        let sizzle = MusicGenre.sizzle
        func pick(_ ids: [String]) -> [MusicGenre] { ids.compactMap { id in sizzle.first { $0.id == id } } }
        return [
            MusicFamily(id: "piano", name: "Piano", genres: MusicGenre.piano),
            MusicFamily(id: "ambient", name: "Ambient", genres: pick(["ambient"]) + MusicGenre.ambientFamily),
            MusicFamily(id: "soundscapes", name: "Soundscapes", genres: MusicGenre.soundscapes),
            MusicFamily(id: "chill", name: "Lo-fi and chill", genres: MusicGenre.chill),
            MusicFamily(id: "acoustic", name: "Acoustic and folk", genres: MusicGenre.acoustic),
            MusicFamily(id: "underscore", name: "Cinematic underscore", genres: MusicGenre.underscore),
            MusicFamily(id: "corporate", name: "Corporate and tech", genres: MusicGenre.corporate),
            MusicFamily(id: "epic", name: "Epic",
                        genres: pick(["epic", "tense-epic", "dark-epic", "emotional-epic", "heroic-epic"])),
            MusicFamily(id: "electronic", name: "Electronic and dance",
                        genres: pick(["energetic", "dance", "electronic", "trance", "dubstep", "drum-and-bass"])),
        ]
    }()
}
