import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Which read-back runs of words sit on one line of the picture: the same
/// colour, the same line, and no wider apart than the line is tall. Those
/// come back in one weight.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("Words read back on one line are found as one line")
struct WordsOnOneLineTests {

    private func member(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 30,
                        _ color: String = "#FFFFFF") -> TextReading.LineMember {
        TextReading.LineMember(frame: CGRect(x: x, y: y, width: w, height: h), colorHex: color)
    }

    @Test func wordsSideBySideAreOneLine() {
        // "Two" "captures picked" "(Photonz" with word spaces between.
        let lines = TextReading.lines(of: [member(0, 100, 50), member(58, 101, 180), member(246, 100, 110)])
        #expect(lines == [[0, 1, 2]])
    }

    @Test func aLineBelowIsAnotherLine() {
        let lines = TextReading.lines(of: [member(0, 100, 50), member(0, 140, 80)])
        #expect(lines.isEmpty)
    }

    @Test func anotherColourIsAnotherThing() {
        let lines = TextReading.lines(of: [member(0, 100, 50), member(58, 100, 80, 30, "#888888")])
        #expect(lines.isEmpty)
    }

    @Test func aColumnAwayIsNotTheSameLine() {
        // A label and its value at the far side of a row.
        let lines = TextReading.lines(of: [member(0, 100, 120), member(600, 100, 40)])
        #expect(lines.isEmpty)
    }

    @Test func runsWithNothingToSayAreLeftOut() {
        let lines = TextReading.lines(of: [member(0, 100, 50), nil, member(58, 100, 80)])
        #expect(lines == [[0, 2]])
    }
}
