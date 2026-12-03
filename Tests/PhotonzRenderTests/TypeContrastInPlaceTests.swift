import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// `watch_video` reads a line of type against what is drawn round it: the
/// frame as the file shows it, and the line drawn alone to say where its
/// letters are. A screenshot rebuilt as pieces and pulled apart is a set
/// turned in space with every word lifted off it, and the line drawn alone
/// used to lose the set's turn, so its letters landed somewhere the frame had
/// none and every word read 1.0:1 (`watching-a-reel-judges-a-rebuilt-word-against-th`).
@Suite("Type contrast reads a word where the frame draws it")
struct TypeContrastInPlaceTests {

    static let canvas = CGSize(width: 960, height: 540)
    static let scale: CGFloat = 640 / 960

    static func solid(_ width: Int, _ height: Int, gray: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func word(_ string: String, hex: String, at origin: CGPoint, depth: Double) -> Layer {
        let text = TextContent(string: string, fontName: "SF Pro", fontSize: 40, colorHex: hex)
        var layer = Layer(name: string, content: .text(text),
                          frame: CGRect(origin: origin, size: CGSize(width: 360, height: 52)))
        if depth != 0 { layer.turn3D = LayerTurn3D(depth: depth) }
        return layer
    }

    /// A plate of `plateGray` with `words` on it, the whole set turned in
    /// space the way Pull Apart leaves it (tipped back, swung round and pushed
    /// away), lit.
    static func set(store: ImageStore, plateGray: CGFloat, words: [Layer], turned: Bool = true) -> PhotonzDocument {
        let plate = Layer(name: "Plate", content: .image(store.register(solid(760, 420, gray: plateGray))),
                          frame: CGRect(x: 0, y: 0, width: 760, height: 420))
        var group = Layer(name: "Pieces", content: .group(GroupContent(children: [plate] + words)),
                          frame: CGRect(x: 100, y: 60, width: 0, height: 0))
        if turned { group.turn3D = LayerTurn3D(rotationX: 10, rotationY: 26, depth: -640) }
        let backdrop = Layer(name: "Backdrop", content: .image(store.register(solid(960, 540, gray: 0))),
                             frame: CGRect(origin: .zero, size: canvas))
        var doc = PhotonzDocument(canvasSize: canvas, layers: [backdrop, group])
        doc.light = SceneLight()
        return doc
    }

    static func rgba(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// The reading `watch_video` makes of one line: the frame, and the line
    /// drawn alone through `VideoWatch.lettersAlone`.
    static func read(_ id: UUID, in doc: PhotonzDocument, store: ImageStore) throws -> VideoWatch.TypeContrast {
        let renderer = DocumentRenderer(forStills: true)
        let frame = try #require(renderer.render(doc, store: store, scale: scale))
        let lettersOnly = try #require(VideoWatch.lettersAlone(id, in: doc))
        let alone = try #require(renderer.render(lettersOnly, store: store, scale: scale))
        #expect(alone.width == frame.width && alone.height == frame.height)
        let ink = rgba(alone).enumerated().filter { $0.offset % 4 == 3 }.map(\.element)
        return try #require(VideoWatch.typeContrast(frame: rgba(frame), ink: ink,
                                                    width: frame.width, height: frame.height))
    }

    @Test("A white word lifted off a dark set turned in space reads clearly")
    func liftedWordOnATurnedSet() throws {
        let store = ImageStore()
        let lifted = Self.word("Capture Shortcuts", hex: "#FFFFFF", at: CGPoint(x: 80, y: 120), depth: 154)
        let doc = Self.set(store: store, plateGray: 0.16, words: [lifted])
        let read = try Self.read(lifted.id, in: doc, store: store)
        #expect(read.passes, "worst \(read.worst), typical \(read.typical)")
        #expect(read.typical > 8)
    }

    /// Before the set is pulled apart, and once it is put back together, a
    /// lifted word sits exactly over the place it was lifted from, with any
    /// copy of it left on the plate right under its letters; the set may be
    /// swung round all the while.
    @Test("A lifted word right over its own copy on the plate reads clearly, flat and turned")
    func liftedWordOverItsCopy() throws {
        for turned in [false, true] {
            let store = ImageStore()
            let copy = Self.word("Capture Shortcuts", hex: "#FFFFFF", at: CGPoint(x: 80, y: 120), depth: 0)
            let lifted = Self.word("Capture Shortcuts", hex: "#FFFFFF", at: CGPoint(x: 80, y: 120), depth: 0)
            let doc = Self.set(store: store, plateGray: 0.16, words: [copy, lifted], turned: turned)
            let read = try Self.read(lifted.id, in: doc, store: store)
            #expect(read.passes, "turned \(turned): worst \(read.worst), typical \(read.typical)")
        }
    }

    @Test("A white word on a white set turned in space is still hard to read")
    func whiteOnWhiteStillFails() throws {
        let store = ImageStore()
        let lifted = Self.word("Capture Shortcuts", hex: "#FFFFFF", at: CGPoint(x: 80, y: 120), depth: 154)
        let doc = Self.set(store: store, plateGray: 0.97, words: [lifted])
        let read = try Self.read(lifted.id, in: doc, store: store)
        #expect(!read.passes, "worst \(read.worst)")
        #expect(read.typical < 1.5)
    }

    @Test("Drawn alone, the word keeps the set's turn and nothing else of the set is drawn")
    func aloneKeepsTheTurnOnly() throws {
        let store = ImageStore()
        let lifted = Self.word("Capture Shortcuts", hex: "#FFFFFF", at: CGPoint(x: 80, y: 120), depth: 154)
        let doc = Self.set(store: store, plateGray: 0.16, words: [lifted])
        let alone = try #require(VideoWatch.lettersAlone(lifted.id, in: doc))
        #expect(alone.light == nil)
        let group = try #require(alone.layers.first { $0.isGroup })
        #expect(group.isVisible && group.turn3D == doc.layers[1].turn3D)
        #expect(alone.layers.filter { $0.isVisible }.count == 1)
        #expect(group.children.filter { $0.isVisible }.map { $0.id } == [lifted.id])
        #expect(VideoWatch.lettersAlone(UUID(), in: doc) == nil)
    }
}


@Suite("Rendering one region of the composite at a scale")
struct RegionRenderTests {

    @Test("A region drawn on its own is that part of the whole picture, top-left origin")
    func regionMatchesTheWhole() throws {
        let store = ImageStore()
        let lifted = TypeContrastInPlaceTests.word("Capture Shortcuts", hex: "#FFFFFF",
                                                   at: CGPoint(x: 80, y: 120), depth: 154)
        let doc = TypeContrastInPlaceTests.set(store: store, plateGray: 0.16, words: [lifted])
        let renderer = DocumentRenderer(forStills: true)
        let whole = try #require(renderer.render(doc, store: store, scale: 2))
        let region = CGRect(x: 300, y: 240, width: 400, height: 160)
        let part = try #require(renderer.render(doc, store: store, scale: 2, region: region))
        #expect(part.width == 400 && part.height == 160)
        let cut = try #require(whole.cropping(to: region))
        let a = TypeContrastInPlaceTests.rgba(part), b = TypeContrastInPlaceTests.rgba(cut)
        let worst = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
        #expect(worst <= 3, "worst channel difference \(worst)")
        // Something is drawn there: the region is not empty or clear.
        #expect(Set(a).count > 4)
        // A region off the picture, or of no size, is nothing.
        #expect(renderer.render(doc, store: store, scale: 2, region: CGRect(x: 5000, y: 0, width: 10, height: 10)) == nil)
    }
}
