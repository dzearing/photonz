import CoreGraphics
import CoreImage
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A 3D model is never cut off and its box is the object a person sees (task
/// `placing-a-3d-model-on-the-canvas-has-its-own-cle`): what is drawn on the
/// canvas, measured pixel by pixel, at every 15 degrees of tip and swing and
/// from a quarter of its size to four times it.
@Suite("Placing a 3D model", .serialized, .filmFrameLight)
struct SolidPlacementTests {

    static let canvas = CGSize(width: 480, height: 360)

    /// A long block (twice as wide as high, 3.6 times as deep as high), the
    /// shape that clipped worst: its ends reach far out of its front's box.
    static func block(_ turn: LayerTurn3D?, scale: CGFloat = 1, centre: CGPoint = CGPoint(x: 240, y: 180),
                      store: ImageStore, data: Data) -> (PhotonzDocument, Layer) {
        let size = CGSize(width: 100 * scale, height: 50 * scale)
        var (doc, layer) = ModelRenderTests.document(
            data: data, store: store, turn: turn, materials: ["Body"],
            box: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
                        width: size.width, height: size.height))
        doc.canvasSize = canvas
        return (doc, layer)
    }

    static func blockData() throws -> Data {
        try ModelRenderTests.fixture(width: 2, height: 1, length: 3.6)
    }

    static func alpha(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    }

    /// The model drawn straight by the model renderer over the whole canvas
    /// with nothing to cut it: what every pixel of it should be.
    static func uncut(_ layer: Layer, _ doc: PhotonzDocument, data: Data) throws -> [UInt8] {
        let model = try #require(layer.model)
        var view = ModelView(projection: doc.projection, depth: layer.turn3D?.depth ?? 0)
        if let solid = PosedSolid(layer, box: layer.frame) { view = view.clear(of: solid.nearest) }
        let whole = CGRect(origin: .zero, size: doc.canvasSize)
        let shot = ModelRenderer.Shot(region: whole, box: layer.frame, pixelSize: doc.canvasSize,
                                      pose: layer.modelPose, view: view, light: doc.light ?? .standard, screens: [:])
        let image = try #require(ModelRenderer.shared.draw(model.asset, data: data, shot: shot))
        return alpha(try #require(CIContext().createCGImage(image, from: whole)))
    }

    /// The drawn ink's box, in points: every pixel covered by half or more.
    static func ink(_ alpha: [UInt8], width: Int, height: Int) -> CGRect? {
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for y in 0..<height { for x in 0..<width where alpha[y * width + x] > 127 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// The widest gap between two boxes on any side.
    static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.minY - b.minY), abs(a.maxY - b.maxY))
    }

    /// One turn and size measured: how many pixels of it are missing, and how
    /// far its box is from what is drawn, on the worst side.
    static func measure(_ turn: LayerTurn3D, scale: CGFloat = 1, store: ImageStore, data: Data,
                        camera: SceneCamera? = nil, roll: CGFloat = 0) throws -> (clipped: Int, gap: CGFloat) {
        var (doc, layer) = block(turn, scale: scale, store: store, data: data)
        doc.camera = camera
        doc.updateLayer(id: layer.id) { $0.transform.rotation = roll }
        layer = try #require(doc.layer(id: layer.id))
        let drawn = alpha(try #require(DocumentRenderer().render(doc, store: store)))
        var missing = 0
        // Flat to the camera, what it should be is the model drawn straight.
        if camera == nil, roll == 0 {
            let whole = try uncut(layer, doc, data: data)
            let w = Int(canvas.width), h = Int(canvas.height)
            // A pixel the model covers whole with nothing of it drawn there or
            // beside it: an edge smoothed a part of a pixel over is not a cut.
            for y in 0..<h { for x in 0..<w where whole[y * w + x] == 255 {
                var near = false
                for dy in -1...1 { for dx in -1...1 where (0..<w).contains(x + dx) && (0..<h).contains(y + dy) {
                    if drawn[(y + dy) * w + x + dx] > 100 { near = true }
                } }
                if !near { missing += 1 }
            } }
        }
        let box = try #require(doc.drawnSolidBox(of: layer.id))
        let seen = box.intersection(CGRect(origin: .zero, size: canvas))
        let found = ink(drawn, width: Int(canvas.width), height: Int(canvas.height)) ?? .zero
        return (missing, gap(seen, found))
    }

    /// Every 15 degrees when asked for the audit's numbers, every 45 in the
    /// suite: the geometry behind it is swept in full in the core's tests.
    static let step = ProcessInfo.processInfo.environment["PHOTONZ_PLACEMENT_SWEEP"] == nil ? 45 : 15

    @Test("No pixel of a model is cut off and its box is what is drawn, at any tip and swing")
    func turning() throws {
        let store = ImageStore(), data = try Self.blockData()
        var cut = 0, worst: CGFloat = 0, at = "", count = 0
        for tip in stride(from: -90, through: 90, by: Self.step) {
            for swing in stride(from: -180, to: 180, by: Self.step) {
                let m = try Self.measure(LayerTurn3D(rotationX: Double(tip), rotationY: Double(swing)),
                                         store: store, data: data)
                cut += m.clipped; count += 1
                if m.gap > worst { worst = m.gap; at = "tip \(tip) swing \(swing)" }
            }
        }
        print("placement turns: \(count) turns, \(cut) px cut, box off by \(worst) at \(at)")
        #expect(cut == 0)
        #expect(worst <= 2, "box off by \(worst) at \(at)")
    }

    @Test("Nor at any size from a quarter to four times, turned or not")
    func scaling() throws {
        let store = ImageStore(), data = try Self.blockData()
        var cut = 0, worst: CGFloat = 0, at = ""
        for scale in [0.25, 0.5, 1, 1.5, 2, 3, 4] as [CGFloat] {
            for (tip, swing) in [(0, 0), (0, 10), (0, 45), (-30, 0), (-30, 45), (60, 135)] as [(Double, Double)] {
                let m = try Self.measure(LayerTurn3D(rotationX: tip, rotationY: swing), scale: scale,
                                         store: store, data: data)
                cut += m.clipped
                if m.gap > worst { worst = m.gap; at = "\(scale)x tip \(tip) swing \(swing)" }
            }
        }
        print("placement sizes: \(cut) px cut, box off by \(worst) at \(at)")
        #expect(cut == 0)
        #expect(worst <= 2, "box off by \(worst) at \(at)")
    }

    @Test("The box is what is drawn through a turned camera, a depth and a flat turn")
    func cameraAndRoll() throws {
        let store = ImageStore(), data = try Self.blockData()
        var worst: CGFloat = 0, at = ""
        for (tip, swing) in [(0, 0), (20, -35), (-15, 30)] as [(Double, Double)] {
            for roll in [0, 0.4] as [CGFloat] {
                for depth in [0, 60] as [Double] {
                    let m = try Self.measure(LayerTurn3D(rotationX: -20, rotationY: 40, depth: depth), scale: 0.6,
                                             store: store, data: data,
                                             camera: SceneCamera(tip: tip, swing: swing), roll: roll)
                    if m.gap > worst { worst = m.gap; at = "camera \(tip)/\(swing) roll \(roll) depth \(depth)" }
                }
            }
        }
        print("placement camera: box off by \(worst) at \(at)")
        #expect(worst <= 2, "box off by \(worst) at \(at)")
    }

    @Test("A corner radius left on a model's layer cuts nothing off it")
    func cornerRadiusCutsNothing() throws {
        let store = ImageStore(), data = try Self.blockData()
        var (doc, layer) = Self.block(LayerTurn3D(rotationX: -20, rotationY: 60), store: store, data: data)
        let whole = Self.alpha(try #require(DocumentRenderer().render(doc, store: store)))
        doc.updateLayer(id: layer.id) { $0.style.cornerRadii = CornerRadii(60) }
        layer = try #require(doc.layer(id: layer.id))
        #expect(Self.alpha(try #require(DocumentRenderer().render(doc, store: store))) == whole)
    }

    /// A convex outline's corners once the canvas has cut it.
    static func kept(_ outline: [CGPoint]) -> [CGPoint] {
        func cut(_ points: [CGPoint], _ inside: (CGPoint) -> CGFloat) -> [CGPoint] {
            var out: [CGPoint] = []
            for (i, a) in points.enumerated() {
                let b = points[(i + 1) % points.count], da = inside(a), db = inside(b)
                if da >= 0 { out.append(a) }
                if (da >= 0) != (db >= 0) {
                    let t = da / (da - db)
                    out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
            return out
        }
        return cut(cut(cut(cut(outline) { $0.x }) { canvas.width - $0.x }) { $0.y }) { canvas.height - $0.y }
    }

    /// A flat roll swings a corner of the model's picture onto the canvas
    /// that would lie off it unrolled; only what lands there is drawn, and
    /// that corner was left out (found by hand on 2026-12-18).
    @Test("Rolled flat and pulled forward near the edge of the canvas, its box is still what is drawn")
    func rolledNearTheEdge() throws {
        let store = ImageStore(), data = try Self.blockData()
        var worst: CGFloat = 0, at = ""
        for roll in [-2.4, -0.6, 0.23, 0.6, 1.2, 2.4] as [CGFloat] {
            for to in [CGPoint(x: 240, y: 280), CGPoint(x: 240, y: 80), CGPoint(x: 100, y: 180), CGPoint(x: 400, y: 300)] {
                var (doc, layer) = Self.block(LayerTurn3D(rotationX: 30, rotationY: 42, depth: 50), store: store, data: data)
                doc.updateLayer(id: layer.id) {
                    $0.transform.rotation = roll
                    $0.frame.origin = CGPoint(x: to.x - $0.frame.width / 2, y: to.y - $0.frame.height / 2)
                }
                layer = try #require(doc.layer(id: layer.id))
                let drawn = Self.alpha(try #require(DocumentRenderer().render(doc, store: store)))
                // The solid itself, not the soft shadow of one pulled forward.
                let solid = drawn.map { $0 > 200 ? $0 : 0 }
                // What of its outline is on the canvas: half off it, the box's
                // own corner can lie past where the canvas cut the solid.
                let outline = SolidPlacement.hull(try #require(doc.drawnSolidPoints(of: layer.id)))
                let box = try #require(SolidPlacement.bounds(Self.kept(outline)))
                let off = Self.gap(box, try #require(Self.ink(solid, width: Int(Self.canvas.width), height: Int(Self.canvas.height))))
                if off > worst { worst = off; at = "roll \(roll) at \(to)" }
            }
        }
        print("placement rolled: box off by \(worst) at \(at)")
        #expect(worst <= 2, "box off by \(worst) at \(at)")
    }

    @Test("A model inside a group that draws as one card is not cut at the group's edge")
    func inACard() throws {
        let store = ImageStore(), data = try Self.blockData()
        var (doc, layer) = Self.block(LayerTurn3D(rotationX: -20, rotationY: 60), store: store, data: data)
        let alone = Self.alpha(try #require(DocumentRenderer().render(doc, store: store))).filter { $0 > 200 }.count
        layer.frame.origin = .zero
        var card = Layer(name: "Card", content: .group(GroupContent(children: [layer])),
                         frame: CGRect(x: 190, y: 155, width: 0, height: 0))
        card.style.shadows = [ShadowStyle(radius: 4, offset: .zero, opacity: 0.01)]
        doc.layers = [card]
        let carded = Self.alpha(try #require(DocumentRenderer().render(doc, store: store)))
        #expect(abs(carded.filter { $0 > 200 }.count - alone) <= 40)
        let box = try #require(doc.drawnSolidBox(of: layer.id))
        let found = try #require(Self.ink(carded, width: 480, height: 360))
        #expect(Self.gap(box, found) <= 2, "\(box) \(found)")
    }

    @Test("A round model's outline is its box to a thousandth, from a mesh of thousands")
    func roundOutline() throws {
        var points: [SIMD3<Float>] = []
        for i in 0..<20_000 {
            let y = 1 - 2 * (Float(i) + 0.5) / 20_000, r = (1 - y * y).squareRoot(), a = 2.39996 * Float(i)
            points.append(SIMD3(r * cos(a) * 3, y * 2, r * sin(a)))
        }
        let kept = SolidOutlineReader.outermost(points)
        #expect(kept.count <= SolidOutlineReader.ways + 6)
        for way in [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(1, 1, 1).normalized, Vec3(-0.3, 0.8, 0.5).normalized] {
            let whole = points.map { Vec3(Double($0.x), Double($0.y), Double($0.z)).dot(way) }.max() ?? 0
            let found = kept.map { $0.dot(way) }.max() ?? 0
            #expect(whole - found < 0.003, "\(way): \(whole) \(found)")
        }
    }

    @Test("With no perspective a model is whole too, and its box is what is drawn")
    func noPerspective() throws {
        let store = ImageStore(), data = try Self.blockData()
        for (tip, swing) in [(0, 0), (-30, 45), (20, 100)] as [(Double, Double)] {
            let m = try Self.measure(LayerTurn3D(rotationX: tip, rotationY: swing), store: store, data: data,
                                     camera: SceneCamera(perspective: 0))
            #expect(m.gap <= 2, "tip \(tip) swing \(swing): box off by \(m.gap)")
            // Every face in front is there: the model's middle is covered.
            let (doc, _) = { var d = Self.block(LayerTurn3D(rotationX: tip, rotationY: swing), store: store, data: data)
                d.0.camera = SceneCamera(perspective: 0); return d }()
            let near = Self.alpha(try #require(DocumentRenderer().render(doc, store: store)))
            #expect(near[180 * 480 + 240] == 255)
        }
    }

    /// Where the real-light renderer itself puts every corner of the model's
    /// mesh on the canvas, in its own room through its own camera.
    static func litBox(_ doc: PhotonzDocument, _ layer: Layer, store: ImageStore) throws -> CGRect {
        let watch = RealLightStageWatch(traces: false)
        RealLightMemo.shared.letGo()
        _ = DocumentRenderer.$watchesStage.withValue(watch) {
            DocumentRenderer(forStills: true).render(doc, store: store, scale: 0.1)
        }
        let scene = try #require(watch.last?.scene)
        let solid = try #require(scene.solids.first { if case .mesh = $0.shape { return $0.name.hasPrefix("piece") }; return false })
        guard case let .mesh(_, size) = solid.shape else { return .null }
        let mesh = try #require(DocumentRenderer().litMesh(for: layer, in: doc, store: store))
        let k = size.x / Double(mesh.extent.x)
        let points = mesh.positions.compactMap {
            scene.camera.project(solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z)) * k), in: doc.canvasSize)
        }
        return try #require(SolidPlacement.bounds(points))
    }

    @Test("Under a real light the box is the object where it stands in the room, whatever the camera does")
    func underARealLight() throws {
        let store = ImageStore(), data = try Self.blockData()
        var worst: CGFloat = 0, at = ""
        for floor in [false, true] {
            for camera in [nil, SceneCamera(tip: 28, swing: -35), SceneCamera(x: 40, zoom: 140, roll: 12)] {
                for (tip, swing) in [(0, 0), (-10, 30), (20, 120)] as [(Double, Double)] {
                    for scale in [0.5, 1.5, 5] as [CGFloat] {
                        var (doc, layer) = Self.block(LayerTurn3D(rotationX: tip, rotationY: swing), scale: scale,
                                                      store: store, data: data)
                        var light = SceneLight(angle: 140, altitude: 35)
                        light.real = .area
                        if floor { light.floor = SceneFloor(gloss: 0) }
                        doc.light = light
                        doc.camera = camera
                        layer = try #require(doc.layer(id: layer.id))
                        let found = try Self.litBox(doc, layer, store: store)
                        let box = try #require(doc.drawnSolidBox(of: layer.id))
                        let off = Self.gap(box, found)
                        if off > worst { worst = off; at = "floor \(floor) camera \(String(describing: camera?.swing)) \(tip)/\(swing) \(scale)x" }
                    }
                }
            }
        }
        print("placement lit: box off by \(worst) at \(at)")
        #expect(worst <= 2, "box off by \(worst) at \(at)")
    }

    @Test("Under a real light the knob rolls a model flat, by the turn it asks for, and the box goes with it")
    func rolledUnderARealLight() throws {
        let store = ImageStore(), data = try Self.blockData()
        func shape(_ roll: CGFloat, floor: Bool) throws -> (found: CGRect, box: CGRect) {
            var (doc, layer) = Self.block(nil, store: store, data: data)
            var light = SceneLight(angle: 140, altitude: 35)
            light.real = .area
            if floor { light.floor = SceneFloor(gloss: 0) }
            doc.light = light
            doc.updateLayer(id: layer.id) { $0.transform.rotation = roll }
            layer = try #require(doc.layer(id: layer.id))
            return (try Self.litBox(doc, layer, store: store), try #require(doc.drawnSolidBox(of: layer.id)))
        }
        let flat = try shape(0, floor: false), quarter = try shape(.pi / 2, floor: false)
        // A long block on its side stands up.
        #expect(flat.found.width > flat.found.height && quarter.found.height > quarter.found.width)
        for (roll, floor) in [(0.5, false), (-0.5, false), (1.2, true)] as [(CGFloat, Bool)] {
            let seen = try shape(roll, floor: floor)
            #expect(Self.gap(seen.box, seen.found) <= 2, "roll \(roll) floor \(floor): \(seen)")
        }
    }

    @Test("The frame that fills a box dragged out draws the model in that box, its held corner still")
    func backToAFrame() throws {
        let store = ImageStore(), data = try Self.blockData()
        for real in [false, true] {
            for camera in [nil, SceneCamera(tip: 28, swing: -35)] {
                for (tip, swing) in [(0, 0), (-20, 60)] as [(Double, Double)] {
                    var (doc, layer) = Self.block(LayerTurn3D(rotationX: tip, rotationY: swing), scale: 0.6, store: store, data: data)
                    if real { var light = SceneLight(angle: 140, altitude: 35); light.real = .area; doc.light = light }
                    doc.camera = camera
                    ModelRenderer.readOutlines(in: doc, store: store)
                    let start = try #require(doc.drawnSolidBox(of: layer.id))
                    #expect(doc.solidFrame(of: layer.id, drawnIn: start) == layer.frame)
                    // The bottom right corner pulled out half as big again.
                    let target = CGRect(origin: start.origin, size: CGSize(width: start.width * 1.5, height: start.height * 1.5))
                    layer.frame = try #require(doc.solidFrame(of: layer.id, drawnIn: target))
                    doc.updateLayer(id: layer.id) { $0.frame = layer.frame }
                    let box = try #require(doc.drawnSolidBox(of: layer.id))
                    #expect(abs(box.minX - target.minX) < 0.1 && abs(box.minY - target.minY) < 0.1,
                            "held corner moved: \(box) for \(target)")
                    #expect(min(abs(box.maxX - target.maxX), abs(box.maxY - target.maxY)) < 0.1, "\(box) for \(target)")
                    // Moved, it keeps its size and its middle goes where it was put.
                    let move = box.offsetBy(dx: 30, dy: -20)
                    let frame = try #require(doc.solidFrame(of: layer.id, drawnIn: move))
                    #expect(abs(frame.width - layer.frame.width) < 1e-6)
                    doc.updateLayer(id: layer.id) { $0.frame = frame }
                    let there = try #require(doc.drawnSolidBox(of: layer.id))
                    #expect(abs(there.midX - move.midX) < 0.1 && abs(there.midY - move.midY) < 0.1, "\(there) for \(move)")
                }
            }
        }
    }

    @Test("A press on the object picks it wherever it is drawn, and one beside it does not")
    func pressed() throws {
        let store = ImageStore(), data = try Self.blockData()
        let (doc, layer) = Self.block(LayerTurn3D(rotationX: -20, rotationY: 60), store: store, data: data)
        ModelRenderer.readOutlines(in: doc, store: store)
        let box = try #require(doc.drawnSolidBox(of: layer.id))
        // The far end, well outside the frame the front is fitted in.
        #expect(!layer.frame.contains(CGPoint(x: box.minX + 12, y: 150)))
        #expect(doc.hitTest(CGPoint(x: box.minX + 12, y: 150))?.id == layer.id)
        // The empty corner of its box.
        #expect(doc.hitTest(CGPoint(x: box.maxX - 6, y: box.minY + 6)) == nil)
    }

    /// The longest run of ink along any side of its own box: a solid turned
    /// to a corner touches each side at a point, and one cut at its picture's
    /// edge lies along it.
    static func longestSide(_ alpha: [UInt8], _ ink: CGRect, width: Int) -> Int {
        let x0 = Int(ink.minX), x1 = Int(ink.maxX) - 1, y0 = Int(ink.minY), y1 = Int(ink.maxY) - 1
        var most = 0
        for x in [x0, x1] {
            var run = 0
            for y in y0...y1 where alpha[y * width + x] > 127 { run += 1 }
            most = max(most, run)
        }
        for y in [y0, y1] {
            var run = 0
            for x in x0...x1 where alpha[y * width + x] > 127 { run += 1 }
            most = max(most, run)
        }
        return most
    }

    @Test("A device and an extruded block turned to a corner are never cut either")
    func otherSolids() throws {
        let store = ImageStore()
        let picture = store.register(ModelRenderTests.solid(160, 100, red: 0.9, green: 0.2, blue: 0.2))
        var device = Layer(name: "Laptop", content: .image(picture), frame: CGRect(x: 0, y: 0, width: 160, height: 100))
        device.device = DeviceFrame(kind: .macBookPro, finish: .dark, fit: .fill)
        var block = RealLightDocumentTests.rect(CGRect(x: 0, y: 0, width: 40, height: 60), fill: "#7A3B1E", name: "Block")
        block.extrusion = Extrusion(depth: 220, bevel: 0, finish: .matte)
        for start in [device, block] {
            for (tip, swing) in [(-30, 45), (30, 60), (-20, 130), (50, 200)] as [(Double, Double)] {
                var layer = start
                layer.frame.origin = CGPoint(x: 480 - start.frame.width / 2, y: 360 - start.frame.height / 2)
                layer.turn3D = LayerTurn3D(rotationX: tip, rotationY: swing)
                var doc = PhotonzDocument(canvasSize: CGSize(width: 960, height: 720), layers: [layer])
                doc.camera = SceneCamera(perspective: 75)
                let drawn = Self.alpha(try #require(DocumentRenderer().render(doc, store: store)))
                let ink = try #require(Self.ink(drawn, width: 960, height: 720))
                let side = Self.longestSide(drawn, ink, width: 960)
                print("placement other \(layer.name) \(tip)/\(swing): ink \(ink) longest side \(side)")
                #expect(side < 45, "\(layer.name) \(tip)/\(swing) is cut along \(side) px")
            }
        }
    }
}
