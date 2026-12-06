import CoreGraphics
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// A 1080p edit resized to 4K draws the 1080p picture twice as big, at every
/// moment, and draws it AT 4K: type and edges come out sharp rather than
/// blown up (task `a-finished-edit-goes-out-at-4k-changing-a-video`).
@Suite("A 1080p edit resized to 4K is the same picture, drawn at 4K", .serialized)
struct ResizedEditRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    /// Half of 1080p going to 1080p: the same doubling as 1080p to 4K, at a
    /// quarter of the pixels, so the suite draws in a few seconds.
    static let hd = CGSize(width: 960, height: 540)
    static let uhd = CGSize(width: 1920, height: 1080)
    static let moments = [0, 1_500, 3_000, 6_200, 9_000]
    /// Where the title sits once it has stopped moving, in the small edit's points.
    static let titleBox = CGRect(x: 300, y: 400, width: 360, height: 80)

    /// A 320 x 180 picture with a hard-edged pattern, standing in for a
    /// recording.
    static func footage() -> CGImage {
        let context = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        for column in stride(from: 0, to: 320, by: 40) {
            context.fill(CGRect(x: column, y: 40, width: 20, height: 100))
        }
        return context.makeImage()!
    }

    static func move(_ from: CGPoint, _ to: CGPoint, at start: Int, for length: Int = 2_000) -> LayerMotion {
        LayerMotion(property: .position, from: .point(from), to: .point(to),
                    timing: MotionTiming(startMS: start, durationMS: length), curve: .linear, repeats: .once)
    }

    static func number(_ property: MotionProperty, _ from: Double, _ to: Double, at start: Int) -> LayerMotion {
        LayerMotion(property: property, from: .number(from), to: .number(to),
                    timing: MotionTiming(startMS: start, durationMS: 2_000), curve: .linear, repeats: .once)
    }

    /// Ten seconds of edit: a backdrop, a framed recording that slides
    /// across and grows, and a title that grows and drops to the bottom.
    static func edit(store: ImageStore) -> PhotonzDocument {
        var backdrop = Layer(name: "Backdrop", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#20232A",
            start: .zero, end: CGPoint(x: hd.width, y: hd.height), fillColorHex: "#20232A")),
            frame: CGRect(origin: .zero, size: hd))
        backdrop.time = LayerTime(inMS: 0, outMS: 10_000)

        var clip = Layer(name: "Recording", content: .image(store.register(footage())),
                         frame: CGRect(x: 50, y: 50, width: 320, height: 180))
        clip.style.cornerRadius = 12
        clip.style.shadows = [ShadowStyle(radius: 16, offset: CGSize(width: 0, height: 6))]
        clip.time = LayerTime(inMS: 0, outMS: 10_000)
        clip.motions = [move(CGPoint(x: 50, y: 50), CGPoint(x: 560, y: 220), at: 1_000),
                        number(.scale, 100, 130, at: 5_000)]

        var title = Layer(name: "Title", content: .text(TextContent(
            string: "Ship it", fontName: "Helvetica", fontSize: 56, colorHex: "#FFFFFF")),
            frame: CGRect(x: 300, y: 40, width: 360, height: 80))
        title.time = LayerTime(inMS: 0, outMS: 10_000)
        title.motions = [number(.textSize, 44, 56, at: 5_000),
                         move(CGPoint(x: 300, y: 40), titleBox.origin, at: 6_000)]

        var doc = PhotonzDocument(canvasSize: hd)
        doc.layers = [backdrop, clip, title]
        doc.durationMS = 10_000
        return doc
    }

    /// How far apart two pictures the same size are, on average, in levels
    /// of 255 per channel.
    static func meanDifference(_ a: Pixels, _ b: Pixels) -> Double {
        precondition(a.width == b.width && a.height == b.height)
        var total = 0
        for i in 0..<a.data.count { total += abs(Int(a.data[i]) - Int(b.data[i])) }
        return Double(total) / Double(a.data.count)
    }

    /// How hard the picture changes from one pixel to the next across a box,
    /// squared: a step taken in one pixel counts four times a step spread
    /// over two, which is what a sharp edge has and a blown-up one does not.
    static func edgeEnergy(_ px: Pixels, in box: CGRect) -> Double {
        var total = 0
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<(Int(box.maxX) - 1) {
                let step = px.red(x + 1, y) - px.red(x, y)
                total += step * step
            }
        }
        return Double(total)
    }

    /// A picture blown up to `size` the way a player scales a 1080p file to
    /// fill a 4K screen.
    static func blownUp(_ image: CGImage, to size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage()!
    }

    @Test("At five moments the doubled edit matches the small one drawn twice as big")
    func matchesAtEveryMoment() throws {
        let store = ImageStore()
        let small = Self.edit(store: store)
        var big = small
        big.resize(to: Self.uhd)
        let renderer = DocumentRenderer()
        for ms in Self.moments {
            let expected = Pixels(try #require(renderer.render(small.drawn(atTimeMS: ms), store: store, scale: 2)))
            let drawn = Pixels(try #require(renderer.render(big.drawn(atTimeMS: ms), store: store)))
            #expect(drawn.width == 1_920 && drawn.height == 1_080)
            let difference = Self.meanDifference(expected, drawn)
            #expect(difference < 1, "at \(ms)ms the doubled edit is \(difference) levels off the small one drawn at 2x")
        }
    }

    @Test("The doubled title is drawn at its new size, sharper than the small frame blown up")
    func typeIsDrawnAtFourK() throws {
        let store = ImageStore()
        let small = Self.edit(store: store)
        var big = small
        big.resize(to: Self.uhd)
        let renderer = DocumentRenderer()
        let ms = 9_000
        let drawn = Pixels(try #require(renderer.render(big.drawn(atTimeMS: ms), store: store)))
        let hd = try #require(renderer.render(small.drawn(atTimeMS: ms), store: store))
        let blown = Pixels(Self.blownUp(hd, to: Self.uhd))
        let box = Self.titleBox.magnified(by: 2)
        let sharp = Self.edgeEnergy(drawn, in: box), soft = Self.edgeEnergy(blown, in: box)
        #expect(sharp > 0)
        #expect(sharp > soft * 1.15, "drawn big \(sharp), blown up \(soft)")
    }

    /// The edit with its recording cut 30% in from each side by keys, and a
    /// second copy cropped for good to its middle (task
    /// `resizing-a-video-to-4k-keeps-cropped-pictures-cr`). Until 2026-12-06
    /// a resize doubled both: the keyed one vanished and the stored one
    /// showed a different part of the picture.
    @Test("Cropped pictures, keyed and stored, show the same part of themselves at 4K")
    func croppedPicturesKeepTheirCut() throws {
        let store = ImageStore()
        var small = Self.edit(store: store)
        let clipID = try #require(small.layers.first { $0.name == "Recording" }?.id)
        for edge in [MotionProperty.cropLeft, .cropTop, .cropRight, .cropBottom] {
            small.setKeyedValue(.number(30), layerID: clipID, .motion(edge), atDocumentTimeMS: 0)
        }
        var still = Layer(name: "Still", content: .image(store.register(Self.footage())),
                          frame: CGRect(x: 600, y: 360, width: 160, height: 90))
        still.crop = CGRect(x: 80, y: 45, width: 160, height: 90)
        still.time = LayerTime(inMS: 0, outMS: 10_000)
        small.layers.append(still)
        var big = small
        big.resize(to: Self.uhd)
        let renderer = DocumentRenderer()
        for ms in [0, 3_000, 9_000] {
            let expected = Pixels(try #require(renderer.render(small.drawn(atTimeMS: ms), store: store, scale: 2)))
            let drawn = Pixels(try #require(renderer.render(big.drawn(atTimeMS: ms), store: store)))
            let difference = Self.meanDifference(expected, drawn)
            #expect(difference < 1, "at \(ms)ms the doubled cropped edit is \(difference) levels off the small one at 2x")
        }
    }
}
