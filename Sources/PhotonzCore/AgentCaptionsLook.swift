import CoreGraphics
import Foundation

// An agent dresses captions the way the panel's Captions and Text sections do
// (`CaptionLookControl.swift`, task `every-reel-feature-photonz-already-has-is-reacha`).
//
// run_command add_captions writes captions in the standard look, and until now
// that was the only look an agent could give them: no style tile, no colour,
// no size, no word that lights up as it is said. Every row of those two
// sections already writes through one `CaptionLookControl`; this names each
// one as a field and goes through the same `set`, so an agent's captions are
// exactly a person's.

/// A set_captions call: a style tile, then any rows, each left out stays.
public struct AgentCaptionsLook: Hashable, Sendable {
    /// A Captions layer's id or a cue inside one. Nil means the first
    /// Captions layer, or the look the next captions come out in.
    public var layer: String?
    public var style: CaptionLook.Preset?
    public var values: [CaptionLookControl: CaptionLookValue]

    public init(layer: String? = nil, style: CaptionLook.Preset? = nil, values: [CaptionLookControl: CaptionLookValue] = [:]) {
        self.layer = layer
        self.style = style
        self.values = values
    }

    /// `look` with the style tile picked, as the panel picks it (keeping the
    /// font and size), then each row set. A grow picked gives the word a
    /// scale to grow to, so Animation goes first and a Scale asked for wins.
    public func applied(to look: CaptionLook) -> CaptionLook {
        var dressed = look
        if let style {
            dressed = CaptionLook.preset(style)
            dressed.fontName = look.fontName
            dressed.fontSize = look.fontSize
        }
        let order = [CaptionLookControl.animation] + CaptionLookControl.allCases.filter { $0 != .animation }
        for control in order {
            if let value = values[control] { control.set(value, in: &dressed) }
        }
        return dressed
    }

    /// Each control by the field set_captions names it with.
    static let fields: [(field: String, control: CaptionLookControl)] = [
        ("show", .show), ("lines", .lines), ("said", .said), ("coming", .coming),
        ("wordColor", .wordColour), ("wordPill", .wordPill), ("wordGlow", .wordGlow), ("wordStroke", .wordStroke),
        ("wordShadow", .wordShadow), ("wordScale", .wordScale), ("animation", .animation), ("speedSeconds", .speed),
        ("font", .font), ("size", .size), ("weight", .weight), ("color", .textColour), ("background", .background),
        ("glow", .glow), ("stroke", .stroke), ("shadow", .shadow), ("align", .align),
    ]
}

extension PhotonzDocument {

    /// Dress captions as a set_captions call says, and answer the Captions
    /// layer dressed (nil when there are none yet and the document's look for
    /// the next ones was set instead); or why not.
    @discardableResult
    public mutating func agentSetCaptions(_ call: AgentCaptionsLook) -> Result<UUID?, AgentToolError> {
        func fail(_ words: String) -> Result<UUID?, AgentToolError> { .failure(AgentToolError("set_captions: \(words)")) }
        var target: Layer?
        if let said = call.layer {
            guard let id = UUID(uuidString: said), let picked = layer(id: id) else {
                return fail("there is no layer \(said). read_document lists the layer ids.")
            }
            if picked.isCaptionsLayer {
                target = picked
            } else if picked.isCaption, let holder = captionsLayer(holding: id) {
                target = holder
            } else {
                return fail("\(picked.name) is not captions. run_command add_captions writes them.")
            }
        } else {
            target = captionsLayers.first
        }
        if let target, target.isLocked { return fail("\(target.name) is locked.") }
        let look = call.applied(to: target?.captionsLook ?? captionLook ?? .standard)
        if let target {
            applyCaptionLook(look, toCaptions: target.id)
        } else {
            captionLook = look
        }
        return .success(target?.id)
    }
}

extension AgentTools {

    static let captionsTools: [AgentTool] = [
        AgentTool(
            name: "set_captions",
            description: "Dress captions as the panel's Captions and Text sections do: a style, how many words show, the word being said (colour, pill, glow, outline, scale, animation) and the type (font, size, weight, colours, plate, shadow, alignment). run_command add_captions writes them; with none yet it sets the look they come out in. read_document gives it back on the Captions layer. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "A Captions layer's id, or any caption in it. The first Captions layer when left out."],
                "style": ["type": "string", "enum": .array(CaptionLook.Preset.allCases.map { .string($0.rawValue) }),
                          "description": "A style tile: caption (white on a dark plate), lowerThird, karaoke (each word lights as it is said), boldPop (big, one or two words at a time), neon. Keeps the font and size; the other fields set after it."],
                "show": ["type": "string", "enum": .array(CaptionGrouping.allCases.map { .string($0.rawValue) }),
                         "description": "How many words are on screen at once."],
                "lines": ["type": "integer", "minimum": 1, "maximum": 2, "description": "At most one or two lines."],
                "said": ["type": "string", "enum": .array(CaptionWordShade.saidChoices.map { .string($0.rawValue) }),
                         "description": "Words already said: full, dim, or lit (stay in the current word's colour)."],
                "coming": ["type": "string", "enum": .array(CaptionWordShade.comingChoices.map { .string($0.rawValue) }),
                           "description": "Words not said yet: full, dim, or hidden (each appears as it is said)."],
                "wordColor": ["type": "string", "description": "The word being said: its colour, #RRGGBB, or none."],
                "wordPill": ["type": "string", "description": "A pill behind the word being said, #RRGGBB or #RRGGBBAA, or none."],
                "wordGlow": ["type": "string", "description": "A glow round the word being said, #RRGGBB, or none."],
                "wordStroke": ["type": "string", "description": "An outline on the word being said, #RRGGBB, or none."],
                "wordShadow": ["type": "boolean", "description": "A shadow under the word being said."],
                "wordScale": ["type": "number", "minimum": 1, "maximum": .number(1.6), "description": "How big the word being said grows, 1 to 1.6."],
                "animation": ["type": "string", "enum": .array(CaptionWordMotion.allCases.map { .string($0.rawValue) }),
                              "description": "How the word being said moves."],
                "speedSeconds": ["type": "number", "minimum": .number(0.08), "maximum": .number(0.6), "description": "How long that movement takes."],
                "font": ["type": "string", "description": "The font family, such as SF Pro, Avenir Next, New York."],
                "size": ["type": "number", "minimum": 0, "maximum": 400, "description": "The type size in points; 0 for the size that reads the same on any picture."],
                "weight": ["type": "string", "enum": .array(TextWeight.allCases.map { .string($0.rawValue) }), "description": "How heavy the type is."],
                "color": ["type": "string", "description": "The words' colour, #RRGGBB. Never none: words always have an ink."],
                "background": ["type": "string", "description": "The plate behind the words, #RRGGBB or #RRGGBBAA, or none for words straight on the picture."],
                "glow": ["type": "string", "description": "A glow round all the words, #RRGGBB, or none."],
                "stroke": ["type": "string", "description": "An outline on all the words, #RRGGBB, or none."],
                "shadow": ["type": "string", "enum": .array(CaptionShadow.allCases.map { .string($0.rawValue) }),
                           "description": "The words' shadow: auto (a small one only with no plate), none, soft, deep."],
                "align": ["type": "string", "enum": .array(TextAlign.allCases.map { .string($0.rawValue) }), "description": "Where the lines sit across the box."],
            ])),
    ]

    static let captionsToolNames: Set<String> = Set(captionsTools.map(\.name))

    static func captionsRequest(_ name: String, _ args: [String: AgentJSON],
                                document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        var call = AgentCaptionsLook(layer: args["layer"]?.stringValue)
        if let word = args["style"]?.stringValue {
            guard let style = CaptionLook.Preset(rawValue: word) else {
                return fail("there is no style called \(word). The styles are \(CaptionLook.Preset.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            call.style = style
        }
        func pick<T: RawRepresentable>(_ field: String, _ choices: [T]) -> Result<T?, AgentToolError> where T.RawValue == String {
            guard let word = args[field]?.stringValue else { return .success(nil) }
            guard let found = choices.first(where: { $0.rawValue == word }) else {
                let names = choices.map(\.rawValue)
                let said = names.count > 1 ? names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "") : names.joined()
                return .failure(AgentToolError("\(name): \(field) is \(said)."))
            }
            return .success(found)
        }
        for (field, control) in AgentCaptionsLook.fields where args[field] != nil {
            let value: CaptionLookValue
            switch control.kind {
            case .colour:
                guard let said = args[field]?.stringValue, let ink = AgentInk(said) else {
                    return fail("\(field) is a colour as #RRGGBB or #RRGGBBAA\(control.allowsNone ? ", or none" : "").")
                }
                guard ink != .none || control.allowsNone else { return fail("\(field) cannot be none: the words always have an ink.") }
                value = .colour(ink.hexValue)
            default:
                switch control {
                case .show:
                    switch pick(field, CaptionGrouping.allCases) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .grouping(found ?? .line)
                    }
                case .said, .coming:
                    switch pick(field, control == .said ? CaptionWordShade.saidChoices : CaptionWordShade.comingChoices) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .shade(found ?? .full)
                    }
                case .animation:
                    switch pick(field, CaptionWordMotion.allCases) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .motion(found ?? .none)
                    }
                case .weight:
                    switch pick(field, TextWeight.allCases) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .weight(found ?? .regular)
                    }
                case .shadow:
                    switch pick(field, CaptionShadow.allCases) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .shadow(found ?? .auto)
                    }
                case .align:
                    switch pick(field, TextAlign.allCases) {
                    case .failure(let error): return .failure(error)
                    case .success(let found): value = .align(found ?? .center)
                    }
                case .lines:
                    guard let count = args[field]?.intValue, (1...2).contains(count) else { return fail("lines is 1 or 2.") }
                    value = .count(count)
                case .wordShadow:
                    guard let on = args[field]?.boolValue else { return fail("wordShadow is true or false.") }
                    value = .on(on)
                case .wordScale:
                    guard let scale = args[field]?.doubleValue else { return fail("wordScale is a number from 1 to 1.6.") }
                    value = .amount(CGFloat(scale))
                case .speed:
                    guard let seconds = args[field]?.doubleValue else { return fail("speedSeconds is a number of seconds.") }
                    value = .ms(Int((seconds * 1000).rounded()))
                case .font:
                    guard let font = args[field]?.stringValue, !font.isEmpty else { return fail("font is a font family's name.") }
                    value = .font(font)
                case .size:
                    guard let size = args[field]?.doubleValue else { return fail("size is a number of points, or 0.") }
                    value = .size(size > 0 ? CGFloat(size) : nil)
                default:
                    continue
                }
            }
            call.values[control] = value
        }
        guard call.style != nil || !call.values.isEmpty else {
            return fail("say style or what changes: \(AgentCaptionsLook.fields.map(\.field).joined(separator: ", ")).")
        }
        return .success(.setCaptions(document: document, call: call))
    }
}

// MARK: - Read back

extension AgentDocumentRead {

    /// A Captions layer's look, in set_captions' words.
    public struct CaptionsRead: Codable, Hashable, Sendable {
        public var style: String
        public var show: String
        public var lines: Int
        public var said: String
        public var coming: String
        public var wordColor: String?
        public var wordPill: String?
        public var wordGlow: String?
        public var wordStroke: String?
        public var wordShadow: Bool?
        public var wordScale: Double
        public var animation: String
        public var speedSeconds: Double
        public var font: String
        /// Nil when it is the size that reads the same on any picture.
        public var size: Double?
        public var weight: String
        public var color: String
        public var background: String?
        public var glow: String?
        public var stroke: String?
        public var shadow: String
        public var align: String
    }

    public static func captions(of layer: PhotonzCore.Layer) -> CaptionsRead? {
        guard layer.isCaptionsLayer, let look = layer.captionsLook else { return nil }
        return captionsRead(look)
    }

    public static func captionsRead(_ look: CaptionLook) -> CaptionsRead {
        func hex(_ control: CaptionLookControl) -> String? {
            if case .colour(let hex) = control.value(in: look) { return hex }
            return nil
        }
        return CaptionsRead(style: look.preset.rawValue, show: look.show.rawValue, lines: look.lines,
                            said: look.said.rawValue, coming: look.coming.rawValue,
                            wordColor: hex(.wordColour), wordPill: hex(.wordPill), wordGlow: hex(.wordGlow),
                            wordStroke: hex(.wordStroke), wordShadow: look.word.shadow ? true : nil,
                            wordScale: tidy(Double(look.word.scale)), animation: look.word.motion.rawValue,
                            speedSeconds: seconds(look.word.speedMS), font: look.fontName,
                            size: look.fontSize.map { tidy(Double($0)) }, weight: look.weight.rawValue,
                            color: look.colorHex, background: hex(.background), glow: hex(.glow), stroke: hex(.stroke),
                            shadow: look.shadow.rawValue, align: look.alignment.rawValue)
    }
}
