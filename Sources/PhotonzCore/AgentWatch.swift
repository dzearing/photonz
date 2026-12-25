import CoreGraphics
import Foundation

/// `watch_video`: a stretch of a video watched the way the export draws and
/// mixes it, answered in numbers and a sheet of the frames that matter
/// (`VideoWatch`). The measures are taken in the app; this is the call, and
/// the report the numbers are put into, with its plain sentences.
public struct AgentWatchCall: Hashable, Sendable {
    public var fromMS: Int?
    public var toMS: Int?
    /// Beats to measure against when the video has no music Photonz has heard.
    public var beatsMS: [Int]?
    public var barsMS: [Int]?
    /// The reveal: the moment the sound should hit hardest.
    public var revealMS: Int?
    public var pictures: Bool

    public init(fromMS: Int? = nil, toMS: Int? = nil, beatsMS: [Int]? = nil, barsMS: [Int]? = nil,
                revealMS: Int? = nil, pictures: Bool = true) {
        self.fromMS = fromMS
        self.toMS = toMS
        self.beatsMS = beatsMS
        self.barsMS = barsMS
        self.revealMS = revealMS
        self.pictures = pictures
    }

    /// The longest stretch one call watches.
    public static let longestMS = 120_000
}

/// What `watch_video` answers with. Seconds throughout, to the hundredth.
public struct VideoWatchReport: Codable, Hashable, Sendable {

    public struct Span: Codable, Hashable, Sendable {
        public var fromSeconds: Double
        public var toSeconds: Double
        public var frames: Int
        public var fps: Double
    }

    public struct Hitch: Codable, Hashable, Sendable {
        public var atSeconds: Double
        /// held or jump.
        public var kind: String
        public var change: Double
        public var around: Double
    }

    public struct Blank: Codable, Hashable, Sendable {
        public var fromSeconds: Double
        public var toSeconds: Double
        /// black, white, flat or flash.
        public var kind: String
    }

    public struct Motion: Codable, Hashable, Sendable {
        public var hitches: [Hitch]
        public var blanks: [Blank]
        /// The frame that changes most, outside the cuts.
        public var busiestSeconds: Double?

        public init(hitches: [Hitch], blanks: [Blank], busiestSeconds: Double?) {
            self.hitches = hitches
            self.blanks = blanks
            self.busiestSeconds = busiestSeconds
        }
    }

    public struct Cut: Codable, Hashable, Sendable {
        public var atSeconds: Double
        public var transition: String?
        public var transitionSeconds: Double?
        /// The transition's largest frame change against its median: how
        /// sharp its fastest moment is. Not a fault on its own; a quick move
        /// is meant to be sharp.
        public var blinkRatio: Double?
        public var blinkAtSeconds: Double?
        /// Whether a frame of it blinks: leaves the move and comes back, or
        /// does the whole change at once like a hard cut
        /// (`VideoWatch.blink(frames:...)`).
        public var blinks: Bool?
        /// Its biggest step against a hard cut's between the same shots.
        public var cutShare: Double?
        public var blinkOutAndBack: Bool?
        public var offBeatSeconds: Double?
        public var offBarSeconds: Double?
        public var onBeat: Bool?
    }

    public struct Line: Codable, Hashable, Sendable {
        public var layer: String
        public var text: String
        public var inSeconds: Double
        public var outSeconds: Double
        public var onScreenSeconds: Double
        public var needsSeconds: Double
        public var longEnough: Bool
        /// The contrast of the letters with the worst tenth of what is round
        /// them, and with the typical part, against the bar.
        public var contrast: Double?
        public var contrastTypical: Double?
        public var contrastBar: Double?
        public var contrastAtSeconds: Double?
        /// How far any letter slips against the rest of the line while it
        /// holds, in pixels of the export; bar 0.1.
        public var slipPixels: Double?
        /// Its first frame against the beat.
        public var offBeatSeconds: Double?
        public var onBeat: Bool?
    }

    public struct Beats: Codable, Hashable, Sendable {
        /// music (heard by Photonz), supplied (passed in) or none.
        public var source: String
        public var bpm: Double?
        public var count: Int
    }

    public struct Part: Codable, Hashable, Sendable {
        public var kind: String
        public var atSeconds: Double
    }

    public struct Stretch: Codable, Hashable, Sendable {
        public var fromSeconds: Double
        public var toSeconds: Double
    }

    public struct Ending: Codable, Hashable, Sendable {
        /// rings out, cut off, stops early or silent.
        public var verdict: String
        public var soundEndsSeconds: Double
        public var editEndsSeconds: Double
        public var lastTenthDB: Double?
    }

    public struct Reveal: Codable, Hashable, Sendable {
        public var atSeconds: Double
        public var nearestHitSeconds: Double?
        public var hitOffSeconds: Double?
        public var liftDB: Double?
        public var loudestSeconds: Double?
        public var loudestOffSeconds: Double?
        public var hitLands: Bool
        public var lifts: Bool
    }

    public struct Sound: Codable, Hashable, Sendable {
        public var loudnessLUFS: Double?
        public var targetLUFS: Double
        public var peakDB: Double
        public var clippingAtSeconds: [Double]
        public var silences: [Stretch]
        public var ending: Ending
        public var loudestSeconds: Double?
        public var strongestHitsSeconds: [Double]
        public var reveal: Reveal?
        /// Where a layer's level line turns the whole sound up at once
        /// (`VideoWatch.levelJumps`): a hit made by the fader, not the music.
        public var levelJumps: [LevelJump] = []
    }

    public struct LevelJump: Codable, Hashable, Sendable {
        public var layer: String
        public var atSeconds: Double
        public var riseDB: Double
        public var overSeconds: Double
    }

    public struct Picture: Codable, Hashable, Sendable {
        public var atSeconds: Double
        public var why: String
    }

    /// What is wrong, in plain sentences, worst first. Empty when nothing is.
    public var problems: [String]
    public var span: Span
    public var motion: Motion
    public var cuts: [Cut]
    public var text: [Line]
    public var beats: Beats
    public var parts: [Part]
    public var sound: Sound?
    /// The frames on the sheet, in its order.
    public var pictures: [Picture]
    /// Lines of words drawn softer than the same moment drawn flat (a lens,
    /// a glow, a bloom or a smear on words meant to be read), the softest
    /// reading of each; nil where none are (`LetterSharpness`).
    public var softWords: [SoftWords]?
    /// Frames of a transition where a piece pops, flickers, has its clip
    /// switched on or off or snaps out of a blur, each piece judged drawn on
    /// its own (`TransitionContinuity`); nil where every transition is one
    /// continuous tween.
    public var weirdFrames: [WeirdFrame]? = nil
    /// The craft floors only the document can show (`StageFloors`): words
    /// laid over a pane rather than on its face (1), a piece standing still
    /// under the floor line, or a model leaning on its floor or hanging over
    /// it (2), a glass pane that reads as nothing (5);
    /// nil where none are broken.
    public var stageFloors: [StageFloor]? = nil

    public struct StageFloor: Codable, Hashable, Sendable {
        /// Its number in the floors no reel goes under (the skill's reels
        /// recipe and `queue/reel-lessons.md`).
        public var floor: Int
        /// The layer it is about, by name, and its id.
        public var piece: String
        public var layer: String
        public var atSeconds: Double
        /// What is wrong, in words, with the numbers that say so.
        public var what: String

        public init(floor: Int, piece: String, layer: String, atSeconds: Double, what: String) {
            self.floor = floor
            self.piece = piece
            self.layer = layer
            self.atSeconds = atSeconds
            self.what = what
        }
    }

    public struct WeirdFrame: Codable, Hashable, Sendable {
        /// The transition, in words: its kind, its two shots and its stretch.
        public var transition: String
        public var piece: String
        public var atSeconds: Double
        /// What happens to it, in words.
        public var what: String

        public init(transition: String, piece: String, atSeconds: Double, what: String) {
            self.transition = transition
            self.piece = piece
            self.atSeconds = atSeconds
            self.what = what
        }
    }

    public struct SoftWords: Codable, Hashable, Sendable {
        public var text: String
        public var atSeconds: Double
        /// Its letters' edge width as drawn, drawn flat and the most allowed,
        /// in pixels of the frame it was read on, `frameHeight` tall.
        public var edgePixels: Double
        public var flatPixels: Double
        public var allowedPixels: Double
        public var frameHeight: Int
    }

    public static let slipBar = 0.1

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Seconds to the hundredth.
    public static func seconds(_ ms: Int) -> Double { (Double(ms) / 10).rounded() / 100 }
    static func tidy(_ value: Double, places: Double = 100) -> Double { (value * places).rounded() / places }

    /// The report's sentences: what an agent should fix, each naming where
    /// and by how much.
    public static func problems(motion: Motion, cuts: [Cut], text: [Line], sound: Sound?,
                                softWords: [SoftWords] = [], weirdFrames: [WeirdFrame] = [],
                                stageFloors: [StageFloor] = []) -> [String] {
        var said: [String] = []
        func s(_ value: Double) -> String { String(format: "%.2f s", value) }
        for floor in stageFloors.prefix(6) {
            switch floor.floor {
            case 1:
                said.append("\(floor.what) from \(s(floor.atSeconds)): words laid over a pane stand apart from it and"
                    + " slide off its face as the camera or the pane moves. Put them on the face (set_model layer"
                    + " <the pane> surface Front show \(floor.layer)) so they move, turn and blur with it.")
            case 2 where floor.what.contains(" leans up to "):
                said.append("\(floor.what): its own tip turns the object, not the view. Put its tip (rotationX) back to 0"
                    + " and look from higher or lower with the camera: fly_camera stops on \(floor.layer) with tip.")
            case 2 where floor.what.contains(" hangs over the floor "):
                said.append("\(floor.what). Stand it on the floor: set_model layer \(floor.layer) floor true.")
            case 2:
                said.append("\(floor.what): the floor cuts it off. Stand it on the floor (add_solid floor true) or key it"
                    + " to stop at the floor line; rising out of the floor while it moves is fine.")
            default:
                said.append("\(floor.what) at \(s(floor.atSeconds)): glass that leaves what is behind it as it was reads"
                    + " as nothing. Frost it (material frosted-glass), light it from within (glow), or put something"
                    + " on its face.")
            }
        }
        if stageFloors.count > 6 { said.append("\(stageFloors.count - 6) more pieces break a floor.") }
        for weird in weirdFrames.prefix(6) {
            said.append("A weird frame in the \(weird.transition): \(weird.what). Nothing in a transition may switch:"
                + " key its opacity, size, crop or blur across the transition instead of jumping it, and end a"
                + " piece on the cut so the transition carries it out rather than keys that change in one frame.")
        }
        if weirdFrames.count > 6 { said.append("\(weirdFrames.count - 6) more weird frames in transitions.") }
        for soft in softWords.prefix(6) {
            let name = "\"" + (soft.text.count > 40 ? String(soft.text.prefix(39)) + "…" : soft.text) + "\""
            said.append("\(name) is soft at \(s(soft.atSeconds)): its letters' edges are "
                + String(format: "%.1f px against %.1f px drawn flat (bar %.1f px)", soft.edgePixels, soft.flatPixels,
                         soft.allowedPixels)
                + ". Focus, a glow or the camera's smear is on words meant to be read: set_camera focusOn them,"
                + " or set_layer read true on the picture they are part of; read false only if they are texture.")
        }
        if softWords.count > 6 { said.append("\(softWords.count - 6) more lines of words are soft.") }
        for blank in motion.blanks {
            said.append(blank.kind == "flash"
                ? "A flash from \(s(blank.fromSeconds)) to \(s(blank.toSeconds)): the picture jumps in brightness for a frame or two."
                : "Blank \(blank.kind) frames from \(s(blank.fromSeconds)) to \(s(blank.toSeconds)).")
        }
        for cut in cuts {
            guard let transition = cut.transition else { continue }
            if let blinks = cut.blinks {
                if blinks {
                    let at = cut.blinkAtSeconds.map { " at \(s($0))" } ?? ""
                    said.append(cut.blinkOutAndBack == true
                        ? "The \(transition) at \(s(cut.atSeconds)) blinks\(at): one frame leaves the move and comes back."
                        : "The \(transition) at \(s(cut.atSeconds)) jumps\(at): one frame does "
                            + String(format: "%.0f", (cut.cutShare ?? 1) * 100) + "% of the change, like a hard cut.")
                }
            } else if let ratio = cut.blinkRatio, ratio > VideoWatch.blinkBar {
                said.append("The \(transition) at \(s(cut.atSeconds)) blinks: one frame changes "
                    + String(format: "%.1f", ratio) + " times its median (bar 3).")
            }
        }
        let held = motion.hitches.filter { $0.kind == "held" }, jumps = motion.hitches.filter { $0.kind == "jump" }
        if !held.isEmpty {
            said.append("\(held.count) held frame\(held.count == 1 ? "" : "s") mid-move (a stutter): "
                + held.prefix(6).map { s($0.atSeconds) }.joined(separator: ", ") + ".")
        }
        if !jumps.isEmpty {
            said.append("\(jumps.count) jump\(jumps.count == 1 ? "" : "s") mid-move (a hitch): "
                + jumps.prefix(6).map { s($0.atSeconds) }.joined(separator: ", ") + ".")
        }
        for line in text {
            let name = "\"" + (line.text.count > 40 ? String(line.text.prefix(39)) + "…" : line.text) + "\""
            if !line.longEnough {
                said.append("\(name) is on screen \(s(line.onScreenSeconds)) from \(s(line.inSeconds)); it needs \(s(line.needsSeconds)) to read.")
            }
            if let contrast = line.contrast, let bar = line.contrastBar, contrast < bar {
                said.append("\(name) is hard to read over what is behind it"
                    + (line.contrastAtSeconds.map { " at \(s($0))" } ?? "") + ": "
                    + String(format: "%.1f:1 at its worst (bar %.1f:1)", contrast, bar) + ".")
            }
            if let slip = line.slipPixels, slip > slipBar {
                said.append("The letters of \(name) jitter apart by " + String(format: "%.2f px", slip)
                    + " as it moves (bar 0.1 px).")
            }
        }
        let late = cuts.filter { $0.onBeat == false }
        if !late.isEmpty {
            said.append("\(late.count) of \(cuts.count) cut\(cuts.count == 1 ? "" : "s") off the beat: "
                + late.prefix(6).map { cut in
                    let off = cut.offBeatSeconds ?? 0
                    return s(cut.atSeconds) + " (" + String(format: "%+.2f s", off) + ")"
                }.joined(separator: ", ") + ".")
        }
        let titlesOff = text.filter { $0.onBeat == false }
        if !titlesOff.isEmpty {
            said.append("\(titlesOff.count) line\(titlesOff.count == 1 ? "" : "s") of type off the beat: "
                + titlesOff.prefix(6).map { line in
                    s(line.inSeconds) + " (" + String(format: "%+.2f s", line.offBeatSeconds ?? 0) + ")"
                }.joined(separator: ", ") + ".")
        }
        if let sound {
            for silence in sound.silences {
                said.append("Silent from \(s(silence.fromSeconds)) to \(s(silence.toSeconds)).")
            }
            if !sound.clippingAtSeconds.isEmpty {
                said.append("The mix clips \(sound.clippingAtSeconds.count) time\(sound.clippingAtSeconds.count == 1 ? "" : "s"), first at \(s(sound.clippingAtSeconds[0])).")
            }
            if let loudness = sound.loudnessLUFS, abs(loudness - sound.targetLUFS) > VideoWatch.loudnessSlack {
                said.append("The mix is " + String(format: "%.1f LUFS", loudness) + "; online video sits at "
                    + String(format: "%.0f", sound.targetLUFS) + " (" + (loudness < sound.targetLUFS ? "too quiet" : "too loud") + ").")
            }
            switch sound.ending.verdict {
            case VideoWatch.Ending.Verdict.cutOff.rawValue:
                said.append("The sound is cut off at the end: still loud at the last frame.")
            case VideoWatch.Ending.Verdict.stopsEarly.rawValue:
                said.append("The sound stops at \(s(sound.ending.soundEndsSeconds)), before the picture ends at \(s(sound.ending.editEndsSeconds)).")
            default: break
            }
            for jump in sound.levelJumps.prefix(4) {
                said.append("The music is turned up " + String(format: "%.1f dB in %.2f s", jump.riseDB, jump.overSeconds)
                    + " at \(s(jump.atSeconds)) by its level line: that is heard as the volume cranking up, not as a hit."
                    + " Let the music bring the moment (make_music with peakSeconds there, or a stem coming in on the beat)"
                    + " and keep the level moving by a few dB a second.")
            }
            if let reveal = sound.reveal, !reveal.hitLands {
                said.append("No hit lands on the reveal at \(s(reveal.atSeconds))"
                    + (reveal.hitOffSeconds.map { ": the nearest hit is " + String(format: "%+.2f s", $0) + " off" } ?? "") + ".")
            }
            if let reveal = sound.reveal, !reveal.lifts {
                said.append("The sound does not lift at the reveal at \(s(reveal.atSeconds))"
                    + (reveal.liftDB.map { ": the second after it is " + String(format: "%+.1f LU", $0) + " against the two before" } ?? "") + ".")
            }
        }
        return said
    }
}

extension AgentTools {

    static let watchTools: [AgentTool] = [
        AgentTool(
            name: "watch_video",
            description: "Watch a stretch of a video as export draws and mixes it: stutters and jumps, jittering letters, blank or flashing frames, blinking transitions, cuts and type against the beat, type too brief or faint to read, and the sound (silences, clipping, loudness, the ending, a hit on the reveal, a fader slam). problems says what to fix; a sheet shows the key frames. Run it after every change to a reel.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "fromSeconds": ["type": "number", "minimum": 0, "description": "Where the stretch starts. The start of the video when left out."],
                "toSeconds": ["type": "number", "minimum": 0, "description": "Where it ends. The end of the video when left out; at most 120 s after fromSeconds."],
                "beats": ["type": "array", "items": ["type": "number"],
                          "description": "Beat times in seconds of the video, only when it has no music Photonz has heard (read_document shows the music's bars when it has)."],
                "bars": ["type": "array", "items": ["type": "number"], "description": "Bar lines in seconds, with beats."],
                "revealSeconds": ["type": "number", "minimum": 0,
                                  "description": "The reveal, where the sound should hit hardest. Left out: a marker named Drop or Reveal, else the start of the music's drop, else not judged."],
                "pictures": ["type": "boolean", "description": "The sheet of frames that matter. On when left out."],
            ])),
    ]

    static let watchToolNames: Set<String> = Set(watchTools.map(\.name))

    static func watchRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
        let from = args["fromSeconds"]?.doubleValue.map(ms), to = args["toSeconds"]?.doubleValue.map(ms)
        if let from, let to, to <= from { return fail("toSeconds comes before fromSeconds.") }
        if let from, let to, to - from > AgentWatchCall.longestMS { return fail("watch at most 120 s at a time.") }
        func times(_ key: String) -> Result<[Int]?, AgentToolError> {
            guard let list = args[key] else { return .success(nil) }
            guard let items = list.arrayValue else { return .failure(AgentToolError("\(name): \(key) is a list of seconds.")) }
            let values = items.compactMap(\.doubleValue)
            guard values.count == items.count, values.allSatisfy({ $0 >= 0 }) else {
                return .failure(AgentToolError("\(name): \(key) is a list of seconds, none below 0."))
            }
            return .success(values.map(ms).sorted())
        }
        let beats: [Int]?, bars: [Int]?
        switch times("beats") {
        case .failure(let error): return .failure(error)
        case .success(let found): beats = found
        }
        switch times("bars") {
        case .failure(let error): return .failure(error)
        case .success(let found): bars = found
        }
        return .success(.watchVideo(document: document, call: AgentWatchCall(
            fromMS: from, toMS: to, beatsMS: beats, barsMS: bars,
            revealMS: args["revealSeconds"]?.doubleValue.map(ms),
            pictures: args["pictures"]?.boolValue ?? true)))
    }
}

extension VideoWatchReport {

    /// Everything the app measured over a stretch, for the report to be
    /// written from.
    public struct Measured: Sendable {
        public struct Cut: Sendable {
            public var atMS: Int
            public var transition: String?
            public var lengthMS: Int
            /// The blink read from the frames, where the frames were at hand.
            public var blink: VideoWatch.Blink?
            public init(atMS: Int, transition: String?, lengthMS: Int, blink: VideoWatch.Blink? = nil) {
                self.atMS = atMS
                self.transition = transition
                self.lengthMS = lengthMS
                self.blink = blink
            }
        }
        public var fromMS: Int
        public var toMS: Int
        public var fps: Double
        public var frameMS: Int
        /// Each frame's moment and the change into it.
        public var timesMS: [Int]
        public var changes: [Double]
        public var tones: [VideoWatch.Tone]
        /// Per frame, whether one flat colour there is a fault.
        public var flatIsFault: [Bool]?
        public var meant: [ClosedRange<Int>]
        public var cuts: [Cut]
        /// Where each cut is pictured, when not on the frame after it: once
        /// the incoming shot has settled (`settledMS`).
        public var cutPicturesMS: [Int]?
        public var beatsMS: [Int]
        public var barsMS: [Int]
        /// music, supplied or none.
        public var beatSource: String
        public var bpm: Double?
        public var parts: [(kind: String, ms: Int)]
        public var lines: [VideoWatch.Line]
        /// By layer id: the line's contrast and the moment it was read at.
        public var contrast: [String: (read: VideoWatch.TypeContrast, atMS: Int)]
        public var slip: [String: Double]
        /// Lines that come on only because the picture they are part of does
        /// (`VideoWatch.arrivesWithItsPicture`): their arrival is not judged
        /// against the beat.
        public var withTheirPicture: Set<String> = []
        /// The mix over the stretch, its clock starting at `fromMS`.
        public var sound: VideoWatch.Sound?
        /// Where the reveal is on the document's clock, if anywhere.
        public var revealMS: Int?
        public var pictures: Bool
        /// Where a layer's level line turns its whole sound up at once, on
        /// the document's clock (`VideoWatch.levelJumps`).
        public var levelJumps: [VideoWatch.LevelJump] = []
        /// Lines of words drawn softer than drawn flat (`VideoWatch.softWords`).
        public var softWords: [VideoWatch.SoftWords] = []
        /// Every weird frame of every transition in the stretch, with the
        /// transition it is in.
        public var weirdFrames: [(stretch: TransitionStretch, fault: ContinuityFault)] = []
        /// Words laid over a pane, not on its face (`StageFloors`).
        public var wordsOffFaces: [StageFloors.WordsOffAFace] = []
        /// Pieces standing still under the floor line.
        public var belowTheFloor: [StageFloors.BelowTheFloor] = []
        /// 3D models leaning on the floor they stand on, or hanging over it.
        public var offTheFloor: [StageFloors.OffTheFloor] = []
        /// Glass panes read against what is behind them, and when.
        public var glass: [(layer: UUID, name: String, atMS: Int, read: StageFloors.GlassRead)] = []

        public init(fromMS: Int, toMS: Int, fps: Double, frameMS: Int, timesMS: [Int], changes: [Double],
                    tones: [VideoWatch.Tone], meant: [ClosedRange<Int>], cuts: [Cut], beatsMS: [Int], barsMS: [Int],
                    beatSource: String, bpm: Double?, parts: [(kind: String, ms: Int)], lines: [VideoWatch.Line],
                    contrast: [String: (read: VideoWatch.TypeContrast, atMS: Int)], slip: [String: Double],
                    sound: VideoWatch.Sound?, revealMS: Int?, pictures: Bool, flatIsFault: [Bool]? = nil,
                    cutPicturesMS: [Int]? = nil) {
            self.flatIsFault = flatIsFault
            self.cutPicturesMS = cutPicturesMS
            self.fromMS = fromMS; self.toMS = toMS; self.fps = fps; self.frameMS = frameMS
            self.timesMS = timesMS; self.changes = changes; self.tones = tones; self.meant = meant
            self.cuts = cuts; self.beatsMS = beatsMS; self.barsMS = barsMS; self.beatSource = beatSource
            self.bpm = bpm; self.parts = parts; self.lines = lines; self.contrast = contrast; self.slip = slip
            self.sound = sound; self.revealMS = revealMS; self.pictures = pictures
        }
    }

    /// Where a cut at `cutMS` is best pictured: once the incoming shot has
    /// settled, after its transition and after the entrance of any line that
    /// comes on with it, never more than a second and a half in. The frame
    /// straight after a cut between two lines of type is the empty ground
    /// before the new line arrives.
    public static func settledMS(cutMS: Int, transitionMS: Int, frameMS: Int,
                                 entrances: [ClosedRange<Int>]) -> Int {
        var at = cutMS + max(0, transitionMS) + frameMS
        for entrance in entrances where abs(entrance.lowerBound - cutMS) <= frameMS {
            at = max(at, entrance.upperBound + frameMS)
        }
        return min(at, cutMS + 1500)
    }

    /// The report, and the moments its sheet shows.
    public static func make(_ m: Measured) -> (report: VideoWatchReport, moments: [VideoWatch.Moment]) {
        let s = seconds
        let hitches = VideoWatch.hitches(changes: m.changes, timesMS: m.timesMS, meant: m.meant)
        let blanks = VideoWatch.blanks(tones: m.tones, timesMS: m.timesMS, frameMS: m.frameMS, meant: m.meant,
                                       flatIsFault: m.flatIsFault)
        func judge(_ ms: Int) -> VideoWatch.OnTheBeat? {
            m.beatsMS.isEmpty ? nil : VideoWatch.onTheBeat(ms, beatsMS: m.beatsMS, barsMS: m.barsMS)
        }
        let cuts: [Cut] = m.cuts.map { cut in
            let blink = cut.transition == nil ? nil
                : cut.blink ?? VideoWatch.blink(changes: m.changes, timesMS: m.timesMS, cutMS: cut.atMS, lengthMS: cut.lengthMS)
            let beat = judge(cut.atMS)
            return Cut(atSeconds: s(cut.atMS), transition: cut.transition,
                       transitionSeconds: cut.transition == nil ? nil : s(cut.lengthMS),
                       blinkRatio: blink.map { tidy($0.ratio) }, blinkAtSeconds: blink.map { s($0.peakAtMS) },
                       blinks: cut.blink.map { !$0.passes }, cutShare: cut.blink.map { tidy($0.cutShare) },
                       blinkOutAndBack: cut.blink.flatMap { $0.passes ? nil : $0.outAndBack },
                       offBeatSeconds: beat?.offBeatMS.map(s), offBarSeconds: beat?.offBarMS.map(s), onBeat: beat?.onBeat)
        }
        let lines: [Line] = m.lines.map { line in
            let contrast = m.contrast[line.layer]
            let beat = line.inMS > m.fromMS && !m.withTheirPicture.contains(line.layer) ? judge(line.inMS) : nil
            return Line(layer: line.layer, text: line.text, inSeconds: s(line.inMS), outSeconds: s(line.outMS),
                        onScreenSeconds: tidy(line.seconds), needsSeconds: tidy(line.secondsToRead),
                        // A line cut by either end of the stretch may be up long enough.
                        longEnough: line.longEnough || line.outMS >= m.toMS || line.inMS <= m.fromMS,
                        contrast: contrast.map { tidy($0.read.worst, places: 10) },
                        contrastTypical: contrast.map { tidy($0.read.typical, places: 10) },
                        contrastBar: contrast?.read.bar, contrastAtSeconds: contrast.map { s($0.atMS) },
                        slipPixels: m.slip[line.layer].map { tidy($0, places: 1000) },
                        offBeatSeconds: beat?.offBeatMS.map(s), onBeat: beat?.onBeat)
        }
        var sound: Sound?
        if let mix = m.sound {
            let at = { (ms: Int) in s(ms + m.fromMS) }
            let hits = VideoWatch.hits(mix)
            let loudest = VideoWatch.loudestMoment(mix)
            let ending = VideoWatch.ending(mix, editEndsMS: m.toMS - m.fromMS)
            var reveal: Reveal?
            if let ms = m.revealMS, ms >= m.fromMS, ms < m.toMS {
                let read = VideoWatch.reveal(atMS: ms - m.fromMS, hits: hits,
                                             liftDB: VideoWatch.lift(mix, atMS: ms - m.fromMS), loudestMS: loudest)
                reveal = Reveal(atSeconds: at(read.atMS), nearestHitSeconds: read.nearestHitMS.map(at),
                                hitOffSeconds: read.hitOffMS.map(s), liftDB: read.liftDB,
                                loudestSeconds: read.loudestMS.map(at),
                                loudestOffSeconds: read.loudestOffMS.map(s), hitLands: read.hitLands, lifts: read.lifts)
            }
            sound = Sound(loudnessLUFS: VideoWatch.loudness(mix).map { tidy($0, places: 10) },
                          targetLUFS: VideoWatch.loudnessTarget, peakDB: tidy(VideoWatch.peakDB(mix), places: 10),
                          clippingAtSeconds: VideoWatch.clipping(mix).map(at),
                          silences: VideoWatch.silences(mix).map { Stretch(fromSeconds: at($0.fromMS), toSeconds: at($0.toMS)) },
                          ending: Ending(verdict: ending.verdict.rawValue, soundEndsSeconds: at(ending.soundEndsMS),
                                        editEndsSeconds: at(ending.editEndsMS), lastTenthDB: ending.lastTenthDB),
                          loudestSeconds: loudest.map(at),
                          strongestHitsSeconds: hits.prefix(8).map(\.atMS).sorted().map(at), reveal: reveal,
                          levelJumps: m.levelJumps.map { jump in
                              LevelJump(layer: jump.layerID.uuidString, atSeconds: s(jump.atMS), riseDB: jump.riseDB,
                                        overSeconds: s(jump.overMS))
                          })
        }
        let motion = Motion(
            hitches: hitches.map { Hitch(atSeconds: s($0.atMS), kind: $0.kind.rawValue, change: tidy($0.change),
                                         around: tidy($0.around)) },
            blanks: blanks.map { Blank(fromSeconds: s($0.fromMS), toSeconds: s($0.toMS), kind: $0.kind.rawValue) },
            busiestSeconds: m.changes.indices.dropFirst().filter { i in !m.meant.contains { $0.contains(m.timesMS[i]) } }
                .max { m.changes[$0] < m.changes[$1] }.map { s(m.timesMS[$0]) })
        var problemsAt: [(ms: Int, why: VideoWatch.Moment.Why)] = blanks.map { ($0.fromMS, .blank) }
        problemsAt += hitches.map { ($0.atMS, .hitch) }
        problemsAt += m.lines.filter { !$0.longEnough && $0.outMS < m.toMS && $0.inMS > m.fromMS }.map { ($0.inMS, .text) }
        problemsAt += m.lines.compactMap { line in
            m.contrast[line.layer].flatMap { $0.read.passes ? nil : ($0.atMS, .text) }
        }
        // Each soft line once, at its softest reading.
        var softest: [String: VideoWatch.SoftWords] = [:]
        for soft in m.softWords where (softest[soft.text].map { soft.edge - soft.flat > $0.edge - $0.flat } ?? true) {
            softest[soft.text] = soft
        }
        let soft = softest.values.sorted { ($0.edge - $0.flat, $1.atMS) > ($1.edge - $1.flat, $0.atMS) }.map {
            SoftWords(text: $0.text, atSeconds: s($0.atMS), edgePixels: $0.edge, flatPixels: $0.flat,
                      allowedPixels: tidy($0.allowed), frameHeight: $0.frameHeight)
        }
        problemsAt += softest.values.map { ($0.atMS, .text) }
        // One weird frame per piece per transition, the first.
        var seenWeird: Set<String> = []
        let weird = m.weirdFrames.compactMap { found -> WeirdFrame? in
            let key = "\(found.stretch.startMS) \(found.fault.piece)"
            guard seenWeird.insert(key).inserted else { return nil }
            let kind = found.stretch.kind.title.lowercased()
            return WeirdFrame(transition: String(format: "%@ at %.2f s", kind, s(found.stretch.cutAtMS)),
                              piece: found.fault.piece, atSeconds: s(found.fault.ms), what: found.fault.summary)
        }
        problemsAt += m.weirdFrames.map { ($0.fault.ms, .hitch) }
        var floors: [StageFloor] = m.wordsOffFaces.map {
            StageFloor(floor: 1, piece: $0.wordsName, layer: $0.words.uuidString, atSeconds: s(max($0.atMS, m.fromMS)),
                       what: "\"\($0.wordsName)\" lies over \($0.solidName) but is not on its face")
        }
        floors += m.belowTheFloor.map {
            StageFloor(floor: 2, piece: $0.name, layer: $0.layer.uuidString, atSeconds: s($0.fromMS),
                       what: String(format: "%@ stands with %.0f%% of its height under the floor line from %.2f s to %.2f s",
                                    $0.name, $0.shareBelow * 100, s($0.fromMS), s($0.toMS)))
        }
        floors += m.offTheFloor.map { off in
            let when = String(format: "from %.2f s to %.2f s", s(off.fromMS), s(off.toMS))
            let what = switch off.fault {
            case .leans(let degrees):
                String(format: "%@ leans up to %.1f degrees against the floor it stands on ", off.name, degrees) + when
            case .hangs(let share):
                String(format: "%@ hangs over the floor by up to %.0f%% of its height ", off.name, max(share * 100, 1)) + when
            }
            return StageFloor(floor: 2, piece: off.name, layer: off.layer.uuidString, atSeconds: s(off.fromMS), what: what)
        }
        floors += m.glass.filter { $0.read.readsAsNothing }.map {
            StageFloor(floor: 5, piece: $0.name, layer: $0.layer.uuidString, atSeconds: s($0.atMS),
                       what: String(format: "%@ is glass that reads as nothing: %.0f%% of what is behind it shows"
                                    + " through as it was, %.2fx as bright (it reads at 0.7x or 1.3x bright, with words"
                                    + " or a picture on it, or with half or less showing through)",
                                    $0.name, max(0, $0.read.through) * 100, $0.read.brightness))
        }
        problemsAt += floors.map { (Int(($0.atSeconds * 1000).rounded()), .text) }
        let moments = m.pictures
            ? VideoWatch.moments(cutsMS: (m.cutPicturesMS ?? m.cuts.map(\.atMS)).map { $0 - m.frameMS }, partsMS: m.parts.map(\.ms), problemsMS: problemsAt,
                                 changes: m.changes, timesMS: m.timesMS, meant: m.meant, frameMS: m.frameMS)
            : []
        let report = VideoWatchReport(
            problems: problems(motion: motion, cuts: cuts, text: lines, sound: sound, softWords: soft,
                               weirdFrames: weird, stageFloors: floors),
            span: Span(fromSeconds: s(m.fromMS), toSeconds: s(m.toMS), frames: m.timesMS.count, fps: m.fps),
            motion: motion, cuts: cuts, text: lines,
            beats: Beats(source: m.beatSource, bpm: m.bpm.map { tidy($0, places: 10) },
                         count: m.beatsMS.filter { $0 >= m.fromMS && $0 < m.toMS }.count),
            parts: m.parts.map { Part(kind: $0.kind, atSeconds: s($0.ms)) }, sound: sound,
            pictures: moments.map { Picture(atSeconds: s($0.ms), why: $0.why.rawValue) },
            softWords: soft.isEmpty ? nil : soft,
            weirdFrames: weird.isEmpty ? nil : weird,
            stageFloors: floors.isEmpty ? nil : floors)
        return (report, moments)
    }
}
