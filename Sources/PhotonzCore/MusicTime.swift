import Foundation

// The music under a video in bars and beats, on the video's clock (the beats
// task, 2026-12-01). What Photonz heard (`MusicAnalysis`) is on the file's
// own clock; a song laid at 2 s, trimmed, cut or sped up plays its beats
// elsewhere, and this is where they are said where they are heard.
//
// Bars are counted as heard: bar 1 is the first downbeat that plays in the
// video, whatever bar of the song it was, so "bar 5" is the fifth bar a
// person hears and a trim never renumbers what read_document already said.
// A beat heard before the first downbeat is in bar 0.

/// A moment written as a bar and a beat: "bar 9", "bar 9 beat 3", "bar 2
/// beat 2.5" (halfway from its second beat to its third).
public struct MusicMoment: Hashable, Sendable {
    public var bar: Int
    /// From 1; a fraction is that share of the way to the next beat.
    public var beat: Double

    public init(bar: Int, beat: Double = 1) {
        self.bar = bar
        self.beat = beat
    }

    /// Read from words, or nil where they are not a bar.
    public init?(_ words: String) {
        let parts = words.lowercased().replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 2 || parts.count == 4, parts[0] == "bar", let bar = Int(parts[1]), bar >= 0 else {
            return nil
        }
        var beat = 1.0
        if parts.count == 4 {
            guard parts[2] == "beat", let said = Double(parts[3]), said >= 1, said.isFinite else { return nil }
            beat = said
        }
        self.init(bar: bar, beat: beat)
    }

    public var words: String {
        let beatWords = beat.rounded() == beat ? String(Int(beat)) : String(beat)
        return beat == 1 ? "bar \(bar)" : "bar \(bar) beat \(beatWords)"
    }
}

/// One piece of music's beats as they play in a video.
public struct MusicGrid: Hashable, Sendable {

    public struct Beat: Hashable, Sendable {
        /// When it is heard, on the video's clock.
        public var ms: Int
        /// The bar it is in, counted as heard; 0 before the first downbeat.
        public var bar: Int
        /// Its place in the bar, from 1.
        public var beat: Int
    }

    public struct Section: Hashable, Sendable {
        public var kind: String
        /// The first bar and one past the last, as heard.
        public var fromBar: Int
        public var toBar: Int
        public var inMS: Int
        public var outMS: Int
    }

    /// The sound layer the music is.
    public var layerID: UUID
    public var bpm: Double
    public var beatsPerBar: Int
    public var beats: [Beat]
    public var sections: [Section]
    /// The energy of each bar as heard, nought to one, `bars` in order.
    public var barEnergy: [Float]
    /// Where the tempo changes, on the video's clock, after the first.
    public var tempoChanges: [(ms: Int, bpm: Double)]

    public static func == (a: MusicGrid, b: MusicGrid) -> Bool {
        a.layerID == b.layerID && a.beats == b.beats && a.sections == b.sections && a.barEnergy == b.barEnergy
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(layerID)
        hasher.combine(beats)
    }

    /// The downbeats: bar 1 first.
    public var bars: [Beat] { beats.filter { $0.beat == 1 && $0.bar >= 1 } }

    /// Why a moment is not in the music, in words for the agent.
    public struct Refusal: Error, Hashable, Sendable {
        public let message: String
        init(_ message: String) { self.message = message }
    }

    /// Where a moment written as a bar and beat is heard, or why it is not.
    public func ms(of moment: MusicMoment) -> Result<Int, Refusal> {
        let lastBar = beats.last?.bar ?? 0
        let firstBar = beats.first?.bar ?? 1
        guard let index = beats.firstIndex(where: { $0.bar == moment.bar && $0.beat == Int(moment.beat.rounded(.down)) })
        else {
            if moment.beat >= Double(beatsPerBar + 1) {
                return .failure(Refusal("a bar of this music has \(beatsPerBar) beats; say beat 1 to \(beatsPerBar)."))
            }
            return .failure(Refusal("the music under this video has bar \(firstBar) to bar \(lastBar)."))
        }
        let share = moment.beat - moment.beat.rounded(.down)
        guard share > 0 else { return .success(beats[index].ms) }
        guard index + 1 < beats.count else { return .failure(Refusal("the music ends before \(moment.words).")) }
        let gap = Double(beats[index + 1].ms - beats[index].ms)
        return .success(beats[index].ms + Int((gap * share).rounded()))
    }

    /// The beats of `analysis` where they play in `layer`, or nil where none do.
    public static func make(layer: Layer, analysis: MusicAnalysis) -> MusicGrid? {
        make(parts: [(layer, analysis)], countedOn: layer.id)
    }

    /// The beats of several sounds as they play one after another, counted
    /// as one piece of music: a loop laid end to end as a bed keeps counting
    /// its bars from one copy into the next.
    public static func make(parts: [(Layer, MusicAnalysis)], countedOn: UUID) -> MusicGrid? {
        struct Heard { var ms: Int; var part: Int; var songIndex: Int }
        var heard: [Heard] = []
        for (k, (layer, analysis)) in parts.enumerated() {
            guard let time = layer.time, let pieces = layer.clipPieces, analysis.bpm != nil else { continue }
            for (index, piece) in pieces.pieces.enumerated() where !piece.isHeld && piece.speedRamp == nil {
                let start = time.inMS + pieces.startMS(ofPiece: index)
                for (beatIndex, ms) in analysis.beatsMS.enumerated() {
                    guard let offset = piece.offsetMS(ofSourceMS: ms), offset >= 0, offset < piece.lengthMS else {
                        continue
                    }
                    heard.append(Heard(ms: start + offset, part: k, songIndex: beatIndex))
                }
            }
        }
        heard.sort { $0.ms < $1.ms }
        guard let firstHeard = heard.first else { return nil }
        let main = parts[firstHeard.part].1
        guard let bpm = parts.compactMap({ $0.1.bpm }).first else { return nil }
        let downbeats = parts.map { Set($0.1.downbeats) }
        let barStarts = parts.map { $0.1.downbeats.sorted() }
        func placeInBar(_ item: Heard) -> Int {
            let analysis = parts[item.part].1, starts = barStarts[item.part]
            guard let start = starts.last(where: { $0 <= item.songIndex }) else {
                // A pickup: counted back from the first downbeat.
                let back = (starts.first ?? 0) - item.songIndex
                return ((analysis.beatsPerBar - back) % analysis.beatsPerBar + analysis.beatsPerBar)
                    % analysis.beatsPerBar + 1
            }
            return item.songIndex - start + 1
        }
        var bar = 0
        var beats: [Beat] = []
        // Which bar of which sound each heard bar is.
        var songBarOfHeard: [Int: (part: Int, bar: Int)] = [:]
        for item in heard {
            if downbeats[item.part].contains(item.songIndex) {
                bar += 1
                if let songBar = barStarts[item.part].lastIndex(where: { $0 <= item.songIndex }) {
                    songBarOfHeard[bar] = (item.part, songBar)
                }
            }
            beats.append(Beat(ms: item.ms, bar: bar, beat: placeInBar(item)))
        }
        // Sections as heard: runs of heard bars in one section of one song.
        var sections: [Section] = []
        var barEnergy: [Float] = []
        let heardBars = beats.filter { $0.beat == 1 && $0.bar >= 1 }
        let lastOut = parts.compactMap { $0.0.time?.outMS }.max() ?? (beats.last?.ms ?? 0)
        for (k, downbeat) in heardBars.enumerated() {
            guard let (part, songBar) = songBarOfHeard[downbeat.bar] else { continue }
            let analysis = parts[part].1
            let energy = analysis.barsMS.indices.contains(songBar)
                ? analysis.energy(fromMS: analysis.barsMS[songBar], toMS: analysis.barEndMS(songBar)) : 0
            barEnergy.append(energy)
            let section = analysis.section(ofBar: songBar)
            let kind = section?.kind ?? "groove"
            let next = k + 1 < heardBars.count ? heardBars[k + 1].ms
                : min(lastOut, downbeat.ms + Int(60_000 / bpm) * analysis.beatsPerBar)
            let previous = songBarOfHeard[downbeat.bar - 1]
            let continues = previous.map { $0.part == part && $0.bar + 1 == songBar
                && analysis.section(ofBar: $0.bar) == section } ?? false
            if let last = sections.last, last.kind == kind, last.toBar == downbeat.bar, continues {
                sections[sections.count - 1].toBar = downbeat.bar + 1
                sections[sections.count - 1].outMS = next
            } else {
                sections.append(Section(kind: kind, fromBar: downbeat.bar, toBar: downbeat.bar + 1,
                                        inMS: downbeat.ms, outMS: next))
            }
        }
        // Tempo changes heard, on the video's clock.
        var changes: [(ms: Int, bpm: Double)] = []
        for (k, (_, analysis)) in parts.enumerated() {
            for span in analysis.tempos.dropFirst() {
                guard let index = analysis.beatsMS.firstIndex(where: { $0 >= span.startMS }),
                      let at = heard.first(where: { $0.part == k && $0.songIndex == index }) else { continue }
                changes.append((at.ms, span.bpm))
            }
        }
        changes.sort { $0.ms < $1.ms }
        return MusicGrid(layerID: countedOn, bpm: main.bpm ?? bpm, beatsPerBar: main.beatsPerBar, beats: beats,
                         sections: sections, barEnergy: barEnergy, tempoChanges: changes)
    }
}

extension PhotonzDocument {

    /// The music bars and beats are counted on: the longest sound in the
    /// video with a beat heard in it.
    ///
    /// `analyses` is what the app has heard, by sound id.
    public func musicGrid(_ analyses: [UUID: MusicAnalysis]) -> MusicGrid? {
        let candidates = allLayers.filter { $0.isSoundOnly && $0.isVisible }
            .compactMap { layer -> (Layer, MusicAnalysis)? in
                guard let id = layer.sound?.id, let analysis = analyses[id], analysis.bpm != nil else { return nil }
                return (layer, analysis)
            }
        guard let longest = candidates.max(by: { ($0.0.time?.lengthMS ?? 0) < ($1.0.time?.lengthMS ?? 0) }) else {
            return nil
        }
        // The other copies on its track count on with it: a loop laid end to
        // end is one bed of music.
        let track = trackID(ofClip: longest.0.id)
        let together = track == nil ? [longest]
            : candidates.filter { trackID(ofClip: $0.0.id) == track }
        return MusicGrid.make(parts: together, countedOn: longest.0.id)
    }
}

/// Times an agent writes as a bar and a beat, turned into seconds before the
/// call is read (the tools that take one are in `fields`).
public enum AgentMusicTime {

    /// The arguments of each tool that may be a bar, by path: a name, or
    /// "keys[].seconds" for each key of set_keys.
    public static let fields: [String: [String]] = [
        "add_clip": ["seconds", "untilSeconds"],
        "cut": ["seconds"],
        "trim": ["fromSeconds", "toSeconds"],
        "move_clip": ["seconds"],
        "add_title": ["seconds"],
        "set_keys": ["keys[].seconds"],
        "set_playhead": ["seconds"],
        "set_transition": ["seconds"],
        "move_piece": ["seconds", "untilSeconds"],
        "add_pointer": ["clicks[].seconds"],
        "add_sound_effect": ["seconds"],
        "set_sparks": ["burst.at[]"],
    ]

    /// What a moment field says to an agent, after its own words.
    public static let saying = "Or a bar of the music, as \"bar 9 beat 3\"."

    /// The schema of a moment: seconds, or a bar and beat.
    public static func property(_ words: String, minimum: Double = 0) -> AgentJSON {
        ["anyOf": [["type": "number", "minimum": .number(minimum)], ["type": "string"]],
         "description": .string(words + " " + saying)]
    }

    /// Whether a call writes any moment as a bar. A string that is not a bar
    /// is an error, said here.
    static func bars(in tool: String, _ arguments: AgentJSON) -> Result<Bool, AgentToolError> {
        guard let paths = fields[tool] else { return .success(false) }
        // A move with no end is as long as its beats, counted on the music.
        var any = tool == "move_piece" && arguments["untilSeconds"] == nil && arguments["move"] != nil
        for path in paths {
            for value in values(at: path, in: arguments) {
                guard let words = value.stringValue else { continue }
                guard MusicMoment(words) != nil else {
                    return .failure(AgentToolError("\(tool): \(path.replacingOccurrences(of: "[]", with: "")) should be a number of seconds or a bar such as \"bar 9 beat 1\", not \"\(words)\"."))
                }
                any = true
            }
        }
        return .success(any)
    }

    private static func values(at path: String, in arguments: AgentJSON) -> [AgentJSON] {
        if let (inside, list) = innerPath(path) { return arguments[inside]?[list]?.arrayValue ?? [] }
        if let (list, key) = listPath(path) {
            return (arguments[list]?.arrayValue ?? []).compactMap { $0[key] }
        }
        return arguments[path].map { [$0] } ?? []
    }

    /// "burst.at[]" as the argument and the list of moments inside it.
    private static func innerPath(_ path: String) -> (inside: String, list: String)? {
        guard path.hasSuffix("[]"), let dot = path.firstIndex(of: ".") else { return nil }
        return (String(path[..<dot]), String(path[path.index(after: dot)...].dropLast(2)))
    }

    /// "keys[].seconds" as the list and the field of each item in it.
    private static func listPath(_ path: String) -> (list: String, key: String)? {
        guard let marker = path.range(of: "[].") else { return nil }
        return (String(path[..<marker.lowerBound]), String(path[marker.upperBound...]))
    }

    /// The arguments with every bar turned into seconds on the right clock,
    /// or why one could not be.
    public static func resolve(tool: String, arguments: AgentJSON, document: PhotonzDocument,
                               analyses: [UUID: MusicAnalysis]) -> Result<AgentJSON, AgentToolError> {
        guard var object = arguments.objectValue else { return .success(arguments) }
        let paths = fields[tool] ?? []
        guard !paths.isEmpty else { return .success(arguments) }
        let grid = document.musicGrid(analyses)
        func seconds(_ value: AgentJSON, field: String) -> Result<AgentJSON, AgentToolError> {
            guard let words = value.stringValue else { return .success(value) }
            guard let moment = MusicMoment(words) else {
                return .failure(AgentToolError("\(tool): \(field) should be a number of seconds or a bar such as \"bar 9 beat 1\"."))
            }
            guard let grid else {
                return .failure(AgentToolError("\(tool): there is no music with a beat under this video to count \(moment.words) on. Put a song on it (add_clip with a sound) and read_document gives its bars."))
            }
            switch grid.ms(of: moment) {
            case .failure(let why): return .failure(AgentToolError("\(tool): \(moment.words) is not in the music: \(why.message)"))
            case .success(var ms):
                // A trim's times are on its own recording's clock: the moment
                // of the recording that plays at that bar.
                if tool == "trim" {
                    guard let id = arguments["clip"]?.stringValue.flatMap(UUID.init(uuidString:)),
                          let clip = document.layer(id: id), let time = clip.time, let pieces = clip.clipPieces,
                          let source = pieces.sourceMS(atMS: ms - time.inMS) else {
                        return .failure(AgentToolError("\(tool): \(moment.words) needs a clip that plays there."))
                    }
                    ms = source
                }
                return .success(.number(Double(ms) / 1000))
            }
        }
        for path in paths {
            if let (inside, list) = innerPath(path) {
                guard var fields = object[inside]?.objectValue, let items = fields[list]?.arrayValue else { continue }
                var out: [AgentJSON] = []
                for item in items {
                    switch seconds(item, field: "\(inside).\(list)") {
                    case .failure(let error): return .failure(error)
                    case .success(let number): out.append(number)
                    }
                }
                fields[list] = .array(out)
                object[inside] = .object(fields)
            } else if let (list, key) = listPath(path) {
                guard let items = object[list]?.arrayValue else { continue }
                var out: [AgentJSON] = []
                for item in items {
                    guard var fields = item.objectValue, let value = fields[key] else { out.append(item); continue }
                    switch seconds(value, field: "\(list).\(key)") {
                    case .failure(let error): return .failure(error)
                    case .success(let number): fields[key] = number
                    }
                    out.append(.object(fields))
                }
                object[list] = .array(out)
            } else if let value = object[path] {
                switch seconds(value, field: path) {
                case .failure(let error): return .failure(error)
                case .success(let number): object[path] = number
                }
            }
        }
        // A move's length in beats is counted along the music's own beats
        // from where it starts, so it ends on the beat however the tempo
        // drifts (`PieceMove.swift`).
        // With no music it is counted at 120 a minute, as the tool says.
        if tool == "move_piece", object["untilSeconds"] == nil {
            let start = object["seconds"]?.doubleValue ?? 0
            let kind = object["move"]?.stringValue.flatMap(PieceMoveKind.init(rawValue:)) ?? .lift
            let beats = object["beats"]?.doubleValue ?? kind.standardBeats
            let startMS = Int((start * 1000).rounded())
            let end = grid?.ms(afterBeats: beats, from: startMS) ?? startMS + Int((beats * 500).rounded())
            object["untilSeconds"] = .number(Double(end) / 1000)
        }
        return .success(.object(object))
    }
}
