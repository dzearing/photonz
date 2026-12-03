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
