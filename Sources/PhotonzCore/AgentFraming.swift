import CoreGraphics
import Foundation

// set_framing: a recording framed as a card on a designed backdrop, in one
// call (`RecordingFraming.swift`). Before it an agent framed a clip with four
// crop keys, a scale, a position, corners and a shadow, worked out by hand,
// and could only reach a flat rectangle behind it: about nine calls a card
// (reel lab batches 1 and 2, 2026-11-28 and 29).

/// A set_framing call: which look, and on which recordings.
public struct AgentFramingCall: Hashable, Sendable {
    /// Nil takes the framing off.
    public var look: FramingLook?
    /// The clips' ids as read_document gives them. Nil is every recording.
    public var clips: [String]?
    /// The card's inset each side as a percent of the frame. Nil leaves it.
    public var insetPercent: Double?
    /// Whether a zoom grows the card to fill the frame. Nil leaves it.
    public var zoomFillsFrame: Bool?
    /// Whether the cards wear a window's thin rim. Nil leaves it.
    public var edge: Bool?
    /// A picture file to show as the backdrop, or "look" for the look's own
    /// paint again. Nil leaves it. The app reads the file
    /// (`AgentReelWork.setFraming`); the document only ever holds its ref.
    public var backdropPicture: String?

    public init(look: FramingLook?, clips: [String]? = nil, insetPercent: Double? = nil, zoomFillsFrame: Bool? = nil,
                edge: Bool? = nil, backdropPicture: String? = nil) {
        self.look = look
        self.clips = clips
        self.insetPercent = insetPercent
        self.zoomFillsFrame = zoomFillsFrame
        self.edge = edge
        self.backdropPicture = backdropPicture
    }

    /// The word backdrop takes for the look's own paint.
    public static let lookBackdrop = "look"
}

extension PhotonzDocument {

    /// A set_framing call made on this document, answering the clips it
    /// framed, or why not in words.
    public mutating func agentSetFraming(_ call: AgentFramingCall) -> Result<[UUID], AgentToolError> {
        func fail(_ words: String) -> Result<[UUID], AgentToolError> { .failure(AgentToolError("set_framing: \(words)")) }
        guard hasTime else { return fail("this is a picture; framing is for recordings in a video.") }
        var ids: [UUID]?
        if let named = call.clips {
            var found: [UUID] = []
            for word in named {
                guard let id = UUID(uuidString: word), let clip = layer(id: id) else {
                    return fail("there is no layer \(word). read_document lists each track's clips with their ids.")
                }
                guard clip.isFrameableRecording else {
                    return fail("\(clip.name) is not a recording; a look frames a screen recording or a video clip.")
                }
                found.append(id)
            }
            ids = found
        }
        let targets = ids ?? frameableRecordingIDs
        guard !targets.isEmpty else { return fail("there is no recording on the timeline to frame.") }
        frameRecordings(call.look, clips: targets)
        if call.look != nil {
            if let percent = call.insetPercent { setFramingInset(percent / 100, clips: targets) }
            if let fills = call.zoomFillsFrame { setFramingZoomFillsFrame(fills, clips: targets) }
            if let edge = call.edge { setFramingEdge(edge, clips: targets) }
        }
        return .success(targets)
    }
}

extension AgentTools {

    static let framingTools: [AgentTool] = [
        AgentTool(
            name: "set_framing",
            description: "Frame recordings like a product film: each becomes a card a little smaller than the frame, with rounded corners and a soft shadow, on a moving backdrop under the picture, so no black bars. Every recording when clips is left out; none takes it off. Zooms stay inside the card. A picture file can be the backdrop instead of the look's own. read_document gives framing and backdrop back. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "look": ["type": "string",
                         "enum": .array((FramingLook.allCases.map(\.rawValue) + ["none"]).map { .string($0) }),
                         "description": "cleanLight: pastel gradient. deepDark: navy and violet. aurora: moving light. blurred: a soft dim copy of the recording. floating: pastel, the card tilted and drifting in 3D. none: back to filling the frame."],
                "clips": ["type": "array", "items": ["type": "string"],
                          "description": "The recordings' layer ids from read_document's tracks. Every recording when left out."],
                "inset": ["type": "number",
                          "description": "Room left round the card on each side, as a percent of the frame, 0 to 25. Each look has its own (about 8); left out keeps what the clip has."],
                "zoom": ["type": "string", "enum": ["inside", "fill"],
                         "description": "inside: a zoom zooms the picture inside the card, which stays put (the default). fill: the card grows to fill the frame while a zoom holds, eased with it."],
                "edge": ["type": "boolean",
                         "description": "Whether each card wears the thin rim a Mac window has: a faint light line on the dark looks (on by default there), a faint dark one on the light looks. Left out keeps what the clip has."],
                "backdrop": ["type": "string",
                             "description": "A picture file (PNG, JPEG, HEIC) to show as the backdrop, cut to the frame's shape from its middle, kept through a change of look; look puts the look's own backdrop back. Left out keeps what the edit has."],
            ], required: ["look"])),
    ]

    static let framingToolNames: Set<String> = Set(framingTools.map(\.name))

    static func framingRequest(_ name: String, _ args: [String: AgentJSON],
                               document: String?) -> Result<AgentRequest, AgentToolError> {
        guard name == "set_framing" else {
            return .failure(AgentToolError("There is no tool called \(name).", isUnknownTool: true))
        }
        guard let word = args["look"]?.stringValue else {
            return .failure(AgentToolError("set_framing: say which look: \(Self.framingWords), or none."))
        }
        var look: FramingLook?
        if word.lowercased() != "none" {
            guard let named = FramingLook.named(word) else {
                return .failure(AgentToolError("set_framing: there is no look called \(word). The looks are \(Self.framingWords), or none."))
            }
            look = named
        }
        var clips: [String]?
        if let given = args["clips"] {
            guard case .array(let items) = given else {
                return .failure(AgentToolError("set_framing: clips is a list of layer ids."))
            }
            clips = items.compactMap(\.stringValue)
            if clips?.isEmpty == true { clips = nil }
        }
        var inset: Double?
        if let given = args["inset"] {
            guard case .number(let percent) = given, percent.isFinite else {
                return .failure(AgentToolError("set_framing: inset is a percent of the frame, 0 to 25."))
            }
            inset = percent
        }
        var fills: Bool?
        if let given = args["zoom"] {
            switch given.stringValue?.lowercased() {
            case "inside": fills = false
            case "fill": fills = true
            default:
                return .failure(AgentToolError("set_framing: zoom is inside (the picture zooms in the card) or fill (the card grows to fill the frame)."))
            }
        }
        var edge: Bool?
        if let given = args["edge"] {
            guard case .bool(let on) = given else {
                return .failure(AgentToolError("set_framing: edge is true or false."))
            }
            edge = on
        }
        var picture: String?
        if let given = args["backdrop"] {
            guard let word = given.stringValue?.trimmingCharacters(in: .whitespaces), !word.isEmpty else {
                return .failure(AgentToolError("set_framing: backdrop is a picture file's path, or look for the look's own."))
            }
            picture = word.lowercased() == AgentFramingCall.lookBackdrop ? AgentFramingCall.lookBackdrop : word
            if look == nil {
                return .failure(AgentToolError("set_framing: a backdrop goes under framed recordings; choose a look as well."))
            }
        }
        return .success(.setFraming(document: document, call: AgentFramingCall(look: look, clips: clips,
                                                                                 insetPercent: inset, zoomFillsFrame: fills,
                                                                                 edge: edge, backdropPicture: picture)))
    }

    static var framingWords: String { FramingLook.allCases.map(\.rawValue).joined(separator: ", ") }
}
