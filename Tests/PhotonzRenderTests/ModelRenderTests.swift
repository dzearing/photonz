import CoreGraphics
import CoreImage
import Foundation
import SceneKit
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A 3D model drawn as a layer (`ModelRenderer`): from the one camera, lit
/// by the one light, turned inside its own picture, with a picture on a
/// surface. Every model here is made by the test, so nothing borrowed is in it.
@Suite("Model rendering", .serialized)
struct ModelRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    /// A USDZ made here: a white "Body" (a box or a sphere) and, in front of
    /// it, a flat "Screen" covering most of its face.
    static func fixture(sphere: Bool = false, width: CGFloat = 2, height: CGFloat = 1.2,
                        length: CGFloat = 0.3) throws -> Data {
        let scene = SCNScene()
        let bodyMaterial = SCNMaterial()
        bodyMaterial.name = "Body"
        bodyMaterial.diffuse.contents = CGColor(gray: 0.85, alpha: 1)
        bodyMaterial.lightingModel = .physicallyBased
        bodyMaterial.roughness.contents = 0.6
        let geometry: SCNGeometry = sphere
            ? SCNSphere(radius: 1)
            : SCNBox(width: width, height: height, length: length, chamferRadius: 0.02)
        geometry.materials = [bodyMaterial]
        let body = SCNNode(geometry: geometry)
        body.name = "Body"
        scene.rootNode.addChildNode(body)
        if !sphere {
            let screenMaterial = SCNMaterial()
            screenMaterial.name = "Screen"
            screenMaterial.diffuse.contents = CGColor(gray: 0.1, alpha: 1)
            screenMaterial.lightingModel = .physicallyBased
            let plane = SCNPlane(width: width * 0.8, height: height * 0.8)
            plane.materials = [screenMaterial]
            let screen = SCNNode(geometry: plane)
            screen.name = "Screen"
            screen.position = SCNVector3(0, 0, length / 2 + 0.01)
            scene.rootNode.addChildNode(screen)
        }
        // A light in the file, which must not light anything.
        let stray = SCNNode()
        stray.light = SCNLight()
        stray.light?.type = .omni
        stray.light?.intensity = 100_000
        stray.light?.color = CGColor(red: 0, green: 1, blue: 0, alpha: 1)
        scene.rootNode.addChildNode(stray)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-fixture-\(UUID().uuidString).usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(scene.write(to: url, options: nil, delegate: nil, progressHandler: nil))
        return try Data(contentsOf: url)
    }

    static func solid(_ width: Int, _ height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// A 600 x 400 canvas with nothing but a model layer in a 300 x 200 box
    /// in its middle. Its poster is pure green, so a picture that shows green
    /// drew the poster, not the model.
    static func document(data: Data, store: ImageStore, turn: LayerTurn3D? = nil,
                         light: SceneLight? = nil, materials: [String] = ["Body", "Screen"],
                         box: CGRect = CGRect(x: 150, y: 100, width: 300, height: 200)) -> (PhotonzDocument, Layer) {
        let ref = ModelRef(fileExtension: "usdz")
        store.register(model: data, as: ref)
        let poster = store.register(solid(Int(box.width), Int(box.height), red: 0, green: 1, blue: 0))
        var layer = Layer.model(ModelContent(asset: ref, materials: materials), poster: poster,
                                name: "Model", frame: box)
        layer.turn3D = turn
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [layer])
        doc.light = light
        return (doc, layer)
    }

    static func draw(_ doc: PhotonzDocument, _ store: ImageStore) throws -> Pixels {
        Pixels(try #require(DocumentRenderer().render(doc, store: store)))
    }

    func green(_ px: Pixels, _ x: Int, _ y: Int) -> Int { Int(px.data[(y * px.width + x) * 4 + 1]) }
    func blue(_ px: Pixels, _ x: Int, _ y: Int) -> Int { Int(px.data[(y * px.width + x) * 4 + 2]) }

    /// How many pixels the model covers, and the span of columns it covers.
    func coverage(_ px: Pixels) -> (count: Int, minX: Int, maxX: Int) {
        var count = 0, minX = Int.max, maxX = Int.min
        for y in 0..<px.height { for x in 0..<px.width where px.alpha(x, y) > 128 {
            count += 1; minX = min(minX, x); maxX = max(maxX, x)
        } }
        return (count, minX, maxX)
    }

    @Test("A model is drawn, not its poster, in its box, and the light the file brought lights nothing")
    func drawsTheModel() throws {
        let store = ImageStore()
        let (doc, _) = Self.document(data: try Self.fixture(), store: store)
        let px = try Self.draw(doc, store)
        // The body's rim, between the screen's edge and the box's: covered.
        #expect(px.alpha(300, 110) == 255)
        // Outside the box: nothing.
        #expect(px.alpha(20, 20) == 0)
        #expect(px.alpha(580, 380) == 0)
        // No green: neither the poster nor the file's green light.
        var greenest = 0
        for y in stride(from: 0, to: px.height, by: 4) { for x in stride(from: 0, to: px.width, by: 4)
        where px.alpha(x, y) == 255 {
            greenest = max(greenest, green(px, x, y) - max(px.red(x, y), blue(px, x, y)))
        } }
        #expect(greenest < 20, "green leads by \(greenest)")
        // The model fills its box across: a 2 by 1.2 body in a 300 by 200 box
        // is 300 wide through its middle, and its front face, 22 points nearer
        // the camera, is drawn about 5 percent bigger: 315.
        let cover = coverage(px)
        #expect(abs(cover.minX - 142) <= 3 && abs(cover.maxX - 457) <= 3, "\(cover)")
    }

    @Test("The scene light lights a sphere from where it stands: from the left, the left half is brighter")
    func litFromTheLight() throws {
        let store = ImageStore()
        let data = try Self.fixture(sphere: true)
        let (left, _) = Self.document(data: data, store: store, light: SceneLight(angle: 180, altitude: 20),
                                      materials: ["Body"], box: CGRect(x: 200, y: 100, width: 200, height: 200))
        let px = try Self.draw(left, store)
        func mean(_ xs: ClosedRange<Int>) -> Double {
            var sum = 0, n = 0
            for y in 170...230 { for x in xs where px.alpha(x, y) == 255 { sum += px.red(x, y); n += 1 } }
            return n == 0 ? 0 : Double(sum) / Double(n)
        }
        let lit = mean(220...260), away = mean(340...380)
        #expect(lit > away + 40, "lit \(lit), away \(away)")

        var right = left
        right.light = SceneLight(angle: 0, altitude: 20)
        let flipped = try Self.draw(right, store)
        func meanFlipped(_ xs: ClosedRange<Int>) -> Double {
            var sum = 0, n = 0
            for y in 170...230 { for x in xs where flipped.alpha(x, y) == 255 { sum += flipped.red(x, y); n += 1 } }
            return n == 0 ? 0 : Double(sum) / Double(n)
        }
        #expect(meanFlipped(340...380) > meanFlipped(220...260) + 40)
    }

    @Test("Swung about its upright, the model turns inside its picture and comes out narrower")
    func turnsInsideItsPicture() throws {
        let store = ImageStore()
        let data = try Self.fixture()
        let (flat, _) = Self.document(data: data, store: store)
        let (swung, _) = Self.document(data: data, store: store, turn: LayerTurn3D(rotationY: 60))
        let before = coverage(try Self.draw(flat, store))
        let after = coverage(try Self.draw(swung, store))
        let widthBefore = before.maxX - before.minX, widthAfter = after.maxX - after.minX
        #expect(widthAfter < widthBefore * 7 / 10, "\(widthBefore) -> \(widthAfter)")
        #expect(widthAfter > widthBefore * 4 / 10)
    }

    @Test("Brought toward the camera, the model draws bigger, the way a card does")
    func depthGrowsIt() throws {
        let store = ImageStore()
        let data = try Self.fixture()
        let (atRest, _) = Self.document(data: data, store: store)
        let (near, _) = Self.document(data: data, store: store, turn: LayerTurn3D(depth: 150))
        let rest = coverage(try Self.draw(atRest, store)).count
        let close = coverage(try Self.draw(near, store)).count
        #expect(Double(close) > Double(rest) * 1.3, "\(rest) -> \(close)")
    }

    @Test("A picture put on the Screen surface shows there; the body stays as the file made it")
    func screenShowsAPicture() throws {
        let store = ImageStore()
        var (doc, layer) = Self.document(data: try Self.fixture(), store: store)
        let red = Layer(name: "Recording", content: .image(store.register(Self.solid(64, 40, red: 1, green: 0, blue: 0))),
                        frame: CGRect(x: 0, y: 0, width: 64, height: 40), isVisible: false)
        layer.model?.setScreen(material: "Screen", source: red.id)
        doc.layers = [red, layer]
        let px = try Self.draw(doc, store)
        // The middle of the screen is the picture's red.
        #expect(px.red(300, 200) > 180, "red \(px.red(300, 200))")
        #expect(green(px, 300, 200) < 80 && blue(px, 300, 200) < 80)
        // The rim is the body's grey, not red.
        #expect(abs(px.red(300, 106) - green(px, 300, 106)) < 30)
    }

    @Test("Its shadow falls on the card behind it from its own outline, by the scene light")
    func castsItsShadow() throws {
        let store = ImageStore()
        let data = try Self.fixture(sphere: true)
        var (doc, _) = Self.document(data: data, store: store, turn: LayerTurn3D(depth: 120),
                                     light: SceneLight(), materials: ["Body"],
                                     box: CGRect(x: 200, y: 100, width: 200, height: 200))
        let back = Layer(name: "Back", content: .image(store.register(Self.solid(600, 400, red: 1, green: 1, blue: 1))),
                         frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        doc.layers.insert(back, at: 0)
        let lit = try Self.draw(doc, store)
        doc.light = nil
        let unlit = try Self.draw(doc, store)
        // Down and to the right of the ball, past its edge: darker with the light on.
        var darker = 0
        for y in stride(from: 320, to: 380, by: 2) { for x in stride(from: 420, to: 480, by: 2)
        where unlit.red(x, y) - lit.red(x, y) > 10 { darker += 1 } }
        #expect(darker > 50, "\(darker) pixels darkened")
    }

    @Test("A model file rides in the saved document and opens again")
    func packageRoundTrip() throws {
        let store = ImageStore()
        let data = try Self.fixture()
        let (doc, layer) = Self.document(data: data, store: store)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("model-\(UUID().uuidString).photonz")
        defer { try? FileManager.default.removeItem(at: url) }
        try PackageIO.write(doc, store: store, to: url)
        let reopened = ImageStore()
        let back = try PackageIO.read(from: url, into: reopened)
        let asset = try #require(back.layers.first?.model?.asset)
        #expect(asset == layer.model?.asset)
        #expect(reopened.modelData(for: asset) == data)
        let px = try Self.draw(back, reopened)
        #expect(px.alpha(300, 110) == 255)
    }

    @Test("An OBJ brought in is kept as a USDZ, with the names of its surfaces")
    func importsAnOBJ() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("obj-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let obj = """
        mtllib quad.mtl
        v -1 -1 0
        v 1 -1 0
        v 1 1 0
        v -1 1 0
        v -1 -1 -1
        v 1 -1 -1
        usemtl Frame
        f 1 2 3
        f 1 3 4
        usemtl Glass
        f 1 5 6
        f 1 6 2
        """
        try obj.write(to: folder.appendingPathComponent("thing.obj"), atomically: true, encoding: .utf8)
        try "newmtl Frame\nKd 0.5 0.5 0.5\nnewmtl Glass\nKd 0.1 0.1 0.1\n"
            .write(to: folder.appendingPathComponent("quad.mtl"), atomically: true, encoding: .utf8)
        let imported = try #require(ModelRenderer.importFile(at: folder.appendingPathComponent("thing.obj")))
        #expect(imported.fileExtension == "usdz")
        #expect(Set(imported.materials) == ["Frame", "Glass"])
        #expect(ModelRenderer.importFile(at: folder.appendingPathComponent("quad.mtl")) == nil)
    }

    @Test("Only the models being drawn stay read")
    func letsGoOfIdleModels() throws {
        let renderer = ModelRenderer()
        let data = try Self.fixture()
        let projection = Projection3D(camera: .default, canvas: CGSize(width: 200, height: 200))
        let shot = ModelRenderer.Shot(region: CGRect(x: 0, y: 0, width: 200, height: 200),
                                      box: CGRect(x: 50, y: 50, width: 100, height: 100),
                                      pixelSize: CGSize(width: 200, height: 200), pose: ModelPose(),
                                      view: ModelView(projection: projection, depth: 0), light: .standard,
                                      screens: [:])
        for _ in 0..<(ModelRenderer.keptModels + 3) {
            #expect(renderer.draw(ModelRef(fileExtension: "usdz"), data: data, shot: shot) != nil)
        }
        #expect(renderer.loadedCount == ModelRenderer.keptModels)
    }
}
