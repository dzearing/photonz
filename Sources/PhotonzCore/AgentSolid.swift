import CoreGraphics
import Foundation

// MARK: - Solids made from numbers, for an agent

/// An add_solid call: a sphere, a block, a plinth, cloth over a plinth and
/// the rest (`SolidPrimitive`), new, or an existing one made again with
/// `layer`. What it leaves out is the kind's own (new) or stays (again).
public struct AgentSolidCall: Hashable, Sendable {
    /// The solid made again; nil adds a new one.
    public var layer: String?
    public var kind: SolidKind?
    public var colorHex: String?
    public var depth: Double?
    public var roundness: Double?
    public var height: Double?
    public var thickness: Double?
    public var square: Bool?
    public var drapeOver: DrapeSupport?
    public var seed: Int?
    public var profile: [ProfilePoint]?
    /// Its box, in canvas points; nil centres a new one.
    public var frame: CGRect?
    public var name: String?
    /// A real material for the whole solid: nil leaves it (cloth and
    /// curtains come in velvet), `.some(nil)` takes it off.
    public var material: NaturalMaterial??
    /// On a video, when a new solid comes on and how long it stays (a
    /// shape's `seconds` and `lengthSeconds`); empty runs it as a drawn
    /// layer does. Its track is its own, as a model's is.
    public var placement = AgentTimePlacement()
    /// Its glow from within (`AgentSolidGlow`); nil leaves it.
    public var glow: AgentSolidGlow?
    /// It stands on the floor wherever it is laid (`SolidPrimitive.standsOnFloor`);
    /// false lets it stand where it is laid; nil leaves it.
    public var floor: Bool?

    public init(layer: String? = nil, kind: SolidKind? = nil, colorHex: String? = nil, depth: Double? = nil,
                roundness: Double? = nil, height: Double? = nil, thickness: Double? = nil, square: Bool? = nil,
                drapeOver: DrapeSupport? = nil, seed: Int? = nil, profile: [ProfilePoint]? = nil,
                frame: CGRect? = nil, name: String? = nil, material: NaturalMaterial?? = nil) {
        self.layer = layer
        self.kind = kind
        self.colorHex = colorHex
        self.depth = depth
        self.roundness = roundness
        self.height = height
        self.thickness = thickness
        self.square = square
        self.drapeOver = drapeOver
        self.seed = seed
        self.profile = profile
        self.frame = frame
        self.name = name
        self.material = material
    }

    /// The solid it asks for, over `start` (a solid made again) or new.
    public func solid(over start: SolidPrimitive?) -> SolidPrimitive? {
        guard var made = start ?? kind.map({ SolidPrimitive(kind: $0) }) else { return nil }
        if let kind, kind != made.kind {
            // Another kind keeps only the colour and where it stands: its
            // proportions are its own.
            var again = SolidPrimitive(kind: kind, colorHex: made.colorHex)
            again.standsOnFloor = made.standsOnFloor
            made = again
        }
        if let floor { made.standsOnFloor = floor ? true : nil }
        if let colorHex {
            made.colorHex = colorHex
        } else if start == nil, let material, let material, material.comesInItsOwnColor {
            made.colorHex = material.defaultColorHex
        }
        if let depth { made.depth = depth }
        if let roundness { made.roundness = roundness }
        if let height { made.height = height }
        if let thickness { made.thickness = thickness }
        if let square { made.square = square }
        if let drapeOver { made.drapeOver = drapeOver }
        if let seed { made.seed = seed }
        if let profile { made.profile = profile }
        return made
    }
}

/// A solid's glow from within as an agent asks for it (add_solid glow,
/// glowStrength, glowReach, glowCycle): the layer's Glow effect, read under a
/// real light as light it gives off (`Layer.solidGlow`).
public struct AgentSolidGlow: Hashable, Sendable {
    /// Its colour; nil keeps it (or the cycle's first, on a new glow).
    public var colorHex: String?
    /// Take the glow off, and its keys.
    public var off: Bool
    /// How bright, 0 to 1; nil keeps it (1 on a new glow).
    public var strength: Double?
    /// How far its light reaches: the Glow's Size, 0 to 40.
    public var reach: Double?
    /// Colours it shifts through in turn, as keys on its colour.
    public var cycle: [String]?
    /// How long from one colour of the cycle to the next.
    public var cycleSeconds: Double?

    public init(colorHex: String? = nil, off: Bool = false, strength: Double? = nil, reach: Double? = nil,
                cycle: [String]? = nil, cycleSeconds: Double? = nil) {
        self.colorHex = colorHex
        self.off = off
        self.strength = strength
        self.reach = reach
        self.cycle = cycle
        self.cycleSeconds = cycleSeconds
    }

    /// From one colour of a cycle to the next when nothing is said.
    public static let standardCycleSeconds = 2.0
    /// The most keys a cycle writes.
    public static let mostCycleKeys = 600
}

extension PhotonzDocument {
    /// Puts `glow` on the layer `id` as its first Glow (an Inner glow, the
    /// light from within), or changes that glow, or takes it off. A cycle is
    /// written as keys on the glow's colour, one a colour from when the
    /// layer comes on to when it goes (on a picture, round its lap), and
    /// replaces any it had.
    public mutating func agentGlow(_ glow: AgentSolidGlow, on id: UUID) -> Result<Void, AgentToolError> {
        func fail(_ words: String) -> Result<Void, AgentToolError> { .failure(AgentToolError("add_solid: \(words)")) }
        guard let layer = layer(id: id) else { return fail("the layer went away.") }
        if glow.off {
            let glows: Set<MotionProperty> = [.glow, .glowColor, .glowOpacity]
            updateLayer(id: id) { edited in
                edited.style.effects.removeAll { $0.glow != nil }
                edited.motions = edited.motions?.filter { !glows.contains($0.property) }
                if edited.motions?.isEmpty == true { edited.motions = nil }
            }
            return .success(())
        }
        let had = layer.style.effects.firstIndex { $0.glow != nil }
        var made = had.flatMap { layer.style.effects[$0].glow } ?? GlowEffect(
            colorHex: glow.colorHex ?? glow.cycle?.first ?? GlowEffect.startingColorHex, opacity: 1, kind: .inner)
        if let hex = glow.colorHex { made.colorHex = hex }
        if let strength = glow.strength {
            // Past a lit panel's own full strength it is a brighter light.
            made.opacity = min(max(strength, 0), 1)
            made.brightness = strength > 1 ? min(strength, GlowEffect.brightnessRange.upperBound) : nil
        }
        if let reach = glow.reach {
            made.size = min(max(CGFloat(reach), GlowEffect.sizeRange.lowerBound), GlowEffect.sizeRange.upperBound)
        }
        made.isOn = true
        let finished = made
        updateLayer(id: id) { edited in
            if let had { edited.style.effects[had] = .glow(finished) } else { edited.style.effects.append(.glow(finished)) }
        }
        guard let cycle = glow.cycle, cycle.count >= 2 else { return .success(()) }
        let step = max(Int(((glow.cycleSeconds ?? AgentSolidGlow.standardCycleSeconds) * 1000).rounded()), 100)
        let start: Int, end: Int
        if hasTime {
            let owner = clockOwner(of: layer)
            start = owner.time?.inMS ?? 0
            end = owner.time?.outMS ?? max(documentDurationMS, start + step * cycle.count)
        } else {
            // Round once and home again: the lap the keys give a picture.
            start = 0
            end = step * cycle.count
        }
        var keys: [AgentKey] = []
        var at = start, index = 0
        while at <= end, keys.count < AgentSolidGlow.mostCycleKeys {
            keys.append(AgentKey(atMS: at, value: .color(cycle[index % cycle.count])))
            at += step
            index += 1
        }
        switch agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .glowColor, keys: keys, replace: true)) {
        case .failure(let error): return .failure(error)
        case .success: return .success(())
        }
    }
}

extension AgentTools {

    /// Every real material by name, and none: what a material argument takes.
    static let materialWords: AgentJSON = .array((NaturalMaterial.allCases.map(\.rawValue) + ["none"]).map { .string($0) })

    static let solidTool = AgentTool(
        name: "add_solid",
        description: "Add a solid made from numbers for a real light's set: sphere, box, cylinder, cone, torus, pedestal, arch, a turned cup or vase from your profile, cloth draped over a plinth, block or ball, or a pleated curtain. Laid just over another solid or the floor, it rests on it. Dress it in a material here or per surface with set_model; give layer to remake one. One undo step.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
            "kind": ["type": "string", "enum": .array(SolidKind.allCases.map { .string($0.rawValue) }), "description": "The solid. Needed for a new one."],
            "layer": ["type": "string", "description": "An existing solid's id from read_document, to make it again: what you leave out stays."],
            "frame": boxProperty("Its box in canvas points: its size, and where it stands. Its shape is kept inside it. Lay a piece's bottom on the top edge of what it stands on, or near the floor, and it rests there. Centred, half the canvas's shorter side, when left out."),
            "material": ["type": "string", "enum": materialWords, "description": "A real material for the whole solid, drawn under a real light: the same list as extrude's. Cloth and curtain come in velvet."],
            "color": ["type": "string", "description": "Its colour, #RRGGBB: what plastic, glass, cloth, ceramic and anodized metal wear."],
            "depth": ["type": "number", "description": "Front to back as a share of its width: a box, a square pedestal, an arch (0.14 a panel) or a curtain's pleats."],
            "height": ["type": "number", "description": "Its height as a share of its width: a box, cylinder, cone, pedestal (0.55 a low plinth, 1.5 a column), arch, the block a cloth lies over, or a curtain."],
            "roundness": ["type": "number", "minimum": 0, "maximum": 1, "description": "How round its edges are, 0 sharp to 1 as round as it can be."],
            "thickness": ["type": "number", "description": "A torus's tube as a share of its width."],
            "square": ["type": "boolean", "description": "A pedestal with square corners, not round."],
            "over": ["type": "string", "enum": .array(DrapeSupport.allCases.map { .string($0.rawValue) }), "description": "What a cloth lies over: cylinder (a round plinth, the standard), box or sphere. Its surfaces are Cloth and Under."],
            "seed": ["type": "integer", "description": "Another number is another fall of the same cloth or curtain."],
            "profile": ["type": "array", "description": "A turned shape's outline, bottom to top, as [radius, height] pairs in any units (it is fitted to the frame): [[0,0],[0.4,0],[0.5,1],[0.45,1],[0.36,0.1],[0,0.1]] is a cup.", "items": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2]],
            "floor": ["type": "boolean", "description": "true: it stands on the floor of the lit set (or on the solid under it) wherever frame lays it, at any depth and turn, and keeps standing there while keys turn it or others come and go, so you never work out where the floor is. Its frame then says where across and how big. false: it stands where it is laid."],
            "name": ["type": "string", "description": "The layer's name in the Layers list."],
            "glow": ["type": "string", "description": "It glows from within in this colour, #RRGGBB, under a real light: its face shines (frosted glass evenly, its rim brighter) and its light colours the floor, its neighbours and the haze, adding to the room's light. none takes it off. Its Glow in the panel; key it with set_keys glowColor and glowOpacity."],
            "glowStrength": ["type": "number", "minimum": 0, "maximum": 6000, "description": "How bright the glow is, in percent: 100 is a lit panel that keeps white words on it legible; 1000 to 4000 is a lamp, a spark or a filament, hot enough to bloom and to light what it passes. 100 when left out on a new glow."],
            "glowReach": ["type": "number", "minimum": 0, "maximum": 40, "description": "How far the glow's light reaches into the room (the Glow's Size): 0 lights only what is right beside it, 6 the standard, 20 a pool on the floor, 40 lights the room."],
            "glowCycle": ["type": "array", "items": ["type": "string"], "minItems": 2, "description": "Colours, #RRGGBB, the glow shifts through in turn and back to the first, from when the solid comes on to when it goes: written as keys on its glow colour."],
            "glowCycleSeconds": ["type": "number", "minimum": .number(0.1), "description": "How long the glow takes from one colour of glowCycle to the next. 2 when left out."],
            "seconds": ["type": "number", "minimum": 0,
                        "description": "On a video: when a new solid comes on, on the video's clock. The playhead when left out."],
            "lengthSeconds": ["type": "number", "minimum": .number(0.05),
                              "description": "On a video: how long a new solid stays: a set that stands through the whole reel says the reel's length. To the end of the clip under it (or 5 s) when left out."],
        ], required: []))

    static func solidRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("add_solid: \(words)")) }
        var call = AgentSolidCall()
        call.layer = args["layer"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if let said = args["kind"]?.stringValue {
            guard let kind = SolidKind(rawValue: said.lowercased()) else {
                return fail("kind is one of \(SolidKind.allCases.map(\.rawValue).joined(separator: ", ")), not \(said).")
            }
            call.kind = kind
        }
        guard call.kind != nil || call.layer != nil else {
            return fail("say kind (sphere, box, pedestal, cloth and so on) for a new solid, or layer to make one again.")
        }
        if let said = args["color"]?.stringValue {
            guard let hex = Self.hexColour(said) else { return fail("color is #RRGGBB, not \(said).") }
            call.colorHex = hex
        }
        for (key, path) in [("depth", \AgentSolidCall.depth), ("height", \.height), ("roundness", \.roundness),
                            ("thickness", \.thickness)] {
            if let v = args[key]?.doubleValue {
                guard v.isFinite, v >= 0 else { return fail("\(key) is a number of 0 or more.") }
                call[keyPath: path] = v
            }
        }
        call.square = args["square"]?.boolValue
        call.floor = args["floor"]?.boolValue
        if let said = args["over"]?.stringValue {
            guard let over = DrapeSupport(rawValue: said.lowercased()) else {
                return fail("over is cylinder, box or sphere, not \(said).")
            }
            call.drapeOver = over
        }
        if let seed = args["seed"]?.doubleValue, seed.isFinite { call.seed = Int(seed) }
        if let said = args["profile"] {
            guard case .array(let rows) = said else { return fail("profile is a list of [radius, height] pairs.") }
            var points: [ProfilePoint] = []
            for row in rows {
                guard case .array(let pair) = row, pair.count == 2, let r = pair[0].doubleValue,
                      let h = pair[1].doubleValue, r.isFinite, h.isFinite, r >= 0 else {
                    return fail("each profile point is [radius, height], the radius 0 or more.")
                }
                points.append(ProfilePoint(r, h))
            }
            guard points.count >= 2 else { return fail("a profile needs at least two points.") }
            call.profile = points
        }
        if let said = args["material"]?.stringValue {
            if said.lowercased() == "none" {
                call.material = .some(nil)
            } else if let known = NaturalMaterial(named: said) {
                call.material = .some(known)
            } else {
                let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                return fail("material is one of \(names) or none, not \(said).")
            }
        }
        if let frame = region(args["frame"]) {
            guard frame.width >= 1, frame.height >= 1 else { return fail("the frame needs a width and height of at least 1.") }
            call.frame = frame
        }
        call.name = args["name"]?.stringValue
        switch solidGlow(args) {
        case .failure(let error): return .failure(error)
        case .success(let glow): call.glow = glow
        }
        let placement = timePlacement(args)
        call.placement = AgentTimePlacement(startMS: placement.startMS, lengthMS: placement.lengthMS)
        if call.layer != nil, !call.placement.isEmpty {
            return fail("seconds and lengthSeconds are for a new solid; trim or move_clip retimes one already there.")
        }
        return .success(.addSolid(document: document, call: call))
    }

    /// add_solid's glow, cycle and all; nil where none of it was said.
    static func solidGlow(_ args: [String: AgentJSON]) -> Result<AgentSolidGlow?, AgentToolError> {
        func fail(_ words: String) -> Result<AgentSolidGlow?, AgentToolError> { .failure(AgentToolError("add_solid: \(words)")) }
        var glow = AgentSolidGlow()
        var said = false
        if let word = args["glow"]?.stringValue {
            said = true
            if word.lowercased() == "none" {
                glow.off = true
            } else {
                guard let hex = hexColour(word) else { return fail("glow is #RRGGBB or none, not \(word).") }
                glow.colorHex = hex
            }
        }
        if let percent = args["glowStrength"]?.doubleValue {
            guard percent.isFinite, percent >= 0 else { return fail("glowStrength is a percent, 0 to 6000.") }
            said = true
            glow.strength = min(percent, GlowEffect.brightnessRange.upperBound * 100) / 100
        }
        if let reach = args["glowReach"]?.doubleValue {
            guard reach.isFinite, reach >= 0 else { return fail("glowReach is 0 to 40.") }
            said = true
            glow.reach = min(reach, Double(GlowEffect.sizeRange.upperBound))
        }
        if let list = args["glowCycle"] {
            guard case .array(let words) = list else { return fail("glowCycle is a list of colours, #RRGGBB.") }
            var colours: [String] = []
            for word in words {
                guard let text = word.stringValue, let hex = hexColour(text) else {
                    return fail("each glowCycle colour is #RRGGBB.")
                }
                colours.append(hex)
            }
            guard colours.count >= 2 else { return fail("a glowCycle needs at least two colours to shift between.") }
            said = true
            glow.cycle = colours
        }
        if let seconds = args["glowCycleSeconds"]?.doubleValue {
            guard seconds.isFinite, seconds >= 0.1 else { return fail("glowCycleSeconds is at least 0.1.") }
            said = true
            glow.cycleSeconds = seconds
        }
        return .success(said ? glow : nil)
    }

    /// #RRGGBB, upper case, from what an agent wrote (with or without #).
    static func hexColour(_ said: String) -> String? {
        var s = said.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, UInt32(s, radix: 16) != nil else { return nil }
        return "#" + s.uppercased()
    }
}

extension AgentDocumentRead {
    /// A solid made from numbers, in add_solid's words.
    public struct ShapeRead: Codable, Hashable, Sendable {
        public var kind: String
        public var color: String
        public var depth: Double?
        public var height: Double?
        public var roundness: Double?
        public var thickness: Double?
        public var square: Bool?
        public var over: String?
        public var seed: Int?
    }

    /// A shape's number to the hundredth, so 0.35 reads back as set.
    static func hundredth(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    public static func shape(of model: ModelContent) -> ShapeRead? {
        guard let solid = model.primitive else { return nil }
        let b = solid.bounded
        let kind = solid.kind
        let has: (depth: Bool, height: Bool, round: Bool) = switch kind {
        case .sphere: (false, false, false)
        case .torus: (false, false, false)
        case .turned: (false, false, false)
        case .cloth: (false, true, true)
        case .curtain: (true, true, false)
        case .box, .pedestal, .arch: (true, true, true)
        case .cylinder, .cone: (false, true, true)
        }
        return ShapeRead(kind: kind.rawValue, color: solid.colorHex,
                         depth: has.depth ? hundredth(b.depth) : nil, height: has.height ? hundredth(b.height) : nil,
                         roundness: has.round ? hundredth(b.roundness) : nil,
                         thickness: kind == .torus ? hundredth(b.thickness) : nil,
                         square: kind == .pedestal && b.square ? true : nil,
                         over: kind == .cloth ? b.drapeOver.rawValue : nil,
                         seed: [.cloth, .curtain].contains(kind) ? b.seed : nil)
    }
}
