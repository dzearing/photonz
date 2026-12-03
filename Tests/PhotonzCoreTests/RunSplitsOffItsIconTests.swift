import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A run that starts with an icon (a disclosure chevron, a coloured dot, a
/// sidebar glyph) set off from its words by more than a word space comes
/// apart into the icon and the words, so the words can be read back as text
/// and the icon stays a picture of its own.
///
/// Measured on this app's editor window at 2x: the chevron in front of
/// "Layers" stands 12 px off the L on a 24 px run (half its height), while the
/// letters inside a word sit 1 to 3 px apart and a word space is about a third
/// of the run's height.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("A run splits off the icon in front of its words")
struct RunSplitsOffItsIconTests {

    /// A mask `width` x `height` with ink in the given column ranges, rows
    /// `rows` (all rows when nil).
    private func mask(width: Int, height: Int,
                      _ columns: [(Range<Int>, Range<Int>?)]) -> [UInt8] {
        var ink = [UInt8](repeating: 0, count: width * height)
        for (xs, rows) in columns {
            for y in rows ?? 0..<height { for x in xs { ink[y * width + x] = 1 } }
        }
        return ink
    }

    private typealias Box = TextRunSweep.Box

    @Test func aChevronHalfTheRunsHeightAwayComesOff() {
        // A 24 px run: an 18 px chevron, a 12 px gap, then letters 1 to 2 px apart.
        let ink = mask(width: 110, height: 30, [
            (2..<20, 6..<20), (32..<43, 3..<24), (44..<55, 3..<24), (56..<81, 8..<24), (83..<102, 8..<28),
        ])
        let run = Box(x0: 2, y0: 3, x1: 101, y1: 27)
        let parts = TextRunSweep.splittingOffALeadingIcon(run, ink: ink, width: 110)
        #expect(parts.count == 2)
        #expect(parts.first.map { [$0.x0, $0.x1, $0.y0, $0.y1] } == [2, 19, 6, 19])
        #expect(parts.last.map { [$0.x0, $0.x1, $0.y0, $0.y1] } == [32, 101, 3, 27])
    }

    @Test func aWordSpaceIsNotAnIcon() {
        // "A list": a narrow capital, a third-of-the-height space, then a word.
        let ink = mask(width: 110, height: 30, [
            (2..<14, 3..<24), (22..<40, 3..<24), (41..<60, 3..<24), (61..<90, 3..<24),
        ])
        let run = Box(x0: 2, y0: 3, x1: 89, y1: 23)
        #expect(TextRunSweep.splittingOffALeadingIcon(run, ink: ink, width: 110).count == 1)
    }

    @Test func aLongFirstWordIsNotAnIcon() {
        // A word three times the run's height wide, then a wide gap.
        let ink = mask(width: 200, height: 30, [
            (2..<70, 3..<24), (84..<150, 3..<24),
        ])
        let run = Box(x0: 2, y0: 3, x1: 149, y1: 23)
        #expect(TextRunSweep.splittingOffALeadingIcon(run, ink: ink, width: 200).count == 1)
    }

    @Test func anIconWithNothingMuchAfterItStaysWhole() {
        // A glyph and one short mark: no words to read on their own.
        let ink = mask(width: 60, height: 30, [(2..<20, 3..<24), (32..<40, 3..<24)])
        let run = Box(x0: 2, y0: 3, x1: 39, y1: 23)
        #expect(TextRunSweep.splittingOffALeadingIcon(run, ink: ink, width: 60).count == 1)
    }
}
