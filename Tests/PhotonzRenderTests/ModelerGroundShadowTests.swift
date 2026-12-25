import AppKit
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// The ground never hides the part of a model that is below it (task
/// the-ground-never-hides-the-part-of-a-model-that): the floor the soft
/// shadow falls on wrote depth, so a model reaching below height zero lost
/// its lower part whenever the eye was above the ground.
@MainActor
@Suite("Modelling view: the ground and its shadow")
struct ModelerGroundShadowTests {
    /// `today`: the one depth-writing floor, whatever the model does.
    enum Way: String, CaseIterable { case none, today, view }

    /// A box 2 m a side with its foot at `foot`, or a ball as wide.
    static func shape(foot: Float, ball: Bool = false) throws -> ModelerViewport.Shape {
        var b = ModelerBody()
        if ball {
            try b.run([.sculpt(.skeleton([SculptBall(center: Vec3(0, 1, 0), radius: 1)], mirror: false, detail: 0.12, on: nil))])
        } else {
            try b.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                       .pushPull(.last, by: 2, newFace: false)])
        }
        var mesh = b.mesh(detail: .standard)
        mesh.positions = mesh.positions.map { SIMD3($0.x, $0.y + foot, $0.z) }
        return ModelerViewport.Shape(mesh: mesh, runs: [])
    }

    static let size = CGSize(width: 480, height: 360)

    static func picture(_ shape: ModelerViewport.Shape, eye: SIMD3<Float>, way: Way = .view,
                        display: ModelerDisplay = .shaded, dark: Bool = false, over: ModelerMarkLayer? = nil) throws -> CGImage {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let scene = SCNScene()
        scene.background.contents = NSColor(white: dark ? 0.13 : 0.93, alpha: 1)
        for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero),
                                          (.directional, 220, SCNVector3(-0.3, -2.4, 0))] {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = type
            n.light?.intensity = CGFloat(intensity)
            n.eulerAngles = angles
            scene.rootNode.addChildNode(n)
        }
        let y = ModelerViewport.groundHeight(below: shape)
        let ground = ModelerGroundShadow()
        ground.add(to: scene.rootNode)
        ground.place(ground: y, lowest: way == .today ? nil : shape.lowest)
        let look = ModelerViewport.Look(display: display, showsEdges: true, colourHex: ModeledSolid.defaultColor, dark: dark, scale: 2)
        let made = ModelerViewport.model(shape, look: look)
        ModelerViewport.categorize(made, slot: 0)
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) {
            if node !== made.faces { node.enumerateHierarchy { n, _ in n.castsShadow = false } }
            scene.rootNode.addChildNode(node)
        }
        var pane = ModelerPane.defaults[3]
        pane.display = display
        pane.showsGroundShadow = way != .none
        let camera = SCNNode()
        let lens = SCNCamera()
        lens.zNear = 0.01
        lens.zFar = 5_000
        lens.fieldOfView = 40
        lens.categoryBitMask = ModelerViewport.cameraCategories(slot: 0, pane: pane, eyeAboveGround: eye.y >= 0)
        if let over {
            scene.rootNode.addChildNode(over.node)
            lens.categoryBitMask |= ModelerViewport.Category.overlay(0)
        }
        camera.camera = lens
        camera.simdPosition = eye
        camera.simdLook(at: .zero, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let shot = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        return try #require(shot.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    /// Iso, from behind (where the light throws the shadow), and either side
    /// of the ground by a hair.
    static let above = SIMD3<Float>(4, 4, 6), behind = SIMD3<Float>(-4, 5, -7)
    static let justOver = SIMD3<Float>(4, 0.002, 6), justUnder = SIMD3<Float>(4, -0.002, 6)

    @Test("The shadow is laid on the model and the ground, never on what is drawn over them")
    func overlaysStayClear() throws {
        let shape = try Self.shape(foot: 0), layer = ModelerMarkLayer(pane: 0)
        func over(_ marks: [ModelerMark] = [], _ pictures: [String: ModelerMarkLayer.Picture] = [:]) {
            layer.show(.init(marks: marks, dots: [], pictures: pictures, scale: 2, inks: .init()))
        }
        let bare = ModelerViewportFaceTests.pixels(try Self.picture(shape, eye: Self.behind)).bytes
        // Enough shadow in the picture to tell by.
        #expect(stride(from: 0, to: bare.count, by: 4).filter { bare[$0] < 170 }.count > 2_000)
        // A traced picture over the whole view, solid as one is.
        let context = try #require(CGContext(data: nil, width: 480, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 200 / 255, green: 200 / 255, blue: 200 / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
        over([], ["traced": .init(image: try #require(context.makeImage()), size: CGSize(width: 240, height: 180),
                                  at: .view(CGPoint(x: 120, y: 90)), underMarks: true, ground: 0.93)])
        let traced = ModelerViewportFaceTests.pixels(try Self.picture(shape, eye: Self.behind, over: layer)).bytes
        let off = stride(from: 0, to: traced.count, by: 4).filter { abs(Int(traced[$0]) - 200) > 2 }.count
        #expect(off == 0, "\(off) pixels shadowed")
        // White dots all over the ground and the model.
        let spots = stride(from: -3.0, through: 3, by: 0.5).flatMap { x in stride(from: -3.0, through: 3, by: 0.5).map { Vec3(x, 0, $0) } }
        over(spots.map { .dot($0, radius: 3, fill: .white, opacity: 1, rim: nil) })
        let dotted = ModelerViewportFaceTests.pixels(try Self.picture(shape, eye: Self.behind, over: layer)).bytes
        let eye = Self.behind
        let camera = ModelerCamera(target: .zero, yaw: atan2(Double(eye.x), Double(eye.z)),
                                   pitch: asin(Double(eye.y / simd_length(eye))), distance: Double(simd_length(eye)))
        var seen = 0
        for spot in spots {
            guard let p = camera.project(spot, in: Self.size), p.x > 4, p.y > 4, p.x < 476, p.y < 356 else { continue }
            seen += 1
            let v = dotted[(Int(p.y) * 480 + Int(p.x)) * 4]
            #expect(v > 250, "\(spot): \(v)")
        }
        #expect(seen > 60)
        // A faint wash leaves the shadow under it alone.
        over([.area([Vec3(-4, 0, -4), Vec3(4, 0, -4), Vec3(4, 0, 4), Vec3(-4, 0, 4)], .accent, opacity: 0.12)])
        let washed = ModelerViewportFaceTests.pixels(try Self.picture(shape, eye: Self.behind, over: layer)).bytes
        #expect(stride(from: 0, to: washed.count, by: 4).filter { washed[$0] < 170 }.count > 2_000)
    }

    /// The share of the pixels the model covers with no shadow floor at all
    /// that `image` draws otherwise, by more than a shadow's worth of tone.
    static func missing(_ image: CGImage, whole: CGImage, dark: Bool = false) -> Double {
        let a = ModelerViewportFaceTests.pixels(image).bytes, b = ModelerViewportFaceTests.pixels(whole).bytes
        let ground = dark ? 33 : 237
        var covered = 0, gone = 0
        for i in stride(from: 0, to: b.count, by: 4) where abs(Int(b[i]) - ground) > 12 {
            covered += 1
            if abs(Int(a[i]) - Int(b[i])) > 12 { gone += 1 }
        }
        return Double(gone) / Double(max(covered, 1))
    }

    /// The share of all pixels two pictures differ in by more than `by`.
    static func changed(_ a: CGImage, _ b: CGImage, by: Int) -> Double {
        let x = ModelerViewportFaceTests.pixels(a).bytes, y = ModelerViewportFaceTests.pixels(b).bytes
        let n = stride(from: 0, to: x.count, by: 4).filter { abs(Int(x[$0]) - Int(y[$0])) > by }.count
        return Double(n) / Double(x.count / 4)
    }

    @Test("A solid and a sculpt half below the ground are seen whole from above, in every display mode",
          arguments: ModelerDisplay.allCases)
    func aModelThroughTheGroundIsWhole(_ display: ModelerDisplay) throws {
        for ball in [false, true] {
            let shape = try Self.shape(foot: -1, ball: ball)
            for eye in [Self.above, Self.behind, Self.justOver] {
                let whole = try Self.picture(shape, eye: eye, way: .none, display: display)
                let seen = try Self.picture(shape, eye: eye, display: display)
                #expect(Self.missing(seen, whole: whole) < 0.01, "ball \(ball), eye \(eye)")
                ModelerViewportFaceTests.keep(seen, "\(display)-\(ball ? "ball" : "box")-\(eye.y)")
            }
        }
    }

    @Test("The one floor there was hid it: what the test above must catch")
    func aFloorThatWritesDepthHidesIt() throws {
        let shape = try Self.shape(foot: -1)
        let whole = try Self.picture(shape, eye: Self.above, way: .none)
        let hidden = try Self.picture(shape, eye: Self.above, way: .today)
        #expect(Self.missing(hidden, whole: whole) > 0.25)
    }

    @Test("Nothing pops as the eye crosses the ground")
    func nothingPopsAtTheGround() throws {
        for ball in [false, true] {
            let shape = try Self.shape(foot: -1, ball: ball)
            let over = try Self.picture(shape, eye: Self.justOver), under = try Self.picture(shape, eye: Self.justUnder)
            #expect(Self.changed(over, under, by: 12) < 0.002)
        }
    }

    @Test("A model on the ground, or over it, keeps the shadow it had, to the pixel")
    func aStandingModelIsAsItWas() throws {
        for foot in [Float(0), 0.4] {
            for ball in [false, true] {
                let shape = try Self.shape(foot: foot, ball: ball)
                for eye in [Self.above, Self.behind, Self.justUnder] {
                    let was = try Self.picture(shape, eye: eye, way: .today), now = try Self.picture(shape, eye: eye)
                    #expect(Self.changed(was, now, by: 0) == 0)
                }
            }
        }
        // And there is one: from behind it lies well clear of the box.
        let shape = try Self.shape(foot: 0)
        #expect(Self.changed(try Self.picture(shape, eye: Self.behind), try Self.picture(shape, eye: Self.behind, way: .none), by: 30) > 0.03)
    }

    @Test("The part above the ground still throws its shadow there, and the faces are shaded as they were")
    func aModelThroughTheGroundStillThrowsAShadow() throws {
        let shape = try Self.shape(foot: -0.4)
        let seen = try Self.picture(shape, eye: Self.behind)
        let none = try Self.picture(shape, eye: Self.behind, way: .none)
        #expect(Self.changed(seen, none, by: 30) > 0.01)
        ModelerViewportFaceTests.keep(seen, "through-shadow")
    }

    @Test("The floor opens only for what reaches under it")
    func theFloorOpensWhenItMust() {
        let ground = ModelerGroundShadow()
        #expect(!ground.isOpen)
        ground.place(ground: -0.002, lowest: -0.002)
        #expect(!ground.isOpen)
        ground.place(ground: -0.002, lowest: -0.01)
        #expect(ground.isOpen && !ground.openKey.isHidden && ground.openFloor.simdPosition.y < -0.002)
        ground.place(ground: -0.002, lowest: 0)
        #expect(!ground.isOpen && ground.openKey.isHidden && ground.openFloor.isHidden)
    }
}
