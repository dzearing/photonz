import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// Words read back off a capture keep the letter spacing they were set with,
/// so small spaced-out capitals (LOOP, HEARTBEAT, RIGHT NOW) come back as
/// wide as they were rather than bunched up at the left of where they stood.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("Retyped words keep their letter spacing")
struct RetypedWordsKeepTheirSpacingTests {

    private func inkWidth(_ text: TextContent, scale: CGFloat = 2) throws -> CGFloat {
        let box = TextRasterizer.naturalSize(text)
        let image = try #require(TextRasterizer.rasterize(text, size: box, scale: scale))
        let bytes = try #require(LayerSeparator.read(image))
        var coverage = [Double](repeating: 0, count: image.width * image.height)
        for p in coverage.indices { coverage[p] = Double(bytes[p * 4 + 3]) / 255 }
        let mask = TextReading.Mask(width: image.width, height: image.height, coverage: coverage)
        return try #require(mask.inkBounds()).width / scale
    }

    private func label(_ string: String, tracking: CGFloat?) -> TextContent {
        var text = TextContent(string: string, fontName: "SF Pro", fontSize: 24,
                               colorHex: "#FFFFFF", weight: .semibold)
        text.tracking = tracking
        text.staysOnOneLine = true
        return text
    }

    @Test func spacedCapitalsGetTheirSpacingBack() throws {
        let wide = try inkWidth(label("HEARTBEAT", tracking: 0.12))
        let found = try #require(TextReader.trackingToFill(label("HEARTBEAT", tracking: nil),
                                                           inkWidth: wide, scale: 2))
        #expect(abs(found - 0.12) < 0.02, "\(found)")
    }

    @Test func wordsSetPlainGetNoSpacing() throws {
        let plain = try inkWidth(label("Healthy", tracking: nil))
        #expect(TextReader.trackingToFill(label("Healthy", tracking: nil), inkWidth: plain, scale: 2) == nil)
    }

    @Test func aFewPerCentShortIsLeftAsItIs() throws {
        // The system font's optical size leaves retyped words up to about 8 per
        // cent short of the capture's (`ReadSizeGroundTruthTests`); that is a
        // known, accepted difference and not spacing.
        let plain = try inkWidth(label("Capture Region", tracking: nil))
        #expect(TextReader.trackingToFill(label("Capture Region", tracking: nil),
                                          inkWidth: plain * 1.07, scale: 2) == nil)
    }

    @Test func oneLetterHasNoSpacingToFind() throws {
        let one = try inkWidth(label("A", tracking: nil))
        #expect(TextReader.trackingToFill(label("A", tracking: nil), inkWidth: one * 1.5, scale: 2) == nil)
    }
}
