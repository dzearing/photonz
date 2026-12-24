import Foundation

// MARK: - Parts carried, copied and shared
//
// What Move, Rotate and Scale do to a part or group picked whole, and what
// Make Component and Make Unique do (`ModelerParts.swift` for the tree).
// A part that is no copy is carried by moving its own body; a component's
// copy keeps the body it shares and stands somewhere new (`place`). A group
// made a component makes each part in it one, so a window of a frame and a
// pane copies whole and an edit to one copy's frame reaches every frame.
//
// An agent does the same with model_solid's `arrange` list
// (`ModelerPartAction`).

extension ModelerPartPlace {
    /// Where a copy stands after `motion` carries it: a move or a turn about
    /// the upright carries over; anything else would stretch or tip one
    /// copy alone, which a shared body cannot, so it is nil.
    public func moved(by motion: ModelerMotion) -> ModelerPartPlace? {
        var next = self
        switch motion {
        case .move(let d):
            next.offset = offset + d
        case .rotate(let c, let axis, let deg):
            guard axis.length > 1e-12 else { return nil }
            let up = axis.normalized
            guard abs(abs(up.y) - 1) < 1e-9 else { return nil }
            let degrees = up.y > 0 ? deg : -deg
            // The shared body turns about the origin by `turn` then moves by
            // `offset`: turned again about c, the offset turns about c too.
            next.offset = ModelerMotion.rotate(centre: c, axis: Vec3(0, 1, 0), degrees: degrees).apply(offset)
            next.turn = turn + degrees
        case .scale:
            return nil
        }
        return next
    }
}

extension ModelerPartTree {

    /// Copies row `id` and every row in it, each with a new id, the copy's
    /// top row named afresh ("Window 2"), put just above the original in its
    /// list. `follow` is given each part of the copy to carry it (move its
    /// body, or a copy's place); when it says false for any, nothing changes
    /// and nil comes back. Returns the copy's id.
    @discardableResult
    public mutating func duplicate(_ id: UUID, follow: (inout ModelerPart) throws -> Bool) rethrows -> UUID? {
        guard let original = node(id), let p = path(of: id) else { return nil }
        func copy(_ row: ModelerPart) throws -> ModelerPart? {
            var made = row
            made = ModelerPart(id: UUID(), name: row.name, body: row.body ?? ModelRef(fileExtension: ModeledSolid.fileExtension))
            made.hidden = row.hidden
            made.locked = row.locked
            made.component = row.component
            made.place = row.place
            made.plant = row.plant
            made.lamp = row.lamp
            if let kids = row.children {
                made.body = nil
                var list: [ModelerPart] = []
                for kid in kids {
                    guard let c = try copy(kid) else { return nil }
                    list.append(c)
                }
                made.children = list
                return made
            }
            return try follow(&made) ? made : nil
        }
        guard var top = try copy(original) else { return nil }
        top.name = freshName(original.name)
        insert(top, into: parent(of: id)?.id, at: p.last ?? 0)
        return top.id
    }

    /// Make Component: each part in `id` (itself when it is a part) that is
    /// not yet a component's copy becomes the first copy of a component of
    /// its own. Returns the components made; empty when every part already
    /// was one.
    @discardableResult
    public mutating func makeComponent(_ id: UUID) -> [UUID] {
        var made: [UUID] = []
        for part in parts(in: id) where part.component == nil {
            let component = UUID()
            update(part.id) { $0.component = component }
            made.append(component)
        }
        return made
    }

    /// Whether every part in `id` is a component's copy.
    public func isComponent(_ id: UUID) -> Bool {
        let inside = parts(in: id)
        return !inside.isEmpty && inside.allSatisfy { $0.component != nil }
    }

    /// Whether any part in `id` is a component's copy (Make Unique has work).
    public func holdsComponent(_ id: UUID) -> Bool {
        parts(in: id).contains { $0.component != nil }
    }

    /// Make Unique: each copy in `id` gets a body of its own, as it stands,
    /// from `body` (nil leaves that one as it was), and stops following the
    /// others. False when nothing in `id` was a copy.
    @discardableResult
    public mutating func makeUnique(_ id: UUID, body: (ModelerPart) throws -> ModelRef?) rethrows -> Bool {
        var changed = false
        for part in parts(in: id) where part.component != nil {
            guard let own = try body(part) else { continue }
            update(part.id) {
                $0.component = nil
                $0.place = nil
                $0.body = own
            }
            changed = true
        }
        return changed
    }

    /// The rows `names` name (by name, ignoring case, or by id), in the
    /// order said; nil with the first name not found.
    public func rows(named names: [String]) -> Result<[ModelerPart], ModelerPartMissing> {
        var found: [ModelerPart] = []
        for name in names {
            guard let row = UUID(uuidString: name).flatMap({ node($0) }) ?? node(named: name) else {
                return .failure(ModelerPartMissing(name: name))
            }
            found.append(row)
        }
        return .success(found)
    }
}

/// A part or group an agent named that the model has not got.
public struct ModelerPartMissing: Error, Hashable, Sendable {
    public var name: String
}

// MARK: - model_solid's arrange list

/// One thing done to a model's parts, by name: what a hand does in the
/// Layers list and with Move on a part picked whole.
public enum ModelerPartAction: Hashable, Sendable {
    case hide([String])
    case show([String])
    /// Shown alone, everything else hidden.
    case solo(String)
    /// Every part shown again.
    case showAll
    case lock([String])
    case unlock([String])
    /// Wrapped in a new group (named, or Group, Group 2...).
    case group([String], name: String?)
    case ungroup(String)
    /// Carried by the motion; `copies` above 0 leaves them and makes that
    /// many copies, each a step further on.
    case move([String], ModelerMotion, copies: Int)
    case component([String])
    case unique([String])
    case rename(String, to: String)
    /// Moved into the group named (the top list when nil), below its rows.
    case regroup([String], into: String?)
    /// Copies of a part stood on a sculpt's surface (`SculptInsert.swift`).
    case insert(String, ModelerPartInsert)

    /// The rows this action names.
    public var names: [String] {
        switch self {
        case .hide(let n), .show(let n), .lock(let n), .unlock(let n), .component(let n), .unique(let n): n
        case .group(let n, _), .move(let n, _, _), .regroup(let n, _): n
        case .solo(let n), .ungroup(let n), .rename(let n, _), .insert(let n, _): [n]
        case .showAll: []
        }
    }
}

extension AgentTools {

    static let arrangeWords = ["hide", "show", "solo", "showAll", "lock", "unlock", "group", "ungroup", "move", "rotate",
                               "scale", "copy", "component", "unique", "rename", "regroup", "insert"]

    /// The arrange list's schema, beside model_solid's steps.
    static let arrangeProperty: AgentJSON = [
        "type": "array",
        "description": "Parts arranged after the steps, in order, by name or id (the answer lists them): {\"do\": \"hide\" or \"show\" or \"lock\" or \"unlock\" or \"component\" (copies made after share one body: change one, all change) or \"unique\" (a copy stops following), \"part\": name or [names]}, {\"do\": \"solo\", \"part\"} (shown alone), {\"do\": \"showAll\"}, {\"do\": \"group\", \"part\": [names], \"name\"}, {\"do\": \"ungroup\", \"part\"}, {\"do\": \"move\", \"part\", \"by\": [x,y,z]}, {\"do\": \"rotate\", \"part\", \"center\", \"angle\", \"axis\"}, {\"do\": \"scale\", \"part\", \"center\", \"factor\"}, {\"do\": \"copy\", \"part\", \"by\": [x,y,z] (or center and angle), \"copies\": n} (n copies a step apart, the part left where it was), {\"do\": \"rename\", \"part\", \"name\"}, {\"do\": \"regroup\", \"part\": [names], \"into\": a group's name (left out: the top of the list)}, {\"do\": \"insert\", \"part\", \"at\": [[x,y,z], ...], \"width\": metres, \"turn\", \"sink\", \"mirror\": true} (a copy stood on the nearest sculpt at each point, its base on the skin and its up the way the skin faces, or \"facing\": [x,y,z]; width is its foot's longer side, sink 0 to 1 how much is under the skin, 0.15 unsaid; the copies go in a group of their own: eyes, teeth, studs, buckles). A part or group moves whole, never stretching what it touches.",
        "items": ["type": "object", "properties": [
            "do": ["type": "string", "enum": .array(arrangeWords.map(AgentJSON.string))],
            "part": ["type": ["string", "array"]],
            "name": ["type": "string"],
            "into": ["type": "string"],
            "by": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
            "center": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
            "axis": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
            "angle": ["type": "number"],
            "factor": ["type": ["number", "array"]],
            "copies": ["type": "integer", "minimum": 1, "maximum": 100],
            "at": ["type": "array", "items": ["type": "array", "items": ["type": "number"]], "minItems": 1, "maxItems": 200],
            "width": ["type": "number", "exclusiveMinimum": 0],
            "facing": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
            "turn": ["type": "number"],
            "sink": ["type": "number", "minimum": 0, "maximum": 1],
            "mirror": ["type": "boolean"],
        ]],
    ]

    /// One arrange item read; the words say what is wrong.
    static func partAction(_ json: AgentJSON) -> Result<ModelerPartAction, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerPartAction, AgentToolError> { .failure(AgentToolError(words)) }
        guard let item = json.objectValue, let word = item["do"]?.stringValue else {
            return fail("each arrange item is an object with do, such as {\"do\": \"hide\", \"part\": \"Roof\"}.")
        }
        let names: [String]
        if let one = item["part"]?.stringValue, !one.isEmpty {
            names = [one]
        } else if let list = item["part"]?.arrayValue {
            names = list.compactMap(\.stringValue).filter { !$0.isEmpty }
        } else {
            names = []
        }
        func vec(_ key: String) -> Vec3?? {
            guard let raw = item[key] else { return .some(nil) }
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return .some(Vec3(xs[0], xs[1], xs[2]))
        }
        guard word == "showAll" || !names.isEmpty else { return fail("\(word) needs part: a part's or group's name.") }
        switch word {
        case "hide": return .success(.hide(names))
        case "show": return .success(.show(names))
        case "lock": return .success(.lock(names))
        case "unlock": return .success(.unlock(names))
        case "component": return .success(.component(names))
        case "unique": return .success(.unique(names))
        case "showAll": return .success(.showAll)
        case "solo": return .success(.solo(names[0]))
        case "ungroup": return .success(.ungroup(names[0]))
        case "group": return .success(.group(names, name: item["name"]?.stringValue))
        case "regroup":
            let into = item["into"]?.stringValue
            return .success(.regroup(names, into: into?.isEmpty == true ? nil : into))
        case "rename":
            guard let to = item["name"]?.stringValue, !to.isEmpty else { return fail("rename needs name, the new one.") }
            return .success(.rename(names[0], to: to))
        case "insert":
            let list = item["at"]?.arrayValue ?? []
            // One point may be given bare.
            let points = list.first?.doubleValue != nil ? [triple(item["at"])].compactMap { $0 } : list.compactMap { triple($0) }
            guard !points.isEmpty, points.count == (list.first?.doubleValue != nil ? 1 : list.count), points.count <= 200 else {
                return fail("insert needs at: [[x,y,z], ...], up to 200 places on the sculpt.")
            }
            var put = ModelerPartInsert(at: points)
            if let raw = item["width"] {
                guard let v = raw.doubleValue, v > 0, v.isFinite else { return fail("width is metres above 0.") }
                put.width = v
            }
            if let raw = item["facing"] {
                guard let v = triple(raw), v.length > 0 else { return fail("facing is [x,y,z], the way the copies stand.") }
                put.facing = v
            }
            if let raw = item["turn"] {
                guard let v = raw.doubleValue, v.isFinite else { return fail("turn is degrees.") }
                put.turn = v
            }
            if let raw = item["sink"] {
                guard let v = raw.doubleValue, (0...1).contains(v) else { return fail("sink is 0 to 1.") }
                put.sink = v
            }
            put.mirror = item["mirror"]?.boolValue ?? false
            return .success(.insert(names[0], put))
        case "move", "rotate", "scale", "copy":
            guard let by = vec("by"), let center = vec("center"), let axis = vec("axis") else {
                return fail("by, center and axis are [x, y, z].")
            }
            let copies = word == "copy" ? max(item["copies"]?.intValue ?? 1, 1) : 0
            let motion: ModelerMotion
            if let by, word != "rotate", word != "scale" {
                motion = .move(by)
            } else if let angle = item["angle"]?.doubleValue, angle.isFinite, word != "scale" {
                motion = .rotate(centre: center ?? .zero, axis: axis ?? Vec3(0, 1, 0), degrees: angle)
            } else if word == "scale" {
                if let f = item["factor"]?.doubleValue, f > 0 {
                    motion = .scale(centre: center ?? .zero, factors: Vec3(f, f, f))
                } else if let fs = item["factor"]?.arrayValue?.compactMap(\.doubleValue), fs.count == 3, fs.allSatisfy({ $0 > 0 }) {
                    motion = .scale(centre: center ?? .zero, factors: Vec3(fs[0], fs[1], fs[2]))
                } else {
                    return fail("scale needs factor above 0, or [x, y, z].")
                }
            } else {
                return fail("\(word) needs by: [x, y, z]\(word == "move" ? "" : ", or center and angle").")
            }
            return .success(.move(names, motion, copies: copies))
        default:
            return fail("do is one of \(arrangeWords.joined(separator: ", ")), not \(word).")
        }
    }
}
