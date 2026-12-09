import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit
import Testing
@testable import PhotonzRender

/// The MacBook Photonz draws reads as machined aluminium and glass rather
/// than a toy: its keyboard is separate key caps standing in a dark well,
/// its deck and lid edges are a polished chamfer, and under a real light the
/// device goes into the room as its own parts, so the light gleams along
/// those edges and mirrors off its metal (task
/// `the-laptop-photonz-draws-looks-like-a-real-alumi`).
@Suite("The drawn MacBook is machined aluminium and glass")
struct MachinedLaptopTests {

    static func macBook(_ finish: DeviceFinish = .light) -> SCNNode {
        DeviceBuilder.build(DeviceFrame(kind: .macBookPro, finish: finish), shadow: false).root
    }

    /// Every node under `root` wearing a material called `name`, with its
    /// bounds in `root`'s frame.
    static func parts(named name: String, in root: SCNNode) -> [(low: SIMD3<Float>, high: SIMD3<Float>)] {
        SCNTransaction.flush()
        var found: [(SIMD3<Float>, SIMD3<Float>)] = []
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, geometry.materials.contains(where: { $0.name == name }) else { return }
            let (lo, hi) = node.boundingBox
            var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
            for x in [lo.x, hi.x] { for y in [lo.y, hi.y] { for z in [lo.z, hi.z] {
                let p = root.simdConvertPosition(SIMD3(Float(x), Float(y), Float(z)), from: node)
                low = simd_min(low, p)
                high = simd_max(high, p)
            } } }
            found.append((low, high))
        }
        return found
    }

    @Test("The keyboard is separate key caps with gaps between them, not a picture of a grid")
    func keyCaps() throws {
        let root = Self.macBook()
        let keys = Self.parts(named: DeviceBuilder.keyCapMaterial, in: root)
        // A MacBook Pro's keyboard: a function row and five rows below it.
        #expect(keys.count >= 75, "\(keys.count) key caps")
        // Each stands up off the deck: real height, not a decal.
        let top = Double(DeviceKind.macBookPro.shape.bodySize.y)
        for key in keys {
            #expect(Double(key.high.y) > top + 0.5, "a key cap's top at \(key.high.y), deck at \(top)")
        }
        // Neighbours in a row are apart by a real gap.
        let rows = Dictionary(grouping: keys) { Int((($0.low.z + $0.high.z) / 2).rounded()) }
        var gaps = 0
        for (_, row) in rows {
            let sorted = row.sorted { $0.low.x < $1.low.x }
            for (a, b) in zip(sorted, sorted.dropFirst()) where b.low.x - a.high.x < 4 {
                #expect(b.low.x - a.high.x >= 1, "keys \(a.high.x) and \(b.low.x) touch")
                gaps += 1
            }
        }
        #expect(gaps >= 60)
        // Nothing on the deck is a flat picture laid over it.
        var pictures = 0
        root.enumerateHierarchy { node, _ in
            for m in node.geometry?.materials ?? [] where !node.isHidden && m.name != DeviceBuilder.screenMaterial {
                if case .picture = LitMesh.contents(m.diffuse.contents) { pictures += 1 }
            }
        }
        #expect(pictures == 0)
    }

    @Test("The deck's and the lid's edges are a polished chamfer, brighter and smoother than the bead-blasted metal")
    func polishedChamfer() throws {
        let root = Self.macBook()
        var body: SCNMaterial?, chamfer: SCNMaterial?, shapes = 0
        root.enumerateHierarchy { node, _ in
            guard let shape = node.geometry as? SCNShape, shape.materials.count == 5 else { return }
            shapes += 1
            body = shape.materials[0]
            chamfer = shape.materials[3]
            #expect(shape.materials[4] === shape.materials[3])
        }
        // The base and the lid.
        #expect(shapes >= 2)
        let b = try #require(body), c = try #require(chamfer)
        #expect(c.name == DeviceBuilder.chamferMaterial)
        let roughness = { (m: SCNMaterial) in (m.roughness.contents as? NSNumber)?.doubleValue ?? 1 }
        let metal = { (m: SCNMaterial) in (m.metalness.contents as? NSNumber)?.doubleValue ?? 0 }
        #expect(roughness(c) <= roughness(b) - 0.15, "chamfer \(roughness(c)), body \(roughness(b))")
        #expect(metal(c) >= 0.95)
    }

    @Test("The light finish is neutral silver, not blue")
    func neutralSilver() throws {
        let root = Self.macBook()
        var colour: CGColor?
        root.enumerateHierarchy { node, _ in
            if let shape = node.geometry as? SCNShape, shape.materials.count == 5,
               let c = shape.materials[0].diffuse.contents { colour = (c as! CGColor) }
        }
        let rgb = try #require(colour?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent,
                                                 options: nil)?.components)
        #expect(abs(rgb[2] - rgb[0]) <= 0.01, "\(rgb)")
    }

    @Test("Under a real light a device stands in the room as its own parts, its screen shining with the picture")
    func deviceIsAMeshUnderRealLight() throws {
        let store = ImageStore()
        let picture = DeviceFrameRenderTests.marked(width: 1600, height: 1000)
        let box = DeviceFrameRenderTests.box(.macBookPro)
        let doc = DeviceFrameRenderTests.document(.macBookPro, picture: picture, store: store, box: box,
                                                  pose: ModelPose(rotationX: -10, rotationY: -20))
        let mesh = try #require(DocumentRenderer().litMesh(for: doc.layers[0], in: doc, store: store))
        let displays = mesh.surfaces.filter(\.isDisplay)
        #expect(displays.count == 1)
        let shown = try #require(displays.first?.picture)
        // At the screen's shape, the picture filled into it.
        let aspect = Double(shown.width) / Double(shown.height)
        #expect(abs(aspect - DeviceKind.macBookPro.shape.screenAspect) < 0.01)
        // Key caps, well, trackpad, chamfer and metal all come along.
        let names = Set(mesh.surfaceNames.compactMap { $0 })
        #expect(names.isSuperset(of: [DeviceBuilder.keyCapMaterial, DeviceBuilder.chamferMaterial]))
        // No contact shadow: the light throws its own.
        #expect(mesh.surfaces.allSatisfy { $0.picture == nil || $0.isDisplay })
    }

    @Test("A screen's picture baked for the real light keeps its middle under fill and shows whole under fit")
    func screenPicture() throws {
        // A wide picture: fill cuts its sides, fit puts bars above and below.
        let wide = DeviceFrameRenderTests.marked(width: 2000, height: 800)
        let aspect = DeviceKind.macBookPro.shape.screenAspect
        let filled = try #require(DeviceBuilder.screenPicture(
            wide, in: DeviceFrame(kind: .macBookPro, finish: .light, fit: .fill)))
        #expect(abs(Double(filled.width) / Double(filled.height) - aspect) < 0.01)
        // Filled: as many pixels down as the picture has.
        #expect(abs(filled.height - 800) <= 1)
        let fitted = try #require(DeviceBuilder.screenPicture(
            wide, in: DeviceFrame(kind: .macBookPro, finish: .light, fit: .fit)))
        #expect(abs(fitted.width - 2000) <= 1)
        // Fitted: the top row is a black bar.
        let px = SceneLightRenderTests.Pixels(fitted)
        let i = (2 * px.width + px.width / 2) * 4
        #expect(px.data[i] < 10 && px.data[i + 1] < 10 && px.data[i + 2] < 10)
    }
}

extension MachinedLaptopTests {
    /// The pixels showing a pure green picture.
    static func green(_ px: SceneLightRenderTests.Pixels) -> Set<Int> {
        var found = Set<Int>()
        // Plainly green, gleam or no gleam: a light mirrored on the glass
        // lifts all three channels.
        for i in 0..<(px.width * px.height) {
            let r = Int(px.data[i * 4]), g = Int(px.data[i * 4 + 1]), b = Int(px.data[i * 4 + 2])
            if g > 170, g - r > 70, g - b > 70 { found.insert(i) }
        }
        return found
    }

    /// The box of the pixels showing a pure green picture.
    static func greenBox(_ px: SceneLightRenderTests.Pixels) -> CGRect {
        var box = CGRect.null
        for i in green(px) { box = box.union(CGRect(x: i % px.width, y: i / px.width, width: 1, height: 1)) }
        return box
    }

    @Test("Turning a real light on leaves the device where it stood: its screen lands on the same pixels",
          arguments: [(0.0, 0.0, false), (-10.0, -20.0, false), (-30.0, 35.0, false), (-8.0, -18.0, true)])
    func standsWhereItStood(pose: (Double, Double, Bool)) throws {
        let store = ImageStore()
        let canvas = CGSize(width: 1280, height: 720)
        let green = ModelRenderTests.solid(64, 40, red: 0, green: 1, blue: 0)
        var layer = Layer(name: "Laptop", content: .image(store.register(green)),
                          frame: CGRect(x: 333, y: 144, width: 614, height: 432))
        layer.device = DeviceFrame(kind: .macBookPro, finish: .light, fit: .fill)
        layer.turn3D = LayerTurn3D(rotationX: pose.0, rotationY: pose.1, depth: 140)
        let wall = RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#08090B", name: "Wall")
        var doc = PhotonzDocument(canvasSize: canvas, layers: [wall, layer])
        // The reel's camera: a wider lens, pushed in low and swung.
        if pose.2 { doc.camera = SceneCamera(perspective: 50, depth: 200, x: -60, y: 140, tip: 7, swing: -4) }
        let unlit = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        doc.light?.haze = 0
        doc.light?.dust = 0
        let lit = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        DeviceFrameRenderTests.keep(unlit, "stands-unlit-\(pose.0)-\(pose.1)-\(pose.2)")
        DeviceFrameRenderTests.keep(lit, "stands-lit-\(pose.0)-\(pose.1)-\(pose.2)")
        let unlitPixels = SceneLightRenderTests.Pixels(unlit), litPixels = SceneLightRenderTests.Pixels(lit)
        let a = Self.greenBox(unlitPixels), b = Self.greenBox(litPixels)
        try #require(!a.isNull && !b.isNull)
        // How much of the screen drawn unlit is still screen lit.
        let unlitScreen = Self.green(unlitPixels), litScreen = Self.green(litPixels)
        let kept = Double(unlitScreen.intersection(litScreen).count) / Double(max(unlitScreen.count, 1))
        print("[stands] pose \(pose): unlit \(a), lit \(b), \(Int(kept * 100))% of the screen kept")
        // Lit, the screen glows on the keys below it, so its foot is not read.
        // The document's own camera moves a lit room through its own lens,
        // so a piece lifted off the wall slides a little against it (the
        // painted card it replaces was 58 px off in that shot).
        let slack: CGFloat = pose.2 ? 60 : 10
        #expect(abs(a.minX - b.minX) <= slack && abs(a.maxX - b.maxX) <= slack, "unlit \(a), lit \(b)")
        #expect(abs(a.minY - b.minY) <= slack, "unlit \(a), lit \(b)")
        #expect(kept >= (pose.2 ? 0.75 : 0.9), "\(kept)")
    }

    /// Green and black squares `cell` pixels across: fine detail to read
    /// sharpness by.
    static func checker(_ width: Int, _ height: Int, cell: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        for y in stride(from: 0, to: height, by: cell) {
            for x in stride(from: 0, to: width, by: cell) where (x / cell + y / cell) % 2 == 0 {
                context.fill(CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
        return context.makeImage()
    }

    /// The mean jump in green from each pixel to the next across `box`.
    static func detail(_ px: SceneLightRenderTests.Pixels, in box: CGRect) -> Double {
        var sum = 0.0, n = 0
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<(Int(box.maxX) - 1) {
                let i = (y * px.width + x) * 4
                sum += abs(Double(px.data[i + 1]) - Double(px.data[i + 5]))
                n += 1
            }
        }
        return n > 0 ? sum / Double(n) : 0
    }

    /// A laptop as big as a product shot frames it is deeper than its depth
    /// off the wall, so the lit room stands it further out than the document
    /// draws it; the camera's focus on the laptop's layer still lands on its
    /// screen.
    /// Pass 10 of "The room follows the screen" (2026-12-09) had every
    /// laptop shot soft under exactly that focus.
    @Test("A camera focused on a lit laptop's layer holds the laptop sharp")
    func focusLandsOnTheLitLaptop() throws {
        let store = ImageStore()
        let canvas = CGSize(width: 1280, height: 720)
        let picture = try #require(Self.checker(1280, 800, cell: 16))
        var layer = Layer(name: "Laptop", content: .image(store.register(picture)),
                          frame: CGRect(x: 240, y: 60, width: 800, height: 600))
        layer.device = DeviceFrame(kind: .macBookPro, finish: .light, fit: .fill)
        layer.turn3D = LayerTurn3D(rotationX: -8, rotationY: -18, depth: 60)
        let wall = RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#08090B", name: "Wall")
        var doc = PhotonzDocument(canvasSize: canvas, layers: [wall, layer])
        doc.camera = SceneCamera(perspective: 50)
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        doc.light?.haze = 0
        doc.light?.dust = 0
        let sharp = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        doc.camera?.focus = CameraFocus(depth: 60, amount: 4)
        let focused = try #require(DocumentRenderer(forStills: true).render(doc, store: store))
        DeviceFrameRenderTests.keep(sharp, "focus-sharp")
        DeviceFrameRenderTests.keep(focused, "focus-on-laptop")
        let sharpPixels = SceneLightRenderTests.Pixels(sharp)
        // The middle of the screen: swung 18 degrees, its sides stand a
        // hundred points either side of it and are rightly softer.
        let whole = Self.greenBox(sharpPixels)
        try #require(whole.width > 200 && whole.height > 100, "\(whole)")
        let screen = whole.insetBy(dx: whole.width / 3, dy: whole.height / 4)
        let before = Self.detail(sharpPixels, in: screen)
        let after = Self.detail(SceneLightRenderTests.Pixels(focused), in: screen)
        print("[focus] screen \(screen): detail \(String(format: "%.1f", before)) with no depth of field, \(String(format: "%.1f", after)) focused on the laptop")
        #expect(after >= before * 0.8, "focused \(after) against \(before)")
    }
}
