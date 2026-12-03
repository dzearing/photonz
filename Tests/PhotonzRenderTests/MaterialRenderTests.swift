import CoreGraphics
import CoreImage
import ImageIO
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A layer lit as a rounded solid by the scene light (`MaterialEffect`): the
/// bars the flat shape fails.
@Suite("Material rendering")
struct MaterialRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    /// A mid-grey disc of `side` points in the middle of a 400 x 400 canvas,
    /// over nothing, wearing `material` (nil: drawn flat).
    static func disc(_ material: MaterialEffect?, light: SceneLight? = nil, rotation: CGFloat = 0,
                     shape: AnnotationShape = .ellipse, side: CGFloat = 200, corner: CGFloat = 0,
                     depth: Double = 0, focus: CameraFocus? = nil) -> PhotonzDocument {
        var content = AnnotationContent(shape: shape, strokeWidth: 0, colorHex: "#808080",
                                        end: CGPoint(x: side, y: side),
                                        cornerRadii: CornerRadii(corner), fillColorHex: "#808080")
        content.start = .zero
        var layer = Layer(name: "Solid", content: .annotation(content),
                          frame: CGRect(x: 200 - side / 2, y: 200 - side / 2, width: side, height: side))
        if let material { layer.style.effects = [.material(material)] }
        layer.transform.rotation = rotation
        if depth != 0 { layer.turn3D = LayerTurn3D(depth: depth) }
        var doc = PhotonzDocument(canvasSize: CGSize(width: 400, height: 400), layers: [layer])
        doc.light = light
        if let focus {
            var camera = SceneCamera()
            camera.focus = focus
            doc.camera = camera
        }
        return doc
    }

    static func draw(_ doc: PhotonzDocument) throws -> Pixels {
        Pixels(try #require(DocumentRenderer().render(doc, store: ImageStore())))
    }

    /// Mean red over the fully covered pixels of one quadrant of the disc,
    /// a band between 30 and 85 percent of the radius out from the middle.
    static func quadrant(_ px: Pixels, dx: Int, dy: Int) -> Double {
        var sum = 0, count = 0
        let r = Double(px.width) / 4
        for y in 0..<px.height {
            for x in 0..<px.width {
                let ox = Double(x) + 0.5 - Double(px.width) / 2, oy = Double(y) + 0.5 - Double(px.height) / 2
                guard (ox > 0) == (dx > 0), (oy > 0) == (dy > 0) else { continue }
                let d = (ox * ox + oy * oy).squareRoot() / r
                guard d > 0.3, d < 0.85, px.alpha(x, y) == 255 else { continue }
                sum += px.red(x, y); count += 1
            }
        }
        return count == 0 ? 0 : Double(sum) / Double(count)
    }

    static func brightest(_ px: Pixels) -> (x: Int, y: Int, red: Int) {
        var best = (x: 0, y: 0, red: -1)
        for y in 0..<px.height { for x in 0..<px.width where px.alpha(x, y) == 255 {
            if px.red(x, y) > best.red { best = (x, y, px.red(x, y)) }
        } }
        return best
    }

    @Test("The lighting kernel compiles on this Mac")
    func kernelCompiles() throws {
        do {
            _ = try CIKernel.kernels(withMetalString: MaterialShading.source)
        } catch {
            Issue.record("\(error)")
        }
        #expect(MaterialShading.kernel != nil)
    }

    @Test("Drawn flat, a disc is one grey all over: the bar every finish has to clear")
    func flatIsEven() throws {
        let px = try Self.draw(Self.disc(nil))
        #expect(abs(Self.quadrant(px, dx: -1, dy: -1) - Self.quadrant(px, dx: 1, dy: 1)) < 2)
    }

    @Test("Glossy: the side facing the light is lighter than the side away by over 40 levels, with a near-white highlight up and to the left")
    func glossyIsLitAndShines() throws {
        let px = try Self.draw(Self.disc(MaterialEffect(finish: .glossy)))
        let lit = Self.quadrant(px, dx: -1, dy: -1), away = Self.quadrant(px, dx: 1, dy: 1)
        print("glossy lit \(lit) away \(away)")
        #expect(lit - away > 40)
        let top = Self.brightest(px)
        print("glossy highlight \(top)")
        #expect(top.red >= 230)
        #expect(top.x < 200 && top.y < 200, "the highlight is on the side the light comes from")
    }

    @Test("Matte: shaded by the light the same way, and no highlight")
    func matteIsShadedWithoutShine() throws {
        let px = try Self.draw(Self.disc(MaterialEffect(finish: .matte)))
        let lit = Self.quadrant(px, dx: -1, dy: -1), away = Self.quadrant(px, dx: 1, dy: 1)
        print("matte lit \(lit) away \(away) top \(Self.brightest(px))")
        #expect(lit - away > 30)
        #expect(Self.brightest(px).red < 215)
    }

    @Test("Frosted: a bright rim along the edge facing the light, brighter than the middle of the face")
    func frostedHasALitRim() throws {
        let px = try Self.draw(Self.disc(MaterialEffect(finish: .frosted)))
        // Just inside the edge, up and to the left, against the middle.
        let step = 100.0 * 0.94 / 2.0.squareRoot()
        let rim = px.red(Int(200 - step), Int(200 - step))
        let middle = px.red(200, 200)
        print("frosted rim \(rim) middle \(middle)")
        #expect(rim - middle > 25)
    }

    @Test("A material never changes the outline: every pixel's coverage is the flat shape's")
    func outlineIsKept() throws {
        let flat = try Self.draw(Self.disc(nil))
        for finish in MaterialFinish.allCases {
            let lit = try Self.draw(Self.disc(MaterialEffect(finish: finish)))
            var worst = 0
            for y in 0..<flat.height { for x in 0..<flat.width {
                worst = max(worst, abs(flat.alpha(x, y) - lit.alpha(x, y)))
            } }
            #expect(worst <= 2, "\(finish) moved the outline by \(worst) levels")
        }
    }

    @Test("The light belongs to the scene: a disc turned upside down is still lit from the top left, and a light from the bottom right lights the bottom right")
    func lightIsTheScenes() throws {
        let turned = try Self.draw(Self.disc(MaterialEffect(finish: .matte), rotation: .pi))
        #expect(Self.quadrant(turned, dx: -1, dy: -1) - Self.quadrant(turned, dx: 1, dy: 1) > 30)
        let fromBelow = try Self.draw(Self.disc(MaterialEffect(finish: .matte), light: SceneLight(angle: 300)))
        #expect(Self.quadrant(fromBelow, dx: 1, dy: 1) - Self.quadrant(fromBelow, dx: -1, dy: -1) > 30)
    }

    @Test("A block with a small curve keeps its colour across its flat top and lights only its edges")
    func blockHasAFlatTop() throws {
        let px = try Self.draw(Self.disc(MaterialEffect(finish: .matte, roundness: 24), shape: .rectangle, corner: 24))
        let middle = px.red(200, 200)
        #expect(abs(middle - 128) <= 6, "the flat top reads \(middle)")
        // The top edge faces the light (up and left), the bottom edge does not.
        let topEdge = px.red(200, 104), bottomEdge = px.red(200, 296)
        print("block top \(topEdge) middle \(middle) bottom \(bottomEdge)")
        #expect(topEdge - bottomEdge > 30)
    }

    @Test("Depth of field: a prop 300 points behind focus spreads its edge by a measured amount")
    func depthOfFieldSoftensAProp() throws {
        func spread(_ depth: Double) throws -> Int {
            let px = try Self.draw(Self.disc(MaterialEffect(finish: .glossy), side: 160, depth: depth,
                                             focus: CameraFocus(depth: 0, amount: 4)))
            // Rows across the middle where coverage is between 10 and 90 percent.
            var soft = 0
            for x in 0..<px.width {
                let a = px.alpha(x, 200)
                if a > 25 && a < 230 { soft += 1 }
            }
            return soft
        }
        let sharp = try spread(0)
        let behind = try spread(-300)
        print("DOF edge spread: in focus \(sharp) px, 300 pt behind \(behind) px")
        #expect(sharp <= 4)
        #expect(behind >= 12)
    }
}

extension MaterialRenderTests {

    /// The five props on a pale set under the scene light, as New Prop makes
    /// them: each one lit on its upper left and darker on its lower right,
    /// and each throwing its shadow on the set.
    @Test("Every prop is lit from the light's side and casts on the set behind it")
    func propsOnASet() throws {
        let store = ImageStore()
        let set = Layer(name: "Set", content: .image(store.register(SceneLightRenderTests.solid(1200, 700, gray: 0.93))),
                        frame: CGRect(x: 0, y: 0, width: 1200, height: 700))
        let places: [PropKind: CGPoint] = [.pill: CGPoint(x: 240, y: 180), .tube: CGPoint(x: 560, y: 300),
                                           .ring: CGPoint(x: 880, y: 220), .sphere: CGPoint(x: 300, y: 500),
                                           .block: CGPoint(x: 860, y: 520)]
        let props = PropKind.allCases.map { $0.layer(centeredAt: places[$0] ?? .zero) }
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1200, height: 700), layers: [set] + props)
        doc.light = SceneLight()
        let image = try #require(DocumentRenderer().render(doc, store: store))
        if let folder = ProcessInfo.processInfo.environment["PHOTONZ_PROPS_PNG"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("props.png")
            if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
            // The same set drawn flat, each prop's Material off: the before.
            var flat = doc
            for index in flat.layers.indices { flat.layers[index].style.effects.removeAll { $0.kind == .material } }
            if let before = DocumentRenderer().render(flat, store: store),
               let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder).appendingPathComponent("props-flat.png") as CFURL,
                                                          "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, before, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        let px = Pixels(image)
        let clear = px.red(5, 695)
        // A block's top is flat and keeps its colour, so it is read by its
        // edges in its own test; a ring has no middle to read.
        for prop in props where prop.name != PropKind.ring.title && prop.name != PropKind.block.title {
            // Inside each prop, a quarter of the way in from its upper left
            // against a quarter in from its lower right.
            let f = prop.frame
            let lit = px.red(Int(f.minX + f.width * 0.3), Int(f.minY + f.height * 0.3))
            let away = px.red(Int(f.minX + f.width * 0.75), Int(f.minY + f.height * 0.75))
            #expect(lit > away, "\(prop.name): \(lit) on the lit side, \(away) away from it")
        }
        for prop in props {
            // Its shadow on the set, just under it, against the clear set.
            let f = prop.frame
            let shade = px.red(Int(f.midX + f.width * 0.2), Int(f.maxY + 6))
            #expect(clear - shade > 8, "\(prop.name) throws no shadow (\(shade) against \(clear))")
        }
    }
}
