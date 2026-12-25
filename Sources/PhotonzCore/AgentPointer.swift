import CoreGraphics
import Foundation

// add_pointer: the product-shot pointer for an agent (`PointerRig.swift`).
// The same record and the same keys the editor's Add Pointer Click Here makes,
// so a pointer an agent adds is one a person can pick, retime and restyle.

/// An add_pointer call: a new pointer making `clicks`, or more clicks and a
/// new look for the pointer `layer`.
public struct AgentPointerCall: Hashable, Sendable {
    public var layer: String?
    public var clicks: [PointerRigClick]
    public var look: PointerLook?
    public var height: Double?
    public var from: CGPoint?
    public var ripple: Bool?
    public var name: String?
    /// A recording's id: make its own clicks instead of `clicks`.
    public var fromClip: String?

    public init(layer: String? = nil, clicks: [PointerRigClick], look: PointerLook? = nil, height: Double? = nil,
                from: CGPoint? = nil, ripple: Bool? = nil, name: String? = nil, fromClip: String? = nil) {
        self.fromClip = fromClip
        self.layer = layer
        self.clicks = clicks
        self.look = look
        self.height = height
        self.from = from
        self.ripple = ripple
        self.name = name
    }
}

/// What add_pointer answers.
public struct AgentPointerAdded: Encodable, Hashable, Sendable {
    public let layer: String
    public let name: String
    public let look: String
    public let height: Double
    /// Each click's moment, in seconds on the video's clock.
    public let clicks: [Double]
    /// When it is on screen.
    public let fromSeconds: Double
    public let toSeconds: Double
}

extension PhotonzDocument {

    /// Lands an add_pointer call. Nothing changes where it is refused.
    /// Lands an add_pointer call. `recorded` is the record beside the file of
    /// the clip `fromClip` names, which only the app can read.
    public mutating func agentAddPointer(_ call: AgentPointerCall,
                                         recorded: [PointerClick]? = nil) -> Result<AgentPointerAdded, AgentToolError> {
        func fail(_ words: String) -> Result<AgentPointerAdded, AgentToolError> {
            .failure(AgentToolError("add_pointer: \(words)"))
        }
        var call = call
        if let clip = call.fromClip {
            guard call.layer == nil else { return fail("give layer or fromClip, not both.") }
            guard let uuid = UUID(uuidString: clip), layer(id: uuid)?.movie != nil else {
                return fail("\(clip) is not a recording on this video. read_document lists the clips.")
            }
            call.clicks = pointerClicks(fromClip: uuid, recorded: recorded) + call.clicks
            call.clicks.sort { $0.atMS < $1.atMS }
            if call.clicks.isEmpty { return fail("that recording has no clicks a pointer can make.") }
        }
        let id: UUID
        if let named = call.layer {
            guard let found = UUID(uuidString: named), let layer = layer(id: found) else {
                return fail("there is no layer \(named). read_document lists the layers.")
            }
            guard layer.isPointer else { return fail("\(layer.name) is not a pointer.") }
            id = found
            var refused: AgentToolError?
            for click in call.clicks {
                if case .failure(let error) = addPointerClick(click, to: id) { refused = error; break }
            }
            if let refused { return fail(refused.message) }
            let change = setPointer(id) { rig in
                if let look = call.look { rig.look = look }
                if let height = call.height { rig.height = height }
                if let from = call.from { rig.enterFrom = from }
                if let ripple = call.ripple { rig.ripple = ripple }
            }
            if case .failure(let error) = change { return fail(error.message) }
            if let name = call.name { updateLayer(id: id) { $0.name = name } }
        } else {
            guard !call.clicks.isEmpty else { return fail("give at least one click: seconds, x and y.") }
            switch addPointer(clicks: call.clicks, look: call.look ?? .glass, height: call.height,
                              enterFrom: call.from, name: call.name ?? "Pointer") {
            case .success(let made): id = made
            case .failure(let error): return fail(error.message)
            }
            if call.ripple == false, case .failure(let error) = setPointer(id, { $0.ripple = false }) {
                return fail(error.message)
            }
        }
        guard let layer = layer(id: id), let rig = layer.pointer, let time = layer.time else {
            return fail("the pointer could not be made.")
        }
        return .success(AgentPointerAdded(layer: id.uuidString, name: layer.name, look: rig.look.rawValue,
                                          height: rig.height,
                                          clicks: rig.clicks.map { Double($0.atMS) / 1000 },
                                          fromSeconds: Double(time.inMS) / 1000,
                                          toSeconds: Double(time.outMS) / 1000))
    }
}

extension AgentTools {

    static let pointerTools: [AgentTool] = [
        AgentTool(
            name: "add_pointer",
            description: "A big product-shot pointer on a video: it flies in turning in space, presses each spot (a squash, a lean, its shadow closing) and sends a ring out. One layer with ordinary keys, worked out from its clicks. fromClip makes the clicks a recording kept; layer adds clicks to a pointer or changes its look. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "A pointer's id from read_document, to add clicks to it or change it rather than make a new one."],
                "clicks": ["type": "array", "description": "Where it presses and when: the spot its tip lands on, in canvas points from the top left, and the moment the button goes down. At least 0.45 s apart.",
                           "items": ["type": "object", "properties": [
                               "seconds": ["type": "number", "minimum": 0, "description": "When it presses, on the video's clock."],
                               "x": ["type": "number", "description": "Across, from the left."],
                               "y": ["type": "number", "description": "Down, from the top."],
                           ], "required": ["seconds", "x", "y"], "additionalProperties": false]],
                "look": ["type": "string", "enum": .array(PointerLook.allCases.map { .string($0.rawValue) }),
                         "description": "glass: a lit blue to violet glass arrow (the default); white: the Mac's own; black."],
                "height": ["type": "number", "minimum": 12, "maximum": 1000, "description": "Tip to base, in canvas points. A tenth of the frame's height when left out."],
                "from": ["type": "object", "description": "Where its tip flies in from, in canvas points. Below and to the right of the first click when left out.",
                         "properties": ["x": ["type": "number"], "y": ["type": "number"]],
                         "required": ["x", "y"], "additionalProperties": false],
                "fromClip": ["type": "string", "description": "A recording's id from read_document: the pointer makes the clicks Photonz kept while recording it, where they land on the canvas, instead of (or as well as) clicks."],
                "ripple": ["type": "boolean", "description": "Whether each click sends a ring out. True when left out."],
                "name": ["type": "string", "description": "The layer's name in the Layers list. Pointer when left out."],
            ])),
    ]

    static let pointerToolNames: Set<String> = Set(pointerTools.map(\.name))

    static func pointerRequest(_ name: String, _ args: [String: AgentJSON],
                               document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        var clicks: [PointerRigClick] = []
        for json in args["clicks"]?.arrayValue ?? [] {
            guard let seconds = json["seconds"]?.doubleValue, let x = json["x"]?.doubleValue,
                  let y = json["y"]?.doubleValue else { return fail("each click needs seconds, x and y.") }
            clicks.append(PointerRigClick(atMS: Int((seconds * 1000).rounded()), point: CGPoint(x: x, y: y)))
        }
        var look: PointerLook?
        if let word = args["look"]?.stringValue {
            guard let named = PointerLook(rawValue: word) else {
                return fail("there is no look called \(word): glass, white or black.")
            }
            look = named
        }
        let layer = args["layer"]?.stringValue
        let fromClip = args["fromClip"]?.stringValue
        if layer == nil, fromClip == nil, clicks.isEmpty { return fail("give clicks (seconds, x and y) or fromClip.") }
        var from: CGPoint?
        if let json = args["from"], let x = json["x"]?.doubleValue, let y = json["y"]?.doubleValue {
            from = CGPoint(x: x, y: y)
        }
        return .success(.addPointer(document: document, call: AgentPointerCall(
            layer: layer, clicks: clicks, look: look, height: args["height"]?.doubleValue, from: from,
            ripple: args["ripple"]?.boolValue, name: args["name"]?.stringValue, fromClip: fromClip)))
    }
}
