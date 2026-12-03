import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// What a live window's own structure adds when its capture is taken apart.
///
/// The fixture is `Fixtures/settings-dark-2x.png`: this app's Settings window
/// in dark mode at 2x. Its three cards are 49,47,46 on a window of 44,41,40,
/// five levels apart, which the box sweep chains into one patch of colour, so
/// pixels alone never lift a card. The window said where its groups were; the
/// frames given here are a few pixels off the drawn edges on purpose, as a
/// group's frame often is.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("Taking a capture apart with the window's own structure")
struct SeparateWithTheWindowsStructureTests {

    private static let capture: CGImage? = {
        guard let url = Bundle.module.url(forResource: "Fixtures/settings-dark-2x",
                                          withExtension: "png"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ImageCodec.decode(data)
    }()

    /// The Capture Shortcuts card as drawn: x 40 to 999, y 340 to 973.
    static let shortcutsCard = CGRect(x: 40, y: 340, width: 960, height: 634)

    private static let structure = ScreenStructure(app: "Photonz", elements: [
        .init(kind: .window, role: "AXWindow", words: "Settings",
              frame: CGRect(x: 0, y: 0, width: 1040, height: 1184), depth: 0),
        .init(kind: .group, role: "AXGroup", words: nil,
              frame: CGRect(x: 43, y: 337, width: 954, height: 640), depth: 2),
        .init(kind: .group, role: "AXGroup", words: nil,
              frame: CGRect(x: 40, y: 158, width: 960, height: 66), depth: 2),
        // A group that is all window: no card there.
        .init(kind: .group, role: "AXGroup", words: nil,
              frame: CGRect(x: 20, y: 240, width: 400, height: 90), depth: 2),
    ])

    private static func separate(_ structure: ScreenStructure?) -> LayerSeparator.Result? {
        guard let capture else { return nil }
        return LayerSeparator.separate(capture, luma: EdgeMapAnalyzer.analyzeFully(capture).luma,
                                       gap: Double(AlignmentScan.visibleGap * 2), minElement: 20,
                                       structure: structure)
    }

    private static let plain = separate(nil)
    private static let withStructure = separate(structure)

    private func near(_ a: CGRect, _ b: CGRect, by slack: CGFloat = 1.5) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack
            && abs(a.maxX - b.maxX) <= slack && abs(a.maxY - b.maxY) <= slack
    }

    @Test func pixelsAloneNeverLiftTheCard() throws {
        let result = try #require(Self.plain)
        #expect(!result.boxes.contains { near($0.rect, Self.shortcutsCard, by: 6) })
    }

    @Test func theCardComesOutAtItsDrawnEdges() throws {
        let result = try #require(Self.withStructure)
        let card = try #require(result.boxes.first { near($0.rect, Self.shortcutsCard, by: 6) })
        #expect(near(card.rect, Self.shortcutsCard))
    }

    @Test func theRowsOnTheCardSitOnIt() throws {
        let result = try #require(Self.withStructure)
        let index = try #require(result.pieces.firstIndex { near($0.rect, Self.shortcutsCard, by: 6) })
        let node = try #require(result.nested.first { $0.index == index })
        // Six rows of labels, keys and notes.
        #expect(node.children.count >= 12)
    }

    @Test func theSpaceTheCardLeftIsWindowAgain() throws {
        let result = try #require(Self.withStructure)
        let pixels = try #require(LayerSeparator.read(result.background))
        // Between two rows, off every word: card colour before, window after.
        let i = (420 * 1040 + 500) * 4
        #expect(abs(Int(pixels[i]) - 44) <= 1 && abs(Int(pixels[i + 1]) - 41) <= 1)
    }

    @Test func theOneRowCardKeepsItsSwitchInsideItsOwnCorners() throws {
        // The switch is still on it, so it comes out as pixels: clear past
        // its rounded corners, solid inside.
        let result = try #require(Self.withStructure)
        let card = try #require(result.boxes.first { near($0.rect, CGRect(x: 40, y: 156, width: 960, height: 72), by: 6) })
        let image = try #require(card.image)
        let pixels = try #require(LayerSeparator.read(image))
        #expect(pixels[3] == 0)
        let middle = ((image.height / 2) * image.width + 20) * 4
        #expect(pixels[middle + 3] == 255)
    }

    @Test func aBlankCardIsARealRoundedRectangle() throws {
        // A card three levels off its page with nothing on it, drawn with a
        // 20 px corner; the window's frame for it is 3 px off every side.
        let w = 600, h = 400
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                             bytesPerRow: w * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 44 / 255, green: 41 / 255, blue: 40 / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(CGColor(srgbRed: 47 / 255, green: 44 / 255, blue: 43 / 255, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 300, height: 150),
                               cornerWidth: 20, cornerHeight: 20, transform: nil))
        context.fillPath()
        let image = try #require(context.makeImage())
        let structure = ScreenStructure(app: "A", elements: [
            .init(kind: .group, role: "AXGroup", words: nil,
                  frame: CGRect(x: 97, y: 153, width: 306, height: 144), depth: 1),
        ])
        let result = try #require(LayerSeparator.separate(image, luma: EdgeMapAnalyzer.analyzeFully(image).luma,
                                                          structure: structure))
        // CG draws y up: the card is at y 150 to 299 from the top.
        let card = try #require(result.boxes.first)
        #expect(near(card.rect, CGRect(x: 100, y: 150, width: 300, height: 150)))
        guard case .shape(let shape) = card.body else {
            Issue.record("a blank card came out as pixels")
            return
        }
        #expect(abs(shape.fill.r * 255 - 47) < 1)
        #expect(abs(shape.radii.topLeft - 20) <= 3)
    }

    @Test func aGroupThatIsAllWindowLiftsNothing() throws {
        let result = try #require(Self.withStructure)
        #expect(!result.boxes.contains { $0.rect.intersects(CGRect(x: 20, y: 240, width: 400, height: 90))
            && $0.rect.height > 80 && $0.rect.maxY < 330 })
    }

    @Test func lineInkIsFoundInsideALabelsFrame() throws {
        let capture = try #require(Self.capture)
        let ink = TextRunSweep.sweep(in: EdgeMapAnalyzer.analyzeFully(capture).luma,
                                     gap: Double(AlignmentScan.visibleGap * 2), minElement: 20).ink
        // "Capture Shortcuts", given a frame with room round it.
        let box = try #require(LayerSeparator.inkBox(in: CGRect(x: 56, y: 285, width: 260, height: 40),
                                                     ink: ink, bounds: CGRect(x: 0, y: 0, width: 1040, height: 1184)))
        #expect(box.minX >= 56 && box.minX <= 66 && box.width > 200 && box.height < 34)
    }

    // MARK: The window's words for a run

    private func run(containing ink: CGRect) throws -> CGImage {
        let result = try #require(Self.plain)
        return try #require(result.runs.first { $0.rect.contains(ink) }?.image)
    }

    private func read(_ image: CGImage, knowing words: String?) -> String? {
        TextReader.readPage([TextReader.PageRun(image: image, knownWords: words)], captureScale: 2)
            .first?.outcome.reading?.string
    }

    @Test func theWindowsKeyGlyphsReplaceAMisreading() throws {
        let key = try run(containing: CGRect(x: 600, y: 383, width: 62, height: 19))
        // Recognition alone gives nothing back for this key (measured).
        #expect(read(key, knowing: "\u{21E7}\u{2318}3") == "\u{21E7}\u{2318}3")
    }

    @Test func wordsTheInkDoesNotSayAreNotUsed() throws {
        let label = try run(containing: CGRect(x: 60, y: 384, width: 233, height: 22))
        let told = read(label, knowing: "Close")
        #expect(told == read(label, knowing: nil))
        #expect(told?.contains("Capture") == true)
    }
}
