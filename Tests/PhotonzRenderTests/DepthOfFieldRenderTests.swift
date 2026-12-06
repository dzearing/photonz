import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// A turned window under the camera's depth of field is sharp along the line
/// at the focus and softer toward its far edge, and a focus pull moves that
/// line across it (task depth-of-field-softens-a-turned-window-toward-it).
///
/// Sharpness is read as the mean step between neighbouring pixels over a small
/// patch of a fine checkerboard, divided by the same patch drawn with no depth
/// of field at all, so the window's own foreshortening never counts as blur.
@Suite("Depth of field: a turned window is soft by the depth of each part of it")
struct DepthOfFieldRenderTests {

    static let canvas = CGSize(width: 400, height: 300)
    static let windowBox = CGRect(x: 100, y: 75, width: 200, height: 150)

    /// A checkerboard of `cell`-point squares, the finest detail a window has.
    static func checkerboard(width: Int, height: Int, cell: Int) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where ((x / cell) + (y / cell)) % 2 == 0 {
                let index = (y * width + x) * 4
                bytes[index] = 20
                bytes[index + 1] = 20
                bytes[index + 2] = 20
            }
        }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    struct Scene {
        let store = ImageStore()
        var document: PhotonzDocument
        let windowID: UUID

        init(rotationY: Double = 30) {
            let ref = store.register(DepthOfFieldRenderTests.checkerboard(width: 200, height: 150, cell: 3))
            var window = Layer(name: "Window", content: .image(ref), frame: DepthOfFieldRenderTests.windowBox)
            window.turn3D = LayerTurn3D(rotationY: rotationY)
            windowID = window.id
            document = PhotonzDocument(canvasSize: DepthOfFieldRenderTests.canvas, layers: [window])
        }

        func render(scale: CGFloat = 1) throws -> Space3DRenderTests.Pixels {
            Space3DRenderTests.Pixels(try #require(DocumentRenderer().render(document, store: store, scale: scale)))
        }

        /// Where a point of the window's own box is drawn.
        func drawn(_ point: CGPoint) throws -> CGPoint {
            let quad = try #require(document.drawnQuad(of: windowID))
            let map = try #require(Homography(box: DepthOfFieldRenderTests.windowBox, to: quad))
            return try #require(map.apply(point))
        }

        /// The depth a point of the window's box ends up at.
        func depth(_ point: CGPoint) throws -> Double {
            let window = try #require(document.layer(id: windowID))
            return try #require(window.spaceAffine()).apply(Point3D(point)).z
        }
    }

    /// The mean step between neighbouring pixels in a patch round `centre`.
    static func detail(_ pixels: Space3DRenderTests.Pixels, at centre: CGPoint, radius: Int = 5) -> Double {
        var sum = 0.0
        var count = 0
        let cx = Int(centre.x.rounded()), cy = Int(centre.y.rounded())
        for y in (cy - radius * 3)...(cy + radius * 3) {
            for x in (cx - radius)...(cx + radius) {
                let here = pixels.at(x, y).g, right = pixels.at(x + 1, y).g, below = pixels.at(x, y + 1).g
                sum += Double(abs(here - right) + abs(here - below))
                count += 1
            }
        }
        return sum / Double(max(count, 1))
    }

    /// How sharp the patch at a point of the window's box is, against the same
    /// patch with no depth of field: 1 is as sharp as it can be.
    static func sharpness(_ scene: Scene, at point: CGPoint, scale: CGFloat = 1) throws -> Double {
        var plain = scene
        plain.document.camera = nil
        let centre = try scene.drawn(point)
        let at = CGPoint(x: centre.x * scale, y: centre.y * scale)
        let soft = detail(try scene.render(scale: scale), at: at)
        let sharp = detail(try plain.render(scale: scale), at: at)
        return sharp > 0 ? soft / sharp : 0
    }

    @Test("A window swung 30 degrees is sharp on the focus line and under half as sharp at its far quarter, on the canvas and in a 2x export")
    func swungWindow() throws {
        var scene = Scene()
        let middle = CGPoint(x: Self.windowBox.midX, y: Self.windowBox.midY)
        scene.document.camera = SceneCamera(focus: CameraFocus(depth: try scene.depth(middle), amount: 16))
        let farQuarter = CGPoint(x: Self.windowBox.maxX - Self.windowBox.width / 8, y: Self.windowBox.midY)
        let nearQuarter = CGPoint(x: Self.windowBox.minX + Self.windowBox.width / 8, y: Self.windowBox.midY)
        for scale in [CGFloat(1), 2] {
            let onLine = try Self.sharpness(scene, at: middle, scale: scale)
            let far = try Self.sharpness(scene, at: farQuarter, scale: scale)
            let near = try Self.sharpness(scene, at: nearQuarter, scale: scale)
            #expect(onLine > 0.8, "the focus line keeps its detail at \(scale)x: \(onLine)")
            #expect(far < onLine / 2, "the far quarter is under half as sharp at \(scale)x: \(far) against \(onLine)")
            #expect(near < onLine / 2, "and so is the near quarter, as far in front: \(near) against \(onLine)")
            // Steadily: halfway out is softer than the line and sharper than the quarter.
            let halfway = CGPoint(x: (middle.x + farQuarter.x) / 2, y: middle.y)
            let between = try Self.sharpness(scene, at: halfway, scale: scale)
            #expect(between < onLine && between > far, "steadily softer: \(onLine), \(between), \(far)")
        }
    }

    @Test("Focus racked from the near edge to the far edge moves the sharp line across the window without a jump")
    func rack() throws {
        var scene = Scene()
        let row = Self.windowBox.midY
        let xs = stride(from: Self.windowBox.minX + 12, through: Self.windowBox.maxX - 12, by: 8).map { $0 }
        var last: CGFloat?
        for step in 0...6 {
            let from = Self.windowBox.minX + 12, to = Self.windowBox.maxX - 12
            let x = from + (to - from) * CGFloat(step) / 6
            scene.document.camera = SceneCamera(focus: CameraFocus(depth: try scene.depth(CGPoint(x: x, y: row)),
                                                                   amount: 16))
            let pixels = try scene.render()
            var best = xs[0]
            var bestDetail = -1.0
            for candidate in xs {
                let value = Self.detail(pixels, at: try scene.drawn(CGPoint(x: candidate, y: row)), radius: 3)
                if value > bestDetail { bestDetail = value; best = candidate }
            }
            #expect(abs(best - x) <= 16, "focus on \(x) is sharpest at \(best)")
            if let last {
                #expect(best >= last, "the sharp line only moves one way: \(last) then \(best)")
                #expect(best - last <= 60, "no jump: \(last) then \(best)")
            }
            last = best
        }
    }

    @Test("A turned blur is as soft at a depth as a card square on to the camera is at that depth")
    func matchesTheGaussian() throws {
        // A card pushed back 100 points with blur 8 per hundred is 8 points
        // soft all over, the gaussian path. The same edge through the masked
        // blur with its mask full white has to come out as wide.
        let edge = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 100, y: 0, width: 200, height: 40))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 40)))
        let sigma: CGFloat = 8
        let gaussian = edge.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: edge.extent)
        let mask = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: edge.extent)
        let masked = edge.clampedToExtent().applyingFilter("CIMaskedVariableBlur", parameters: [
            "inputMask": mask, kCIInputRadiusKey: sigma * DepthOfFieldBlur.radiusPerSigma,
        ]).cropped(to: edge.extent)
        func width(_ image: CIImage) throws -> Int {
            let context = CIContext()
            let cg = try #require(context.createCGImage(image, from: edge.extent))
            let pixels = Space3DRenderTests.Pixels(cg)
            // From 10% to 90% up the edge at x = 100.
            let row = (0..<400).map { pixels.at($0, 20).r }
            let low = row.firstIndex { $0 > 25 } ?? 0
            let high = row.firstIndex { $0 > 230 } ?? 0
            return high - low
        }
        let wide = try width(gaussian), measured = try width(masked)
        #expect(abs(wide - measured) <= max(2, wide / 6), "gaussian \(wide) px, masked \(measured) px")
    }
}
