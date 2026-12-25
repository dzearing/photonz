import CoreGraphics
import Foundation

// MARK: - The scene light, for an agent

/// set_light's words for the Light section's Kind: the painted Global Light,
/// or a real light the scene is rendered by (`SceneLight.real`).
public enum AgentLightKind: String, CaseIterable, Hashable, Sendable {
    case global, spot, bulb, sun, window

    public var real: LitLight.Kind? {
        switch self {
        case .global: nil
        case .spot: .spot
        case .bulb: .omni
        case .sun: .sun
        case .window: .area
        }
    }

    public init(_ real: LitLight.Kind?) {
        switch real {
        case nil: self = .global
        case .spot?: self = .spot
        case .omni?: self = .bulb
        case .sun?: self = .sun
        case .area?: self = .window
        }
    }
}

/// set_light's environment: taken away, one of the built-in kinds, or the
/// person's own HDR or EXR file by its path.
public enum AgentEnvironmentChoice: Hashable, Sendable {
    case off
    case kind(LitEnvironment.Kind)
    case picture(String)
}

/// A set_light call: the Light section's values. Every value left out stays;
/// `on` false takes the light away, true alone switches the standard one on.
public struct AgentLightCall: Hashable, Sendable {
    public var on: Bool?
    /// The light's Kind: global (painted) or a real light.
    public var kind: AgentLightKind?
    /// A real light's dust, 0 to 1 (`SceneLight.dust`).
    public var dust: Double?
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
    /// A real spot's cone, degrees (`SceneLight.cone`).
    public var cone: Double?
    /// The rim light: true puts the standard one on, false takes it away;
    /// any of its values given puts it on too (`SceneLight.rim`).
    public var rim: Bool?
    public var rimAngle: Double?
    public var rimAltitude: Double?
    public var rimStrength: Double?
    /// The rim's own Softness, 0 (a bare spot) to 1 (a studio soft box).
    public var rimSoftness: Double?
    public var rimColorHex: String?
    /// The floor: true puts it down, false takes it up; a gloss or colour
    /// given puts it down too (`SceneLight.floor`).
    public var floor: Bool?
    public var floorGloss: Double?
    public var floorColorHex: String?
    /// How far the floor curves up into the wall, a share of its height
    /// (0 a corner); puts a floor down.
    public var floorSweep: Double?
    /// A real material for the floor: nil leaves it, `.some(nil)` takes it off.
    public var floorMaterial: NaturalMaterial??
    /// The light all round the set (`SceneLight.environment`); its strength
    /// (1 as made) and turn round the vertical, degrees. Either number given
    /// puts a studio round the set where there is none.
    public var environment: AgentEnvironmentChoice?
    public var environmentStrength: Double?
    public var environmentTurn: Double?
    /// The whole photographer's studio in one go (`SceneLight.studio`), in
    /// place of the light there was; what else is said then changes it.
    public var studio = false

    public init(on: Bool? = nil, atMS: Int? = nil, angle: Double? = nil, altitude: Double? = nil,
                softness: Double? = nil, strength: Double? = nil, shadowColorHex: String? = nil,
                window: Double? = nil, shimmer: Double? = nil, bounce: Double? = nil, haze: Double? = nil,
                shafts: Double? = nil, shaftLength: Double? = nil, shaftColorHex: String? = nil,
                ease: KeyEase? = nil, kind: AgentLightKind? = nil, dust: Double? = nil) {
        self.kind = kind
        self.dust = dust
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
        studio || angle != nil || altitude != nil || softness != nil || strength != nil || shadowColorHex != nil
            || window != nil || shimmer != nil || bounce != nil || haze != nil
            || shafts != nil || shaftLength != nil || shaftColorHex != nil || kind != nil || dust != nil
            || dressesTheSet || rim == false || floor == false || environment == .off
    }

    /// Whether the call lights the set beyond the key: a cone, a rim, a
    /// floor or an environment put on or changed. Each needs a real light.
    var dressesTheSet: Bool {
        cone != nil || rim == true || rimAngle != nil || rimAltitude != nil || rimStrength != nil
            || rimSoftness != nil || rimColorHex != nil || floor == true || floorGloss != nil || floorColorHex != nil
            || floorSweep != nil || floorMaterial != nil
            || (environment != nil && environment != .off) || environmentStrength != nil || environmentTurn != nil
    }

    /// set_light's words for the four numbers, in the panel's order.
    static let fields: [(field: String, property: MotionProperty)] = [
        ("angle", .lightAngle), ("altitude", .lightAltitude), ("softness", .lightSoftness), ("strength", .lightStrength),
        ("window", .lightWindow), ("shimmer", .lightShimmer), ("bounce", .lightBounce), ("haze", .lightHaze),
        ("shafts", .lightShafts), ("shaftLength", .lightShaftLength),
        // set_daylight's own, and the environment's.
        ("time", .lightHour), ("stops", .lightExposure), ("environmentStrength", .lightSurround),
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
        if call.studio { doc.setStudioLight() }
        if call.on == true { doc.turnLight(on: true) }
        // The kind first, so a haze given in the same call is the one kept.
        if let kind = call.kind { doc.setLightKind(kind.real) }
        if let dust = call.dust {
            guard dust.isFinite else { return .failure(AgentToolError("set_light: every value is a number.")) }
            doc.setLightValue(\.dust, dust)
        }
        if call.rim == false { doc.setRimLight(on: false) }
        if call.floor == false { doc.setFloor(on: false) }
        if call.environment == .off { doc.setEnvironment(nil as LitEnvironment.Kind?) }
        if call.dressesTheSet {
            guard doc.light?.real != nil else {
                return .failure(AgentToolError("set_light: cone, rim, floor and environment light a real light's set; give kind spot, bulb, sun or window as well."))
            }
            let numbers = [call.cone, call.rimAngle, call.rimAltitude, call.rimStrength, call.rimSoftness, call.floorGloss,
                           call.floorSweep, call.environmentStrength, call.environmentTurn]
            guard numbers.allSatisfy({ $0?.isFinite ?? true }) else {
                return .failure(AgentToolError("set_light: every value is a number."))
            }
            if let cone = call.cone { doc.setLightCone(cone) }
            if call.rim == true { doc.setRimLight(on: true) }
            if call.rimAngle != nil || call.rimAltitude != nil || call.rimStrength != nil || call.rimSoftness != nil
                || call.rimColorHex != nil {
                doc.setRimLight { rim in
                    if let v = call.rimAngle { rim.angle = v }
                    if let v = call.rimAltitude { rim.altitude = v }
                    if let v = call.rimStrength { rim.strength = v }
                    if let v = call.rimSoftness { rim.softness = v }
                    if let v = call.rimColorHex { rim.colorHex = v.uppercased() }
                }
            }
            switch call.environment {
            case .kind(let kind)?: doc.setEnvironment(kind)
            case .picture(let path)?: doc.setEnvironment(picture: path)
            case .off?, nil: break
            }
            // Later in the video only what is keyed changes: the rest is the
            // set's own from start to end, and saying otherwise is refused
            // rather than quietly changing the whole film.
            if let at = call.atMS, at > 0 {
                let floor = doc.light?.floor
                if (call.floorColorHex.map { $0.uppercased() != floor?.colorHex.uppercased() } ?? false)
                    || (call.floorGloss.map { $0 != floor?.gloss } ?? false) || (call.floorSweep.map { $0 != floor?.sweep } ?? false)
                    || (call.environmentTurn.map { $0 != doc.light?.environment?.turn } ?? false) {
                    return .failure(AgentToolError("set_light: the floor and the environment's turn hold for the whole video; set them without seconds. environmentStrength can be keyed."))
                }
            }
            // With seconds its strength is keyed below, over what it was.
            let keysSurround = call.atMS != nil && call.environmentStrength != nil
            if keysSurround, doc.light?.environment == nil { doc.setEnvironment { _ in } }
            if (call.environmentStrength != nil && !keysSurround) || call.environmentTurn != nil {
                doc.setEnvironment { env in
                    if let v = call.environmentStrength, !keysSurround { env.intensity = v }
                    if let v = call.environmentTurn { env.turn = v }
                }
            }
            if call.floor == true { doc.setFloor(on: true) }
            if call.floorGloss != nil || call.floorColorHex != nil || call.floorSweep != nil || call.floorMaterial != nil {
                doc.setFloor { floor in
                    if let v = call.floorGloss { floor.gloss = v }
                    if let v = call.floorColorHex { floor.colorHex = v.uppercased() }
                    if let v = call.floorSweep { floor.sweep = v }
                    if let v = call.floorMaterial { floor.material = v }
                }
            }
        }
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
            (.lightSurround, call.atMS == nil ? nil : call.environmentStrength),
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
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "seconds": ["type": "number", "minimum": 0, "description": "Key each number given (angle, altitude, softness, strength, environmentStrength) at this moment, on the video's clock, so the light travels: a light swinging round the set. Left out, they are the light's own, unkeyed. The keys sit on the timeline's Camera row."],
                "ease": ["type": "string", "enum": .array(KeyEase.allCases.filter { $0 != .bezier }.map { .string($0.rawValue) }),
                         "description": "How the keys at seconds ease, as a key's right-click menu offers."],
                "on": ["type": "boolean", "description": "true switches the standard light on (the top left, 60 degrees high); false takes the light away."],
                "setup": ["type": "string", "enum": ["studio"], "description": "A whole light in one step, in place of the one there: studio is a photographer's, one big soft box high on the left, soft boxes all round and a dark glossy floor sweeping up behind that catches reflections and a soft shadow. The setting for paint, chrome and glass. Anything said beside it changes it."],
                "kind": ["type": "string", "enum": .array(AgentLightKind.allCases.map { .string($0.rawValue) }),
                         "description": "global (standard) is the painted Global Light. spot, bulb, sun and window render the scene by a real light instead: the set (layers filling the frame) becomes a wall, every other layer stands in front of it by its depth, and the light, placed by angle and altitude, shines through dusty air, so a beam shows in the haze, each layer casts a real shadow shaped like it, and a layer leaves a gap in the beam behind it. softness is the light's size, strength its brightness, haze how thick the air is, shaftColor its colour. Turning one on in clear air gives it some haze."],
                "dust": ["type": "number", "minimum": 0, "maximum": 1, "description": "A real light's dust, 0 to 1: motes drifting in the air, lit only where the light reaches them. 0.25 as standard."],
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
                "cone": ["type": "number", "minimum": 3, "maximum": 120, "description": "A real spot's cone, in degrees edge to edge: 5 to 10 is a blade of light, 34 as standard, 60 and up washes the set. Needs kind spot."],
                "rim": ["type": "boolean", "description": "A second light (a rim light) for a real light's set: true puts one on, raking in from the side opposite the key so every layer throws a second shadow and catches a second edge of light; false takes it away. Any rim value given puts it on too."],
                "rimAngle": ["type": "number", "description": "Where the rim light comes from around the picture, in degrees, as angle: mirrored from the key as standard."],
                "rimAltitude": ["type": "number", "minimum": 10, "maximum": 90, "description": "How high the rim light stands, in degrees: low rakes across the layers' edges (25 as standard), 90 is a top light."],
                "rimStrength": ["type": "number", "minimum": 0, "maximum": 1, "description": "How bright the rim light is, 0 to 1. 0.6 as standard."],
                "rimSoftness": ["type": "number", "minimum": 0, "maximum": 1, "description": "How big and soft the rim light is, 0 to 1: low is a bare spot (a hot dot on a screen's glass, crisp shadows), 1 a studio soft box (a broad dim streak on glass, shadows that fade at their edges). Follows the key's softness until given."],
                "rimColor": ["type": "string", "description": "The rim light's colour, #RRGGBB: a cool blue (#D6E4FF, standard) against a warm key reads as two real lights."],
                "floor": ["type": "string", "enum": .array((["off"] + SceneFloor.finishes.map { $0.title.lowercased() }).map { .string($0) }), "description": "A floor for a real light's set, at the foot of the lowest layer so the layers stand on it: matte, satin, glossy or mirror; off takes it away. Glossy and mirror reflect every layer standing on it, like black glass under a product shot."],
                "floorGloss": ["type": "number", "minimum": 0, "maximum": 1, "description": "How glossy the floor is, 0 matte to 1 a mirror. Puts a floor down."],
                "floorColor": ["type": "string", "description": "The floor's colour, #RRGGBB. Near black (#121214) as standard: the darker it is, the more its reflections read."],
                "floorSweep": ["type": "number", "description": "How far the floor curves up into the wall behind, a share of the wall's height: a photographer's seamless sweep (a cyc), so no corner shows; give the set layer the floor's colour for one seamless backdrop. 0 is a corner; 0.2 to 0.35 reads as a studio cyc. The layers stand out on its flat."],
                "floorMaterial": ["type": "string", "enum": materialWords, "description": "A real material for the floor, in its colour where the material takes one: varnished-wood or raw-wood boards, ceramic, velvet, polished-steel. none goes back to the plain finish floorGloss says."],
                "environment": ["type": "string", "description": "The light all round a real light's set, traced like any light: it lights every layer from every way, leaves soft dark shadows wherever two things meet, carries colour from one surface onto the next, and shows in every reflection, which is what makes metal, glass and gloss read as photographed. studio (soft boxes over a dim cyc: product shots, metal), overcast (an even sky: soft and natural), sunset (a low warm sun behind on the left: golden rim light), window room (a dark room lit through one window: moody), the full path to the person's own .hdr or .exr picture of a place, or off. Off as standard: the room's plain even light."],
                "environmentStrength": ["type": "number", "minimum": 0, "maximum": 8, "description": "How bright the environment is, 1 as made. Lower the key's strength to let it lead. Puts a studio round the set if none is there."],
                "environmentTurn": ["type": "number", "description": "How far the environment is turned round the set, in degrees: turns which way its soft boxes, sun or window light from and what metal mirrors. Puts a studio round the set if none is there."],
            ])),
    ]

    static let lightToolNames: Set<String> = Set(lightTools.map(\.name))

    static func lightRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        var kind: AgentLightKind?
        if let word = args["kind"]?.stringValue {
            guard let said = AgentLightKind(rawValue: word.lowercased()) else {
                return fail("kind is global, spot, bulb, sun or window.")
            }
            kind = said
        }
        var call = AgentLightCall(on: args["on"]?.boolValue,
                                  atMS: args["seconds"]?.doubleValue.map { Int(($0 * 1000).rounded()) },
                                  angle: args["angle"]?.doubleValue,
                                  altitude: args["altitude"]?.doubleValue, softness: args["softness"]?.doubleValue,
                                  strength: args["strength"]?.doubleValue,
                                  window: args["window"]?.doubleValue, shimmer: args["shimmer"]?.doubleValue,
                                  bounce: args["bounce"]?.doubleValue, haze: args["haze"]?.doubleValue,
                                  shafts: args["shafts"]?.doubleValue, shaftLength: args["shaftLength"]?.doubleValue,
                                  kind: kind, dust: args["dust"]?.doubleValue)
        if let word = args["setup"]?.stringValue {
            guard word.lowercased() == "studio" else { return fail("setup is studio.") }
            call.studio = true
        }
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
        call.cone = args["cone"]?.doubleValue
        call.rim = args["rim"]?.boolValue
        call.rimAngle = args["rimAngle"]?.doubleValue
        call.rimAltitude = args["rimAltitude"]?.doubleValue
        call.rimStrength = args["rimStrength"]?.doubleValue
        call.rimSoftness = args["rimSoftness"]?.doubleValue
        call.floorGloss = args["floorGloss"]?.doubleValue
        call.floorSweep = args["floorSweep"]?.doubleValue
        if let said = args["floorMaterial"]?.stringValue {
            if said.lowercased() == "none" {
                call.floorMaterial = .some(nil)
            } else if let known = NaturalMaterial(named: said) {
                call.floorMaterial = .some(known)
            } else {
                let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                return fail("floorMaterial is one of \(names) or none, not \(said).")
            }
        }
        if let said = args["floor"] {
            if let on = said.boolValue {
                call.floor = on
            } else if said.stringValue?.lowercased() == "off" {
                call.floor = false
            } else if let word = said.stringValue,
                      let finish = SceneFloor.finishes.first(where: { $0.title.lowercased() == word.lowercased() }) {
                call.floor = true
                call.floorGloss = call.floorGloss ?? finish.gloss
            } else {
                return fail("floor is matte, satin, glossy or mirror, or off.")
            }
        }
        call.environmentStrength = args["environmentStrength"]?.doubleValue
        call.environmentTurn = args["environmentTurn"]?.doubleValue
        if let word = args["environment"]?.stringValue {
            let said = word.trimmingCharacters(in: .whitespaces)
            let ext = (said as NSString).pathExtension.lowercased()
            if said.lowercased() == "off" || said.lowercased() == "none" {
                call.environment = .off
            } else if ext == "hdr" || ext == "exr" {
                call.environment = .picture((said as NSString).expandingTildeInPath)
            } else if !ext.isEmpty || said.contains("/") {
                return fail("environment \(said) is not a picture of a place; give an HDR or EXR file.")
            } else if let kind = LitEnvironment.Kind(named: said), kind != .picture {
                call.environment = .kind(kind)
            } else {
                return fail("environment is studio, overcast, sunset, window room, off, or the path to an HDR or EXR file.")
            }
        }
        for (name, key) in [("rimColor", \AgentLightCall.rimColorHex), ("floorColor", \AgentLightCall.floorColorHex)] {
            guard let said = args[name]?.stringValue else { continue }
            guard case .hex(let hex)? = AgentInk(said) else { return fail("\(name) is \(said); give a colour as #RRGGBB.") }
            call[keyPath: key] = hex.uppercased()
        }
        if let said = args["shaftColor"]?.stringValue {
            guard case .hex(let hex)? = AgentInk(said) else { return fail("shaftColor is \(said); give a colour as #RRGGBB.") }
            call.shaftColorHex = hex.uppercased()
        }
        guard call.on != nil || call.changesAValue || call.ease != nil else {
            return fail("say setup, on, kind, angle, altitude, softness, strength, shadowColor, window, shimmer, bounce, haze, dust, shafts, shaftLength, shaftColor, cone, rim, floor or environment.")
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
        /// A real light's kind (spot, bulb, sun, window) and dust; nil for the
        /// painted Global Light.
        public var kind: String?
        public var dust: Double?
        /// A real spot's cone, degrees; nil for any other light.
        public var cone: Double?
        /// The rim light, in set_light's words; nil where there is none.
        public var rim: RimRead?
        /// The floor, its finish by name and its gloss; nil where there is none.
        public var floor: FloorRead?
        /// The light all round the set, in set_light's words; nil where off.
        public var environment: EnvironmentRead?
    }

    public struct EnvironmentRead: Codable, Hashable, Sendable {
        /// studio, overcast, sunset, window room or picture.
        public var kind: String
        public var strength: Double
        public var turn: Double
        /// A picture's file.
        public var file: String?
    }

    public struct RimRead: Codable, Hashable, Sendable {
        public var angle: Double
        public var altitude: Double
        public var strength: Double
        public var color: String
        /// Its Softness: its own, or what following the key makes it.
        public var softness: Double
    }

    public struct FloorRead: Codable, Hashable, Sendable {
        public var finish: String
        public var gloss: Double
        public var color: String
        public var sweep: Double?
        public var material: String?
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
                         keyed: keyed.isEmpty ? nil : keyed,
                         kind: light.real.map { AgentLightKind($0).rawValue },
                         dust: light.real != nil ? tidy(light.dust) : nil,
                         cone: light.real == .spot ? tidy(light.cone) : nil,
                         rim: light.rim.map { RimRead(angle: tidy($0.angle), altitude: tidy($0.altitude),
                                                      strength: ($0.strength * 100).rounded() / 100, color: $0.colorHex.uppercased(),
                                                      softness: ($0.softness(withKey: light.softness) * 100).rounded() / 100) },
                         floor: light.floor.map { FloorRead(finish: $0.finish.lowercased(), gloss: ($0.gloss * 100).rounded() / 100,
                                                            color: $0.colorHex.uppercased(),
                                                            sweep: $0.sweep.map { ($0 * 100).rounded() / 100 }, material: $0.material?.rawValue) },
                         environment: light.environment.map {
                             EnvironmentRead(kind: $0.kind.agentWord, strength: tidy($0.intensity), turn: tidy($0.turn),
                                             file: $0.kind == .picture ? $0.picturePath : nil)
                         })
    }
}
