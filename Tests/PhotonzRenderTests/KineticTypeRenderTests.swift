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

    @Test("A word set bigger on the last of lines set tight is drawn, still and in a reveal's pieces")
    func biggerWordOnATightLastLine() throws {
        // Reel lab, OneDrive re-cut: "On your\nPC." at 180 with lines at 0.9
        // and "PC." 1.3 times the size came out as "On your" alone. The room
        // kept under the last line was worked out from the base size, so the
        // bigger word reached past the box and CoreText dropped its line.
        var text = TextContent(string: "On your\nPC.", fontSize: 130, colorHex: "#FFFFFF", weight: .bold)
        text.weightValue = 900
        text.lineHeight = 0.9
        text.runs = [TextStyledRun(location: 8, length: 3, style: .init(colorHex: "#FF0000", sizeScale: 1.3))]
        let size = TextRasterizer.naturalSize(text)
        let image = try #require(TextRasterizer.rasterize(text, size: size))
        let data = pixels(image)
        var red = 0
        for i in stride(from: 0, to: data.count, by: 4) where data[i + 3] > 200 && data[i] > 200 && data[i + 1] < 60 {
            red += 1
        }
        #expect(red > 2000, "the bigger word on the last line drew \(red) red points")
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        #expect(pieces.pieces.count == 3, "\(pieces.pieces.count) pieces, wanted On, your and PC.")
        let unit = try #require(TextRasterizer.revealPieces(text, size: size, unit: .line))
        #expect(unit.pieces.count == 2, "\(unit.pieces.count) lines, wanted 2")
    }

    // MARK: Second pass: hollow letters, pieces that grow and turn

    @Test("Hollow letters are a line round the letter: far less ink than filled, and none in the middle of a stem")
    func hollowLettersAreOutlines() throws {
        let filled = TextContent(string: "IH", fontSize: 200, colorHex: "#000000", weight: .bold)
        var hollow = filled
        hollow.hollow = 0.03
        let filledInk = try ink(filled)
        let hollowInk = try ink(hollow)
        #expect(hollowInk > filledInk / 20, "the outline is there")
        #expect(hollowInk < filledInk / 2, "and the inside is not")
        // The middle of the I's stem: filled is solid there, hollow is clear.
        let size = TextRasterizer.naturalSize(hollow)
        let image = try #require(TextRasterizer.rasterize(hollow, size: size))
        let data = pixels(image)
        let solid = try #require(TextRasterizer.rasterize(filled, size: size))
        let solidData = pixels(solid)
        // Find the stem: the first column, scanning across the middle row,
        // that is solid in the filled picture, then step into its middle.
        let row = image.height / 2
        var stemStart = -1, stemEnd = -1
        for x in 0..<solid.width where solidData[(row * solid.width + x) * 4 + 3] > 250 {
            if stemStart < 0 { stemStart = x }
            stemEnd = x
            if x + 1 < solid.width, solidData[(row * solid.width + x + 1) * 4 + 3] < 10 { break }
        }
        #expect(stemStart >= 0)
        let middle = (stemStart + stemEnd) / 2
        #expect(data[(row * image.width + middle) * 4 + 3] < 20, "the stem is clear inside its outline")
    }

    @Test("Hollow letters in a gradient are outlines too, and a reveal's pieces are hollow")
    func hollowRampAndPieces() throws {
        var text = TextContent(string: "IH", fontSize: 200, colorHex: "#FF0000", weight: .bold)
        let filledInk = try ink(text)
        text.fill = Paint(hex: "#FF0000", kind: .linear,
                          stops: [GradientStop(hex: "#FF0000", position: 0), GradientStop(hex: "#0000FF", position: 1)],
                          angle: 90)
        text.hollow = 0.03
        #expect(try ink(text) < filledInk / 2)
        let size = TextRasterizer.naturalSize(text)
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, unit: .letter))
        let context = CIContextHolder.shared
        var pieceInk = 0
        for piece in pieces.pieces {
            let picture = try #require(context.createCGImage(piece.image, from: piece.image.extent))
            let data = pixels(picture)
            pieceInk += stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + Int(data[$1]) }
        }
        #expect(pieceInk < filledInk / 2)
        #expect(pieceInk > filledInk / 20)
    }

    /// The bounding box of the ink in a reveal's picture.
    private func inkBox(_ image: CIImage) throws -> CGRect {
        let picture = try #require(CIContextHolder.shared.createCGImage(image, from: image.extent))
        let data = pixels(picture)
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<picture.height {
            for x in 0..<picture.width where data[(y * picture.width + x) * 4 + 3] > 60 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    @Test("A slam is drawn bigger than its word while it falls, whole, and exactly its word once it lands")
    func slamIsDrawnBigThenHome() throws {
        let text = TextContent(string: "HIT", fontSize: 120, colorHex: "#000000", weight: .bold)
        let size = TextRasterizer.naturalSize(text)
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, unit: .word))
        let reveal = TextReveal(style: .slamIn, unit: .word)
        let reach = TextRevealCompositor.reach(of: pieces, reveal: reveal)
        #expect(reach > 0, "a word drawn bigger than its box is given room")
        let falling = try inkBox(TextRevealCompositor.image(pieces, reveal: reveal, elapsedMS: 120, reach: reach))
        let home = try inkBox(TextRevealCompositor.image(pieces, reveal: reveal, elapsedMS: reveal.lengthMS,
                                                         reach: reach))
        #expect(falling.width > home.width * 1.4, "still well above its size part way down")
        let still = try inkBox(CIImage(cgImage: try #require(TextRasterizer.rasterize(text, size: size))))
        #expect(abs(home.width - still.width) <= 2, "landed, it is the word as set")
        #expect(abs(home.midX - reach - still.midX) <= 2)
    }

    @Test("A spun letter is drawn turned about its own middle, and home it is upright")
    func spinTurnsAboutItsMiddle() throws {
        let text = TextContent(string: "I", fontSize: 200, colorHex: "#000000", weight: .bold)
        let size = TextRasterizer.naturalSize(text)
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, unit: .letter))
        let reveal = TextReveal(style: .spinIn, unit: .letter, amount: 90, curve: .linear)
        let reach = TextRevealCompositor.reach(of: pieces, reveal: reveal)
        let home = try inkBox(TextRevealCompositor.image(pieces, reveal: reveal, elapsedMS: reveal.lengthMS,
                                                         reach: reach))
        // A third of the way: turned 60 degrees, so the tall I lies wider
        // than it stands.
        let turning = try inkBox(TextRevealCompositor.image(pieces, reveal: reveal, elapsedMS: reveal.lengthMS / 3,
                                                            reach: reach))
        #expect(home.height > home.width * 2)
        #expect(turning.width > home.width * 1.5)
        #expect(abs(turning.midX - home.midX) < 6 && abs(turning.midY - home.midY) < 6,
                "it turns about its own middle")
    }

    /// The ink's centre and its spread across (the root mean square distance
    /// from the centre, which grows exactly with the picture), alpha weighted.
    private func inkMoments(_ image: CIImage) throws -> (x: Double, y: Double, spread: Double) {
        let picture = try #require(CIContextHolder.shared.createCGImage(image, from: image.extent))
        let data = pixels(picture)
        var total = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let a = Double(data[(y * picture.width + x) * 4 + 3])
                guard a > 0 else { continue }
                total += a; sx += a * Double(x); sy += a * Double(y); sxx += a * Double(x) * Double(x)
            }
        }
        guard total > 0 else { return (0, 0, 0) }
        let mx = sx / total
        return (mx, sy / total, (sxx / total - mx * mx).squareRoot())
    }

    @Test("Moving letters pass the jitter bar: a rising word and a slamming one follow their curve within 0.1 px every frame")
    func movingLettersDoNotJitter() throws {
        let text = TextContent(string: "Steady", fontSize: 120, colorHex: "#000000", weight: .bold)
        let size = TextRasterizer.naturalSize(text)
        let pieces = try #require(TextRasterizer.revealPieces(text, size: size, scale: 1, unit: .whole))
        let em = Double(pieces.emPixels)

        // Rising: the ink's centre is exactly home plus the pose's offset.
        let rise = TextReveal(style: .riseAndFade, unit: .whole, lengthMS: 1000, curve: .easeOutQuint)
        let reach = TextRevealCompositor.reach(of: pieces, reveal: rise)
        let home = try inkMoments(TextRevealCompositor.image(pieces, reveal: rise, elapsedMS: 1000, reach: reach))
        var worst = 0.0
        for frame in 0..<30 {
            let ms = frame * 1000 / 30
            let pose = rise.pose(rank: 0, atElapsedMS: ms)
            guard pose.opacity > 0.25 else { continue }
            let at = try inkMoments(TextRevealCompositor.image(pieces, reveal: rise, elapsedMS: ms, reach: reach))
            // The picture's rows count down, as the pose does.
            let expected = home.y + Double(pose.offsetEm.y) * em
            worst = max(worst, abs(at.y - expected), abs(at.x - home.x))
        }
        #expect(worst < 0.1, "rising letters departed their curve by \(worst) px")

        // Slamming: the ink spreads as the pose grows it, about the same
        // middle. Magnifying softens the edge a little, a steady share of
        // the spread; jitter is a frame leaving the smooth run its
        // neighbours make, so that is what is measured.
        let slam = TextReveal(style: .slamIn, unit: .whole, lengthMS: 900, amount: 60)
        let slamReach = TextRevealCompositor.reach(of: pieces, reveal: slam)
        let landed = try inkMoments(TextRevealCompositor.image(pieces, reveal: slam, elapsedMS: slam.lengthMS,
                                                               reach: slamReach))
        var residuals: [Double] = [], middles: [Double] = [], previous = Double.infinity
        for frame in 0..<27 {
            let ms = frame * 1000 / 30
            let pose = slam.pose(rank: 0, atElapsedMS: ms)
            guard pose.opacity > 0.25 else { continue }
            let at = try inkMoments(TextRevealCompositor.image(pieces, reveal: slam, elapsedMS: ms, reach: slamReach))
            residuals.append(at.spread / pose.scale - landed.spread)
            middles.append(at.x - landed.x)
            #expect(at.spread <= previous + 0.01, "it only comes down")
            previous = at.spread
        }
        #expect(residuals.count > 10)
        var worstSlam = 0.0
        for i in 1..<max(1, residuals.count - 1) {
            worstSlam = max(worstSlam, abs(residuals[i] - (residuals[i - 1] + residuals[i + 1]) / 2),
                            abs(middles[i] - (middles[i - 1] + middles[i + 1]) / 2))
        }
        #expect(worstSlam < 0.1, "a slamming word left its smooth run by \(worstSlam) px")
    }

    @Test("A hollow letter built of overlapping shapes shows no seams inside it")
    func hollowLettersHaveNoSeams() throws {
        // SF Pro draws B, M, A and R from overlapping shapes; a line round
        // each shape draws seams across the inside of the letter.
        let filled = TextContent(string: "BMAR", fontSize: 300, colorHex: "#000000", weight: .bold)
        var hollow = filled
        hollow.hollow = 0.02
        let size = TextRasterizer.naturalSize(hollow)
        let solid = pixels(try #require(TextRasterizer.rasterize(filled, size: size)))
        let image = try #require(TextRasterizer.rasterize(hollow, size: size))
        let lined = pixels(image)
        let w = image.width, h = image.height
        // Deep inside: solid everywhere within the outline's width and more
        // of it (the filled letters eroded that far), so the outline itself
        // never reaches it.
        let r = Int((hollow.hollowPoints).rounded(.up)) + 3
        var inside = (0..<(w * h)).map { solid[$0 * 4 + 3] > 250 }
        for _ in 0..<r {
            var eroded = inside
            for y in 0..<h {
                for x in 0..<w where inside[y * w + x] {
                    if x == 0 || y == 0 || x == w - 1 || y == h - 1 { eroded[y * w + x] = false; continue }
                    for dy in -1...1 { for dx in -1...1 where !inside[(y + dy) * w + x + dx] { eroded[y * w + x] = false } }
                }
            }
            inside = eroded
        }
        var deep = 0, seams = 0
        for i in 0..<(w * h) where inside[i] {
            deep += 1
            if lined[i * 4 + 3] > 40 { seams += 1 }
        }
        #expect(deep > 200)
        #expect(seams == 0, "\(seams) of \(deep) points deep inside the letters are drawn: seams")
    }
}

/// One Core Image context for the suite's readings.
private enum CIContextHolder {
    static let shared = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
}
