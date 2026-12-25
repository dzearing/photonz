import Foundation

// MARK: - set_sparks: a trail and a burst in one call
//
// The Trail and Burst entries of the Effects list (`SparksEffect.swift`),
// added, changed or taken away together: what a light that streaks in and
// lands needs, as one step to undo.

/// One of the two as a call says it: every value left out stays, or is the
/// effect's own start when it is being added.
public struct AgentSparksValues: Hashable, Sendable {
    public var colorHex: String?
    public var amount: Double?
    public var life: Double?
    public var spread: Double?
    public var gravity: Double?
    public var brightness: Double?
    public var on: Bool?
    public var fires: SparksMoment?
    /// The moments a burst fires at, on the document's clock.
    public var atMS: [Int]?

    public init() {}

    func applied(to effect: SparksEffect) -> SparksEffect {
        var out = effect
        if let colorHex { out.colorHex = colorHex }
        if let amount { out.amount = SparksEffect.held(amount, SparksEffect.amountRange) }
        if let life { out.life = SparksEffect.held(life, SparksEffect.lifeRange) }
        if let spread { out.spread = SparksEffect.held(spread, SparksEffect.spreadRange) }
        if let gravity { out.gravity = SparksEffect.held(gravity, SparksEffect.gravityRange) }
        if let brightness { out.brightness = SparksEffect.held(brightness, SparksEffect.brightnessRange) }
        if let on { out.isOn = on }
        return out
    }
}

public struct AgentSparks: Hashable, Sendable {
    public enum Change: Hashable, Sendable {
        case set(AgentSparksValues)
        case remove
    }
    public var layer: String
    /// A part or group of parts of a model, by name or id.
    public var part: String?
    public var trail: Change?
    public var burst: Change?

    public init(layer: String, part: String? = nil, trail: Change? = nil, burst: Change? = nil) {
        self.layer = layer
        self.part = part
        self.trail = trail
        self.burst = burst
    }
}

extension SparksMoment {
    /// How a tool says it.
    public var agentWord: String {
        switch self {
        case .landing: "landings"
        case .beat: "beats"
        case .bar: "bars"
        case .times: "times"
        }
    }
    init?(agentWord: String) {
        guard let hit = Self.allCases.first(where: { $0.agentWord == agentWord }) else { return nil }
        self = hit
    }
}

extension AgentTools {
    static let sparksTool: AgentTool = {
        func values(_ burst: Bool) -> [String: AgentJSON] {
            func number(_ range: ClosedRange<Double>, _ words: String) -> AgentJSON {
                ["type": "number", "minimum": .number(range.lowerBound), "maximum": .number(range.upperBound), "description": .string(words)]
            }
            var out: [String: AgentJSON] = [
                "color": ["type": "string", "description": "Its light's colour, #RRGGBB. Warm gold when left out."],
                "amount": number(SparksEffect.amountRange, burst ? "How many sparks one burst throws (40)." : "How many flecks are alive along it (24)."),
                "life": number(SparksEffect.lifeRange, burst ? "Seconds the longest spark lives (0.8)." : "Seconds it hangs behind the piece: its length (0.6)."),
                "spread": number(SparksEffect.spreadRange, "How far they fly, in percent (\(burst ? 50 : 20))."),
                "gravity": number(SparksEffect.gravityRange, "How hard they fall, in percent; below 0 they rise (\(burst ? 50 : 10))."),
                "brightness": number(SparksEffect.brightnessRange, "Times a lit panel, as a glow's: 10 to 40 blooms and lights what is near (24)."),
                "on": ["type": "boolean", "description": "Off keeps it and draws nothing."],
            ]
            if burst {
                out["fires"] = ["type": "string", "enum": .array(SparksMoment.allCases.filter { $0 != .times }.map { .string($0.agentWord) }),
                                "description": "landings: each time its keys bring it to rest, moving with the keys (the start). beats or bars: the music's, as it is now."]
                out["at"] = ["type": "array", "maxItems": .number(Double(SparksEffect.mostTimes)),
                             "items": ["anyOf": [["type": "number", "minimum": 0], ["type": "string"]]],
                             "description": .string("Moments to fire at instead, in seconds of the video. \(AgentMusicTime.saying)")]
            }
            return out
        }
        func either(_ words: String, _ burst: Bool) -> AgentJSON {
            ["anyOf": [["type": "boolean"], ["type": "object", "properties": .object(values(burst)), "additionalProperties": false]],
             "description": .string(words)]
        }
        return AgentTool(
            name: "set_sparks",
            description: "Give a keyed piece in a real-light scene a trail of light and bursts of sparks, or change or remove them, in one call instead of keying dots by hand. The trail follows its keys; a burst fires where it lands, on the music, or at moments. They are real light: they bloom, light what is near and pass behind things. Answers with every setting and the seconds each burst fires. How: recipes/reel-sets.md.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The layer's id from read_document."],
                "part": ["type": "string", "description": "On a modelled solid: the part or group they come from, by name or id. The whole layer when left out."],
                "trail": either("true for one as it starts, its settings, or false to take it away.", false),
                "burst": either("true for one as it starts, its settings, or false to take it away.", true),
            ], required: ["layer"]))
    }()
    static let sparksTools: [AgentTool] = [sparksTool]

    static func sparksRequest(_ args: [String: AgentJSON], document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("set_sparks: \(words)")) }
        var call = AgentSparks(layer: args["layer"]?.stringValue ?? "", part: args["part"]?.stringValue)
        for (name, path) in [("trail", \AgentSparks.trail), ("burst", \AgentSparks.burst)] {
            guard let said = args[name] else { continue }
            if let on = said.boolValue {
                call[keyPath: path] = on ? .set(AgentSparksValues()) : .remove
                continue
            }
            var values = AgentSparksValues()
            if let color = said["color"]?.stringValue {
                guard case .hex(let hex)? = AgentInk(color) else { return fail("color is \(color); give a colour as #RRGGBB.") }
                values.colorHex = hex
            }
            values.amount = said["amount"]?.doubleValue
            values.life = said["life"]?.doubleValue
            values.spread = said["spread"]?.doubleValue
            values.gravity = said["gravity"]?.doubleValue
            values.brightness = said["brightness"]?.doubleValue
            values.on = said["on"]?.boolValue
            if let word = said["fires"]?.stringValue {
                guard let fires = SparksMoment(agentWord: word) else {
                    return fail("fires is landings, beats or bars, not \(word); at gives moments of its own.")
                }
                values.fires = fires
            }
            if let at = said["at"]?.arrayValue {
                guard values.fires == nil || values.fires == .times else { return fail("give fires or at, not both.") }
                values.fires = .times
                values.atMS = at.compactMap { $0.doubleValue.map { Int(($0 * 1000).rounded()) } }
            }
            call[keyPath: path] = .set(values)
        }
        guard call.trail != nil || call.burst != nil else { return fail("say trail, burst or both.") }
        return .success(.setSparks(document: document, call: call))
    }
}

extension Layer {
    /// The moments a burst of this layer fires at, on the layer's own clock.
    public func burstMomentsMS(_ sparks: SparksEffect) -> [Int] {
        sparks.fires == .landing ? landingsMS(part: sparks.part) : sparks.timesMS
    }
}

extension PhotonzDocument {
    /// The music's beats (or the first of each bar) on the clock of the layer
    /// `id`, inside the stretch it plays.
    public func sparkBeatsMS(_ grid: MusicGrid, bars: Bool, layer id: UUID) -> [Int] {
        guard let layer = layer(id: id) else { return [] }
        let owner = clockOwner(of: layer)
        let played = (bars ? grid.bars : grid.beats).map(\.ms).filter { ms in
            ms >= 0 && owner.time.map { ms >= $0.inMS && ms < $0.outMS } ?? true
        }
        return played.map { keyClockMS(id, atMS: $0) }
    }

    /// Lands a set_sparks call; `grid` is the music under the video where it
    /// has been heard. Nothing changes where it is refused.
    public mutating func agentSetSparks(_ call: AgentSparks, grid: MusicGrid?) -> Result<UUID, AgentToolError> {
        func fail(_ words: String) -> Result<UUID, AgentToolError> { .failure(AgentToolError("set_sparks: \(words)")) }
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(call.layer). read_document lists the layer ids.")
        }
        guard !layer.isLocked else { return fail("\(layer.name) is locked.") }
        var part: UUID?
        if let said = call.part {
            guard let tree = layer.model?.modeled?.partTree, !tree.isEmpty else {
                return fail("\(layer.name) has no parts; leave part out.")
            }
            guard let node = UUID(uuidString: said).flatMap(tree.node) ?? tree.node(named: said) else {
                return fail("\(layer.name) has no part or group called \(said). Its rows are \(tree.all.map(\.name).joined(separator: ", ")).")
            }
            part = node.id
        }
        var adds = false
        for change in [call.trail, call.burst] { if case .set? = change { adds = true } }
        guard !adds || light?.real != nil else {
            return fail("trails and bursts are light in a lit room, and this document has no real light. set_light with kind spot, bulb, sun or window first.")
        }
        let owner = clockOwner(of: layer)
        var style = layer.style
        for (kind, change) in [(SparksKind.trail, call.trail), (.burst, call.burst)] {
            guard let change else { continue }
            let index = style.effects.firstIndex { $0.sparks?.kind == kind && $0.sparks?.part == part }
            switch change {
            case .remove:
                guard let index else {
                    return fail("\(layer.name) has no \(kind.title.lowercased()) to take away\(part == nil ? "" : " on that part").")
                }
                updateLayer(id: id) { $0.style = style; $0.removeEffect(at: index) }
                style = self.layer(id: id)?.style ?? style
            case .set(let values):
                var effect = values.applied(to: index.flatMap { style.effects[$0].sparks } ?? SparksEffect(kind: kind, part: part))
                if let fires = values.fires {
                    switch fires {
                    case .landing: effect.fire(.landing, beats: [], at: 0)
                    case .beat, .bar:
                        guard let grid else {
                            return fail("there is no music with a beat under this video. Put a song on it first, or give at.")
                        }
                        effect.fire(fires, beats: sparkBeatsMS(grid, bars: fires == .bar, layer: id), at: 0)
                    case .times:
                        let at = values.atMS ?? []
                        guard !at.isEmpty else { return fail("at has no moments in it.") }
                        if let time = owner.time, let outside = at.first(where: { $0 < time.inMS || $0 >= time.outMS }) {
                            return fail("\(layer.name) plays from \(Double(time.inMS) / 1000) to \(Double(time.outMS) / 1000) s, so nothing fires at \(Double(outside) / 1000) s.")
                        }
                        effect.fires = .times
                        effect.timesMS = SparksEffect.tidied(at.map { keyClockMS(id, atMS: $0) })
                    }
                }
                if let index { style.effects[index] = .sparks(effect) } else { style.effects.append(.sparks(effect)) }
            }
        }
        let made = style
        updateLayer(id: id) { $0.style = made }
        return .success(id)
    }
}
