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
    /// The set dressed with light, 0 to 1 each (`SceneLight.window`).
    public var window: Double?
    public var shimmer: Double?
    public var bounce: Double?
    public var haze: Double?
    /// Light shafts: how strong and how far, 0 to 1 each, and their colour
    /// (`SceneLight.shafts`).
    public var shafts: Double?
    public var shaftLength: Double?
    public var shaftColorHex: String?
    /// On the video's clock: key each number given at this moment. Left out,
    /// they are the light's own, unkeyed.
    public var atMS: Int?
    /// How the keys at `atMS` ease.
    public var ease: KeyEase?

    public init(on: Bool? = nil, atMS: Int? = nil, angle: Double? = nil, altitude: Double? = nil,
                softness: Double? = nil, strength: Double? = nil, shadowColorHex: String? = nil,
                window: Double? = nil, shimmer: Double? = nil, bounce: Double? = nil, haze: Double? = nil,
                shafts: Double? = nil, shaftLength: Double? = nil, shaftColorHex: String? = nil,
                ease: KeyEase? = nil) {
        self.shafts = shafts
        self.shaftLength = shaftLength
        self.shaftColorHex = shaftColorHex
        self.window = window
        self.shimmer = shimmer
        self.bounce = bounce
        self.haze = haze
        self.on = on
        self.atMS = atMS
        self.ease = ease
        self.angle = angle
        self.altitude = altitude
        self.softness = softness
        self.strength = strength
        self.shadowColorHex = shadowColorHex
    }

    var changesAValue: Bool {
        angle != nil || altitude != nil || softness != nil || strength != nil || shadowColorHex != nil
            || window != nil || shimmer != nil || bounce != nil || haze != nil
            || shafts != nil || shaftLength != nil || shaftColorHex != nil
    }

    /// set_light's words for the four numbers, in the panel's order.
    static let fields: [(field: String, property: MotionProperty)] = [
        ("angle", .lightAngle), ("altitude", .lightAltitude), ("softness", .lightSoftness), ("strength", .lightStrength),
        ("window", .lightWindow), ("shimmer", .lightShimmer), ("bounce", .lightBounce), ("haze", .lightHaze),
        ("shafts", .lightShafts), ("shaftLength", .lightShaftLength),
    ]

    static func field(of property: MotionProperty) -> String {
        fields.first { $0.property == property }?.field ?? property.rawValue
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
        if let at = call.atMS {
            guard doc.hasKeyClock else {
                return .failure(AgentToolError("set_light: this picture has no clock to key on; leave seconds out to set the light itself."))
            }
            guard at <= max(doc.documentDurationMS, doc.motionCycleLengthMS) else {
                return .failure(AgentToolError("set_light: \(AgentDocumentRead.seconds(at)) s is past the end."))
            }
        }
        let values: [(MotionProperty, Double?)] = [
            (.lightAngle, call.angle), (.lightAltitude, call.altitude), (.lightSoftness, call.softness),
            (.lightStrength, call.strength),
            (.lightWindow, call.window), (.lightShimmer, call.shimmer), (.lightBounce, call.bounce),
            (.lightHaze, call.haze),
            (.lightShafts, call.shafts), (.lightShaftLength, call.shaftLength),
        ]
        for case let (property, number?) in values {
            guard number.isFinite else { return .failure(AgentToolError("set_light: every value is a number.")) }
            if let at = call.atMS {
                doc.keyLightValue(property, number, atDocumentTimeMS: at, ease: call.ease)
            } else {
                guard doc.lightKeyCount(property) == 0 else {
                    return .failure(AgentToolError("set_light: the light's \(AgentLightCall.field(of: property)) is keyed; give seconds to set it at a moment."))
                }
                doc.setLightValue(property, number, atDocumentTimeMS: 0)
            }
        }
        if let at = call.atMS, let ease = call.ease, values.allSatisfy({ $0.1 == nil }) {
            guard doc.easeCameraKeys(atMS: at, ease) else {
                return .failure(AgentToolError("set_light: nothing is keyed at \(AgentDocumentRead.seconds(at)) s to ease."))
            }
        }
        if let hex = call.shadowColorHex { doc.setLightShadowColor(hex) }
        if let hex = call.shaftColorHex { doc.setLightShaftColor(hex) }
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
                "seconds": ["type": "number", "minimum": 0, "description": "Key each number given (angle, altitude, softness, strength) at this moment, on the video's clock, so the light travels: a light swinging round the set. Left out, they are the light's own, unkeyed. The keys sit on the timeline's Camera row."],
                "ease": ["type": "string", "enum": .array(KeyEase.allCases.filter { $0 != .bezier }.map { .string($0.rawValue) }),
                         "description": "How the keys at seconds ease, as a key's right-click menu offers."],
                "on": ["type": "boolean", "description": "true switches the standard light on (the top left, 60 degrees high); false takes the light away."],
                "angle": ["type": "number", "description": "Where the light comes from around the picture, in degrees: 0 right, 90 top, 120 top left (standard), 180 left."],
                "altitude": ["type": "number", "minimum": 10, "maximum": 90, "description": "How high the light stands, in degrees: 90 is overhead (shadows straight under), lower throws longer shadows. 60 as standard."],
                "softness": ["type": "number", "minimum": 0, "maximum": 1, "description": "How big the light is: 0 crisp shadows, 1 very soft. 0.5 as standard."],
                "strength": ["type": "number", "minimum": 0, "maximum": 1, "description": "How dark its shadows are. 0.5 as standard."],
                "shadowColor": ["type": "string", "description": "The colour shadows are tinted, #RRGGBB: a deep tone of the set's colour reads as lit, black as flat."],
                "window": ["type": "number", "minimum": 0, "maximum": 1, "description": "Sun through a window, 0 to 1: a soft pattern of panes falling across the set and the pieces from the light's angle, bending over pieces that stand forward, drifting slowly. 0.6 reads on a light set. Dress a set with light like this, never with sphere, ring or pill props."],
                "shimmer": ["type": "number", "minimum": 0, "maximum": 1, "description": "Light bounced off glass or water, 0 to 1: a soft caustic shimmer drifting slowly over the surfaces."],
                "bounce": ["type": "number", "minimum": 0, "maximum": 1, "description": "Bounced light, 0 to 1: each surface picks up a soft glow of the colours near it."],
                "haze": ["type": "number", "minimum": 0, "maximum": 1, "description": "The air lit, 0 to 1: a soft haze from the light's side and a few out of focus motes drifting through it, kept off the middle of the frame."],
                "shafts": ["type": "number", "minimum": 0, "maximum": 1, "description": "Light shafts (god rays), 0 to 1: rays streaming from where the light stands (its angle; further off the lower its altitude) across the frame, cut by every piece in front of it, so each piece leaves a darker gap in the rays behind it. Layers that fill the whole frame are the set and do not block. 0.6 reads; key angle to sweep the rays across the pieces."],
                "shaftLength": ["type": "number", "minimum": 0, "maximum": 1, "description": "How far the shafts reach from the light, 0 to 1. 0.7 as standard."],
                "shaftColor": ["type": "string", "description": "The colour of the light in the shafts, #RRGGBB. A warm white (#FFF1D6) as standard; a pale blue reads as cold morning light."],
            ])),
    ]

    static let lightToolNames: Set<String> = Set(lightTools.map(\.name))

    static func lightRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        var call = AgentLightCall(on: args["on"]?.boolValue,
                                  atMS: args["seconds"]?.doubleValue.map { Int(($0 * 1000).rounded()) },
                                  angle: args["angle"]?.doubleValue,
                                  altitude: args["altitude"]?.doubleValue, softness: args["softness"]?.doubleValue,
                                  strength: args["strength"]?.doubleValue,
                                  window: args["window"]?.doubleValue, shimmer: args["shimmer"]?.doubleValue,
                                  bounce: args["bounce"]?.doubleValue, haze: args["haze"]?.doubleValue,
                                  shafts: args["shafts"]?.doubleValue, shaftLength: args["shaftLength"]?.doubleValue)
        if let word = args["ease"]?.stringValue {
            guard let ease = KeyEase(rawValue: word), ease != .bezier else {
                return fail("ease is linear, easeIn, easeOut, easeInAndOut or hold.")
            }
            guard call.atMS != nil else { return fail("say seconds: ease shapes the keys at that moment.") }
            call.ease = ease
        }
        if let said = args["shadowColor"]?.stringValue {
            guard case .hex(let hex)? = AgentInk(said) else { return fail("shadowColor is \(said); give a colour as #RRGGBB.") }
            call.shadowColorHex = hex.uppercased()
        }
        if let said = args["shaftColor"]?.stringValue {
            guard case .hex(let hex)? = AgentInk(said) else { return fail("shaftColor is \(said); give a colour as #RRGGBB.") }
            call.shaftColorHex = hex.uppercased()
        }
        guard call.on != nil || call.changesAValue || call.ease != nil else {
            return fail("say on, angle, altitude, softness, strength, shadowColor, window, shimmer, bounce, haze, shafts, shaftLength or shaftColor.")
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
        /// The set dressed with light, at the playhead; nil where off.
        public var window: Double?
        public var shimmer: Double?
        public var bounce: Double?
        public var haze: Double?
        /// The light's shafts at the playhead, their length and colour; nil
        /// where it throws none.
        public var shafts: Double?
        public var shaftLength: Double?
        public var shaftColor: String?
        /// Each keyed number, in set_light's words, its keys on the video's
        /// clock. The four numbers above are the light at the playhead.
        public var keyed: [CameraKeyed]?
    }

    public static func light(of document: PhotonzDocument, atMS ms: Int = 0) -> LightRead? {
        guard let light = document.light?.bounded else { return nil }
        func value(_ property: MotionProperty) -> Double {
            tidy(document.lightValue(property, atDocumentTimeMS: ms) ?? 0)
        }
        func ambient(_ property: MotionProperty) -> Double? {
            let amount = value(property)
            return amount > 0 || document.lightKeyCount(property) > 0 ? amount : nil
        }
        let keyed = (light.motions ?? []).filter(\.property.isLight).map { motion in
            CameraKeyed(value: AgentLightCall.field(of: motion.property), keys: motion.keyframes.indices.map { index in
                let frame = motion.keyframes[index]
                var number: Double = 0
                if case .number(let n) = frame.value { number = tidy(n) }
                return CameraKey(seconds: seconds(frame.atMS), value: number, ease: frame.ease?.rawValue,
                                 curve: motion.stretchCurve(index).map(AgentKeyCurve.word))
            })
        }
        let shafts = ambient(.lightShafts)
        let throwsShafts = shafts != nil || light.hasShafts
        return LightRead(angle: value(.lightAngle), altitude: value(.lightAltitude), softness: value(.lightSoftness),
                         strength: value(.lightStrength), shadowColor: light.shadowColorHex.uppercased(),
                         window: ambient(.lightWindow), shimmer: ambient(.lightShimmer),
                         bounce: ambient(.lightBounce), haze: ambient(.lightHaze),
                         shafts: throwsShafts ? shafts ?? 0 : nil,
                         shaftLength: throwsShafts ? value(.lightShaftLength) : nil,
                         shaftColor: throwsShafts ? light.shaftColorHex.uppercased() : nil,
                         keyed: keyed.isEmpty ? nil : keyed)
    }
}
