import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotonzCore
@testable import PhotonzRender

/// What fades under a real light fades: a part of a model, a solid, a pane
/// with a picture on its face and a flat card are drawn see-through in
/// proportion to their opacity, under every kind of real light, and nothing
/// else in the frame moves while they do
/// (`a-model-part-keyed-to-fade-in-fades-under-a-real`).
/// `PHOTONZ_FADE_DUMP=<folder>` writes the pictures.
@Suite("Real light: what fades, fades", .serialized, .filmFrameLight)
struct RealLightFadeTests {
    static let canvas = CGSize(width: 480, height: 270)
    static let frame = CGRect(x: 90, y: 60, width: 300, height: 150)

    static func block(_ cx: Double) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(cx, 0, 0), width: 0.8, height: 0.8), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    /// Two blocks side by side, each a part, with the opacities given.
    static func model(left: Double, right: Double, store: ImageStore) throws -> Layer {
        let refs = [ModelRef(fileExtension: "pzsolid"), ModelRef(fileExtension: "pzsolid")]
        let parts = [ModelerPart(name: "Left", body: refs[0]), ModelerPart(name: "Right", body: refs[1])]
        let bodies = [refs[0]: try block(-0.6), refs[1]: try block(0.6)]
        let assembly = ModelerAssembly(loose: nil, tree: ModelerPartTree(parts)) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#E8E2D8"))
        let ref = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: ref)
        let poster = store.register(ModelRenderTests.solid(30, 15, red: 0.5, green: 0.5, blue: 0.5))
        var content = ModelContent(asset: ref, materials: made.materials)
        var modeled = ModeledSolid(body: refs[0], colorHex: "#E8E2D8")
        modeled.parts = parts
        var poses: [UUID: ModelerPartPose] = [:]
        for (part, opacity) in zip(parts, [left, right]) where opacity < 1 {
            poses[part.id] = .made(move: .zero, degrees: 0, size: 1, opacity: opacity,
                                   pivot: ModelerPartPivot(point: .zero))
        }
        modeled.shownPoses = poses.isEmpty ? nil : poses
        content.modeled = modeled
        return Layer.model(content, poster: poster, name: "Model", frame: frame)
    }

    /// `pieces` in front of a dark set, lit from the front left.
    static func room(_ pieces: [Layer], kind: LitLight.Kind = .area) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas)
        document.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#26282C",
                                                       name: "Set")] + pieces
        document.turnLight(on: true)
        document.setLightKind(kind)
        document.light?.angle = 150
        document.light?.altitude = 55
        document.light?.softness = 0.4
        document.light?.haze = 0
        document.light?.dust = 0
        document.light?.environment = LitEnvironment(.studio, intensity: 0.5)
        return document
    }

    /// Frames as a video frame and an export draw them in Next, which mixes
    /// see-through paint the way a browser does.
    static func shot(_ document: PhotonzDocument, _ store: ImageStore, _ name: String = "") throws -> CGImage {
        let image = try #require(DocumentRenderer(compositing: .sRGB, forStills: true).render(document, store: store))
        if !name.isEmpty, let folder = ProcessInfo.processInfo.environment["PHOTONZ_FADE_DUMP"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        return image
    }

    /// Mean grey of a 17 pixel square, 0 to 1 as displayed.
    static func grey(_ image: CGImage, _ p: CGPoint) -> Double {
        let lit = LightTransportMeasureTests.Shot(image).mean(p, radius: 8)
        return lit <= 0.0031308 ? lit * 12.92 : 1.055 * pow(lit, 1 / 2.4) - 0.055
    }

    /// How far from `gone` to `whole` the patch at `p` of `image` is.
    static func share(_ image: CGImage, gone: CGImage, whole: CGImage, at p: CGPoint) -> Double {
        let a = grey(gone, p), b = grey(whole, p)
        return (grey(image, p) - a) / (b - a)
    }

    static let rightFace = CGPoint(x: 330, y: 135), leftFace = CGPoint(x: 150, y: 135)

    @Test(arguments: [LitLight.Kind.spot, .omni, .sun, .area])
    func aPartIsSeenThroughInProportionUnderEveryLight(kind: LitLight.Kind) throws {
        let store = ImageStore()
        func at(_ opacity: Double) throws -> CGImage {
            try Self.shot(Self.room([try Self.model(left: 1, right: opacity, store: store)], kind: kind), store,
                          "part-\(kind)-\(Int(opacity * 100))")
        }
        let gone = try at(0), whole = try at(1)
        #expect(abs(Self.grey(whole, Self.rightFace) - Self.grey(gone, Self.rightFace)) > 0.08, "the part shows at all")
        for opacity in [0.25, 0.5, 0.75] {
            let image = try at(opacity)
            let seen = Self.share(image, gone: gone, whole: whole, at: Self.rightFace)
            print(String(format: "[fade] %@ part at %.0f%%: %.2f of the way", "\(kind)", opacity * 100, seen))
            #expect(abs(seen - opacity) < 0.08, "\(kind) at \(opacity): \(seen)")
            // The block beside it holds still and solid.
            #expect(abs(Self.grey(image, Self.leftFace) - Self.grey(whole, Self.leftFace)) < 0.05)
        }
    }

    @Test func theModelStandsWhereItDidHoweverFadedItsPartsAre() throws {
        let store = ImageStore()
        func solid(_ left: Double, _ right: Double) throws -> LitSolid {
            let watch = RealLightStageWatch(traces: false)
            let document = Self.room([try Self.model(left: left, right: right, store: store)])
            _ = try DocumentRenderer.$watchesStage.withValue(watch) { try Self.shot(document, store) }
            return try #require(watch.last?.scene.solids.first { $0.name.hasPrefix("piece") })
        }
        let rest = try solid(1, 1)
        // With nothing of it in yet too: that was a flat card of its picture.
        for (left, right) in [(0.0, 0.0), (0, 0.004), (0, 0.3), (0, 0.49), (0, 0.51), (0.2, 0.9), (1, 0)] {
            let now = try solid(left, right)
            #expect(now.shape == rest.shape && now.position == rest.position, "at \(left), \(right)")
        }
    }

    @Test func aModelWithNoPartInYetDrawsNothing() throws {
        let store = ImageStore()
        let empty = try Self.shot(Self.room([]), store)
        let image = try Self.shot(Self.room([try Self.model(left: 0, right: 0, store: store)]), store)
        for p in [Self.leftFace, Self.rightFace, CGPoint(x: 240, y: 135)] {
            #expect(abs(Self.grey(image, p) - Self.grey(empty, p)) < 0.02)
        }
    }

    /// A glass-fronted or plain block drawn by pushing a layer back.
    static func slab(_ opacity: Double, finish: ExtrusionFinish = .satin, at x: CGFloat = 170,
                     fill: String = "#E8E2D8", leaves: Bool = false) -> Layer {
        var slab = RealLightDocumentTests.rect(CGRect(x: x, y: 65, width: 140, height: 140), fill: fill, name: "Slab")
        slab.extrusion = Extrusion(depth: 20, bevel: 4, finish: finish, edge: .round)
        slab.style.opacity = opacity
        slab.fadesAway = leaves ? true : nil
        return slab
    }

    @Test func aSolidAndACardFadeWithTheirOpacity() throws {
        let store = ImageStore(), middle = CGPoint(x: 240, y: 135)
        var card = RealLightDocumentTests.rect(CGRect(x: 170, y: 65, width: 140, height: 140), fill: "#E8E2D8", name: "Card")
        for (name, piece) in [("solid", Self.slab(1)), ("card", card)] {
            func at(_ opacity: Double) throws -> CGImage {
                card = piece
                card.style.opacity = opacity
                return try Self.shot(Self.room([card]), store, "\(name)-\(Int(opacity * 100))")
            }
            let gone = try at(0), whole = try at(1)
            for opacity in [0.25, 0.5, 0.75] {
                let seen = Self.share(try at(opacity), gone: gone, whole: whole, at: middle)
                print(String(format: "[fade] %@ at %.0f%%: %.2f of the way", name, opacity * 100, seen))
                #expect(abs(seen - opacity) < 0.08, "\(name) at \(opacity): \(seen)")
            }
        }
    }

    @Test func aPaneShowingAPictureFadesWithIt() throws {
        let store = ImageStore(), middle = CGPoint(x: 240, y: 135)
        let picture = store.register(ModelRenderTests.solid(140, 140, red: 0.9, green: 0.5, blue: 0.2))
        func at(_ opacity: Double) throws -> CGImage {
            var pane = Layer(name: "Pane", content: .image(picture), frame: CGRect(x: 170, y: 65, width: 140, height: 140))
            pane.extrusion = Extrusion(depth: 20, bevel: 4, finish: .satin, edge: .round)
            pane.style.opacity = opacity
            return try Self.shot(Self.room([pane]), store, "picture-\(Int(opacity * 100))")
        }
        let gone = try at(0), whole = try at(1)
        let seen = Self.share(try at(0.5), gone: gone, whole: whole, at: middle)
        print(String(format: "[fade] picture pane at 50%%: %.2f of the way", seen))
        #expect(abs(seen - 0.5) < 0.08)
    }

    @Test func onePaneFadingOutAsAnotherFadesInNeverShowsTheWall() throws {
        let store = ImageStore(), middle = CGPoint(x: 240, y: 135)
        func at(_ t: Double) throws -> Double {
            Self.grey(try Self.shot(Self.room([Self.slab(1 - t, leaves: true), Self.slab(t)]), store), middle)
        }
        let before = try at(0), half = try at(0.5), after = try at(1)
        print(String(format: "[fade] cross: %.3f %.3f %.3f", before, half, after))
        #expect(abs(half - (before + after) / 2) < 0.03)
    }
}
