import CoreGraphics
import Foundation

// What an agent making a reel reaches that a person already has
// (task `every-reel-feature-photonz-already-has-is-reacha`, `docs/design/agent-mcp.md`).
//
// Reel lab batch 1 (2026-11-28) found the same walls in five reels out of five:
// words and shapes landed at the playhead, as long as whatever was under it,
// each on a track of its own; a sound had no level and no fade an agent could
// set; a sound file could not go on the timeline by add_clip; and the
// spotlight, the panel's lens settings and an added effect's settings had no
// way in at all. Each piece here is a typed way into an edit a person already
// makes in the panel or on the timeline, never a second model.

// MARK: - When and where a drawn layer runs on a video

/// When words or a shape come on in a video, how long they stay, and the
/// track they sit on. Every field left out keeps what the Text and Shape tools
/// do at the playhead.
public struct AgentTimePlacement: Hashable, Sendable {
    public var startMS: Int?
    public var lengthMS: Int?
    public var track: String?

    public init(startMS: Int? = nil, lengthMS: Int? = nil, track: String? = nil) {
        self.startMS = startMS
        self.lengthMS = lengthMS
        self.track = track
    }

    public var isEmpty: Bool { startMS == nil && lengthMS == nil && track == nil }
}

extension AgentTools {

    /// The three fields add_text, add_shape and add_lens take on a video.
    static let timePlacementProperties: [String: AgentJSON] = [
        "seconds": ["type": "number", "minimum": 0,
                    "description": "On a video: when it comes on, on the video's clock. The playhead when left out."],
        "lengthSeconds": ["type": "number", "minimum": .number(0.05),
                          "description": "On a video: how long it stays. To the end of the clip under it (or 5 s) when left out."],
        "track": ["type": "string",
                  "description": "On a video: a picture track id to put it on. Left out, it shares the top track of words and shapes when that is free then, else a new track over everything."],
    ]

    static func timePlacement(_ args: [String: AgentJSON]) -> AgentTimePlacement {
        func ms(_ json: AgentJSON?) -> Int? { json?.doubleValue.map { Int(($0 * 1000).rounded()) } }
        return AgentTimePlacement(startMS: ms(args["seconds"]), lengthMS: ms(args["lengthSeconds"]),
                                  track: args["track"]?.stringValue)
    }
}

extension PhotonzDocument {

    /// The stretch an agent's words, shape or lens runs on this video: from
    /// `startMS` (the playhead when nil) for `lengthMS`, or as the Text tool
    /// would give it there. A reason in words when it cannot run there.
    public func agentDrawnSpan(_ placement: AgentTimePlacement, playheadMS: Int) -> Result<LayerTime, AgentToolError> {
        let end = documentDurationMS
        let say = { (ms: Int) in AgentContactSheet.label(ms: ms) }
        guard let start = placement.startMS else {
            guard let span = drawnSpan(atTimeMS: playheadMS) else {
                return .failure(AgentToolError("This document has no time."))
            }
            guard let length = placement.lengthMS else { return .success(span) }
            return agentDrawnSpan(AgentTimePlacement(startMS: span.inMS, lengthMS: length), playheadMS: playheadMS)
        }
        guard start + LayerTime.shortestMS <= end else {
            return .failure(AgentToolError("The video is \(say(end)) long; seconds must be inside it."))
        }
        if let length = placement.lengthMS {
            guard length >= LayerTime.shortestMS else { return .failure(AgentToolError("lengthSeconds is too short to see.")) }
            guard start + length <= end else {
                return .failure(AgentToolError("It would run past the end of the video at \(say(end)); give a shorter lengthSeconds or start earlier."))
            }
            return .success(LayerTime(inMS: start, outMS: start + length))
        }
        if let held = heldFrame(atTimeMS: start), held.span.inMS == start { return .success(held.span) }
        let until = pictureClipOut(atTimeMS: start) ?? min(end, start + DrawnTime.atTheEndMS)
        return .success(LayerTime(inMS: start, outMS: max(until, start + LayerTime.shortestMS)))
    }

    /// The track an agent's words or shape goes on when it names none: the
    /// top picture track, when it carries only drawn layers (no recording, no
    /// title page) and nothing on it runs in `span`. Nil means a new track
    /// over everything, which is what the Text tool does.
    ///
    /// Only the TOP track is ever offered, so what an agent draws is always in
    /// front of the footage, and a run of cards one after another shares one
    /// row instead of each opening its own (16 title tracks in reel lab 1.5).
    public func agentOverlayTrack(for span: Range<Int>) -> UUID? {
        guard let top = timelineLanes.first, top.kind == .video, !top.isLocked else { return nil }
        let clips = clipIDs(onTrack: top.id).compactMap { layer(id: $0) }
        guard !clips.isEmpty else { return nil }
        for clip in clips {
            if clip.hasMediaBehindIt || clip.isGroup || clip.style.effects.contains(where: { $0.kind == .colorGrade }) { return nil }
            guard let time = clip.time else { return nil }
            if time.inMS < span.upperBound && span.lowerBound < time.outMS { return nil }
        }
        return top.id
    }

    /// A track an agent named for a drawn layer, checked: a picture track,
    /// not locked, with nothing on it in `span`.
    public func agentDrawnTrack(named id: String, for span: Range<Int>) -> Result<UUID, AgentToolError> {
        guard let uuid = UUID(uuidString: id), let track = track(id: uuid) else {
            return .failure(AgentToolError("There is no track \(id). read_document lists the track ids."))
        }
        guard track.kind == .video else { return .failure(AgentToolError("That is a sound track; words and shapes go on a picture track.")) }
        guard !track.isLocked else { return .failure(AgentToolError("\(track.name) is locked.")) }
        if let inTheWay = clipIDs(onTrack: uuid).compactMap({ layer(id: $0) }).first(where: { clip in
            guard let time = clip.time else { return true }
            return time.inMS < span.upperBound && span.lowerBound < time.outMS
        }) {
            return .failure(AgentToolError("It would land over \(inTheWay.name) on \(track.name). Pick another time or track, or leave track out."))
        }
        return .success(uuid)
    }

    /// The sound track a sound goes on when the agent names none: the first
    /// one from the top that is not locked, carries no clip's own sound there
    /// and has nothing on it in `span`. Nil means a new one at the bottom.
    /// Until 2026-11-28 every sound opened a track of its own (47 in reel
    /// lab 1.4) while the empty Audio track stayed empty.
    public func agentSoundTrack(for span: Range<Int>) -> UUID? {
        timelineLanes.first { track in
            guard track.kind == .audio, !track.isLocked, !linkedSound(onTrack: track.id, overlapsMS: span) else { return false }
            return !clipIDs(onTrack: track.id).contains { id in
                guard let time = layer(id: id)?.time else { return true }
                return time.inMS < span.upperBound && span.lowerBound < time.outMS
            }
        }?.id
    }

    /// The first sound track, for a sound with no moment given: it goes after
    /// the last thing there, so the same loop added again lays a bed end to end.
    public var agentFirstSoundTrack: UUID? {
        timelineLanes.first { $0.kind == .audio && !$0.isLocked }?.id
    }

    /// What landing over a track did to the clips that were there: each one
    /// taken away, or cut back, in words an agent can check.
    public func agentOverwritten(before: [UUID: (name: String, time: LayerTime)], except landed: UUID?) -> [String] {
        before.sorted { $0.value.time.inMS < $1.value.time.inMS }.compactMap { id, was in
            guard id != landed else { return nil }
            guard let now = layer(id: id)?.time else { return "\(was.name) (removed)" }
            guard now != was.time else { return nil }
            return "\(was.name) (now \(AgentDocumentRead.seconds(now.inMS)) to \(AgentDocumentRead.seconds(now.outMS)) s)"
        }
    }

    /// The clips on a track as they are, to compare after something lands.
    public func agentClipsBefore(onTrack id: UUID) -> [UUID: (name: String, time: LayerTime)] {
        var map: [UUID: (name: String, time: LayerTime)] = [:]
        for clip in clipIDs(onTrack: id) {
            if let layer = layer(id: clip), let time = layer.time { map[clip] = (layer.name, time) }
        }
        return map
    }
}

// MARK: - How loud a sound plays

/// A set_sound call: the Channel section's Volume, the Gain row, the Fades
/// section's In, Out and Curve, and the level line drawn on the timeline.
public struct AgentSoundChange: Hashable, Sendable {
    /// One point on the level line, on the video's clock.
    public struct Point: Hashable, Sendable {
        public var atMS: Int
        public var dB: Double
        /// How the line runs from this point to the next, as the Segment
        /// menu on the level line shapes it. Nil runs straight.
        public var curve: EasingCurve?
        public init(atMS: Int, dB: Double, curve: EasingCurve? = nil) {
            self.atMS = atMS
            self.dB = dB
            self.curve = curve
        }
    }

    /// The EQ row on the sound's Audio Effects list. Given, it is put on at
    /// its standard settings first when the sound has none.
    public struct EQ: Hashable, Sendable {
        public var lowCutHz: Double?
        public var lowDB: Double?
        public var highDB: Double?
        public var on: Bool?
        public init(lowCutHz: Double? = nil, lowDB: Double? = nil, highDB: Double? = nil, on: Bool? = nil) {
            self.lowCutHz = lowCutHz
            self.lowDB = lowDB
            self.highDB = highDB
            self.on = on
        }
    }

    /// The Compressor row on the sound's Audio Effects list.
    public struct Compressor: Hashable, Sendable {
        public var thresholdDB: Double?
        public var ratio: Double?
        public var on: Bool?
        public init(thresholdDB: Double? = nil, ratio: Double? = nil, on: Bool? = nil) {
            self.thresholdDB = thresholdDB
            self.ratio = ratio
            self.on = on
        }
    }

    /// One effect row: put on and set, or taken off the list.
    public enum Row<Settings: Hashable & Sendable>: Hashable, Sendable {
        case set(Settings)
        case remove
    }

    public var layer: String
    public var volumeDB: Double?
    public var gainDB: Double?
    public var fadeInMS: Int?
    public var fadeOutMS: Int?
    public var fadeCurve: EasingCurve?
    /// Replaces the level line; the fades are laid over it afterwards.
    public var level: [Point]?
    public var eq: Row<EQ>?
    public var compressor: Row<Compressor>?
    /// Noise reduction's strength, or `.remove` to take it off.
    public var noiseReduction: Row<NoiseReduction>?
    /// One stem of a piece of music (`SoundStems.swift`): the volume and
    /// level line above go on that stem, and it can be muted or soloed.
    public var stem: SoundStemPart?
    public var muted: Bool?
    public var soloed: Bool?

    public init(layer: String, volumeDB: Double? = nil, gainDB: Double? = nil, fadeInMS: Int? = nil,
                fadeOutMS: Int? = nil, fadeCurve: EasingCurve? = nil, level: [Point]? = nil,
                eq: Row<EQ>? = nil, compressor: Row<Compressor>? = nil, noiseReduction: Row<NoiseReduction>? = nil,
                stem: SoundStemPart? = nil, muted: Bool? = nil, soloed: Bool? = nil) {
        self.stem = stem
        self.muted = muted
        self.soloed = soloed
        self.eq = eq
        self.compressor = compressor
        self.noiseReduction = noiseReduction
        self.layer = layer
        self.volumeDB = volumeDB
        self.gainDB = gainDB
        self.fadeInMS = fadeInMS
        self.fadeOutMS = fadeOutMS
        self.fadeCurve = fadeCurve
        self.level = level
    }

    /// At or below this a level is silence, which has no number of decibels.
    public static let silentDB: Double = -90
    /// What silence reads back as.
    public static let silenceReadsDB: Double = -96

    static func gain(_ dB: Double) -> Double { dB <= silentDB ? 0 : AudioLevel.gain(forDecibels: dB) }

    static func dB(_ gain: Double) -> Double {
        AudioLevel.decibels(forGain: gain).map { (($0 * 10).rounded()) / 10 } ?? silenceReadsDB
    }
}

extension PhotonzDocument {

    /// The level a set_sound call leaves a layer with, or why it cannot.
    public func agentSoundLevel(_ change: AgentSoundChange) -> Result<(UUID, AudioLevel), AgentToolError> {
        func fail(_ words: String) -> Result<(UUID, AudioLevel), AgentToolError> { .failure(AgentToolError("set_sound: \(words)")) }
        guard let id = UUID(uuidString: change.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(change.layer). read_document lists each track's clips with their ids.")
        }
        guard layer.sound != nil, let time = layer.time else {
            return fail("\(layer.name) makes no sound. A sound file, or a recording with its sound still on, does.")
        }
        switch Self.agentLevel(change, of: layer, time: time, from: layer.soundLevel ?? AudioLevel()) {
        case .failure(let error): return .failure(error)
        case .success(let level): return .success((id, level))
        }
    }

    /// A set_sound call with a stem: the stem it leaves, or why it cannot.
    /// The volume and level line go on the stem's own level, measured from
    /// the clip's start as the clip's are; an EQ, a compressor, noise
    /// reduction, gain and fades are the whole clip's.
    public func agentStemChange(_ change: AgentSoundChange) -> Result<SoundStem, AgentToolError> {
        func fail(_ words: String) -> Result<SoundStem, AgentToolError> { .failure(AgentToolError("set_sound: \(words)")) }
        guard let part = change.stem else { return fail("say which stem.") }
        guard let id = UUID(uuidString: change.layer), let layer = layer(id: id), let time = layer.time else {
            return fail("there is no layer \(change.layer). read_document lists each track's clips with their ids.")
        }
        guard let stems = layer.soundStems else {
            return fail("\(layer.name) has no stems. Music made with make_music on a Mac that splits takes has them.")
        }
        guard var stem = stems.first(where: { $0.part == part }) else {
            return fail("\(layer.name) has no \(part.rawValue) stem; it has \(stems.map(\.part.rawValue).joined(separator: ", ")).")
        }
        guard change.eq == nil, change.compressor == nil, change.noiseReduction == nil, change.gainDB == nil,
              change.fadeInMS == nil, change.fadeOutMS == nil, change.fadeCurve == nil else {
            return fail("a stem takes volumeDB, level, muted and soloed; gain, fades and effects are the whole clip's, so leave stem out for them.")
        }
        if change.volumeDB != nil || change.level != nil {
            var asked = change
            asked.stem = nil
            switch Self.agentLevel(asked, of: layer, time: time, from: stem.level ?? AudioLevel()) {
            case .failure(let error): return .failure(error)
            case .success(let level): stem.level = level == AudioLevel() ? nil : level
            }
        }
        if let muted = change.muted { stem.muted = muted ? true : nil }
        if let soloed = change.soloed { stem.soloed = soloed ? true : nil }
        return .success(stem)
    }

    /// `level` with a set_sound call's volume, gain, fades, points and
    /// effects laid on it, for `layer`.
    static func agentLevel(_ change: AgentSoundChange, of layer: Layer, time: LayerTime,
                           from start: AudioLevel) -> Result<AudioLevel, AgentToolError> {
        func fail(_ words: String) -> Result<AudioLevel, AgentToolError> { .failure(AgentToolError("set_sound: \(words)")) }
        let length = layer.clipPieces?.totalLengthMS ?? time.lengthMS
        var level = start
        if let dB = change.volumeDB {
            if dB > 6 { return fail("volumeDB goes up to +6; louder than that is gainDB.") }
            level.gain = AgentSoundChange.gain(dB)
        }
        if let dB = change.gainDB {
            guard AudioLevel.clipGainRangeDB.contains(dB) else { return fail("gainDB goes from -48 to +48.") }
            level.clipGainDB = dB
        }
        let fadeIn = change.fadeInMS ?? level.fadeInMS
        let fadeOut = change.fadeOutMS ?? level.fadeOutMS(lengthMS: length)
        guard fadeIn + fadeOut <= length else {
            return fail("the fades add up to more than the \(AgentContactSheet.label(ms: length)) it plays.")
        }
        if let points = change.level {
            level.clearPoints()
            for point in points {
                let atMS = point.atMS - time.inMS
                guard (0...length).contains(atMS) else {
                    return fail("\(AgentDocumentRead.seconds(point.atMS)) s is outside \(layer.name), which plays from \(AgentDocumentRead.seconds(time.inMS)) to \(AgentDocumentRead.seconds(time.inMS + length)) s.")
                }
                level.setPoint(atMS: atMS, gain: AgentSoundChange.gain(point.dB))
            }
            // The fades it had go back on over the new line, unless the call
            // set them itself.
            if fadeIn > 0 { level.setFadeIn(fadeIn, lengthMS: length) }
            if fadeOut > 0 { level.setFadeOut(fadeOut, lengthMS: length) }
        } else {
            if let ms = change.fadeInMS { level.setFadeIn(ms, lengthMS: length) }
            if let ms = change.fadeOutMS { level.setFadeOut(ms, lengthMS: length) }
        }
        if let curve = change.fadeCurve { level.fadeCurve = curve }
        // Each point's curve shapes the stretch it starts, once the fades
        // are on, so a fade's own points do not wipe it.
        for point in change.level ?? [] {
            guard let curve = point.curve else { continue }
            guard level.setSegmentsCurve(curve, startingAt: [point.atMS - time.inMS]) else {
                return fail("the point at \(AgentDocumentRead.seconds(point.atMS)) s is the last on the line, so no stretch leaves it to curve.")
            }
        }
        if let words = Self.agentSoundEffects(change, on: &level) { return fail(words) }
        return .success(level)
    }

    /// The Audio Effects list's rows laid on `level`: nil when done, or why
    /// not in words.
    static func agentSoundEffects(_ change: AgentSoundChange, on level: inout AudioLevel) -> String? {
        func outside(_ value: Double?, _ range: ClosedRange<Double>) -> Bool { value.map { !range.contains($0) } ?? false }
        switch change.eq {
        case .remove?: level.removeEffect(.eq)
        case .set(let asked)?:
            if outside(asked.lowCutHz, SoundEQ.lowCutRangeHz) { return "eq lowCutHz goes from 20 to 400." }
            if outside(asked.lowDB, SoundEQ.shelfRangeDB) || outside(asked.highDB, SoundEQ.shelfRangeDB) {
                return "eq lowDB and highDB go from -12 to +12."
            }
            level.addEffect(.eq)
            var eq = level.eq ?? .standard
            if let hz = asked.lowCutHz { eq.lowCutHz = hz }
            if let dB = asked.lowDB { eq.lowDB = dB }
            if let dB = asked.highDB { eq.highDB = dB }
            level.eq = eq
            if let on = asked.on { level.setEffect(.eq, on: on) }
        case nil: break
        }
        switch change.compressor {
        case .remove?: level.removeEffect(.compressor)
        case .set(let asked)?:
            if outside(asked.thresholdDB, SoundCompressor.thresholdRangeDB) { return "compressor thresholdDB goes from -60 to 0." }
            if outside(asked.ratio, SoundCompressor.ratioRange) { return "compressor ratio goes from 1 to 20." }
            level.addEffect(.compressor)
            var compressor = level.compressor ?? .standard
            if let dB = asked.thresholdDB { compressor.thresholdDB = dB }
            if let ratio = asked.ratio { compressor.ratio = ratio }
            level.compressor = compressor
            if let on = asked.on { level.setEffect(.compressor, on: on) }
        case nil: break
        }
        switch change.noiseReduction {
        case .remove?: level.removeEffect(.noiseReduction)
        case .set(let strength)?:
            level.addEffect(.noiseReduction)
            level.noiseReduction = strength
            level.setEffect(.noiseReduction, on: true)
        case nil: break
        }
        return nil
    }
}

extension AgentTools {

    static let reelTools: [AgentTool] = [
        AgentTool(
            name: "set_sound",
            description: "Set how loud a sound plays and how it sounds, as the panel's Volume, Gain, Fades and Audio Effects do: volume, fades, level points with a curve on each stretch, an EQ, a compressor, noise reduction. With stem, one part of music with stems: its volume, level points (drums out for a stretch at -90 dB), muted, soloed. read_document gives it back on each clip, stems too. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The sound's or clip's layer id from read_document's tracks."],
                "volumeDB": ["type": "number", "maximum": 6, "description": "The fader, in decibels: 0 as recorded, -12 well under a voice, -90 or lower silent."],
                "gainDB": ["type": "number", "minimum": -48, "maximum": 48, "description": "Gain before the fader, in decibels, for a recording far too quiet or too loud."],
                "fadeInSeconds": ["type": "number", "minimum": 0, "description": "How long it rises out of silence at its start; 0 takes the fade away."],
                "fadeOutSeconds": ["type": "number", "minimum": 0, "description": "How long it falls into silence at its end; 0 takes the fade away."],
                "fadeCurve": ["type": "string", "description": .string("How both fades rise and fall: \(AgentKeyCurve.words).")],
                "level": ["type": "array", "description": "Replaces the level line: points it runs straight between, on the video's clock. The fades go back on over it.",
                          "items": ["type": "object", "properties": [
                              "seconds": ["type": "number", "minimum": 0, "description": "The moment, on the video's clock."],
                              "dB": ["type": "number", "maximum": 6, "description": "The level there: 0 as recorded, -90 or lower silent."],
                              "curve": ["type": "string", "description": "How the line runs from here to the next point: Hold, Ease in, Ease out, Ease in out and the other fadeCurve names. Straight when left out."],
                          ], "required": ["seconds", "dB"], "additionalProperties": false]],
                "eq": ["description": "An EQ on the sound, false to take it off. Put on at a low cut of 80 Hz when it has none.",
                       "anyOf": [["type": "boolean"], ["type": "object", "properties": [
                           "lowCutHz": ["type": "number", "minimum": 20, "maximum": 400, "description": "Everything under this is cut: 80 takes rumble from under a voice."],
                           "lowDB": ["type": "number", "minimum": -12, "maximum": 12, "description": "The body, under 150 Hz: up warms, down thins."],
                           "highDB": ["type": "number", "minimum": -12, "maximum": 12, "description": "The air, over 5 kHz: up brightens, down softens."],
                           "on": ["type": "boolean", "description": "false stops it and keeps its settings."],
                       ], "additionalProperties": false]]],
                "compressor": ["description": "A compressor that evens out loud and quiet, false to take it off. Put on at -18 dB, 3:1 when it has none.",
                               "anyOf": [["type": "boolean"], ["type": "object", "properties": [
                                   "thresholdDB": ["type": "number", "minimum": -60, "maximum": 0, "description": "Where turning down starts."],
                                   "ratio": ["type": "number", "minimum": 1, "maximum": 20, "description": "How hard: 3 is gentle, 8 squashes."],
                                   "on": ["type": "boolean", "description": "false stops it and keeps its settings."],
                               ], "additionalProperties": false]]],
                "noiseReduction": ["type": "string", "enum": .array((NoiseReduction.allCases.map(\.rawValue) + ["off"]).map { .string($0) }),
                                   "description": "Takes hiss, hum and room tone out from under a voice; off takes it away."],
                "stem": ["type": "string",
                         "description": "One part of music with stems, as read_document lists them: drums, bass, chords or lead. volumeDB, level, muted and soloed then go on that part alone."],
                "muted": ["type": "boolean", "description": "With stem: true silences that part, false brings it back."],
                "soloed": ["type": "boolean", "description": "With stem: true plays only the soloed parts of the clip."],
            ], required: ["layer"])),
        AgentTool(
            name: "add_lens",
            description: "Draw a lens with the Lens tool: a box that changes what is under it. spotlight dims and softens everything outside the box (a rectangle or an ellipse); blur, pixelate, greyscale, invert, brightness and colorGrade change what is inside. With layer, change a lens already there. On a video it takes seconds, lengthSeconds and track like add_text. One undo step.",
            inputSchema: schema(timePlacementProperties.merging([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d1. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "A lens's id from read_document, to change it rather than draw a new one."],
                "frame": boxProperty("The box, in canvas points from the top left. Needed for a new lens."),
                "does": ["type": "string", "enum": .array(LensAdjustment.allCases.map { .string($0.rawValue) }),
                         "description": "What it does. blur when left out on a new lens."],
                "amount": ["type": "number", "description": "How hard: blur 1 to 60 points, pixelate 2 to 80, greyscale 0 to 1, brightness -1 to 1."],
                "dim": ["type": "number", "minimum": 0, "maximum": 100, "description": "A spotlight: how much darker the rest is, in percent. 50 when left out."],
                "softness": ["type": "number", "minimum": 0, "maximum": 60, "description": "A spotlight: how much the rest is blurred, in points. 4 when left out."],
                "feather": ["type": "number", "minimum": 0, "maximum": 120, "description": "A spotlight: how soft its edge is, in points. 0 is hard."],
                "shape": ["type": "string", "enum": .array(SpotlightShape.allCases.map { .string($0.rawValue) }),
                          "description": "A spotlight's outline. rectangle when left out."],
                "radius": ["type": "number", "minimum": 0, "maximum": 400,
                           "description": "How round the box's corners are, in points: a spotlight lights, and Lift Out lifts, a box with these corners. Match the card or control under it."],
                "name": ["type": "string", "description": "The layer's name in the Layers list."],
            ]) { $1 })),
        AgentTool(
            name: "set_effect",
            description: "Change an effect added with run_command add_effect, as its row in the panel does: a material's finish, roundness and thickness, a bloom's amount, halation and fringe, grain's amount, motion blur's shutter, a glow's colour, size, softness and strength, a blur's radius and whether it blurs the layer or what is behind it. effect counts from 0 in read_document's effects. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d1. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The layer's id from read_document."],
                "effect": ["type": "integer", "minimum": 0, "maximum": 99, "description": "Which effect, counting from 0 in the order read_document lists them."],
                "on": ["type": "boolean", "description": "Switch it on or off; off keeps its settings. Works on a shadow, border or colour grade too."],
                "amount": ["type": "number", "minimum": 0, "maximum": 100, "description": "Grain: how much, 0 to 100. Bloom: how much glow spreads round the brightest parts, 0 to 100."],
                "shutter": ["type": "number", "minimum": 0, "maximum": 360, "description": "Motion blur: the shutter angle in degrees, 180 a film camera's, 360 the most smear."],
                "radius": ["type": "number", "minimum": 0, "maximum": 100, "description": "Blur: how soft, in points. Glow: its softness, 0 to 40."],
                "size": ["type": "number", "minimum": 0, "maximum": 40, "description": "Glow: how far it spreads, in points."],
                "color": ["type": "string", "description": "Glow: its colour, #RRGGBB."],
                "opacity": ["type": "number", "minimum": 0, "maximum": 100, "description": "Glow: how strong, in percent."],
                "brightness": ["type": "number", "minimum": 1, "maximum": 60, "description": "Glow of a solid under a real light: how many times brighter than a lit panel it shines at 100 percent. 1 keeps words on it legible; 10 to 40 is a lamp, a spark or a filament, hot enough to bloom and to light what it passes."],
                "behind": ["type": "boolean", "description": "Blur: true blurs what is behind the layer (frosted glass), false the layer itself."],
                "zoom": ["type": "number", "minimum": 100, "maximum": 150, "description": "Blur behind: how much bigger what is behind is drawn, in percent."],
                "halation": ["type": "number", "minimum": 0, "maximum": 100, "description": "Bloom: film's warm red fringe round bright edges, in percent."],
                "fringe": ["type": "number", "minimum": 0, "maximum": 100, "description": "Bloom: red and blue split toward the corners (chromatic aberration), in percent."],
                "finish": ["type": "string", "enum": .array(MaterialFinish.allCases.map { .string($0.rawValue) }),
                           "description": "Material: what the solid is made of, lit by the scene light (set_light)."],
                "roundness": ["type": "number", "minimum": -1, "maximum": 400,
                              "description": "Material: how far in from the edge the surface curves, in points; -1 curves the whole shorter half (a circle becomes a sphere), or a thin bevel on glass."],
                "thickness": ["type": "number", "minimum": -1, "maximum": 200,
                              "description": "Material: how thick the layer stands once turned in space, in points; its sides show along the edges that come toward the camera, lit by the scene light. -1 is the finish's own: a twentieth of the short side for glass, none for the rest."],
            ], required: ["layer", "effect"])),
    ]

    static let reelToolNames: Set<String> = Set(reelTools.map(\.name))

    static func reelRequest(_ name: String, _ args: [String: AgentJSON],
                            document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        func ms(_ json: AgentJSON?) -> Int? { json?.doubleValue.map { Int(($0 * 1000).rounded()) } }
        let layer = args["layer"]?.stringValue
        switch name {
        case "set_sound":
            var curve: EasingCurve?
            if let word = args["fadeCurve"]?.stringValue {
                guard let named = AgentKeyCurve.curve(named: word) else {
                    return fail("there is no curve called \(word). The curves are \(AgentKeyCurve.words).")
                }
                curve = named
            }
            var points: [AgentSoundChange.Point]?
            if let list = args["level"]?.arrayValue {
                var made: [AgentSoundChange.Point] = []
                for json in list {
                    guard let at = ms(json["seconds"]), let dB = json["dB"]?.doubleValue else { continue }
                    var segment: EasingCurve?
                    if let word = json["curve"]?.stringValue {
                        guard let named = AgentKeyCurve.curve(named: word) else {
                            return fail("there is no curve called \(word). The curves are \(AgentKeyCurve.words).")
                        }
                        segment = named
                    }
                    made.append(AgentSoundChange.Point(atMS: at, dB: dB, curve: segment))
                }
                points = made.sorted { $0.atMS < $1.atMS }
            }
            var change = AgentSoundChange(layer: layer ?? "", volumeDB: args["volumeDB"]?.doubleValue,
                                          gainDB: args["gainDB"]?.doubleValue, fadeInMS: ms(args["fadeInSeconds"]),
                                          fadeOutMS: ms(args["fadeOutSeconds"]), fadeCurve: curve, level: points)
            if let eq = args["eq"] {
                if eq.boolValue == false { change.eq = .remove } else {
                    change.eq = .set(AgentSoundChange.EQ(lowCutHz: eq["lowCutHz"]?.doubleValue, lowDB: eq["lowDB"]?.doubleValue,
                                                         highDB: eq["highDB"]?.doubleValue, on: eq["on"]?.boolValue))
                }
            }
            if let compressor = args["compressor"] {
                if compressor.boolValue == false { change.compressor = .remove } else {
                    change.compressor = .set(AgentSoundChange.Compressor(thresholdDB: compressor["thresholdDB"]?.doubleValue,
                                                                         ratio: compressor["ratio"]?.doubleValue,
                                                                         on: compressor["on"]?.boolValue))
                }
            }
            if let word = args["noiseReduction"]?.stringValue {
                if word.lowercased() == "off" { change.noiseReduction = .remove }
                else if let strength = NoiseReduction(rawValue: word.lowercased()) { change.noiseReduction = .set(strength) }
                else { return fail("noiseReduction is light, medium, strong or off.") }
            }
            if let word = args["stem"]?.stringValue {
                guard let part = SoundStemPart(word: word) else {
                    return fail("there is no stem called \(word). The stems are \(SoundStemPart.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                change.stem = part
            }
            change.muted = args["muted"]?.boolValue
            change.soloed = args["soloed"]?.boolValue
            if change.stem == nil, change.muted != nil || change.soloed != nil {
                return fail("muted and soloed are a stem's: say which stem (drums, bass, chords or lead). A whole track is muted from its header.")
            }
            var bare = AgentSoundChange(layer: change.layer)
            bare.stem = change.stem
            guard change != bare else {
                return fail("say volumeDB, gainDB, fadeInSeconds, fadeOutSeconds, fadeCurve, level, eq, compressor, noiseReduction, muted or soloed.")
            }
            return .success(.setSound(document: document, change: change))
        case "add_lens":
            var call = AgentLensCall(layer: layer, frame: region(args["frame"]),
                                     adjustment: args["does"]?.stringValue.flatMap(LensAdjustment.init(rawValue:)),
                                     amount: args["amount"]?.doubleValue.map { CGFloat($0) },
                                     dim: args["dim"]?.doubleValue.map { CGFloat($0 / 100) },
                                     softness: args["softness"]?.doubleValue.map { CGFloat($0) },
                                     feather: args["feather"]?.doubleValue.map { CGFloat($0) },
                                     shape: args["shape"]?.stringValue.flatMap(SpotlightShape.init(rawValue:)),
                                     name: args["name"]?.stringValue)
            call.cornerRadius = args["radius"]?.doubleValue.map { CGFloat($0) }
            call.placement = timePlacement(args)
            if layer == nil {
                guard let frame = call.frame else { return fail("a new lens needs a frame.") }
                guard frame.width >= LensBuilder.minimumSide, frame.height >= LensBuilder.minimumSide else {
                    return fail("the frame needs a width and height of at least \(Int(LensBuilder.minimumSide)).")
                }
            }
            return .success(.addLens(document: document, lens: call))
        case "set_effect":
            var color: String?
            if let said = args["color"]?.stringValue {
                guard case .hex(let hex)? = AgentInk(said) else { return fail("color is \(said); give a colour as #RRGGBB.") }
                color = hex
            }
            var change = AgentEffectChange(
                layer: layer ?? "", index: args["effect"]?.intValue ?? 0, on: args["on"]?.boolValue,
                amount: args["amount"]?.doubleValue, shutter: args["shutter"]?.doubleValue,
                radius: args["radius"]?.doubleValue, size: args["size"]?.doubleValue, colorHex: color,
                opacity: args["opacity"]?.doubleValue.map { $0 / 100 }, brightness: args["brightness"]?.doubleValue, behind: args["behind"]?.boolValue,
                zoom: args["zoom"]?.doubleValue)
            if let word = args["finish"]?.stringValue {
                guard let finish = MaterialFinish(rawValue: word) else {
                    return fail("there is no finish called \(word). The finishes are \(MaterialFinish.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                change.finish = finish
            }
            change.roundness = args["roundness"]?.doubleValue
            change.thickness = args["thickness"]?.doubleValue
            change.halation = args["halation"]?.doubleValue
            change.fringe = args["fringe"]?.doubleValue
            guard !change.changesNothing else { return fail("say what changes: on, amount, shutter, radius, size, color, opacity, brightness, behind, zoom, finish, roundness, thickness, halation or fringe.") }
            return .success(.setEffect(document: document, change: change))
        default:
            return .failure(AgentToolError("There is no tool called \(name).", isUnknownTool: true))
        }
    }
}

// MARK: - A lens

/// An add_lens call: a new lens in a box, or a change to one already there.
public struct AgentLensCall: Hashable, Sendable {
    public var layer: String?
    public var frame: CGRect?
    public var adjustment: LensAdjustment?
    public var amount: CGFloat?
    public var dim: CGFloat?
    public var softness: CGFloat?
    public var feather: CGFloat?
    public var shape: SpotlightShape?
    public var name: String?
    /// How round the box's corners are, in points.
    public var cornerRadius: CGFloat?
    public var placement = AgentTimePlacement()

    public init(layer: String? = nil, frame: CGRect? = nil, adjustment: LensAdjustment? = nil, amount: CGFloat? = nil,
                dim: CGFloat? = nil, softness: CGFloat? = nil, feather: CGFloat? = nil,
                shape: SpotlightShape? = nil, name: String? = nil) {
        self.layer = layer
        self.frame = frame
        self.adjustment = adjustment
        self.amount = amount
        self.dim = dim
        self.softness = softness
        self.feather = feather
        self.shape = shape
        self.name = name
    }

    /// `content` with this call's settings laid on it.
    public func applied(to content: LensContent) -> LensContent {
        var lens = content
        if let adjustment { lens.adjustment = adjustment }
        if let amount { lens.setAmount(amount, for: lens.adjustment) }
        if let dim { lens.setSpotlightDim(dim) }
        if let softness { lens.setSpotlightBlur(softness) }
        if let feather { lens.setSpotlightFeather(feather) }
        if let shape { lens.spotlightShape = shape }
        return lens
    }

    /// The new lens layer this call draws on a canvas, nil where its box
    /// falls off the canvas or is a stray click.
    public func newLayer(canvas: CGSize) -> Layer? {
        guard let frame else { return nil }
        let content = applied(to: LensContent(adjustment: adjustment ?? .blur))
        guard var layer = LensBuilder.layer(from: frame.origin, to: CGPoint(x: frame.maxX, y: frame.maxY), canvas: canvas,
                                            adjustment: content.adjustment, content: content) else { return nil }
        if let name { layer.name = name }
        if let cornerRadius { layer.style.cornerRadius = max(0, cornerRadius) }
        return layer
    }
}

// MARK: - An added effect's settings

/// A set_effect call: one effect's row in the panel.
public struct AgentEffectChange: Hashable, Sendable {
    public var layer: String
    public var index: Int
    public var on: Bool?
    public var amount: Double?
    public var shutter: Double?
    public var radius: Double?
    public var size: Double?
    public var colorHex: String?
    public var opacity: Double?
    public var brightness: Double?
    public var behind: Bool?
    public var zoom: Double?
    /// Material: what it is made of.
    public var finish: MaterialFinish?
    /// Material: how far in from the edge it curves, in points.
    public var roundness: Double?
    /// Material: how thick it stands once turned, in points; below nought
    /// is the finish's own.
    public var thickness: Double?
    /// Bloom: film's red fringe round a bright edge, in percent.
    public var halation: Double?
    /// Bloom: red and blue split toward the corners, in percent.
    public var fringe: Double?

    public init(layer: String, index: Int, on: Bool? = nil, amount: Double? = nil, shutter: Double? = nil,
                radius: Double? = nil, size: Double? = nil, colorHex: String? = nil, opacity: Double? = nil, brightness: Double? = nil,
                behind: Bool? = nil, zoom: Double? = nil) {
        self.layer = layer
        self.index = index
        self.on = on
        self.amount = amount
        self.shutter = shutter
        self.radius = radius
        self.size = size
        self.colorHex = colorHex
        self.opacity = opacity
        self.brightness = brightness
        self.behind = behind
        self.zoom = zoom
    }

    var changesNothing: Bool {
        on == nil && amount == nil && shutter == nil && radius == nil && size == nil && colorHex == nil
            && opacity == nil && brightness == nil && behind == nil && zoom == nil && finish == nil && roundness == nil
            && thickness == nil && halation == nil && fringe == nil
    }
}

extension LayerStyle {

    /// This style with one effect changed as a set_effect call says, or why it
    /// cannot be: a setting the effect does not have is refused by name.
    public func agentChangingEffect(_ change: AgentEffectChange) -> Result<LayerStyle, AgentToolError> {
        func fail(_ words: String) -> Result<LayerStyle, AgentToolError> { .failure(AgentToolError("set_effect: \(words)")) }
        guard effects.indices.contains(change.index) else {
            return fail(effects.isEmpty ? "it has no effects; run_command add_effect adds one."
                        : "it has \(effects.count) effects; effect goes from 0 to \(effects.count - 1).")
        }
        var style = self
        let effect = effects[change.index]
        let title = effect.kind.title
        func refuse(_ fields: [(String, Bool)]) -> String? {
            fields.first { $0.1 }.map { "\(title) has no \($0.0)." }
        }
        if effect.kind != .material,
           let words = refuse([("finish", change.finish != nil), ("roundness", change.roundness != nil),
                               ("thickness", change.thickness != nil)]) { return fail(words) }
        if effect.kind != .bloom,
           let words = refuse([("halation", change.halation != nil), ("fringe", change.fringe != nil)]) { return fail(words) }
        switch effect {
        case .sparks(var sparks):
            if [change.shutter, change.radius, change.size, change.opacity, change.zoom].contains(where: { $0 != nil }) || change.behind != nil {
                return fail("a \(sparks.kind.title.lowercased()) has no such setting; set_sparks changes the rest of it.")
            }
            if let amount = change.amount { sparks.amount = SparksEffect.held(amount, SparksEffect.amountRange) }
            if let color = change.colorHex { sparks.colorHex = color }
            if let brightness = change.brightness { sparks.brightness = SparksEffect.held(brightness, SparksEffect.brightnessRange) }
            if let on = change.on { sparks.isOn = on }
            style.effects[change.index] = .sparks(sparks)
        case .bloom(var bloom):
            if let words = refuse([("shutter", change.shutter != nil), ("radius", change.radius != nil),
                                   ("size", change.size != nil), ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil),
                                   ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) { return fail(words) }
            if let amount = change.amount { bloom.amount = BloomEffect.held(amount) }
            if let halation = change.halation { bloom.halation = BloomEffect.held(halation) }
            if let fringe = change.fringe { bloom.fringe = BloomEffect.held(fringe) }
            if let on = change.on { bloom.isOn = on }
            style.effects[change.index] = .bloom(bloom)
        case .material(var material):
            if let words = refuse([("amount", change.amount != nil), ("shutter", change.shutter != nil), ("radius", change.radius != nil),
                                   ("size", change.size != nil), ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil),
                                   ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) { return fail(words) }
            if let finish = change.finish { material.finish = finish }
            if let roundness = change.roundness {
                material = MaterialEffect(finish: material.finish, roundness: roundness < 0 ? nil : roundness,
                                          isOn: material.isOn, thickness: material.thickness)
            }
            if let thickness = change.thickness {
                material = MaterialEffect(finish: material.finish, roundness: material.roundness,
                                          isOn: material.isOn, thickness: thickness < 0 ? nil : thickness)
            }
            if let on = change.on { material.isOn = on }
            style.effects[change.index] = .material(material)
        case .grain(var grain):
            if let words = refuse([("shutter", change.shutter != nil), ("radius", change.radius != nil), ("size", change.size != nil),
                                   ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil),
                                   ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) { return fail(words) }
            if let amount = change.amount { grain.amount = min(max(amount, 0), 100) }
            if let on = change.on { grain.isOn = on }
            style.effects[change.index] = .grain(grain)
        case .motionBlur(var blur):
            if let words = refuse([("amount", change.amount != nil), ("radius", change.radius != nil), ("size", change.size != nil),
                                   ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil),
                                   ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) { return fail(words) }
            if let shutter = change.shutter { blur = MotionBlurEffect(shutterAngle: shutter, isOn: blur.isOn) }
            if let on = change.on { blur.isOn = on }
            style.effects[change.index] = .motionBlur(blur)
        case .glow(var glow):
            if let words = refuse([("amount", change.amount != nil), ("shutter", change.shutter != nil),
                                   ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) { return fail(words) }
            if let radius = change.radius {
                glow.radius = min(max(CGFloat(radius), GlowEffect.softnessRange.lowerBound), GlowEffect.softnessRange.upperBound)
            }
            if let size = change.size {
                glow.size = min(max(CGFloat(size), GlowEffect.sizeRange.lowerBound), GlowEffect.sizeRange.upperBound)
            }
            if let color = change.colorHex { glow.colorHex = color }
            if let opacity = change.opacity { glow.opacity = min(max(opacity, 0), 1) }
            if let brightness = change.brightness {
                glow.brightness = brightness > 1 ? min(brightness, GlowEffect.brightnessRange.upperBound) : nil
            }
            if let on = change.on { glow.isOn = on }
            style.effects[change.index] = .glow(glow)
        case .blur(var blur):
            if let words = refuse([("amount", change.amount != nil), ("shutter", change.shutter != nil), ("size", change.size != nil),
                                   ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil)]) { return fail(words) }
            if let radius = change.radius { blur.radius = CGFloat(max(0, radius)) }
            if let behind = change.behind { blur.kind = behind ? .background : .layer }
            if let zoom = change.zoom { blur = BlurEffect(radius: blur.radius, isOn: blur.isOn, kind: blur.kind, zoom: zoom) }
            if let on = change.on { blur.isOn = on }
            style.effects[change.index] = .blur(blur)
        case .shadow, .border, .colorGrade:
            guard let on = change.on,
                  refuse([("amount", change.amount != nil), ("shutter", change.shutter != nil), ("radius", change.radius != nil),
                          ("size", change.size != nil), ("color", change.colorHex != nil), ("opacity", change.opacity != nil), ("brightness", change.brightness != nil),
                          ("behind", change.behind != nil), ("zoom", change.zoom != nil)]) == nil else {
                let how = effect.kind == .colorGrade ? "set_keys with \(MotionProperty.gradeProperties.map(\.rawValue).joined(separator: ", "))"
                    : "set_layer's shadow and border fields"
                return fail("\(title)'s settings are set with \(how); set_effect only switches it on or off.")
            }
            // The row's switch: off keeps every setting and stops drawing it.
            style.updateEffect(at: change.index) { $0.isOn = on }
        }
        return .success(style)
    }
}

// MARK: - Read back

extension AgentDocumentRead {

    /// How loud a clip plays, when anybody has touched it.
    public struct Sound: Codable, Hashable, Sendable {
        public var volumeDB: Double?
        public var gainDB: Double?
        public var fadeInSeconds: Double?
        public var fadeOutSeconds: Double?
        public var fadeCurve: String?
        /// The level line on the video's clock, fades included.
        public var level: [LevelPoint]?
        public var eq: EQRead?
        public var compressor: CompressorRead?
        /// light, medium or strong.
        public var noiseReduction: String?
        /// The Audio Effects rows whose switch is off: kept, and not heard.
        public var effectsOff: [String]?
    }

    public struct LevelPoint: Codable, Hashable, Sendable {
        public var seconds: Double
        public var dB: Double
        /// How the line runs to the next point, where it is not straight.
        public var curve: String?
    }

    public struct EQRead: Codable, Hashable, Sendable {
        public var lowCutHz: Double
        public var lowDB: Double
        public var highDB: Double
    }

    public struct CompressorRead: Codable, Hashable, Sendable {
        public var thresholdDB: Double
        public var ratio: Double
    }

    /// A clip's picture fades.
    public struct Fade: Codable, Hashable, Sendable {
        public var inSeconds: Double?
        public var outSeconds: Double?
        /// The curve both fades run on, where it is not straight (set_clip).
        public var curve: String?
    }

    /// An effect's settings, for the effects set_effect changes.
    public struct EffectSettings: Codable, Hashable, Sendable {
        public var effect: Int
        public var kind: String
        public var on: Bool?
        public var amount: Double?
        public var shutter: Double?
        public var radius: Double?
        public var size: Double?
        public var color: String?
        public var opacity: Double?
        public var brightness: Double?
        public var behind: Bool?
        public var zoom: Double?
        /// A colour grade's values, in set_keys' property names and units:
        /// temperature and tint -100 to 100, exposure in stops, contrast
        /// -100 to 100, saturation in percent (100 as recorded).
        public var gradeTemperature: Double?
        public var gradeTint: Double?
        public var gradeExposure: Double?
        public var gradeContrast: Double?
        public var gradeSaturation: Double?
        /// The values a look sets, each read only when off its middle: the
        /// three tone wheels -100 to 100, the kept hue in degrees with how
        /// far the rest fall to grey in percent, and the vignette in percent.
        public var gradeLift: Double?
        public var gradeGamma: Double?
        public var gradeGain: Double?
        public var gradeAccentHue: Double?
        public var gradeAccent: Double?
        public var gradeVignette: Double?
        /// A bloom's halation and fringe in percent (its glow is `amount`).
        public var halation: Double?
        public var fringe: Double?
        /// A material's finish (matte, glossy, frosted, glass) and its curve
        /// in points, nil where it curves the whole of its shorter half (a
        /// thin bevel on glass), and its thickness, nil where it is the
        /// finish's own.
        public var finish: String?
        public var roundness: Double?
        public var thickness: Double?
        /// A trail's or a burst's life in seconds, spread and gravity in
        /// percent, and the part it comes from; when a burst fires, and the
        /// moments it does on the video's clock (the first 64).
        public var life: Double?
        public var spread: Double?
        public var gravity: Double?
        public var part: String?
        public var fires: String?
        public var firesAt: [Double]?
    }

    public static func sound(of layer: PhotonzCore.Layer) -> Sound? {
        guard layer.sound != nil, let level = layer.soundLevel, !level.isUntouched, let time = layer.time else { return nil }
        let length = layer.clipPieces?.totalLengthMS ?? time.lengthMS
        let fadeIn = level.fadeInMS, fadeOut = level.fadeOutMS(lengthMS: length)
        return Sound(volumeDB: level.gain == AudioLevel.unityGain ? nil : AgentSoundChange.dB(level.gain),
                     gainDB: level.clipGainDB == 0 ? nil : tidy(level.clipGainDB),
                     fadeInSeconds: fadeIn > 0 ? seconds(fadeIn) : nil,
                     fadeOutSeconds: fadeOut > 0 ? seconds(fadeOut) : nil,
                     fadeCurve: level.fadeCurve == .linear ? nil : AgentKeyCurve.word(level.fadeCurve),
                     level: level.points.isEmpty ? nil : level.points.map {
                         LevelPoint(seconds: seconds(time.inMS + $0.atMS), dB: AgentSoundChange.dB($0.gain),
                                    curve: $0.curve.map(AgentKeyCurve.word))
                     },
                     eq: level.eq.map { EQRead(lowCutHz: tidy($0.lowCutHz), lowDB: tidy($0.lowDB), highDB: tidy($0.highDB)) },
                     compressor: level.compressor.map { CompressorRead(thresholdDB: tidy($0.thresholdDB), ratio: tidy($0.ratio)) },
                     noiseReduction: level.noiseReduction?.rawValue,
                     effectsOff: level.effectsOff.isEmpty ? nil : level.effectsOff.map(\.rawValue).sorted())
    }

    static func fade(of layer: PhotonzCore.Layer) -> Fade? {
        guard let fade = layer.shownPictureFade, fade.inMS > 0 || fade.outMS > 0 else { return nil }
        return Fade(inSeconds: fade.inMS > 0 ? seconds(fade.inMS) : nil, outSeconds: fade.outMS > 0 ? seconds(fade.outMS) : nil,
                    curve: fade.curve.map(AgentKeyCurve.word))
    }

    public static func effectSettings(of layer: PhotonzCore.Layer, in document: PhotonzDocument? = nil) -> [EffectSettings]? {
        let list: [EffectSettings] = layer.style.effects.enumerated().compactMap { index, effect in
            switch effect {
            case .sparks(let sparks):
                var read = EffectSettings(effect: index, kind: sparks.kind.rawValue, on: sparks.isOn ? nil : false,
                                          amount: tidy(sparks.amount), color: sparks.colorHex,
                                          brightness: tidy(sparks.brightness))
                read.life = tidy(sparks.life)
                read.spread = tidy(sparks.spread)
                read.gravity = tidy(sparks.gravity)
                read.part = sparks.part.flatMap { id in layer.model?.modeled?.partTree.node(id)?.name }
                if sparks.kind == .burst {
                    read.fires = sparks.fires.agentWord
                    // They are on the clock of the clip it is in.
                    read.firesAt = layer.burstMomentsMS(sparks).compactMap { ms in
                        document.map { $0.documentMS(layer.id, atKeyClockMS: ms) } ?? ms
                    }.prefix(64).map { seconds($0) }
                }
                return read
            case .material(let material):
                var read = EffectSettings(effect: index, kind: "material", on: material.isOn ? nil : false)
                read.finish = material.finish.rawValue
                read.roundness = material.roundness.map(tidy)
                read.thickness = material.thickness.map(tidy)
                return read
            case .grain(let grain):
                return EffectSettings(effect: index, kind: "grain", on: grain.isOn ? nil : false, amount: tidy(grain.amount))
            case .motionBlur(let blur):
                return EffectSettings(effect: index, kind: "motionBlur", on: blur.isOn ? nil : false, shutter: tidy(blur.shutterAngle))
            case .glow(let glow):
                return EffectSettings(effect: index, kind: "glow", on: glow.isOn ? nil : false, radius: tidy(glow.radius),
                                      size: tidy(glow.size), color: glow.colorHex, opacity: tidy(glow.opacity * 100),
                                      brightness: glow.shownBrightness == 1 ? nil : tidy(glow.shownBrightness))
            case .blur(let blur):
                return EffectSettings(effect: index, kind: "blur", on: blur.isOn ? nil : false, radius: tidy(blur.radius),
                                      behind: blur.kind == .background ? true : nil, zoom: blur.zoom == 100 ? nil : tidy(blur.zoom))
            case .colorGrade(let grade):
                var read = EffectSettings(effect: index, kind: "colorGrade", on: grade.isOn ? nil : false)
                read.gradeTemperature = tidy(grade.temperature)
                read.gradeTint = tidy(grade.tint)
                read.gradeExposure = tidy(grade.exposure)
                read.gradeContrast = tidy(grade.contrast)
                read.gradeSaturation = tidy(grade.saturation)
                func offMiddle(_ value: Double) -> Double? { value == 0 ? nil : tidy(value) }
                read.gradeLift = offMiddle(grade.lift)
                read.gradeGamma = offMiddle(grade.gamma)
                read.gradeGain = offMiddle(grade.gain)
                read.gradeAccent = offMiddle(grade.accent)
                read.gradeAccentHue = grade.accent == 0 ? nil : tidy(grade.accentHue)
                read.gradeVignette = offMiddle(grade.vignette)
                return read
            case .bloom(let bloom):
                var read = EffectSettings(effect: index, kind: "bloom", on: bloom.isOn ? nil : false, amount: tidy(bloom.amount))
                read.halation = bloom.halation == 0 ? nil : tidy(bloom.halation)
                read.fringe = bloom.fringe == 0 ? nil : tidy(bloom.fringe)
                return read
            case .shadow(let shadow):
                return shadow.isOn ? nil : EffectSettings(effect: index, kind: "shadow", on: false)
            case .border(let border):
                return border.isOn ? nil : EffectSettings(effect: index, kind: "border", on: false)
            }
        }
        return list.isEmpty ? nil : list
    }

    /// A lens's settings, in the words add_lens takes.
    public struct LensRead: Codable, Hashable, Sendable {
        public var does: String
        public var amount: Double?
        public var dim: Double?
        public var softness: Double?
        public var feather: Double?
        public var shape: String?
    }

    static func lens(of layer: PhotonzCore.Layer) -> LensRead? {
        guard let lens = layer.lens else { return nil }
        guard lens.adjustment == .spotlight else {
            return LensRead(does: lens.adjustment.rawValue,
                            amount: lens.adjustment.settingTitle == nil ? nil : tidy(Double(lens.amount)))
        }
        return LensRead(does: lens.adjustment.rawValue, dim: tidy(Double(lens.spotlightDim) * 100),
                        softness: tidy(Double(lens.spotlightBlur)), feather: tidy(Double(lens.spotlightFeather)),
                        shape: lens.spotlightShape.rawValue)
    }
}

// MARK: - A still, a background and a clip's length

extension LiveLook {

    /// The background `word` names: its title ("Light Leaks") or its own
    /// name ("lightLeaks"), however it is cased or spaced.
    public static func named(_ word: String) -> LiveLook? {
        let squeezed = { (text: String) in text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let wanted = squeezed(word)
        return allCases.first { squeezed($0.title) == wanted || squeezed($0.rawValue) == wanted }
    }
}

/// How much of a recording an agent's add_clip keeps (`lengthSeconds`): its
/// start, so a clip asked for four seconds covers four seconds of the track
/// and nothing after. Until 2026-11-30 a recording landed whole and cut every
/// later clip it covered before it could be trimmed (reel lab 3, A06 erased
/// by A05 landing at its full length).
public enum AgentClipLength {
    public static func keep(askedMS: Int?, recordingMS: Int) -> Result<Int, AgentToolError> {
        guard let askedMS else { return .success(recordingMS) }
        guard askedMS >= LayerTime.shortestMS else { return .failure(AgentToolError("lengthSeconds is too short to see.")) }
        guard askedMS <= recordingMS else {
            return .failure(AgentToolError("The recording is \(AgentContactSheet.label(ms: recordingMS)) long; lengthSeconds cannot be longer."))
        }
        return .success(askedMS)
    }
}

extension PhotonzDocument {

    /// Where an agent's still picture or Library background lands: the way
    /// one let go on the timeline does (`PictureClip`, `backgroundLanding`),
    /// with the moment and track said outright instead of read off a pointer.
    ///
    /// On a track named, into the cut there, over what it covers, so a card
    /// can be a shot between two recordings. With none, over the footage:
    /// on the top row of pictures and words when that is free then, so a run
    /// of cards shares one row, and on a new Gfx track over everything
    /// otherwise. Never onto a recording's own track unasked.
    ///
    /// `behind` lays it under every picture track instead, as a backdrop:
    /// on the bottom picture row when that holds only stills and backdrops
    /// and is free then, else on a new row straight under it.
    public func agentStillLanding(atMS start: Int, lengthMS: Int, track named: UUID?,
                                  behind: Bool = false) -> Result<ClipLanding, AgentToolError> {
        let end = documentDurationMS
        guard lengthMS >= LayerTime.shortestMS else { return .failure(AgentToolError("lengthSeconds is too short to see.")) }
        guard start >= 0, start < max(end, 1) else {
            return .failure(AgentToolError("The video is \(AgentContactSheet.label(ms: end)) long; a picture starts inside it."))
        }
        if behind, named != nil {
            return .failure(AgentToolError("behind lays it under every picture track; leave track out."))
        }
        if let named {
            guard let track = track(id: named) else {
                return .failure(AgentToolError("There is no track \(named.uuidString). read_document lists the track ids."))
            }
            guard track.kind == .video else {
                return .failure(AgentToolError("That is a sound track; a picture goes on a picture track, or leave track out."))
            }
            guard !track.isLocked else { return .failure(AgentToolError("\(track.name) is locked.")) }
            let landing = clipLanding(kind: .video, lengthMS: lengthMS, atMS: start, over: .onto(named), edit: .overwrite)
            guard landing.allowed else {
                return .failure(AgentToolError("\(track.name) holds a layer that runs the whole video; pick another track, or leave track out."))
            }
            return .success(landing)
        }
        if behind {
            let tracks = timelineTracks
            guard let bottom = tracks.lastIndex(where: { $0.kind == .video }) else {
                return .success(titleLanding(lengthMS: lengthMS, atMS: start, over: nil,
                                             newTrackNamed: DocumentTrack.graphicsTrackName))
            }
            let row = tracks[bottom]
            let span = start..<(start + lengthMS)
            let clips = clipIDs(onTrack: row.id).compactMap { layer(id: $0) }
            let onlyStills = !clips.isEmpty && clips.allSatisfy { !$0.hasMediaBehindIt && !$0.isGroup }
            let free = !clips.contains { clip in
                guard let time = clip.time else { return true }
                return time.inMS < span.upperBound && span.lowerBound < time.outMS
            }
            if onlyStills, free, !row.isLocked {
                return .success(ClipLanding(target: .onto(row.id), startMS: start, lengthMS: lengthMS, edit: .overwrite,
                                            trackName: row.name, allowed: true))
            }
            return .success(titleLanding(lengthMS: lengthMS, atMS: start, over: .newTrack(at: bottom + 1),
                                         newTrackNamed: DocumentTrack.graphicsTrackName))
        }
        if let top = agentOverlayTrack(for: start..<(start + lengthMS)), let track = track(id: top) {
            return .success(ClipLanding(target: .onto(top), startMS: start, lengthMS: lengthMS, edit: .overwrite,
                                        trackName: track.name, allowed: true))
        }
        return .success(titleLanding(lengthMS: lengthMS, atMS: start, over: nil,
                                     newTrackNamed: DocumentTrack.graphicsTrackName))
    }
}
