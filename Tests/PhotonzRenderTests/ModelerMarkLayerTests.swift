import AppKit
import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// What is drawn over the model is part of the scene, so the frame that shows
/// the model turned shows it turned too: read back off the picture, each mark
/// lies where the camera puts its point, after nothing but the camera moved.
@Suite("Modelling view: marks are drawn on the model by the scene itself")
@MainActor
struct ModelerMarkLayerTests {
    typealias Eye = ModelerHiddenEdgeDotsTests.Eye
    nonisolated static let scale = 2.0
    nonisolated static let width = 1600, height = 1200

    struct Pixels {
        var bytes: [UInt8]

        func at(_ x: Int, _ y: Int) -> SIMD3<Double> {
            guard (0..<width).contains(x), (0..<height).contains(y) else { return .zero }
            let i = (y * width + x) * 4
            return SIMD3(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2]))
        }

        /// The middle and the count of the pixels `test` takes within `reach`
        /// of a place; the whole picture with none.
        func middle(near p: CGPoint? = nil, reach: Double = 40, _ test: (SIMD3<Double>) -> Bool) -> (at: CGPoint, count: Int) {
            let xs = p.map { max(Int($0.x - reach), 0)..<min(Int($0.x + reach), width) } ?? 0..<width
            let ys = p.map { max(Int($0.y - reach), 0)..<min(Int($0.y + reach), height) } ?? 0..<height
            var x = 0.0, y = 0.0, n = 0
            for j in ys { for i in xs where test(at(i, j)) { x += Double(i) + 0.5; y += Double(j) + 0.5; n += 1 } }
            return (CGPoint(x: x / Double(max(n, 1)), y: y / Double(max(n, 1))), n)
        }
    }

    static func isRed(_ c: SIMD3<Double>) -> Bool { c.x > 150 && c.y < 130 && c.z < 130 }
    static func isWhite(_ c: SIMD3<Double>) -> Bool { c.min() > 150 }
    static func isLit(_ c: SIMD3<Double>) -> Bool { c.max() > 60 }

    /// One scene with one layer in it, looked at from anywhere.
    @MainActor
    final class Stage {
        let layer: ModelerMarkLayer
        private let scene = SCNScene()
        private let camera = SCNNode()
        private let renderer: SCNRenderer

        init?(pane: Int = 0, seenBy eyePane: Int = 0, ground: Double = 0.13, colour: NSColor? = nil) {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            layer = ModelerMarkLayer(pane: pane)
            renderer = SCNRenderer(device: device, options: nil)
            scene.background.contents = colour ?? NSColor(srgbRed: ground, green: ground, blue: ground, alpha: 1)
            scene.rootNode.addChildNode(layer.node)
            let lens = SCNCamera()
            lens.zNear = 0.01
            lens.zFar = 5_000
            lens.fieldOfView = 40
            lens.categoryBitMask = ModelerViewport.Category.overlay(eyePane)
            camera.camera = lens
            scene.rootNode.addChildNode(camera)
            renderer.scene = scene
            renderer.pointOfView = camera
        }

        private var over = ModelerMarkLayer.Over(marks: [], dots: [], scale: ModelerMarkLayerTests.scale, inks: .init())

        func show(_ marks: [ModelerMark], dots: [ModelerMark] = []) {
            (over.marks, over.dots) = (marks, dots)
            layer.show(over)
        }

        func show(_ picture: ModelerMarkLayer.Picture?, as name: String) {
            over.pictures[name] = picture
            layer.show(over)
        }

        /// The picture from `eye`: nothing of the layer is touched.
        func seen(from eye: Eye) throws -> Pixels {
            func f(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
            camera.camera?.usesOrthographicProjection = eye.parallel
            camera.camera?.orthographicScale = eye.distance * tan(20 * Double.pi / 180)
            camera.simdPosition = f(eye.position)
            camera.simdLook(at: f(eye.target), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: width, height: height), antialiasingMode: .multisampling4X)
            let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            try #require(cg.width == width)
            return Pixels(bytes: ModelerViewportFaceTests.pixels(cg).bytes)
        }
    }

    /// An orbit, a pan, a zoom, and a parallel view.
    static let eyes = [Eye(), Eye(yaw: 1.1, pitch: 0.2), Eye(yaw: -2, pitch: 1.2), Eye(target: Vec3(0.8, 0.2, -0.4)),
                       Eye(distance: 2.6), Eye(distance: 14), Eye(parallel: true), Eye(distance: 3, yaw: 2.4, parallel: true)]
    static let points = [Vec3(0.6, 0.8, 1.5), Vec3(-0.6, 1.8, -1.5), Vec3(0, 0, 0), Vec3(-0.6, 0, 1.5)]

    static func red(_ at: Vec3, radius: Double) -> ModelerMark { .dot(at, radius: radius, fill: .redline, opacity: 1, rim: nil) }

    @Test("A dot stays on its point and at its size, whatever moves the camera")
    func dots() throws {
        guard let stage = Stage() else { return }
        stage.show(Self.points.map { Self.red($0, radius: 5) })
        for eye in Self.eyes {
            let px = try stage.seen(from: eye)
            for point in Self.points {
                guard let p = eye.seen(point), p.x > 20, p.y > 20, p.x < 1580, p.y < 1180,
                      Self.points.allSatisfy({ other in
                          other == point || eye.seen(other).map { hypot($0.x - p.x, $0.y - p.y) > 60 } ?? true
                      }) else { continue }
                let found = px.middle(near: p, reach: 24, Self.isRed)
                #expect(hypot(found.at.x - p.x, found.at.y - p.y) < 0.5, "\(eye): \(found.at) for \(p)")
                #expect(abs(Double(found.count) - .pi * 100) < 35, "\(eye): \(found.count) pixels")
            }
        }
    }

    @Test("A dot is white inside and ringed, with nothing round it")
    func rim() throws {
        guard let stage = Stage() else { return }
        let point = Self.points[0], eye = Eye()
        stage.show([.dot(point, radius: 6, fill: .white, opacity: 1, rim: .init(.redline, width: 2))])
        let px = try stage.seen(from: eye)
        let p = try #require(eye.seen(point)), x = Int(p.x), y = Int(p.y)
        #expect(Self.isWhite(px.at(x, y)))
        #expect(Self.isRed(px.at(x + 12, y)))
        // The corner of the square it is drawn on, outside the ring.
        let ground = px.at(5, 5)
        #expect(px.at(x + 12, y + 12) == ground)
        #expect(px.at(x - 12, y - 12) == ground)
    }

    @Test("A line is as wide as it says, along its edge")
    func lines() throws {
        guard let stage = Stage() else { return }
        let a = Self.points[3], b = Self.points[0]
        stage.show([.line([a, b], .redline, opacity: 1, width: 3, round: true)])
        for eye in Self.eyes where eye.pitch < 1 {
            let px = try stage.seen(from: eye)
            guard let from = eye.seen(a), let to = eye.seen(b) else { continue }
            let long = hypot(to.x - from.x, to.y - from.y)
            guard long > 60 else { continue }
            for share in [0.25, 0.5, 0.8] {
                let p = CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
                guard p.x > 20, p.y > 20, p.x < 1580, p.y < 1180 else { continue }
                // Across it, a quarter of a pixel at a time.
                let n = CGPoint(x: -(to.y - from.y) / long, y: (to.x - from.x) / long)
                let hits = stride(from: -12.0, through: 12, by: 0.25).filter {
                    Self.isRed(px.at(Int((p.x + n.x * $0).rounded(.down)), Int((p.y + n.y * $0).rounded(.down))))
                }
                let low = try #require(hits.first, "\(eye) \(share)"), high = try #require(hits.last)
                #expect(abs(high - low - 6) < 1.6, "\(eye): \(high - low) pixels wide")
                #expect(abs(high + low) / 2 < 0.8, "\(eye): off by \((high + low) / 2)")
            }
        }
    }

    @Test("A line that runs behind the eye keeps its near part in place")
    func behindTheEye() throws {
        guard let stage = Stage() else { return }
        let eye = Eye(distance: 2, yaw: 0, pitch: 0, target: .zero)
        // From straight ahead and low to well behind the camera.
        let a = Vec3(-0.3, -0.3, -1), b = Vec3(-0.3, -0.3, 5)
        stage.show([.line([a, b], .redline, opacity: 1, width: 3, round: false)])
        let px = try stage.seen(from: eye)
        for share in [0.1, 0.25, 0.4] {
            let p = try #require(eye.seen(a + (b - a) * share))
            guard p.x > 5, p.y > 5, p.x < 1595, p.y < 1195 else { continue }
            #expect(Self.isRed(px.at(Int(p.x), Int(p.y))), "\(share) at \(p)")
        }
        let across = px.middle(Self.isRed)
        #expect(across.count > 500 && across.at.x < 800 && across.at.y > 600)
    }

    /// What lies behind the eye is brought up to just before it, and rounding
    /// there must not put it back behind, which lost the whole line: 26 of
    /// these 60 on this Mac, and the line above on GitHub's (2026-12-25).
    @Test("No line that runs behind the eye is lost to a rounding")
    func behindTheEyeAtEveryDepth() throws {
        guard let stage = Stage() else { return }
        let eye = Eye(distance: 2, yaw: 0, pitch: 0, target: .zero)
        var lost: [Int] = []
        for k in 0..<60 {
            let a = Vec3(-0.3, -0.3, -1 - Double(k) * 0.037), b = Vec3(-0.3, -0.3, 3 + Double(k) * 0.113)
            stage.show([.line([a, b], .redline, opacity: 1, width: 3, round: false)])
            let px = try stage.seen(from: eye)
            let p = try #require(eye.seen(Vec3(-0.3, -0.3, 0)))
            if !Self.isRed(px.at(Int(p.x), Int(p.y))) { lost.append(k) }
        }
        #expect(lost.isEmpty, "\(lost.count) of 60 lines were not drawn: \(lost)")
    }

    @Test("A wash fills a hollow outline and not its hollow")
    func area() throws {
        guard let stage = Stage() else { return }
        let eye = Eye(yaw: 0, pitch: 0, target: .zero)
        let ell = [Vec3(-1, -1, 0), Vec3(1, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 0), Vec3(0, 1, 0), Vec3(-1, 1, 0)]
        stage.show([.area(ell, .redline, opacity: 1)])
        let px = try stage.seen(from: eye)
        let inside = try #require(eye.seen(Vec3(-0.5, 0.5, 0))), hollow = try #require(eye.seen(Vec3(0.5, 0.5, 0)))
        #expect(Self.isRed(px.at(Int(inside.x), Int(inside.y))))
        #expect(!Self.isLit(px.at(Int(hollow.x), Int(hollow.y))))
    }

    @Test("Select's box stands on the view")
    func box() throws {
        guard let stage = Stage() else { return }
        stage.show([.box(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 200), crossing: false)])
        var first: [UInt8]?
        for eye in [Eye(), Eye(yaw: 2), Eye(distance: 40), Eye(parallel: true)] {
            let px = try stage.seen(from: eye)
            let found = px.middle { $0.z > $0.x + 12 }
            #expect(abs(found.at.x - 400) < 1.5 && abs(found.at.y - 250) < 1.5, "\(eye): \(found.at)")
            // The same picture whatever the camera, give or take a rounding
            // of its soft edges.
            let apart = zip(first ?? px.bytes, px.bytes).lazy.map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(apart <= 12, "\(eye): the box moved with the camera, \(apart) levels")
            first = first ?? px.bytes
        }
    }

    /// A picture 20 points square: red, green over blue at the right.
    static func flag() throws -> CGImage {
        let side = 40
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 20, height: 20))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        return try #require(context.makeImage())
    }

    @Test("A picture is drawn pixel for pixel, the right way up")
    func pictures() throws {
        guard let stage = Stage() else { return }
        let flag = try Self.flag(), size = CGSize(width: 20, height: 20)
        stage.show(.init(image: flag, size: size, at: .view(CGPoint(x: 700, y: 60))), as: "cube")
        stage.show(.init(image: flag, size: size, at: .model(Self.points[0]), offset: CGSize(width: 14, height: -16)),
                         as: "size")
        for eye in [Eye(), Eye(yaw: 1.1, pitch: 0.2), Eye(parallel: true)] {
            let px = try stage.seen(from: eye)
            let red = px.at(1381, 101), green = px.at(1418, 101), blue = px.at(1418, 138)
            #expect(red.x > 240 && red.y < 20, "\(red)")
            #expect(green.y > 240 && green.x < 20, "\(green)")
            #expect(blue.z > 240 && blue.x < 20, "\(blue)")
            #expect(!Self.isLit(px.at(1378, 101)) && !Self.isLit(px.at(1421, 101)))
            let p = try #require(eye.seen(Self.points[0]))
            let found = px.middle(near: CGPoint(x: p.x + 28, y: p.y - 32), reach: 34, Self.isLit)
            #expect(found.count == 1600, "\(found.count)")
            #expect(hypot(found.at.x - p.x - 28, found.at.y - p.y + 32) < 0.8, "\(eye): \(found.at) for \(p)")
        }
    }

    @Test("A see-through picture reads on the ground as it does on a canvas", arguments: [0.13, 0.93])
    func seeThrough(ground: Double) throws {
        guard let stage = Stage(ground: ground) else { return }
        // A shadow, a light, a warm tint, a solid colour and the haze a traced
        // picture lays on the ground, side by side.
        let inks: [(Double, Double, Double, Double)] = [(0, 0, 0, 0.35), (1, 1, 1, 0.3), (0.9, 0.7, 0.4, 0.2), (0.7, 0.4, 0.2, 1),
                                                         (0.42, 0.42, 0.41, 0.11)]
        let context = try #require(CGContext(data: nil, width: 100, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (i, c) in inks.enumerated() {
            context.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3))
            context.fill(CGRect(x: i * 20, y: 0, width: 20, height: 20))
        }
        let image = try #require(context.makeImage())
        for opacity in [1.0, 0.5] {
            stage.show(.init(image: image, size: CGSize(width: 50, height: 10), at: .view(CGPoint(x: 100, y: 100)), opacity: opacity,
                                   ground: ground), as: "traced")
            let px = try stage.seen(from: Eye())
            for (i, c) in inks.enumerated() {
                let got = px.at(150 + i * 20 + 10, 200), a = c.3 * opacity
                let canvas = SIMD3(c.0, c.1, c.2) * a * 255 + SIMD3(repeating: ground * 255 * (1 - a))
                let off = max(abs(got.x - canvas.x), abs(got.y - canvas.y), abs(got.z - canvas.z))
                #expect(off < (opacity == 1 ? 3.5 : 20), "\(c) at \(opacity): \(got), \(canvas) on a canvas")
            }
        }
    }

    @Test("A size keeps inside the view, and a snap mark goes with its point")
    func edges() throws {
        guard let stage = Stage() else { return }
        let flag = try Self.flag(), size = CGSize(width: 20, height: 20)
        let eye = Eye(yaw: 0, pitch: 0, target: .zero), off = Vec3(30, 0, 0)
        stage.show(.init(image: flag, size: size, at: .model(off), inset: CGSize(width: 40, height: 14)), as: "size")
        #expect(try abs(stage.seen(from: eye).middle(Self.isLit).at.x - 1520) < 1.5)
        stage.show(.init(image: flag, size: size, at: .model(off), inset: CGSize(width: 40, height: 14), needsItsPoint: true),
                         as: "size")
        #expect(try stage.seen(from: eye).middle(Self.isLit).count == 0)
        stage.show(nil, as: "size")
        #expect(stage.layer.node.childNodes.count == 4)
    }

    @Test("Another viewport's marks are not drawn")
    func panes() throws {
        guard let stage = Stage(pane: 1, seenBy: 2) else { return }
        stage.show([Self.red(Self.points[0], radius: 8)], dots: [Self.red(Self.points[2], radius: 8)])
        stage.show(.init(image: try Self.flag(), size: CGSize(width: 20, height: 20), at: .view(CGPoint(x: 100, y: 100))),
                         as: "cube")
        #expect(try stage.seen(from: Eye()).middle(Self.isLit).count == 0)
    }

    @Test("Faint inks read as they did on a canvas")
    func faint() throws {
        guard let stage = Stage() else { return }
        let eye = Eye(yaw: 0, pitch: 0, target: .zero)
        let square = [Vec3(-1, -1, 0), Vec3(1, -1, 0), Vec3(1, 1, 0), Vec3(-1, 1, 0)]
        for opacity in [0.27, 0.9] {
            stage.show([.area(square, .white, opacity: opacity)])
            let got = try stage.seen(from: eye).at(800, 600).x
            let canvas = 255 * (0.13 + (1 - 0.13) * opacity)
            #expect(abs(got - canvas) < 16, "white at \(opacity): \(got), \(canvas) on a canvas")
        }
    }
}
