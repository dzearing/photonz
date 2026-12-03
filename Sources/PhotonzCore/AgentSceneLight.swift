import CoreGraphics
import Foundation

// MARK: - The scene light, for an agent

/// A set_light call: the Light section's values. Every value left out stays;
/// `on` false takes the light away, true alone switches the standard one on.
public struct AgentLightCall: Hashable, Sendable {
    public var on: Bool?
    public var angle: Double?
    public var altitude: Double?
    public var softness: Double?
    public var strength: Double?
    public var shadowColorHex: String?

    public init(on: Bool? = nil, angle: Double? = nil, altitude: Double? = nil, softness: Double? = nil,
                strength: Double? = nil, shadowColorHex: String? = nil) {
        self.on = on
        self.angle = angle
        self.altitude = altitude
        self.softness = softness
        self.strength = strength
        self.shadowColorHex = shadowColorHex
    }

    var changesAValue: Bool {
        angle != nil || altitude != nil || softness != nil || strength != nil || shadowColorHex != nil
    }
}

extension PhotonzDocument {
    /// A set_light call made on this document, or why not in words.
    public mutating func agentSetLight(_ call: AgentLightCall) -> Result<Void, AgentToolError> {
        var doc = self
        if call.on == false {
            guard !call.changesAValue else {
                return .failure(AgentToolError("set_light: on false takes the light away; leave the other values out."))
            }
            doc.turnLight(on: false)
            self = doc
            return .success(())
        }
        if call.on == true { doc.turnLight(on: true) }
        let values: [(WritableKeyPath<SceneLight, Double>, Double?)] = [
            (\.angle, call.angle), (\.altitude, call.altitude), (\.softness, call.softness), (\.strength, call.strength),
        ]
        for case let (path, number?) in values {
            guard number.isFinite else { return .failure(AgentToolError("set_light: every value is a number.")) }
            doc.setLightValue(path, number)
        }
        if let hex = call.shadowColorHex { doc.setLightShadowColor(hex) }
        self = doc
        return .success(())
    }
}

extension AgentTools {

    static let lightTools: [AgentTool] = [
        AgentTool(
            name: "set_light",
            description: "Light the scene with one light, as the Light section does: a layer moved forward (set_layer depth) casts a soft shadow onto the layers behind it, shaped by them, larger, softer and lighter the further in front it is. Layers at the same depth cast nothing on each other. Angle and altitude are Photoshop's Global Light. read_document gives it back under light. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
                "on": ["type": "boolean", "description": "true switches the standard light on (the top left, 60 degrees high); false takes the light away."],
                "angle": ["type": "number", "description": "Where the light comes from around the picture, in degrees: 0 right, 90 top, 120 top left (standard), 180 left."],
                "altitude": ["type": "number", "minimum": 10, "maximum": 90, "description": "How high the light stands, in degrees: 90 is overhead (shadows straight under), lower throws longer shadows. 60 as standard."],
                "softness": ["type": "number", "minimum": 0, "maximum": 1, "description": "How big the light is: 0 crisp shadows, 1 very soft. 0.5 as standard."],
                "strength": ["type": "number", "minimum": 0, "maximum": 1, "description": "How dark its shadows are. 0.5 as standard."],
                "shadowColor": ["type": "string", "description": "The colour shadows are tinted, #RRGGBB: a deep tone of the set's colour reads as lit, black as flat."],
            ])),
    ]

    static let lightToolNames: Set<String> = Set(lightTools.map(\.name))

    static func lightRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        var call = AgentLightCall(on: args["on"]?.boolValue, angle: args["angle"]?.doubleValue,
                                  altitude: args["altitude"]?.doubleValue, softness: args["softness"]?.doubleValue,
                                  strength: args["strength"]?.doubleValue)
        if let said = args["shadowColor"]?.stringValue {
            guard case .hex(let hex)? = AgentInk(said) else { return fail("shadowColor is \(said); give a colour as #RRGGBB.") }
            call.shadowColorHex = hex.uppercased()
        }
        guard call.on != nil || call.changesAValue else {
            return fail("say on, angle, altitude, softness, strength or shadowColor.")
        }
        return .success(.setLight(document: document, call: call))
    }
}

// MARK: - Read back

extension AgentDocumentRead {
    /// The scene light, in set_light's words.
    public struct LightRead: Codable, Hashable, Sendable {
        public var angle: Double
        public var altitude: Double
        public var softness: Double
        public var strength: Double
        public var shadowColor: String
    }

    public static func light(of document: PhotonzDocument) -> LightRead? {
        guard let light = document.light?.bounded else { return nil }
        return LightRead(angle: tidy(light.angle), altitude: tidy(light.altitude), softness: tidy(light.softness),
                         strength: tidy(light.strength), shadowColor: light.shadowColorHex.uppercased())
    }
}
