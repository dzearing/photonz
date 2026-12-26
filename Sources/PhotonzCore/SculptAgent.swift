import Foundation

// MARK: - Skeletons and sculpts by model_solid
//
// {"skeleton": [{"at": [x,y,z], "radius": r, "from": n}, ...], "symmetry", "detail", "sculpt"}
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
        ], "description": "Rough out an organic body (a creature, a hand, a vase, a gourd) as balls joined in a tree, metres, y up: each ball grows from an earlier one and the skin runs between them as a tapered tube, blended where tubes meet. One closed, evenly meshed skin is made at once (a sculpt). With \"symmetry\": \"x\" it is alike on both sides of x = 0: give the middle and one side (x > 0) only, a ball at x = 0 is shared; unsaid, every ball stands where it is given. \"detail\": the triangle size in metres (a quarter of the smallest ball unsaid). With \"sculpt\": a sculpt's id or last, its skeleton is replaced by this one and the skin made again. The answer's sculpts list each one's balls, triangles, smallest angle, bounds and volume."],
        "sculpt": ["type": ["integer", "string"], "description": "With skeleton: the sculpt (id or last) whose skin is made again from the new balls. With stroke: the sculpt it works on (last unsaid)."],
        "stroke": ["type": "string", "enum": .array(SculptBrush.allCases.map { .string($0.rawValue) }), "description": "Sculpt with a brush along \"path\" (points on the surface, metres), \"radius\" metres. Build: clayLayers lays flat slabs that stack each pass, clayStrips square crisp strips, clay fills hollows and joins into one mass, draw raises a ridge, inflate swells. Carve: crease cuts a fine line, groove a flat-floored channel with lips, chisel knocks out flat chips, rake scores five lines, opening lays lids over an eye: path round the slit, \"ball\" the eye already set (its size how thick a lid is, radius how far out the lids blend). Even: smooth, flatten, polish (hard planes), trim (only shaves), pinch sharpens a line. Move: grab carries everything within the radius of the first point along the rest, grabConnected only the joined surface (one lip), snakeHook pulls a horn or limb out along the path. Cover: texturing lays a whole surface over the brush's width, the one \"texture\" names, turned the way the stroke goes (scales, pebbles, wrinkles and grain are the same as brushes of their own). Grow, crisp pieces of their own: horn one tapered horn along the path through space, spikes a row of teeth, claws or spines along it. region paints an area with a number of its own (\"region\", a new one unsaid) to hide, show alone or mask with regions. mask covers what every later stroke must leave alone (strength 1; invert uncovers). invert turns one round. One pass of draw at strength 1 raises about half the radius. The surface adds triangles under the brush as it stretches (\"detail\": their size, the sculpt's or a quarter to an eighth of the radius unsaid). Laid on both sides when the sculpt has symmetry, unless \"symmetry\" says otherwise. One stroke a step; the answer's sculpts count strokes."],
        "remesh": ["type": "boolean", "description": "true: everything in the part (boxes, pushed and smooth solids, sculpts) made into ONE closed, evenly meshed sculpt at \"detail\" (the finest sculpt's unsaid), as a voxel remesh does: overlapping pieces join, buried parts go, sharp edges round to about the detail. Turns any part into a sculpt to stroke, evens a sculpt whose strokes left long triangles, or merges a hard part into a soft one. Closed solids only."],
        "mask": ["type": "string", "enum": .array(SculptMaskChange.allCases.map { .string($0.rawValue) }), "description": "The sculpt's whole mask (painted with stroke mask): invert it, blur its edge, or clear it. Clear it when done."],
        "regions": ["type": "string", "enum": .array(SculptRegionWord.allCases.map { .string($0.rawValue) }), "description": "The sculpt's painted regions: only (every other hidden) or hide \"region\", showAll, mask \"region\" (covers it), fromMask (the masked area becomes one), clear. What is hidden no stroke touches; pictures and exports show it. Region 0 is what is in none."],
        "region": ["type": "integer", "minimum": 0, "maximum": 255, "description": "A region's number, from the answer's sculpts."],
        "texture": ["type": "string", "description": .string("With stroke texturing, what it lays: \(SculptTextureKind.allCases.map(\.rawValue).joined(separator: ", ")); or a picture of your own, a layer's id in this document (hide the layer after) or a file's path, white standing up and black not at all. A one-point path stamps a picture whole and upright; a longer one rolls it out, its top the way the stroke goes. The brushes that press (draw, clay, crease, mask) take a picture too, and work through it.")],
        "textureSize": ["type": "number", "description": "A picture on another brush: how wide one is laid, a share of the brush's width: 1 unsaid, 0.25 sets four side by side (pores, bark, cloth)."],
        "extract": ["type": "number", "exclusiveMinimum": 0, "description": "Lift the masked area off as a closed shell this many metres thick, in a new part of its own called \"name\": armour, a sleeve, a shell. The sculpt and its mask stay."],
        "name": ["type": "string"],
        "slice": ["type": "array", "items": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3], "minItems": 2, "description": "Cut everything on one side of this line off the sculpt, straight through along \"through\" ([0,0,-1] unsaid, as seen from the front), and close the cut face. Two points are a straight cut (a flat base), more a curve; it runs on past both ends. \"closed\": true makes it a lasso and takes what is inside. \"away\": a point on the side that goes (the smaller side unsaid). Cut the same on the other side of x = 0 when \"symmetry\" is x (none unsaid)."],
        "away": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "path": ["type": "array", "items": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3], "minItems": 1],
        "radius": ["type": "number", "exclusiveMinimum": 0],
        "paths": ["type": "array", "items": ["type": "array", "items": ["type": "array", "items": ["type": "number"]]], "description": "Instead of path: several, laid as one stroke with the same brush. Rows beside each other a radius and a half apart cover one area with a texture."],
        "size": ["type": ["number", "array"], "items": ["type": "number"], "description": "Textures: how long one scale, brick or stitch is, or how wide one picture is laid, metres (what suits the radius unsaid), or a list from the stroke's start to its end. Pebbles about as long as the brush is wide make one row of plates; a one-point path makes one round plate."],
        "wide": ["type": "number", "description": "Scales, pebbles: how many times wider than usual, 1 unsaid; 3 lays a belly's plates down a stroke as wide as they are, or one row of tall beads."],
        "length": ["type": ["number", "array"], "items": ["type": "number"], "description": "Spikes: how long each is, metres (3 times the radius, which is its root's, unsaid), or a list along the stroke, their width with it."],
        "spacing": ["type": "number", "description": "Spikes: metres from one to the next."],
        "lean": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3, "description": "Spikes: the way their tips point; they curve to it. Out and along the stroke unsaid. Pebbles in a row or a single plate: studs drawn to a point this way, growing out of the skin behind (\"root\")."],
        "flat": ["type": "number", "description": "Horn, spikes: 0 round to 1 a blade. Pebbles: 0 beads to 1 flat plates, cracked apart."],
        "swell": ["type": "number", "description": "Horn, spikes: 0 a straight taper to 1 full, narrow at the skin and swelling out over it, as a claw or a cheek spike does."],
        "ridges": ["type": "integer", "description": "Horn, spikes: how many growth rings."],
        "root": ["type": "number", "description": "Horn, spikes, studs: 0 to 1, how far the skin climbs it, one surface with it (0.6); 0 stands it on top."],
        "flutes": ["type": "integer", "description": "Horn, spikes: how many lines cut along the length, deep at the root (a horn's strength sets how deep). A row of pebbles: lines worn across each plate."],
        "vary": ["type": "number", "description": "Textures, spikes: 0 all alike to 1 unruly."],
        "seed": ["type": "integer", "description": "Another arrangement of the same."],
        "ball": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4, "description": "Opening: [x, y, z, radius] of the eye the lids go over."],
        "over": ["type": "boolean", "description": "Textures: true lays it across texture already there (fine folds and grain on plates); unsaid it goes round it."],
        "strength": ["type": "number", "minimum": 0, "maximum": 1, "description": "0 to 1, 0.5 unsaid; grab and snakeHook always follow the path."],
        "invert": ["type": "boolean"],
        "falloff": ["type": "string", "enum": .array(SculptFalloff.allCases.map { .string($0.rawValue) })],
        "symmetry": ["type": ["string", "array"], "description": "With skeleton, or in a step alone (with \"sculpt\") to turn it on or off: x or none, kept with the sculpt. A new sculpt has none. With stroke, for that stroke only: x, y, z, none, or a list such as [\"x\", \"z\"]; unsaid, as the sculpt has it. x is across the sculpt's own middle (x = 0 until it is moved)."],
        "copySide": ["type": "string", "enum": ["left", "right"], "description": "What is on this side of the sculpt put on the other too, in place of what was there. right is x above its middle, on the right seen from the front."],
        "pressure": ["type": "array", "items": ["type": "number", "minimum": 0, "maximum": 1], "description": "A pen's pressure at each path point, scaling the strength."],
        "mirror": ["type": "boolean", "description": "With skeleton, true is the same as symmetry x."],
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
        if let raw = step["regions"] {
            func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
            guard let word = raw.stringValue.flatMap(SculptRegionWord.init(rawValue:)) else {
                return fail("regions is one of \(SculptRegionWord.allCases.map(\.rawValue).joined(separator: ", ")); paint one with \"stroke\": \"region\".")
            }
            let which = step["region"]?.intValue
            guard which.map({ (0...255).contains($0) }) ?? true, let change = word.change(which) else {
                return fail("regions \(word.rawValue) needs region: its number, from the answer's sculpts.")
            }
            guard let target = sculptTarget(step["sculpt"]) else { return fail("sculpt is a sculpt's id or last.") }
            return .success(.sculpt(.region(change, on: target ?? .last)))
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
        if let raw = step["copySide"] {
            guard let side = raw.stringValue, ["left", "right"].contains(side) else { return .failure(AgentToolError("copySide is left or right, the side that is kept.")) }
            guard let target = sculptTarget(step["sculpt"]) else { return .failure(AgentToolError("sculpt is a sculpt's id or last.")) }
            return .success(.sculpt(.copySide(right: side == "right", on: target ?? .last)))
        }
        var symmetry = step["mirror"]?.boolValue
        if let raw = step["symmetry"] {
            guard let w = raw.stringValue, ["x", "none"].contains(w) else { return .failure(AgentToolError("a sculpt's symmetry is x or none.")) }
            symmetry = w == "x"
        }
        guard let raw = step["skeleton"] else {
            guard step["symmetry"] != nil, let symmetry else { return nil }
            guard let target = sculptTarget(step["sculpt"]) else { return .failure(AgentToolError("sculpt is a sculpt's id or last.")) }
            return .success(.sculpt(.symmetry(symmetry, on: target ?? .last)))
        }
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
        return .success(.sculpt(.skeleton(balls, mirror: symmetry, detail: detail, on: target)))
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

    static func triple(_ raw: AgentJSON?) -> Vec3? {
        guard let xs = raw?.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
        return Vec3(xs[0], xs[1], xs[2])
    }

    /// What textures and spikes are told besides, read into `stroke`; the words
    /// of a refusal if it cannot be.
    private static func shape(_ step: [String: AgentJSON], _ stroke: inout SculptStroke) -> String? {
        /// A number, or several along the stroke.
        func along(_ key: String) -> (Double, [Double]?)?? {
            guard let raw = step[key] else { return .some(nil) }
            if let v = raw.doubleValue, v > 0, v.isFinite { return .some((v, nil)) }
            guard let vs = raw.arrayValue?.compactMap(\.doubleValue), vs.count == raw.arrayValue?.count,
                  let most = vs.max(), vs.allSatisfy({ $0 > 0 && $0.isFinite }) else { return nil }
            return .some((most, vs.map { $0 / most }))
        }
        guard let size = along("size"), let length = along("length") else {
            return "size and length are metres above 0, or a list of them from the stroke's start to its end."
        }
        if let (v, list) = size { (stroke.shape.size, stroke.shape.along) = (v, list) }
        if let (v, list) = length { (stroke.shape.length, stroke.shape.along) = (v, list ?? stroke.shape.along) }
        if let raw = step["spacing"] {
            guard let v = raw.doubleValue, v > 0, v.isFinite else { return "spacing is metres above 0." }
            stroke.shape.spacing = v
        }
        if let raw = step["lean"] {
            guard let v = triple(raw), v.length > 0 else { return "lean is [x,y,z], the way the spikes point." }
            stroke.shape.lean = v
        }
        if let raw = step["wide"] {
            guard let v = raw.doubleValue, (0.2...8).contains(v) else { return "wide is 0.2 to 8." }
            stroke.shape.wide = v
        }
        for (key, path) in [("flat", \SculptShape.flat), ("root", \SculptShape.root), ("vary", \SculptShape.vary), ("swell", \SculptShape.swell)] {
            guard let raw = step[key] else { continue }
            guard let v = raw.doubleValue, (0...1).contains(v) else { return "\(key) is 0 to 1." }
            stroke.shape[keyPath: path] = v
        }
        if let raw = step["ball"] {
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 4, xs.allSatisfy(\.isFinite), xs[3] > 0 else { return "ball is [x, y, z, radius] in metres." }
            stroke.shape.ball = SculptBall(center: Vec3(xs[0], xs[1], xs[2]), radius: xs[3])
        }
        if let raw = step["texture"] {
            let names = SculptTextureKind.allCases.map(\.rawValue).joined(separator: ", ")
            guard let from = raw.stringValue, !from.isEmpty else { return "texture is one of \(names), or a layer's id or a picture file's path." }
            let made = SculptTextureKind.named(from)
            if stroke.brush == .texturing, let made {
                stroke.shape.kind = made
            } else {
                if let made { return "\(made.rawValue) is laid by its own brush: \"stroke\": \"texturing\", \"texture\": \"\(made.rawValue)\"." }
                guard stroke.brush == .texturing || SculptTexture.fits(stroke.brush) else {
                    return "\(stroke.brush.rawValue) takes no texture; texturing does, and brushes that press on the surface, such as draw, clay or crease."
                }
                guard UUID(uuidString: from) != nil || from.contains(where: { "./~".contains($0) }) else {
                    return "there is no texture \(from): it is one of \(names), or a layer's id or a picture file's path."
                }
                stroke.shape.textureFrom = from
                // Whole up to its corners, unless a fade is asked for.
                if step["falloff"] == nil { stroke.falloff = .flat }
                if stroke.brush == .texturing {
                    // Pressed up out of the surface, as deep for its size as
                    // any other texture.
                    let wide = min(stroke.shape.size.map { $0 / (stroke.radius * 2) } ?? 1, 4)
                    stroke.brush = .draw
                    stroke.shape.textureSize = wide
                    stroke.strength *= min(wide, 1)
                    (stroke.shape.size, stroke.shape.along) = (nil, nil)
                }
            }
        } else if stroke.brush == .texturing {
            return "texturing needs \"texture\": one of \(SculptTextureKind.allCases.map(\.rawValue).joined(separator: ", ")), or a layer's id or a picture file's path."
        }
        if let raw = step["textureSize"] {
            guard let v = raw.doubleValue, (0.02...4).contains(v) else { return "textureSize is 0.02 to 4, a share of the brush's width." }
            stroke.shape.textureSize = v
        }
        if let raw = step["region"] {
            guard let v = raw.intValue, (1...255).contains(v) else { return "region is 1 to 255." }
            stroke.shape.region = v
        }
        if let raw = step["over"] {
            guard let v = raw.boolValue else { return "over is true or false." }
            stroke.shape.over = v
        }
        for (key, path, most) in [("ridges", \SculptShape.ridges, 80), ("flutes", \SculptShape.flutes, 60), ("seed", \SculptShape.seed, Int.max)] {
            guard let raw = step[key] else { continue }
            guard let v = raw.intValue, v >= 0, v <= most else { return "\(key) is a whole number from 0\(most < Int.max ? " to \(most)" : "")." }
            stroke.shape[keyPath: path] = v
        }
        return nil
    }

    /// A brush stroke step.
    static func strokeStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError> {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        let names = SculptBrush.allCases.map(\.rawValue).joined(separator: ", ")
        guard let name = step["stroke"]?.stringValue, let brush = SculptBrush(rawValue: name) else {
            return fail("stroke is a brush: one of \(names).")
        }
        // Many paths, the first the stroke's own.
        var step = step
        if step["path"] == nil, let rows = step["paths"]?.arrayValue, let first = rows.first {
            step["path"] = first
            step["paths"] = rows.count > 1 ? .array(Array(rows.dropFirst())) : nil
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
        var stroke = SculptStroke(brush: brush, path: path, radius: radius, symmetry: .ofTheSculpt)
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
        if let raw = step["paths"] {
            guard let lists = raw.arrayValue, !lists.isEmpty else { return fail("paths is a list of paths: [[[x,y,z], ...], ...].") }
            for (i, item) in lists.enumerated() {
                let points = item.arrayValue ?? [], row = points.compactMap { triple($0) }
                guard row.count == points.count, !row.isEmpty else { return fail("path \(i) of paths is points [[x,y,z], ...] in metres.") }
                stroke.more.append(row)
            }
        }
        if let raw = step["through"] {
            guard let v = triple(raw), v.length > 0 else { return fail("through is [x,y,z], the way you look at the sculpt: [0,0,-1] from the front.") }
            stroke.through = v
        }
        if let words = shape(step, &stroke) { return fail(words) }
        guard let target = sculptTarget(step["sculpt"]) else { return fail("sculpt is a sculpt's id or last.") }
        return .success(.sculpt(.stroke(stroke, on: target ?? .last)))
    }
}
