import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// An agent restyles a title the way the panel's Title section does
/// (`AgentTitleRestyle.swift`, task `every-reel-feature-photonz-already-has-is-reacha`):
/// its theme, font pair, energy, intensity, background and the moving look's
/// knobs, and its whoosh. read_document reads every one of them back, and a
/// colour grade's five values with it.
@Suite("Agent title restyle, captions look and grade read-back")
struct AgentTitleRestyleTests {

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0, canUndo: false, canRedo: false)

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    static func placed(_ preset: BuiltInTitle = .launch) throws -> (PhotonzDocument, UUID) {
        try TitleRestyleTests.placed(preset)
    }

    // MARK: Asking

    @Test("restyle_title takes every knob of the Title section, and refuses an empty change")
    func asked() throws {
        guard case .restyleTitle(_, let call) = try Self.request("restyle_title", #"""
            {"layer": "T", "theme": "Aurora", "fonts": "Editorial", "energy": "punchy", "intensity": 140,
             "background": "lightRays", "showBackground": true, "sounds": true,
             "backgroundSpeed": 160, "backgroundStrength": 120, "backgroundScale": 80, "backgroundShape": 30}
            """#).get() else { Issue.record("not restyle_title"); return }
        #expect(call.theme == "Aurora" && call.fonts == "Editorial")
        #expect(call.energy == .punchy && call.intensity == 140)
        #expect(call.background == .lightRays && call.showBackground == true && call.sounds == true)
        #expect(call.knobs == [.speed: 160, .strength: 120, .scale: 80, .shape: 30])
        #expect(try Self.refusal("restyle_title", #"{"layer": "T"}"#)?.contains("say theme") == true)
        #expect(try Self.refusal("restyle_title", #"{"layer": "T", "energy": "wild"}"#)?.contains("punchy") == true)
        #expect(try Self.refusal("restyle_title", #"{"layer": "T", "background": "lava"}"#)?.contains("aurora") == true)
        #expect(try Self.refusal("restyle_title", #"{"theme": "Ink"}"#) != nil, "it needs the title")
    }

    @Test("Every theme, font pair and background is named in the tool itself")
    func discoverable() throws {
        let tool = try #require(AgentTools.all.first { $0.name == "restyle_title" })
        let words = String(decoding: try JSONEncoder().encode(tool.inputSchema), as: UTF8.self)
        for theme in TitleTheme.curated { #expect(words.contains(theme.name), "\(theme.name)") }
        for pair in TitleFontPair.curated { #expect(words.contains(pair.name), "\(pair.name)") }
        for kind in TitleBackgroundKind.offered(glass: true) { #expect(words.contains(kind.rawValue), "\(kind)") }
    }

    // MARK: Doing

    @Test("A theme, a font pair, an energy and an intensity restyle the title as the panel does")
    func knobs() throws {
        var (doc, id) = try Self.placed()
        var panel = doc
        let aurora = try #require(TitleTheme.curated.first { $0.id == "aurora" })
        let editorial = try #require(TitleFontPair.curated.first { $0.id == "editorial" })
        panel.restyleTitle(layerID: id) {
            $0.theme = aurora
            $0.fonts = editorial
            $0.energy = .punchy
            $0.intensity = 150
        }
        let call = AgentTitleRestyle(layer: id.uuidString, theme: "aurora", fonts: "EDITORIAL", energy: .punchy, intensity: 150)
        let done = try doc.agentRestyleTitle(call).get()
        #expect(done == id)
        let recipe = try #require(doc.titleRecipe(layerID: id))
        #expect(recipe.theme == aurora && recipe.fonts == editorial && recipe.energy == .punchy && recipe.intensity == 150)
        #expect(try TitleRestyleTests.same(doc.layer(id: id), panel.layer(id: id)), "the same title the panel would make")
    }

    @Test("A part of a title reaches its title, and original puts the preset's own look back")
    func partAndOriginal() throws {
        var (doc, id) = try Self.placed()
        let original = try #require(doc.titleRecipe(layerID: id)?.originalTheme)
        let part = try #require(doc.layer(id: id)?.group?.children.first)
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: part.id.uuidString, theme: "Paper")).get()
        #expect(doc.titleRecipe(layerID: id)?.theme.id == "paper")
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, theme: "original")).get()
        #expect(doc.titleRecipe(layerID: id)?.theme == original)
    }

    @Test("A name it has not got is refused with the names it has")
    func refusals() throws {
        var (doc, id) = try Self.placed()
        guard case .failure(let theme) = doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, theme: "Lava"))
        else { Issue.record("took a theme that is not there"); return }
        #expect(theme.message.contains("Night") && theme.message.contains("Daylight"))
        guard case .failure(let fonts) = doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, fonts: "Comic"))
        else { Issue.record("took fonts that are not there"); return }
        #expect(fonts.message.contains("Swiss"))
        guard case .failure(let recording) = doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, theme: "recording"))
        else { Issue.record("took a recording theme with no frame"); return }
        #expect(recording.message.contains("recording"))
        let clip = try #require(doc.layers.first { $0.name == "Recording" })
        guard case .failure(let notTitle) = doc.agentRestyleTitle(AgentTitleRestyle(layer: clip.id.uuidString, energy: .calm))
        else { Issue.record("restyled a recording"); return }
        #expect(notTitle.message.contains("not a title"))
    }

    @Test("A moving background and its knobs, then a still one; knobs on a still background are refused")
    func background() throws {
        var (doc, id) = try Self.placed()
        let call = AgentTitleRestyle(layer: id.uuidString, background: .lightRays,
                                     knobs: [.speed: 180, .strength: 130, .scale: 60, .shape: 25])
        _ = try doc.agentRestyleTitle(call).get()
        let live = try #require(doc.titleLiveBackdrop(layerID: id))
        #expect(live.look == .lightRays && live.speed == 180 && live.strength == 130 && live.scale == 60 && live.shape == 25)
        #expect(doc.titleRecipe(layerID: id)?.showsBackground == true)

        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, background: .solid)).get()
        #expect(doc.titleLiveBackdrop(layerID: id) == nil)
        guard case .failure(let still) = doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, knobs: [.speed: 50]))
        else { Issue.record("turned a knob on a still background"); return }
        #expect(still.message.contains("moving"))

        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, showBackground: false)).get()
        #expect(doc.titleRecipe(layerID: id)?.showsBackground == false)
    }

    @Test("A recording's colours come in as the From Recording theme the app samples")
    func fromRecording() throws {
        var (doc, id) = try Self.placed()
        let sampled = TitleTheme.sampled(from: [RGBA(r: 0.9, g: 0.2, b: 0.1)])
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, theme: "From Recording"), recording: sampled).get()
        #expect(doc.titleRecipe(layerID: id)?.theme == sampled)
    }

    @Test("Sounds go on and off as the panel's switch does")
    func sounds() throws {
        var (doc, id) = try Self.placed()
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, sounds: true)).get()
        #expect(doc.titleRecipe(layerID: id)?.playsSounds == true)
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, sounds: false)).get()
        #expect(doc.titleRecipe(layerID: id)?.playsSounds == false)
    }

    // MARK: Reading back

    @Test("read_document gives a title's theme, fonts, energy, intensity, background and knobs in restyle_title's words")
    func readBack() throws {
        var (doc, id) = try Self.placed()
        _ = try doc.agentRestyleTitle(AgentTitleRestyle(layer: id.uuidString, theme: "Forest", fonts: "Swiss",
                                                        energy: .calm, intensity: 80, background: .aurora,
                                                        knobs: [.speed: 40])).get()
        let node = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first { $0.id == id.uuidString })
        let read = try #require(node.title)
        #expect(read.theme == "Forest" && read.fonts == "Swiss" && read.energy == "calm" && read.intensity == 80)
        #expect(read.background == "aurora" && read.showBackground == nil)
        #expect(read.backgroundSpeed == 40)
        #expect(read.backgroundShapeName == LiveLook.aurora.shapeKnob)
    }

    @Test("A colour grade's five values are read back in set_keys' words")
    func gradeReadBack() throws {
        var layer = Layer(name: "Shot", content: .text(TextContent(string: "x")), frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        layer.style.effects = [.colorGrade(ColorGradeEffect(temperature: 30, tint: -5, exposure: 0.5, contrast: 15, saturation: 120))]
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 100, height: 100), lengthMS: 5000)
        doc.addLayer(layer)
        let node = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first { $0.id == layer.id.uuidString })
        let grade = try #require(node.effectSettings?.first)
        #expect(grade.kind == "colorGrade")
        #expect(grade.gradeTemperature == 30 && grade.gradeTint == -5 && grade.gradeExposure == 0.5)
        #expect(grade.gradeContrast == 15 && grade.gradeSaturation == 120)
    }

    // MARK: Captions' look

    static func captioned() -> PhotonzDocument {
        let size = CGSize(width: 1920, height: 1080)
        var doc = PhotonzDocument(canvasSize: size)
        var clip = Layer(name: "Clip", content: .text(TextContent(string: "picture")), frame: CGRect(origin: .zero, size: size))
        clip.time = LayerTime(inMS: 0, outMS: 6_000)
        doc.addLayer(clip)
        doc.landCaptions(CaptionCues.cues(from: [
            TranscribedWord("Capture", startMS: 200, endMS: 700, confidence: 0.9),
            TranscribedWord("the", startMS: 700, endMS: 900, confidence: 0.9),
            TranscribedWord("screen.", startMS: 900, endMS: 1_500, confidence: 0.9),
        ]), look: nil)
        return doc
    }

    @Test("set_captions takes a style and each row of the Captions and Text sections")
    func captionsAsked() throws {
        guard case .setCaptions(_, let call) = try Self.request("set_captions", #"""
            {"style": "boldPop", "show": "oneWord", "lines": 2, "said": "lit", "coming": "hidden",
             "wordColor": "#FFD60A", "wordPill": "none", "wordShadow": true, "wordScale": 1.3, "animation": "growBounce",
             "speedSeconds": 0.2, "font": "Avenir Next", "size": 64, "weight": "bold", "color": "#FFFFFF",
             "background": "#000000AA", "glow": "none", "stroke": "#000000", "shadow": "deep", "align": "left"}
            """#).get() else { Issue.record("not set_captions"); return }
        #expect(call.style == .boldPop)
        #expect(call.values[.show] == .grouping(.oneWord) && call.values[.lines] == .count(2))
        #expect(call.values[.said] == .shade(.lit) && call.values[.coming] == .shade(.hidden))
        #expect(call.values[.wordColour] == .colour("#FFD60A") && call.values[.wordPill] == .colour(nil))
        #expect(call.values[.wordShadow] == .on(true) && call.values[.wordScale] == .amount(1.3))
        #expect(call.values[.animation] == .motion(.growBounce) && call.values[.speed] == .ms(200))
        #expect(call.values[.font] == .font("Avenir Next") && call.values[.size] == .size(64) && call.values[.weight] == .weight(.bold))
        #expect(call.values[.textColour] == .colour("#FFFFFF") && call.values[.background] == .colour("#000000AA"))
        #expect(call.values[.shadow] == .shadow(.deep) && call.values[.align] == .align(.left))
        #expect(try Self.refusal("set_captions", #"{}"#)?.contains("say style") == true)
        #expect(try Self.refusal("set_captions", #"{"color": "none"}"#)?.contains("always") == true, "the words always have an ink")
        #expect(try Self.refusal("set_captions", #"{"said": "hidden"}"#)?.contains("lit") == true)
    }

    @Test("set_captions dresses the Captions layer as the panel does, and read_document reads it back")
    func captionsLook() throws {
        var doc = Self.captioned()
        let layer = try #require(doc.captionsLayers.first)
        var call = AgentCaptionsLook(layer: nil, style: .karaoke)
        call.values[.textColour] = .colour("#FFEEDD")
        call.values[.size] = .size(60)
        let done = try doc.agentSetCaptions(call).get()
        #expect(done == layer.id)
        var panel = CaptionLook.preset(.karaoke)
        panel.fontName = CaptionLook.standard.fontName
        panel.fontSize = CaptionLook.standard.fontSize
        CaptionLookControl.textColour.set(.colour("#FFEEDD"), in: &panel)
        CaptionLookControl.size.set(.size(60), in: &panel)
        #expect(doc.layer(id: layer.id)?.captionsLook == panel, "a style keeps the font, as the panel's tile does")

        let node = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first { $0.id == layer.id.uuidString })
        let read = try #require(node.captions)
        #expect(read.style == "karaoke" && read.color == "#FFEEDD" && read.size == 60)
        #expect(read.show == panel.show.rawValue && read.animation == panel.word.motion.rawValue)

        let cue = try #require(doc.layer(id: layer.id)?.children.first)
        _ = try doc.agentSetCaptions(AgentCaptionsLook(layer: cue.id.uuidString, values: [.align: .align(.right)])).get()
        #expect(doc.layer(id: layer.id)?.captionsLook?.alignment == .right, "a cue reaches the layer it sits in")
    }

    @Test("set_captions with no captions yet sets the look the next captions come out in")
    func captionsAhead() throws {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 100, height: 100), lengthMS: 5000)
        let done = try doc.agentSetCaptions(AgentCaptionsLook(layer: nil, style: .neon)).get()
        #expect(done == nil)
        #expect(doc.captionLook?.preset == .neon)
        let picture = Layer(name: "x", content: .text(TextContent(string: "x")), frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        doc.addLayer(picture)
        guard case .failure(let wrong) = doc.agentSetCaptions(AgentCaptionsLook(layer: picture.id.uuidString, style: .neon))
        else { Issue.record("dressed a text layer as captions"); return }
        #expect(wrong.message.contains("not captions"))
    }

    @Test("restyle_title and set_captions are offered over the channel")
    func offered() {
        #expect(AgentTools.all.map(\.name).contains("restyle_title"))
        #expect(AgentTools.all.map(\.name).contains("set_captions"))
    }
}
