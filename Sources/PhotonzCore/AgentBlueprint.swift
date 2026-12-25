import CoreGraphics
import Foundation

// MARK: - set_blueprint: reference drawings for the modelling view
//
// An agent's way to the document's blueprints (`ModelerBlueprint`): add a
// picture to a standard view, set its real size from two of its pixels and
// the distance between them (or a width), move it, fade it, lock it, show it
// standing in perspective views, or take it away. Each call is one undo
// step; every call answers with the document's blueprints.

/// Set Size, as an agent says it: two pixels of the picture, from its top
/// left, and the distance between them in metres.
public struct AgentBlueprintMeasure: Hashable, Sendable {
    public var from: CGPoint
    public var to: CGPoint
    public var distance: Double
}

/// One set_blueprint call, checked.
public struct AgentBlueprintCall: Hashable, Sendable {
    /// A picture file to add.
    public var path: String?
    /// The blueprint to change, by its id from an earlier answer.
    public var blueprint: String?
    public var view: ModelerStandardView?
    public var width: Double?
    public var measure: AgentBlueprintMeasure?
    public var center: Vec3?
    public var move: Vec3?
    public var opacity: Double?
    public var locked: Bool?
    public var perspective: Bool?
    /// Quarter turns clockwise to add (negative: the other way).
    public var turn: Int?
    public var flipped: Bool?
    public var remove = false

    public init() {}

    /// True when it changes anything about a blueprint.
    public var changes: Bool {
        view != nil || width != nil || measure != nil || center != nil || move != nil || opacity != nil
            || locked != nil || perspective != nil || turn != nil || flipped != nil || remove
    }
}

/// A blueprint as an agent reads it.
public struct AgentBlueprintRead: Encodable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var view: String
    /// Metres across and up.
    public var width: Double
    public var height: Double
    /// Where its middle stands, metres.
    public var center: [Double]
    /// The picture's size in pixels, for `measure`.
    public var pixels: [Int]
    public var opacity: Double
    public var locked: Bool
    public var perspective: Bool
    /// Quarter turns clockwise it stands at, and whether it is mirrored.
    public var turns: Int
    public var flipped: Bool

    public init(_ b: ModelerBlueprint) {
        id = b.id.uuidString
        name = b.name
        view = b.view.rawValue
        width = b.width
        height = b.height
        center = [b.centre.x, b.centre.y, b.centre.z]
        pixels = [Int(b.pixelSize.width), Int(b.pixelSize.height)]
        opacity = b.opacity
        locked = b.locked
        perspective = b.inPerspective
        turns = b.quarterTurns
        flipped = b.flipped
    }
}

extension AgentTools {

    static let blueprintTool = AgentTool(
        name: "set_blueprint",
        description: "Reference drawings to trace in the modelling view (a car's side, top, front, back): each stands in one flat view, behind the model, never rendered or exported. Add with path and view; real size by measure (two pixels and the metres between) or width; line up with center or move; opacity, locked, perspective, remove. One undo per call; answers list the blueprints (call with nothing to read them).",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
            "path": ["type": "string", "description": "A picture file to add as a new blueprint."],
            "blueprint": ["type": "string", "description": "A blueprint's id from an earlier answer, to change it."],
            "view": ["type": "string", "enum": ["top", "front", "right", "back", "left", "bottom"], "description": "The flat view it stands in. A new one is front when left out."],
            "measure": ["type": "object", "description": "Its real size: two of its pixels (from its top left) and the metres between them, such as the wheel centres and the wheelbase. The from pixel stays where it stands.", "properties": [
                "from": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2],
                "to": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2],
                "distance": ["type": "number", "exclusiveMinimum": 0],
            ], "required": ["from", "to", "distance"]],
            "width": ["type": "number", "exclusiveMinimum": 0, "description": "Its width across in metres, its middle kept."],
            "center": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3, "description": "Where its middle stands, [x, y, z] metres."],
            "move": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3, "description": "Slides it by [x, y, z] metres, in its own plane."],
            "opacity": ["type": "number", "minimum": .number(0.05), "maximum": 1, "description": "How strongly it shows; a new one is 0.5."],
            "locked": ["type": "boolean", "description": "true: clicks go through it to the model; it cannot be picked or dragged."],
            "perspective": ["type": "boolean", "description": "true also shows it standing in its place in perspective views (Iso)."],
            "turn": ["type": "integer", "description": "Quarter turns clockwise to add, as seen in its view; -1 turns it back one (a plan drawn across the sheet stood along the side view's length)."],
            "flipped": ["type": "boolean", "description": "true mirrors it across (a drawing of the other side)."],
            "remove": ["type": "boolean", "description": "true takes it away."],
        ]))

    static func blueprintRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("set_blueprint: \(words)")) }
        func point(_ json: AgentJSON?, count: Int) -> [Double]? {
            guard let xs = json?.arrayValue?.compactMap(\.doubleValue), xs.count == count, xs.allSatisfy(\.isFinite) else { return nil }
            return xs
        }
        var call = AgentBlueprintCall()
        call.path = args["path"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        call.blueprint = args["blueprint"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if let said = args["view"]?.stringValue {
            guard let view = ModelerStandardView(named: said), view != .iso else {
                return fail("view is top, front, right, back, left or bottom, not \(said).")
            }
            call.view = view
        }
        if let raw = args["measure"] {
            guard let m = raw.objectValue, let a = point(m["from"], count: 2), let b = point(m["to"], count: 2),
                  let d = m["distance"]?.doubleValue else {
                return fail("measure is {\"from\": [x, y], \"to\": [x, y], \"distance\": metres}, pixels from the picture's top left.")
            }
            guard d.isFinite, d > 0 else { return fail("measure's distance is more than 0 metres.") }
            guard hypot(b[0] - a[0], b[1] - a[1]) > 0.5 else { return fail("measure's two pixels are the same point.") }
            call.measure = AgentBlueprintMeasure(from: CGPoint(x: a[0], y: a[1]), to: CGPoint(x: b[0], y: b[1]), distance: d)
        }
        if let w = args["width"] {
            guard let metres = w.doubleValue, metres.isFinite, metres > 0 else { return fail("width is more than 0 metres.") }
            call.width = metres
        }
        if args["center"] != nil {
            guard let c = point(args["center"], count: 3) else { return fail("center is [x, y, z] in metres.") }
            call.center = Vec3(c[0], c[1], c[2])
        }
        if args["move"] != nil {
            guard let m = point(args["move"], count: 3) else { return fail("move is [x, y, z] in metres.") }
            call.move = Vec3(m[0], m[1], m[2])
        }
        if let o = args["opacity"] {
            guard let v = o.doubleValue, ModelerBlueprint.opacityRange.contains(v) else {
                return fail("opacity is from 0.05 to 1.")
            }
            call.opacity = v
        }
        call.locked = args["locked"]?.boolValue
        call.perspective = args["perspective"]?.boolValue
        if let t = args["turn"] {
            guard let n = t.doubleValue, n == n.rounded(), abs(n) <= 3 else { return fail("turn is a whole number of quarter turns, -3 to 3.") }
            call.turn = Int(n)
        }
        call.flipped = args["flipped"]?.boolValue
        call.remove = args["remove"]?.boolValue ?? false
        if call.path == nil, call.blueprint == nil, call.changes {
            return fail("say blueprint (an id from an earlier answer) to change one, or path to add one.")
        }
        if call.path != nil, call.blueprint != nil { return fail("say path to add one, or blueprint to change one, not both.") }
        return .success(.setBlueprint(document: document, call: call))
    }
}
