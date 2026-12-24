import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import Testing

/// Black and near-black rubber, soft-touch plastic, fabric and velvet are
/// black, as the same colour in glossy plastic is
/// (`dark-rubber-soft-touch-fabric-and-velvet-render`): measured on boxes
/// that are parts of one model, their colour and material keyed on the part,
/// the way an agent dresses a car.
@Suite("Dark matte materials, rendered", .serialized, .filmFrameLight)
struct DarkMatteRenderTests {
    typealias Shot = NaturalMaterialRenderTests.Shot
    static let matte: [NaturalMaterial] = [.rubber, .softTouchPlastic, .fabric, .velvet]
    static let canvas = CGSize(width: 640, height: 360)
    static let half = 0.2

    /// The sports car reel's stage: a black sweep, a window light overhead
    /// and a studio behind the camera, all of it on the boxes' fronts.
    static var reelStage: SceneLight {
        var light = SceneLight(angle: 100, altitude: 75, softness: 0.9, strength: 0.6)
        light.real = .area
        light.haze = 0
        light.dust = 0
        light.floor = SceneFloor(gloss: 0.85, colorHex: "#000000", sweep: 1)
        light.environment = LitEnvironment(.studio, intensity: 0.6, turn: 180)
        return light
    }

    /// A window light on its own.
    static var window: SceneLight {
        var light = reelStage
        light.angle = 145
        light.altitude = 40
        light.environment = nil
        return light
    }

    /// A box per material in `hex`, side by side, and the middle of each
    /// front in linear light.
    static func fronts(_ materials: [NaturalMaterial], _ hex: String, light: SceneLight,
                       dump: String? = nil) throws -> [SIMD3<Float>] {
        let store = ImageStore()
        var bodies: [ModelRef: ModelerBody] = [:]
        var parts: [ModelerPart] = []
        for (i, material) in materials.enumerated() {
            var body = ModelerBody()
            let x = (Double(i) - Double(materials.count - 1) / 2) * 0.6
            try body.run([.draw(.rectangle(center: Vec3(x, 0, 0), width: half * 2, height: half * 2), on: nil),
                          .pushPull(.last, by: half * 2, newFace: false)])
            let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
            store.register(model: body.stored(), as: ref)
            bodies[ref] = body
            parts.append(ModelerPart(name: "\(material.rawValue) \(i)", body: ref))
        }
        let assembly = ModelerAssembly(loose: nil, tree: ModelerPartTree(parts)) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: ModeledSolid.defaultColor))
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        let loose = ModelRef(fileExtension: ModeledSolid.fileExtension)
        store.register(model: ModelerBody().stored(), as: loose)
        var modeled = ModeledSolid(body: loose, colorHex: ModeledSolid.defaultColor)
        modeled.partTree = ModelerPartTree(parts)
        for (part, material) in zip(parts, materials) {
            modeled.settingPartColorKeys(part.id, [(0, hex, nil)])
            modeled.settingPartMaterialKeys(part.id, [(0, material, nil)])
        }
        var content = ModelContent(asset: asset, materials: made.materials)
        content.modeled = modeled
        let width = 560.0, wide = Double(materials.count - 1) * 0.6 + half * 2
        let height = width * half * 2 / wide
        let frame = CGRect(x: 40, y: (360 - height) / 2, width: width, height: height)
        let poster = store.register(ModelRenderTests.solid(64, 64, red: 0.5, green: 0.5, blue: 0.5))
        var document = PhotonzDocument(canvasSize: canvas)
        // As the renderer is handed it on the timeline: wearing its keys now.
        document.addLayer(Layer.model(content, poster: poster, name: "Boxes", frame: frame)
            .withModelPartsShown(atMotionMS: 0, cycleMS: 1000))
        document.light = light
        let image = try #require(DocumentRenderer(forStills: true).render(document, store: store))
        if let dump { LightTransportDumpTests.write(image, "dark-matte/\(dump).png") }
        let shot = Shot(image)
        return materials.indices.map { i in
            let x = frame.minX + (Double(i) * 0.6 + half) / wide * frame.width
            return shot.mean(CGPoint(x: x, y: frame.midY), radius: 12)
        }
    }

    /// Each matte box against a glossy one standing in the very same place.
    @Test(arguments: ["#000000", "#0A0A0B", "#1C1C1E"], ["studio", "window"])
    func blackIsBlackInEveryMatteMaterial(_ hex: String, _ stage: String) throws {
        let light = stage == "studio" ? Self.reelStage : Self.window
        let seen = try Self.fronts(Self.matte, hex, light: light, dump: "\(stage)-\(hex.dropFirst())").map(Shot.luma)
        let gloss = try Self.fronts(Self.matte.map { _ in .glossyPlastic }, hex, light: light).map(Shot.luma)
        for (material, (value, plain)) in zip(Self.matte, zip(seen, gloss)) {
            print("[dark] \(stage) \(hex) \(material.rawValue) \(value) against gloss \(plain)")
            #expect(abs(value - plain) < 0.03, "\(material.rawValue) in \(hex) under \(stage): \(value), gloss \(plain)")
        }
    }

    /// A dark box still shows its shape: its front is not the same black as
    /// nothing at all.
    @Test func aBlackTyreIsNotAHole() throws {
        let rubber = try #require(try Self.fronts([.rubber, .rubber], "#0A0A0B", light: Self.reelStage).first)
        #expect(Shot.luma(rubber) > 0.004)
    }

    /// A round black thing is black where it turns away too: a rough skin's
    /// mirror grows toward the edge, and it drew a brown rim round a tyre.
    @Test(arguments: matte)
    func aBlackRoundThingIsBlackAtItsEdges(_ material: NaturalMaterial) throws {
        let size = CGSize(width: 480, height: 480), middle = CGPoint(x: 240, y: 240)
        let ball = try CarMaterialRenderTests.ball(material, "#0A0A0B", size: size, light: Self.reelStage)
        let gloss = try CarMaterialRenderTests.ball(.glossyPlastic, "#0A0A0B", size: size, light: Self.reelStage)
        // How far down and across the ball's outline reaches, found on a
        // white one against the dark set.
        let white = try CarMaterialRenderTests.ball(.paper, "#FFFFFF", size: size)
        var radius = 0.0
        for x in 240..<480 where Shot.luma(white.at(x, 240)) > 0.2 { radius = Double(x) - middle.x }
        #expect(radius > 100)
        var sum = 0.0, plain = 0.0, n = 0.0
        for degrees in stride(from: 0, to: 360, by: 5) {
            let a = Double(degrees) * .pi / 180, r = radius * 0.95
            let x = Int(middle.x + cos(a) * r), y = Int(middle.y + sin(a) * r)
            sum += Shot.luma(ball.at(x, y))
            plain += Shot.luma(gloss.at(x, y))
            n += 1
        }
        print("[dark] edge \(material.rawValue) \(sum / n) against gloss \(plain / n)")
        #expect(sum <= plain, "\(material.rawValue)'s rim \(sum / n), gloss's \(plain / n)")
    }

    /// Light colours are what they were before black was made black: these
    /// were measured on the build before it.
    @Test func lightColoursAreAsTheyWere() throws {
        let before: [String: [Double]] = ["#FFFFFF": [0.9853, 0.9898, 0.9829, 0.9553, 0.9792],
                                          "#808080": [0.7839, 0.8177, 0.7812, 0.7258, 0.7106]]
        for (hex, was) in before {
            let now = try Self.fronts(Self.matte + [.glossyPlastic], hex, light: Self.reelStage,
                                      dump: "light-\(hex.dropFirst())").map(Shot.luma)
            for (a, b) in zip(now, was) { #expect(abs(a - b) < 0.01, "\(hex): \(now) was \(was)") }
        }
    }

    /// The extruded and one-material path: what a surface sends back goes by
    /// the colour it has, not by the material's own standing colour.
    @Test func aSurfaceWearsItsMaterialInItsOwnColour() throws {
        func layers(_ hex: String) throws -> LitSurface {
            let ball = CarStudio.lit(CarStudio.ballMesh(), color: LightTransport.linear(LitMaterial(colorHex: hex).rgb))
            return try #require(ball.wearing(.velvet).surfaces.first?.layers)
        }
        #expect(try layers("#1E66C8") == NaturalMaterial.velvet.material(tintHex: "#1E66C8").bounded.surface)
        #expect(try layers("#000000").sheenHex == "#000000")
    }
}
