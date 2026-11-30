import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Kinetic type that hits, third pass (task
/// `kinetic-type-that-hits-letters-words-and-lines-a`, `KineticType.swift`).
///
/// Written before the model. The system face is a variable font: its weight
/// and its width are dials, not four steps. A headline that thickens as it
/// lands, a word that stretches out wide on the drop and a stack of lines that
/// opens up as it holds are those dials keyed, the way After Effects keys a
/// variable font's axes and its leading.
@Suite("Kinetic type: weight, width and line height keyed")
struct KineticTypeAxesTests {

    static func withTitle(_ string: String = "Hello", alignment: TextAlign? = .center,
                          configure: (inout TextContent) -> Void = { _ in }) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        var content = TextContent(string: string, fontSize: 100)
        content.alignment = alignment
        configure(&content)
        var title = Layer(name: "Hello", content: .text(content),
                          frame: CGRect(x: 100, y: 100, width: 400, height: 120))
        title.time = LayerTime(inMS: 0, outMS: 8000)
        doc.layers = [title]
        doc.durationMS = 10_000
        return (doc, title.id)
    }

    static func number(_ value: MotionValue?) -> Double? {
        if case let .number(number) = value { return number }
        return nil
    }

    // MARK: Width, the face's other dial

    @Test("Width is a percent of the face's own, kept in range, and nil is the face as drawn")
    func widthIsAPercent() {
        var text = TextContent(string: "WIDE", fontSize: 100)
        #expect(text.stretch == nil)
        #expect(text.resolvedStretch == 100)
        text.setStretch(75)
        #expect(text.stretch == 75)
        text.setStretch(100)
        #expect(text.stretch == nil, "the face's own width is no setting at all")
        text.setStretch(5)
        #expect(text.stretch == TextContent.stretchRange.lowerBound)
        text.setStretch(900)
        #expect(text.stretch == TextContent.stretchRange.upperBound)
        #expect(TextContent.stretchRange.contains(50) && TextContent.stretchRange.contains(150))
    }

    @Test("Width survives saving, and text saved before it keeps its face's own")
    func widthRoundTrips() throws {
        var text = TextContent(string: "WIDE", fontSize: 100)
        text.stretch = 125
        let back = try JSONDecoder().decode(TextContent.self, from: JSONEncoder().encode(text))
        #expect(back.stretch == 125)
        let old = ##"{"string":"Old","fontName":"SF Pro","fontSize":24,"colorHex":"#FFFFFF"}"##
        let older = try JSONDecoder().decode(TextContent.self, from: Data(old.utf8))
        #expect(older.stretch == nil)
    }

    @Test("Re-wording a title keeps its width")
    func rewordingKeepsWidth() {
        var was = TextContent(string: "Old", fontSize: 100)
        was.stretch = 80
        var typed = TextContent(string: "New words", fontSize: 100)
        typed.keepSetting(of: was)
        #expect(typed.stretch == 80)
    }

    @Test("Wider letters measure wider and narrower ones narrower")
    func widthChangesTheMeasure() {
        let normal = TextContent(string: "Compressed", fontSize: 100)
        var narrow = normal
        narrow.stretch = 60
        var wide = normal
        wide.stretch = 140
        let base = TextMeasurement.estimated(normal, .greatestFiniteMagnitude).width
        #expect(TextMeasurement.estimated(narrow, .greatestFiniteMagnitude).width < base * 0.8)
        #expect(TextMeasurement.estimated(wide, .greatestFiniteMagnitude).width > base * 1.2)
    }

    @Test("An agent sets width on add_text and set_layer, and read_document says it")
    func agentSetsWidth() throws {
        let add = #"{"text":"WIDE","x":0.5,"y":0.5,"fontSize":120,"stretch":70}"#
        let request = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(add.utf8)))
        guard case .addText(_, let text) = try request.get() else {
            Issue.record("add_text was not read as adding text")
            return
        }
        #expect(text.type.stretch == 70)
        var words = TextContent(string: "WIDE", fontSize: 120)
        #expect(text.type.apply(to: &words) == nil)
        #expect(words.stretch == 70)

        let refused = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(
            #"{"text":"WIDE","x":0.5,"y":0.5,"stretch":"wide"}"#.utf8)))
        if case .success = refused { Issue.record("a width that is not a number was taken") }

        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "WIDE", content: .text(words), frame: CGRect(x: 0, y: 0, width: 400, height: 140))]
        let read = AgentDocumentRead.make(doc, context: .init(id: "d1", title: "t", file: nil, playheadMS: 0,
                                                              canUndo: false, canRedo: false))
        #expect(read.layers.first?.text?.stretch == 70)
    }

    // MARK: Weight keyed

    @Test("Weight is a value a text keys, on the CSS 100 to 900 scale")
    func weightIsKeyable() throws {
        let (doc, id) = Self.withTitle()
        let title = try #require(doc.layer(id: id))
        #expect(title.keyableProperties.contains(.motion(.fontWeight)))
        #expect(Self.number(MotionProperty.fontWeight.current(of: title)) == 400)
        #expect(MotionProperty.fontWeight.title == "Weight")
        #expect(MotionProperty.fontWeight.rawValue == "weight")
        var black = title
        var words = TextContent(string: "Hello", fontSize: 100)
        words.setWeight(value: 900)
        black.content = .text(words)
        #expect(Self.number(MotionProperty.fontWeight.current(of: black)) == 900)
    }

    @Test("A headline thickens between two keys, smoothly, and its named weight follows")
    func headlineThickensBetweenKeys() {
        var (doc, id) = Self.withTitle()
        doc.startKeying(layerID: id, .motion(.fontWeight), atDocumentTimeMS: 1000)
        doc.setKeyedValue(.number(900), layerID: id, .motion(.fontWeight), atDocumentTimeMS: 3000)
        let before = doc.drawn(atTimeMS: 1000).layer(id: id)?.text
        let mid = doc.drawn(atTimeMS: 2000).layer(id: id)?.text
        let after = doc.drawn(atTimeMS: 4000).layer(id: id)?.text
        #expect(before?.resolvedWeightValue == 400)
        let between = mid?.resolvedWeightValue ?? 0
        #expect(between > 400 && between < 900, "between the keys it is a weight between, not a step")
        #expect(after?.resolvedWeightValue == 900)
        #expect(after?.weight == .bold, "the named weight is kept the nearest")
        // Every frame a little heavier than the last: a dial turning, not four steps.
        var last = 0.0
        for ms in stride(from: 1000, through: 3000, by: 33) {
            let weight = doc.drawn(atTimeMS: ms).layer(id: id)?.text?.resolvedWeightValue ?? 0
            #expect(weight >= last, "it only gets heavier, at \(ms) ms")
            last = weight
        }
        #expect(doc.layer(id: id)?.text?.resolvedWeightValue == 400, "the document itself is untouched")
    }

    @Test("A key's weight is clamped to what a face has")
    func weightKeyIsClamped() {
        var (doc, id) = Self.withTitle()
        doc.startKeying(layerID: id, .motion(.fontWeight), atDocumentTimeMS: 0)
        doc.setKeyedValue(.number(5000), layerID: id, .motion(.fontWeight), atDocumentTimeMS: 1000)
        #expect(doc.drawn(atTimeMS: 2000).layer(id: id)?.text?.resolvedWeightValue == 900)
    }

    @Test("Heavier words get a wider box, about the edge they are aligned to, so they never wrap")
    func heavierWordsWidenTheBox() {
        var (centre, centreID) = Self.withTitle(alignment: .center)
        centre.startKeying(layerID: centreID, .motion(.fontWeight), atDocumentTimeMS: 0)
        centre.setKeyedValue(.number(900), layerID: centreID, .motion(.fontWeight), atDocumentTimeMS: 1000)
        let box = centre.drawn(atTimeMS: 2000).layer(id: centreID)?.frame ?? .zero
        #expect(box.width > 400, "black is wider than regular")
        #expect(abs(box.midX - 300) < 0.5, "centred words widen about their middle")

        var (left, leftID) = Self.withTitle(alignment: .left)
        left.startKeying(layerID: leftID, .motion(.fontWeight), atDocumentTimeMS: 0)
        left.setKeyedValue(.number(900), layerID: leftID, .motion(.fontWeight), atDocumentTimeMS: 1000)
        let leftBox = left.drawn(atTimeMS: 2000).layer(id: leftID)?.frame ?? .zero
        #expect(abs(leftBox.minX - 100) < 0.5, "words set from the left keep their left edge")
        #expect(leftBox.width > 400)
    }

    @Test("An agent keys weight with set_keys")
    func agentKeysWeight() throws {
        let id = UUID()
        let json = #"{"layer":"\#(id.uuidString)","property":"weight","keys":[{"seconds":0,"value":300},{"seconds":1,"value":900}]}"#
        let request = AgentTools.request(tool: "set_keys", arguments: try AgentJSON.parse(Data(json.utf8)))
        if case .failure(let error) = request { Issue.record("refused: \(error.message)") }
    }

    // MARK: Width keyed

    @Test("Width is a value a text keys, in percent of the face's own")
    func widthIsKeyable() throws {
        let (doc, id) = Self.withTitle()
        let title = try #require(doc.layer(id: id))
        #expect(title.keyableProperties.contains(.motion(.fontStretch)))
        #expect(Self.number(MotionProperty.fontStretch.current(of: title)) == 100)
        #expect(MotionProperty.fontStretch.title == "Width")
        #expect(MotionProperty.fontStretch.rawValue == "stretch")
    }

    @Test("A word stretches out wide between two keys and its box grows with it")
    func wordStretchesOutBetweenKeys() {
        var (doc, id) = Self.withTitle()
        doc.startKeying(layerID: id, .motion(.fontStretch), atDocumentTimeMS: 0)
        doc.setKeyedValue(.number(150), layerID: id, .motion(.fontStretch), atDocumentTimeMS: 2000)
        let mid = doc.drawn(atTimeMS: 1000).layer(id: id)
        let after = doc.drawn(atTimeMS: 3000).layer(id: id)
        let between = mid?.text?.resolvedStretch ?? 0
        #expect(between > 100 && between < 150)
        #expect(after?.text?.stretch == 150)
        let wide = after?.frame ?? .zero
        #expect(wide.width > 400 * 1.3, "half as wide again is a much wider box")
        #expect(abs(wide.midX - 300) < 0.5)
        // Narrowing never shrinks the box below what the words need: it narrows with them.
        var (narrow, narrowID) = Self.withTitle()
        narrow.startKeying(layerID: narrowID, .motion(.fontStretch), atDocumentTimeMS: 0)
        narrow.setKeyedValue(.number(60), layerID: narrowID, .motion(.fontStretch), atDocumentTimeMS: 1000)
        let slim = narrow.drawn(atTimeMS: 2000).layer(id: narrowID)?.frame ?? .zero
        #expect(slim.width < 400 && slim.width > 100)
    }

    @Test("An agent keys width with set_keys")
    func agentKeysWidth() throws {
        let id = UUID()
        let json = #"{"layer":"\#(id.uuidString)","property":"stretch","keys":[{"seconds":0,"value":60},{"seconds":1,"value":140}]}"#
        let request = AgentTools.request(tool: "set_keys", arguments: try AgentJSON.parse(Data(json.utf8)))
        if case .failure(let error) = request { Issue.record("refused: \(error.message)") }
    }

    // MARK: Line height keyed

    @Test("Line height is a value a text keys, in percent of the type size")
    func lineHeightIsKeyable() throws {
        let (doc, id) = Self.withTitle("Every\nmemory")
        let title = try #require(doc.layer(id: id))
        #expect(title.keyableProperties.contains(.motion(.lineHeight)))
        #expect(MotionProperty.lineHeight.title == "Line height")
        #expect(MotionProperty.lineHeight.rawValue == "lineHeight")
        let (set, setID) = Self.withTitle("Every\nmemory") { $0.lineHeight = 0.9 }
        let setTitle = try #require(set.layer(id: setID))
        #expect(abs((Self.number(MotionProperty.lineHeight.current(of: setTitle)) ?? 0) - 90) < 0.0001)
    }

    @Test("A stack of lines opens up between two keys, about its middle, and its box grows taller")
    func linesOpenUpBetweenKeys() {
        var (doc, id) = Self.withTitle("Every\nmemory") { $0.lineHeight = 0.9 }
        doc.layers[0].frame = CGRect(x: 100, y: 100, width: 400, height: 200)
        doc.startKeying(layerID: id, .motion(.lineHeight), atDocumentTimeMS: 0)
        doc.setKeyedValue(.number(180), layerID: id, .motion(.lineHeight), atDocumentTimeMS: 2000)
        let mid = doc.drawn(atTimeMS: 1000).layer(id: id)?.text?.lineHeight ?? 0
        #expect(mid > 0.9 && mid < 1.8)
        let after = doc.drawn(atTimeMS: 3000).layer(id: id)
        #expect(abs((after?.text?.lineHeight ?? 0) - 1.8) < 0.0001)
        let tall = after?.frame ?? .zero
        #expect(tall.height > 200 * 1.5, "twice the line height is a much taller box")
        #expect(abs(tall.midY - 200) < 0.5, "the lines open up about their middle")
        #expect(abs(tall.width - 400) < 0.5, "and the box is no wider")
    }

    @Test("A line height key is clamped to what a person may set")
    func lineHeightKeyIsClamped() {
        var (doc, id) = Self.withTitle("Every\nmemory")
        doc.startKeying(layerID: id, .motion(.lineHeight), atDocumentTimeMS: 0)
        doc.setKeyedValue(.number(10), layerID: id, .motion(.lineHeight), atDocumentTimeMS: 1000)
        let height = doc.drawn(atTimeMS: 2000).layer(id: id)?.text?.lineHeight ?? 0
        #expect(height == TextContent.lineHeightRange.lowerBound)
    }

    @Test("An agent keys line height with set_keys")
    func agentKeysLineHeight() throws {
        let id = UUID()
        let json = #"{"layer":"\#(id.uuidString)","property":"lineHeight","keys":[{"seconds":0,"value":90},{"seconds":1,"value":140}]}"#
        let request = AgentTools.request(tool: "set_keys", arguments: try AgentJSON.parse(Data(json.utf8)))
        if case .failure(let error) = request { Issue.record("refused: \(error.message)") }
    }

    @Test("None of the three is offered on a layer that is not words")
    func onlyWords() {
        let shape = Layer(name: "Box", content: .image(ImageRef(pixelSize: CGSize(width: 100, height: 100))),
                          frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(MotionProperty.fontWeight.current(of: shape) == nil)
        #expect(MotionProperty.fontStretch.current(of: shape) == nil)
        #expect(MotionProperty.lineHeight.current(of: shape) == nil)
    }
}
