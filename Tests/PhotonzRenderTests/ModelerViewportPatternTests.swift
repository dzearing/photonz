import AppKit
import CoreGraphics
import Foundation
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// The modelling view's Textured mode draws a pattern made by code where the
/// real-light picture draws it, from the same Metal source
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Modelling view: a pattern shows in Textured")
struct ModelerViewportPatternTests {

    static func floor() throws -> ModelerViewport.Shape {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 4, height: 3), on: nil)])
        return ModelerViewport.Shape(body)
    }

    static func dressed(_ pattern: MaterialPattern?, turn: Double = 0) -> ModelerViewport.Dress {
        ModelerViewport.Dress(worn: [ModelWorn(surface: nil, material: .ceramic, pattern: pattern,
                                               placement: turn == 0 ? nil : MaterialPlacement(turn: turn))])
    }

    /// Luminance down the middle of the picture (across z on the floor) and
    /// across it (along x).
    static func readings(_ image: CGImage) -> (down: [Double], across: [Double]) {
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(image)
        func lum(_ x: Int, _ y: Int) -> Double {
            let i = (y * w + x) * 4
            return ModelerViewportFaceTests.luminance(SIMD3(Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255,
                                                            Double(bytes[i + 2]) / 255))
        }
        let down = stride(from: h * 3 / 8, to: h * 5 / 8, by: 1).map { lum(w / 2 + 3, $0) }
        let across = stride(from: w * 3 / 8, to: w * 5 / 8, by: 1).map { lum($0, h / 2 + 3) }
        return (down, across)
    }

    static func spread(_ v: [Double]) -> Double { MaterialPatternRenderTests.spread(v) }

    static let stripes = MaterialPattern(kind: .stripes, size: 0.25, colorHex: "#000000", contrast: 0.9,
                                         sharpness: 1, warp: 0, stretch: 200, relief: 0)

    @Test func stripesShowInTextured() throws {
        let eye = SIMD3<Float>(0, 6, 0.01)
        let plain = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                  dress: Self.dressed(nil)))
        let striped = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                    dress: Self.dressed(Self.stripes)))
        ModelerViewportFaceTests.keep(striped, "pattern-textured-stripes")
        let a = Self.spread(Self.readings(plain).down), b = Self.spread(Self.readings(striped).down)
        #expect(b > a * 4 && b > 0.04, "striped spread \(b) against plain \(a)")
    }

    @Test func aWoodShowsItsGrainInTextured() throws {
        // A species compiles into SceneKit's surface as it does into the
        // real-light trace, and shows its boards' grain, not a flat colour.
        var change = MaterialPattern.Change()
        change.species = .walnut
        let walnut = change.applied(to: nil, on: .rawWood)
        let eye = SIMD3<Float>(0, 3, 0.01)
        let plain = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                  dress: Self.dressed(nil)))
        let wood = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                 dress: Self.dressed(walnut)))
        ModelerViewportFaceTests.keep(wood, "pattern-textured-walnut")
        let a = Self.spread(Self.readings(plain).down), b = Self.spread(Self.readings(wood).down)
        print("[wood] textured spread: walnut \(b), plain \(a)")
        #expect(b > a * 4 && b > 0.02, "walnut spread \(b) against plain \(a)")
    }

    @Test func aTurnSwingsThemInTexturedToo() throws {
        let eye = SIMD3<Float>(0, 6, 0.01)
        let level = Self.readings(try #require(ModelerViewportFaceTests.picture(
            try Self.floor(), eye: eye, display: .textured, dress: Self.dressed(Self.stripes))))
        let turned = Self.readings(try #require(ModelerViewportFaceTests.picture(
            try Self.floor(), eye: eye, display: .textured, dress: Self.dressed(Self.stripes, turn: 90))))
        #expect(Self.spread(level.down) > Self.spread(level.across) * 3)
        #expect(Self.spread(turned.across) > Self.spread(turned.down) * 3)
    }

    @Test func aPhotoShowsInTexturedInItsOwnColours() throws {
        // A red and blue photo 50 cm wide on a 4 m floor seen from above:
        // red and blue both show, where the plain ceramic is neither.
        let path = try PhotoMaterialRenderTests.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let eye = SIMD3<Float>(0, 6, 0.01)
        let photo = MaterialPattern(kind: .photo, size: 0.5, relief: 0, photo: path)
        let image = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .textured,
                                                                  dress: Self.dressed(photo)))
        ModelerViewportFaceTests.keep(image, "pattern-textured-photo")
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(image)
        var reds = 0, blues = 0
        for y in stride(from: h * 3 / 8, to: h * 5 / 8, by: 2) {
            for x in stride(from: w * 3 / 8, to: w * 5 / 8, by: 2) {
                let i = (y * w + x) * 4
                let r = Int(bytes[i]), b = Int(bytes[i + 2])
                if r - b > 60 { reds += 1 }
                if b - r > 60 { blues += 1 }
            }
        }
        #expect(reds > 20 && blues > 20, "red \(reds), blue \(blues)")
    }

    /// A 1 m square lying flat, drawn `scale` times its size, wearing
    /// `pattern` over ceramic, lit from above and seen from above: its mean
    /// brightness, 0 to 1.
    static func scaledSquare(_ pattern: MaterialPattern, scale: Float,
                             diffuse: CGColor = CGColor(srgbRed: 0.85, green: 0.85, blue: 0.85, alpha: 1)) throws -> Double {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let scene = SCNScene()
        let plane = SCNPlane(width: 1, height: 1)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = diffuse
        material.roughness.contents = NSNumber(value: 0.6)
        plane.materials = [material]
        MaterialPatternShader.lay((pattern, MaterialPlacement()), on: material)
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.scale = SCNVector3(scale, scale, scale)
        scene.rootNode.addChildNode(node)
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .directional
        light.light?.intensity = 1000
        light.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(light)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = Double(scale) * 0.4
        camera.camera?.zNear = Double(scale) * 0.1
        camera.camera?.zFar = Double(scale) * 10
        camera.position = SCNVector3(0, Float(scale) * 3, 0)
        camera.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 128, height: 128), antialiasingMode: .none)
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        ModelerViewportFaceTests.keep(cg, "pattern-scaled-\(Int(scale))-\(pattern.relief)")
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(cg)
        var sum = 0.0
        for i in 0..<(w * h) { sum += Double(bytes[i * 4]) / 255 }
        return sum / Double(w * h)
    }

    @Test func reliefIsAsDeepOnAModelDrawnScaledUp() throws {
        // The canvas draws a model scaled to fit its layer. Relief must lean
        // the surface as far as it does at its own size, not that many
        // times further (a photo with relief went near black on the canvas,
        // 2026-12-16).
        let path = try PhotoMaterialRenderTests.tiles()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let flat = MaterialPattern(kind: .photo, size: 0.25, contrast: 0, relief: 0, photo: path)
        let raised = MaterialPattern(kind: .photo, size: 0.25, contrast: 0, relief: 0.002, photo: path)
        for scale: Float in [1, 200] {
            let a = try Self.scaledSquare(flat, scale: scale), b = try Self.scaledSquare(raised, scale: scale)
            #expect(a > 0.3, "flat at \(scale)x reads \(a)")
            #expect(b > a * 0.75, "with relief at \(scale)x it reads \(b) against \(a) flat")
        }
    }

    @Test func aPhotosColourIsTheSameColourAsAPatternsAtAnyScale() throws {
        // An even grey photo and a pattern made by code in the same grey,
        // fully on, are the same surface: the photo is not darkened on the
        // way to the screen, drawn at its own size or scaled up as on the
        // canvas.
        let path = try PhotoMaterialRenderTests.photoFile("grey", 32, 32) { _, _ in (128, 128, 128) }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let photo = MaterialPattern(kind: .photo, size: 0.25, contrast: 1, relief: 0, photo: path)
        // On a grey material, so the pattern reads the same grey however
        // much of it is on (its boards each take their own shade).
        let code = MaterialPattern(kind: .stripes, size: 0.25, colorHex: "#808080", contrast: 1, sharpness: 1,
                                   warp: 0, stretch: 200, relief: 0)
        let grey = CGColor(srgbRed: 128.0 / 255, green: 128.0 / 255, blue: 128.0 / 255, alpha: 1)
        for scale: Float in [1, 200] {
            let a = try Self.scaledSquare(photo, scale: scale)
            let b = try Self.scaledSquare(code, scale: scale, diffuse: grey)
            #expect(abs(a - b) < 0.06, "at \(scale)x the grey photo reads \(a), the grey pattern \(b)")
        }
    }

    @Test func shadedIgnoresIt() throws {
        // Shaded is the model's own colour: no material, no pattern.
        let eye = SIMD3<Float>(0, 6, 0.01)
        let shaded = try #require(ModelerViewportFaceTests.picture(try Self.floor(), eye: eye, display: .shaded,
                                                                   dress: Self.dressed(Self.stripes)))
        #expect(Self.spread(Self.readings(shaded).down) < 0.02)
    }
}
