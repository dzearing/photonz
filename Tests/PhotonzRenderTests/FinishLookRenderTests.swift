import CoreGraphics
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// **A look, drawn** (task `a-finish-pass-for-the-whole-edit-one-look-with-g`):
/// the grade's tone wheels, its one kept colour and its vignette, and the
/// Bloom effect's glow, halation and fringe, each measured on a grade track
/// over a clip the way a look is worn.
@Suite("Looks, drawn")
struct FinishLookRenderTests {

    static let canvas = CGSize(width: 192, height: 108)

    /// A video whose one clip is drawn by `paint` (sRGB, 0 to 255, top-left).
    static func video(_ paint: (Int, Int) -> (UInt8, UInt8, UInt8)) throws -> (PhotonzDocument, ImageStore) {
        let store = ImageStore()
        let width = Int(canvas.width), height = Int(canvas.height)
        var data = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let c = paint(x, y)
                let index = (y * width + x) * 4
                data[index] = c.0; data[index + 1] = c.1; data[index + 2] = c.2
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let ref = store.register(try #require(context.makeImage()))
        var clip = Layer(name: "clip.mov", content: .image(ref), frame: CGRect(origin: .zero, size: canvas))
        clip.time = LayerTime(inMS: 0, outMS: 4000)
        var document = PhotonzDocument(canvasSize: canvas, layers: [clip])
        document.durationMS = 4000
        return (document, store)
    }

    /// The document with one grade over it wearing exactly `effects`.
    static func graded(_ document: PhotonzDocument, _ effects: [LayerEffect]) throws -> PhotonzDocument {
        var document = document
        let added = document.addColorGrade(atMS: 0)
        let id = try #require(added)
        document.updateLayer(id: id) { $0.style.effects = effects }
        return document
    }

    static func render(_ document: PhotonzDocument, _ store: ImageStore, atMS ms: Int = 1000) throws -> Picture {
        Picture(try #require(DocumentRenderer().render(document.drawn(atTimeMS: ms), store: store, scale: 1)))
    }

    struct Picture {
        let width: Int, height: Int
        let data: [UInt8]
        init(_ image: CGImage) {
            width = image.width; height = image.height
            var data = [UInt8](repeating: 0, count: width * height * 4)
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width * 4, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            self.data = data
        }
        func at(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double) {
            let i = (y * width + x) * 4
            return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
        }
        func luma(_ x: Int, _ y: Int) -> Double {
            let p = at(x, y)
            return 0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b
        }
        func chroma(_ x: Int, _ y: Int) -> Double {
            let p = at(x, y)
            return max(p.r, p.g, p.b) - min(p.r, p.g, p.b)
        }
        /// The mean of one channel over a box.
        func mean(_ box: CGRect, _ channel: Int) -> Double {
            var sum = 0.0, n = 0.0
            for y in Int(box.minY)..<Int(box.maxY) {
                for x in Int(box.minX)..<Int(box.maxX) {
                    sum += Double(data[(y * width + x) * 4 + channel]); n += 1
                }
            }
            return n > 0 ? sum / n : 0
        }
    }

    /// A grey ramp, black at the left to white at the right.
    static func ramp(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let v = UInt8(min(255, x * 256 / Int(canvas.width)))
        return (v, v, v)
    }

    @Test("Lift raises the blacks, Gain holds down the whites, Gamma brightens the middle and leaves the ends")
    func toneWheels() throws {
        let (video, store) = try Self.video(Self.ramp)
        let plain = try Self.render(video, store)
        let w = Int(Self.canvas.width), y = 50
        let black = 1, middle = w / 2, white = w - 2

        let lifted = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(lift: 50))]), store)
        #expect(lifted.luma(black, y) > plain.luma(black, y) + 20, "lift: \(plain.luma(black, y)) -> \(lifted.luma(black, y))")
        #expect(abs(lifted.luma(white, y) - plain.luma(white, y)) < 4)

        let held = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(gain: -50))]), store)
        #expect(held.luma(white, y) < plain.luma(white, y) - 20)
        #expect(abs(held.luma(black, y) - plain.luma(black, y)) < 4)

        let midtones = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(gamma: 50))]), store)
        #expect(midtones.luma(middle, y) > plain.luma(middle, y) + 15)
        #expect(abs(midtones.luma(black, y) - plain.luma(black, y)) < 4)
        #expect(abs(midtones.luma(white, y) - plain.luma(white, y)) < 4)
    }

    @Test("Accent keeps the one hue it names and greys every other")
    func accentKeepsOneHue() throws {
        // Left half a saturated blue, right half a saturated red.
        let (video, store) = try Self.video { x, _ in x < Int(Self.canvas.width) / 2 ? (40, 90, 220) : (220, 50, 40) }
        let plain = try Self.render(video, store)
        let mono = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(accentHue: 220, accent: 100))]), store)
        let blue = (40, 54), red = (150, 54)
        #expect(mono.chroma(blue.0, blue.1) > plain.chroma(blue.0, blue.1) * 0.85, "the kept blue")
        #expect(mono.chroma(red.0, red.1) < plain.chroma(red.0, red.1) * 0.1, "the red, greyed")
        // Half way, half the colour.
        let half = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(accentHue: 220, accent: 50))]), store)
        let share = half.chroma(red.0, red.1) / plain.chroma(red.0, red.1)
        #expect(share > 0.35 && share < 0.65, "half accent kept \(share) of the red's colour")
    }

    @Test("Vignette darkens the corners and leaves the middle")
    func vignette() throws {
        let (video, store) = try Self.video { _, _ in (180, 180, 180) }
        let plain = try Self.render(video, store)
        let dark = try Self.render(Self.graded(video, [.colorGrade(ColorGradeEffect(vignette: 60))]), store)
        #expect(abs(dark.luma(96, 54) - plain.luma(96, 54)) < 3, "middle")
        #expect(dark.luma(2, 2) < plain.luma(2, 2) * 0.75, "corner \(plain.luma(2, 2)) -> \(dark.luma(2, 2))")
        #expect(dark.luma(2, 2) > 10, "a vignette softens a corner, never blacks it out")
    }

    /// A small white square on black, off to the right.
    static func dot(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        (140..<160).contains(x) && (44..<64).contains(y) ? (255, 255, 255) : (0, 0, 0)
    }

    @Test("Bloom glows round the brightest part, and halation fringes it red")
    func bloom() throws {
        let (video, store) = try Self.video(Self.dot)
        let plain = try Self.render(video, store)
        let near = CGRect(x: 162, y: 44, width: 6, height: 20)
        let glowing = try Self.render(Self.graded(video, [.bloom(BloomEffect(amount: 80))]), store)
        #expect(glowing.mean(near, 1) > plain.mean(near, 1) + 10, "bloom beside the square")
        let warm = try Self.render(Self.graded(video, [.bloom(BloomEffect(amount: 0, halation: 100))]), store)
        #expect(warm.mean(near, 0) > warm.mean(near, 2) + 5, "halation is red")
        // Off, it draws nothing.
        let off = try Self.render(Self.graded(video, [.bloom(BloomEffect(amount: 80, isOn: false))]), store)
        #expect(off.data == plain.data)
    }

    @Test("Fringe splits red from blue toward the corners and not in the middle")
    func fringe() throws {
        let (video, store) = try Self.video(Self.dot)
        let split = try Self.render(Self.graded(video, [.bloom(BloomEffect(amount: 0, fringe: 100))]), store)
        // At the square's right edge, away from the middle, the red reaches
        // further out than the blue.
        let outside = CGRect(x: 160, y: 50, width: 3, height: 8)
        #expect(split.mean(outside, 0) > split.mean(outside, 2) + 10,
                "red \(split.mean(outside, 0)) blue \(split.mean(outside, 2))")
        // A square in the middle of the frame barely splits at all.
        let (centred, centredStore) = try Self.video { x, y in
            (86..<106).contains(x) && (44..<64).contains(y) ? (255, 255, 255) : (0, 0, 0)
        }
        let middle = try Self.render(Self.graded(centred, [.bloom(BloomEffect(amount: 0, fringe: 100))]), centredStore)
        let edge = CGRect(x: 106, y: 50, width: 3, height: 8)
        #expect(abs(middle.mean(edge, 0) - middle.mean(edge, 2)) < abs(split.mean(outside, 0) - split.mean(outside, 2)) / 2)
    }

    @Test("Every look visibly changes a picture and keeps it a picture")
    func everyLookChangesThePicture() throws {
        let (video, store) = try Self.video { x, y in
            (UInt8(40 + x / 2), UInt8(30 + y), UInt8(200 - x / 2))
        }
        let plain = try Self.render(video, store)
        for look in FinishLook.allCases {
            var document = video
            document.addLook(look)
            let drawn = try Self.render(document, store)
            var moved = 0.0
            for i in stride(from: 0, to: plain.data.count, by: 4) {
                moved += abs(Double(drawn.data[i]) - Double(plain.data[i]))
            }
            moved /= Double(plain.data.count / 4)
            #expect(moved > 4, "\(look.title) moved the picture by \(moved) levels on average")
            #expect(drawn.mean(CGRect(x: 0, y: 0, width: 192, height: 108), 1) > 20, "\(look.title) is not black")
        }
    }
}
