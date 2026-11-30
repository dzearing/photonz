import CoreGraphics
import CoreImage
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A piece's weight moving as it arrives, drawn (`TextRevealWeights`): thin
/// letters really thicken frame by frame, stay centred where they rest, and
/// land as the words at rest, pixel for pixel.
@Suite("Kinetic type: weight moving per piece, drawn")
struct KineticTypeWeightRevealRenderTests {

    private static let context = CIContext(options: [.cacheIntermediates: false])

    private func pixels(_ image: CIImage) throws -> (data: [UInt8], width: Int, height: Int) {
        let picture = try #require(Self.context.createCGImage(image, from: image.extent))
        let w = picture.width, h = picture.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let context = try #require(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                             bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (data, w, h)
    }

    /// The summed alpha, and the ink's centre across and down.
    private func ink(_ image: CIImage) throws -> (total: Double, x: Double, y: Double) {
        let (data, w, h) = try pixels(image)
        var total = 0.0, sx = 0.0, sy = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let a = Double(data[(y * w + x) * 4 + 3])
                guard a > 0 else { continue }
                total += a; sx += a * Double(x); sy += a * Double(y)
            }
        }
        return total > 0 ? (total, sx / total, sy / total) : (0, 0, 0)
    }

    private static let text = TextContent(string: "Every memory", fontSize: 140, colorHex: "#000000",
                                          weight: .bold)

    @Test("Weight In: a word starts thin and thickens steadily to its own weight, in place")
    func wordThickensInPlace() throws {
        var text = Self.text
        text.weightValue = 900
        let size = TextRasterizer.naturalSize(text)
        let home = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        let reveal = TextReveal(style: .weightIn, unit: .word, staggerMS: 0)
        let weights = TextRevealWeights.drawing(text, from: try #require(reveal.startWeight), size: size,
                                                unit: .word, home: home)
        func frame(_ ms: Int) throws -> (total: Double, x: Double, y: Double) {
            try ink(TextRevealCompositor.image(home, reveal: reveal, elapsedMS: ms, weights: weights))
        }
        let rest = try frame(reveal.lengthMS)
        let still = try ink(CIImage(cgImage: try #require(TextRasterizer.rasterize(text, size: size))))
        #expect(abs(rest.total - still.total) / still.total < 0.01, "landed, it is the words as set")

        // From the frame it is all there (a fifth of the way) to home, at 30 fps.
        let opaque = reveal.lengthMS / 5 + 1
        let thin = try frame(opaque)
        #expect(thin.total < rest.total * 0.6, "it starts plainly thin: \(thin.total / rest.total)")
        var last = thin.total
        var biggestStep = 0.0
        for ms in stride(from: opaque + 33, through: reveal.lengthMS, by: 33) {
            let now = try frame(ms)
            #expect(now.total >= last * 0.995, "it only thickens, at \(ms) ms")
            biggestStep = max(biggestStep, now.total - last)
            // Centred on where it rests the whole way in.
            #expect(abs(now.x - rest.x) < 3 && abs(now.y - rest.y) < 3, "in place at \(ms) ms")
            last = now.total
        }
        #expect(biggestStep < (rest.total - thin.total) * 0.35, "no frame jumps a weight: \(biggestStep)")
    }

    @Test("Between two weights a white letter is drawn white, never greyed by the blend")
    func blendKeepsTheColour() throws {
        var text = TextContent(string: "HEAVIER", fontSize: 160, colorHex: "#FFFFFF", weight: .bold)
        text.weightValue = 900
        let size = TextRasterizer.naturalSize(text)
        let home = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        let weights = TextRevealWeights.drawing(text, from: 100, size: size, unit: .word, home: home)
        // Half way between two of the drawn weights, where both are blended.
        let share = (5.5) / Double(TextRevealWeights.steps)
        let (data, w, h) = try pixels(try #require(weights.image(of: 0, at: share)))
        var solid = 0, grey = 0
        for i in 0..<(w * h) where data[i * 4 + 3] > 240 {
            solid += 1
            // Unpremultiplied red of a pixel that is nearly all ink.
            let red = Double(data[i * 4]) / Double(data[i * 4 + 3]) * 255
            if red < 235 { grey += 1 }
        }
        #expect(solid > 1000, "the letters have solid ink")
        #expect(grey == 0, "\(grey) of \(solid) solid pixels drawn grey")
    }

    @Test("A word set apart thickens to its own heavier weight, the rest to theirs")
    func wordSetApartMovesToItsOwn() throws {
        var text = Self.text
        text.weight = .regular
        text.runs = [TextStyledRun(location: 6, length: 6, style: .init(weightValue: 900))]
        let size = TextRasterizer.naturalSize(text)
        let home = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        #expect(home.pieces.count == 2)
        let weights = TextRevealWeights.drawing(text, from: 100, size: size, unit: .word, home: home)
        let start0 = try ink(try #require(weights.image(of: 0, at: 0)))
        let start1 = try ink(try #require(weights.image(of: 1, at: 0)))
        let end0 = try ink(home.pieces[0].image)
        let end1 = try ink(home.pieces[1].image)
        // "memory" gains more than "Every" does: it goes to black, Every to regular.
        #expect(end1.total / start1.total > end0.total / start0.total * 1.3)
    }

    @Test("Lines drawn at another weight break where the words at rest do")
    func linesKeepTheirBreaks() throws {
        var text = TextContent(string: "Shared with family and friends", fontSize: 90, colorHex: "#000000",
                               weight: .bold)
        text.weightValue = 800
        let natural = TextRasterizer.naturalSize(text)
        // Narrow enough to wrap at the weight it is set, wide enough that thin
        // letters would fit more on a line.
        let size = CGSize(width: natural.width * 0.55, height: natural.height * 3)
        let home = try #require(TextRasterizer.revealPieces(text, size: size, unit: .line))
        #expect(home.pieces.count >= 2)
        let weights = TextRevealWeights.drawing(text, from: 100, size: size, unit: .line, home: home)
        let thin = try #require(weights.drawn(0))
        #expect(thin.pieces.count == home.pieces.count)
        for index in home.pieces.indices {
            #expect(weights.image(of: index, at: 0.3) != nil, "line \(index)")
        }
        // Without the held breaks the thin words break differently.
        let free = try #require(TextRasterizer.revealPieces(text.atRevealWeight(from: 100, fraction: 0),
                                                            size: size, unit: .line))
        #expect(free.pieces.count < home.pieces.count, "the test's box really would re-wrap thin letters")
    }

    @Test("A slam told to start light comes down and gets heavier together")
    func slamGetsHeavier() throws {
        var text = Self.text
        text.weightValue = 900
        let size = TextRasterizer.naturalSize(text)
        let home = try #require(TextRasterizer.revealPieces(text, size: size, unit: .whole))
        let plain = TextReveal(style: .slamIn, unit: .whole)
        var heavier = plain
        heavier.fromWeight = 200
        let weights = TextRevealWeights.drawing(text, from: 200, size: size, unit: .whole, home: home)
        let reach = TextRevealCompositor.reach(of: home, reveal: plain)
        let ms = plain.lengthMS / 2
        let without = try ink(TextRevealCompositor.image(home, reveal: plain, elapsedMS: ms, reach: reach))
        let with = try ink(TextRevealCompositor.image(home, reveal: heavier, elapsedMS: ms, reach: reach,
                                                      weights: weights))
        #expect(with.total < without.total * 0.85, "lighter part way down: \(with.total / without.total)")
    }
}
