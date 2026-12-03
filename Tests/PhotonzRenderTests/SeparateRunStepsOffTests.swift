import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// A line of words whose tight margin grazes its own letters steps off them
/// and comes out, rather than staying baked into the capture.
///
/// The fixture is `Fixtures/settings-dark-2x.png`: this app's Settings window
/// in dark mode at 2x, a card of six shortcut rows. Opened from disk as a 1x
/// picture (which is how a 2x PNG without a resolution in it arrives), the
/// words are read with a 1x margin, and on eleven of the thirty-nine runs the
/// band just outside that margin catches the soft edge of a letter, so the
/// band is not one colour and the run used to stay in the picture: "Capture
/// Full Screen", "Capture Region" and "Show History" among them. Rebuild as
/// Pieces then had nothing to read and the words stayed a screenshot.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("A run of words steps off its own letters to come out")
struct SeparateRunStepsOffTests {

    private static let capture: CGImage? = {
        guard let url = Bundle.module.url(forResource: "Fixtures/settings-dark-2x",
                                          withExtension: "png"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ImageCodec.decode(data)
    }()

    /// Read the way the app reads a picture at 1x: the plain gap, a 10 px
    /// smallest element.
    private static let at1x: LayerSeparator.Result? = {
        guard let capture else { return nil }
        return LayerSeparator.separate(capture, luma: EdgeMapAnalyzer.analyzeFully(capture).luma,
                                       gap: Double(AlignmentScan.visibleGap), minElement: 10)
    }()

    /// And at 2x, the way a capture the app took itself is read.
    private static let at2x: LayerSeparator.Result? = {
        guard let capture else { return nil }
        return LayerSeparator.separate(capture, luma: EdgeMapAnalyzer.analyzeFully(capture).luma,
                                       gap: Double(AlignmentScan.visibleGap * 2), minElement: 20)
    }()

    private func cameOut(_ result: LayerSeparator.Result, _ line: CGRect) -> Bool {
        result.runs.contains { $0.rect.contains(line) }
    }

    @Test func theShortcutRowLabelsComeOutAt1x() throws {
        let result = try #require(Self.at1x)
        // Measured off the capture: the ink of each row's label.
        #expect(cameOut(result, CGRect(x: 60, y: 384, width: 233, height: 22)))   // Capture Full Screen
        #expect(cameOut(result, CGRect(x: 60, y: 490, width: 182, height: 23)))   // Capture Region
        #expect(cameOut(result, CGRect(x: 59, y: 595, width: 184, height: 21)))   // Record Screen
        #expect(cameOut(result, CGRect(x: 60, y: 912, width: 159, height: 22)))   // Show History
    }

    @Test func theShortcutKeysComeOutAt2x() throws {
        // At 1x the outlined shift arrow in front of each key is too faint to
        // count as ink, so the band around the rest of the key always catches
        // it and the keys stay in the picture (five runs, measured). At 2x the
        // arrow joins its key and the whole of it comes out.
        let result = try #require(Self.at2x)
        #expect(cameOut(result, CGRect(x: 600, y: 383, width: 62, height: 19)))
        #expect(cameOut(result, CGRect(x: 600, y: 489, width: 63, height: 19)))
        #expect(cameOut(result, CGRect(x: 597, y: 913, width: 64, height: 19)))
    }

    @Test func onlyTheKeysAndTheSwitchKnobStayBehind() throws {
        // At 1x: the knob and the five keys above; it was eleven runs before
        // a run could step off its own letters. At 2x: the knob alone.
        #expect(try #require(Self.at1x).skipped <= 6)
        #expect(try #require(Self.at2x).skipped <= 1)
    }

    @Test func nothingIsCutTwice() throws {
        // Stepping off never reaches into a neighbour: no two runs overlap.
        for result in [try #require(Self.at1x), try #require(Self.at2x)] {
            let rects = result.runs.map(\.rect)
            for (i, a) in rects.enumerated() {
                for b in rects[(i + 1)...] { #expect(!a.intersects(b), "\(a) overlaps \(b)") }
            }
        }
    }

    @Test func whatIsLeftMatchesTheCaptureAround() throws {
        // Where the Capture Full Screen label sat, the repaired capture is the
        // card's own flat grey: no ghost of the words.
        let result = try #require(Self.at1x)
        let pixels = try #require(LayerSeparator.read(result.background))
        let w = result.background.width
        var worst = 0
        for y in 384..<406 {
            for x in 60..<293 {
                let i = (y * w + x) * 4
                let card = [49, 47, 46]
                for c in 0..<3 { worst = max(worst, abs(Int(pixels[i + c]) - card[c])) }
            }
        }
        #expect(worst <= 6)
    }
}
