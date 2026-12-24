import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit
import Testing
@testable import PhotonzRender

/// A screen under a real light glows like a display and keeps its blacks
/// (`a-device-s-screen-under-a-real-light-glows-like`).
///
/// A display shines with its own picture; a light in the room only gleams on
/// its glass. Before the fix the real-light renderer also lit the picture as
/// if it were paint, so a dark app window on a laptop under a spot turned
/// milky grey: the screen's darkest twentieth read 22 unlit, 115 under a spot
/// at 40 degrees and 210 under a spot behind the camera
/// (`Scripts/device-screen-under-real-light.mjs`).
@Suite("A screen under a real light glows like a display", .serialized)
struct LitScreenTests {
    typealias Shot = LightTransportMeasureTests.Shot
    static let size = LightTransportMeasureTests.size
    /// Its own renderer: one shared with another suite running beside this
    /// one swaps its kept meshes out from under it.
    nonisolated(unsafe) static let renderer = LightTransport()

    static let quality = LightTransport.Quality(samples: 16, airSteps: 1, bounces: 1, samplesPerPass: 8)
    static let camera = LitCamera(position: Vec3(0, 0, 4), target: .zero, fieldOfView: 40)
    static let dark = ModelRenderTests.solid(8, 8, red: 0.12, green: 0.12, blue: 0.12)
    static let mid = ModelRenderTests.solid(8, 8, red: 0.55, green: 0.55, blue: 0.55)
    static let white = ModelRenderTests.solid(8, 8, red: 1, green: 1, blue: 1)
    /// A strong light off to the side, far from where the glass would mirror
    /// it to the eye: on paint it is a bright wash.
    static let side = LitLight.omni(at: Vec3(2.4, 0.4, 1.6), colorHex: "#FFFFFF", intensity: 60, size: 0.05)
    /// The middle of the frame, where the screen is.
    static let middle = CGPoint(x: size.width / 2, y: size.height / 2)

    static func render(_ solids: [LitSolid], lights: [LitLight], pictures: [String: CGImage] = [:],
                       meshes: [String: LitMesh] = [:]) throws -> Shot {
        let scene = LitScene(camera: camera, lights: lights, solids: solids,
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0)
        let lt = try #require(Self.renderer)
        let frame = try #require(lt.render(scene, size: size, quality: quality, pictures: pictures, meshes: meshes))
        return Shot(frame.image)
    }

    // MARK: A model's screen (a glowing mesh surface)

    static func screenMesh(_ picture: CGImage) throws -> LitMesh {
        try LitMeshTests.mesh(SCNPlane(width: 2, height: 2)).dressed(screens: ["Body": picture])
    }

    static let screenSolid = LitSolid(name: "Screen", shape: .mesh("s", size: Vec3(2, 2, 0)), position: .zero)

    @Test("A model's screen keeps its own colours under a strong light")
    func aModelsScreenIsNotLitAsPaint() throws {
        for picture in [Self.dark, Self.mid] {
            let mesh = try Self.screenMesh(picture)
            let unlit = try Self.render([Self.screenSolid], lights: [], meshes: ["s": mesh]).mean(Self.middle, radius: 8)
            let lit = try Self.render([Self.screenSolid], lights: [Self.side], meshes: ["s": mesh])
                .mean(Self.middle, radius: 8)
            #expect(abs(lit - unlit) < 0.02, "unlit \(unlit), lit \(lit)")
        }
    }

    @Test("A model's screen still gleams where its glass mirrors the light")
    func aModelsScreenStillGleams() throws {
        let mesh = try Self.screenMesh(Self.dark)
        // Mirrored to the eye about a third of the way up the screen.
        let mirrored = LitLight.omni(at: Vec3(0, 1.2, 3), colorHex: "#FFFFFF", intensity: 60, size: 0.15)
        let unlit = try Self.render([Self.screenSolid], lights: [], meshes: ["s": mesh])
        let lit = try Self.render([Self.screenSolid], lights: [mirrored], meshes: ["s": mesh])
        let brightest = { (shot: Shot) -> Float in
            var top: Float = 0
            for y in 90..<450 { for x in 300..<660 { top = max(top, shot.linear[y * shot.width + x]) } }
            return top
        }
        #expect(brightest(lit) > brightest(unlit) + 0.15, "unlit \(brightest(unlit)), lit \(brightest(lit))")
    }

    @Test("A surface a model file makes glow with a picture is a display; one glowing a colour is not")
    func aGlowingPictureIsADisplay() {
        let screen = SCNMaterial()
        screen.lightingModel = .lambert
        screen.diffuse.contents = CGColor(gray: 0, alpha: 1)
        screen.emission.contents = Self.mid
        #expect(LitMesh.surface(of: screen).isDisplay)
        #expect(LitMesh.surface(of: screen).clearcoat > 0)
        let lamp = SCNMaterial()
        lamp.lightingModel = .physicallyBased
        lamp.diffuse.contents = CGColor(gray: 0.8, alpha: 1)
        lamp.emission.contents = CGColor(red: 1, green: 0.3, blue: 0, alpha: 1)
        #expect(!LitMesh.surface(of: lamp).isDisplay)
    }

    // MARK: A device's screen (a card that shines where its second picture says)

    static func card(shines: Bool) -> LitSolid {
        LitSolid(name: "Card", shape: .cutout(width: 2, height: 2), position: .zero,
                 material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.5, clearcoat: 0.2),
                 pictureName: "card", shinePictureName: shines ? "screen" : nil)
    }

    @Test("A card that shines keeps its own colours under a strong light, and glows with none")
    func aShiningCardIsNotLitAsPaint() throws {
        for picture in [Self.dark, Self.mid] {
            let pictures = ["card": picture, "screen": Self.white]
            let unlit = try Self.render([Self.card(shines: true)], lights: [], pictures: pictures)
                .mean(Self.middle, radius: 8)
            let lit = try Self.render([Self.card(shines: true)], lights: [Self.side], pictures: pictures)
                .mean(Self.middle, radius: 8)
            #expect(abs(lit - unlit) < 0.02, "unlit \(unlit), lit \(lit)")
            // It glows in the dark with its own picture.
            let own = Double(LitScreenTests.linear(picture))
            #expect(abs(unlit - own) < own * 0.35 + 0.004, "unlit \(unlit), its picture \(own)")
        }
        // The same card that does not shine is lit as paint: the measure can tell.
        let pictures = ["card": Self.dark]
        let paint = try Self.render([Self.card(shines: false)], lights: [Self.side], pictures: pictures)
            .mean(Self.middle, radius: 8)
        #expect(paint > 0.03, "paint \(paint)")
    }

    static func linear(_ image: CGImage) -> Float {
        Shot(image).linear[0]
    }
}

/// The whole way, as `Scripts/device-screen-under-real-light.mjs` measures it
/// in the app: a picture half near black, half light grey on the near-black
/// MacBook Pro placed as `set_device` places it, drawn unlit and under a real
/// spot two ways. The screen's darkest and brightest twentieths, 0 to 255.
@Suite("A device's screen under a real light keeps its blacks", .serialized, .filmFrameLight)
struct DeviceScreenUnderRealLightTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    /// Top half #161616, bottom half #C0C0C0.
    static let halves: CGImage = {
        let width = 1600, height = 1000
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0x16 / 255.0, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        context.setFillColor(CGColor(gray: 0xC0 / 255.0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        return context.makeImage()!
    }()

    static func frame(_ light: SceneLight?, _ name: String) throws -> CGImage {
        let store = ImageStore()
        var layer = Layer(name: "window", content: .image(store.register(halves)),
                          frame: CGRect(x: 499, y: 216, width: 921, height: 648))
        layer.device = DeviceFrame(kind: .macBookPro, finish: .dark, fit: .fill)
        layer.turn3D = LayerTurn3D(rotationX: DeviceFrame.standardTip, rotationY: DeviceFrame.standardSwing,
                                   depth: 140)
        let set = Layer(name: "Set", content: .image(store.register(
                            ModelRenderTests.solid(16, 9, red: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x13 / 255.0))),
                        frame: CGRect(origin: .zero, size: canvas))
        var doc = PhotonzDocument(canvasSize: canvas, layers: [set, layer])
        doc.light = light
        let image = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        DeviceFrameRenderTests.keep(image, "screen-under-light-\(name)")
        return image
    }

    /// The screen's darkest and brightest twentieths over `box`.
    static func levels(_ image: CGImage, _ box: CGRect) -> (dark: Int, bright: Int) {
        let px = SceneLightRenderTests.Pixels(image)
        var greys: [Int] = []
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                let i = (y * px.width + x) * 4
                greys.append((Int(px.data[i]) * 299 + Int(px.data[i + 1]) * 587 + Int(px.data[i + 2]) * 114) / 1000)
            }
        }
        greys.sort()
        return (greys[greys.count / 20], greys[greys.count * 95 / 100])
    }

    static func spot(angle: Double, altitude: Double) -> SceneLight {
        var light = SceneLight(angle: angle, altitude: altitude, softness: 0.2, strength: 0.9)
        light.real = .spot
        light.haze = 0
        light.dust = 0
        return light
    }

    /// Well inside the screen, across both halves of the picture.
    static let screen = CGRect(x: 760, y: 300, width: 360, height: 300)

    @Test("Under a spot at 40 degrees and a spot behind, the screen keeps its blacks and its brights")
    func keepsItsBlacks() throws {
        let unlit = Self.levels(try Self.frame(nil, "unlit"), Self.screen)
        for (name, light) in [("spot", Self.spot(angle: 150, altitude: 40)),
                              ("behind", Self.spot(angle: 60, altitude: 70))] {
            let lit = Self.levels(try Self.frame(light, name), Self.screen)
            #expect(abs(lit.dark - unlit.dark) <= 30, "\(name): dark \(lit.dark), unlit \(unlit.dark)")
            #expect(abs(lit.bright - unlit.bright) <= 25, "\(name): bright \(lit.bright), unlit \(unlit.bright)")
        }
    }
}
