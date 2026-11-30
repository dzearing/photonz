import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Kinetic type that hits (task `kinetic-type-that-hits-letters-words-and-lines-a`,
/// `KineticType.swift`).
///
/// Written before the model. A commercial's headline is set, not captioned:
/// a black weight the four named weights cannot reach, one word in its own
/// colour, weight or size, tracking and line height chosen, a gradient through
/// the letters, and words that come in a piece at a time landing on a beat.
/// All of it on one text layer, and all of it reachable by an agent through
/// add_text and set_layer.
@Suite("Kinetic type: set like a commercial, reachable by an agent")
struct KineticTypeTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    static func addText(_ json: String) throws -> AgentText? {
        guard case .addText(_, let text) = try request("add_text", json).get() else { return nil }
        return text
    }

    // MARK: Weights past bold

    @Test("Weights are the CSS scale, and the four named weights sit where CSS puts them")
    func namedWeightsOnTheCSSScale() {
        #expect(TextWeight.regular.cssValue == 400)
        #expect(TextWeight.medium.cssValue == 500)
        #expect(TextWeight.semibold.cssValue == 600)
        #expect(TextWeight.bold.cssValue == 700)
        var text = TextContent(string: "Go", weight: .bold)
        #expect(text.resolvedWeightValue == 700, "a text with no number set is as heavy as its named weight")
        text.weightValue = 900
        #expect(text.resolvedWeightValue == 900)
    }

    @Test("A weight word an editor uses names its number, and a number is clamped to 100 to 900")
    func weightWords() {
        #expect(TextContent.weightValue(named: "black") == 900)
        #expect(TextContent.weightValue(named: "Heavy") == 800)
        #expect(TextContent.weightValue(named: "extrabold") == 800)
        #expect(TextContent.weightValue(named: "light") == 300)
        #expect(TextContent.weightValue(named: "thin") == 100)
        #expect(TextContent.weightValue(named: "semibold") == 600)
        #expect(TextContent.weightValue(named: "wobbly") == nil)
        #expect(TextContent.clampedWeight(1200) == 900)
        #expect(TextContent.clampedWeight(20) == 100)
    }

    @Test("Setting a number keeps the named weight beside it the nearest one, so the panel still reads sensibly")
    func numberKeepsNamedWeightNear() {
        var text = TextContent(string: "Go")
        text.setWeight(value: 900)
        #expect(text.weight == .bold)
        #expect(text.weightValue == 900)
        text.setWeight(value: 300)
        #expect(text.weight == .regular)
        text.setWeight(value: 600)
        #expect(text.weight == .semibold)
        #expect(text.weightValue == nil, "a number a named weight already is stays the named weight alone")
    }

    // MARK: One word set apart

    @Test("Emphasis finds the words and gives them their own colour, weight and size, the rest untouched")
    func emphasisMakesARun() throws {
        let text = TextContent(string: "Numbers to knowledge.", fontSize: 100, colorHex: "#FFFFFF")
        let set = try #require(text.emphasising("knowledge", style: TextStyledRun.Style(colorHex: "#FFB000", weightValue: 900, sizeScale: 1.4)))
        let run = try #require(set.runs?.first)
        #expect(run.location == 11 && run.length == 9)
        #expect(run.colorHex == "#FFB000" && run.weightValue == 900 && run.sizeScale == 1.4)
        #expect(set.colorHex == "#FFFFFF", "the rest of the line keeps its own colour")
    }

    @Test("Emphasis matches case only when it has to, and a phrase that is not there is nil")
    func emphasisMatching() throws {
        let text = TextContent(string: "Your inbox, in a nutshell.")
        let found = try #require(text.emphasising("Nutshell", style: TextStyledRun.Style(colorHex: "#FF0000")))
        #expect(found.runs?.first?.location == 17)
        #expect(text.emphasising("teacup", style: TextStyledRun.Style(colorHex: "#FF0000")) == nil)
    }

    @Test("Runs that no longer fit the words are cut back to them, never past the end")
    func runsClampToTheWords() {
        var text = TextContent(string: "Short")
        text.runs = [TextStyledRun(location: 3, length: 10, style: .init(colorHex: "#FF0000")),
                     TextStyledRun(location: 9, length: 2, style: .init(colorHex: "#00FF00"))]
        let fitting = text.runsFittingTheWords
        #expect(fitting.count == 1)
        #expect(fitting.first?.location == 3 && fitting.first?.length == 2)
    }

    @Test("Runs survive saving and opening, and text from before runs opens with none")
    func runsAreSaved() throws {
        var text = TextContent(string: "Finished work.", fontSize: 120, colorHex: "#FFFFFF", weight: .bold)
        text.weightValue = 900
        text.runs = [TextStyledRun(location: 9, length: 4, style: .init(colorHex: "#7CF", weightValue: 300, sizeScale: 1.2, fontName: "New York"))]
        let data = try JSONEncoder().encode(text)
        let back = try JSONDecoder().decode(TextContent.self, from: data)
        #expect(back == text)
        let old = ##"{"string":"Hi","fontName":"SF Pro","fontSize":24,"colorHex":"#FFFFFF"}"##
        let opened = try JSONDecoder().decode(TextContent.self, from: Data(old.utf8))
        #expect(opened.runs == nil && opened.weightValue == nil)
    }

    @Test("Picking a named weight or one colour in the panel wins over a number and a word's own colour")
    func panelPicksWin() throws {
        var text = TextContent(string: "Fast work", colorHex: "#FFFFFF", weight: .bold)
        text.weightValue = 900
        text.runs = [TextStyledRun(location: 5, length: 4, style: .init(colorHex: "#FF0000", sizeScale: 1.2)),
                     TextStyledRun(location: 0, length: 4, style: .init(colorHex: "#00FF00"))]
        let layer = Layer(name: "Line", content: .text(text), frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        let regular = try #require(TextBuilder.restyled(layer: layer, weight: .regular).text)
        #expect(regular.resolvedWeightValue == 400)
        let painted = try #require(TextBuilder.restyled(layer: layer, colorHex: "#000000").text)
        #expect(painted.runs?.count == 1, "a run that only coloured goes; one that also grew keeps its size")
        #expect(painted.runs?.first?.colorHex == nil && painted.runs?.first?.sizeScale == 1.2)
    }

    // MARK: add_text, the way an agent sets type

    @Test("add_text takes a weight word past bold, or a number")
    func addTextWeights() throws {
        let black = try #require(try Self.addText(#"{"text": "Go", "x": 0, "y": 0, "weight": "black"}"#))
        #expect(black.content.resolvedWeightValue == 900)
        #expect(black.content.weight == .bold)
        let number = try #require(try Self.addText(#"{"text": "Go", "x": 0, "y": 0, "weight": 250}"#))
        #expect(number.content.resolvedWeightValue == 250)
        let named = try #require(try Self.addText(#"{"text": "Go", "x": 0, "y": 0, "weight": "semibold"}"#))
        #expect(named.content.weight == .semibold && named.content.weightValue == nil)
        #expect(try Self.refusal("add_text", #"{"text": "Go", "x": 0, "y": 0, "weight": "wobbly"}"#) != nil)
    }

    @Test("add_text takes tracking, line height and a gradient through the letters")
    func addTextSetting() throws {
        let text = try #require(try Self.addText(##"""
            {"text": "Every memory.", "x": 0, "y": 0, "fontSize": 140, "tracking": -0.03, "lineHeight": 0.95,
             "gradient": ["#FF5F6D", "#FFC371"], "gradientAngle": 90}
            """##))
        let content = text.content
        #expect(content.tracking == -0.03)
        #expect(content.lineHeight == 0.95)
        let ramp = try #require(content.fillPaint, "the ramp is the letters' fill")
        #expect(ramp.orderedStops.map(\.hex) == ["#FF5F6D", "#FFC371"])
        #expect(ramp.angle == 90)
        #expect(text.colorHex == "#FF5F6D", "the words' flat colour is the ramp's first, so nothing picks another")
        #expect(try Self.refusal("add_text", ##"{"text": "Go", "x": 0, "y": 0, "gradient": ["#FF0000"]}"##)?.contains("two") == true)
        #expect(try Self.refusal("add_text", #"{"text": "Go", "x": 0, "y": 0, "tracking": 3}"#) != nil)
    }

    @Test("add_text sets key words apart, and refuses words that are not in the line")
    func addTextEmphasis() throws {
        let text = try #require(try Self.addText(##"""
            {"text": "Prompt to presentation.", "x": 0, "y": 0, "fontSize": 120, "color": "#FFFFFF",
             "emphasis": [{"text": "presentation", "color": "#FFB000", "weight": "black", "scale": 1.3}]}
            """##))
        let run = try #require(text.content.runs?.first)
        #expect(run.location == 10 && run.length == 12)
        #expect(run.colorHex == "#FFB000" && run.weightValue == 900 && run.sizeScale == 1.3)
        #expect(try Self.refusal("add_text", ##"{"text": "Go now", "x": 0, "y": 0, "emphasis": [{"text": "later", "color": "#FF0000"}]}"##)?
            .contains("later") == true)
        #expect(try Self.refusal("add_text", #"{"text": "Go now", "x": 0, "y": 0, "emphasis": [{"text": "now"}]}"#)?
            .contains("say how") == true)
    }

    // MARK: A reveal, the way an agent asks for one

    @Test("add_text takes a reveal: what the words split into, the style, stagger, order and curve")
    func addTextReveal() throws {
        let text = try #require(try Self.addText(##"""
            {"text": "Shared with family.", "x": 0, "y": 0, "seconds": 4,
             "reveal": {"style": "maskReveal", "unit": "word", "staggerSeconds": 0.09, "lengthSeconds": 0.5,
                        "order": "centerOut", "curve": "Ease out back", "direction": "up"}}
            """##))
        let ask = try #require(text.reveal)
        let reveal = try #require(ask.resolved(for: "Shared with family.", existing: nil, clockStartMS: 0,
                                                clockAtDocumentMS: { $0 - 4000 }))
        #expect(reveal.style == .maskReveal && reveal.unit == .word)
        #expect(reveal.staggerMS == 90 && reveal.lengthMS == 500)
        #expect(reveal.order == .centerOut && reveal.curve == .easeOutBack)
        #expect(reveal.startMS == 0, "left without a moment, the words start coming in as they come on")
    }

    @Test("A reveal told when to start reads that moment on the words' own clock")
    func revealStartsAtAMoment() throws {
        let ask = AgentTextReveal(style: .riseAndFade, unit: .letter, startMS: 5_250)
        let reveal = try #require(ask.resolved(for: "Hit", existing: nil, clockStartMS: 0,
                                                clockAtDocumentMS: { $0 - 4000 }))
        #expect(reveal.startMS == 1_250)
    }

    @Test("A reveal told when to land has its last piece arrive on that moment: the hit on the beat")
    func revealLandsOnTheBeat() throws {
        // Three words, 100 ms apart, each taking 400 ms on an even run: the
        // last starts 200 ms in and has come 90 per cent of its way 360 ms later.
        let ask = AgentTextReveal(style: .riseAndFade, unit: .word, staggerMS: 100, lengthMS: 400,
                                  curve: .linear, landMS: 8_000)
        let reveal = try #require(ask.resolved(for: "One two three", existing: nil, clockStartMS: 0,
                                                clockAtDocumentMS: { $0 - 6000 }))
        #expect(reveal.startMS == 1_440)
        #expect(reveal.startMS + reveal.arrivalMS(count: 3) == 2_000)
    }

    @Test("Arrival is where the curve has done nine tenths of its work: early on a quick settle, at the start for a typewriter")
    func arrivalFollowsTheCurve() {
        let expo = TextReveal(style: .maskReveal, unit: .whole, lengthMS: 600, curve: .easeOutExpo)
        // 1 - 2^(-10 t) reaches 0.9 at t = 0.33: the word is visibly home a
        // third of the way through its 600 ms.
        #expect((190...210).contains(expo.arrivalMS(count: 1)))
        let typed = TextReveal(style: .typewriter, unit: .letter, staggerMS: 50)
        #expect(typed.arrivalMS(count: 4) == 150)
    }

    @Test("Lines land counting the lines typed")
    func linesLand() throws {
        let ask = AgentTextReveal(style: .maskReveal, unit: .line, staggerMS: 200, lengthMS: 500, curve: .linear,
                                  landMS: 3_000)
        let reveal = try #require(ask.resolved(for: "One\nTwo", existing: nil, clockStartMS: 0,
                                                clockAtDocumentMS: { $0 }))
        #expect(reveal.startMS == 2_350)
    }

    @Test("A reveal changed on words that have one keeps what it does not say")
    func revealKeepsWhatItDoesNotSay() throws {
        let had = TextReveal(style: .blurIn, unit: .letter, staggerMS: 40, order: .random, seed: 7, startMS: 900)
        let ask = AgentTextReveal(unit: .word)
        let reveal = try #require(ask.resolved(for: "A b", existing: had, clockStartMS: 0, clockAtDocumentMS: { $0 }))
        #expect(reveal.style == .blurIn && reveal.unit == .word)
        #expect(reveal.order == .random && reveal.seed == 7)
        #expect(reveal.startMS == 900)
        #expect(reveal.staggerMS == TextRevealUnit.word.defaultStaggerMS, "a new unit takes its own usual stagger")
    }

    @Test("reveal none takes a reveal off; a style that is not one is refused with the styles")
    func revealNoneAndRefusals() throws {
        let text = try #require(try Self.addText(#"{"text": "Go", "x": 0, "y": 0, "reveal": "none"}"#))
        #expect(text.reveal?.removes == true)
        #expect(text.reveal?.resolved(for: "Go", existing: nil, clockStartMS: 0, clockAtDocumentMS: { $0 }) == nil)
        let refused = try #require(try Self.refusal("add_text", #"{"text": "Go", "x": 0, "y": 0, "reveal": {"style": "explode"}}"#))
        #expect(refused.contains("maskReveal"))
        #expect(try Self.refusal("add_text", #"{"text": "Go", "x": 0, "y": 0, "reveal": {"style": "blurIn", "seconds": 1, "landSeconds": 2}}"#) != nil,
                "a reveal starts at a moment or lands on one, not both")
    }

    // MARK: set_layer

    @Test("set_layer takes the same setting and reveal, and says when there is nothing to change")
    func setLayerTakesTheSetting() throws {
        guard case .setLayer(_, _, let change) = try Self.request("set_layer", ##"""
            {"layer": "L", "weight": "heavy", "tracking": 0.1, "emphasis": [{"text": "fast", "color": "#FFB000"}],
             "reveal": {"style": "trackIn", "unit": "letter", "landSeconds": 12}}
            """##).get() else { Issue.record("not set_layer"); return }
        #expect(change.type.weightValue == 800)
        #expect(change.type.tracking == 0.1)
        #expect(change.type.emphasis.first?.text == "fast")
        #expect(change.type.reveal?.landMS == 12_000)
        #expect(change.type.changesTheMeasure)
        #expect(try Self.refusal("set_layer", #"{"layer": "L"}"#)?.contains("say what to change") == true)
    }

    @Test("set_layer's setting lands on a text, and is refused on anything else")
    func setLayerAppliesTheSetting() throws {
        var text = TextContent(string: "First draft, fast.", fontSize: 100, colorHex: "#FFFFFF")
        text.runs = [TextStyledRun(location: 0, length: 5, style: .init(colorHex: "#00FF00"))]
        let layer = Layer(name: "Line", content: .text(text), frame: CGRect(x: 0, y: 0, width: 800, height: 120))
        var change = AgentLayerChange()
        change.type.weightValue = 900
        change.type.emphasis = [AgentEmphasis(text: "fast", style: .init(colorHex: "#FFB000", sizeScale: 1.2))]
        let changed = try AgentDrawing.applying(change, to: layer, canvas: nil).get()
        let content = try #require(changed.text)
        #expect(content.resolvedWeightValue == 900)
        #expect(content.runs?.count == 1, "emphasis given replaces the words set apart before")
        #expect(content.runs?.first?.location == 13)

        let box = Layer(name: "Box", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 2, colorHex: "#000000")),
                        frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        guard case .failure(let error) = AgentDrawing.applying(change, to: box, canvas: nil) else {
            Issue.record("a box took a weight"); return
        }
        #expect(error.message.contains("text"))
    }

    @Test("New words drop the old emphasis, which named places in the old words")
    func newWordsDropOldRuns() throws {
        var text = TextContent(string: "Old words here")
        text.runs = [TextStyledRun(location: 4, length: 5, style: .init(colorHex: "#00FF00"))]
        let layer = Layer(name: "Line", content: .text(text), frame: CGRect(x: 0, y: 0, width: 400, height: 40))
        let changed = try AgentDrawing.applying(AgentLayerChange(text: "Brand new"), to: layer, canvas: nil).get()
        #expect(changed.text?.runs == nil)
    }
}
