import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// A device's screen stays sharp when the camera pushes in on it, lit or
/// unlit (`a-device-s-screen-stays-sharp-when-the-camera-pu`).
///
/// A Retina sized card of fine stripes (16 px a pair) plays on the near-black
/// MacBook Pro, placed and turned as `set_device` places it on a 1920 by 1080
/// frame; the camera frames it wide (depth 0) and close (depth 760, about
/// twice as big). The stripes' contrast in the middle of the screen, 0 (mush)
/// to 1 (black and white), is the measure `Scripts/device-screen-close-up.mjs`
/// reads in the app. Before the fix: wide 0.43, close 0.32 with a beat pattern
/// (the device drawn at its flat size, then enlarged by the camera), close
/// under a real spot 0.031.
@Suite("A device's screen stays sharp close up", .serialized)
struct DeviceScreenCloseUpTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// 3456 by 2234 (a 16 inch Retina screen): 8 px black, 8 px white.
    static let stripes: CGImage = {
        let width = 3456, height = 2234
        var data = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where x % 16 < 8 {
                let i = (y * width + x) * 4
                data[i] = 16; data[i + 1] = 16; data[i + 2] = 16
            }
        }
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }()

    /// The laptop as `set_device` leaves it: its box, the standard tip and
    /// swing, lifted 140 toward the camera.
    static func document(depth: Double, light: SceneLight?, store: ImageStore) -> PhotonzDocument {
        var layer = Layer(name: "stripes", content: .image(store.register(stripes)),
                          frame: CGRect(x: 499, y: 216, width: 921, height: 648))
        layer.device = DeviceFrame(kind: .macBookPro, finish: .dark, fit: .fill)
        layer.turn3D = LayerTurn3D(rotationX: DeviceFrame.standardTip, rotationY: DeviceFrame.standardSwing,
                                   depth: 140)
        var doc = PhotonzDocument(canvasSize: canvas, layers: [layer])
        doc.light = light
        doc.camera = SceneCamera(depth: depth, y: 80)
        return doc
    }

    /// (p95 - p5) / (p95 + p5) of grey over `box` (top-left space).
    static func contrast(_ image: CGImage, _ box: CGRect) -> Double {
        let px = SceneLightRenderTests.Pixels(image)
        var greys: [Int] = []
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                let i = (y * px.width + x) * 4
                greys.append((Int(px.data[i]) * 299 + Int(px.data[i + 1]) * 587 + Int(px.data[i + 2]) * 114) / 1000)
            }
        }
        greys.sort()
        let lo = Double(greys[greys.count * 5 / 100]), hi = Double(greys[greys.count * 95 / 100])
        return (hi - lo) / max(1, hi + lo)
    }

    static let wideBox = CGRect(x: 900, y: 300, width: 120, height: 120)
    static let closeBox = CGRect(x: 900, y: 380, width: 120, height: 120)

    static func frame(depth: Double, light: SceneLight?) throws -> CGImage {
        let store = ImageStore()
        let doc = document(depth: depth, light: light, store: store)
        let image = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        DeviceFrameRenderTests.keep(image, "close-up-\(Int(depth))-\(light?.real == nil ? "unlit" : "lit")")
        return image
    }

    /// A spot at a graze, as the reel lit it.
    static var spot: SceneLight {
        var light = SceneLight(angle: 178, altitude: 12, softness: 0.15, strength: 0.9)
        light.real = .spot
        light.haze = 0
        light.dust = 0
        return light
    }

    @Test("Unlit: the close framing resolves the stripes, and never reads softer than the wide one")
    func unlit() throws {
        let wide = Self.contrast(try Self.frame(depth: 0, light: nil), Self.wideBox)
        let close = Self.contrast(try Self.frame(depth: 760, light: nil), Self.closeBox)
        #expect(close >= 0.7, "close \(close), wide \(wide)")
        #expect(close >= wide, "close \(close), wide \(wide)")
    }

    @Test("Under a real spot at a graze: the close framing still resolves the stripes")
    func lit() throws {
        let wide = Self.contrast(try Self.frame(depth: 0, light: Self.spot), Self.wideBox)
        let close = Self.contrast(try Self.frame(depth: 760, light: Self.spot), Self.closeBox)
        // 0.62 when the light still lit the screen as paint: the film curve
        // that lighting went through crushed the half-covered pixels between
        // stripes. The screen now shines at its own tones
        // (`a-device-s-screen-under-a-real-light-glows-like`), 0.58, and what
        // softness is left is the lit piece drawn at about 2.2 times of the 3
        // the camera needs (the whole device region must fit the model
        // renderer's largest side).
        #expect(close >= 0.55, "close \(close), wide \(wide)")
        #expect(close >= wide, "close \(close), wide \(wide)")
    }
}
