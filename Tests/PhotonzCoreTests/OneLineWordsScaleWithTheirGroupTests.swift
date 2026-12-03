import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A set rebuilt from a capture, resized as a whole: its words stay on one
/// line, so a box made smaller around them used to cut every one short with
/// an ellipsis ("Spa…", "I w…t to lea…" on 2026-12-03,
/// `a-rebuilt-screen-stays-whole-and-readable-when-i`). Words that stay on one
/// line now grow and shrink with the group, the way the boxes around them do.
@Suite("One line words inside a group scale with it")
struct OneLineWordsScaleWithTheirGroupTests {

    static func set() -> (group: Layer, words: UUID, paragraph: UUID) {
        var label = TextContent(string: "Spanish", fontSize: 20)
        label.staysOnOneLine = true
        let words = Layer(name: "Spanish", content: .text(label), frame: CGRect(x: 20, y: 20, width: 80, height: 28))
        let card = Layer(name: "Card", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                         frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let note = Layer(name: "Note", content: .text(TextContent(string: "A paragraph that wraps", fontSize: 14)),
                         frame: CGRect(x: 20, y: 60, width: 160, height: 30))
        let group = Layer(name: "Pieces", content: .group(GroupContent(children: [card, words, note])),
                          frame: .zero)
        return (group, words.id, note.id)
    }

    @Test("Halved, the set's one line words are half the size, so they still fit their box and are never cut short")
    func halvedWordsHalve() throws {
        let s = Self.set()
        let resized = s.group.resized(to: CGRect(x: 0, y: 0, width: 100, height: 50))
        let words = try #require(resized.children.first { $0.id == s.words })
        #expect(abs((words.text?.fontSize ?? 0) - 10) < 0.001)
        // The letters' share halves; the margin the words are drawn inside
        // stays as it is, so a box that hugged its words still hugs them.
        // and never narrower than the words measure at their new size.
        let text = try #require(words.text)
        #expect(words.frame.width >= (80 - TextMeasurement.slack) / 2 + TextMeasurement.slack - 0.001)
        #expect(words.frame.width >= TextMeasurement.size(of: text).width - 0.001)
        #expect(words.frame.width < 60)
    }

    @Test("Grown, they grow")
    func grownWordsGrow() throws {
        let s = Self.set()
        let resized = s.group.resized(to: CGRect(x: 0, y: 0, width: 300, height: 150))
        let words = try #require(resized.children.first { $0.id == s.words })
        #expect(abs((words.text?.fontSize ?? 0) - 30) < 0.001)
    }

    @Test("Stretched one way only, they take the smaller of the two so they still fit")
    func stretchedTakesTheSmaller() throws {
        let s = Self.set()
        let resized = s.group.resized(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let words = try #require(resized.children.first { $0.id == s.words })
        #expect(abs((words.text?.fontSize ?? 0) - 10) < 0.001)
    }

    @Test("Words that wrap keep their size and re-wrap, as before")
    func paragraphsKeepTheirSize() throws {
        let s = Self.set()
        let resized = s.group.resized(to: CGRect(x: 0, y: 0, width: 100, height: 50))
        let note = try #require(resized.children.first { $0.id == s.paragraph })
        #expect(note.text?.fontSize == 14)
    }
}
