import CoreGraphics
import Foundation

// How an agent sets type like a commercial's (`KineticType.swift`): on
// add_text and set_layer, a weight past bold, tracking, line height, a ramp
// through the letters, key words set apart, and a reveal a piece at a time
// that can land on a beat.

extension AgentTools {

    static let weightProperty: AgentJSON = [
        "description": "How heavy, or a CSS weight, 100 to 900. A reel's headline: heavy or black.",
        "anyOf": [
            ["type": "string", "enum": .array(TextContent.weightWordList.map(AgentJSON.string))],
            ["type": "number", "minimum": 100, "maximum": 900],
        ],
    ]

    private static let emphasisStyleProperties: [String: AgentJSON] = [
        "color": ["type": "string", "description": "#RRGGBB."],
        "weight": weightProperty,
        "scale": ["type": "number", "minimum": .number(TextStyledRun.sizeScaleRange.lowerBound),
                  "maximum": .number(TextStyledRun.sizeScaleRange.upperBound),
                  "description": "Times the size of the rest of the line: 1.3 is a third bigger."],
        "fontName": ["type": "string", "description": "Another font family on this Mac for these words (New York for a serif)."],
    ]

    static let revealProperty: AgentJSON = [
        "description": "How the words come in, a piece at a time, or none to have them simply there. Keys on position, scale and opacity still move the whole text as well.",
        "anyOf": [
            ["type": "string", "enum": ["none"]],
            ["type": "object", "properties": [
                "style": ["type": "string",
                          "description": .string("How each piece arrives: \(TextRevealStyle.allCases.map(\.rawValue).joined(separator: ", ")). maskReveal rises out of its own baseline, the standard premium headline; trackIn closes up from wide letter spacing; blurIn sharpens; typewriter types a prompt; wipe uncovers; swingIn, flipUp, flyInFromDepth and tiltSettle turn in depth; popIn, slamIn and spinIn grow or turn flat on a hit; weightIn comes in thin and thickens to its weight. riseAndFade when left out.")],
                "unit": ["type": "string", "enum": .array(TextRevealUnit.allCases.map { .string($0.rawValue) }),
                         "description": "What the words split into: whole, line, word or letter. word when left out."],
                "staggerSeconds": ["type": "number", "minimum": 0, "maximum": 2,
                                   "description": "From one piece starting to the next. 0.03 a letter, 0.07 a word, 0.1 a line when left out."],
                "lengthSeconds": ["type": "number", "minimum": .number(0.001), "maximum": 5,
                                  "description": "How long each piece takes to arrive. 0.4 a letter, 0.6 otherwise."],
                "order": ["type": "string", "enum": .array(TextRevealOrder.allCases.map { .string($0.rawValue) }),
                          "description": "Which piece goes first: forward (reading order), reverse, centerOut, random."],
                "seed": ["type": "integer", "minimum": 0, "description": "The shuffle random uses: the same seed is the same order."],
                "amount": ["type": "number", "minimum": 0, "maximum": 2000,
                           "description": "How far each piece travels, how soft or how wide it starts, in percent of the type size; degrees for the ones that turn."],
                "direction": ["type": "string", "enum": .array(TitleDirection.allCases.map { .string($0.rawValue) }),
                              "description": "Which way a piece travels into place, or a wipe's edge moves."],
                "curve": ["type": "string", "description": .string("The run each piece arrives on: \(AgentKeyCurve.words), or cubic-bezier(x1, y1, x2, y2). Ease out back overshoots and settles, for a hit.")],
                "seconds": ["type": "number", "minimum": 0,
                            "description": "When the first piece starts, on the video's clock. As the words come on when left out."],
                "fromWeight": ["description": "The weight each piece starts at and thickens or thins from to its own as it arrives, on any style: a word that slams in and gets heavier. A weight word or 100 to 900; thin under weightIn when left out; none takes it off.",
                               "anyOf": [["type": "string"], ["type": "number", "minimum": 100, "maximum": 900]]],
                "landSeconds": ["type": "number", "minimum": 0,
                                "description": "When the last piece arrives (visibly in place, its last few pixels still settling), on the video's clock: put a beat or a downbeat here and the line hits on it. Instead of seconds."],
            ], "additionalProperties": false],
        ],
    ]

    /// What add_text and set_layer take to set type (`KineticType.swift`).
    static let typeSettingProperties: [String: AgentJSON] = [
        "weight": weightProperty,
        "tracking": ["type": "number", "minimum": .number(Double(TextContent.trackingRange.lowerBound)),
                     "maximum": .number(Double(TextContent.trackingRange.upperBound)),
                     "description": "Letter spacing as a share of the type size, the CSS letter-spacing in em: -0.03 on a big headline, 0.15 on a small caps label, 0 for the face's own."],
        "lineHeight": ["type": "number", "minimum": .number(Double(TextContent.lineHeightRange.lowerBound)),
                       "maximum": .number(Double(TextContent.lineHeightRange.upperBound)),
                       "description": "Each line's height as a multiple of the type size: 0.95 for a stacked headline."],
        "stretch": ["type": "number", "minimum": .number(TextContent.stretchRange.lowerBound),
                    "maximum": .number(TextContent.stretchRange.upperBound),
                    "description": "How wide the letters are drawn, percent of the face's own (CSS font-stretch): 75 condensed, 125 expanded, 100 the face's own. Works on the system face and other faces with a width axis; set_keys stretch to animate it."],
        "gradient": ["type": "array", "items": ["type": "string"],
                     "description": "Two or more #RRGGBB colours run through the letters, or across a box's, oval's or path's fill, first to last. Instead of color or fill."],
        "hollow": ["description": "Letters drawn as outlines only, in the colour or gradient: true, or how thick as a share of the type size (0.03 when true; 0.015 fine, 0.06 bold). false fills them again. A loud word hollow beside a filled one.",
                   "anyOf": [["type": "boolean"],
                             ["type": "number", "minimum": 0, "maximum": .number(Double(TextContent.hollowRange.upperBound))]]],
        "gradientAngle": ["type": "number", "minimum": 0, "maximum": 360,
                          "description": "Which way the gradient runs, in CSS degrees: 90 left to right (when left out), 180 top to bottom."],
        "emphasis": ["type": "array",
                     "description": "Words of the line set apart: the key word in its own colour, weight, size or face. Given, it replaces any set apart before.",
                     "items": ["type": "object",
                               "properties": .object(emphasisStyleProperties.merging([
                                   "text": ["type": "string", "description": "The words, as written in the line."],
                               ]) { $1 }),
                               "required": ["text"], "additionalProperties": false]],
        "reveal": revealProperty,
        "colorFlow": colorFlowProperty,
    ]

    static let colorFlowProperty: AgentJSON = [
        "description": "How a gradient's colours move while the words are up, or none for still.",
        "anyOf": [
            ["type": "string", "enum": ["none"]],
            ["type": "object", "properties": [
                "behaviour": ["type": "string", "enum": .array(TextColorFlow.Behaviour.allCases.map { .string($0.rawValue) }),
                              "description": "flow: on and on; settle: once, then still; pulse: speeds up and slows."],
                "direction": ["type": "string", "enum": .array(TextColorFlow.Direction.allCases.map { .string($0.rawValue) })],
                "speed": ["type": "number", "minimum": .number(TextColorFlow.speedRange.lowerBound),
                          "maximum": .number(TextColorFlow.speedRange.upperBound), "description": "40 is a slow drift."],
            ], "additionalProperties": false],
        ],
    ]

    /// The CSS weight `json` says, a word or a number.
    private static func weightValue(_ json: AgentJSON?) -> Double? {
        if let number = json?.doubleValue { return TextContent.clampedWeight(number) }
        return json?.stringValue.flatMap(TextContent.weightValue(named:))
    }

    private static func hex(_ word: String, _ what: String) -> Result<String, AgentToolError> {
        guard case .hex(let hex)? = AgentInk(word) else {
            return .failure(AgentToolError("\(what) is \(word); give a colour as #RRGGBB."))
        }
        return .success(hex)
    }

    /// The type setting a call says, checked, or the sentence saying what was
    /// wrong. `words` is the line it lands on when the call gives it, so
    /// emphasis on words not in it is refused before anything changes.
    static func typeSetting(_ args: [String: AgentJSON], tool: String,
                            words: String?) -> Result<AgentTypeSetting, AgentToolError> {
        func fail(_ words: String) -> Result<AgentTypeSetting, AgentToolError> {
            .failure(AgentToolError("\(tool): \(words)"))
        }
        var setting = AgentTypeSetting()
        if let said = args["weight"] {
            if let word = said.stringValue, let named = TextWeight(rawValue: word.lowercased()) {
                setting.weight = named
            } else if let value = weightValue(said) {
                setting.weightValue = value
            } else {
                return fail("weight should be one of \(TextContent.weightWordList.joined(separator: ", ")), or 100 to 900.")
            }
        }
        setting.tracking = args["tracking"]?.doubleValue.map { CGFloat($0) }
        setting.lineHeight = args["lineHeight"]?.doubleValue.map { CGFloat($0) }
        if let said = args["stretch"] {
            guard let percent = said.doubleValue else { return fail("stretch is a percent of the face's own width, 50 to 150.") }
            setting.stretch = TextContent.clampedStretch(percent)
        }
        switch args["hollow"] {
        case .bool(true)?: setting.hollow = TextContent.defaultHollow
        case .bool(false)?: setting.hollow = 0
        case let said?:
            guard let number = said.doubleValue else { return fail("hollow is true, false or a share of the type size.") }
            setting.hollow = CGFloat(number)
        case nil: break
        }
        if let ramp = args["gradient"]?.arrayValue {
            guard ramp.count >= 2 else { return fail("a gradient needs two colours or more, first to last.") }
            var colours: [String] = []
            for item in ramp {
                switch hex(item.stringValue ?? "?", "a gradient colour") {
                case .failure(let error): return fail(error.message)
                case .success(let colour): colours.append(colour.uppercased())
                }
            }
            setting.gradient = colours
            setting.gradientAngle = args["gradientAngle"]?.doubleValue
        }
        for item in args["emphasis"]?.arrayValue ?? [] {
            let text = item["text"]?.stringValue ?? ""
            guard !text.isEmpty else { return fail("each emphasis needs the words it sets apart.") }
            var colour: String?
            if let word = item["color"]?.stringValue {
                switch hex(word, "the emphasis colour") {
                case .failure(let error): return fail(error.message)
                case .success(let found): colour = found.uppercased()
                }
            }
            let style = TextStyledRun.Style(colorHex: colour, weightValue: weightValue(item["weight"]),
                                            sizeScale: item["scale"]?.doubleValue,
                                            fontName: fontFamily(item["fontName"]?.stringValue))
            guard !style.isEmpty else {
                return fail("say how \"\(text)\" is set apart: a color, weight, scale or fontName.")
            }
            if let words, (words as NSString).range(of: text, options: .caseInsensitive).location == NSNotFound {
                return fail("the words \"\(text)\" are not in \"\(words)\"; emphasis names words of the line.")
            }
            setting.emphasis.append(AgentEmphasis(text: text, style: style))
        }
        switch args["colorFlow"] {
        case nil: break
        case .string("none")?: setting.colorFlow = AgentColorFlow(removes: true)
        case let said?:
            guard said.objectValue != nil else { return fail("colorFlow is an object of behaviour, direction and speed, or none.") }
            var flow = AgentColorFlow()
            if let word = said["behaviour"]?.stringValue {
                guard let behaviour = TextColorFlow.Behaviour(rawValue: word) else {
                    return fail("colorFlow behaviour is \(TextColorFlow.Behaviour.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                flow.behaviour = behaviour
            }
            if let word = said["direction"]?.stringValue {
                guard let direction = TextColorFlow.Direction(rawValue: word) else {
                    return fail("colorFlow direction is \(TextColorFlow.Direction.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                flow.direction = direction
            }
            if let speed = said["speed"] {
                guard let number = speed.doubleValue, number.isFinite else { return fail("colorFlow speed is 1 to 100.") }
                flow.speed = number
            }
            setting.colorFlow = flow
        }
        switch args["reveal"] {
        case nil: break
        case .string("none")?: setting.reveal = AgentTextReveal(removes: true)
        case let reveal?:
            switch textReveal(reveal, tool: tool) {
            case .failure(let error): return .failure(error)
            case .success(let found): setting.reveal = found
            }
        }
        return .success(setting)
    }

    private static func textReveal(_ json: AgentJSON, tool: String) -> Result<AgentTextReveal, AgentToolError> {
        func fail(_ words: String) -> Result<AgentTextReveal, AgentToolError> {
            .failure(AgentToolError("\(tool): \(words)"))
        }
        func ms(_ key: String) -> Int? { json[key]?.doubleValue.map { Int(($0 * 1000).rounded()) } }
        var reveal = AgentTextReveal()
        if let word = json["style"]?.stringValue {
            guard let style = TextRevealStyle(rawValue: word) else {
                return fail("there is no reveal style called \(word); the styles are \(TextRevealStyle.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            reveal.style = style
        }
        reveal.unit = json["unit"]?.stringValue.flatMap(TextRevealUnit.init(rawValue:))
        reveal.staggerMS = ms("staggerSeconds")
        reveal.lengthMS = ms("lengthSeconds")
        reveal.order = json["order"]?.stringValue.flatMap(TextRevealOrder.init(rawValue:))
        reveal.seed = json["seed"]?.intValue.map { UInt32(clamping: $0) }
        reveal.amount = json["amount"]?.doubleValue
        reveal.direction = json["direction"]?.stringValue.flatMap(TitleDirection.init(rawValue:))
        if let word = json["curve"]?.stringValue {
            guard let curve = AgentKeyCurve.curve(named: word) else {
                return fail("there is no curve called \(word); the curves are \(AgentKeyCurve.words).")
            }
            reveal.curve = curve
        }
        switch json["fromWeight"] {
        case nil: break
        case .string("none")?: reveal.clearsFromWeight = true
        case let said?:
            guard let weight = weightValue(said) else {
                return fail("fromWeight is a weight word (\(TextContent.weightWordList.joined(separator: ", "))), 100 to 900, or none.")
            }
            reveal.fromWeight = weight
        }
        reveal.startMS = ms("seconds")
        reveal.landMS = ms("landSeconds")
        if reveal.startMS != nil, reveal.landMS != nil {
            return fail("a reveal starts at seconds or lands at landSeconds, not both.")
        }
        return .success(reveal)
    }
}

extension PhotonzDocument {

    /// Where the clock `layerID`'s keys and reveal are read on starts, and
    /// how a moment of the video reads on it: the layer's own stretch's, or
    /// the nearest stretch holding it, or the video's own.
    public func revealClock(layerID: UUID) -> (startMS: Int, atDocumentMS: (Int) -> Int) {
        var here: UUID? = layerID
        while let id = here, let layer = layer(id: id) {
            if layer.time != nil {
                let timed = layer
                return (motionClockStartMS(layerID: layerID), { timed.motionClockMS(atDocumentTimeMS: $0) })
            }
            here = parentID(of: id)
        }
        return (0, { $0 })
    }

    /// Give a text the reveal an agent asked for, on top of the one it has,
    /// or take it off. False for anything that is not text.
    @discardableResult
    public mutating func applyAgentReveal(_ ask: AgentTextReveal, layerID: UUID) -> Bool {
        guard let layer = layer(id: layerID), let text = layer.text else { return false }
        let clock = revealClock(layerID: layerID)
        var reveal = ask.resolved(for: text.string, existing: text.reveal, clockStartMS: clock.startMS,
                                  clockAtDocumentMS: clock.atDocumentMS)
        // `setTextReveal` starts a first reveal at the clock's start; one
        // told its moment keeps it.
        guard var content = layer.text else { return false }
        if reveal != nil, ask.startMS == nil, ask.landMS == nil, text.reveal == nil {
            reveal?.startMS = clock.startMS
        }
        content.reveal = reveal
        updateLayer(id: layerID) { $0.content = .text(content) }
        return true
    }
}
