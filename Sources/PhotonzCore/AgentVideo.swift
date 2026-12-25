import CoreGraphics
import Foundation

// The video slice of the agent channel (`docs/design/agent-mcp.md`, slice 4):
// cut a video out of History recordings with title pages, transitions and the
// zooms the app recommends, and write it out as an MP4.
//
// Every tool is a typed way into an edit a person already makes: File > New
// Video (from clips, the way Premiere's New Sequence from Clip sizes the
// frame to the first), Add Media at Playhead, the blade, the trim handles, a
// clip dragged along, the transition picker, Insert Title Page with its words
// typed in, Add Zooms from Clicks and Export. The app half is
// `Sources/Photonz/Agent/AgentVideoWork.swift`.

/// A recording to put on the timeline: a file, or an item of History by its
/// place in `list_history`.
public enum AgentClipSource: Hashable, Sendable {
    case path(String)
    case history(index: Int)
}

/// File > New Video, sized by hand or by the first clip, with the clips laid
/// end to end on its first picture track.
public struct AgentNewVideo: Hashable, Sendable {
    public var size: CGSize?
    public var lengthMS: Int?
    public var clips: [AgentClipSource]

    public init(size: CGSize? = nil, lengthMS: Int? = nil, clips: [AgentClipSource] = []) {
        self.size = size
        self.lengthMS = lengthMS
        self.clips = clips
    }
}

/// A title page or name card in one of the app's styles, with its words.
public struct AgentTitle: Hashable, Sendable {
    public var kind: TitleKind
    /// The style's name as Insert Title Page lists it; the first when nil.
    public var style: String?
    /// The main line: a page's Title, a card's Name.
    public var text: String
    /// The second line: a page's Subtitle, a card's Role. Nil takes the
    /// style's sample line away rather than leaving it in.
    public var subtitle: String?
    /// The clip a page goes in front of, everything after it moving along.
    public var beforeClip: String?
    /// Where it goes when it is not in front of a clip.
    public var atMS: Int?
    public var track: String?

    public init(kind: TitleKind, style: String? = nil, text: String, subtitle: String? = nil,
                beforeClip: String? = nil, atMS: Int? = nil, track: String? = nil) {
        self.kind = kind
        self.style = style
        self.text = text
        self.subtitle = subtitle
        self.beforeClip = beforeClip
        self.atMS = atMS
        self.track = track
    }
}

extension AgentTools {

    // MARK: Schema pieces

    private static let videoDocument: AgentJSON = [
        "type": "string",
        "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front.",
    ]

    private static func secondsProperty(_ words: String) -> AgentJSON {
        ["type": "number", "minimum": 0, "description": .string(words)]
    }

    /// Seconds, or a bar and beat of the music (`AgentMusicTime`).
    private static func momentProperty(_ words: String) -> AgentJSON { AgentMusicTime.property(words) }

    private static let clipProperty: AgentJSON = [
        "type": "string", "description": "The clip's layer id, from read_document's tracks.",
    ]

    private static let trackProperty: AgentJSON = [
        "type": "string", "description": "A track id from read_document. The first picture track (V1) when left out.",
    ]

    /// A recording, by path or by History index.
    private static let clipSourceProperties: [String: AgentJSON] = [
        "historyIndex": ["type": "integer", "minimum": 0,
                         "description": "The recording's index in list_history; 0 is the newest."],
        "path": ["type": "string", "description": "An absolute path to a recording."],
    ]

    private static func videoSchema(_ properties: [String: AgentJSON], required: [String] = []) -> AgentJSON {
        ["type": "object", "properties": .object(properties),
         "required": .array(required.map(AgentJSON.string)), "additionalProperties": false]
    }

    // MARK: The tools

    /// Slice 4: cut a video.
    static let videoTools: [AgentTool] = [
        AgentTool(
            name: "new_video",
            description: "Open a new video in its own window, as File > New Video does, and answer with its id. Give clips to lay recordings end to end on V1; the frame then takes the first clip's size unless width and height say otherwise, and the length follows what is on it. One undo step takes the clips back off.",
            inputSchema: videoSchema([
                "width": ["type": "integer", "minimum": 16, "maximum": 8000, "description": "Frame width in pixels. 1920, or the first clip's, when left out."],
                "height": ["type": "integer", "minimum": 16, "maximum": 8000, "description": "Frame height in pixels. 1080, or the first clip's, when left out."],
                "seconds": secondsProperty("How long an empty video runs, and the least it ever runs: 1 lets it follow its clips. 10 when left out with no clips; with clips it is as long as they are."),
                "clips": ["type": "array", "description": "Recordings to lay end to end on V1, in order.",
                          "items": ["type": "object", "properties": .object(clipSourceProperties),
                                    "additionalProperties": false]],
            ])),
        AgentTool(
            name: "add_clip",
            description: "Put a recording, a sound, a still picture (an art card, a logo) or a Library background on the timeline, as Add Media at Playhead does. A recording goes after the last clip on its track, over anything there (the answer names what it replaced); a sound on the first sound track free; a still or background over the footage, for lengthSeconds. Answers with the clip's id and times. One undo step.",
            inputSchema: videoSchema(clipSourceProperties.merging([
                "path": ["type": "string", "description": "An absolute path to a recording, a sound (m4a, mp3, wav, aiff, caf) or a still picture (png, jpg, heic, svg)."],
                "historyIndex": ["type": "integer", "minimum": 0,
                                 "description": "An item's index in list_history, 0 the newest: a recording, or a screenshot as a still."],
                "background": ["type": "string", "description": .string("A Library background to lay over the picture instead of a file: the whole frame, moving. One of " + LiveLook.allCases.map(\.title).joined(separator: ", ") + ". set_layer, set_keys and set_fade work on it like any layer.")],
                "document": videoDocument,
                "seconds": momentProperty("Where it starts. A recording or sound: straight after the last clip on its track when left out. A still or background: the playhead (the end of the track, when one is named)."),
                "lengthSeconds": ["type": "number", "minimum": .number(0.05), "description": "How long it lasts: a recording keeps this much of its start (its whole length when left out), so it covers nothing past that; a still or background stays this long (5 s when left out). Not for a sound: see untilSeconds."],
                "track": ["type": "string", "description": "A track id from read_document. Left out, a recording goes on V1, a sound on the first sound track free there, and a still or background over the footage: on the top row of pictures when it is free then, else a new Gfx track over everything. Named, a still goes into the cut on that track, over what it covers."],
                "untilSeconds": momentProperty("A sound only: lay it again end to end until this moment, the last copy cut short there: a loop as a music bed."),
                "behind": ["type": "boolean", "description": "A still or background only: lay it under every picture track instead of over the footage, as a backdrop (a backdrop after it shares that row). Not with track."],
            ]) { $1 })),
        AgentTool(
            name: "cut",
            description: "Cut a clip in two at a moment with the blade, as Split at Playhead does. The two pieces stay one clip, so a transition can go on the cut. One undo step.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "seconds": momentProperty("Where to cut, on the video's clock."),
                "clip": ["type": "string", "description": "The clip to cut. The clip under that moment on the highest picture track when left out."],
            ], required: ["seconds"])),
        AgentTool(
            name: "trim",
            description: "Keep part of a clip's recording, as dragging its ends does. Times are on the recording's own clock, 0 its first frame, at any speed; on a title or shape they count from its own first frame. The clip keeps its start and speed; with ripple, what follows moves up to close the gap (or along to make room). Answers with sourceInSeconds and sourceOutSeconds. One undo step.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "clip": clipProperty,
                "fromSeconds": momentProperty("The first moment of the recording to keep. Unchanged when left out. A bar keeps from what the clip plays at that bar."),
                "toSeconds": momentProperty("The last moment to keep. Unchanged when left out. A bar ends the clip where it plays that bar."),
                "ripple": ["type": "boolean", "description": "Close or open the gap after the clip on every track. False when left out."],
            ], required: ["clip"])),
        AgentTool(
            name: "move_clip",
            description: "Slide a clip along the timeline or onto another track, as dragging its bar does. Refused where it would land over another clip. One undo step.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "clip": clipProperty,
                "seconds": momentProperty("Where it should start. Where it is when left out."),
                "track": ["type": "string", "description": "A track id from read_document to move it onto."],
            ], required: ["clip"])),
        AgentTool(
            name: "set_transition",
            description: "Put a transition on a cut, as the transition picker does: the cut at seconds (read_document lists every cut with its time), the kind, how long, which way and whether it smears. A kind the cut cannot pay for is refused with the kinds it can take. whipPan to slide are the quick, energetic ones for a reel; flash needs no spare frames. matchCut carries one thing across. One undo step.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "seconds": momentProperty("The cut's time from read_document's cuts."),
                "kind": ["type": "string",
                         "enum": .array((ClipTransitionKind.allCases.map(\.rawValue) + ["none"]).map(AgentJSON.string)),
                         "description": .string(transitionKindWords)],
                "direction": ["type": "string", "enum": .array(TitleDirection.allCases.map { .string($0.rawValue) }),
                              "description": "Which way the outgoing shot leaves, for a kind that goes one way or another (the ones in depth, whipPan, slide, lightSweep, spin). left when left out."],
                "motionBlur": ["type": "boolean",
                               "description": "Whether what moves is smeared by the shutter. The kind's own default when left out: on for whipPan, zoomThrough, spin and slide."],
                "lengthSeconds": ["type": "number", "minimum": .number(0.05), "maximum": 10,
                                  "description": "How long it takes. The kind's usual length when left out, shortened to what the cut can pay for."],
                "sound": ["type": "string", "enum": .array((MusicEffectKind.allCases.map(\.rawValue) + ["none"]).map(AgentJSON.string)),
                          "description": "The sound that lands with it, cut from the video's own music and laid on a Sound Effects track that follows the cut. The kind's own when left out: whoosh for whipPan, zoomThrough, spin, lightSweep, slide and circleReveal, hit for flash, riser for lightLeak, none for the rest. Silent until the video has music."],
                "from": matchRegion("For matchCut: where the element is in the outgoing shot (the frame before the cut), as shares of that shot from its top left, 0 to 1. It flies and grows into to while the rest of the frame dissolves softly. The same as to when left out."),
                "to": matchRegion("For matchCut: where the element lands in the incoming shot, as shares of that shot from its top left, 0 to 1. The same as from when left out."),
                "fromLayer": ["type": "string",
                              "description": "For matchCut between title pages: the layer, by name, carried out of the outgoing page. Left out with from and to too, every name both pages share is carried."],
                "toLayer": ["type": "string",
                            "description": "For matchCut: the layer, by name, it becomes on the incoming page. fromLayer's name when left out."],
            ], required: ["seconds", "kind"])),
        AgentTool(
            name: "add_title",
            description: "Insert a title page or name card in one of the app's styles, with its words, as Sequence > Insert Title Page does and typing does. Give clip to put a page in front of that clip (or page) on its track, it and what follows moving along, with the default transition on the join. Lines of the style's sample words you do not word are taken out. One undo step.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "kind": ["type": "string", "enum": .array([TitleKind.titlePage, .nameCard].map { .string($0.rawValue) }),
                         "description": "titlePage fills the frame; nameCard sits low over the picture. titlePage when left out."],
                "style": ["type": "string", "description": "The style's name as list_titles gives it. The first style when left out."],
                "text": ["type": "string", "description": "The main line: a page's title, a card's name."],
                "subtitle": ["type": "string", "description": "The second line: a page's subtitle, a card's role. Left out, the style's sample line is taken away."],
                "clip": ["type": "string", "description": "A clip's or another title page's id: the page goes in front of it on its track. A page before the first clip takes that clip's id too."],
                "seconds": momentProperty("Where it goes when no clip is given. Left out with clip, it goes at the playhead, wherever that is, not at the start."),
                "track": ["type": "string", "description": "With seconds: the track it goes on when that track is free there; otherwise a new track over it, since a title never covers a clip. The answer names the track."],
            ], required: ["text"])),
        AgentTool(
            name: "list_titles",
            description: "The title page and name card styles the Insert menu offers, by name, your own first.",
            inputSchema: videoSchema(["document": videoDocument])),
        AgentTool(
            name: "recommended_zooms",
            description: "The zooms the app recommends for a recording, from the clicks it kept while recording: when each eases in and out, on the video's clock, and how far in. Nothing changes; apply_zooms puts them on.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "clip": ["type": "string", "description": "One clip's id. Every recording on the timeline when left out."],
            ])),
        AgentTool(
            name: "apply_zooms",
            description: "Put the recommended zooms on a clip, or on every recording, as Add Zooms from Clicks does. One undo step for all of them.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "clip": ["type": "string", "description": "One clip's id. Every recording that has recommendations when left out."],
            ])),
        AgentTool(
            name: "set_playhead",
            description: "Move the playhead to a moment of a video or a keyed picture's lap, as clicking the ruler does. The window shows that frame.",
            inputSchema: videoSchema([
                "document": videoDocument,
                "seconds": momentProperty("The moment, on the video's clock."),
            ], required: ["seconds"])),
    ]

    // MARK: Checking a call

    static let videoToolNames: Set<String> = Set(videoTools.map(\.name))

    private static func clipSource(_ json: AgentJSON?, _ tool: String) -> Result<AgentClipSource?, AgentToolError> {
        let path = json?["path"]?.stringValue
        let index = json?["historyIndex"]?.intValue
        switch (path, index) {
        case (nil, nil): return .success(nil)
        case (let path?, nil):
            let full = (path as NSString).expandingTildeInPath
            guard full.hasPrefix("/") else { return .failure(AgentToolError("\(tool): path must be absolute.")) }
            return .success(.path(full))
        case (nil, let index?): return .success(.history(index: index))
        default: return .failure(AgentToolError("\(tool): give either path or historyIndex, not both."))
        }
    }

    private static func milliseconds(_ json: AgentJSON?) -> Int? {
        json?.doubleValue.map { Int(($0 * 1000).rounded()) }
    }

    static func videoRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        switch name {
        case "new_video":
            let width = args["width"]?.intValue, height = args["height"]?.intValue
            if (width == nil) != (height == nil) { return fail("give width and height together, or neither.") }
            var clips: [AgentClipSource] = []
            for (index, item) in (args["clips"]?.arrayValue ?? []).enumerated() {
                switch clipSource(item, name) {
                case .failure(let error): return .failure(error)
                case .success(nil): return fail("clips[\(index)] needs a path or a historyIndex.")
                case .success(let source?): clips.append(source)
                }
            }
            let size = width.flatMap { w in height.map { CGSize(width: w, height: $0) } }
            return .success(.newVideo(AgentNewVideo(size: size, lengthMS: milliseconds(args["seconds"]), clips: clips)))
        case "add_clip":
            let until = milliseconds(args["untilSeconds"]), length = milliseconds(args["lengthSeconds"])
            if until != nil, length != nil {
                return fail("untilSeconds lays a sound end to end; lengthSeconds is one clip's length. Say one.")
            }
            let behind = args["behind"]?.boolValue ?? false
            if behind, args["track"] != nil { return fail("behind lays it under every picture track; leave track out, or leave behind out.") }
            if let word = args["background"]?.stringValue {
                if args["path"] != nil || args["historyIndex"] != nil {
                    return fail("give a background or a file (path or historyIndex), not both.")
                }
                if until != nil { return fail("untilSeconds repeats a sound; a background stays for lengthSeconds.") }
                guard let look = LiveLook.named(word) else {
                    return fail("there is no background called \(word). The backgrounds are "
                                + LiveLook.allCases.map(\.title).joined(separator: ", ") + ".")
                }
                return .success(.addBackground(document: document, look: look, atMS: milliseconds(args["seconds"]),
                                               lengthMS: length, track: args["track"]?.stringValue, behind: behind))
            }
            switch clipSource(.object(args), name) {
            case .failure(let error): return .failure(error)
            case .success(nil): return fail("give a file's path, its historyIndex, or a background.")
            case .success(let source?):
                if let until, let from = milliseconds(args["seconds"]), until <= from {
                    return fail("untilSeconds must come after seconds.")
                }
                return .success(.addClip(document: document, clip: source, atMS: milliseconds(args["seconds"]),
                                         track: args["track"]?.stringValue, untilMS: until, lengthMS: length,
                                         behind: behind))
            }
        case "cut":
            return .success(.cut(document: document, atMS: milliseconds(args["seconds"]) ?? 0,
                                 clip: args["clip"]?.stringValue))
        case "trim":
            let from = milliseconds(args["fromSeconds"]), to = milliseconds(args["toSeconds"])
            guard from != nil || to != nil else { return fail("say fromSeconds, toSeconds or both.") }
            if let from, let to, to <= from { return fail("toSeconds must come after fromSeconds.") }
            return .success(.trim(document: document, clip: args["clip"]?.stringValue ?? "",
                                  keepFromMS: from, keepToMS: to, ripple: args["ripple"]?.boolValue ?? false))
        case "move_clip":
            let to = milliseconds(args["seconds"]), track = args["track"]?.stringValue
            guard to != nil || track != nil else { return fail("say seconds, track or both.") }
            return .success(.moveClip(document: document, clip: args["clip"]?.stringValue ?? "", toMS: to, track: track))
        case "set_transition":
            let word = args["kind"]?.stringValue ?? ""
            let kind = ClipTransitionKind(rawValue: word)
            if kind == nil, word != "none" { return fail("kind is required.") }
            if kind == nil, args["lengthSeconds"] != nil { return fail("a plain cut has no length.") }
            if kind == nil, args["direction"] != nil || args["motionBlur"] != nil || args["sound"] != nil {
                return fail("a plain cut has no direction, motion blur or sound.")
            }
            var sound: AgentTransitionSound?
            if let word = args["sound"]?.stringValue {
                if word == "none" {
                    sound = .off
                } else if let effect = MusicEffectKind(rawValue: word) {
                    sound = .effect(effect)
                } else {
                    return fail("sound is one of \((MusicEffectKind.allCases.map(\.rawValue) + ["none"]).joined(separator: ", ")).")
                }
            }
            var direction: TitleDirection?
            if let word = args["direction"]?.stringValue {
                guard let way = TitleDirection(rawValue: word) else {
                    return fail("direction is one of \(TitleDirection.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                direction = way
            }
            let from = AgentTools.region(args["from"]), to = AgentTools.region(args["to"])
            if (args["from"] != nil && from == nil) || (args["to"] != nil && to == nil) {
                return fail("from and to are each {x, y, width, height}, shares of the shot from 0 to 1.")
            }
            var match = TransitionMatch(from: from, to: to, fromLayer: args["fromLayer"]?.stringValue,
                                        toLayer: args["toLayer"]?.stringValue)
            if match.isRegion, match.fromLayer != nil || match.toLayer != nil {
                return fail("say regions (from, to) or layers (fromLayer, toLayer), not both.")
            }
            if !match.isEmpty, kind != .matchCut { return fail("from, to, fromLayer and toLayer are for a matchCut.") }
            if match.isEmpty { match = TransitionMatch() }
            return .success(.setTransition(document: document, atMS: milliseconds(args["seconds"]) ?? 0,
                                           kind: kind, lengthMS: milliseconds(args["lengthSeconds"]),
                                           direction: direction, motionBlur: args["motionBlur"]?.boolValue,
                                           sound: sound, match: match.isEmpty ? nil : match))
        case "add_title":
            let words = args["text"]?.stringValue ?? ""
            guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fail("text is empty.") }
            let kind = args["kind"]?.stringValue.flatMap(TitleKind.init(rawValue:)) ?? .titlePage
            let clip = args["clip"]?.stringValue
            if clip != nil, args["seconds"] != nil || args["track"] != nil {
                return fail("a title in front of a clip goes where the clip starts; leave seconds and track out.")
            }
            if clip != nil, kind != .titlePage { return fail("only a title page goes in front of a clip; a name card sits over one.") }
            return .success(.addTitle(document: document, title: AgentTitle(
                kind: kind, style: args["style"]?.stringValue, text: words,
                subtitle: args["subtitle"]?.stringValue, beforeClip: clip,
                atMS: milliseconds(args["seconds"]), track: args["track"]?.stringValue)))
        case "list_titles":
            return .success(.listTitles(document: document))
        case "recommended_zooms":
            return .success(.recommendedZooms(document: document, clip: args["clip"]?.stringValue))
        case "apply_zooms":
            return .success(.applyZooms(document: document, clip: args["clip"]?.stringValue))
        case "set_playhead":
            return .success(.setPlayhead(document: document, atMS: milliseconds(args["seconds"]) ?? 0))
        default:
            return .failure(AgentToolError("There is no tool called \(name).", isUnknownTool: true))
        }
    }

    /// `export` with format mp4: the size and the quality the Export sheet
    /// offers, written straight to the path with no save box.
    static func videoExportRequest(_ args: [String: AgentJSON], document: String?,
                                   path: String) -> Result<AgentRequest, AgentToolError> {
        if args["scale"] != nil || args["background"] != nil {
            return .failure(AgentToolError("export: scale and background are for a picture; an MP4 takes size and quality."))
        }
        let draft = args["draft"]?.boolValue ?? false
        let size = args["size"]?.stringValue.flatMap(AgentVideoSize.init(rawValue:)) ?? (draft ? .p480 : .full)
        let quality = args["quality"]?.stringValue.flatMap(VideoExportQuality.init(rawValue:)) ?? .high
        var codec = VideoCodec.h264
        if let asked = args["codec"]?.stringValue {
            guard let named = VideoCodec(rawValue: asked) else {
                return .failure(AgentToolError("export: codec is h264 or hevc."))
            }
            codec = named
        }
        return .success(.exportVideo(document: document, path: path, size: size.exportSize, quality: quality,
                                     codec: codec, draft: draft))
    }
}

/// The sizes an MP4 is written at, in the words the Export sheet's Size row
/// uses.
public enum AgentVideoSize: String, CaseIterable, Hashable, Sendable {
    case full
    case p2160 = "4K"
    case p1080 = "1080p"
    case p720 = "720p"
    case p480 = "480p"

    public var exportSize: VideoExportSize {
        switch self {
        case .full: .full
        case .p2160: .p2160
        case .p1080: .p1080
        case .p720: .p720
        case .p480: .p480
        }
    }
}

// MARK: - The timeline arithmetic the tools need

extension PhotonzDocument {

    /// The picture track a clip goes on when the agent names none: V1, the
    /// row the recordings are on, the way a new sequence's first clip lands.
    /// That is the lowest track holding a recording; with none yet, the
    /// lowest empty one; only then the lowest of all.
    ///
    /// Never simply the lowest: a backdrop laid under V1 (add_clip behind, or
    /// a track added below) is lower, and until 2026-12-01 the next recording
    /// landed on it and cut the backdrop in two (reel lab 2, ads 2.2 and 2.4).
    public var agentDefaultPictureTrack: UUID? {
        let rows = timelineTracks.filter { $0.kind == .video && !$0.isLocked }
        let holdsRecording = { (row: DocumentTrack) in
            self.clipIDs(onTrack: row.id).contains { self.layer(id: $0)?.movie != nil }
        }
        return (rows.last(where: holdsRecording)
                ?? rows.last { clipIDs(onTrack: $0.id).isEmpty }
                ?? rows.last)?.id
    }

    /// Where the last clip on a track ends: where the next one goes.
    public func endOfTrackMS(_ trackID: UUID) -> Int {
        clipIDs(onTrack: trackID).compactMap { layer(id: $0)?.time?.outMS }.max() ?? 0
    }

    /// The cut nearest `ms` within `reachMS`, so a time read off read_document
    /// (rounded to a millisecond) finds the cut it was read from. Where words
    /// end on the same frame as two pictures meet, the cut between the
    /// pictures: a transition asked for there is the shot changing, and on
    /// the words' cut it brought the old line back over the new shot
    /// (make_reel, 2026-12-08).
    public func agentCut(nearMS ms: Int, reachMS: Int = 60) -> DocumentCut? {
        func words(_ id: UUID) -> Bool {
            if case .text = layer(id: id)?.content { return true }
            return false
        }
        func touchesWords(_ cut: DocumentCut) -> Bool {
            switch cut.place {
            case let .join(clip, _): words(clip)
            case let .edit(outgoing, incoming): words(outgoing) || words(incoming)
            }
        }
        let near = transitionCuts().filter { abs($0.atMS - ms) <= reachMS }
        guard let nearest = near.map({ abs($0.atMS - ms) }).min() else { return nil }
        // Same frame as the nearest (within one at 60 fps): pictures first.
        let tied = near.filter { abs($0.atMS - ms) <= nearest + 17 }
        return tied.min { a, b in
            let (wa, wb) = (touchesWords(a), touchesWords(b))
            if wa != wb { return !wa }
            return abs(a.atMS - ms) < abs(b.atMS - ms)
        }
    }

    /// The clip under `ms` on the highest picture track that has one, which is
    /// the one a person sees there.
    public func agentClipUnder(ms: Int) -> UUID? {
        for track in timelineTracks where track.kind == .video {
            for id in clipIDs(onTrack: track.id) {
                guard let clip = layer(id: id), clip.movie != nil, let time = clip.time,
                      time.inMS < ms, ms < time.outMS else { continue }
                return id
            }
        }
        return nil
    }

    /// What a clip would land over if it ran `span` on `trackID`, leaving
    /// itself out: the first clip in the way, or nil when the way is clear.
    public func agentClipInTheWay(of clipID: UUID, span: Range<Int>, onTrack trackID: UUID) -> UUID? {
        clipIDs(onTrack: trackID).first { id in
            guard id != clipID, let time = layer(id: id)?.time else { return false }
            return time.inMS < span.upperBound && span.lowerBound < time.outMS
        }
    }

    /// Whether a title page can go in front of this: anything placed in time
    /// at the top of the document on an unlocked picture track, a title page
    /// included. The person's Insert Title Page goes in front of recordings
    /// only (`canInsertTitle(beforeClip:)`); an agent building a sequence of
    /// pages also puts an opening page in front of a clip's own page.
    public func canInsertTitle(inFrontOf id: UUID) -> Bool {
        if canInsertTitle(beforeClip: id) { return true }
        guard hasTime, let placed = layer(id: id), placed.time != nil, parentID(of: id) == nil,
              let trackID = trackID(ofClip: id), let track = track(id: trackID) else { return false }
        return track.kind == .video && !track.isLocked
    }

    /// A title page in front of `id` on its track, it and everything after it
    /// moving along by the page's length, as `insertTitle(_:beforeClip:)`
    /// does for a recording.
    public mutating func insertTitle(_ preset: TitlePreset, inFrontOf id: UUID,
                                     join: ClipTransitionKind = .usualDefault,
                                     motionBlur: Bool = false) -> InsertedTitle? {
        guard preset.goesInFrontOfAClip, canInsertTitle(inFrontOf: id),
              let trackID = trackID(ofClip: id), let track = track(id: trackID),
              let start = layer(id: id)?.time?.inMS else { return nil }
        let landing = ClipLanding(target: .onto(trackID), startMS: start, lengthMS: preset.lengthMS,
                                  edit: .insert, trackName: track.name, allowed: true)
        return insertTitle(preset, atTimeMS: start, landing: landing, motionBlur: motionBlur, join: join)
    }

    /// Keep `fromMS` to `toMS` of a clip's recording, on the recording's own
    /// clock, as the trim handles do; nil leaves that end where it is. With
    /// `ripple` the time the clip gives up or takes is closed or opened on
    /// every track after it (`rippleTrimClipEdge`); without, the clip keeps
    /// its start and the gap stays (`applyTrim`). Nil with the reason when it
    /// cannot.
    public mutating func agentTrim(_ clipID: UUID, keepFromMS: Int?, keepToMS: Int?,
                                   ripple: Bool) -> String? {
        guard let clip = layer(id: clipID), clip.time != nil else { return "That layer is not on the timeline." }
        if clip.movie == nil, clip.startIsFree {
            return agentRetime(clipID, fromMS: keepFromMS, toMS: keepToMS, ripple: ripple)
        }
        guard var session = ClipTrimSession(layer: clip), let pieces = clip.clipPieces,
              let first = pieces.piece(at: 0), let last = pieces.piece(at: pieces.count - 1) else {
            return "That layer is not a clip with time."
        }
        // The times asked for are on the RECORDING's clock; the session runs on
        // the timeline's, at the speed of the piece at each end. Each end is
        // carried across on its own piece, so a clip slowed to half speed and
        // kept from 0.5 to 2.5 s of its recording runs four seconds.
        let whole = pieces.sourceLengthMS ?? session.wholeLengthMS
        if let keepFromMS, keepFromMS >= whole {
            return "The recording is \(AgentContactSheet.label(ms: whole)) long; fromSeconds must be inside it."
        }
        let cappedTo = keepToMS.map { min($0, whole) }
        if let keepFromMS, let keepToMS, keepToMS <= keepFromMS {
            return "That keeps nothing: toSeconds must come after fromSeconds."
        }
        if let keepFromMS, let cappedTo, cappedTo - keepFromMS < ClipPiece.shortestMS {
            return "That keeps too little of the clip."
        }
        let newIn = keepFromMS.map { from in
            session.openedInMS + (first.offsetMS(ofSourceMS: from) ?? (from - first.sourceInMS))
        } ?? session.openedInMS
        let newOut = cappedTo.map { to in
            session.openedOutMS + (last.offsetMS(ofSourceMS: to) ?? (to - last.sourceInMS)) - last.lengthMS
        } ?? session.openedOutMS
        guard newOut > newIn else { return "That keeps nothing: toSeconds must come after fromSeconds." }
        guard newOut - newIn >= ClipPiece.shortestMS else { return "That keeps too little of the clip." }
        if isClipOnLockedTrack(clipID) { return "\(clip.name) is on a locked track." }
        guard ripple else {
            // Each handle stops at the other, so the one moving towards the
            // other's far side goes second: a two and a half second clip kept
            // from 4.9 to 7.4 s pulled its in to 2.47 s against the old out
            // before its out moved (2026-12-03).
            if newIn > session.keepOutMS - ClipPiece.shortestMS {
                session.dragOut(toMS: newOut)
                session.dragIn(toMS: newIn)
            } else {
                session.dragIn(toMS: newIn)
                session.dragOut(toMS: newOut)
            }
            guard session.isChanged else { return "The clip already keeps exactly that." }
            return applyTrim(session) ? nil : "The clip would not take that trim."
        }
        let inDelta = newIn - session.openedInMS
        let outDelta = newOut - session.openedOutMS
        guard inDelta != 0 || outDelta != 0 else { return "The clip already keeps exactly that." }
        // The back first, so the front's piece count is the one it was opened with.
        if outDelta != 0 {
            let last = (layer(id: clipID)?.clipPieces?.count ?? 1) - 1
            guard rippleTrimClipEdge(clipID, .seam(after: last), byMS: outDelta) else {
                return "The clip's end would not move that far."
            }
        }
        if inDelta != 0, !rippleTrimClipEdge(clipID, .clipStart, byMS: inDelta) {
            return "The clip's start would not move that far."
        }
        return nil
    }

    /// A title, a shape or words placed in time: nothing is behind it to
    /// trim into, so `fromMS` and `toMS` say when it arrives and goes, from
    /// its own first frame, as dragging the ends of its bar does
    /// (`moveLayerStart`, `moveLayerEnd`). With `ripple` a longer or shorter
    /// end moves what follows on every track by the difference.
    private mutating func agentRetime(_ id: UUID, fromMS: Int?, toMS: Int?, ripple: Bool) -> String? {
        guard let time = layer(id: id)?.time else { return "That layer is not on the timeline." }
        if isClipOnLockedTrack(id) { return "\(layer(id: id)?.name ?? "It") is on a locked track." }
        let start = time.inMS + (fromMS ?? 0)
        let end = toMS.map { time.inMS + $0 } ?? time.outMS
        guard end - start >= LayerTime.shortestMS else { return "That keeps too little of it." }
        guard start != time.inMS || end != time.outMS else { return "It already runs exactly that long." }
        if ripple {
            if start != time.inMS { return "ripple moves the end of a title or shape; leave fromSeconds out." }
            let gained = end - time.outMS
            if gained < 0 {
                extractStretch(fromMS: end, toMS: time.outMS, exceptLayers: [id])
            } else {
                rippleTime(atMS: time.outMS, byMS: gained, exceptLayer: id, sparingLocked: true)
            }
            updateLayer(id: id) { $0.time = LayerTime(inMS: time.inMS, outMS: end, sourceInMS: time.sourceInMS) }
            refreshDuration()
            return nil
        }
        if end != time.outMS { _ = moveLayerEnd(id, toMS: end) }
        if start != time.inMS { _ = moveLayerStart(id, toMS: start) }
        return nil
    }
}

/// A match cut's region, as set_transition takes it.
private func matchRegion(_ description: String) -> AgentJSON {
    ["type": "object",
     "properties": ["x": ["type": "number", "minimum": 0, "maximum": 1],
                    "y": ["type": "number", "minimum": 0, "maximum": 1],
                    "width": ["type": "number", "minimum": 0, "maximum": 1],
                    "height": ["type": "number", "minimum": 0, "maximum": 1]],
     "required": ["x", "y", "width", "height"],
     "additionalProperties": false,
     "description": .string(description)]
}

/// What `set_transition`'s kind says about each kind: its word and what a
/// person sees it do.
let transitionKindWords: String = {
    let each: [String] = ClipTransitionKind.allCases.map { kind in "\(kind.rawValue): \(kind.seen.lowercased())" }
    return "The transition, or none for a plain cut. " + each.joined(separator: "; ") + "."
}()
