import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Kinetic type that hits, fifth pass (task
/// `kinetic-type-that-hits-letters-words-and-lines-a`): a piece's weight moves
/// as it arrives.
///
/// Written before the model. An After Effects editor animates a variable
/// font's weight per character with a text animator: each letter or word comes
/// in thin and thickens to its weight as it lands. Here that is a reveal style
/// of its own (Weight In) and, for every other style, a weight the pieces start
/// at, so a word can slam in and get heavier on the way.
@Suite("Kinetic type: each piece's weight moves as it arrives")
struct KineticTypeWeightRevealTests {

    @Test("Weight In starts each piece thin and lands it at its own weight")
    func weightInThickensEachPiece() {
        let reveal = TextReveal(style: .weightIn, unit: .letter)
        #expect(reveal.startWeight == 100, "thin when nobody says")
        #expect(!reveal.style.hasAmount, "nothing travels, so there is no amount to set")
        let first = reveal.pose(rank: 0, atElapsedMS: 0)
        #expect(first.weight == 0, "all the way at the start weight")
        #expect(first.opacity == 0)
        #expect(!first.isAtRest)
        var last = first.weight
        for ms in stride(from: 10, through: reveal.lengthMS, by: 10) {
            let pose = reveal.pose(rank: 0, atElapsedMS: ms)
            #expect(pose.weight >= last - 0.0001, "it only ever gets heavier, at \(ms) ms")
            #expect(pose.weight <= 1, "never past its own weight")
            #expect(pose.offsetEm == .zero && pose.scale == 1 && pose.blurEm == 0, "it does not travel")
            last = pose.weight
        }
        let home = reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS)
        #expect(home.weight == 1)
        #expect(home.isAtRest)
        // Seen early, so the thickening is what a viewer watches.
        #expect(reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS / 4).opacity >= 0.99)
        // A visible part of the change is still to come at a third of the way.
        let third = reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS / 3).weight
        #expect(third < 0.9, "the weight is watched changing, not done in the first frames (\(third))")
    }

    @Test("Any reveal can start its pieces at another weight; none does unless told")
    func anyStyleCanMoveWeight() {
        for style in TextRevealStyle.allCases where style != .weightIn {
            let plain = TextReveal(style: style, unit: .word)
            #expect(plain.startWeight == nil, "\(style)")
            for ms in [0, 100, 300, 900] {
                #expect(plain.pose(rank: 0, atElapsedMS: ms).weight == 1, "\(style) at \(ms) ms")
            }
        }
        let slam = TextReveal(style: .slamIn, unit: .word, fromWeight: 300)
        #expect(slam.startWeight == 300)
        let start = slam.pose(rank: 0, atElapsedMS: 0)
        #expect(start.weight == 0)
        #expect(start.scale > 2, "still a slam")
        #expect(slam.pose(rank: 0, atElapsedMS: slam.lengthMS).weight == 1)
        // A pop's overshoot never takes the weight past the piece's own.
        let pop = TextReveal(style: .popIn, unit: .letter, fromWeight: 900)
        for ms in stride(from: 0, through: pop.lengthMS, by: 10) {
            #expect(pop.pose(rank: 0, atElapsedMS: ms).weight <= 1)
        }
        // A typewriter's letters appear whole, at their own weight.
        let typed = TextReveal(style: .typewriter, unit: .letter, fromWeight: 100)
        #expect(typed.pose(rank: 0, atElapsedMS: 0).weight == 1)
    }

    @Test("A reveal with a start weight still reads and writes as it did without one")
    func codableKeepsOlderReveals() throws {
        let plain = TextReveal(style: .riseAndFade, unit: .word)
        let encoded = try JSONEncoder().encode(plain)
        let decoded = try JSONDecoder().decode(TextReveal.self, from: encoded)
        #expect(decoded == plain)
        #expect(decoded.fromWeight == nil)
        let weighted = TextReveal(style: .maskReveal, unit: .line, fromWeight: 200)
        let back = try JSONDecoder().decode(TextReveal.self, from: JSONEncoder().encode(weighted))
        #expect(back.fromWeight == 200)
        #expect(TextRevealStyle.weightIn.title == "Weight In")
    }

    @Test("Part way, the words and every word set apart are drawn between the start weight and their own")
    func wordsBetweenWeights() {
        var text = TextContent(string: "Every memory.", fontSize: 120)
        text.setWeight(value: 700)
        let set = text.emphasising("memory", style: TextStyledRun.Style(weightValue: 900))
        guard var text = set else {
            Issue.record("emphasis refused")
            return
        }
        text.reveal = TextReveal(style: .weightIn, unit: .word)
        let start = text.atRevealWeight(from: 100, fraction: 0)
        #expect(start.resolvedWeightValue == 100)
        #expect(start.runs?.first?.weightValue == 100)
        let half = text.atRevealWeight(from: 100, fraction: 0.5)
        #expect(abs(half.resolvedWeightValue - 400) < 0.001, "half way from 100 to 700")
        #expect(abs((half.runs?.first?.weightValue ?? 0) - 500) < 0.001, "half way from 100 to 900")
        let home = text.atRevealWeight(from: 100, fraction: 1)
        #expect(home.resolvedWeightValue == 700)
        #expect(home.runs?.first?.weightValue == 900)
        // Only the weight moves: words, size and colour stay.
        #expect(half.string == text.string && half.fontSize == text.fontSize && half.colorHex == text.colorHex)
    }

    @Test("Lines drawn at another weight break where the words at rest do")
    func pinnedLineBreaks() {
        let text = TextContent(string: "Shared with family.\nOn every device", fontSize: 80)
        // The renderer laid it out as "Shared with " / "family.\n" / "On every device".
        let pinned = text.pinningLineBreaks(atEnds: [12, 20, 35])
        let string = pinned.string as NSString
        #expect(string.length == (text.string as NSString).length, "the same length, so every run still fits")
        #expect(string.character(at: 11) == 0x2028, "the space a line wrapped at is now a line break")
        #expect(string.character(at: 19) == 0x0A, "a typed return stays a return")
        #expect(pinned.string.replacingOccurrences(of: "\u{2028}", with: " ") == text.string)
        // The pieces a reveal splits it into are the same ones.
        for unit in [TextRevealUnit.word, .letter] {
            #expect(TextReveal.spans(in: pinned.string, unit: unit) == TextReveal.spans(in: text.string, unit: unit))
        }
        // A line that ends mid-word (a word too long for its box) is left be.
        let long = TextContent(string: "Supercalifragilistic", fontSize: 80).pinningLineBreaks(atEnds: [10, 20])
        #expect(long.string == "Supercalifragilistic")
    }

    @Test("An agent asks for Weight In, or a start weight on any style, and reads it back")
    func agentReachesWeightReveal() throws {
        let json = #"{"text":"Hit","x":0,"y":0,"weight":"black","reveal":{"style":"slamIn","unit":"word","fromWeight":"thin"}}"#
        let request = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(json.utf8)))
        guard case .addText(_, let text) = try request.get() else {
            Issue.record("refused")
            return
        }
        #expect(text.type.reveal?.style == .slamIn)
        #expect(text.type.reveal?.fromWeight == 100)
        let named = #"{"text":"Hit","x":0,"y":0,"reveal":{"style":"weightIn","unit":"letter","fromWeight":250}}"#
        let second = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(named.utf8)))
        guard case .addText(_, let other) = try second.get() else {
            Issue.record("weightIn refused")
            return
        }
        #expect(other.type.reveal?.style == .weightIn)
        #expect(other.type.reveal?.fromWeight == 250)
        let bad = #"{"text":"Hit","x":0,"y":0,"reveal":{"style":"weightIn","fromWeight":"chunky"}}"#
        let refused = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(bad.utf8)))
        #expect((try? refused.get()) == nil, "a weight that names nothing is refused")

        let ask = AgentTextReveal(style: .weightIn, unit: .letter, fromWeight: 200)
        let resolved = ask.resolved(for: "Hit", existing: nil, clockStartMS: 0, clockAtDocumentMS: { $0 })
        #expect(resolved?.style == .weightIn && resolved?.fromWeight == 200)
        // Another style later keeps the start weight it was given.
        let restyled = AgentTextReveal(style: .popIn).resolved(for: "Hit", existing: resolved, clockStartMS: 0,
                                                               clockAtDocumentMS: { $0 })
        #expect(restyled?.fromWeight == 200)
        // And "none" as a start weight takes it off.
        let cleared = AgentTextReveal(clearsFromWeight: true).resolved(for: "Hit", existing: resolved,
                                                                       clockStartMS: 0, clockAtDocumentMS: { $0 })
        #expect(cleared?.fromWeight == nil)
    }

    @Test("read_document says the weight a reveal starts its pieces at")
    func readDocumentSaysStartWeight() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        var content = TextContent(string: "Hit", fontSize: 100)
        content.reveal = TextReveal(style: .weightIn, unit: .letter)
        let layer = Layer(name: "Hit", content: .text(content), frame: CGRect(x: 0, y: 0, width: 400, height: 120))
        doc.layers = [layer]
        let read = AgentDocumentRead.make(doc, context: AgentDocumentRead.Context(
            id: "d1", title: "reel", file: nil, playheadMS: 0, canUndo: false, canRedo: false))
        let json = String(decoding: try read.encoded(), as: UTF8.self)
        #expect(json.contains("\"style\":\"weightIn\""))
        #expect(json.contains("\"fromWeight\":100"))
    }
}
