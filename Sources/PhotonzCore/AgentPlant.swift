import Foundation

// MARK: - A plant in a model, for an agent
//
// model_solid's `plant`: a tree, a shrub, a hedge, a lawn or a potted plant
// grown by rules (`PlantGrowth.swift`) as a part of the model, standing at a
// point in metres and filling a box of a size. Said again on a plant part (by
// `part`), it changes what is said (its season, its seed, its size) and keeps
// the rest.

/// A plant as model_solid's `plant` says it.
public struct AgentPlantCall: Hashable, Sendable {
    public var kind: PlantKind?
    /// Where the middle of its foot stands, in metres.
    public var at: Vec3?
    /// Its box: width along x, height, depth along z, in metres.
    public var size: Vec3?
    /// Its height alone: the kind's own proportions grown to it.
    public var height: Double?
    public var seed: Int?
    public var season: PlantSeason?
    public var clip: PlantClip?
    /// How hard the wind blows on it when the scene plays, 0 to 1.
    public var wind: Double?

    public init(kind: PlantKind? = nil, at: Vec3? = nil, size: Vec3? = nil, height: Double? = nil, seed: Int? = nil,
                season: PlantSeason? = nil, clip: PlantClip? = nil, wind: Double? = nil) {
        self.kind = kind
        self.at = at
        self.size = size
        self.height = height
        self.seed = seed
        self.season = season
        self.clip = clip
        self.wind = wind
    }

    /// The plant it asks for, over `start` (a plant said again) or new. Nil
    /// for a new one with no kind.
    public func spec(over start: PlantSpec?) -> PlantSpec? {
        guard var made = start ?? kind.map({ PlantSpec(kind: $0) }) else { return nil }
        if let kind { made.kind = kind }
        if let seed { made.seed = seed }
        if let season { made.season = season }
        if let clip { made.clip = clip }
        if let wind { made.wind = wind }
        return made
    }

    /// The box it asks for: `size`, else the kind's own grown to `height`,
    /// else `current` (a plant said again), else the kind's own.
    public func box(for kind: PlantKind, current: Vec3?) -> Vec3? {
        if let size { return size }
        if let height {
            let own = kind.standardSize
            // A lawn's height is its blades', not a scale for its spread.
            if kind == .lawn { return Vec3(current?.x ?? own.x, height, current?.z ?? own.z) }
            let k = height / own.y
            return Vec3(own.x * k, height, own.z * k)
        }
        return current == nil ? kind.standardSize : nil
    }

    /// Whether it moves or sizes the plant's box.
    public var reshapes: Bool { at != nil || size != nil || height != nil }

    /// The words an agent says it in, checked.
    public static func parse(_ json: AgentJSON) -> Result<AgentPlantCall, AgentToolError> {
        func fail(_ words: String) -> Result<AgentPlantCall, AgentToolError> { .failure(AgentToolError("plant: \(words)")) }
        guard let o = json.objectValue else {
            return fail("say it as {\"kind\": \"broadleaf\", \"at\": [x, 0, z], \"height\": 8}.")
        }
        var call = AgentPlantCall()
        if let said = o["kind"]?.stringValue {
            guard let kind = PlantKind(named: said) else {
                return fail("kind is one of \(PlantKind.allCases.map(\.rawValue).joined(separator: ", ")), not \(said).")
            }
            call.kind = kind
        }
        func triple(_ key: String) -> Vec3?? {
            guard let raw = o[key] else { return .some(nil) }
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return .some(Vec3(xs[0], xs[1], xs[2]))
        }
        guard let at = triple("at") else { return fail("at is [x, y, z] in metres: where the middle of its foot stands.") }
        call.at = at
        guard let size = triple("size") else { return fail("size is [width, height, depth] in metres.") }
        if let size {
            guard size.x > 0.005, size.y > 0.005, size.z > 0.005 else { return fail("size is [width, height, depth], each above 5 mm.") }
            call.size = size
        }
        if let h = o["height"]?.doubleValue {
            guard h.isFinite, h > 0.005 else { return fail("height is metres, above 5 mm.") }
            call.height = h
        }
        if let seed = o["seed"]?.doubleValue, seed.isFinite { call.seed = Int(seed) }
        if let said = o["season"]?.stringValue {
            guard let season = PlantSeason(named: said) else {
                return fail("season is spring, summer, autumn or winter, not \(said).")
            }
            call.season = season
        }
        if let said = o["clip"]?.stringValue {
            guard let clip = PlantClip(rawValue: said.lowercased()) else {
                return fail("clip is \(PlantClip.allCases.map(\.rawValue).joined(separator: ", ")), not \(said).")
            }
            call.clip = clip
        }
        if let w = o["wind"] {
            guard let wind = w.doubleValue, wind.isFinite, (0...1).contains(wind) else {
                return fail("wind is 0 (still) to 1 (a gale): how hard it blows on the plant when the scene plays.")
            }
            call.wind = wind
        }
        return .success(call)
    }

    /// model_solid's `plant`, in its schema.
    static let property: AgentJSON = [
        "type": "object",
        "description": "Grow a plant as a part (part names it; a part already a plant changes what is said): {\"kind\", \"at\": [x,y,z] its foot, \"height\" or \"size\": [w,h,d] metres, \"seed\", \"season\", \"clip\", \"wind\" 0-1}. Leave steps out.",
        "properties": .object([
            "kind": .object(["type": "string", "enum": .array(PlantKind.allCases.map { .string($0.rawValue) })]),
            "at": .object(["type": "array", "items": .object(["type": "number"])]),
            "size": .object(["type": "array", "items": .object(["type": "number"])]),
            "height": .object(["type": "number"]),
            "seed": .object(["type": "integer"]),
            "season": .object(["type": "string", "enum": .array(PlantSeason.allCases.map { .string($0.rawValue) })]),
            "clip": .object(["type": "string", "enum": .array(PlantClip.allCases.map { .string($0.rawValue) })]),
            "wind": .object(["type": "number", "minimum": 0, "maximum": 1]),
        ]),
    ]
}

extension ModelContent {
    /// What `list` says each of its surfaces wears, over what they wore: a
    /// plant's leaves, bark, pot and soil (`PlantSpec.dress`). A surface the
    /// model has not got is left out.
    public mutating func wear(_ list: [ModelWorn]) {
        var all = worn ?? []
        for w in list {
            guard let s = w.surface, materials.contains(s) else { continue }
            all.removeAll { $0.surface == s }
            all.append(w)
        }
        worn = all.isEmpty ? nil : all
    }
}
