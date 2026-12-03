import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Simplify, for a hero shot: the pieces somebody picked go out of sight and
/// every line of words in the set gets bigger, each from where it starts and
/// on the line it sits on (`take-an-app-s-screen-apart-into-clean-pieces-tha`).
@Suite("A rebuilt set simplifies for a hero shot in one step")
struct SimplifyPiecesTests {

    @Test("The picked pieces go out of sight and nothing else does")
    func picksAreHidden() {
        var r = PullApartTests.rebuilt()
        r.doc.simplify(groupID: r.group, hiding: [r.card])
        #expect(r.doc.layer(id: r.card)?.isVisible == false)
        #expect(r.doc.layer(id: r.title)?.isVisible == true)
        #expect(r.doc.layer(id: r.base)?.isVisible == true)
    }

    @Test("The words get a quarter bigger, from their left edge, on their own line")
    func wordsGrow() throws {
        var r = PullApartTests.rebuilt()
        r.doc.simplify(groupID: r.group, hiding: [])
        let title = try #require(r.doc.layer(id: r.title))
        #expect(title.text?.fontSize == CGFloat(26 * Simplify.typeScale))
        #expect(title.frame.minX == 40)
        #expect(abs(title.frame.midY - (120 + 17)) < 0.001)
        #expect(abs(title.frame.width - 140 * Simplify.typeScale) < 0.001)
        // Inside a card too.
        #expect(r.doc.layer(id: r.label)?.text?.fontSize == CGFloat(26 * Simplify.typeScale))
    }

    @Test("Words that are hidden are left as they were")
    func hiddenWordsDoNotGrow() {
        var r = PullApartTests.rebuilt()
        r.doc.simplify(groupID: r.group, hiding: [r.title])
        #expect(r.doc.layer(id: r.title)?.text?.fontSize == 26)
    }

    @Test("Nothing outside the set is touched, even when it is picked")
    func outsideIsLeftAlone() {
        var r = PullApartTests.rebuilt()
        let before = r.doc.layer(id: r.outside)
        r.doc.simplify(groupID: r.group, hiding: [r.outside])
        #expect(r.doc.layer(id: r.outside) == before)
    }

    @Test("The set itself and its capture are never hidden by it")
    func theSetStays() {
        var r = PullApartTests.rebuilt()
        r.doc.simplify(groupID: r.group, hiding: [r.group, r.base])
        #expect(r.doc.layer(id: r.group)?.isVisible == true)
        #expect(r.doc.layer(id: r.base)?.isVisible == true)
    }

    @Test("It applies to a set with words or pieces in it, not to a lone picture")
    func appliesToSets() {
        let r = PullApartTests.rebuilt()
        #expect(r.doc.canSimplify(groupID: r.group))
        #expect(!r.doc.canSimplify(groupID: r.base))
    }
}

/// Simplify on a real rebuild: the Settings capture rebuilt as pieces on
/// 2026-12-03 split "Another Photonz" and "Capture Full Screen" into runs that
/// touch, and grown each from its own left edge they ran into one another
/// (`a-rebuilt-screen-stays-whole-and-readable-when-i`). The frames are the
/// ones that rebuild landed.
@Suite("Simplify never grows one line of words into another")
struct SimplifyKeepsWordsApartTests {

    struct Fixture {
        var doc: PhotonzDocument
        let group: UUID
        let ids: [String: UUID]
    }

    static func settings() -> Fixture {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        var ids: [String: UUID] = [:]
        func words(_ key: String, _ string: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                   size: CGFloat = 19) -> Layer {
            let layer = Layer(name: string, content: .text(TextContent(string: string, fontSize: size)),
                              frame: CGRect(x: x, y: y, width: w, height: h))
            ids[key] = layer.id
            return layer
        }
        func picture(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Layer {
            let layer = Layer(name: key, content: .image(ImageRef(pixelSize: CGSize(width: w * 2, height: h * 2))),
                              frame: CGRect(x: x, y: y, width: w, height: h))
            ids[key] = layer.id
            return layer
        }
        let base = picture("base", 204, 0, 1512, 1080)
        let pieces = [
            base,
            words("full", "Capture Full", 492, 365, 111, 27),
            words("screen", "Screen", 600, 365, 66, 27),
            picture("keys", 872, 369, 45, 16),
            words("another", "Another", 991, 353, 75, 28, size: 19.2),
            words("photonz", "Photonz", 1064, 353, 77, 28, size: 19.2),
            words("answers", "answers", 991, 375, 77, 28, size: 19.2),
            words("region", "Capture Region", 492, 440, 141, 27),
            words("another2", "Another", 991, 427, 75, 28, size: 19.2),
            words("photonz2", "Photonz", 1064, 427, 77, 28, size: 19.2),
            words("ask", "Ask", 1612, 9, 29, 20, size: 13.3),
            picture("askIcon", 1642, 12, 17, 9),
        ]
        let group = Layer(name: "Settings pieces", content: .group(GroupContent(children: pieces)),
                          frame: .zero)
        doc.layers = [group]
        return Fixture(doc: doc, group: group.id, ids: ids)
    }

    /// Every pair of things showing in the set that now run into each other:
    /// two that were clear of each other and overlap now, or two whose boxes
    /// already touched (two runs of one phrase, two lines of one label) and
    /// now overlap further, along the way they sit apart, than growing both
    /// by `grown` would make of it.
    static func newOverlaps(before: PhotonzDocument, after: PhotonzDocument, group: UUID,
                            grown: Double = Simplify.typeScale) -> [String] {
        let old = before.layer(id: group)?.group?.children ?? []
        let new = after.layer(id: group)?.group?.children ?? []
        var out: [String] = []
        for i in new.indices where new[i].isVisible && i > 0 {
            for j in new.indices where j > i && new[j].isVisible {
                let was = old[i].frame.intersection(old[j].frame)
                let now = new[i].frame.intersection(new[j].frame)
                guard !now.isNull, now.width > 0.25, now.height > 0.25 else { continue }
                guard !was.isNull, was.width > 0, was.height > 0 else {
                    out.append("\(new[i].name) / \(new[j].name)")
                    continue
                }
                let rise = min(old[i].frame.height, old[j].frame.height)
                let sameLine = was.height >= rise * 0.5
                let grew = sameLine ? now.width > was.width * grown + 0.5 : now.height > was.height * grown + 0.5
                if grew { out.append("\(new[i].name) / \(new[j].name)") }
            }
        }
        return out
    }

    @Test("No two lines of words on the Settings capture run into each other, or into the pieces beside them")
    func nothingOverprints() {
        let s = Self.settings()
        var after = s.doc
        after.simplify(groupID: s.group, hiding: [])
        #expect(Self.newOverlaps(before: s.doc, after: after, group: s.group) == [])
    }

    @Test("Runs that are one phrase grow as one: the space between Another and Photonz grows with the words")
    func aPhraseGrowsAsOne() throws {
        let s = Self.settings()
        var after = s.doc
        after.simplify(groupID: s.group, hiding: [])
        let another = try #require(after.layer(id: s.ids["another"]!))
        let photonz = try #require(after.layer(id: s.ids["photonz"]!))
        let scale = CGFloat(Simplify.typeScale)
        #expect(another.text?.fontSize == CGFloat(19.2) * scale)
        #expect(photonz.text?.fontSize == CGFloat(19.2) * scale)
        #expect(another.frame.minX == 991)
        // Photonz keeps its place in the phrase, scaled from where the phrase starts.
        #expect(abs(photonz.frame.minX - (991 + (1064 - 991) * scale)) < 0.01)
        // The line under it stays under it.
        let answers = try #require(after.layer(id: s.ids["answers"]!))
        #expect(answers.frame.midY > another.frame.midY + 20)
    }

    @Test("A label right up against something that is not words, with no room to grow, is left exactly as it was")
    func stopsShortOfItsNeighbour() throws {
        let s = Self.settings()
        var after = s.doc
        after.simplify(groupID: s.group, hiding: [])
        let ask = try #require(after.layer(id: s.ids["ask"]!))
        #expect(ask.frame == CGRect(x: 1612, y: 9, width: 29, height: 20))
        #expect(ask.text?.fontSize == 13.3)
    }

    @Test("A grown line is as wide as its words measure, so one that stays on one line is never cut short with an ellipsis")
    func wideEnoughForItsWords() throws {
        let s = Self.settings()
        var after = s.doc
        // Type that measures a tenth wider than it scales, as a face's own
        // spacing can at a new size.
        let measure: (TextContent) -> CGFloat = { text in
            CGFloat(text.string.count) * text.fontSize * 0.6
        }
        after.simplify(groupID: s.group, hiding: [], measure: measure)
        for key in ["full", "screen", "another", "photonz", "answers", "region"] {
            let layer = try #require(after.layer(id: s.ids[key]!))
            let text = try #require(layer.text)
            if text.fontSize > 19.2 {
                #expect(layer.frame.width >= measure(text) - 0.01, "\(key) is \(layer.frame.width) wide for \(measure(text))")
            }
        }
        #expect(Self.newOverlaps(before: s.doc, after: after, group: s.group) == [])
    }

    @Test("A line never grows over words the rebuild left painted on the capture")
    func neverOverThePlate() throws {
        var s = Self.settings()
        // "Record Screen / Video...": the rebuild lifted Record and Video...,
        // and left "Screen /" painted on the capture between them.
        let record = Layer(name: "Record", content: .text(TextContent(string: "Record", fontSize: 19)),
                           frame: CGRect(x: 492, y: 514, width: 67, height: 27))
        let video = Layer(name: "Video...", content: .text(TextContent(string: "Video...", fontSize: 19)),
                          frame: CGRect(x: 633, y: 514, width: 72, height: 27))
        s.doc.updateLayer(id: s.group) { layer in
            guard var group = layer.group else { return }
            group.children += [record, video]
            layer.content = .group(group)
        }
        // The capture, one pixel a point: a dark page, the words painted out
        // where they were lifted, "Screen /" still there in light ink.
        let (w, h) = (1512, 1080)
        var samples = [UInt8](repeating: 40, count: w * h)
        for y in 520..<536 { for x in stride(from: 566, to: 627, by: 3) { samples[y * w + (x - 204)] = 225 } }
        let plate = LumaField(width: w, height: h, samples: samples)
        var after = s.doc
        after.simplify(groupID: s.group, hiding: [], plate: plate)
        let grown = try #require(after.layer(id: record.id))
        #expect(grown.frame.maxX <= 566)
        // Words with plain page around them still grow.
        #expect(after.layer(id: s.ids["region"]!)?.text?.fontSize == CGFloat(19 * Simplify.typeScale))
        #expect(after.layer(id: video.id)?.text?.fontSize == CGFloat(19 * Simplify.typeScale))
    }

    @Test("Pressed twice it still never runs words together")
    func twiceStillApart() {
        let s = Self.settings()
        var after = s.doc
        after.simplify(groupID: s.group, hiding: [])
        after.simplify(groupID: s.group, hiding: [])
        #expect(Self.newOverlaps(before: s.doc, after: after, group: s.group,
                                 grown: Simplify.typeScale * Simplify.typeScale) == [])
    }
}
