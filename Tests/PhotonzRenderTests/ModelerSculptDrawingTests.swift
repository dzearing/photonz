import Foundation
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A sculpt drawn from buffers a brush writes into where they lie.
@Suite("A sculpt drawn while it is brushed", .enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct ModelerSculptDrawingTests {

    static func ball() throws -> SculptMesh {
        try SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.3, 0), radius: 0.3)]).skin(detail: 0.03)
    }

    static func look(_ display: ModelerDisplay) -> ModelerViewport.Look {
        ModelerViewport.Look(display: display, colourHex: "#C8B8A8", dark: true)
    }

    /// The sculpt photographed from the front, 160 pixels across.
    static func picture(_ drawing: ModelerSculptDrawing, _ display: ModelerDisplay, style: ModelerSculptDrawing.Style = .model) throws -> [UInt8] {
        let scene = SCNScene()
        let made = drawing.nodes(look: look(display), style: style)
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        return try shot(scene)
    }

    static func shot(_ scene: SCNScene) throws -> [UInt8] {
        let picture = try photograph(scene, .none)
        var out = [UInt8](repeating: 0, count: 160 * 160)
        let context = try #require(CGContext(data: &out, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 160,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 160, height: 160))
        return out
    }

    static func photograph(_ scene: SCNScene, _ smoothing: SCNAntialiasingMode) throws -> CGImage {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .directional
        scene.rootNode.addChildNode(light)
        let eye = SCNNode()
        eye.camera = SCNCamera()
        eye.camera?.usesOrthographicProjection = true
        eye.camera?.orthographicScale = 0.6
        eye.position = SCNVector3(0, 0.3, 3)
        scene.rootNode.addChildNode(eye)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = eye
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 160, height: 160), antialiasingMode: smoothing)
        return try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    @Test("A hidden region is not drawn and stops no ray, its inside shows, and regions wear their colours when asked")
    func regions() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        var cap = SculptStroke(brush: .region, path: [Vec3(0, 0.3, 0.3)], radius: 0.18, strength: 1, symmetry: [])
        cap.shape.region = 1
        let parted = try Self.ball().stroked(cap, detail: 0.03)
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: parted, device: device))
        let plain = try Self.picture(drawing, .shaded)
        drawing.tintsRegions = true
        drawing.show(parted, again: true)
        let coloured = try Self.picture(drawing, .shaded)
        #expect(Self.differing(plain, coloured, by: 8) > 1_000, "the cap has its colour")
        let ray = ModelerRay(origin: Vec3(0, 0.3, 2), direction: Vec3(0, 0, -1))
        let front = try #require(drawing.hit(ray)).distance
        drawing.show(try parted.parted(.hide(1)))
        #expect(drawing.hit(ray) == nil, "through the hole, and the far wall faces away")
        #expect(abs(front - 1.7) < 0.02)
        // Its far wall, not what is behind the whole sculpt.
        let open = try Self.picture(drawing, .shaded), middle = Int(open[80 * 160 + 80]), behind = Int(open[2])
        #expect(Self.differing(coloured, open, by: 8) > 1_000, "the coloured cap is still there")
        #expect(abs(middle - behind) > 40, "\(middle) against \(behind) behind")
        drawing.show(try parted.parted(.showAll))
        #expect(try #require(drawing.hit(ray)).distance == front)
    }

    static func differing(_ a: [UInt8], _ b: [UInt8], by: Int = 24) -> Int {
        zip(a, b).filter { abs(Int($0) - Int($1)) > by }.count
    }

    @Test("With symmetry on, a line where its sides meet, in every display and over balls; none with it off, none elsewhere",
          arguments: [ModelerDisplay.shaded, .textured, .wireframe, nil])
    func middle(display: ModelerDisplay?) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: Self.fine, device: device))
        let shot = { try Self.picture(drawing, display ?? .shaded, style: display == nil ? .skin : .model) }
        let off = try shot()
        for x in [0, 0.15] {
            drawing.middle = SculptMiddle(x: x)
            let on = try shot()
            // 0.6 metres from the middle of the picture to its edge.
            let column = 80 + x / 0.6 * 80
            let changed = (0..<160 * 160).filter { abs(Int(on[$0]) - Int(off[$0])) > 1 }
            #expect(changed.allSatisfy { abs(Double($0 % 160) + 0.5 - column) < 4 }, "\(String(describing: display)) at \(x)")
            #expect(Set(changed.map { $0 / 160 }).count > (display == .wireframe ? 25 : 55), "\(String(describing: display)) at \(x): \(Set(changed.map { $0 / 160 }).count) rows")
        }
        let strong = try shot()
        drawing.middleIsFaint = true
        let faint = try shot()
        func change(_ a: [UInt8]) -> Int { zip(a, off).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } }
        #expect(change(faint) > 0 && change(faint) < change(strong), "\(change(faint)) against \(change(strong))")
        drawing.middle = nil
        #expect(try shot() == off)
    }

    @Test("Strokes written into the buffers draw what the sculpt they leave draws when made afresh")
    func liveIsWhole() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let start = try Self.ball()
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: start, device: device))
        let live = SculptLive(start, detail: 0.03)
        let before = try Self.picture(drawing, .shaded)
        try live.begin(SculptStroke(brush: .snakeHook, path: [], radius: 0.12, strength: 1, symmetry: .x), at: Vec3(0.2, 0.5, 0.1))
        var small = true
        for k in 1...12 {
            live.move(to: Vec3(0.2 + 0.02 * Double(k), 0.5 + 0.02 * Double(k), 0.1))
            let change = live.takeChanges()
            _ = drawing.apply(change)
            if change.points.count > start.positions.count / 2 { small = false }
        }
        _ = try live.end()
        _ = drawing.apply(live.takeChanges())
        #expect(small, "a dab wrote most of the sculpt again")
        let after = try Self.picture(drawing, .shaded)
        let fresh = try Self.picture(#require(ModelerSculptDrawing(id: 1, mesh: live.mesh, device: device)), .shaded)
        #expect(Self.differing(before, after) > 300, "the pull does not show")
        #expect(Self.differing(after, fresh) < 40, "what is drawn live is not the sculpt")
    }

    @Test("More triangles than there is room for makes bigger buffers and says so")
    func outgrows() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let start = try Self.ball()
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: start, device: device))
        _ = drawing.nodes(look: Self.look(.shaded))
        let live = SculptLive(start, detail: 0.03)
        var fits = drawing.apply(live.everything())
        #expect(fits)
        for k in 0..<3 {
            let a = Double(k)
            try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.15, strength: 0.5, symmetry: .x, detail: 0.008),
                           at: Vec3(0.3 * cos(a), 0.3, 0.3 * sin(a)))
            live.move(to: Vec3(0.3 * cos(a + 0.3), 0.35, 0.3 * sin(a + 0.3)))
            _ = try live.end()
            fits = drawing.apply(live.takeChanges()) && fits
        }
        #expect(!fits)
        let same = try Self.differing(Self.picture(drawing, .shaded),
                                      Self.picture(#require(ModelerSculptDrawing(id: 1, mesh: live.mesh, device: device)), .shaded))
        #expect(same < 40)
    }

    @Test("What is masked is drawn dark, live and afresh, and light again when cleared")
    func masked() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let start = try Self.ball()
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: start, device: device))
        let bare = Int(try Self.picture(drawing, .shaded)[80 * 160 + 80])
        let live = SculptLive(start, detail: 0.03)
        try live.begin(SculptStroke(brush: .mask, path: [], radius: 0.12, strength: 1, symmetry: []), at: Vec3(0, 0.3, 0.3))
        _ = try live.end()
        _ = drawing.apply(live.takeChanges())
        let dark = try Self.picture(drawing, .shaded)
        #expect(Int(dark[80 * 160 + 80]) < bare * 3 / 4, "masked \(dark[80 * 160 + 80]) of \(bare)")
        let fresh = try Self.picture(#require(ModelerSculptDrawing(id: 1, mesh: live.mesh, device: device)), .shaded)
        #expect(Self.differing(dark, fresh) < 40)
        drawing.settled(live.mesh)
        _ = drawing.show(live.mesh.masked(.clear))
        #expect(Int(try Self.picture(drawing, .shaded)[80 * 160 + 80]) > bare * 9 / 10)
    }

    @Test("A cut's edge is drawn crisp while it is modelled: the wall under it is lit evenly along the edge")
    func hardEdge() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let cut = SculptCut(path: [Vec3(-1, 0.3, 0), Vec3(1, 0.3, 0)], through: Vec3(0, 0, -1), closed: false, away: Vec3(0, 1, 0))
        let half = try Self.ball().sliced(cut, detail: 0.03)
        let picture = try Self.picture(#require(ModelerSculptDrawing(id: 1, mesh: half, device: device)), .shaded)
        // The wall faces the eye at the cut, so it is as bright in its first
        // row of pixels as well below it, all along the middle.
        let first = try #require((70..<90).first { picture[$0 * 160 + 80] > 40 })
        let edge = (60..<100).map { Int(picture[first * 160 + $0]) }, below = (60..<100).map { Int(picture[(first + 9) * 160 + $0]) }
        let off = zip(edge, below).map { abs($0 - $1) }.max() ?? 255
        #expect(off <= 8, "\(off) apart: \(edge) over \(below)")
    }

    @Test("No pixel of a cut's edge, its corners smoothed, is taken for the inside of the surface and tinted")
    func hardEdgeSmoothed() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        // The flat face leans toward the eye, so both sides of the edge show.
        let cut = SculptCut(path: [Vec3(-1, 0.3, 0), Vec3(1, 0.3, 0)], through: Vec3(0, 0.3, -1), closed: false, away: Vec3(0, 1, 0))
        let half = try Self.ball().sliced(cut, detail: 0.03)
        let scene = SCNScene()
        let made = try #require(ModelerSculptDrawing(id: 1, mesh: half, device: device)).nodes(look: Self.look(.shaded))
        for node in [made.faces, made.depth].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        let picture = try Self.photograph(scene, .multisampling4X)
        var out = [UInt8](repeating: 0, count: 160 * 160 * 4)
        let context = try #require(CGContext(data: &out, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 640,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 160, height: 160))
        // The clay is warm, the inside's tint is cool.
        var clay = 0, cool = 0
        for i in 0..<25_600 where out[4 * i + 3] == 255 {
            let warmth = Int(out[4 * i]) - Int(out[4 * i + 2])
            if warmth > 0 { clay += 1 }
            if warmth < -3 { cool += 1 }
        }
        #expect(clay > 2_000 && cool == 0, "\(cool) cool pixels beside \(clay) of clay")
    }

    @Test("A sculpt in another part draws its triangles in Wireframe too, never an empty shape that hides what is behind")
    func otherPart() throws {
        var body = ModelerBody()
        try body.run([.sculpt(.skeleton([SculptBall(center: Vec3(0, 0.3, 0), radius: 0.3)], mirror: false, detail: 0.03, on: nil))])
        let made = ModelerViewport.model(ModelerViewport.Shape(body), look: Self.look(.wireframe))
        let scene = SCNScene()
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        let wires = try Self.shot(scene)
        let middle = (60..<100).flatMap { y in (60..<100).map { wires[y * 160 + $0] } }
        #expect(middle.filter { $0 > 60 }.count > 100 && middle.filter { $0 < 20 }.count > 100)
    }

    @Test("Wireframe draws its own triangles, only the near side's; the skin over balls is clear")
    func looks() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: Self.ball(), device: device))
        let wires = try Self.picture(drawing, .wireframe)
        let middle = (60..<100).flatMap { y in (60..<100).map { wires[y * 160 + $0] } }
        #expect(middle.filter { $0 > 60 }.count > 100 && middle.filter { $0 < 20 }.count > 100)
        let clear = try Self.picture(drawing, .shaded, style: .skin)
        let solid = try Self.picture(drawing, .shaded)
        #expect(clear[80 * 160 + 80] < solid[80 * 160 + 80] / 2 && clear[80 * 160 + 80] > 2)
        // Something white inside it shows through.
        let scene = SCNScene()
        let inside = SCNNode(geometry: SCNSphere(radius: 0.15))
        inside.geometry?.firstMaterial?.lightingModel = .constant
        inside.geometry?.firstMaterial?.diffuse.contents = NSColor.white
        inside.position = SCNVector3(0, 0.3, 0)
        scene.rootNode.addChildNode(inside)
        let bare = try Self.shot(scene)[80 * 160 + 80]
        let made = drawing.nodes(look: Self.look(.shaded), style: .skin)
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        let through = try Self.shot(scene)[80 * 160 + 80]
        #expect(bare > 240 && through > 200, "the balls do not show through the skin: \(through) of \(bare)")
    }

    @Test("A ball dragged a step ahead of its skin stays under it")
    func ballStaysUnder() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: Self.ball(), device: device))
        let ink = ModelerSculptDrawing.ballInk(SculptClay.chalk.look)
        func shot(ahead: Double, back: Double) throws -> UInt8 {
            let scene = SCNScene(), ball = SCNNode(geometry: SCNSphere(radius: 0.29))
            ball.geometry?.materials = [ink]
            ball.position = SCNVector3(0, 0.3, ahead)
            ModelerSculptDrawing.standBack(ink, by: back)
            scene.rootNode.addChildNode(ball)
            let skin = drawing.nodes(look: Self.look(.shaded), style: .skin)
            skin.edges.map(scene.rootNode.addChildNode)
            return try Self.shot(scene)[80 * 160 + 80]
        }
        let settled = try shot(ahead: 0, back: 0), poking = try shot(ahead: 0.1, back: 0), held = try shot(ahead: 0.1, back: 0.6)
        #expect(settled != poking, "without it, the skin is lost over the ball")
        #expect(held == settled, "\(held) against \(settled)")
    }

    /// The camera `photograph` looks through, as the clumps are asked about it.
    static let front: SculptEye = {
        // 0.6 metres from the middle of the view to its top, from 3 metres off.
        let half = 0.6, view = 40.0
        let camera = ModelerCamera(target: Vec3(0, 0.3, 0), yaw: 0, pitch: 0, distance: half / tan(view * .pi / 360), fieldOfView: view, parallel: true)
        return SculptEye(camera, size: CGSize(width: 160, height: 160), scale: 1)
    }()

    /// A finely made ball, enough triangles that it is worth reducing.
    static let fine: SculptMesh = {
        var m = SculptMesh()
        let rings = 128, around = 256
        func on(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let a = Float.pi * Float(i) / Float(rings), b = 2 * Float.pi * Float(j) / Float(around)
            return SIMD3(0.3 * sin(a) * sin(b), 0.3 + 0.3 * cos(a), 0.3 * sin(a) * cos(b))
        }
        func at(_ i: Int, _ j: Int) -> UInt32 { i == 0 ? 0 : i == rings ? UInt32(1 + (rings - 1) * around) : UInt32(1 + (i - 1) * around + j % around) }
        m.positions = [on(0, 0)] + (1..<rings).flatMap { i in (0..<around).map { on(i, $0) } } + [on(rings, 0)]
        for i in 0..<rings {
            for j in 0..<around {
                if i > 0 { m.triangles.append(SIMD3(at(i, j), at(i + 1, j), at(i, j + 1))) }
                if i < rings - 1 { m.triangles.append(SIMD3(at(i, j + 1), at(i + 1, j), at(i + 1, j + 1))) }
            }
        }
        return m
    }()

    static func photographed(_ made: ModelerViewport.Model) throws -> [UInt8] {
        let scene = SCNScene()
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        return try shot(scene)
    }

    @Test("Drawn for the eye that looks at it, it is the same picture from fewer triangles", arguments: [ModelerDisplay.shaded, .textured])
    func revealed(display: ModelerDisplay) throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), mesh = Self.fine
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        drawing.waitForLevels()
        let made = drawing.nodes(look: Self.look(display))
        let whole = try Self.photographed(made), all = drawing.drawnTriangles()
        #expect(all >= mesh.triangles.count)
        drawing.reveal(to: [Self.front], slot: 0)
        #expect(drawing.drawnTriangles() < all * 3 / 4, "\(drawing.drawnTriangles()) of \(all)")
        let seen = try Self.photographed(made)
        #expect(Self.differing(whole, seen, by: 6) < 12, "\(Self.differing(whole, seen, by: 6)) pixels differ")
        // From the other side, and far off: what was left out is drawn, with
        // far fewer triangles.
        var behind = ModelerCamera(target: Vec3(0, 0.3, 0), yaw: .pi, pitch: 0, distance: 1.65, parallel: true)
        behind.fieldOfView = 40
        drawing.reveal(to: [SculptEye(behind, size: CGSize(width: 160, height: 160), scale: 0.1)], slot: 0)
        #expect(drawing.drawnTriangles() < all / 6, "\(drawing.drawnTriangles()) of \(all)")
        #expect(try Self.photographed(made) != seen, "the near side is still drawn")
    }

    @Test("Wireframe and the clear skin draw the far side too, whoever looks")
    func seeThroughIsWhole() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), mesh = Self.fine
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        drawing.waitForLevels()
        for (display, style) in [(ModelerDisplay.wireframe, ModelerSculptDrawing.Style.model), (.shaded, .skin)] {
            _ = drawing.nodes(look: Self.look(display), style: style)
            drawing.reveal(to: [Self.front], slot: 0)
            #expect(drawing.drawnTriangles() >= mesh.triangles.count)
        }
    }

    @Test("A brush at work on a sculpt drawn for one eye draws what the sculpt it leaves draws whole")
    func brushedWhileRevealed() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), start = Self.fine
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: start, device: device))
        let made = drawing.nodes(look: Self.look(.shaded))
        drawing.reveal(to: [Self.front], slot: 0)
        let before = try Self.photographed(made)
        let live = SculptLive(start, detail: 0.008)
        for brush in [SculptBrush.draw, .scales, .snakeHook] {
            var stroke = SculptStroke(brush: brush, path: [], radius: 0.05, strength: 1, symmetry: .x)
            // Broad scales: a few thousand triangles, not a hundred thousand.
            if brush.isSkin { stroke.shape.size = 0.05 }
            let on = try #require(live.hit(ModelerRay(origin: Vec3(0.1, 0.3, 2), direction: Vec3(0, 0, -1))))
            try live.begin(stroke, at: on.point)
            for k in 1...4 {
                live.move(to: on.point + Vec3(0.012 * Double(k), 0.01 * Double(k), brush.drags ? 0.02 * Double(k) : 0))
                drawing.apply(live.takeChanges())
            }
            _ = try live.end()
            drawing.apply(live.takeChanges())
            let ray = ModelerRay(origin: Vec3(0.12, 0.33, 2), direction: Vec3(0, 0, -1))
            #expect(drawing.hit(ray)?.distance == live.mesh.hit(ray)?.distance)
        }
        let after = try Self.photographed(made)
        let fresh = try Self.picture(#require(ModelerSculptDrawing(id: 1, mesh: live.mesh, device: device)), .shaded)
        #expect(Self.differing(before, after) > 60, "the strokes do not show")
        #expect(Self.differing(after, fresh) < 40, "\(Self.differing(after, fresh)) pixels are not the sculpt's")
    }

    @Test("Its shadow is cast by all of it, however little of it is drawn")
    func shadowIsWhole() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), mesh = Self.fine
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        let made = drawing.nodes(look: Self.look(.shaded))
        drawing.reveal(to: [Self.front], slot: 0)
        let caster = try #require(made.shadow?.geometry?.elements.first)
        #expect(caster.primitiveCount >= mesh.triangles.count)
        #expect(made.shadow?.castsShadow == true && made.faces?.castsShadow == false)
    }

    @Test("A model promised is made once, when it is first asked for or soon after")
    func promises() async throws {
        let store = ImageStore()
        let counted = Counter()
        let ref = ModelRef(fileExtension: "x"), soon = ModelRef(fileExtension: "x")
        store.register(model: ref, soon: false) { counted.add(); return Data([1, 2]) }
        let copy = store.snapshot()
        #expect(counted.count == 0)
        #expect(store.modelData(for: ref) == Data([1, 2]) && copy.modelData(for: ref) == Data([1, 2]) && counted.count == 1)
        store.register(model: soon, soon: true) { counted.add(); return Data(repeating: 7, count: 2 << 20) }
        for _ in 0..<200 where counted.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(counted.count == 2 && store.modelData(for: soon)?.count == 2 << 20 && counted.count == 2)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var count: Int { lock.withLock { n } }
        func add() { lock.withLock { n += 1 } }
    }

    @Test("An eye that has gone in through the skin sees the inside of it")
    func fromInside() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), mesh = Self.fine
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        _ = drawing.nodes(look: Self.look(.shaded))
        func eye(_ far: Double) -> SculptEye {
            SculptEye(ModelerCamera(target: Vec3(0, 0.3, 0), yaw: 0, pitch: 0, distance: far, fieldOfView: 40), size: CGSize(width: 160, height: 160), scale: 1)
        }
        drawing.reveal(to: [eye(0.1)], slot: 0)
        #expect(drawing.drawnTriangles() > 1_000, "\(drawing.drawnTriangles()) triangles of the wall in front of it")
        drawing.reveal(to: [eye(2)], slot: 0)
        #expect(drawing.drawnTriangles() < mesh.triangles.count * 3 / 4)
    }

    @Test("Changes taken in together are drawn as they are one after another")
    func together() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), mesh = Self.fine
        let live = SculptLive(mesh, detail: 0.01)
        let each = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        let held = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
        let a = each.nodes(look: Self.look(.shaded)), b = held.nodes(look: Self.look(.shaded))
        for d in [each, held] { d.reveal(to: [Self.front], slot: 0) }
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.08, strength: 1), at: Vec3(0, 0.3, 0.3))
        held.isHeld = true
        for k in 1...6 {
            live.move(to: Vec3(0.02 * Double(k), 0.3, 0.29))
            let change = live.takeChanges()
            each.apply(change)
            held.apply(change)
        }
        held.isHeld = false
        #expect(try Self.differing(Self.photographed(a), Self.photographed(b), by: 2) == 0)
    }

    @Test("A new shape leaves the one a frame is still drawing as it was, and is itself drawn right",
          arguments: [ModelerSculptDrawing.Style.skin, .model])
    func newShapeLeavesTheLast(style: ModelerSculptDrawing.Style) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        // A ball dragged off another: a skin made anew for every move.
        func skin(_ k: Int) throws -> SculptMesh {
            let at = Vec3(0.045 * Double(k), 0.3 + 0.02 * Double(k), 0)
            let balls = SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.2, 0), radius: 0.12), SculptBall(center: at, radius: 0.1, parent: 0)], mirror: false)
            return try balls.skin(detail: balls.suggestedDetail * 1.6)
        }
        let drawing = try #require(ModelerSculptDrawing(id: 1, mesh: skin(0), device: device))
        let made = drawing.nodes(look: Self.look(.shaded), style: style)
        drawing.reveal(to: [Self.front], slot: 0)
        let node = try #require(style == .skin ? made.edges : made.faces)
        func seen(_ geometry: SCNGeometry?) throws -> [UInt8] {
            let scene = SCNScene()
            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
            return try Self.shot(scene)
        }
        for k in 1..<8 {
            let last = node.geometry, before = try seen(last), mesh = try skin(k)
            #expect(drawing.show(mesh))
            #expect(!drawing.hasOutgrown, "its nodes are not made again for every move")
            #expect(try Self.differing(seen(last), before, by: 2) == 0, "move \(k) changed the frame before it")
            let fresh = try #require(ModelerSculptDrawing(id: 1, mesh: mesh, device: device))
            let whole = fresh.nodes(look: Self.look(.shaded), style: style)
            #expect(try Self.differing(seen(node.geometry), seen((style == .skin ? whole.edges : whole.faces)?.geometry), by: 8) < 20, "move \(k)")
        }
    }
}
