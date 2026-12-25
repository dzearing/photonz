import Foundation

// key_shape: an agent keys a number that made a modelled solid's shape on
// the timeline (`ModelerShapeKeys.swift`): how far a face was push-pulled, so
// a wall rises out of its footprint or a box grows to its height. Keys are
// the timeline's own (`LayerMotion`), at the document's moments, read on the
// layer's own clock as every key is.

/// One key as an agent states it.
public struct AgentShapeKey: Hashable, Sendable {
    public var atMS: Int
    public var value: Double
    public var curve: EasingCurve?

    public init(atMS: Int, value: Double, curve: EasingCurve? = nil) {
        self.atMS = atMS
        self.value = value
        self.curve = curve
    }
}

/// A key_shape call.
public struct AgentKeyShape: Hashable, Sendable {
    public var layer: String
    /// The part the face is on, by name or id; nil is the model's loose body.
    public var part: String?
    /// The face, by its id in model_solid's answer for that part.
    public var face: Int
    public var property: ModelerShapeProperty
    public var keys: [AgentShapeKey]
    public var replace: Bool

    public init(layer: String, part: String? = nil, face: Int, property: ModelerShapeProperty, keys: [AgentShapeKey],
                replace: Bool = false) {
        self.layer = layer
        self.part = part
        self.face = face
        self.property = property
        self.keys = keys
        self.replace = replace
    }
}

/// What key_shape did.
public struct AgentShapeKeysSet: Encodable, Hashable, Sendable {
    public let layer: String
    public let face: Int
    public let property: String
    /// What it was when built, in metres: where the face stands with no keys.
    public let built: Double
    /// How many keys it has now.
    public let keys: Int
    /// The part the face belongs to, by name; nil for the loose body.
    public let part: String?
}

extension AgentTools {

    static let shapeKeyTool = AgentTool(
        name: "key_shape",
        description: "Key a number that made a modelled solid's shape on a video's timeline: pushPull is how far a flat face stands from the face behind it, in metres, so a wall rises out of its footprint over time. The answer's built is what it was made at. Keys already there stay unless replace is true. One undo step. How: recipes/modeling.md in the Photonz skill.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents. Left out: the one you last made or opened, else the one in front."],
            "layer": ["type": "string", "description": "The model layer's id from read_document or model_solid's answer."],
            "part": ["type": "string", "description": "The part the face is on, by name or id, when the model has parts and the face is in one."],
            "face": ["type": "integer", "description": "The face's id, as model_solid's answer lists faces (for a part, its answer with that part)."],
            "property": ["type": "string", "enum": .array(ModelerShapeProperty.allCases.map { .string($0.rawValue) }),
                         "description": "pushPull: metres the face stands out from the face behind it."],
            "keys": ["type": "array", "description": "The keys, in any order.", "items": [
                "type": "object",
                "properties": [
                    "seconds": ["type": "number", "minimum": 0, "description": "The moment, from the start of the video."],
                    "value": ["type": "number", "description": "Metres out from the face behind it; 0 is flat on it, the footprint."],
                    "curve": ["type": "string", "description": .string("The run from this key to the next: \(AgentKeyCurve.keyWords). \(AgentKeyCurve.keyAdvice). Ease in out when left out.")],
                ],
                "required": ["seconds", "value"], "additionalProperties": false,
            ]],
            "replace": ["type": "boolean", "description": "Make these the only keys this face's value has."],
        ], required: ["layer", "face", "property", "keys"]))

    static func shapeKeyRequest(_ name: String, _ args: [String: AgentJSON],
                                document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let word = args["property"]?.stringValue, let property = ModelerShapeProperty(rawValue: word) else {
            return fail("say property: \(ModelerShapeProperty.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard let number = args["face"]?.doubleValue, number == number.rounded(), number > 0 else {
            return fail("say face, by its id in model_solid's answer.")
        }
        let list = args["keys"]?.arrayValue ?? []
        guard !list.isEmpty else { return fail("give at least one key.") }
        var keys: [AgentShapeKey] = []
        for key in list {
            guard let seconds = key["seconds"]?.doubleValue, seconds >= 0, let value = key["value"]?.doubleValue else {
                return fail("each key has seconds and a value in metres.")
            }
            if let problem = property.problem(with: value) { return fail(problem) }
            var curve: EasingCurve?
            if let said = key["curve"]?.stringValue {
                guard let named = AgentKeyCurve.keyCurve(named: said) else {
                    return fail("there is no curve called \(said). The curves are \(AgentKeyCurve.keyWords).")
                }
                curve = named
            }
            keys.append(AgentShapeKey(atMS: Int((seconds * 1000).rounded()), value: value, curve: curve))
        }
        keys.sort { $0.atMS < $1.atMS }
        for (one, next) in zip(keys, keys.dropFirst()) where next.atMS - one.atMS <= PropertyKeys.nearMS {
            return fail("two keys at \(Double(one.atMS) / 1000) s are one key on the timeline; put them further apart.")
        }
        return .success(.keyShape(document: document, call: AgentKeyShape(
            layer: args["layer"]?.stringValue ?? "", part: args["part"]?.stringValue, face: Int(number), property: property, keys: keys,
            replace: args["replace"]?.boolValue ?? false)))
    }
}

extension PhotonzDocument {

    /// Lands a key_shape call. `body` reads a part's own body where it
    /// stands, or (nil) the loose body, where the face is found by the id
    /// model_solid's answer gave. Nothing changes where it is refused.
    public mutating func agentKeyShape(_ call: AgentKeyShape,
                                       body: (ModeledSolid, ModelerPart?) -> ModelerBody?) -> Result<AgentShapeKeysSet, AgentToolError> {
        func fail(_ words: String) -> Result<AgentShapeKeysSet, AgentToolError> { .failure(AgentToolError("key_shape: \(words)")) }
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(call.layer) in this document. read_document lists the layer ids.")
        }
        guard var modeled = layer.model?.modeled else {
            return fail("\(layer.name) is not a modelled solid; key_shape keys the shape of one made with model_solid.")
        }
        let tree = modeled.partTree
        var part: ModelerPart?
        var shift = 0
        if let said = call.part?.trimmingCharacters(in: .whitespaces), !said.isEmpty {
            guard let node = UUID(uuidString: said).flatMap(tree.node) ?? tree.node(named: said), !node.isGroup,
                  let index = tree.parts.firstIndex(where: { $0.id == node.id }) else {
                return fail("\(layer.name) has no part called \(said). Its parts are \(tree.parts.map(\.name).joined(separator: ", ")).")
            }
            part = node
            shift = ModelerAssembly.block * (index + 1)
        }
        guard let own = body(modeled, part), let face = own.faces[call.face] else {
            return fail("\(part?.name ?? layer.name) has no face \(call.face). model_solid's answer lists its faces.")
        }
        guard case .plane = face.surface else {
            return fail("face \(call.face) is round; a push-pull moves a flat face.")
        }
        let owner = clockOwner(of: layer)
        if hasTime, let time = owner.time,
           let outside = call.keys.first(where: { $0.atMS < time.inMS || $0.atMS > time.outMS }) {
            return fail("\(layer.name) plays from \(Double(time.inMS) / 1000) to \(Double(time.outMS) / 1000) s, "
                        + "so there is no key at \(Double(outside.atMS) / 1000) s.")
        }
        let keyed = call.face + shift
        let built = (modeled.shapeKeys ?? []).first { $0.face == keyed && $0.property == call.property }?.built
            ?? own.pulledDepth(of: call.face) ?? 0

        startKeyLap()
        let clocks = call.keys.map { clipKeyClock(owner, atDocumentMS: $0.atMS) }
        modeled.settingShapeKeys(keyed, call.property, built: built,
                                 zip(clocks, call.keys).map { ($0, $1.value, $1.curve) }, replace: call.replace)
        let finished = modeled
        updateLayer(id: id) { $0.model?.modeled = finished }
        return .success(AgentShapeKeysSet(
            layer: call.layer, face: call.face, property: call.property.rawValue, built: (built * 10000).rounded() / 10000,
            keys: finished.shapeMotion(keyed, call.property)?.keyframes.count ?? 0, part: part?.name))
    }
}
