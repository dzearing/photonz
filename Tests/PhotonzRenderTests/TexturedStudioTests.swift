import AppKit
import CoreGraphics
import Metal
import PhotonzCore
@testable import PhotonzRender
import SceneKit
import simd
import Testing

/// The modelling view's Textured mode against the real-light picture, on the
/// sphere and the car-like body of `CarStudio` under the studio preset, from
/// one camera (`car-materials-and-studio-light-clear-coat-metall`).
@Suite("Textured is close to the render", .serialized)
struct TexturedStudioTests {
    static let size = CGSize(width: 960, height: 480)
    nonisolated(unsafe) static let renderer = LightTransport()

    /// A picked face can still be judged by eye: the accent over it is
    /// fainter the darker its finish, so carbon does not turn blue.
    @Test func aPickedDarkFaceIsTintedLessThanABrightOne() {
        let dark = ModelerViewport.pickedGlow(over: NaturalMaterial.carbonFiber.material(tintHex: nil).rgbLinear)
        let bright = ModelerViewport.pickedGlow(over: NaturalMaterial.chrome.material(tintHex: nil).rgbLinear)
        #expect(dark > 0.02 && dark < 0.07)
        #expect(bright > dark * 2 && bright <= 0.18)
    }

    /// Textured, with `behind` (what the trace draws with no model) as what
    /// stands round it, so glass is judged on what shows through it too.
    static func textured(_ material: NaturalMaterial?, hex: String, behind: CGImage?, light: SceneLight? = nil,
                         tuning: MaterialTuning? = nil, size: CGSize = size, mesh: PrimitiveMesh = CarStudio.both,
                         groundShadow: Bool = false) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let shape = ModelerViewport.Shape(mesh: mesh, runs: [])
        let worn = material.map { [ModelWorn(surface: nil, material: $0, finish: tuning)] } ?? []
        let faces = ModelerViewport.texturedFaces(shape, colourHex: hex, lit: [], dress: .init(worn: worn, light: light))
        let scene = SCNScene()
        scene.background.contents = NSColor.black
        scene.rootNode.addChildNode(faces)
        // The view's own lights stay on: Textured must not answer to them.
        for (type, intensity) in [(SCNLight.LightType.ambient, 420.0), (.directional, 750)] {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = type
            n.light?.intensity = intensity
            n.eulerAngles = SCNVector3(-0.9, 0.55, 0)
            if groundShadow, type == .directional, let light = n.light {
                // The view's Ground Shadow (`ModelerStage.addShadowFloor`).
                light.castsShadow = true
                light.shadowMode = .deferred
                light.shadowRadius = 10
                light.shadowSampleCount = 16
                light.shadowMapSize = CGSize(width: 2048, height: 2048)
                light.shadowColor = NSColor(white: 0, alpha: 0.45)
                let floor = SCNNode(geometry: SCNPlane(width: 400, height: 400))
                floor.geometry?.firstMaterial?.lightingModel = .shadowOnly
                floor.eulerAngles.x = -.pi / 2
                floor.position.y = -0.8
                scene.rootNode.addChildNode(floor)
            }
            scene.rootNode.addChildNode(n)
        }
        let cam = CarStudio.camera, camera = SCNNode()
        func f(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 100
        camera.camera?.fieldOfView = cam.fieldOfView
        camera.camera?.projectionDirection = .vertical
        camera.simdPosition = f(cam.position)
        camera.simdLook(at: f(cam.target), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        if let behind {
            let far = 60.0, tall = 2 * far * tan(cam.fieldOfView * .pi / 360)
            let plane = SCNPlane(width: tall * size.width / size.height, height: tall)
            plane.firstMaterial?.lightingModel = .constant
            plane.firstMaterial?.diffuse.contents = behind
            let node = SCNNode(geometry: plane)
            node.position = SCNVector3(0, 0, -far)
            camera.addChildNode(node)
        }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// The studio with nothing in it.
    static func empty(size: CGSize = size) throws -> CGImage {
        let lt = try #require(renderer)
        var scene = CarStudio.scene()
        scene.solids.removeLast()
        return try #require(lt.render(scene, size: size, quality: .still, meshes: [:])?.image)
    }

    /// Which pixels the model covers.
    static func covered(size: CGSize = size) throws -> [Bool] {
        let flat = try #require(textured(.light, hex: "#FFFFFF", behind: nil, tuning: MaterialTuning(brightness: 60), size: size))
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(flat)
        return (0..<w * h).map { bytes[$0 * 4] > 250 }
    }

    /// The mean difference over the model's pixels, as a share of white.
    static func difference(_ a: CGImage, _ b: CGImage, over mask: [Bool]) -> Double {
        let x = ModelerViewportFaceTests.pixels(a).bytes, y = ModelerViewportFaceTests.pixels(b).bytes
        var sum = 0.0, n = 0.0
        for i in mask.indices where mask[i] {
            for c in 0..<3 { sum += abs(Double(x[i * 4 + c]) - Double(y[i * 4 + c])) }
            n += 3
        }
        return sum / n / 255
    }

    static let finishes: [(NaturalMaterial, String)] = [
        (.carPaint, "#8E0A12"), (.chrome, "#FFFFFF"), (.brushedAluminum, "#FFFFFF"), (.tintedGlass, "#1F262B"),
        (.rubber, "#0A0A0A"), (.carbonFiber, "#55575B"), (.light, "#FFF1DC"),
    ]

    @Test func everyCarMaterialIsWithinFivePercentOfTheRender() throws {
        let lt = try #require(Self.renderer)
        let behind = try Self.empty(), mask = try Self.covered()
        #expect(mask.filter { $0 }.count > 60_000)
        for (material, hex) in Self.finishes {
            let quality: LightTransport.Quality = LightTransportDumpTests.folder == nil
                ? .init(samples: 24, airSteps: 2, bounces: 3, samplesPerPass: 8) : .still
            let traced = try #require(CarStudio.traced(lt, material, hex: hex, quality: quality, size: Self.size))
            let drawn = try #require(Self.textured(material, hex: hex, behind: behind))
            let off = Self.difference(traced, drawn, over: mask)
            print("[textured] \(material.rawValue) \((off * 10000).rounded() / 100) percent")
            LightTransportDumpTests.write(traced, "textured/\(material.rawValue)-render.png")
            LightTransportDumpTests.write(drawn, "textured/\(material.rawValue)-textured.png")
            #expect(off < 0.05, "\(material.rawValue) is \(off) off")
        }
    }
}

extension TexturedStudioTests {
    @Test(.enabled(if: LightTransportDumpTests.folder != nil)) func brushedUnsmoothed() throws {
        let lt = try #require(LightTransport())
        lt.smoothsBouncedLight = false
        let q = LightTransport.Quality(samples: 256, airSteps: 2, bounces: 3, samplesPerPass: 8)
        for m in [NaturalMaterial.brushedAluminum, .carPaint] {
            let traced = try #require(CarStudio.traced(lt, m, hex: "#8E0A12", quality: q, size: Self.size))
            LightTransportDumpTests.write(traced, "textured/\(m.rawValue)-raw.png")
        }
    }
}
