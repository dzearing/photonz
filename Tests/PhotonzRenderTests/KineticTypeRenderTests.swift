import CoreGraphics
import CoreImage
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Kinetic type, drawn (`KineticType.swift`): a weight past bold really is
/// heavier, and words set apart really are drawn in their own colour and size,
/// in the still picture and in a reveal's pieces.
@Suite("Kinetic type, drawn")
struct KineticTypeRenderTests {

    private func pixels(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return data
    }

    /// How much ink: the summed alpha of every pixel.
    private func ink(_ text: TextContent) throws -> Int {
        let size = TextRasterizer.naturalSize(text)
        let image = try #require(TextRasterizer.rasterize(text, size: size))
        let data = pixels(image)
        return stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + Int(data[$1]) }
    }

    /// Pixels that are mostly `r, g, b`, in the right half or the first third.
    private func count(_ image: CGImage, r: UInt8, g: UInt8, b: UInt8, rightHalf: Bool) -> Int {
        let data = pixels(image)
        let w = image.width
        var found = 0
        for y in 0..<image.height {
            // The first third holds only "Fast"; the last half only "work".
            for x in (rightHalf ? w / 2..<w : 0..<w / 3) {
                let i = (y * w + x) * 4
                guard data[i + 3] > 200 else { continue }
                if abs(Int(data[i]) - Int(r)) < 40, abs(Int(data[i + 1]) - Int(g)) < 40,
                   abs(Int(data[i + 2]) - Int(b)) < 40 { found += 1 }
            }
        }
        return found
    }

    @Test("Black is heavier than bold, and light lighter than regular, in the system face")
    func weightsPastTheNamedOnes() throws {
        var bold = TextContent(string: "Finished", fontSize: 80, colorHex: "#000000", weight: .bold)
        var black = bold
        black.weightValue = 900
        var regular = bold
        regular.weight = .regular
        var light = regular
        light.weightValue = 300
        #expect(try ink(black) > Int(Double(try ink(bold)) * 1.08))
        #expect(try ink(light) < Int(Double(try ink(regular)) * 0.95))
        bold.weightValue = nil
        #expect(try ink(bold) > 0)
    }

    @Test("A word set apart is drawn in its own colour, and the rest in theirs")
    func runColour() throws {
        var text = TextContent(string: "Fast work", fontSize: 60, colorHex: "#FFFFFF", weight: .bold)
        text.runs = [TextStyledRun(location: 5, length: 4, style: .init(colorHex: "#FF0000"))]
        let size = TextRasterizer.naturalSize(text)
        let image = try #require(TextRasterizer.rasterize(text, size: size))
        #expect(count(image, r: 255, g: 0, b: 0, rightHalf: true) > 100)
        #expect(count(image, r: 255, g: 0, b: 0, rightHalf: false) < 10)
        #expect(count(image, r: 255, g: 255, b: 255, rightHalf: false) > 100)
    }

    @Test("A word set bigger takes more room, so the box measured for it fits it")
    func runSize() {
        let plain = TextContent(string: "Numbers to knowledge.", fontSize: 50, weight: .bold)
        var bigger = plain
        bigger.runs = [TextStyledRun(location: 11, length: 9, style: .init(sizeScale: 1.6))]
        let a = TextRasterizer.naturalSize(plain), b = TextRasterizer.naturalSize(bigger)
        #expect(b.width > a.width * 1.2)
        #expect(b.height > a.height * 1.2)
        var heavier = plain
        heavier.runs = [TextStyledRun(location: 11, length: 9, style: .init(weightValue: 900))]
        #expect(TextRasterizer.naturalSize(heavier).width > a.width)
    }

    @Test("A run reaching past the words is drawn cut back, never a crash")
    func runPastTheEnd() throws {
        var text = TextContent(string: "Hi", fontSize: 40, colorHex: "#FFFFFF")
        text.runs = [TextStyledRun(location: 1, length: 50, style: .init(colorHex: "#00FF00")),
                     TextStyledRun(location: 9, length: 2, style: .init(colorHex: "#0000FF"))]
        let size = TextRasterizer.naturalSize(text)
        #expect(TextRasterizer.rasterize(text, size: size) != nil)
    }

    @Test("A reveal's pieces carry their run's look: the key word arrives already in its colour")
    func piecesCarryTheRun() throws {
        var text = TextContent(string: "Fast work", fontSize: 60, colorHex: "#FFFFFF", weight: .bold)
        text.runs = [TextStyledRun(location: 5, length: 4, style: .init(colorHex: "#FF0000", sizeScale: 1.3))]
        let size = TextRasterizer.naturalSize(text)
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        #expect(pieces.pieces.count == 2)
        let context = CIContextHolder.shared
        let second = try #require(pieces.pieces.last)
        let picture = try #require(context.createCGImage(second.image, from: second.image.extent))
        let data = pixels(picture)
        var red = 0
        for i in stride(from: 0, to: data.count, by: 4) where data[i + 3] > 200 && data[i] > 200 && data[i + 1] < 60 {
            red += 1
        }
        #expect(red > 100)
    }
}

/// One Core Image context for the suite's readings.
private enum CIContextHolder {
    static let shared = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
}
