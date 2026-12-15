import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A modelled solid stays drawn when the canvas is zoomed in on it (task
/// `a-modelled-solid-never-vanishes-when-zooming-it`). The sharp tile a
/// settled zoom draws asked for the solid's whole box and the room it turns
/// in at the zoom's pixels; a 643 x 800 solid at 130 percent on a Retina
/// screen (2.6 pixels a point) asked for 3752 x 4160, past the 4096 the
/// model renderer draws, and came back with nothing.
@Suite("A solid at any zoom")
struct SolidAtZoomTests {

    // MARK: The part drawn

    /// The user's case at 2.6 pixels a point, nothing turned: the region is
    /// the 643 x 800 box grown by its 400 point turning room, magnified.
    @Test("A region too big for the renderer is drawn smaller, never not at all")
    func aRegionPastTheRendererIsShrunk() {
        let s: CGFloat = 2.6
        let frame = CGRect(x: 480 * s, y: 250 * s, width: 643 * s, height: 800 * s)
        let region = frame.insetBy(dx: -400 * s, dy: -400 * s)   // 3751.8 x 4160
        let canvas = CGSize(width: 1600 * s, height: 1200 * s)
        let seen = DocumentRenderer.seenPart(of: region, space: nil, canvas: canvas)
        #expect(seen.pixels.width <= CGFloat(ModelRenderer.largestSide))
        #expect(seen.pixels.height <= CGFloat(ModelRenderer.largestSide))
        #expect(seen.pixels.width >= 1 && seen.pixels.height >= 1)
        // All of it that lands on the canvas is in the part drawn.
        let onCanvas = region.intersection(CGRect(origin: .zero, size: canvas))
        #expect(seen.part.contains(onCanvas.insetBy(dx: 0.5, dy: 0.5)))
    }

    /// At 8 pixels a point only what lands round the window's part of it is
    /// drawn, and at full detail: the window is about 3580 x 2740 pixels.
    @Test("Only the part the window shows is drawn, at full detail")
    func onlyTheShownPartAtFullDetail() {
        let s: CGFloat = 8
        let frame = CGRect(x: 480 * s, y: 250 * s, width: 643 * s, height: 800 * s)
        let region = frame.insetBy(dx: -400 * s, dy: -400 * s)   // 11544 x 12800
        let canvas = CGSize(width: 1600 * s, height: 1200 * s)
        let shown = CGRect(x: 300 * s, y: 150 * s, width: 1790 / 4 * s, height: 1370 / 4 * s)
        let seen = DocumentRenderer.seenPart(of: region, space: nil, canvas: canvas, shown: shown)
        #expect(seen.part.contains(shown.intersection(region).insetBy(dx: 0.5, dy: 0.5)))
        // Room past the window for a shadow cast in from just outside, but
        // no more of the 11544 x 12800 region than the renderer draws.
        #expect(seen.part.width < 4100 && seen.part.height < 4100)
        #expect(seen.pixels.width <= CGFloat(ModelRenderer.largestSide))
        #expect(seen.pixels.height <= CGFloat(ModelRenderer.largestSide))
        #expect(abs(seen.pixels.width / seen.part.width - 1) < 0.01)
    }

    /// Drawn whole as before where it fits and nothing is cut off.
    @Test("A region that fits and is all seen is drawn whole, as it always was")
    func aRegionThatFitsIsWhole() {
        let region = CGRect(x: -100, y: -50, width: 900, height: 1000)
        let seen = DocumentRenderer.seenPart(of: region, space: nil, canvas: CGSize(width: 1600, height: 1200))
        #expect(seen == DocumentRenderer.SeenPart(part: region, pixels: CGSize(width: 900, height: 1000), border: 0))
    }

    // MARK: The tile

    static func modelShare(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var model = 0
        for i in stride(from: 0, to: bytes.count, by: 4)
        where Int(bytes[i]) < 245 || Int(bytes[i + 1]) < 245 || Int(bytes[i + 2]) < 245 {
            model += 1
        }
        return Double(model) / Double(w * h)
    }

    static func clear(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)
                                                 ?? CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    /// Every kind of layer drawn by the model renderer.
    enum Kind: String, CaseIterable, Sendable {
        case modelled, numbers, extruded, device
    }

    /// A 1600 x 1200 picture holding one 643 x 800 piece of `kind`. A model
    /// layer's stand-in picture is clear, the way a modelled solid's is, so
    /// a solid that is not drawn shows nothing.
    static func document(_ kind: Kind, camera: Bool, store: ImageStore) throws -> PhotonzDocument {
        let box = CGRect(x: 480, y: 250, width: 643, height: 800)
        var layer: Layer
        switch kind {
        case .modelled:
            layer = try ModeledSolidRenderTests.layer(ModeledSolidRenderTests.block(), colour: "#7A3B1E",
                                                      frame: box, store: store)
            layer.content = .image(store.register(try Self.clear(64, 80)))
        case .numbers:
            layer = try SolidPrimitiveRenderTests.layer(SolidPrimitive(kind: .box), frame: box, store: store)
            layer.content = .image(store.register(try Self.clear(64, 80)))
        case .extruded:
            layer = RealLightDocumentTests.rect(box, fill: "#7A3B1E", name: "Card")
            layer.extrusion = Extrusion(depth: 120, bevel: 6, finish: .matte)
        case .device:
            layer = Layer(name: "Screen", content: .image(store.register(
                              ModelRenderTests.solid(160, 100, red: 0.2, green: 0.3, blue: 0.6))), frame: box)
            layer.device = DeviceFrame(kind: .macBookPro, finish: .dark, fit: .fill)
        }
        var document = PhotonzDocument(canvasSize: CGSize(width: 1600, height: 1200))
        document.layers = [layer]
        if camera {
            var lens = SceneCamera()
            lens.tip = 20
            lens.swing = -15
            document.camera = lens
        }
        return document
    }

    /// At every zoom from 100 to 800 percent on a Retina screen, with the
    /// whole canvas or just the window's part of it in view, the tile shows
    /// as much of the piece as the same view of the picture drawn at its own
    /// size does. Before the fix a modelled solid's tile was empty from 2.6
    /// pixels a point flat and from 3 through a camera.
    @Test("The sharp tile shows the piece at every zoom, flat or through a camera",
          arguments: Kind.allCases, [false, true])
    func theTileShowsThePiece(kind: Kind, camera: Bool) throws {
        let store = ImageStore()
        let document = try Self.document(kind, camera: camera, store: store)
        let renderer = DocumentRenderer()
        let whole = try #require(renderer.render(document, store: store))
        for scale in [2.0, 2.6, 3.0, 4.0, 8.0] as [CGFloat] {
            let window = CGRect(x: 300, y: 150, width: 1790 / (scale / 2), height: 1370 / (scale / 2))
            for region in [CGRect(x: 0, y: 0, width: 1600, height: 1200), window] {
                let tile = try #require(renderer.renderTile(document, store: store, region: region, scale: scale))
                let shown = tile.region
                let ref = try #require(whole.cropping(to: CGRect(x: shown.minX, y: shown.minY,
                                                                 width: shown.width, height: shown.height).integral))
                let want = Self.modelShare(ref), got = Self.modelShare(tile.image)
                #expect(want > 0.02, "\(kind) camera \(camera) scale \(scale): nothing to compare against")
                #expect(abs(got - want) <= 0.02 * want + 0.002,
                        "\(kind) camera \(camera) scale \(scale) region \(region): \(got) of the tile vs \(want)")
            }
        }
    }
}
