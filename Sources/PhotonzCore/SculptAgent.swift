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
        "sculpt": ["type": ["integer", "string"], "description": "With skeleton: the sculpt (id or last) whose skin is made again from the new balls."],
        "mirror": ["type": "boolean"],
        "detail": ["type": "number", "exclusiveMinimum": 0],
    ]

    /// A sculpt step; nil when `step` is some other step.
    static func sculptStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError>? {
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
}
