import Foundation

// Making music for an edit (`docs/design/music-model.md`): what the Make Music
// sheet shows while the model works, and the tools an agent reaches it with.

/// How far the music model is through a request, read from the line its
/// server writes ("take 2/3"), with the time left worked out from it.
public struct MusicProgress: Equatable, Sendable {
    /// The take being made, counting from 1.
    public let take: Int
    public let of: Int

    public init(take: Int, of: Int) {
        self.take = take
        self.of = of
    }

    /// The server's line (`server.py`, `say`), or nil for anything else.
    public init?(said: String) {
        let words = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.hasPrefix("take ") else { return nil }
        let parts = words.dropFirst(5).split(separator: "/")
        guard parts.count == 2, let take = Int(parts[0]), let of = Int(parts[1]),
              of >= 1, take >= 1, take <= of else { return nil }
        self.init(take: take, of: of)
    }

    /// About how long one take of `seconds` of music takes: the model makes
    /// a minute in about 3 s, and a take is made up to three times to land
    /// its ending, twice over when it has a peak (measured 2026-11-28 on an
    /// M4 Max: three takes of 30 s in 10 to 29 s, of 60 s in 28 to 50 s).
    public static func perTakeSeconds(_ seconds: Double) -> Double { 2 + 0.2 * seconds }

    public static func estimatedSeconds(seconds: Double, takes: Int) -> Double {
        Double(max(1, takes)) * perTakeSeconds(seconds)
    }

    /// Seconds still to go, `elapsed` seconds in. `takeStartedAt` is when the
    /// current take began: once a take is done, the rest are judged by how
    /// long the done ones really took.
    public func secondsLeft(elapsed: Double, seconds: Double, takeStartedAt: Double? = nil) -> Double {
        let done = take - 1
        let left: Double
        if done > 0, let started = takeStartedAt, started > 0 {
            left = started / Double(done) * Double(of - done) - (elapsed - started)
        } else {
            left = Self.estimatedSeconds(seconds: seconds, takes: of) - elapsed
        }
        return max(1, left)
    }

    /// How much of the whole is done, 0 to 1, for a bar.
    public func fraction(elapsed: Double, seconds: Double, takeStartedAt: Double? = nil) -> Double {
        let left = secondsLeft(elapsed: elapsed, seconds: seconds, takeStartedAt: takeStartedAt)
        guard elapsed > 0 else { return 0 }
        return min(1, elapsed / (elapsed + left))
    }

    /// "About 42 s left", "About 2 min left": a value for the sheet, inside
    /// the chrome's 30 characters.
    public static func leftWords(seconds: Double) -> String {
        if seconds < 59.5 { return "About \(max(1, Int(seconds.rounded()))) s left" }
        return "About \(Int((seconds / 60).rounded())) min left"
    }
}

extension MusicModelPlan {

    /// Where the takes are kept, one folder for every build of Photonz on the
    /// Mac, so an edit that uses one finds it again after a relaunch.
    public static func takesFolder(support: URL) -> URL {
        support.appending(path: "Photonz/Music")
    }
}

// MARK: - The agent's tools

/// A make_music call: what to make and whether to put the best take under
/// the edit.
public struct AgentMusicCall: Hashable, Sendable {
    public var prompt: String
    /// The length; the edit's (or its In to Out range) when nil.
    public var seconds: Double?
    public var bpm: Double?
    /// Where the biggest moment lands, from where the music starts. Nil asks
    /// the edit (`PhotonzDocument.musicPeakSeconds`): a Drop marker, else the
    /// end card's start.
    public var peakSeconds: Double?
    /// No peak at all, not even the Drop marker or the end card.
    public var noPeak = false
    public var takes: Int
    /// Put the best take on a sound track under the edit, as one undo step.
    public var place: Bool
    /// Put it on a sound track of its own beside the music already under
    /// the edit (a piano over a beach), not in that music's place.
    public var layer = false
    /// Said back with the answer: the genre asked for is retired, and what
    /// was made instead.
    public var note: String?

    public init(prompt: String, seconds: Double? = nil, bpm: Double? = nil, peakSeconds: Double? = nil,
                takes: Int = MusicRequest.defaultTakes, place: Bool = true) {
        self.prompt = prompt
        self.seconds = seconds
        self.bpm = bpm
        self.peakSeconds = peakSeconds
        self.takes = takes
        self.place = place
    }

    /// What the model is sent, the edit's length standing in for a length not said.
    public func request(editSeconds: Double, seed: Int) -> MusicRequest? {
        MusicRequest(prompt: prompt, seconds: seconds ?? editSeconds, bpm: bpm, peak: peakSeconds, takes: takes,
                     seed: seed)
    }
}

/// A place_music_preset call: which preset, how long, and where its biggest
/// moment lands (nil: the edit's Drop marker, else its end card, else where
/// it falls in the preset).
public struct AgentMusicPresetCall: Hashable, Sendable {
    public var preset: String
    public var seconds: Double?
    public var peakSeconds: Double?

    public init(preset: String, seconds: Double? = nil, peakSeconds: Double? = nil) {
        self.preset = preset
        self.seconds = seconds
        self.peakSeconds = peakSeconds
    }

    /// The shortest edit a preset fits: an opening, a bar or two and its ending.
    public static let shortestSeconds = 4.0
}

extension MusicPresetLibrary {
    /// The preset `words` names, by its id or its name, any case or spacing.
    public func preset(named words: String) -> MusicPreset? {
        func plain(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "-", with: " ").split(separator: " ").joined(separator: " ")
        }
        let asked = plain(words)
        return presets.first { plain($0.id) == asked || plain($0.name) == asked }
    }

    /// The preset to play for `words`: the one it names, or for a retired
    /// one its stand-in (the first preset when this build has no stand-in),
    /// with the sentence that says so. Nil when nothing was ever called that.
    public func pick(named words: String) -> (preset: MusicPreset, note: String?)? {
        if let preset = preset(named: words) { return (preset, nil) }
        guard let standIn = RetiredMusic.standIn(for: words),
              let preset = preset(named: standIn.id) ?? presets.first else { return nil }
        return (preset, RetiredMusic.note(for: words, plays: preset.name))
    }
}

extension AgentTools {

    static let musicTools: [AgentTool] = [
        AgentTool(
            name: "make_music",
            description: "Write an original instrumental track or a sound bed (wind, waves, a room) with the music model on this Mac (Sequence > Make Music): a genre from list_music_genres or words, made to the edit's length or its In to Out range, its biggest moment at peakSeconds; a soundscape loops with no seam. Puts the best take on a sound track as one undo step unless place is false. Answers tempo and beats.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "genre": ["type": "string", "description": "A genre from list_music_genres by its id or name, such as \"abstract-piano\" or \"Beach and waves\": its words, its tempo, and no peak for one that never builds, as the Genre menu sets them. prompt, if given too, replaces its words."],
                "prompt": ["type": "string", "description": "The music in words: \"an epic build that drops at the reveal\", \"calm, premium, soft piano and strings\". Needed unless genre is given."],
                "seconds": ["type": "number", "minimum": 1, "maximum": 380, "description": "How long. The edit's length, or its In to Out range, when left out."],
                "bpm": ["type": "number", "minimum": 40, "maximum": 220, "description": "Beats a minute. Left to the model when left out."],
                "peakSeconds": ["type": "number", "minimum": 1, "description": "Where its biggest moment lands, in seconds from where the music starts: it opens held back, builds into it, hits on that bar line, and with room drops back and lifts bigger to the end. Left out: a marker named Drop (Sequence > Mark as Drop), else the start of the end card (the last title running to the end), else none."],
                "steady": ["type": "boolean", "description": "true for music that stays even with no big moment at all (ambient under a set of screens), whatever markers or end card the edit has."],
                "takes": ["type": "integer", "minimum": 1, "maximum": 6, "description": "How many takes to make, best first. 3 when left out."],
                "place": ["type": "boolean", "description": "Put the best take under the edit. true when left out."],
                "layer": ["type": "boolean", "description": "true to put it on a sound track of its own as a layer beside the music already under the edit (a piano over a beach, a drone under wind), each clip with its own level; left out, it goes in place of the music it made last."],
            ])),
        AgentTool(
            name: "list_music_genres",
            description: "The Genre menu of Sequence > Make Music, family by family (Piano, Ambient, Soundscapes, Lo-fi and chill, Epic and more): each genre's id, name, what it goes under, tempo, energy, whether it builds to a peak, and kind (music; bed, held music with no beat; soundscape, sound with no music that loops). make_music takes any of them as genre.",
            inputSchema: schema([:])),
        AgentTool(
            name: "list_music_takes",
            description: "The takes make_music (or Sequence > Make Music) made for this video, best first, each with its length, tempo, beat times, whether it ends on the edit's last frame, how far it jumps at its peak, and which one is under the edit now.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents. Left out: the one you last made or opened, else the one in front."],
            ])),
        AgentTool(
            name: "place_music",
            description: "Put a take (from 1, as list_music_takes lists them) under the edit in place of the music there, as one undo step. Made for another length or peak, it is re-cut by its own bars (played again or left out, every stem with them) to fill the edit with its hit exactly on peakSeconds; with stems the drums sit out its open.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "take": ["type": "integer", "minimum": 1, "description": "Which take, counting from 1."],
                "seconds": ["type": "number", "minimum": 4, "maximum": 380, "description": "How long. The edit's length, or its In to Out range, when left out."],
                "peakSeconds": ["type": "number", "minimum": 1, "description": "Where its hit lands, in seconds from where the music starts. Left out: a marker named Drop, else the start of the end card."],
                "layer": ["type": "boolean", "description": "true to add it as a layer on a sound track of its own, keeping the music there; left out, it goes in place of the music placed last."],
            ], required: ["take"])),
    ]

    static let musicPresetTools: [AgentTool] = [
        AgentTool(
            name: "list_music_presets",
            description: "The ready made music Photonz ships (Library > Music > Presets), made with the music model and checked to hold its key, tempo and loudness: each preset's id, name, tempo, key and sections. place_music_preset puts one under an edit at any length, with no model and no wait.",
            inputSchema: schema([:])),
        AgentTool(
            name: "place_music_preset",
            description: "Put a music preset under the edit as one clip on one sound track, in place of the music there now, as one undo step. It is arranged to the length from its own bars: it starts with the music, builds into its biggest moment at peakSeconds, and ends on its own final hit at the end. Answers the clip, its tempo, and where its sections, bars, beats, biggest moment and final hit land.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "preset": ["type": "string", "description": "The preset's id or name from list_music_presets, such as \"epic\" or \"Tense epic\"."],
                "seconds": ["type": "number", "minimum": 4, "maximum": 380, "description": "How long. The edit's length, or its In to Out range, when left out."],
                "peakSeconds": ["type": "number", "minimum": 1, "description": "Where its biggest moment lands, in seconds from where the music starts. Left out: a marker named Drop, else the start of the end card, else where it falls in the preset."],
            ], required: ["preset"])),
        AgentTool(
            name: "add_sound_effect",
            description: "A sound effect cut from the music under the video, so it is in the song's key and sound and never the same twice: tap (a press, a send), whoosh (a cut), riser (a swell into a reveal) or hit (the reveal). Lands on seconds (a whoosh peaks there, a riser ends there) on a Sound Effects track at its level against the music, as one undo step. Needs music first.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "kind": ["type": "string", "enum": ["tap", "whoosh", "riser", "hit"], "description": "Which effect."],
                "seconds": AgentMusicTime.property("The moment it lands on, from the video's start. The playhead when left out."),
            ], required: ["kind"])),
    ]

    static let musicToolNames: Set<String> = Set((musicTools + musicPresetTools).map(\.name))

    static func musicRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        switch name {
        case "make_music":
            var prompt = args["prompt"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var genre: MusicGenre?
            var note: String?
            if let asked = args["genre"]?.stringValue, !asked.trimmingCharacters(in: .whitespaces).isEmpty {
                let standIn = RetiredMusic.standIn(for: asked)
                note = standIn?.note
                guard let found = MusicGenre.named(standIn?.id ?? asked) else {
                    return fail("there is no genre called \(asked). list_music_genres lists them.")
                }
                genre = found
                if prompt.isEmpty { prompt = found.words }
            }
            guard !prompt.isEmpty else { return fail("say what the music is in prompt, or pick a genre.") }
            let seconds = args["seconds"]?.doubleValue
            if let seconds, seconds < MusicRequest.shortestSeconds {
                return fail("seconds must be at least 1.")
            }
            if let seconds, seconds > MusicRequest.longestSeconds {
                return fail("seconds is at most 380; the model makes up to 380 s in one go.")
            }
            let bpm = args["bpm"]?.doubleValue ?? genre?.bpm
            if let bpm, !MusicRequest.tempos.contains(bpm) { return fail("bpm is 40 to 220.") }
            let takes = args["takes"]?.intValue ?? MusicRequest.defaultTakes
            guard (1...MusicRequest.mostTakes).contains(takes) else { return fail("takes is 1 to 6.") }
            // A genre that never builds (a bed, a soundscape, quiet music)
            // asks for no peak, as picking it in the menu does.
            let steady = args["steady"]?.boolValue ?? (genre.map { !$0.builds && args["peakSeconds"] == nil } ?? false)
            if steady, args["peakSeconds"] != nil {
                return fail("steady music has no peak: leave out peakSeconds or steady.")
            }
            var call = AgentMusicCall(prompt: prompt, seconds: seconds, bpm: bpm,
                                      peakSeconds: args["peakSeconds"]?.doubleValue, takes: takes,
                                      place: args["place"]?.boolValue ?? true)
            call.noPeak = steady
            call.note = note
            call.layer = args["layer"]?.boolValue ?? false
            if call.layer, !call.place { return fail("layer puts the take under the edit; leave out place: false.") }
            return .success(.makeMusic(document: document, call: call))
        case "list_music_takes":
            return .success(.listMusicTakes(document: document))
        case "list_music_presets":
            return .success(.listMusicPresets)
        case "list_music_genres":
            return .success(.listMusicGenres)
        case "place_music_preset":
            let preset = args["preset"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !preset.isEmpty else { return fail("say which preset, by its id or name from list_music_presets.") }
            let seconds = args["seconds"]?.doubleValue
            if let seconds, seconds < AgentMusicPresetCall.shortestSeconds {
                return fail("seconds must be at least 4, room for an opening and an ending.")
            }
            if let seconds, seconds > MusicRequest.longestSeconds { return fail("seconds is at most 380.") }
            return .success(.placeMusicPreset(document: document, call: AgentMusicPresetCall(
                preset: preset, seconds: seconds, peakSeconds: args["peakSeconds"]?.doubleValue)))
        case "add_sound_effect":
            guard let words = args["kind"]?.stringValue, let kind = MusicEffectKind(said: words) else {
                return fail("kind is tap, whoosh, riser or hit.")
            }
            let seconds = args["seconds"]?.doubleValue
            if let seconds, seconds < 0 || !seconds.isFinite { return fail("seconds is a moment of the video, 0 or later.") }
            return .success(.addSoundEffect(document: document, kind: kind, seconds: seconds))
        case "place_music":
            guard let take = args["take"]?.intValue, take >= 1 else { return fail("say which take, counting from 1.") }
            let seconds = args["seconds"]?.doubleValue
            if let seconds, seconds < AgentMusicPresetCall.shortestSeconds || seconds > MusicRequest.longestSeconds {
                return fail("seconds is 4 to 380: room for an opening and an ending.")
            }
            let peak = args["peakSeconds"]?.doubleValue
            if let peak, peak < 1 || (seconds.map { peak > $0 - 1 } ?? false) {
                return fail("peakSeconds has to land inside the music, a second or more from either end.")
            }
            return .success(.placeMusic(document: document, take: take, seconds: seconds, peakSeconds: peak,
                                        layer: args["layer"]?.boolValue ?? false))
        default:
            return .failure(AgentToolError("There is no tool called \(name).", isUnknownTool: true))
        }
    }
}

// MARK: - The takes folder's limit

/// Every take the music model makes is kept in one folder, so an edit that
/// uses one finds it again after a relaunch. The folder keeps a budget: once
/// it outgrows it, the oldest takes go first, never one that was ever put
/// under an edit (those are named in its kept list) and never one made in
/// the last few days (an open editor's Music shelf may still list it).
public enum MusicTakesFolder {
    public struct File: Sendable, Equatable {
        public let name: String
        public let bytes: Int
        public let modified: Date

        public init(name: String, bytes: Int, modified: Date) {
            self.name = name
            self.bytes = bytes
            self.modified = modified
        }
    }

    /// About 200 takes of 30 s.
    public static let budgetBytes = 1_000_000_000
    /// A take younger than this is never removed.
    public static let youngest: TimeInterval = 7 * 86_400
    /// The kept list's name inside the folder.
    public static let keptFile = "kept.txt"

    /// A take's file: what the music model writes (`music-<stamp>-<n>.wav`).
    static func isTake(_ name: String) -> Bool {
        name.hasPrefix("music-") && name.hasSuffix(".wav")
    }

    /// The take a stem was split from (`music-<stamp>-<n>-drums.wav` is
    /// part of `music-<stamp>-<n>.wav`), so a kept take keeps its stems; any
    /// other name is its own.
    public static func takeName(of name: String) -> String {
        for part in SoundStemPart.allCases where name.hasSuffix("-\(part.rawValue).wav") {
            return String(name.dropLast(part.rawValue.count + 5)) + ".wav"
        }
        return name
    }

    /// The names to remove, oldest first, until the folder fits `budgetBytes`.
    public static func toRemove(_ files: [File], kept: Set<String>, budgetBytes: Int = budgetBytes,
                                now: Date, youngest: TimeInterval = youngest) -> [String] {
        var total = files.reduce(0) { $0 + $1.bytes }
        guard total > budgetBytes else { return [] }
        var gone: [String] = []
        for file in files.sorted(by: { $0.modified < $1.modified }) {
            guard total > budgetBytes else { break }
            guard isTake(file.name), !kept.contains(file.name), !kept.contains(takeName(of: file.name)),
                  now.timeIntervalSince(file.modified) >= youngest else { continue }
            gone.append(file.name)
            total -= file.bytes
        }
        return gone
    }

    /// The names in a kept list, one per line.
    public static func keptNames(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// The kept list with the take at `path` added (its file name), unchanged
    /// when it is already there.
    public static func keptList(adding path: String, to list: String) -> String {
        let name = (path as NSString).lastPathComponent
        guard !keptNames(list).contains(name) else { return list }
        let base = list.isEmpty || list.hasSuffix("\n") ? list : list + "\n"
        return base + name + "\n"
    }
}

/// What list_music_genres answers: the Genre menu, family by family.
public struct MusicGenreListing: Codable, Sendable, Equatable {
    public struct Genre: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let kind: String
        public let energy: String
        public let bpm: Double?
        public let builds: Bool
        public let usedUnder: String
    }

    public struct Family: Codable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let genres: [Genre]
    }

    public let families: [Family]

    public init(_ families: [MusicFamily]) {
        self.families = families.map { f in
            Family(id: f.id, name: f.name, genres: f.genres.map {
                Genre(id: $0.id, name: $0.name, kind: $0.kind.rawValue, energy: $0.energy.rawValue, bpm: $0.bpm,
                      builds: $0.builds, usedUnder: $0.usedUnder)
            })
        }
    }
}
