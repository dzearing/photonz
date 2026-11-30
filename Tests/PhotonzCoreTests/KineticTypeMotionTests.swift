import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Kinetic type that hits, second pass (task
/// `kinetic-type-that-hits-letters-words-and-lines-a`, `KineticType.swift`).
///
/// Written before the model. A word that slams in on the downbeat, letters
/// that pop with an overshoot, letters that spin into place: each piece of a
/// reveal can now grow, shrink and turn on its own, not only travel, fade and
/// blur. A line that tracks out as it fades is its letter spacing keyed. And
/// letters can be drawn as outlines only, the hollow display type a
/// commercial sets its loud word in.
@Suite("Kinetic type: pieces that grow and turn, keyed tracking, hollow letters")
struct KineticTypeMotionTests {

    // MARK: Pieces that grow and turn

    @Test("Pop In grows each piece from small, overshoots and settles at its size")
    func popInGrowsAndOvershoots() {
        let reveal = TextReveal(style: .popIn, unit: .letter)
        #expect(reveal.curve == .easeOutBack, "a pop overshoots by default")
        let first = reveal.pose(rank: 0, atElapsedMS: 0)
        #expect(first.opacity == 0)
        #expect(abs(first.scale - (1 - reveal.amount / 100)) < 0.001, "it starts amount percent smaller")
        #expect(first.scale < 0.5)
        let peak = (1...reveal.lengthMS).map { reveal.pose(rank: 0, atElapsedMS: $0).scale }.max() ?? 0
        #expect(peak > 1.02, "it grows past its size on the way, the overshoot that reads as a hit")
        let home = reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS)
        #expect(abs(home.scale - 1) < 0.0001)
        #expect(home.opacity == 1)
        #expect(home.isAtRest)
        // Visible within two frames at 30 fps, never invisible for the first
        // frames of a hit the way the old pop was.
        #expect(reveal.pose(rank: 0, atElapsedMS: 67).opacity > 0.5)
    }

    @Test("Slam In starts big, comes down fast onto the line and lands on its size")
    func slamInComesDownOntoTheLine() {
        let reveal = TextReveal(style: .slamIn, unit: .word)
        #expect(reveal.lengthMS < 600, "a slam is quicker than a settle")
        let first = reveal.pose(rank: 0, atElapsedMS: 0)
        #expect(abs(first.scale - (1 + reveal.amount / 100)) < 0.001, "it starts amount percent bigger")
        #expect(first.scale >= 2)
        var last = first.scale
        for ms in stride(from: 10, through: reveal.lengthMS, by: 10) {
            let scale = reveal.pose(rank: 0, atElapsedMS: ms).scale
            #expect(scale <= last + 0.0001, "it only ever comes down, at \(ms) ms")
            last = scale
        }
        #expect(abs(last - 1) < 0.0001)
        #expect(reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS).isAtRest)
        // Most of the fall is in the last part: it hits, it does not drift in.
        let half = reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS / 2).scale
        #expect(half > 1 + (first.scale - 1) * 0.5, "past half its size still to fall at half time")
    }

    @Test("Spin In turns each piece into place as it grows, either way round")
    func spinInTurnsIntoPlace() {
        let reveal = TextReveal(style: .spinIn, unit: .letter)
        let first = reveal.pose(rank: 0, atElapsedMS: 0)
        #expect(abs(first.rotation - reveal.amount) < 0.001, "it starts amount degrees round")
        #expect(first.scale < 1)
        let other = TextReveal(style: .spinIn, unit: .letter, direction: .left)
        #expect(other.pose(rank: 0, atElapsedMS: 0).rotation < 0, "the other way round to the left")
        let home = reveal.pose(rank: 0, atElapsedMS: reveal.lengthMS)
        #expect(abs(home.rotation) < 0.0001)
        #expect(abs(home.scale - 1) < 0.0001)
        #expect(home.isAtRest)
    }

    @Test("A piece grown or turned is not at rest, and the older styles never grow or turn")
    func restReadsScaleAndRotation() {
        var pose = TextRevealPose()
        #expect(pose.isAtRest)
        pose.scale = 1.2
        #expect(!pose.isAtRest)
        pose.scale = 1
        pose.rotation = 3
        #expect(!pose.isAtRest)
        for style in [TextRevealStyle.riseAndFade, .maskReveal, .blurIn, .trackIn, .wipe, .swingIn] {
            let reveal = TextReveal(style: style, unit: .word)
            for ms in [0, 100, 300, 600] {
                let pose = reveal.pose(rank: 0, atElapsedMS: ms)
                #expect(pose.scale == 1 && pose.rotation == 0, "\(style) at \(ms) ms")
            }
        }
    }

    @Test("A pop, a slam and a spin land on their beat like every other style")
    func newStylesLandOnTheBeat() {
        for style in [TextRevealStyle.popIn, .slamIn, .spinIn] {
            let reveal = TextReveal(style: style, unit: .word)
            let arrives = reveal.arrivalMS(count: 3)
            #expect(arrives > 2 * reveal.staggerMS, "\(style)")
            #expect(arrives <= 2 * reveal.staggerMS + reveal.lengthMS, "\(style)")
        }
    }

    @Test("An agent asks for a pop, a slam or a spin by name")
    func agentNamesTheNewStyles() throws {
        for name in ["popIn", "slamIn", "spinIn"] {
            let json = #"{"text":"Hit","x":0,"y":0,"reveal":{"style":"\#(name)","unit":"letter","landSeconds":2}}"#
            let request = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(json.utf8)))
            guard case .addText(_, let text) = try request.get() else {
                Issue.record("\(name) refused")
                continue
            }
            #expect(text.type.reveal?.style?.rawValue == name)
        }
    }

    // MARK: Tracking keyed

    static func withTitle(_ string: String = "Hello", alignment: TextAlign? = nil) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        var content = TextContent(string: string, fontSize: 100)
        content.alignment = alignment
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

    @Test("Tracking is a value a text keys, in thousandths of an em the way Photoshop counts it")
    func trackingIsKeyable() {
        let (doc, id) = Self.withTitle()
        let title = doc.layer(id: id)
        #expect(title?.keyableProperties.contains(.motion(.tracking)) == true)
        #expect(Self.number(MotionProperty.tracking.current(of: title!)) == 0)
        #expect(MotionProperty.tracking.title == "Tracking")
        var tracked = title!
        var words = TextContent(string: "Hello", fontSize: 100)
        words.tracking = -0.03
        tracked.content = .text(words)
        #expect(abs((Self.number(MotionProperty.tracking.current(of: tracked)) ?? 0) + 30) < 0.0001)
    }

    @Test("A line tracks out between two keys, and its box widens so the words never wrap")
    func lineTracksOutBetweenKeys() {
        var (doc, id) = Self.withTitle("Hello", alignment: .center)
        doc.startKeying(layerID: id, .motion(.tracking), atDocumentTimeMS: 1000)
        doc.setKeyedValue(.number(300), layerID: id, .motion(.tracking), atDocumentTimeMS: 3000)
        let before = doc.drawn(atTimeMS: 1000).layer(id: id)
        let between = doc.drawn(atTimeMS: 2000).layer(id: id)
        let after = doc.drawn(atTimeMS: 4000).layer(id: id)
        #expect((before?.text?.tracking ?? 0) == 0)
        let mid = between?.text?.tracking ?? 0
        #expect(mid > 0 && mid < 0.3)
        #expect(abs((after?.text?.tracking ?? 0) - 0.3) < 0.0001)
        // Five letters, each 0.3 em further apart at 100 pt: 150 points wider,
        // spread about the middle for centred words.
        let wide = after?.frame ?? .zero
        #expect(abs(wide.width - 550) < 0.5)
        #expect(abs(wide.midX - 300) < 0.5, "centred words widen about their middle")
        #expect(abs((before?.frame.width ?? 0) - 400) < 0.5)
        // The document itself is untouched outside the moment drawn.
        #expect(doc.layer(id: id)?.frame.width == 400)
    }

    @Test("Words set to the left widen to the right, and to the right widen to the left")
    func trackingWidensAwayFromTheAlignedEdge() {
        var (left, leftID) = Self.withTitle("Hello", alignment: .left)
        left.startKeying(layerID: leftID, .motion(.tracking), atDocumentTimeMS: 0)
        left.setKeyedValue(.number(100), layerID: leftID, .motion(.tracking), atDocumentTimeMS: 1000)
        let leftBox = left.drawn(atTimeMS: 2000).layer(id: leftID)?.frame ?? .zero
        #expect(abs(leftBox.minX - 100) < 0.5)
        #expect(abs(leftBox.width - 450) < 0.5)

        var (right, rightID) = Self.withTitle("Hello", alignment: .right)
        right.startKeying(layerID: rightID, .motion(.tracking), atDocumentTimeMS: 0)
        right.setKeyedValue(.number(100), layerID: rightID, .motion(.tracking), atDocumentTimeMS: 1000)
        let rightBox = right.drawn(atTimeMS: 2000).layer(id: rightID)?.frame ?? .zero
        #expect(abs(rightBox.maxX - 500) < 0.5)
        #expect(abs(rightBox.width - 450) < 0.5)
    }

    @Test("A tracking key is clamped to what a person may set")
    func trackingKeyIsClamped() {
        var (doc, id) = Self.withTitle()
        doc.startKeying(layerID: id, .motion(.tracking), atDocumentTimeMS: 0)
        doc.setKeyedValue(.number(5000), layerID: id, .motion(.tracking), atDocumentTimeMS: 1000)
        let tracking = doc.drawn(atTimeMS: 2000).layer(id: id)?.text?.tracking ?? 0
        #expect(tracking <= TextContent.trackingRange.upperBound)
    }

    @Test("An agent keys tracking with set_keys")
    func agentKeysTracking() throws {
        let id = UUID()
        let json = #"{"layer":"\#(id.uuidString)","property":"tracking","keys":[{"seconds":0,"value":0},{"seconds":1,"value":400}]}"#
        let request = AgentTools.request(tool: "set_keys", arguments: try AgentJSON.parse(Data(json.utf8)))
        if case .failure(let error) = request { Issue.record("refused: \(error.message)") }
    }

    // MARK: Hollow letters

    @Test("Hollow letters are an outline as a share of the type size, and an agent asks with true or a number")
    func hollowLetters() throws {
        var text = TextContent(string: "LOUD", fontSize: 200)
        #expect(text.hollow == nil)
        text.hollow = 0.04
        #expect(abs(text.hollowPoints - 8) < 0.0001)

        func setting(_ json: String) throws -> AgentTypeSetting? {
            let request = AgentTools.request(tool: "add_text", arguments: try AgentJSON.parse(Data(json.utf8)))
            guard case .addText(_, let text) = try request.get() else { return nil }
            return text.type
        }
        #expect(try setting(#"{"text":"LOUD","x":0,"y":0,"hollow":true}"#)?.hollow == TextContent.defaultHollow)
        #expect(try setting(#"{"text":"LOUD","x":0,"y":0,"hollow":0.06}"#)?.hollow == 0.06)
        #expect(try setting(#"{"text":"LOUD","x":0,"y":0,"hollow":false}"#)?.hollow == 0, "false fills the letters again")
        var filled = TextContent(string: "LOUD", fontSize: 200)
        filled.hollow = 0.05
        var off = AgentTypeSetting()
        off.hollow = 0
        _ = off.apply(to: &filled)
        #expect(filled.hollow == nil)
        var on = AgentTypeSetting()
        on.hollow = 9
        _ = on.apply(to: &filled)
        #expect((filled.hollow ?? 0) <= TextContent.hollowRange.upperBound)
    }

    @Test("A hollow text survives saving")
    func hollowSaves() throws {
        var text = TextContent(string: "LOUD", fontSize: 200)
        text.hollow = 0.05
        let data = try JSONEncoder().encode(text)
        let back = try JSONDecoder().decode(TextContent.self, from: data)
        #expect(back.hollow == 0.05)
    }
}
