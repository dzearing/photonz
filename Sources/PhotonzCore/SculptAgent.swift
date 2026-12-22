import Foundation

// MARK: - Skeletons and sculpts by model_solid
//
// {"skeleton": [{"at": [x,y,z], "radius": r, "from": n}, ...], "mirror", "detail", "sculpt"}
// skins a skeleton into a new sculpt, or with "sculpt" makes an existing
// one's skin again from new balls. The answer's sculpts say what came out.

extension AgentTools {

    /// Schema for the sculpt steps, merged into model_solid's.
    static let sculptStepSchema: [String: AgentJSON] = [
        "skeleton": ["type": "array", "minItems": 1, "items": [
            "type": "object",
            "properties": [
                "at": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
                "radius": ["type": "number", "exclusiveMinimum": 0],
                "from": ["type": "integer", "minimum": 0, "description": "The ball it grows from, by its place in this list (0 the first, always an earlier one); left out, a root."],
            ],
            "required": ["at", "radius"],
        ], "description": "Rough out an organic body (a creature, a hand, a vase, a gourd) as balls joined in a tree, metres, y up: each ball grows from an earlier one and the skin runs between them as a tapered tube, blended where tubes meet. One closed, evenly meshed skin is made at once (a sculpt). Mirrored across x = 0 unless \"mirror\": false, so give the middle and one side (x > 0): a ball at x = 0 is shared. \"detail\": the triangle size in metres (a quarter of the smallest ball unsaid). With \"sculpt\": a sculpt's id or last, its skeleton is replaced by this one and the skin made again. The answer's sculpts list each one's balls, triangles, smallest angle, bounds and volume."],
        "sculpt": ["type": ["integer", "string"], "description": "With skeleton: the sculpt (id or last) whose skin is made again from the new balls. With stroke: the sculpt it works on (last unsaid)."],
        "stroke": ["type": "string", "enum": .array(SculptBrush.allCases.map { .string($0.rawValue) }), "description": "Sculpt with a brush along \"path\" (points on the surface, metres), \"radius\" metres. Build: draw raises a ridge, clay fills and builds softly, clayLayers lays thick flat layers that stack each pass, clayStrips thin square strips, inflate swells. Carve: crease cuts a fine line, groove a flat-floored channel with lips, chisel knocks out flat chips, rake scores five lines. Even: smooth, flatten, polish (hard planes), trim (only shaves), pinch sharpens a line. Move: grab carries everything within the radius of the first point along the rest, grabConnected only the joined surface (one lip), snakeHook pulls a horn or limb out along the path. mask covers what every later stroke must leave alone (strength 1; invert uncovers). invert turns one round. One pass of draw at strength 1 raises about half the radius. The surface adds triangles under the brush as it stretches (\"detail\": their size, the sculpt's or a quarter to an eighth of the radius unsaid). Mirrored across x = 0 unless \"symmetry\" says otherwise. One stroke a step; the answer's sculpts count strokes."],
        "remesh": ["type": "boolean", "description": "true: everything in the part (boxes, pushed and smooth solids, sculpts) made into ONE closed, evenly meshed sculpt at \"detail\" (the finest sculpt's unsaid), as a voxel remesh does: overlapping pieces join, buried parts go, sharp edges round to about the detail. Turns any part into a sculpt to stroke, evens a sculpt whose strokes left long triangles, or merges a hard part into a soft one. Closed solids only."],
        "mask": ["type": "string", "enum": .array(SculptMaskChange.allCases.map { .string($0.rawValue) }), "description": "The sculpt's whole mask (painted with stroke mask): invert it, blur its edge, or clear it. Clear it when done."],
        "extract": ["type": "number", "exclusiveMinimum": 0, "description": "Lift the masked area off as a closed shell this many metres thick, in a new part of its own called \"name\": armour, a sleeve, a shell. The sculpt and its mask stay."],
        "name": ["type": "string"],
        "slice": ["type": "array", "items": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3], "minItems": 2, "description": "Cut everything on one side of this line off the sculpt, straight through along \"through\" ([0,0,-1] unsaid, as seen from the front), and close the cut face. Two points are a straight cut (a flat base), more a curve; it runs on past both ends. \"closed\": true makes it a lasso and takes what is inside. \"away\": a point on the side that goes (the smaller side unsaid). Cut the same on the other side of x = 0 when \"symmetry\" is x (none unsaid)."],
        "away": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "path": ["type": "array", "items": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3], "minItems": 1],
        "radius": ["type": "number", "exclusiveMinimum": 0],
        "strength": ["type": "number", "minimum": 0, "maximum": 1, "description": "0 to 1, 0.5 unsaid; grab and snakeHook always follow the path."],
        "invert": ["type": "boolean"],
        "falloff": ["type": "string", "enum": .array(SculptFalloff.allCases.map { .string($0.rawValue) })],
        "symmetry": ["type": ["string", "array"], "description": "x (unsaid), y, z, none, or a list such as [\"x\", \"z\"]: the planes through 0 the stroke is mirrored across."],
        "pressure": ["type": "array", "items": ["type": "number", "minimum": 0, "maximum": 1], "description": "A pen's pressure at each path point, scaling the strength."],
        "mirror": ["type": "boolean"],
        "detail": ["type": "number", "exclusiveMinimum": 0],
    ]

    /// A sculpt step; nil when `step` is some other step.
    static func sculptStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError>? {
        if step["stroke"] != nil { return strokeStep(step) }
        if step["slice"] != nil { return sliceStep(step) }
        if let raw = step["mask"] {
            guard let change = raw.stringValue.flatMap(SculptMaskChange.init(rawValue:)) else {
                return .failure(AgentToolError("mask is invert, blur or clear; paint one with \"stroke\": \"mask\"."))
            }
            guard let target = sculptTarget(step["sculpt"]) else { return .failure(AgentToolError("sculpt is a sculpt's id or last.")) }
            return .success(.sculpt(.mask(change, on: target ?? .last)))
        }
        if let raw = step["extract"] {
            guard let v = raw.doubleValue, v > 0, v.isFinite else { return .failure(AgentToolError("extract is the shell's thickness in metres, above 0.")) }
            guard let target = sculptTarget(step["sculpt"]) else { return .failure(AgentToolError("sculpt is a sculpt's id or last.")) }
            return .success(.sculpt(.extract(thickness: v, name: step["name"]?.stringValue, on: target ?? .last)))
        }
        if let raw = step["remesh"] {
            guard raw.boolValue == true else { return .failure(AgentToolError("remesh is true: the whole part made into one even sculpt.")) }
            var detail: Double?
            if let d = step["detail"] {
                guard let v = d.doubleValue, v > 0, v.isFinite else { return .failure(AgentToolError("detail is the triangle size in metres, above 0.")) }
                detail = v
            }
            return .success(.sculpt(.remesh(detail: detail)))
        }
        guard let raw = step["skeleton"] else { return nil }
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        guard let list = raw.arrayValue, !list.isEmpty else {
            return fail("skeleton is a list of balls, at least one: {\"at\": [x,y,z], \"radius\": r, \"from\": an earlier ball's number}.")
        }
        var balls: [SculptBall] = []
        for (i, item) in list.enumerated() {
            guard let o = item.objectValue else { return fail("ball \(i) is {\"at\": [x,y,z], \"radius\": r}.") }
            guard let xs = o["at"]?.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                return fail("ball \(i) needs \"at\": [x,y,z], its middle in metres.")
            }
            guard let r = o["radius"]?.doubleValue, r > 0, r.isFinite else { return fail("ball \(i) needs a radius above 0, in metres.") }
            var parent: Int?
            if let f = o["from"] {
                guard let n = f.intValue, n >= 0, n < i else {
                    return fail("ball \(i): from is the number of an earlier ball (0 the first), not \(f).")
                }
                parent = n
            }
            balls.append(SculptBall(center: Vec3(xs[0], xs[1], xs[2]), radius: r, parent: parent))
        }
        var target: ModelerSculptTarget?
        if let s = step["sculpt"] {
            if let n = s.intValue {
                target = .id(n)
            } else if let w = s.stringValue, w.lowercased() == "last" {
                target = .last
            } else if let w = s.stringValue, let n = Int(w) {
                target = .id(n)
            } else {
                return fail("sculpt is a sculpt's id or last.")
            }
        }
        var detail: Double?
        if let d = step["detail"] {
            guard let v = d.doubleValue, v > 0, v.isFinite else { return fail("detail is the triangle size in metres, above 0.") }
            detail = v
        }
        return .success(.sculpt(.skeleton(balls, mirror: step["mirror"]?.boolValue, detail: detail, on: target)))
    }

    private static func sculptTarget(_ raw: AgentJSON?) -> ModelerSculptTarget?? {
        guard let s = raw else { return .some(nil) }
        if let n = s.intValue { return .some(.id(n)) }
        if let w = s.stringValue, w.lowercased() == "last" { return .some(.last) }
        if let w = s.stringValue, let n = Int(w) { return .some(.id(n)) }
        return nil
    }

    /// A slice step.
    private static func sliceStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        func triple(_ raw: AgentJSON?) -> Vec3? {
            guard let xs = raw?.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return Vec3(xs[0], xs[1], xs[2])
        }
        let list = step["slice"]?.arrayValue ?? [], path = list.compactMap { triple($0) }
        guard path.count == list.count, path.count >= 2 else { return fail("slice is two points or more, [[x,y,z], ...] in metres: the line to cut along.") }
        var cut = SculptCut(path: path, through: Vec3(0, 0, -1))
        if let raw = step["through"] {
            guard let v = triple(raw), v.length > 0 else { return fail("through is [x,y,z], the way the cut goes through the model.") }
            cut.through = v
        }
        if let raw = step["away"] {
            guard let v = triple(raw) else { return fail("away is [x,y,z], a point on the side that goes.") }
            cut.away = v
        }
        if let raw = step["closed"] {
            guard let v = raw.boolValue else { return fail("closed is true or false.") }
            cut.closed = v
        }
        if let raw = step["invert"] {
            guard let v = raw.boolValue else { return fail("invert is true or false.") }
            cut.invert = v
        }
        var mirror = false
        if let raw = step["symmetry"] {
            guard let w = raw.stringValue, ["x", "none"].contains(w) else { return fail("a slice's symmetry is x or none.") }
            mirror = w == "x"
        }
        guard let target = sculptTarget(step["sculpt"]) else { return fail("sculpt is a sculpt's id or last.") }
        return .success(.sculpt(.slice(cut, mirror: mirror, on: target ?? .last)))
    }

    /// A brush stroke step.
    static func strokeStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        let names = SculptBrush.allCases.map(\.rawValue).joined(separator: ", ")
        guard let name = step["stroke"]?.stringValue, let brush = SculptBrush(rawValue: name) else {
            return fail("stroke is a brush: one of \(names).")
        }
        guard let list = step["path"]?.arrayValue, !list.isEmpty else {
            return fail("a stroke needs \"path\": points [[x,y,z], ...] on the sculpt's surface, metres.")
        }
        var path: [Vec3] = []
        for (i, item) in list.enumerated() {
            guard let xs = item.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else {
                return fail("path point \(i) is [x,y,z] in metres.")
            }
            path.append(Vec3(xs[0], xs[1], xs[2]))
        }
        if brush.drags, path.count < 2 {
            return fail("\(name) needs two points or more in its path: where it picks up the surface and where it pulls it to.")
        }
        guard let radius = step["radius"]?.doubleValue, radius > 0, radius.isFinite else {
            return fail("a stroke needs \"radius\": the brush's size in metres, above 0.")
        }
        var stroke = SculptStroke(brush: brush, path: path, radius: radius)
        if let raw = step["strength"] {
            guard let v = raw.doubleValue, (0...1).contains(v) else { return fail("strength is 0 to 1.") }
            stroke.strength = v
        }
        if let raw = step["invert"] {
            guard let v = raw.boolValue else { return fail("invert is true or false.") }
            stroke.invert = v
        }
        if let raw = step["falloff"] {
            guard let w = raw.stringValue, let f = SculptFalloff(rawValue: w) else {
                return fail("falloff is one of \(SculptFalloff.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            stroke.falloff = f
        }
        if let raw = step["symmetry"] {
            let words = raw.arrayValue?.compactMap(\.stringValue) ?? raw.stringValue.map { [$0] } ?? []
            var sym: SculptSymmetry = []
            for w in words {
                switch w.lowercased() {
                case "x": sym.insert(.x)
                case "y": sym.insert(.y)
                case "z": sym.insert(.z)
                case "none": break
                default: return fail("symmetry is x, y, z, none, or a list of them, not \(w).")
                }
            }
            if words.isEmpty { return fail("symmetry is x, y, z, none, or a list of them.") }
            stroke.symmetry = sym
        }
        if let raw = step["pressure"] {
            guard let ps = raw.arrayValue?.compactMap(\.doubleValue), !ps.isEmpty, ps.allSatisfy({ (0...1).contains($0) }) else {
                return fail("pressure is a list of 0 to 1, one for each path point.")
            }
            stroke.pressure = ps
        }
        if let d = step["detail"] {
            guard let v = d.doubleValue, v > 0, v.isFinite else { return fail("detail is the triangle size in metres, above 0.") }
            stroke.detail = v
        }
        guard let target = sculptTarget(step["sculpt"]) else { return fail("sculpt is a sculpt's id or last.") }
        return .success(.sculpt(.stroke(stroke, on: target ?? .last)))
    }
}
