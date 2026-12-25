import CoreGraphics
import Foundation

// An agent restyles a title the way the panel's Title section does
// (`TitleRestyle.swift`, task `every-reel-feature-photonz-already-has-is-reacha`).
//
// Reel labs 1 to 5 placed titles with add_title and then could not touch
// them: no theme, no font pair, no energy, no moving background, so every
// title page stayed in the style's own colours whatever the reel's brand. The
// panel has had all of it since October; this is a typed way in to the same
// recipe, and read_document hands it back in the same words.

/// A restyle_title call: each field left out stays where it is.
public struct AgentTitleRestyle: Hashable, Sendable {
    public var layer: String
    /// A theme by name or id, `original`, or `recording` for colours taken
    /// from the recording under the title.
    public var theme: String?
    /// A font pair by name or id, or `original`.
    public var fonts: String?
    public var energy: TitleEnergy?
    public var intensity: Double?
    public var background: TitleBackgroundKind?
    public var showBackground: Bool?
    public var sounds: Bool?
    /// The moving background's knobs.
    public var knobs: [LiveKnob.ID: Double]
    /// Which part the in, hold and out below change: its number from 0 or
    /// its name in read_document's parts. Left out, the part `layer` is.
    public var part: String?
    public var partIn: Build?
    public var partHold: Hold?
    public var partOut: Build?

    /// One part's in or out, as the Part section's rows set it. `kind` nil
    /// keeps the kind it has; `removes` takes the in or out away.
    public struct Build: Hashable, Sendable {
        public var kind: TitleBuildKind?
        public var removes = false
        public var lengthMS: Int?
        public var delayMS: Int?
        public var amount: Double?
        public var direction: TitleDirection?
        public var curve: EasingCurve?
        public var unit: TextRevealUnit?
        public var staggerMS: Int?

        public init(kind: TitleBuildKind? = nil, removes: Bool = false, lengthMS: Int? = nil, delayMS: Int? = nil,
                    amount: Double? = nil, direction: TitleDirection? = nil, curve: EasingCurve? = nil,
                    unit: TextRevealUnit? = nil, staggerMS: Int? = nil) {
            self.kind = kind
            self.removes = removes
            self.lengthMS = lengthMS
            self.delayMS = delayMS
            self.amount = amount
            self.direction = direction
            self.curve = curve
            self.unit = unit
            self.staggerMS = staggerMS
        }
    }

    /// What a part does while the title is up.
    public struct Hold: Hashable, Sendable {
        public var kind: TitleHoldKind?
        public var amount: Double?
        public var direction: TitleDirection?

        public init(kind: TitleHoldKind? = nil, amount: Double? = nil, direction: TitleDirection? = nil) {
            self.kind = kind
            self.amount = amount
            self.direction = direction
        }
    }

    var touchesPart: Bool { partIn != nil || partHold != nil || partOut != nil }

    public init(layer: String, theme: String? = nil, fonts: String? = nil, energy: TitleEnergy? = nil,
                intensity: Double? = nil, background: TitleBackgroundKind? = nil, showBackground: Bool? = nil,
                sounds: Bool? = nil, knobs: [LiveKnob.ID: Double] = [:]) {
        self.layer = layer
        self.theme = theme
        self.fonts = fonts
        self.energy = energy
        self.intensity = intensity
        self.background = background
        self.showBackground = showBackground
        self.sounds = sounds
        self.knobs = knobs
    }

    var changesNothing: Bool {
        theme == nil && fonts == nil && energy == nil && intensity == nil && background == nil
            && showBackground == nil && sounds == nil && knobs.isEmpty && !touchesPart
    }

    /// What the Part menu calls each part: what it is for, numbered where
    /// two share a name.
    public static func partNames(_ design: TitleDesign) -> [String] {
        let bases = design.parts.map { $0.name ?? TitlePartTiming.name(of: $0.role) }
        var seen: [String: Int] = [:]
        return bases.map { base in
            seen[base, default: 0] += 1
            return bases.filter { $0 == base }.count > 1 ? "\(base) \(seen[base] ?? 1)" : base
        }
    }

    /// The Part section's rule for a new kind: keep the timing and the way
    /// it moves, and words that came in a piece at a time keep coming in by
    /// that piece.
    static func replaced(_ was: TitleBuild?, with kind: TitleBuildKind, arriving: Bool) -> TitleBuild {
        var fresh = arriving
            ? TitleBuild(kind, delayMS: was?.delayMS ?? 0, lengthMS: was?.lengthMS ?? 600)
            : TitleBuild.off(kind, delayMS: was?.delayMS ?? 0, lengthMS: was?.lengthMS ?? 250)
        fresh.direction = was?.direction ?? (kind == .wipe || kind == .drawOn ? .right : .up)
        if arriving, kind.goesByPiece, let was, was.kind.goesByPiece {
            fresh.unit = was.unit
            fresh.staggerMS = was.staggerMS
        }
        return fresh
    }

    /// `build` with this change laid on it, or why not.
    static func built(_ build: TitleBuild?, _ change: Build, arriving: Bool, isText: Bool) -> Result<TitleBuild?, AgentToolError> {
        let end = arriving ? "partIn" : "partOut"
        if change.removes { return .success(nil) }
        var made = build
        if let kind = change.kind {
            if kind == .countUp, !(arriving && isText) {
                return .failure(AgentToolError("restyle_title: countUp is a way in for words with a number in them."))
            }
            if build?.kind != kind { made = replaced(build, with: kind, arriving: arriving) }
        }
        guard var made else {
            return .failure(AgentToolError("restyle_title: this part has no \(arriving ? "in" : "out") yet; give \(end) a kind."))
        }
        if let ms = change.lengthMS { made.lengthMS = max(1, ms) }
        if let ms = change.delayMS { made.delayMS = max(0, ms) }
        if let amount = change.amount { made.amount = amount }
        if let direction = change.direction { made.direction = direction }
        if let curve = change.curve { made.curve = curve }
        if let unit = change.unit {
            guard arriving, isText else { return .failure(AgentToolError("restyle_title: by is for words coming in.")) }
            made.unit = unit
        }
        if let ms = change.staggerMS { made.staggerMS = max(0, ms) }
        return .success(made)
    }

    /// Whether the theme asked for is the one sampled from the recording.
    public var wantsRecordingTheme: Bool {
        theme.map { Self.key($0) == Self.key(TitleTheme.recordingID) || Self.key($0) == Self.key("From Recording") } ?? false
    }

    /// A name as it is compared: case and spaces do not count.
    static func key(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
    }

    static let themeNames = TitleTheme.curated.map(\.name)
    static let fontNames = TitleFontPair.curated.map(\.name)
    static let knobFields: [(field: String, knob: LiveKnob.ID)] = [
        ("backgroundSpeed", .speed), ("backgroundStrength", .strength), ("backgroundScale", .scale), ("backgroundShape", .shape),
    ]
}

extension PhotonzDocument {

    /// Restyle the title `call.layer` is, or sits in, as the Title section
    /// does, and answer the title's id; or why not, in words. `recording` is
    /// the From Recording theme, which only the app can sample.
    @discardableResult
    public mutating func agentRestyleTitle(_ call: AgentTitleRestyle,
                                           recording: TitleTheme? = nil) -> Result<UUID, AgentToolError> {
        func fail(_ words: String) -> Result<UUID, AgentToolError> { .failure(AgentToolError("restyle_title: \(words)")) }
        guard let said = UUID(uuidString: call.layer), let picked = layer(id: said) else {
            return fail("there is no layer \(call.layer). read_document lists the layer ids.")
        }
        guard let id = titleLayerID(containing: said), let recipe = titleRecipe(layerID: id) else {
            return fail("\(picked.name) is not a title. add_title makes one; read_document marks a title with its title settings.")
        }
        guard layer(id: id)?.isLocked != true else { return fail("\(picked.name) is locked.") }

        var theme: TitleTheme?
        if let name = call.theme {
            if call.wantsRecordingTheme {
                guard let recording else {
                    return fail("there is no recording under the title to take colours from.")
                }
                theme = recording
            } else if AgentTitleRestyle.key(name) == TitleTheme.originalID {
                theme = recipe.originalTheme
            } else if let found = TitleTheme.curated.first(where: {
                AgentTitleRestyle.key($0.name) == AgentTitleRestyle.key(name) || $0.id == AgentTitleRestyle.key(name)
            }) {
                theme = found
            } else {
                return fail("there is no theme called \(name). The themes are original, \(AgentTitleRestyle.themeNames.joined(separator: ", ")) and recording.")
            }
        }
        var fonts: TitleFontPair?
        if let name = call.fonts {
            if AgentTitleRestyle.key(name) == TitleFontPair.originalID {
                fonts = recipe.originalFonts
            } else if let found = TitleFontPair.curated.first(where: {
                AgentTitleRestyle.key($0.name) == AgentTitleRestyle.key(name) || $0.id == AgentTitleRestyle.key(name)
            }) {
                fonts = found
            } else {
                return fail("there is no font pair called \(name). The pairs are original, \(AgentTitleRestyle.fontNames.joined(separator: ", ")).")
            }
        }
        if let kind = call.background {
            let glass = recipe.background == .glass || titleHasPictureUnder(id)
            guard TitleBackgroundKind.offered(glass: glass).contains(kind) || kind == recipe.background else {
                if kind == .glass { return fail("glass needs a picture under the title while it is on screen.") }
                return fail("\(kind.rawValue) is not offered; the backgrounds are \(TitleBackgroundKind.offered(glass: glass).map(\.rawValue).joined(separator: ", ")).")
            }
        }
        if let intensity = call.intensity, !TitleRecipe.intensityRange.contains(intensity) {
            return fail("intensity goes from 0 to 200 percent; 100 is the style's own.")
        }

        var partIndex: Int?
        var partChange: TitlePart?
        if call.touchesPart {
            guard let title = layer(id: id) else { return fail("the title went away.") }
            let names = AgentTitleRestyle.partNames(recipe.design)
            if let said = call.part {
                if let number = Int(said), recipe.design.parts.indices.contains(number) {
                    partIndex = number
                } else {
                    partIndex = names.firstIndex { AgentTitleRestyle.key($0) == AgentTitleRestyle.key(said) }
                        ?? recipe.design.parts.firstIndex { AgentTitleRestyle.key($0.path) == AgentTitleRestyle.key(said) }
                }
                guard partIndex != nil else {
                    return fail("there is no part \(said); the parts are \(names.enumerated().map { "\($0.offset) \($0.element)" }.joined(separator: ", ")).")
                }
            } else if said != id {
                partIndex = recipe.design.parts.firstIndex { TitleDesign.find($0.path, in: title)?.id == said }
            }
            guard let index = partIndex else {
                return fail("say which part: part, a number from 0 or a name: \(names.joined(separator: ", ")).")
            }
            let isText = TitleDesign.find(recipe.design.parts[index].path, in: title)?.text != nil
            var part = recipe.design.parts[index]
            if let change = call.partIn {
                switch AgentTitleRestyle.built(part.in, change, arriving: true, isText: isText) {
                case .failure(let error): return .failure(error)
                case .success(let made): part.in = made
                }
            }
            if let change = call.partOut {
                switch AgentTitleRestyle.built(part.out, change, arriving: false, isText: isText) {
                case .failure(let error): return .failure(error)
                case .success(let made): part.out = made
                }
            }
            if let hold = call.partHold {
                if let kind = hold.kind {
                    part.hold.kind = kind
                    if part.hold.amount == 0, kind != .blink { part.hold.amount = kind == .drift ? 16 : 3 }
                }
                if let amount = hold.amount { part.hold.amount = amount }
                if let direction = hold.direction { part.hold.direction = direction }
            }
            partIndex = index
            partChange = part
        }

        var doc = self
        doc.restyleTitle(layerID: id) { recipe in
            if let index = partIndex, let part = partChange, recipe.design.parts.indices.contains(index) {
                recipe.design.parts[index] = part
            }
            if let theme { recipe.theme = theme }
            if let fonts { recipe.fonts = fonts }
            if let energy = call.energy { recipe.energy = energy }
            if let intensity = call.intensity { recipe.intensity = intensity }
            if let kind = call.background {
                recipe.background = kind
                recipe.showsBackground = true
            }
            if let shown = call.showBackground { recipe.showsBackground = shown }
        }
        if !call.knobs.isEmpty {
            guard doc.titleLiveBackdrop(layerID: id) != nil else {
                return fail("the background is still; the knobs turn a moving one (background aurora, lightRays and the others).")
            }
            for (knob, value) in call.knobs.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                doc.setTitleLiveKnob(layerID: id, knob, to: value)
            }
        }
        if let sounds = call.sounds { doc.setTitleSounds(layerID: id, on: sounds) }
        self = doc
        return .success(id)
    }
}

extension AgentTools {

    static let titleRestyleTools: [AgentTool] = [
        AgentTool(
            name: "restyle_title",
            description: "Restyle a title as the panel's Title and Part sections do: its theme (colours), font pair, energy, intensity, background, a moving background's knobs, its whoosh, and how one part comes in, holds and goes off. Give the title's id or any part of it. Every field left out stays. read_document gives each back under the title's title settings. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The title's id from add_title or read_document, or any part inside it."],
                "theme": ["type": "string", "description": .string("The colours: original (the style's own), \(AgentTitleRestyle.themeNames.joined(separator: ", ")), or recording (taken from the recording under the title).")],
                "fonts": ["type": "string", "description": .string("The font pair: original, \(TitleFontPair.curated.map { "\($0.name) (\($0.display) over \($0.text))" }.joined(separator: ", ")).")],
                "energy": ["type": "string", "enum": .array(TitleEnergy.allCases.map { .string($0.rawValue) }),
                           "description": "calm is slower and settles softly, punchy is quicker with more overshoot and motion blur."],
                "intensity": ["type": "number", "minimum": 0, "maximum": 200,
                              "description": "How far each part travels, scales and blurs on its way in, in percent; 100 is the style's own."],
                "background": ["type": "string", "enum": .array(TitleBackgroundKind.offered(glass: true).map { .string($0.rawValue) }),
                               "description": .string("What is behind the words: solid, gradient, glass (frosted, over a picture only), or a moving look: \(LiveLook.allCases.map(\.rawValue).joined(separator: ", ")). Shows the background.")],
                "showBackground": ["type": "boolean", "description": "false takes the background away, leaving the words over whatever is under them."],
                "sounds": ["type": "boolean", "description": "true puts the title's whoosh and ticks under it as a sound clip; false takes them off."],
                "backgroundSpeed": ["type": "number", "minimum": 0, "maximum": 300, "description": "A moving background: how fast it moves, in percent."],
                "backgroundStrength": ["type": "number", "minimum": 0, "maximum": 200, "description": "A moving background: how bright and busy, in percent."],
                "backgroundScale": ["type": "number", "minimum": 25, "maximum": 400, "description": "A moving background: how big its shapes are, in percent."],
                "backgroundShape": ["type": "number", "minimum": 0, "maximum": 100,
                                    "description": .string("A moving background's own knob, 0 to 100: \(LiveLook.allCases.map { "\($0.rawValue) \($0.shapeKnob)" }.joined(separator: ", ")).")],
                "part": ["anyOf": [["type": "string"], ["type": "integer", "minimum": 0]], "description": "Which part partIn, partHold and partOut change: its number from 0 or its name in read_document's parts (Headline, Subtitle). Left out, the part layer names."],
                "partIn": buildProperty("How the part comes in. kind none takes it away."),
                "partHold": ["type": "object", "description": "What the part does while the title is up.", "properties": [
                    "kind": ["type": "string", "enum": .array(TitleHoldKind.allCases.map { .string($0.rawValue) }),
                             "description": "drift travels slowly, push grows slowly (a Ken Burns push), blink goes on and off like a cursor."],
                    "amount": ["type": "number", "description": "drift: how far in points; push: how much it grows in percent."],
                    "direction": ["type": "string", "enum": .array(TitleDirection.allCases.map { .string($0.rawValue) }), "description": "Which way it drifts."],
                ], "additionalProperties": false],
                "partOut": buildProperty("How the part goes off. kind none takes it away."),
            ], required: ["layer"])),
    ]

    static let titleRestyleToolNames: Set<String> = Set(titleRestyleTools.map(\.name))

    static func buildProperty(_ words: String) -> AgentJSON {
        ["type": "object", "description": .string(words), "properties": [
            "kind": ["type": "string", "enum": .array((["none"] + TitleBuildKind.allCases.map(\.rawValue)).map { .string($0) }),
                     "description": "fade, rise (travels in), blurIn, scaleFrom, wipe, springPop, drawOn (a line draws itself), frost (glass), maskReveal (words slide up from behind their baseline), trackIn (letters close up), typewriter, swingIn, flipUp, flyInFromDepth, tiltSettle, countUp (a number counts up; in only)."],
            "lengthSeconds": ["type": "number", "minimum": .number(0.001), "maximum": 5, "description": "How long it takes."],
            "delaySeconds": ["type": "number", "minimum": 0, "maximum": 5, "description": "In: how long after the title starts it begins. Out: how long before the title ends it is gone."],
            "amount": ["type": "number", "description": "rise: distance in points; blurIn: blur; scaleFrom and springPop: size in percent; trackIn: spread in percent; swingIn, flipUp, tiltSettle: angle; flyInFromDepth: depth."],
            "direction": ["type": "string", "enum": .array(TitleDirection.allCases.map { .string($0.rawValue) }), "description": "rise, wipe, drawOn, maskReveal, swingIn, flipUp and flyInFromDepth: which way."],
            "curve": ["type": "string", "description": .string("The curve it moves on: \(AgentKeyCurve.words).")],
            "by": ["type": "string", "enum": .array(TextRevealUnit.allCases.map { .string($0.rawValue) }), "description": "Words coming in: whole, or a line, word or letter at a time."],
            "staggerSeconds": ["type": "number", "minimum": 0, "maximum": 1, "description": "Words coming in by a piece: how long after one starts the next does."],
        ], "additionalProperties": false]
    }

    static func build(_ json: AgentJSON?, _ field: String) -> Result<AgentTitleRestyle.Build?, AgentToolError> {
        guard let json else { return .success(nil) }
        func fail(_ words: String) -> Result<AgentTitleRestyle.Build?, AgentToolError> { .failure(AgentToolError("restyle_title: \(field) \(words)")) }
        func ms(_ key: String) -> Int? { json[key]?.doubleValue.map { Int(($0 * 1000).rounded()) } }
        var build = AgentTitleRestyle.Build(lengthMS: ms("lengthSeconds"), delayMS: ms("delaySeconds"),
                                            amount: json["amount"]?.doubleValue, staggerMS: ms("staggerSeconds"))
        if let word = json["kind"]?.stringValue {
            if word.lowercased() == "none" { build.removes = true }
            else if let kind = TitleBuildKind.allCases.first(where: { AgentTitleRestyle.key($0.rawValue) == AgentTitleRestyle.key(word) }) { build.kind = kind }
            else { return fail("kind \(word) is not one; the kinds are none, \(TitleBuildKind.allCases.map(\.rawValue).joined(separator: ", ")).") }
        }
        if let word = json["direction"]?.stringValue {
            guard let direction = TitleDirection(rawValue: word.lowercased()) else { return fail("direction is up, down, left or right.") }
            build.direction = direction
        }
        if let word = json["curve"]?.stringValue {
            guard let curve = AgentKeyCurve.curve(named: word) else { return fail("curve \(word) is not one; the curves are \(AgentKeyCurve.words).") }
            build.curve = curve
        }
        if let word = json["by"]?.stringValue {
            guard let unit = TextRevealUnit(rawValue: word.lowercased()) else { return fail("by is whole, line, word or letter.") }
            build.unit = unit
        }
        return .success(build)
    }

    static func titleRestyleRequest(_ name: String, _ args: [String: AgentJSON],
                                    document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let layer = args["layer"]?.stringValue else { return fail("say which title: layer.") }
        var call = AgentTitleRestyle(layer: layer, theme: args["theme"]?.stringValue, fonts: args["fonts"]?.stringValue,
                                     intensity: args["intensity"]?.doubleValue, showBackground: args["showBackground"]?.boolValue,
                                     sounds: args["sounds"]?.boolValue)
        if let word = args["energy"]?.stringValue {
            guard let energy = TitleEnergy(rawValue: word.lowercased()) else { return fail("energy is calm, normal or punchy.") }
            call.energy = energy
        }
        if let word = args["background"]?.stringValue {
            guard let kind = TitleBackgroundKind.allCases.first(where: { AgentTitleRestyle.key($0.rawValue) == AgentTitleRestyle.key(word) }) else {
                return fail("there is no background called \(word). The backgrounds are \(TitleBackgroundKind.offered(glass: true).map(\.rawValue).joined(separator: ", ")).")
            }
            call.background = kind
        }
        for (field, knob) in AgentTitleRestyle.knobFields {
            if let value = args[field]?.doubleValue { call.knobs[knob] = value }
        }
        call.part = args["part"]?.stringValue ?? args["part"]?.intValue.map(String.init)
        switch (build(args["partIn"], "partIn"), build(args["partOut"], "partOut")) {
        case (.failure(let error), _), (_, .failure(let error)): return .failure(error)
        case (.success(let partIn), .success(let partOut)):
            call.partIn = partIn
            call.partOut = partOut
        }
        if let hold = args["partHold"] {
            var made = AgentTitleRestyle.Hold(amount: hold["amount"]?.doubleValue)
            if let word = hold["kind"]?.stringValue {
                guard let kind = TitleHoldKind(rawValue: word.lowercased()) else { return fail("partHold kind is none, drift, push or blink.") }
                made.kind = kind
            }
            if let word = hold["direction"]?.stringValue {
                guard let direction = TitleDirection(rawValue: word.lowercased()) else { return fail("partHold direction is up, down, left or right.") }
                made.direction = direction
            }
            call.partHold = made
        }
        guard !call.changesNothing else {
            return fail("say theme, fonts, energy, intensity, background, showBackground, sounds, a background knob, partIn, partHold or partOut.")
        }
        return .success(.restyleTitle(document: document, call: call))
    }
}

// MARK: - Read back

extension AgentDocumentRead {

    /// A title's knobs, in restyle_title's words. Only what a title has.
    public struct TitleRead: Codable, Hashable, Sendable {
        public var theme: String
        public var fonts: String
        public var energy: String
        public var intensity: Double
        public var background: String?
        /// false when its background is taken away.
        public var showBackground: Bool?
        public var sounds: Bool?
        public var backgroundSpeed: Double?
        public var backgroundStrength: Double?
        public var backgroundScale: Double?
        public var backgroundShape: Double?
        /// What a moving background's own knob does for this look.
        public var backgroundShapeName: String?
        /// Each part, its number the one restyle_title's part takes.
        public var parts: [PartRead]?
    }

    /// One part of a title: how it comes in, holds and goes off.
    public struct PartRead: Codable, Hashable, Sendable {
        public var part: Int
        public var name: String
        public var `in`: BuildRead?
        public var hold: HoldRead?
        public var out: BuildRead?
    }

    public struct BuildRead: Codable, Hashable, Sendable {
        public var kind: String
        public var lengthSeconds: Double
        public var delaySeconds: Double?
        public var amount: Double?
        public var direction: String?
        public var curve: String
        public var by: String?
        public var staggerSeconds: Double?

        init(_ build: TitleBuild) {
            kind = build.kind.rawValue
            lengthSeconds = AgentDocumentRead.seconds(build.lengthMS)
            delaySeconds = build.delayMS > 0 ? AgentDocumentRead.seconds(build.delayMS) : nil
            amount = TitleBuildKind.takesAmount(build.kind) ? AgentDocumentRead.tidy(build.amount) : nil
            direction = TitleBuildKind.takesDirection(build.kind) ? build.direction.rawValue : nil
            curve = AgentKeyCurve.word(build.curve)
            by = build.unit?.rawValue
            staggerSeconds = build.staggerMS.map(AgentDocumentRead.seconds)
        }
    }

    public struct HoldRead: Codable, Hashable, Sendable {
        public var kind: String
        public var amount: Double?
        public var direction: String?
    }

    public static func title(of layer: PhotonzCore.Layer, in document: PhotonzDocument) -> TitleRead? {
        guard let recipe = layer.group?.titleRecipe else { return nil }
        var read = TitleRead(theme: recipe.theme.name, fonts: recipe.fonts.name, energy: recipe.energy.rawValue,
                             intensity: tidy(recipe.intensity), background: recipe.background?.rawValue,
                             showBackground: recipe.showsBackground ? nil : false,
                             sounds: recipe.playsSounds ? true : nil)
        if recipe.showsBackground, let live = document.titleLiveBackdrop(layerID: layer.id) {
            read.backgroundSpeed = tidy(live.speed)
            read.backgroundStrength = tidy(live.strength)
            read.backgroundScale = tidy(live.scale)
            read.backgroundShape = tidy(live.shape)
            read.backgroundShapeName = live.look.shapeKnob
        }
        let names = AgentTitleRestyle.partNames(recipe.design)
        let parts = recipe.design.parts.enumerated().map { index, part in
            PartRead(part: index, name: names[index], in: part.in.map(BuildRead.init),
                     hold: part.hold.kind == .none ? nil : HoldRead(
                        kind: part.hold.kind.rawValue,
                        amount: part.hold.kind == .blink ? nil : tidy(part.hold.amount),
                        direction: part.hold.kind == .drift ? part.hold.direction.rawValue : nil),
                     out: part.out.map(BuildRead.init))
        }
        read.parts = parts.isEmpty ? nil : parts
        return read
    }
}

extension TitleBuildKind {
    /// Whether words coming in this way can come a line, word or letter at a
    /// time: the Part section's By row.
    public var goesByPiece: Bool {
        switch self {
        case .fade, .rise, .blurIn, .maskReveal, .trackIn, .typewriter: true
        case .swingIn, .flipUp, .flyInFromDepth, .tiltSettle: true
        case .scaleFrom, .wipe, .springPop, .drawOn, .frost, .countUp: false
        }
    }
}

extension TitleBuildKind {
    /// Whether the Part section shows an amount for this kind.
    static func takesAmount(_ kind: TitleBuildKind) -> Bool {
        switch kind {
        case .rise, .blurIn, .scaleFrom, .springPop, .trackIn, .swingIn, .flipUp, .tiltSettle, .flyInFromDepth: true
        case .fade, .wipe, .drawOn, .frost, .maskReveal, .typewriter, .countUp: false
        }
    }

    /// Whether the Part section shows a direction for this kind.
    static func takesDirection(_ kind: TitleBuildKind) -> Bool {
        kind == .rise || kind == .wipe || kind == .drawOn || kind == .maskReveal
            || kind == .swingIn || kind == .flipUp || kind == .flyInFromDepth
    }
}
