import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// The Gradient Word title's colours keep flowing for as long as it is up,
/// with speed, direction and behaviour you can set (task
/// `gradient-word-s-colours-keep-flowing-for-as-long`, `TextColorFlow.swift`).
///
/// Before this, the colours washed through the words once in 1.6 s and froze:
/// the exported title measured 0.00 to 0.05 between frames 0.1 s apart for the
/// 3.5 s after the wash, until the exit.
@Suite("Words filled with a ramp keep their colours flowing")
struct TextColorFlowTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// A Gradient Word title placed at one second, held `seconds`.
    static func placed(seconds: Int = 6) throws -> (PhotonzDocument, title: UUID, words: UUID) {
        var doc = PhotonzDocument(canvasSize: canvas)
        var shape = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#101318",
                                      start: .zero, end: CGPoint(x: canvas.width, y: canvas.height))
        shape.fill = Paint(hex: "#101318")
        var clip = Layer(name: "Recording", content: .annotation(shape), frame: CGRect(origin: .zero, size: canvas))
        clip.time = LayerTime(inMS: 0, outMS: 20_000, sourceInMS: 0, sourceLengthMS: 20_000)
        doc.layers = [clip]
        doc.durationMS = 20_000
        let made = doc.insertTitle(.gradientWord, atTimeMS: 1000)
        let inserted = try #require(made)
        doc.updateLayer(id: inserted.layerID) { layer in
            guard let time = layer.time else { return }
            layer.time = time.withOut(time.inMS + seconds * 1000)
        }
        doc.relayOutTitle(layerID: inserted.layerID)
        let title = try #require(doc.layer(id: inserted.layerID))
        let words = try #require(TitleDesign.find("Title", in: title))
        return (doc, inserted.layerID, words.id)
    }

    /// The words' gradient position, as a share of a turn, at a moment.
    static func phase(_ doc: PhotonzDocument, _ words: UUID, atMS ms: Int) -> Double? {
        doc.drawn(atTimeMS: ms).layer(id: words)?.text?.fillShift
    }

    /// How far the colours moved between two positions, the short way round.
    static func moved(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 1)
        return min(d, 1 - d)
    }

    /// Steps 0.1 s apart over `range` of the document's clock.
    static func steps(_ doc: PhotonzDocument, _ words: UUID, over range: ClosedRange<Int>) -> [Double] {
        let samples = stride(from: range.lowerBound, through: range.upperBound, by: 100)
            .compactMap { phase(doc, words, atMS: $0) }
        return zip(samples, samples.dropFirst()).map { moved($0, $1) }
    }

    // MARK: - The default

    @Test("Gradient Word flows by default, all the way through its hold and its exit, at an even pace")
    func flowsByDefault() throws {
        let (doc, _, words) = try Self.placed(seconds: 6)
        let text = try #require(doc.layer(id: words)?.text)
        #expect(text.colorFlow == .standard)
        #expect(text.rampFlows)
        // From the end of the entrance (1.9 s on the document's clock) to the
        // last frame of the exit (7.0 s): every step moves, and no step is a
        // jump (a seam would be one step far bigger than the rest).
        let steps = Self.steps(doc, words, over: 1900...6990)
        #expect(steps.count > 40)
        #expect(steps.allSatisfy { $0 > 0.001 }, "a step held still: \(steps)")
        let sorted = steps.sorted()
        let median = sorted[sorted.count / 2]
        #expect((steps.max() ?? 0) <= median * 3, "largest \(steps.max() ?? 0) against median \(median)")
    }

    @Test("A turn of the wrapped ramp has no seam: the last moment of a turn draws what the first does")
    func noSeam() throws {
        let line = CGRect(x: 200, y: 400, width: 1000, height: 180)
        var text = TextContent(string: "Smart Redline", fontSize: 172, colorHex: "#0894FF")
        text.fill = Paint(hex: "#0894FF", kind: .linear,
                          stops: [GradientStop(hex: "#0894FF", position: 0), GradientStop(hex: "#FF9004", position: 1)],
                          angle: 90)
        text.colorFlow = .standard
        func colour(atX x: CGFloat, shift: Double) -> RGBA? {
            var at = text
            at.fillShift = shift
            guard let ramp = at.fillPaint else { return nil }
            let (box, paint) = at.rampSpan(forLine: line, ramp: ramp)
            return paint.color(at: Double((x - box.minX) / box.width))
        }
        for x in stride(from: line.minX, through: line.maxX, by: 50) {
            let start = try #require(colour(atX: x, shift: 0))
            let end = try #require(colour(atX: x, shift: 0.99999))
            #expect(abs(Int(start.r) - Int(end.r)) <= 1 && abs(Int(start.g) - Int(end.g)) <= 1
                    && abs(Int(start.b) - Int(end.b)) <= 1, "at \(x): \(start) then \(end)")
        }
        // ...and the ramp covers the whole line at every position, so no
        // letter ever falls off its end.
        for shift in stride(from: 0.0, through: 1.0, by: 0.05) {
            var at = text
            at.fillShift = shift
            let (box, _) = at.rampSpan(forLine: line, ramp: try #require(at.fillPaint))
            #expect(box.minX <= line.minX && box.maxX >= line.maxX, "position \(shift)")
        }
        // Halfway round, the colours are somewhere else.
        #expect(colour(atX: line.minX, shift: 0) != colour(atX: line.minX, shift: 0.5))
    }

    @Test("Words that do not flow are laid down exactly as before")
    func stillWordsUnchanged() {
        let line = CGRect(x: 0, y: 0, width: 800, height: 100)
        var text = TextContent(string: "Built for speed", fontSize: 150, colorHex: "#F7F8F8")
        text.fill = Paint(hex: "#F7F8F8", kind: .linear,
                          stops: [GradientStop(hex: "#F7F8F8", position: 0), GradientStop(hex: "#888888", position: 1)],
                          angle: 90)
        text.fillLength = 2.2
        text.fillShift = 0.4
        let ramp = text.fillPaint ?? Paint(hex: "#000000")
        let (box, paint) = text.rampSpan(forLine: line, ramp: ramp)
        #expect(box == text.fillBox(forLine: line))
        #expect(paint == ramp)
    }

    // MARK: - The knobs

    @Test("Settle washes the colours through once as the words land and then holds them still")
    func settleHolds() throws {
        var (doc, _, words) = try Self.placed(seconds: 6)
        let changed11 = doc.editTextColorFlow(layerID: words) { $0.behaviour = .settle }
        #expect(changed11)
        let motion = try #require(doc.layer(id: words)?.motions?.first { $0.property == .gradientShift })
        #expect(motion.repeats == .once)
        let wash = Self.steps(doc, words, over: 1000...1800)
        #expect(wash.contains { $0 > 0.01 })
        let held = Self.steps(doc, words, over: 3000...6900)
        #expect(held.allSatisfy { $0 == 0 }, "\(held)")
        // At the default speed the wash takes what it always took.
        #expect(abs(TextColorFlow(.settle).settleMS - 1600) <= 100)
    }

    @Test("Pulse never stops, and its pace swings slow to fast and back")
    func pulseBreathes() throws {
        var (doc, _, words) = try Self.placed(seconds: 20)
        let changed12 = doc.editTextColorFlow(layerID: words) { $0.behaviour = .pulse }
        #expect(changed12)
        let steps = Self.steps(doc, words, over: 2000...19_000)
        #expect(steps.allSatisfy { $0 > 0.0005 }, "a step held still")
        let fastest = steps.max() ?? 0, slowest = steps.min() ?? 1
        #expect(fastest / slowest > 3, "fastest \(fastest), slowest \(slowest)")
        // No jolt: neighbouring steps never differ by more than a fifth of the fastest.
        for (a, b) in zip(steps, steps.dropFirst()) { #expect(abs(a - b) < fastest * 0.2) }
    }

    @Test("Direction: left to right counts the position down, right to left up, back and forth comes home")
    func directions() throws {
        func through(_ direction: TextColorFlow.Direction) -> LayerMotion {
            TextColorFlow(.flow, direction: direction).motion(startingAtMS: 0)
        }
        let right = through(.leftToRight), left = through(.rightToLeft), both = through(.backAndForth)
        #expect(right.from == .number(100) && right.to == .number(0))
        #expect(left.from == .number(0) && left.to == .number(100))
        #expect(both.from == .number(0) && both.to == .number(0))
        #expect(both.keyframes.map(\.value).contains(.number(100)))
        for motion in [right, left, both] { #expect(motion.repeats == .forever) }
        // The colours travel the way the name says: a moment later, the
        // ramp has slid toward the side the colours are heading.
        var (doc, _, words) = try Self.placed(seconds: 6)
        let line = CGRect(x: 0, y: 0, width: 1000, height: 100)
        func boxX(atMS ms: Int) throws -> CGFloat {
            let text = try #require(doc.drawn(atTimeMS: ms).layer(id: words)?.text)
            return text.rampSpan(forLine: line, ramp: try #require(text.fillPaint)).box.minX
        }
        let a = try boxX(atMS: 2000), b = try boxX(atMS: 2300)
        #expect(b > a, "left to right: the ramp moves right")
        let changed13 = doc.editTextColorFlow(layerID: words) { $0.direction = .rightToLeft }
        #expect(changed13)
        let c = try boxX(atMS: 2000), d = try boxX(atMS: 2300)
        #expect(d < c, "right to left: the ramp moves left")
    }

    @Test("Speed: faster is a shorter turn, kept between its ends, and the default is a slow drift")
    func speed() {
        let slow = TextColorFlow(speed: 10), standard = TextColorFlow(), fast = TextColorFlow(speed: 90)
        #expect(slow.cycleMS > standard.cycleMS && standard.cycleMS > fast.cycleMS)
        #expect((7_000...12_000).contains(standard.cycleMS), "a turn takes \(standard.cycleMS) ms")
        #expect(TextColorFlow(speed: 500).speed == 100 && TextColorFlow(speed: -3).speed == 1)
        #expect(TextColorFlow(speed: .nan).speed == TextColorFlow.defaultSpeed)
    }

    @Test("A knob changes one thing, keeps the rest, and replaces the keys; nil holds the colours still")
    func editing() throws {
        var (doc, _, words) = try Self.placed(seconds: 6)
        let changed14 = doc.editTextColorFlow(layerID: words) { $0.speed = 80 }
        #expect(changed14)
        #expect(doc.layer(id: words)?.text?.colorFlow == TextColorFlow(.flow, direction: .leftToRight, speed: 80))
        #expect(doc.layer(id: words)?.motions?.filter { $0.property == .gradientShift }.count == 1)
        // The same again changes nothing.
        let changed15 = doc.editTextColorFlow(layerID: words) { $0.speed = 80 }
        #expect(!changed15)
        let changed1 = doc.setTextColorFlow(nil, layerID: words)
        #expect(changed1)
        #expect(doc.layer(id: words)?.text?.colorFlow == nil)
        #expect(doc.layer(id: words)?.motions?.contains { $0.property == .gradientShift } != true)
        // Words in one colour have nothing to flow.
        var plain = PhotonzDocument(canvasSize: Self.canvas)
        let flat = Layer(name: "Words", content: .text(TextContent(string: "Hi")), frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        plain.addLayer(flat)
        let changed2 = plain.setTextColorFlow(.standard, layerID: flat.id)
        #expect(!changed2)
    }

    @Test("Any words with a ramp across them can flow, not only the title's, on their own clock")
    func anyRampedWords() throws {
        var doc = PhotonzDocument(canvasSize: Self.canvas)
        var text = TextContent(string: "Hello", fontSize: 120, colorHex: "#FF0000")
        text.fill = Paint(hex: "#FF0000", kind: .linear,
                          stops: [GradientStop(hex: "#FF0000", position: 0), GradientStop(hex: "#0000FF", position: 1)],
                          angle: 90)
        var words = Layer(name: "Words", content: .text(text), frame: CGRect(x: 100, y: 100, width: 600, height: 160))
        words.time = LayerTime(inMS: 2000, outMS: 8000, sourceInMS: 0, sourceLengthMS: 6000)
        doc.addLayer(words)
        doc.durationMS = 10_000
        let changed3 = doc.setTextColorFlow(.standard, layerID: words.id)
        #expect(changed3)
        let steps = Self.steps(doc, words.id, over: 2500...7900)
        #expect(steps.allSatisfy { $0 > 0.001 })
        // A ramp running top to bottom has no way across to flow.
        var down = text
        down.fill?.angle = 180
        let tall = Layer(name: "Tall", content: .text(down), frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        doc.addLayer(tall)
        let changed4 = doc.setTextColorFlow(.standard, layerID: tall.id)
        #expect(!changed4)
    }

    @Test("A flow is saved with the words, and words saved before flows read back without one")
    func codable() throws {
        var text = TextContent(string: "Hi")
        text.colorFlow = TextColorFlow(.pulse, direction: .backAndForth, speed: 70)
        let data = try JSONEncoder().encode(text)
        #expect(try JSONDecoder().decode(TextContent.self, from: data).colorFlow == text.colorFlow)
        let old = try JSONEncoder().encode(TextContent(string: "Hi"))
        #expect(!String(decoding: old, as: UTF8.self).contains("colorFlow"))
        #expect(try JSONDecoder().decode(TextContent.self, from: old).colorFlow == nil)
    }

    @Test("Typing new words over flowing ones keeps them flowing")
    func retypingKeepsFlow() {
        var before = TextContent(string: "Smart Redline")
        before.colorFlow = TextColorFlow(.pulse)
        var typed = TextContent(string: "Now it moves.")
        typed.keepSetting(of: before)
        #expect(typed.colorFlow == TextColorFlow(.pulse))
    }

    // MARK: - An agent

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    @Test("An agent sets the flow on set_layer, any knob alone, and none holds the colours still")
    func agentSetsTheFlow() throws {
        guard case .setLayer(_, _, let change) = try Self.request(
            "set_layer", #"{"layer": "L", "colorFlow": {"behaviour": "pulse", "speed": 70}}"#).get()
        else { Issue.record("not a set_layer"); return }
        let ask = try #require(change.type.colorFlow)
        #expect(ask.resolved(existing: nil) == TextColorFlow(.pulse, direction: .leftToRight, speed: 70))
        #expect(ask.resolved(existing: TextColorFlow(.flow, direction: .rightToLeft, speed: 10))
                == TextColorFlow(.pulse, direction: .rightToLeft, speed: 70))
        guard case .setLayer(_, _, let still) = try Self.request("set_layer", #"{"layer": "L", "colorFlow": "none"}"#).get()
        else { Issue.record("not a set_layer"); return }
        #expect(still.type.colorFlow?.resolved(existing: .standard) == nil)
        guard case .failure(let wrong) = try Self.request("set_layer", #"{"layer": "L", "colorFlow": {"behaviour": "spin"}}"#)
        else { Issue.record("a made-up behaviour was taken"); return }
        #expect(wrong.message.contains("colorFlow"))
        // On the words of a placed Gradient Word, through the document.
        var (doc, _, words) = try Self.placed()
        let applied = doc.applyAgentColorFlow(ask, layerID: words)
        #expect(applied)
        #expect(doc.layer(id: words)?.text?.colorFlow?.behaviour == .pulse)
    }

    @Test("Asking words in one colour to flow says to give them a gradient")
    func agentNeedsARamp() throws {
        let layer = Layer(name: "Line", content: .text(TextContent(string: "Hi", colorHex: "#FFFFFF")),
                          frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        var change = AgentLayerChange()
        change.type.colorFlow = AgentColorFlow(behaviour: .flow)
        guard case .failure(let error) = AgentDrawing.applying(change, to: layer, canvas: nil) else {
            Issue.record("flat words took a flow"); return
        }
        #expect(error.message.contains("gradient"))
        // With a gradient in the same call, it is taken.
        change.type.gradient = ["#0894FF", "#FF9004"]
        #expect((try? AgentDrawing.applying(change, to: layer, canvas: nil).get()) != nil)
        // Fresh words for add_text flow from their first moment.
        var fresh = Layer(name: "New", content: .text(TextContent(string: "Hi", colorHex: "#0894FF")),
                          frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        let flatFlowed = fresh.flowColors(.standard)
        #expect(!flatFlowed)
        if case .text(var text) = fresh.content {
            text.fill = Paint(hex: "#0894FF", kind: .linear,
                              stops: [GradientStop(hex: "#0894FF", position: 0), GradientStop(hex: "#FF9004", position: 1)],
                              angle: 90)
            fresh.content = .text(text)
        }
        let rampFlowed = fresh.flowColors(.standard)
        #expect(rampFlowed)
        #expect(fresh.motions?.first?.repeats == .forever && fresh.motions?.first?.timing.startMS == 0)
    }

    @Test("read_document says how the colours flow")
    func readBack() throws {
        let (doc, _, words) = try Self.placed()
        let read = AgentDocumentRead.make(doc, context: .init(id: "d1", title: "t", file: nil, playheadMS: 0,
                                                              canUndo: false, canRedo: false))
        func find(_ layers: [AgentDocumentRead.Layer]) -> AgentDocumentRead.Layer? {
            for layer in layers {
                if layer.id == words.uuidString { return layer }
                if let inside = find(layer.children ?? []) { return inside }
            }
            return nil
        }
        let said = try #require(find(read.layers)?.text?.colorFlow)
        #expect(said.behaviour == "flow" && said.direction == "leftToRight" && said.speed == 40)
    }
}
