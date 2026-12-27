import CoreGraphics
import Foundation

// MARK: - match_pictures: clay that takes the shape in pictures
//
// An agent's way to `ClayWork`: two or more pictures of one thing from sides
// it names, and a lump of clay takes their shape in one call, one undo step.
// With score, a sculpt already there is measured against them and nothing
// changes. Either way the answer says how far off the clay is and why.

/// One picture, checked.
public struct AgentMatchPicture: Hashable, Sendable {
    public var path: String?
    public var layer: String?
    /// Degrees round (0 the front, 90 the side at x above 0) and up.
    public var yaw: Double
    public var pitch: Double
    /// How it is said in the answer: front, or 45 degrees round.
    public var says: String
    /// Landmarks placed by eye, 0 to 1 from the picture's top left.
    public var points: [String: CGPoint] = [:]
}

public struct AgentMatchCall: Hashable, Sendable {
    public var pictures: [AgentMatchPicture] = []
    /// Only say how far off the sculpt is.
    public var isScore = false
    public var layer: String?
    public var part: String?
    public var group: String?
    public var sculpt: Int?
    public var name: String?
    public var symmetric: Bool?
    public var height: Double?
    public var detail: Double?
    public var areas: [ClayArea] = []
    public init() {}
}

extension ClayArea {
    /// The subject in each picture cut in twelve, for when nobody names its parts.
    public static func everywhere(_ shots: [ClayShot], names: [String]) -> [ClayArea] {
        let down = ["top", "upper", "lower", "bottom"], across = ["left", "middle", "right"]
        return shots.enumerated().flatMap { i, shot -> [ClayArea] in
            guard let b = shot.picture.bounds else { return [] }
            let w = Double(shot.width), h = Double(shot.height), x = Double(b.x.lowerBound) / w, y = Double(b.y.lowerBound) / h
            let wide = Double(b.x.count) / w / 3, high = Double(b.y.count) / h / 4, name = names.indices.contains(i) ? names[i] : "picture \(i + 1)"
            return down.indices.flatMap { r in
                across.indices.map { c in
                    ClayArea(name: "\(name), \(down[r]) \(across[c])", boxes: [i: Box(x: x + Double(c) * wide, y: y + Double(r) * high, width: wide, height: high)])
                }
            }
        }
    }
}

/// The score as an agent reads it.
public struct AgentMatchScore: Encodable, Hashable, Sendable {
    public struct Picture: Encodable, Hashable, Sendable {
        public var from: String
        /// Parts in 100 of the two outlines shared.
        public var outline: Double
        /// Degrees the surface inside is turned from the picture's.
        public var facing: Double
        /// Where it was found to be taken from, when that is not where it was
        /// said to be: degrees round and up.
        public var found: [Double]?
    }
    public struct Why: Encodable, Hashable, Sendable {
        public var says: String
        /// Millimetres.
        public var mm: Double
        /// Which picture shows it (1 the first) and where on it, 0 to 1.
        public var picture: Int
        public var at: [Double]
    }
    public struct Area: Encodable, Hashable, Sendable {
        public var area: String
        /// Times as far off as two readings of the same thing may be.
        public var off: Double
        public var why: [Why]
    }
    public struct Landmarks: Encodable, Hashable, Sendable {
        /// Parts in 100 of the subject's height, on average and each.
        public var off: Double
        public var each: [String: Double]
        public var unsure: [String]
    }
    public var alike: Bool
    public var pictures: [Picture]
    /// Worst first.
    public var wrong: [Area]
    public var right: [String]
    public var landmarks: Landmarks?

    private static func found(_ said: (yaw: Double, pitch: Double), _ p: ClayPicture) -> [Double]? {
        let off = (p.yaw - said.yaw).remainder(dividingBy: 360)
        return !p.isSquare && max(abs(off), abs(p.pitch - said.pitch)) > 1 ? [p.yaw.rounded(), p.pitch.rounded()] : nil
    }

    private static func short(_ v: Double, _ by: Double) -> Double { (v * by).rounded() / by }

    public init(_ score: ClayScore, names: [String], said: [(yaw: Double, pitch: Double)] = [], placed: [ClayPicture] = []) {
        alike = score.isAlike
        pictures = score.views.enumerated().map { i, v in
            Picture(from: names.indices.contains(i) ? names[i] : "\(i + 1)", outline: Self.short(v.outline * 100, 10), facing: Self.short(v.facing, 10),
                    found: said.indices.contains(i) && placed.indices.contains(i) ? Self.found(said[i], placed[i]) : nil)
        }
        wrong = score.wrong.map { a in
            Area(area: a.name, off: Self.short(a.off, 10), why: a.faults.map { f in
                Why(says: f.words, mm: Self.short(f.amount * 1000, 10), picture: f.picture + 1, at: f.at.map { Self.short($0, 1000) })
            })
        }
        right = score.areas.filter { $0.off <= 1 }.map(\.name)
        if let off = score.marksOff {
            landmarks = Landmarks(off: Self.short(off * 100, 10),
                                  each: score.marks.reduce(into: [:]) { out, m in if let o = m.off { out[m.name] = Self.short(o * 100, 10) } },
                                  unsure: score.marks.filter { $0.off == nil }.map(\.name))
        }
    }
}

extension AgentTools {

    static let matchTool = AgentTool(
        name: "match_pictures",
        description: "Pulls clay to match two or more pictures of one thing from different sides, in half a minute: one closed sculpt brushes work on, one undo. Do it first for any sculpt with references. score true only measures the sculpt already there. Both say how far off it is and why, worst area first, with the pictures beside the clay in the same light. Best on plain backgrounds, taken straight on.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
            "pictures": ["type": "array", "minItems": 1, "maxItems": 8, "description": "At least two to match, one to score; one of them level, such as front.", "items": ["type": "object", "properties": [
                "path": ["type": "string", "description": "A picture file."],
                "layer": ["type": "string", "description": "Or a picture layer's id."],
                "from": ["type": "string", "enum": ["front", "right", "back", "left", "top", "bottom"], "description": "The side it shows: right is the side at x above 0, so on a right picture the front is on the left."],
                "yaw": ["type": "number", "description": "Instead of from: degrees round from the front toward right (45 is between them). Within 15 is near enough: beside two pictures taken square on (front and right), the angle is worked out."],
                "pitch": ["type": "number", "description": "Degrees the camera looks down from; 0 is level."],
                "points": ["type": "object", "description": "Landmarks you place by eye, {\"nose tip\": [x, y]}, 0 to 1 from the picture's top left; the same names in two pictures line them up. A face's own are found for you.", "additionalProperties": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2]],
            ]]],
            "score": ["type": "boolean", "description": "true: only measure the sculpt in layer (and part)."],
            "layer": ["type": "string", "description": "The modelled solid to work on; left out, a new one."],
            "part": ["type": "string", "description": "A part of it by name or id; a new name makes the part."],
            "group": ["type": "string", "description": "The group a new part goes in."],
            "sculpt": ["type": "integer", "description": "Which sculpt, when there are several. It is replaced where it stands."],
            "name": ["type": "string", "description": "The layer's name."],
            "symmetric": ["type": "boolean", "description": "true: alike on both sides of x, so one side picture does for both. Unsaid, as the sculpt already is, else false."],
            "height": ["type": "number", "exclusiveMinimum": 0, "description": "How tall the subject in the first level picture is, metres. Unsaid, the sculpt's own, else 0.25."],
            "detail": ["type": "number", "exclusiveMinimum": 0, "description": "Triangle size, metres. Unsaid, a two hundredth of its longest side."],
            "areas": ["type": "array", "description": "The subject's parts to score by name, boxed on the pictures; unsaid, a grid. Name the ones that matter (each ear, the spout, the heel).", "items": ["type": "object", "properties": [
                "name": ["type": "string"],
                "boxes": ["type": "array", "description": "picture 1 is the first; the rest 0 to 1 from its top left.", "items": ["type": "object", "properties": [
                    "picture": ["type": "integer", "minimum": 1], "x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number"], "height": ["type": "number"],
                ], "required": ["picture", "x", "y", "width", "height"]]],
            ], "required": ["name", "boxes"]]],
        ], required: ["pictures"]))

    static func matchRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("match_pictures: \(words)")) }
        func said(_ key: String, _ from: [String: AgentJSON]) -> String? { from[key]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        var call = AgentMatchCall()
        call.isScore = args["score"]?.boolValue ?? false
        call.layer = said("layer", args)
        call.part = said("part", args)
        call.group = said("group", args)
        call.name = said("name", args)
        call.symmetric = args["symmetric"]?.boolValue
        call.sculpt = args["sculpt"]?.doubleValue.flatMap { Int(exactly: $0) }
        guard let pictures = args["pictures"]?.arrayValue, !pictures.isEmpty else {
            return fail("say pictures: [{\"path\": file, \"from\": \"front\"}, {\"path\": file, \"from\": \"right\"}].")
        }
        guard pictures.count <= 8 else { return fail("up to 8 pictures.") }
        for (i, raw) in pictures.enumerated() {
            guard let p = raw.objectValue, let one = said("path", p) ?? said("layer", p) else { return fail("picture \(i + 1) needs a path or a layer.") }
            var picture = AgentMatchPicture(path: said("path", p), layer: said("path", p) == nil ? one : nil, yaw: 0, pitch: p["pitch"]?.doubleValue ?? 0, says: "")
            if let from = said("from", p) {
                switch from.lowercased() {
                case "front": break
                case "right": picture.yaw = 90
                case "back": picture.yaw = 180
                case "left": picture.yaw = -90
                case "top": picture.pitch = 90
                case "bottom": picture.pitch = -90
                default: return fail("picture \(i + 1): from is front, right, back, left, top or bottom, not \(from); or say yaw in degrees.")
                }
                picture.says = from.lowercased()
            } else if let yaw = p["yaw"]?.doubleValue, yaw.isFinite, abs(yaw) <= 360 {
                picture.yaw = yaw
                picture.says = "\(Int(yaw.rounded())) degrees round"
            } else {
                return fail("picture \(i + 1): say from, the side it shows, or yaw in degrees.")
            }
            guard picture.pitch.isFinite, abs(picture.pitch) <= 90 else { return fail("picture \(i + 1): pitch is from -90 to 90.") }
            for (name, at) in p["points"]?.objectValue ?? [:] {
                guard let xy = at.arrayValue?.compactMap(\.doubleValue), xy.count == 2, xy.allSatisfy({ (0...1).contains($0) }) else {
                    return fail("picture \(i + 1): \(name) is [x, y], 0 to 1 from the picture's top left.")
                }
                picture.points[name] = CGPoint(x: xy[0], y: xy[1])
            }
            call.pictures.append(picture)
        }
        if call.isScore {
            guard call.layer != nil else { return fail("say layer: the sculpt to score.") }
        } else {
            guard call.pictures.count > 1 else { return fail("matching takes two pictures or more, from different sides (front and right).") }
            let first = call.pictures[0]
            guard call.pictures.contains(where: { abs(sin(($0.yaw - first.yaw) * .pi / 360)) > 0.05 || abs($0.pitch - first.pitch) > 6 }) else {
                return fail("the pictures all show the same side; the depth comes from another, such as right.")
            }
        }
        for key in ["height", "detail"] {
            guard let raw = args[key] else { continue }
            guard let v = raw.doubleValue, v.isFinite, v > 0 else { return fail("\(key) is more than 0 metres.") }
            if key == "height" { call.height = v } else { call.detail = v }
        }
        for raw in args["areas"]?.arrayValue ?? [] {
            guard let a = raw.objectValue, let name = said("name", a), let boxes = a["boxes"]?.arrayValue, !boxes.isEmpty else {
                return fail("an area is {\"name\", \"boxes\": [{\"picture\": 1, \"x\", \"y\", \"width\", \"height\"}]}.")
            }
            var area = ClayArea(name: name, boxes: [:])
            for b in boxes {
                guard let b = b.objectValue, let n = b["picture"]?.doubleValue, let i = Int(exactly: n), call.pictures.indices.contains(i - 1) else {
                    return fail("\(name): picture is 1 to \(call.pictures.count).")
                }
                let v = ["x", "y", "width", "height"].compactMap { b[$0]?.doubleValue }
                guard v.count == 4, v.allSatisfy({ (0...1).contains($0) }), v[2] > 0, v[3] > 0 else { return fail("\(name): x, y, width and height are 0 to 1 of the picture.") }
                area.boxes[i - 1] = ClayArea.Box(x: v[0], y: v[1], width: v[2], height: v[3])
            }
            call.areas.append(area)
        }
        return .success(.matchPictures(document: document, call: call))
    }
}
