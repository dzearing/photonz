import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Solids made from numbers as model layers (`PrimitiveModel`): their file
/// reads back with its surfaces named and coloured, and they stand in a lit
/// room as real solids. `PHOTONZ_SOLID_DUMP=<folder>` writes the scenes out.
@Suite("Solids made from numbers", .serialized)
struct SolidPrimitiveRenderTests {

    static let canvas = CGSize(width: 1280, height: 720)

    /// A solid as a model layer in `store`, in `frame`, wearing `material`.
    static func layer(_ solid: SolidPrimitive, frame: CGRect, material: NaturalMaterial? = nil,
                      store: ImageStore, name: String? = nil) throws -> Layer {
        let made = try #require(PrimitiveModel.make(solid))
        let ref = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: ref)
        let poster = store.register(ModelRenderTests.solid(Int(frame.width), Int(frame.height), red: 0.5, green: 0.5,
                                                           blue: 0.5))
        var content = ModelContent(asset: ref, materials: made.materials, primitive: solid)
        if let material { content.wear(material, on: nil) }
        return Layer.model(content, poster: poster, name: name ?? solid.kind.title, frame: frame)
    }

    /// A pale set with a floor, lit by a soft window from the upper left
    /// and a studio all round.
    static func studio(_ pieces: [Layer], set: String = "#CFC8BE", floor: String = "#BDB5AA",
                       environment: LitEnvironment.Kind? = .studio, sweep: Double? = nil) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas)
        document.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: set, name: "Set")]
            + pieces
        document.turnLight(on: true)
        document.setLightKind(.area)
        document.light?.angle = 145
        document.light?.altitude = 40
        document.light?.softness = 0.6
        document.light?.haze = 0
        document.light?.dust = 0
        document.setFloor(on: true)
        document.setFloor { $0.colorHex = floor; $0.gloss = 0.15; $0.sweep = sweep }
        if let environment { document.light?.environment = LitEnvironment(environment, intensity: 0.6) }
        return document
    }

    static func write(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_SOLID_DUMP"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// The mean colour, 0 to 1, of a small patch at `share` of the way
    /// across and down.
    static func rgb(_ image: CGImage, at share: CGPoint) -> (Double, Double, Double) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let cx = Int(share.x * CGFloat(w)), cy = Int(share.y * CGFloat(h))
        var sum = (0.0, 0.0, 0.0), n = 0.0
        for y in max(cy - 4, 0)..<min(cy + 5, h) {
            for x in max(cx - 4, 0)..<min(cx + 5, w) {
                let i = (y * w + x) * 4
                sum.0 += Double(bytes[i]) / 255; sum.1 += Double(bytes[i + 1]) / 255; sum.2 += Double(bytes[i + 2]) / 255
                n += 1
            }
        }
        return n > 0 ? (sum.0 / n, sum.1 / n, sum.2 / n) : (0, 0, 0)
    }

    @Test func aSolidsFileReadsBackWithItsSurfacesNamedAndColoured() throws {
        let solid = SolidPrimitive(kind: .pedestal, colorHex: "#2050C0")
        let made = try #require(PrimitiveModel.make(solid))
        #expect(made.materials == ["Base", "Side", "Top"] || Set(made.materials) == Set(["Base", "Side", "Top"]))
        #expect(made.aspect > 1.2)
        let mesh = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        #expect(Set(mesh.surfaceNames.compactMap { $0 }) == Set(["Base", "Side", "Top"]))
        // Its colour survives the file, in linear light: blue over red.
        let colour = try #require(mesh.surfaces.first?.color)
        #expect(colour.z > colour.x * 4)
        // And at its own strength: #C23A2B is 0.54 red in linear light, not
        // the 0.76 a colour written as it is comes back as.
        let red = try #require(PrimitiveModel.make(SolidPrimitive(kind: .sphere, colorHex: "#C23A2B")))
        let redMesh = try #require(LitMesh.make(modelData: red.data, fileExtension: red.fileExtension))
        let c = try #require(redMesh.surfaces.first?.color)
        #expect(abs(c.x - 0.54) < 0.06)
        #expect(c.y < 0.08)
        #expect(mesh.triangleCount > 500)
    }

    /// A mesh built straight to light (a swept floor) is its colour too:
    /// nothing reads it back from a file, so it is never made linear twice.
    @Test func aMeshBuiltStraightToLightIsItsOwnColour() throws {
        let sweep = PrimitiveMesh.sweep(width: 2, height: 0.3, depth: 1, radius: 0.3, thickness: 0.04)
        let lit = try #require(PrimitiveModel.litMesh(sweep, colorHex: "#C23A2B"))
        let c = try #require(lit.surfaces.first?.color)
        #expect(abs(c.x - 0.54) < 0.03)
        #expect(abs(c.y - 0.042) < 0.02)
    }

    @Test func aSphereOnAPedestalIsLitAsTwoSolids() throws {
        let store = ImageStore()
        let pedestal = try Self.layer(SolidPrimitive(kind: .pedestal, colorHex: "#E9E4DC"),
                                      frame: CGRect(x: 440, y: 420, width: 400, height: 220), material: .ceramic,
                                      store: store)
        let ball = try Self.layer(SolidPrimitive(kind: .sphere, colorHex: "#C23A2B"),
                                  frame: CGRect(x: 560, y: 260, width: 160, height: 160), material: .glossyPlastic,
                                  store: store)
        let document = Self.studio([pedestal, ball], set: "#C9C2B8", floor: "#C9C2B8", sweep: 0.25)
        let renderer = DocumentRenderer(forStills: true)
        #expect(renderer.litMesh(for: pedestal, in: document, store: store) != nil)
        let image = try #require(renderer.render(document, store: store))
        Self.write(image, "sphere-on-pedestal")
        // The ball reads red where it stands.
        let (r, g, b) = Self.rgb(image, at: CGPoint(x: 640 / Self.canvas.width, y: 330 / Self.canvas.height))
        #expect(r > g * 1.5 && r > b * 1.5)
    }

    /// Everything a set can be built from, for looking at.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_SOLID_DUMP"] != nil))
    func dumpEveryKind() throws {
        let renderer = DocumentRenderer(forStills: true)
        for kind in SolidKind.allCases {
            let store = ImageStore()
            var solid = SolidPrimitive(kind: kind, colorHex: kind == .cloth ? "#6B1E2E" : "#D8D3CB")
            if kind == .turned {
                solid.profile = [.init(0, 0), .init(0.3, 0), .init(0.42, 0.35), .init(0.2, 0.8), .init(0.12, 1),
                                 .init(0.1, 1), .init(0, 0.9)]
            }
            let aspect = CGFloat(solid.aspect)
            let height: CGFloat = 380
            let width = min(height * aspect, 900)
            let frame = CGRect(x: 640 - width / 2, y: 600 - width / aspect, width: width, height: width / aspect)
            let piece = try Self.layer(solid, frame: frame, material: kind == .cloth ? .velvet : .ceramic, store: store)
            var document = Self.studio([piece], sweep: 0.3)
            document.layers[1].turn3D = LayerTurn3D(rotationY: -18)
            if let image = renderer.render(document, store: store) { Self.write(image, "kind-\(kind.rawValue)") }
        }
    }
}
