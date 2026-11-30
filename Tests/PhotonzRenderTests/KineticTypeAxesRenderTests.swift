import CoreGraphics
import CoreText
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Weight and width as dials, drawn (`KineticType.swift`, third pass): the
/// system face's width really narrows and widens its letters, a weight
/// between two named ones really is between them, and a keyed weight drawn
/// frame by frame never steps.
@Suite("Kinetic type: weight and width dials, drawn")
struct KineticTypeAxesRenderTests {

    /// How much ink, the summed alpha of every pixel, and how wide it runs.
    private func reading(_ text: TextContent) throws -> (ink: Int, width: Int) {
        let size = TextRasterizer.naturalSize(text)
        let image = try #require(TextRasterizer.rasterize(text, size: size))
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let context = try #require(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                             bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var ink = 0, minX = Int.max, maxX = -1
        for y in 0..<h {
            for x in 0..<w {
                let alpha = Int(data[(y * w + x) * 4 + 3])
                ink += alpha
                if alpha > 127 { minX = min(minX, x); maxX = max(maxX, x) }
            }
        }
        return (ink, maxX >= minX ? maxX - minX + 1 : 0)
    }

    @Test("The system face drawn narrower and wider really is narrower and wider")
    func widthDialNarrowsAndWidens() throws {
        let normal = TextContent(string: "Compressed", fontSize: 80, colorHex: "#000000", weight: .bold)
        var narrow = normal
        narrow.stretch = 70
        var wide = normal
        wide.stretch = 130
        let base = try reading(normal).width
        #expect(try reading(narrow).width < Int(Double(base) * 0.85))
        #expect(try reading(wide).width > Int(Double(base) * 1.15))
        // And the box measured for the words follows them.
        #expect(TextRasterizer.naturalSize(narrow).width < TextRasterizer.naturalSize(normal).width * 0.85)
        #expect(TextRasterizer.naturalSize(wide).width > TextRasterizer.naturalSize(normal).width * 1.15)
    }

    @Test("A width keeps the weight it is drawn at")
    func widthKeepsTheWeight() throws {
        var regular = TextContent(string: "Compressed", fontSize: 80, colorHex: "#000000")
        regular.stretch = 80
        var black = regular
        black.weightValue = 900
        let font = TextRasterizer.font(for: black)
        let axes = CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:]
        let wght = axes[NSNumber(value: 0x7767_6874)]?.doubleValue ?? 0
        let wdth = axes[NSNumber(value: 0x7764_7468)]?.doubleValue ?? 0
        #expect(wght > 800, "black at 80 percent width is still black: wght \(wght)")
        #expect(abs(wdth - 80) < 0.5)
        #expect(try reading(black).ink > Int(Double(try reading(regular).ink) * 1.3))
    }

    @Test("A weight between two named ones is drawn between them, so a keyed weight never steps")
    func weightBetweenIsBetween() throws {
        func text(_ weight: Double) -> TextContent {
            var text = TextContent(string: "Finished work", fontSize: 80, colorHex: "#000000")
            text.setWeight(value: weight)
            return text
        }
        var last = 0
        for weight in stride(from: 600.0, through: 700, by: 20) {
            let ink = try reading(text(weight)).ink
            #expect(ink > last, "\(weight) is heavier than the step before it")
            last = ink
        }
    }

    @Test("A face without a width dial is drawn at its own width, not refused")
    func faceWithoutTheDial() throws {
        var plain = TextContent(string: "Menlo", fontName: "Menlo", fontSize: 60, colorHex: "#000000")
        let base = try reading(plain).width
        plain.stretch = 70
        #expect(try reading(plain).width == base)
    }

    @Test("Turning the dials frame after frame keeps the faces it remembers to a bounded few")
    func faceCacheStaysBounded() {
        for step in 0..<3000 {
            var text = TextContent(string: "A", fontSize: 20)
            text.weightValue = 100 + Double(step % 800)
            text.stretch = 50 + Double(step % 400) / 4
            _ = TextRasterizer.font(for: text)
        }
        #expect(TextRasterizer.rememberedFaceCount <= TextRasterizer.rememberedFaceLimit)
    }
}
