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
            && showBackground == nil && sounds == nil && knobs.isEmpty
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

        var doc = self
        doc.restyleTitle(layerID: id) { recipe in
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
            description: "Restyle a title page or name card as the panel's Title section does: its theme (colours), font pair, energy (how fast and springy it comes in), intensity, background, a moving background's knobs, and its whoosh. Give the title's id or any part of it. Every field left out stays. read_document gives each back under the title's title settings. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Leave it out to use the document in front."],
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
            ], required: ["layer"])),
    ]

    static let titleRestyleToolNames: Set<String> = Set(titleRestyleTools.map(\.name))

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
        guard !call.changesNothing else {
            return fail("say theme, fonts, energy, intensity, background, showBackground, sounds or a background knob.")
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
        return read
    }
}
