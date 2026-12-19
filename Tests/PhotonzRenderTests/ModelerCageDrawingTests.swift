import AppKit
import CoreGraphics
import Foundation
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// Smooth objects drawn from buffers of their own (`ModelerCageDrawing`): the
/// same picture as the model drawn whole, in every display mode, and after a
/// cage point is dragged, with only what the point reaches written again.
@Suite("Modelling view: a smooth object drawn for dragging")
struct ModelerCageDrawingTests {

    static func cage() throws -> ModelerCage {
        var c = ModelerCage.box(centre: Vec3(0, 1, 0), size: Vec3(3, 2, 2))
        _ = try c.loopCut(through: c.edges[0], count: 3)
        c.setCrease(c.edges[2], 1)
        c.viewLevel = 2
        return c
    }

    static func look(_ display: ModelerDisplay) -> ModelerViewport.Look {
        ModelerViewport.Look(display: display, showsEdges: true, colourHex: "#B3261E",
                             dress: ModelerViewport.Dress(), dark: true, scale: 2)
    }

    /// What the nodes of `made` look like from over a corner, in the view's
    /// three lights.
    static func picture(_ made: [ModelerViewport.Model], lit: Bool = false) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SCNScene()
        scene.background.contents = ModelerViewportFaceTests.ground
        if lit { scene.lightingEnvironment.contents = ModelRenderer.studio }
        for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero),
                                          (.directional, 750, SCNVector3(-0.9, 0.55, 0)),
                                          (.directional, 220, SCNVector3(-0.3, -2.4, 0))] {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = type
            n.light?.intensity = CGFloat(intensity)
            n.eulerAngles = angles
            scene.rootNode.addChildNode(n)
        }
        for m in made {
            for node in [m.faces, m.depth, m.edges, m.cage].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = 5_000
        camera.camera?.fieldOfView = 40
        camera.simdPosition = SIMD3(4, 4, 6)
        camera.simdLook(at: SIMD3(0, 1, 0), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        return renderer.snapshot(atTime: 0, with: CGSize(width: 480, height: 360), antialiasingMode: .multisampling4X)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Mean difference per channel, 0 to 1, over the pixels where either
    /// picture is not the ground's.
    static func difference(_ a: CGImage, _ b: CGImage) -> (mean: Double, inked: Int) {
        let p = ModelerViewportFaceTests.pixels(a), q = ModelerViewportFaceTests.pixels(b)
        guard p.bytes.count == q.bytes.count, p.bytes.count >= 4 else { return (1, 0) }
        var sum = 0.0, n = 0
        for i in stride(from: 0, to: p.bytes.count, by: 4) {
            var ink = false
            for c in 0..<3 where p.bytes[i + c] != p.bytes[c] || q.bytes[i + c] != q.bytes[c] { ink = true }
            guard ink else { continue }
            n += 1
            for c in 0..<3 { sum += abs(Double(p.bytes[i + c]) - Double(q.bytes[i + c])) / 255 }
        }
        return (n == 0 ? 1 : sum / Double(3 * n), n)
    }

    @Test("Wireframe and X-ray draw the cage's edges behind the surface too, as a solid's dots; Shaded and Textured hide them",
          arguments: ModelerDisplay.allCases)
    func hiddenEdges(_ display: ModelerDisplay) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let cage = try Self.cage()
        let drawing = try #require(ModelerCageDrawing(id: 7, cage: cage, device: device, plans: ModelerCagePlanCache()))
        let made = drawing.nodes(look: Self.look(display))
        let node = try #require(made.cage)
        #expect(node.childNodes.count == (display.showsHiddenEdges ? 1 : 0))
        guard let behind = node.childNodes.first else { return }
        // Where the bottom's far corner meets: covered by the body.
        let with = try #require(Self.picture([made]))
        behind.removeFromParentNode()
        let without = try #require(Self.picture([made]))
        let p = ModelerViewportFaceTests.pixels(with), q = ModelerViewportFaceTests.pixels(without)
        var more = 0, strongest = 0, front = 0
        for i in stride(from: 0, to: p.bytes.count, by: 4) {
            let d = (0..<3).map { abs(Int(p.bytes[i + $0]) - Int(q.bytes[i + $0])) }.max() ?? 0
            if d > 12 { more += 1 }
            strongest = max(strongest, d)
            front = max(front, Int(q.bytes[i + 2]))
        }
        #expect(more > 150, "\(display): \(more) pixels of hidden edge")
        #expect(strongest < front * 3 / 4, "\(display): the dots stay dimmer than the wires")
    }

    @Test("Drawn from its own buffers it is the picture the whole model gives, in every display mode, before and after a drag",
          arguments: ModelerDisplay.allCases)
    func samePicture(_ display: ModelerDisplay) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let plans = ModelerCagePlanCache()
        var cage = try Self.cage()
        let drawing = try #require(ModelerCageDrawing(id: 7, cage: cage, device: device, plans: plans))
        let look = Self.look(display)
        let made = drawing.nodes(look: look)
        func whole() throws -> CGImage {
            var body = ModelerBody()
            body.cages = [7: cage]
            return try #require(Self.picture([ModelerViewport.model(ModelerViewport.Shape(body), look: look)],
                                             lit: display.wearsMaterials))
        }
        let before = try #require(Self.picture([made], lit: display.wearsMaterials))
        let first = Self.difference(before, try whole())
        #expect(first.inked > 4_000)
        #expect(first.mean < 0.002, "\(display) at rest: \(first.mean)")

        // Dragged: the same nodes, the buffers changed where they lie.
        for step in 1...3 {
            cage.points[1].y += 0.25 * Double(step)
            #expect(drawing.update(cage))
            #expect(drawing.written > 0)
        }
        let after = try #require(Self.picture([made], lit: display.wearsMaterials))
        let moved = Self.difference(after, try whole())
        #expect(moved.mean < 0.002, "\(display) dragged: \(moved.mean)")
        #expect(Self.difference(after, before).mean > 0.01, "the drag shows")
    }

    @Test("Textured, it wears glass, chrome and paint as the whole model does, over the same floor, and again once a drag ends",
          arguments: [NaturalMaterial.tintedGlass, .chrome, .carPaint])
    func wearsWhatTheModelWears(_ material: NaturalMaterial) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let plans = ModelerCagePlanCache()
        var cage = try Self.cage()
        let drawing = try #require(ModelerCageDrawing(id: 7, cage: cage, device: device, plans: plans))
        var look = Self.look(.textured)
        look.dress.worn = [ModelWorn(surface: nil, material: material)]
        let made = drawing.nodes(look: look)
        func whole() throws -> CGImage {
            var body = ModelerBody()
            body.cages = [7: cage]
            return try #require(Self.picture([ModelerViewport.model(ModelerViewport.Shape(body), look: look)]))
        }
        let rest = Self.difference(try #require(Self.picture([made])), try whole())
        #expect(rest.mean < 0.004, "\(material) at rest: \(rest.mean)")
        for p in cage.points.indices { cage.points[p].y += 1.5 }
        #expect(drawing.update(cage))
        // The view draws again as the button comes up: the floor's shade
        // catches up with where the surface now is.
        #expect(drawing.update(cage))
        let moved = Self.difference(try #require(Self.picture([made])), try whole())
        #expect(moved.mean < 0.004, "\(material) moved: \(moved.mean)")
    }

    @Test("A new shape asks for new nodes; a dragged point writes only what it reaches")
    func writesLittle() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let plans = ModelerCagePlanCache()
        var cage = ModelerCagePerfCage.torus(around: 40, across: 20)
        cage.viewLevel = 2
        let drawing = try #require(ModelerCageDrawing(id: 1, cage: cage, device: device, plans: plans))
        let all = drawing.written
        cage.points[5].y += 0.1
        #expect(drawing.update(cage))
        #expect(drawing.written > 0 && drawing.written * 20 < all)
        #expect(drawing.update(cage))
        #expect(drawing.written == 0)
        // Another reader of the same kept surface moved it on meanwhile: the
        // drawing takes the whole surface rather than miss a change.
        cage.points[60].y += 0.1
        _ = try plans.mesh(cage, level: 2)
        cage.points[300].y += 0.1
        #expect(drawing.update(cage))
        #expect(drawing.written == all)
        _ = try cage.extrude(faces: [0], by: 0.2)
        #expect(!drawing.update(cage))
        cage.viewLevel = 1
        #expect(!drawing.update(cage))
    }

    /// A car-like body by the steps `modeler-cage-car-walk` gives an agent: a
    /// cab pulled up, wheel arches pushed in, a fully creased shoulder; view
    /// level 2, render level 3, as a new smooth object has.
    static func car() throws -> ModelerBody {
        var body = ModelerBody()
        let shoulder = [(23, 24), (22, 23), (21, 22), (20, 21), (20, 29), (25, 26), (26, 27), (27, 28), (28, 29), (24, 25)]
            .map { ModelerCage.EdgeKey($0.0, $0.1) }
        try body.run([
            .draw(.rectangle(center: .zero, width: 4, height: 1.8), on: nil), .pushPull(.last, by: 0.9, newFace: false), .smooth(.last),
            .cage(nil, .loopCut(ModelerCage.EdgeKey(0, 1), count: 3)), .cage(nil, .loopCut(ModelerCage.EdgeKey(1, 5), count: 1)),
            .cage(nil, .slide(shoulder, factor: 0.3)), .cage(nil, .crease(edges: shoulder, points: [], weight: 1)),
            .cage(nil, .transform(points: [], faces: [0, 1, 2, 3], edges: [], .scale(centre: Vec3(0, 0.9, 0), factors: Vec3(1, 1, 0.84)))),
            .cage(nil, .extrude(faces: [1, 2], distance: 0.55)),
            .cage(nil, .transform(points: [], faces: [1, 2], edges: [], .scale(centre: Vec3(-0.15, 1.45, 0), factors: Vec3(0.7, 1, 0.82)))),
            .cage(nil, .inset(faces: [5, 11, 15, 21], distance: 0.1)), .cage(nil, .extrude(faces: [5, 11, 15, 21], distance: -0.14)),
        ])
        return body
    }

    /// The view draws the smooth surface from the cage; the canvas, the
    /// real-light render and export draw the file `PrimitiveModel.make` gives,
    /// read back as `LitMesh`. The same camera and lights on both says how far
    /// apart the two surfaces are, levels and file trip included.
    @Test("The surface the render and export are given is the one the view shows: under 2 percent mean pixel difference",
          arguments: [ModelerDisplay.shaded, .textured])
    func viewMatchesRender(_ display: ModelerDisplay) throws {
        let body = try Self.car()
        var look = Self.look(display)
        look.showsEdges = false
        func picture(_ shape: ModelerViewport.Shape) throws -> CGImage {
            var made = ModelerViewport.model(shape, look: look)
            made.cage = nil
            return try #require(Self.picture([made], lit: display.wearsMaterials))
        }
        let view = try picture(ModelerViewport.Shape(body))
        let made = try #require(PrimitiveModel.make(body, colorHex: look.colourHex))
        let file = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        var mesh = PrimitiveMesh()
        mesh.positions = file.positions
        mesh.normals = file.normals
        mesh.uvs = file.uvs
        mesh.surfaces = [.init(name: made.materials[0], indices: (0..<UInt32(file.positions.count)).map { $0 })]
        // The file may stand at another size: laid back on the body.
        let (lo, hi) = mesh.bounds, (to, _) = body.mesh(detail: .standard).bounds
        let want = body.mesh(detail: .standard).extent
        let scale = want.x / (hi.x - lo.x)
        mesh.positions = mesh.positions.map { ($0 - lo) * scale + to }
        mesh.extent = want
        let render = try picture(ModelerViewport.Shape(mesh: mesh, runs: []))
        let d = Self.difference(view, render)
        print("View against render, \(display): \(String(format: "%.2f", d.mean * 100)) percent over \(d.inked) pixels")
        SolidPrimitiveRenderTests.write(view, "cage-\(display)-view")
        SolidPrimitiveRenderTests.write(render, "cage-\(display)-render")
        #expect(d.inked > 10_000)
        #expect(d.mean < 0.02)
    }
}

/// A torus of quads, the cage the speed tests drag.
enum ModelerCagePerfCage {
    static func torus(around: Int, across: Int) -> ModelerCage {
        var pts: [Vec3] = []
        for i in 0..<around {
            let a = 2 * Double.pi * Double(i) / Double(around)
            for j in 0..<across {
                let b = 2 * Double.pi * Double(j) / Double(across)
                let r = 2 + 0.6 * cos(b)
                pts.append(Vec3(r * cos(a), 0.6 * sin(b), r * sin(a)))
            }
        }
        var faces: [[Int]] = []
        for i in 0..<around {
            for j in 0..<across {
                let i2 = (i + 1) % around, j2 = (j + 1) % across
                faces.append([i * across + j, i * across + j2, i2 * across + j2, i2 * across + j])
            }
        }
        return ModelerCage(points: pts, faces: faces)
    }
}
