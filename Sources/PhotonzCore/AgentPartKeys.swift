import Foundation

// key_part: an agent keys one part or group of a modelled solid on the
// timeline (`ModelerPartKeys.swift`), the way set_keys keys a layer: a door
// swinging open on its hinge, a roof lifting off, a wall fading in. Keys are
// the timeline's own (`LayerMotion`), at the document's moments, read on the
// layer's own clock as every key is.

/// What key_part keys.
public enum AgentPartKeyed: String, CaseIterable, Hashable, Sendable {
    /// Where it is, x, y (up) and z in metres from where it was built.
    case move
    /// Degrees about its pivot's axis (a hinge), anticlockwise seen from the
    /// end the axis points to.
    case turn
    /// Percent of its built size, about its pivot.
    case size
    /// Percent: 0 gone, 100 as built.
    case opacity
    /// #RRGGBB: crossfades from key to key (`ModelerPartLooks.swift`).
    case color
    /// A real material by name: dissolves from key to key.
    case material
    /// A lamp's dimmer in percent: 0 off, 100 full on.
    case light

    /// The values it writes.
    var properties: [ModelerPartProperty] {
        switch self {
        case .move: [.moveX, .moveY, .moveZ]
        case .turn: [.turn]
        case .size: [.size]
        case .opacity: [.opacity]
        case .color: [.color]
        case .material: [.material]
        case .light: [.light]
        }
    }

    /// Whether its keys hold words (a colour, a material) rather than numbers.
    var isLook: Bool { self == .color || self == .material }
}

/// One key as an agent states it: one number, or x, y and z for a move.
public struct AgentPartKey: Hashable, Sendable {
    public var atMS: Int
    public var values: [Double]
    public var curve: EasingCurve?
    /// A colour's #RRGGBB or a material's name, for those; nil otherwise.
    public var word: String?

    public init(atMS: Int, values: [Double], curve: EasingCurve? = nil, word: String? = nil) {
        self.atMS = atMS
        self.values = values
        self.curve = curve
        self.word = word
    }
}

/// A key_part call.
public struct AgentKeyPart: Hashable, Sendable {
    public var layer: String
    /// The part or group, by name or id.
    public var part: String
    public var keyed: AgentPartKeyed
    public var keys: [AgentPartKey]
    public var replace: Bool
    /// What it turns and grows about, when said; kept on the part.
    public var pivot: ModelerPartPivot?
    /// What is tuned on the materials its keys name, when said.
    public var finish: MaterialTuning?

    public init(layer: String, part: String, keyed: AgentPartKeyed, keys: [AgentPartKey],
                replace: Bool = false, pivot: ModelerPartPivot? = nil, finish: MaterialTuning? = nil) {
        self.layer = layer
        self.part = part
        self.keyed = keyed
        self.keys = keys
        self.replace = replace
        self.pivot = pivot
        self.finish = finish
    }
}

/// What key_part did.
public struct AgentPartKeysSet: Encodable, Hashable, Sendable {
    public let layer: String
    public let part: String
    public let property: String
    /// How many keys it has now (a move counts its moments).
    public let keys: Int
    /// What it turns and grows about: a point and the axis through it.
    public let pivot: AgentPartPivotRead
    /// Every part and group of the model with keys, by name.
    public let keyedParts: [String]
}

public struct AgentPartPivotRead: Encodable, Hashable, Sendable {
    public let point: [Double]
    public let axis: [Double]

    init(_ pivot: ModelerPartPivot) {
        func tidy(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
        point = [pivot.point.x, pivot.point.y, pivot.point.z].map(tidy)
        axis = [pivot.axis.x, pivot.axis.y, pivot.axis.z].map(tidy)
    }
}

extension AgentTools {

    private static func xyz(_ json: AgentJSON?) -> Vec3? {
        if let list = json?.arrayValue?.compactMap(\.doubleValue), list.count == 3 { return Vec3(list[0], list[1], list[2]) }
        guard let x = json?["x"]?.doubleValue, let y = json?["y"]?.doubleValue, let z = json?["z"]?.doubleValue else { return nil }
        return Vec3(x, y, z)
    }

    private static let pointWords: AgentJSON = [
        "type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3,
        "description": "[x, y, z] in the model's metres (y up).",
    ]

    private static let materialNames = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")

    static let partKeyTools: [AgentTool] = [
        AgentTool(
            name: "key_part",
            description: "Key one part or group of a modelled solid on a video's timeline: a hinged piece swings open, a group lifts off, a part fades, recolours or turns into another material. move is x, y, z metres, turn degrees about its pivot or hinge, size, opacity and light (a lamp's) percents. A group's keys carry its parts. Keys already there stay unless replace is true. One undo step. How: recipes/modeling.md.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The model layer's id from read_document or model_solid's answer."],
                "part": ["type": "string", "description": "The part or group by its name or id, as model_solid's answer lists them."],
                "property": ["type": "string", "enum": .array(AgentPartKeyed.allCases.map { .string($0.rawValue) }),
                             "description": "move, turn, size, opacity, color, material or light."],
                "keys": ["type": "array", "description": "The keys, in any order.", "items": [
                    "type": "object",
                    "properties": [
                        "seconds": ["type": "number", "minimum": 0, "description": "The moment, from the start of the video."],
                        "value": ["description": .string("A number; for move, [x, y, z] in metres from where it was built (0, 0, 0 is where it stands); for color, #RRGGBB; for material, one of \(materialNames). The run to the next key crossfades the colour or dissolves the material."),
                                  "anyOf": [["type": "number"], ["type": "string"], ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3]]],
                        "curve": ["type": "string", "description": .string("The run from this key to the next: \(AgentKeyCurve.keyWords). \(AgentKeyCurve.keyAdvice). Ease in out when left out.")],
                    ],
                    "required": ["seconds", "value"], "additionalProperties": false,
                ]],
                "replace": ["type": "boolean", "description": "Make these the only keys this value of the part has."],
                "finish": ["type": "object", "description": "With property material: settings of the materials keyed, for this part alone, named as set_model's finish (tint, brightness, beam, flake, gloss, weave, color)."],
                "hinge": ["type": "object", "description": "The edge it turns about, kept on the part: two points on it. A turn is anticlockwise seen from the to end.",
                          "properties": ["from": pointWords, "to": pointWords], "required": ["from", "to"], "additionalProperties": false],
                "pivot": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3,
                          "description": "[x, y, z]: a point it turns (about the upright) and grows about, kept on the part. The middle of its bounds when neither this nor hinge was ever given."],
            ], required: ["layer", "part", "property", "keys"])),
        shapeKeyTool,
    ]

    static let partKeyToolNames: Set<String> = Set(partKeyTools.map(\.name))

    static func partKeyRequest(_ name: String, _ args: [String: AgentJSON],
                               document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let word = args["property"]?.stringValue, let keyed = AgentPartKeyed(rawValue: word) else {
            return fail("say property: move, turn, size, opacity, color or material.")
        }
        let part = (args["part"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        guard !part.isEmpty else { return fail("say part, by its name in model_solid's answer.") }
        let list = args["keys"]?.arrayValue ?? []
        guard !list.isEmpty else { return fail("give at least one key.") }
        var keys: [AgentPartKey] = []
        for key in list {
            guard let seconds = key["seconds"]?.doubleValue, seconds >= 0, let json = key["value"] else {
                return fail("each key has seconds and a value.")
            }
            var values: [Double] = []
            var word: String?
            if keyed == .color {
                guard let said = json.stringValue, let hex = hexColour(said) else { return fail("a color's value is #RRGGBB.") }
                word = hex
            } else if keyed == .material {
                guard let said = json.stringValue, let known = NaturalMaterial(named: said) else {
                    let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                    return fail("a material's value is one of \(names).")
                }
                word = known.rawValue
            } else if keyed == .move {
                guard let v = xyz(json) else { return fail("a move's value is [x, y, z] in metres from where it was built.") }
                values = [v.x, v.y, v.z]
            } else {
                guard let n = json.doubleValue else { return fail("\(keyed.rawValue) takes a number.") }
                values = [n]
            }
            for (property, value) in zip(keyed.properties, values) where !keyed.isLook {
                if let problem = property.problem(with: value) { return fail(problem) }
            }
            var curve: EasingCurve?
            if let said = key["curve"]?.stringValue {
                guard let named = AgentKeyCurve.keyCurve(named: said) else {
                    return fail("there is no curve called \(said). The curves are \(AgentKeyCurve.keyWords).")
                }
                curve = named
            }
            keys.append(AgentPartKey(atMS: Int((seconds * 1000).rounded()), values: values, curve: curve, word: word))
        }
        keys.sort { $0.atMS < $1.atMS }
        for (one, next) in zip(keys, keys.dropFirst()) where next.atMS - one.atMS <= PropertyKeys.nearMS {
            return fail("two keys at \(Double(one.atMS) / 1000) s are one key on the timeline; put them further apart.")
        }
        var pivot: ModelerPartPivot?
        if let hinge = args["hinge"] {
            guard let from = xyz(hinge["from"]), let to = xyz(hinge["to"]) else {
                return fail("a hinge is from and to, two [x, y, z] points on the edge it turns about.")
            }
            guard let made = ModelerPartPivot.hinge(from: from, to: to) else { return fail("a hinge's two points must be apart.") }
            pivot = made
        } else if let json = args["pivot"] {
            guard let point = xyz(json) else { return fail("pivot is [x, y, z] in metres.") }
            pivot = ModelerPartPivot(point: point)
        }
        var finish: MaterialTuning?
        if let said = args["finish"] {
            guard keyed == .material else { return fail("finish goes with property material.") }
            switch finishTuning(said) {
            case .success(let read): finish = read
            case .failure(let error): return fail(error.message)
            }
            let has = Set(keys.compactMap { $0.word.flatMap(NaturalMaterial.init(rawValue:)) }.flatMap(\.tunes))
            if let lacks = finish?.says.first(where: { !has.contains($0) }) {
                return fail("none of these materials has \(lacks.rawValue).")
            }
        }
        return .success(.keyPart(document: document, call: AgentKeyPart(
            layer: args["layer"]?.stringValue ?? "", part: part, keyed: keyed, keys: keys,
            replace: args["replace"]?.boolValue ?? false, pivot: pivot, finish: finish)))
    }
}

extension PhotonzDocument {

    /// Lands a key_part call. `bounds` reads a row's box in the model's
    /// metres (every part in a group), for the pivot of a row keyed for the
    /// first time with none said. Nothing changes where it is refused.
    public mutating func agentKeyPart(_ call: AgentKeyPart,
                                      bounds: (ModelerPart) -> (Vec3, Vec3)?) -> Result<AgentPartKeysSet, AgentToolError> {
        func fail(_ words: String) -> Result<AgentPartKeysSet, AgentToolError> { .failure(AgentToolError("key_part: \(words)")) }
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(call.layer) in this document. read_document lists the layer ids.")
        }
        guard var modeled = layer.model?.modeled else {
            return fail("\(layer.name) is not a modelled solid; key_part keys the parts of one made with model_solid.")
        }
        let tree = modeled.partTree
        guard !tree.isEmpty else { return fail("\(layer.name) has no parts. model_solid with part makes them.") }
        guard let node = UUID(uuidString: call.part).flatMap(tree.node) ?? tree.node(named: call.part) else {
            return fail("\(layer.name) has no part or group called \(call.part). Its rows are \(tree.all.map(\.name).joined(separator: ", ")).")
        }
        let owner = clockOwner(of: layer)
        if hasTime, let time = owner.time,
           let outside = call.keys.first(where: { $0.atMS < time.inMS || $0.atMS > time.outMS }) {
            return fail("\(layer.name) plays from \(Double(time.inMS) / 1000) to \(Double(time.outMS) / 1000) s, "
                        + "so there is no key at \(Double(outside.atMS) / 1000) s.")
        }
        var pivot = call.pivot ?? node.pivot
        if pivot == nil, let box = bounds(node) { pivot = .middle(of: box) }
        let kept = pivot
        var edited = tree
        edited.update(node.id) { $0.pivot = kept }
        modeled.partTree = edited

        startKeyLap()
        let clocks = call.keys.map { clipKeyClock(owner, atDocumentMS: $0.atMS) }
        if call.keyed == .color {
            modeled.settingPartColorKeys(node.id, zip(clocks, call.keys).map { ($0, $1.word ?? modeled.colorHex, $1.curve) },
                                         replace: call.replace)
        } else if call.keyed == .material {
            let keys = zip(clocks, call.keys).compactMap { clock, key in
                key.word.flatMap(NaturalMaterial.init(rawValue:)).map { (clock, $0, key.curve) }
            }
            modeled.settingPartMaterialKeys(node.id, keys, replace: call.replace)
            if let finish = call.finish { modeled.tuningPartMaterial(node.id, finish) }
        }
        for (i, property) in call.keyed.properties.enumerated() where !call.keyed.isLook {
            let values = call.keys.map { $0.values.indices.contains(i) ? $0.values[i] : property.rest }
            // An axis a move never leaves and nothing has keyed yet gets no row.
            if call.keyed == .move, modeled.partMotion(node.id, property) == nil,
               values.allSatisfy({ abs($0) < 1e-12 }), call.keyed.properties.count > 1 { continue }
            modeled.settingPartKeys(node.id, property, zip(zip(clocks, values), call.keys).map { ($0.0, $0.1, $1.curve) },
                                    replace: call.replace)
        }
        // A move that never leaves where it was built still holds its keys.
        if call.keyed == .move, !call.keyed.properties.contains(where: { modeled.partMotion(node.id, $0) != nil }) {
            modeled.settingPartKeys(node.id, .moveY, zip(clocks, call.keys).map { ($0, 0, $1.curve) }, replace: call.replace)
        }
        let finished = modeled
        updateLayer(id: id) { $0.model?.modeled = finished }
        let count = call.keyed.properties.compactMap { finished.partMotion(node.id, $0)?.keyframes.count }.max() ?? 0
        let keyedIDs = Set((finished.partKeys ?? []).map(\.part))
        return .success(AgentPartKeysSet(
            layer: call.layer, part: node.name, property: call.keyed.rawValue, keys: count,
            pivot: AgentPartPivotRead(kept ?? ModelerPartPivot(point: .zero)),
            keyedParts: finished.partTree.all.filter { keyedIDs.contains($0.id) }.map(\.name)))
    }
}
