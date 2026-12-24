import Foundation

// model_solid's `lamp`: a light fixture built by rules as a part of the model
// (`LampFixture.swift`), standing, hung or on a wall at a point in metres.
// Said again on a lamp part it changes what is said and keeps the rest.

/// A lamp as model_solid's `lamp` says it.
public struct AgentLampCall: Hashable, Sendable {
    public var kind: LampKind?
    public var at: Vec3?
    public var size: Vec3?
    public var lumens: Double?
    public var kelvin: Double?
    /// Percent, 0 off.
    public var light: Double?
    public var facing: Double?
    public var up: Bool?

    public init() {}

    /// The lamp it asks for, over `start` or new; nil for a new one with no kind.
    public func spec(over start: LampSpec?) -> LampSpec? {
        guard var made = start ?? kind.map({ LampSpec(kind: $0) }) else { return nil }
        if let kind, kind != made.kind {
            // Another kind's usual bulb, unless this one's was set by hand.
            if made.lumens == made.kind.standardLumens { made.lumens = kind.standardLumens }
            if made.kelvin == made.kind.standardKelvin { made.kelvin = kind.standardKelvin }
            made.kind = kind
        }
        if let lumens { made.lumens = lumens }
        if let kelvin { made.kelvin = kelvin }
        if let light { made.level = light / 100 }
        if let facing { made.facing = facing }
        if let up { made.up = up }
        return made.bounded
    }

    /// Whether it moves or sizes the lamp's box.
    public var reshapes: Bool { at != nil || size != nil || facing != nil || kind != nil }

    public static func parse(_ json: AgentJSON) -> Result<AgentLampCall, AgentToolError> {
        func fail(_ words: String) -> Result<AgentLampCall, AgentToolError> { .failure(AgentToolError("lamp: \(words)")) }
        guard let o = json.objectValue else { return fail("say it as {\"kind\": \"pendant\", \"at\": [x, y, z]}.") }
        var call = AgentLampCall()
        if let said = o["kind"]?.stringValue {
            guard let kind = LampKind(named: said) else {
                return fail("kind is one of \(LampKind.allCases.map(\.rawValue).joined(separator: ", ")), not \(said).")
            }
            call.kind = kind
        }
        func triple(_ key: String) -> Vec3?? {
            guard let raw = o[key] else { return .some(nil) }
            guard let xs = raw.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return .some(Vec3(xs[0], xs[1], xs[2]))
        }
        guard let at = triple("at") else { return fail("at is [x, y, z] in metres.") }
        guard let size = triple("size") else { return fail("size is [width, height, depth] in metres.") }
        if let size {
            guard min(size.x, size.y, size.z) >= 0.004 else { return fail("size is [width, height, depth], each 4 mm or more.") }
        }
        call.at = at
        call.size = size
        func number(_ key: String, _ range: ClosedRange<Double>) -> Result<Double?, AgentToolError> {
            guard let raw = o[key] else { return .success(nil) }
            guard let n = raw.doubleValue, range.contains(n) else {
                return .failure(AgentToolError("lamp: \(key) runs \(Int(range.lowerBound)) to \(Int(range.upperBound))."))
            }
            return .success(n)
        }
        for (key, range, path) in [("lumens", LampSpec.lumensRange, \AgentLampCall.lumens), ("kelvin", LampSpec.kelvinRange, \.kelvin),
                                   ("light", 0...100, \.light), ("facing", -360...360, \.facing)] {
            switch number(key, range) {
            case .success(let v): call[keyPath: path] = v
            case .failure(let e): return .failure(e)
            }
        }
        call.up = o["up"]?.boolValue
        return .success(call)
    }

    /// model_solid's `lamp`, in its schema.
    static let property: AgentJSON = [
        "type": "object",
        "description": "Put a working lamp in as a part (part names it; a part already a lamp changes what is said): {\"kind\", \"at\": where it stands, hangs from or meets the wall, \"size\": [w,h,d], \"lumens\", \"kelvin\", \"light\": 0 off to 100, \"facing\": degrees from +z a sconce faces, \"up\": a strip shining up}. It lights the model under set_daylight. Leave steps out.",
        "properties": .object([
            "kind": .object(["type": "string", "enum": .array(LampKind.allCases.map { .string($0.rawValue) })]),
            "at": .object(["type": "array", "items": .object(["type": "number"])]),
            "size": .object(["type": "array", "items": .object(["type": "number"])]),
            "lumens": .object(["type": "number"]),
            "kelvin": .object(["type": "number"]),
            "light": .object(["type": "number", "minimum": 0, "maximum": 100]),
            "facing": .object(["type": "number"]),
            "up": .object(["type": "boolean"]),
        ]),
    ]
}
