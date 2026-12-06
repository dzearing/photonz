import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A chip with a marker at its front (an accent dot or stripe, an error,
/// warning, done or info icon, two-tone's tab) keeps that room for the marker
/// while its caption is TYPED, not only once it is committed.
///
/// The reported bug (2026-12-05): draw an arrow after picking Marker Warning,
/// and the empty field's hint "Caption, Esc to skip" and its blinking caret
/// sat 7.4 points in from the bubble's left edge, on top of the warning icon.
/// Typed letters were fine: they go through `textInset`, which already moves
/// the words over by the marker's room. The empty field used the bare padding.
@Suite("Caption marker while typing")
struct CaptionMarkerDraftTests {

    private static let markers: [ChipMarker] = [.none, .accent, .error, .warning, .success, .info]

    private func caption(style: ChipStyle?, marker: ChipMarker, size: CGFloat = 20) -> AnnotationContent {
        var content = AnnotationContent(shape: .arrow, strokeWidth: 4, colorHex: "#FF3B30")
        content.captionFontSize = size
        content.caption = ""
        if let style { content.applyChipStyle(style) }
        content.chipMarker = marker
        return content
    }

    /// Every style with a marker that draws something at its front.
    private var marked: [(ChipStyle, ChipMarker)] {
        ChipStyle.allCases.flatMap { style in Self.markers.map { (style, $0) } }
            .filter { caption(style: $0.0, marker: $0.1).captionLeadWidth > 0 }
    }

    @Test("styles that take a marker are covered: Solid, Paper, Spec and Two-tone at least")
    func coverage() {
        let styles = Set(marked.map(\.0))
        for style in [ChipStyle.solid, .paper, .spec, .twotone] {
            #expect(styles.contains(style), "\(style) takes no marker room, so nothing here checks it")
        }
    }

    @Test("an empty field's words start after the marker, at the same gap a long caption's do")
    func emptyDraftClearsTheMarker() {
        for (style, marker) in marked {
            for size: CGFloat in [14, 20, 32] {
                let c = caption(style: style, marker: marker, size: size)
                let pill = CaptionMetrics.hintPillSize(hintWidth: 140, in: c)
                let inset = CaptionMetrics.draftInset(for: "", in: c)
                guard let box = CaptionMetrics.markerBox(in: c, pillSize: pill) else {
                    Issue.record("\(style) \(marker) takes lead room but draws no marker")
                    continue
                }
                #expect(inset >= box.maxX,
                        "\(style) \(marker) at \(size): the empty field's words start \(inset) in, inside the marker that ends at \(box.maxX)")
                // A caption long enough to fill its pill starts where the empty
                // field does, give or take its first letter's side bearing,
                // which an empty field cannot know.
                for long in ["A caption long enough to need its whole pill", "Save button 48 pt",
                             "Login fails here"] {
                    let words = CaptionMetrics.textInset(for: long, in: c)
                    #expect(abs(words - inset) <= 1.5,
                        "\(style) \(marker) at \(size): committed words start \(words) in, the empty field \(inset)")
                }
            }
        }
    }

    @Test("a field of nothing but spaces is still an empty field, after the marker")
    func spacesOnlyDraftClearsTheMarker() {
        for (style, marker) in marked {
            let c = caption(style: style, marker: marker)
            #expect(CaptionMetrics.draftInset(for: "  ", in: c) == CaptionMetrics.draftInset(for: "", in: c))
        }
    }

    @Test("the hint's bubble is as wide as the hint plus the marker's room")
    func hintBubbleHasRoomForTheMarker() {
        for (style, marker) in marked {
            let c = caption(style: style, marker: marker)
            let pill = CaptionMetrics.hintPillSize(hintWidth: 140, in: c)
            let inset = CaptionMetrics.draftInset(for: "", in: c)
            let room = inset + 140 + c.captionPadding
            #expect(pill.width >= room,
                    "\(style) \(marker): a \(pill.width) bubble cannot hold a 140 point hint from \(inset) in")
            #expect(pill.height == CaptionMetrics.pillSize(for: "", in: c).height)
        }
    }

    @Test("typed words keep the inset they had: the committed pill's")
    func typedDraftUsesTheCommittedInset() {
        for (style, marker) in marked + [(.solid, .none)] {
            let c = caption(style: style, marker: marker)
            for draft in ["S", "Save it", "Save it\n", "Go\nx"] {
                #expect(CaptionMetrics.draftInset(for: draft, in: c)
                        == CaptionMetrics.textInset(for: draft, in: c))
            }
        }
    }

    @Test("a chip with no marker types an empty field where its words will start")
    func unmarkedEmptyDraftIsUnchanged() {
        for style in [ChipStyle?.none, .today, .solid, .glass] {
            let c = caption(style: style, marker: .none)
            #expect(CaptionMetrics.draftInset(for: "", in: c) == c.captionPadding + TextRasterizer.frameInset)
            #expect(CaptionMetrics.markerBox(in: c, pillSize: CGSize(width: 120, height: 30)) == nil)
            #expect(CaptionMetrics.hintPillSize(hintWidth: 140, in: c).width
                    == max(CaptionMetrics.pillSize(for: "", in: c).width, 140 + 2 * c.captionPadding + 4))
            let long = "A caption long enough to need its whole pill"
            #expect(abs(CaptionMetrics.textInset(for: long, in: c) - CaptionMetrics.draftInset(for: "", in: c)) <= 1.5)
        }
    }

    @Test("the marker box is where the chip rasterizer draws the marker")
    func markerBoxIsTheDrawnMarker() throws {
        let c = caption(style: .solid, marker: .warning)
        let pill = CGSize(width: 120, height: 30)
        let box = try #require(CaptionMetrics.markerBox(in: c, pillSize: pill))
        let look = try #require(c.chipLook)
        let drawn = look.layout(in: CGRect(origin: .zero, size: pill),
                                fontSize: c.captionFontSize, padding: c.captionPadding)
        #expect(box == drawn.icon)
    }

    @Test("the next letter lands after the marker, at the end of the line typed so far")
    func nextLetterFollowsTheWords() {
        for (style, marker) in marked + [(.solid, .none)] {
            let c = caption(style: style, marker: marker)
            let empty = CaptionMetrics.hintPillSize(hintWidth: 140, in: c)
            #expect(CaptionMetrics.nextLetterX(for: "", in: c, pillSize: empty)
                    == CaptionMetrics.draftInset(for: "", in: c))
            var last: CGFloat = 0
            for draft in ["Save", "Save it", "Save it now please"] {
                let pill = CaptionMetrics.pillSize(for: draft, in: c)
                let x = CaptionMetrics.nextLetterX(for: draft, in: c, pillSize: pill)
                #expect(x > CaptionMetrics.textInset(for: draft, in: c))
                #expect(x <= pill.width - c.captionPadding + 1, "\(style) \(marker) \(draft): \(x) past \(pill.width)")
                if let box = CaptionMetrics.markerBox(in: c, pillSize: pill) { #expect(x > box.maxX) }
                #expect(x > last || draft == "Save")
                last = x
            }
            // A bare Return waits in the middle of the room after the marker.
            let two = CaptionMetrics.pillSize(for: "Go\n", in: c)
            #expect(abs(CaptionMetrics.nextLetterX(for: "Go\n", in: c, pillSize: two)
                        - (two.width + c.captionLeadWidth) / 2) < 0.001)
        }
    }
}
