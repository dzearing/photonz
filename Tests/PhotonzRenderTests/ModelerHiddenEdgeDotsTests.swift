import AppKit
import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// Hidden edges read as a fine dotted line, not long dashes (the user,
/// 2026-12-17: "the wireframe occluded edges should be more dot dot dot than
/// large dashes"). Drawn as the modelling view draws them on a Retina screen,
/// then read back along each edge: how long each dot is and how far to the
/// next, in points, on the near edges and the far ones, at three zooms, round
/// an orbit, and round a curve.
@Suite("Modelling view: hidden edges are even dots on screen")
struct ModelerHiddenEdgeDotsTests {

    static let scale = 2.0
    static let width = 1600, height = 1200

    /// The user's model: an L block, its low end rounded on top and down one
    /// corner.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([
            .draw(.polygon([Vec3(-0.6, 0, -1.5), Vec3(-0.6, 0, 1.5), Vec3(-0.6, 0.8, 1.5), Vec3(-0.6, 0.8, 0),
                            Vec3(-0.6, 1.8, 0), Vec3(-0.6, 1.8, -1.5)]), on: .air),
            .pushPull(.last, by: -1.2, newFace: false),
            .soften(.near([Vec3(0, 0.8, 1.5), Vec3(0.6, 0.3, 1.5)]), ModelerSoftening(.round, size: 0.4)),
        ])
        return body
    }

    struct Eye {
        var distance = 6.0
        var yaw = 0.6
        var pitch = 0.45
        var target = Vec3(0, 0.7, 0)
        var parallel = false

        var position: Vec3 {
            target + Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
        }

        /// Where a point lands, in pixels from the top left; nil behind the eye.
        func seen(_ p: Vec3) -> CGPoint? {
            let back = (position - target) * (1 / distance)
            let right = Vec3(0, 1, 0).cross(back).normalized
            let up = back.cross(right)
            let d = p - position
            let depth = -d.dot(back)
            guard parallel || depth > 0.02 else { return nil }
            let half = Double(ModelerHiddenEdgeDotsTests.height) / 2
            let k = parallel ? half / (distance * tan(20 * Double.pi / 180)) : half / (depth * tan(20 * Double.pi / 180))
            return CGPoint(x: Double(ModelerHiddenEdgeDotsTests.width) / 2 + d.dot(right) * k, y: half - d.dot(up) * k)
        }
    }

    /// The model's hidden edges alone (every edge is drawn dotted, the whole
    /// ones over them), or with the depth and the visible edges too.
    static func picture(_ shape: ModelerViewport.Shape, _ eye: Eye, whole: Bool = false, dark: Bool = true) -> [Double]? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SCNScene()
        scene.background.contents = NSColor(srgbRed: dark ? 0.13 : 0.93, green: dark ? 0.13 : 0.93, blue: dark ? 0.13 : 0.93, alpha: 1)
        let look = ModelerViewport.Look(display: .wireframe, colourHex: ModeledSolid.defaultColor, dark: dark, scale: scale)
        if whole {
            let made = ModelerViewport.model(shape, look: look)
            for node in [made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        }
        if let hidden = ModelerViewport.hiddenEdges(shape.runs, look: look) { scene.rootNode.addChildNode(hidden) }
        let camera = SCNNode()
        let cam = SCNCamera()
        cam.zNear = 0.01
        cam.zFar = 5_000
        cam.fieldOfView = 40
        cam.usesOrthographicProjection = eye.parallel
        cam.orthographicScale = eye.distance * tan(20 * Double.pi / 180)
        camera.camera = cam
        func f(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        camera.simdPosition = f(eye.position)
        camera.simdLook(at: f(eye.target), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: width, height: height), antialiasingMode: .multisampling4X)
        if let dump = ProcessInfo.processInfo.environment["PHOTONZ_DOTS_DUMP"], let tiff = image.tiffRepresentation {
            try? tiff.write(to: URL(fileURLWithPath: "\(dump)/\(whole ? "whole" : "dots")\(dark ? "" : "-light")-\(eye.distance)-\(eye.yaw)-\(eye.parallel).tiff"))
        }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width == width else { return nil }
        let (bytes, w, h) = ModelerViewportFaceTests.pixels(cg)
        return (0..<(w * h)).map { Double(bytes[$0 * 4 + 1]) / 255 }
    }

    static func light(_ px: [Double], _ p: CGPoint) -> Double {
        let x = p.x - 0.5, y = p.y - 0.5
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        guard x0 >= 0, y0 >= 0, x0 + 1 < width, y0 + 1 < height else { return 0 }
        let fx = x - Double(x0), fy = y - Double(y0)
        func at(_ i: Int, _ j: Int) -> Double { px[j * width + i] }
        return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy)
            + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy
    }

    /// `run` as it lands on the picture, a point every quarter pixel.
    static func track(_ run: [Vec3], _ eye: Eye) -> [CGPoint] {
        let seen = run.compactMap(eye.seen)
        guard seen.count == run.count else { return [] }
        var out: [CGPoint] = []
        var left = 0.0
        for (a, b) in zip(seen, seen.dropFirst()) {
            let d = hypot(b.x - a.x, b.y - a.y)
            guard d > 0 else { continue }
            var t = left
            while t < d {
                out.append(CGPoint(x: a.x + (b.x - a.x) * t / d, y: a.y + (b.y - a.y) * t / d))
                t += 0.25
            }
            left = t - d
        }
        return out
    }

    struct Marks {
        /// Each whole dot's length, each whole gap's, and the strongest light
        /// along the run over the ground's.
        var dots: [Double] = [], gaps: [Double] = [], peak = 0.0
    }

    /// The dots and gaps along a run, in points, leaving out those within
    /// 4 pt of another run, where two edges' dots are read together.
    static func marks(_ px: [Double], _ track: [CGPoint], others: [[CGPoint]]) -> Marks {
        var out = Marks()
        let ground = 0.13
        let lit = track.map { light(px, $0) - ground }
        let peak = lit.sorted()[max(lit.count * 97 / 100 - 1, 0)]
        out.peak = peak
        func near(_ i: Int) -> Bool {
            others.contains { other in
                stride(from: 0, to: other.count, by: 4).contains { hypot(other[$0].x - track[i].x, other[$0].y - track[i].y) < 4 * scale }
            }
        }
        var start = 0
        var first = true
        for i in 1..<lit.count where (lit[i] > peak / 2) != (lit[i - 1] > peak / 2) {
            let length = Double(i - start) * 0.25 / scale
            if !first, !near(start), !near(i) {
                if lit[i - 1] > peak / 2 { out.dots.append(length) } else { out.gaps.append(length) }
            }
            first = false
            start = i
        }
        return out
    }

    static func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    static let eyes: [Eye] = [Eye(), Eye(distance: 3.4), Eye(distance: 15), Eye(yaw: 2.4), Eye(yaw: 4.1, pitch: 0.2),
                              Eye(distance: 5, yaw: 5.3, pitch: 0.9), Eye(parallel: true)]

    @Test("Dots 1.5 to 2 pt long with 3 to 4 pt gaps, as even far as near, at every zoom, round an orbit and round a curve",
          arguments: eyes.indices)
    func evenDots(_ i: Int) throws {
        let eye = Self.eyes[i]
        let shape = ModelerViewport.Shape(try Self.block())
        let px = try #require(Self.picture(shape, eye))
        let tracks = shape.runs.map { Self.track($0, eye) }
        var perRun: [(dot: Double, gap: Double, curved: Bool)] = []
        for (k, track) in tracks.enumerated() where Double(track.count) * 0.25 / Self.scale > 40 {
            let others = tracks.enumerated().filter { $0.offset != k }.map(\.element)
            let m = Self.marks(px, track, others: others)
            guard m.dots.count >= 4, m.gaps.count >= 4 else { continue }
            let dot = Self.median(m.dots), gap = Self.median(m.gaps)
            perRun.append((dot, gap, shape.runs[k].count > 2))
            let dotText = String(format: "%.2f", m.dots.max() ?? 0), gapText = String(format: "%.2f", m.gaps.max() ?? 0)
            #expect((1.5...2).contains(dot), "eye \(i) edge \(k): a dot is \(dot) pt")
            #expect((3...4).contains(gap), "eye \(i) edge \(k): a gap is \(gap) pt")
            #expect((m.dots.max() ?? 9) < 2.4, "eye \(i) edge \(k): the longest mark is \(dotText) pt")
            #expect((m.gaps.max() ?? 9) < 4.6, "eye \(i) edge \(k): the longest gap is \(gapText) pt")
            #expect((m.gaps.min() ?? 0) > 2.4, "eye \(i) edge \(k): two dots \(m.gaps.min() ?? 0) pt apart")
        }
        print("[dots] eye \(i), distance \(eye.distance): " + perRun.map {
            String(format: "%.2f/%.2f%@", $0.dot, $0.gap, $0.curved ? "c" : "")
        }.joined(separator: " "))
        #expect(perRun.count >= 5, "read \(perRun.count) edges")
        #expect(perRun.contains { $0.curved } || eye.distance > 10, "no curved edge was read")
        let dots = perRun.map(\.dot), gaps = perRun.map(\.gap)
        #expect((dots.max() ?? 9) / (dots.min() ?? 1) <= 1.25, "dots from \(dots.min() ?? 0) to \(dots.max() ?? 0) pt")
        #expect((gaps.max() ?? 9) / (gaps.min() ?? 1) <= 1.25, "gaps from \(gaps.min() ?? 0) to \(gaps.max() ?? 0) pt")
    }

    @Test("A corner where three hidden edges meet is one dot, no brighter than the rest")
    func cornersAreOneDot() throws {
        let eye = Eye()
        let shape = ModelerViewport.Shape(try Self.block())
        let px = try #require(Self.picture(shape, eye))
        let corner = try #require(eye.seen(Vec3(-0.6, 0, -1.5)))
        let track = try #require(shape.runs.map { Self.track($0, eye) }.first { t in
            [t.first, t.last].contains { $0.map { hypot($0.x - corner.x, $0.y - corner.y) < 2 } ?? false }
        })
        let m = Self.marks(px, track, others: [])
        let there = Self.light(px, corner) - 0.13
        // And what lies between the dots is the ground, untouched: no band
        // along the line, darker or lighter.
        #expect((px.min() ?? 0) > 0.12, "beside the dots the ground reads \(px.min() ?? 0)")
        #expect(there > m.peak * 0.7 && there < m.peak * 1.35, "the corner reads \(there), a dot \(m.peak)")
    }

    @Test("An edge two faces each bring is dotted once, no brighter than the rest")
    func doubledEdgesAreOneLine() throws {
        let run = [Vec3(-1, 0.7, 0), Vec3(1, 0.7, 0)], eye = Eye(yaw: 0, pitch: 0)
        func brightest(_ runs: [[Vec3]]) throws -> Double {
            try #require(Self.picture(ModelerViewport.Shape(mesh: PrimitiveMesh(), runs: runs), eye)).max() ?? 0
        }
        let once = try brightest([run]), twice = try brightest([run, run.reversed()])
        #expect(abs(once - twice) < 0.01, "\(once) drawn once, \(twice) drawn twice")
    }

    @Test("Edges in front stay solid over their own dots; the hidden ones stay dimmer, dotted")
    func visibleEdgesStaySolid() throws {
        let eye = Eye()
        let shape = ModelerViewport.Shape(try Self.block())
        let px = try #require(Self.picture(shape, eye, whole: true))
        func along(_ a: Vec3, _ b: Vec3) -> [Double] {
            let t = Self.track([a, b], eye)
            return t[(t.count / 10)..<(t.count * 9 / 10)].map { Self.light(px, $0) }
        }
        // The tall block's near top edge, in front; its far upright, behind.
        let front = along(Vec3(-0.6, 1.8, 0), Vec3(0.6, 1.8, 0))
        #expect((front.min() ?? 0) > 0.75, "the front edge dips to \(front.min() ?? 0)")
        let back = along(Vec3(-0.6, 0, -1.5), Vec3(-0.6, 1.2, -1.5))
        #expect((back.max() ?? 1) < 0.7 && (back.max() ?? 0) > 0.5, "a hidden dot reads \(back.max() ?? 0)")
        #expect((back.min() ?? 1) < 0.16, "between hidden dots reads \(back.min() ?? 0)")
    }

    @Test("On the light ground the dots are dark enough to see, and lighter than an edge in front")
    func lightGround() throws {
        let eye = Eye()
        let px = try #require(Self.picture(ModelerViewport.Shape(try Self.block()), eye, whole: true, dark: false))
        let back = Self.track([Vec3(-0.6, 0.2, -1.5), Vec3(-0.6, 1.2, -1.5)], eye).map { Self.light(px, $0) }
        #expect((back.min() ?? 0) > 0.4 && (back.min() ?? 1) < 0.66, "a hidden dot reads \(back.min() ?? 0)")
        #expect((back.max() ?? 0) > 0.92, "between hidden dots reads \(back.max() ?? 0)")
    }

    @Test("An edge running on past the eye is still even dots where it is seen")
    func pastTheEye() throws {
        let run = [Vec3(0.3, 0, -6), Vec3(0.3, 0, 6)]
        let eye = Eye(distance: 2, yaw: 0, pitch: 0.5, target: Vec3(0, 0, 0))
        let shape = ModelerViewport.Shape(mesh: PrimitiveMesh(), runs: [run])
        let px = try #require(Self.picture(shape, eye))
        // The part in front of the eye and on the picture.
        let m = Self.marks(px, Self.track([Vec3(0.3, 0, -6), Vec3(0.3, 0, 0.8)], eye), others: [])
        #expect(m.dots.count > 40)
        #expect((1.4...2.1).contains(Self.median(m.dots)), "\(Self.median(m.dots))")
        #expect((3...4).contains(Self.median(m.gaps)), "\(Self.median(m.gaps))")
    }

    @Test("A curve cut into many short edges thins its dots out rather than running them together")
    func shortEdgesDoNotClump() throws {
        // 240 edges of their own round a circle: about 2 pt each on screen.
        let n = 240
        func p(_ i: Int) -> Vec3 {
            let a = Double(i) / Double(n) * 2 * .pi
            return Vec3(cos(a), 0.7 + sin(a), 0)
        }
        let runs = (0..<n).map { [p($0), p($0 + 1)] }
        let eye = Eye(distance: 8, yaw: 0, pitch: 0)
        let px = try #require(Self.picture(ModelerViewport.Shape(mesh: PrimitiveMesh(), runs: runs), eye))
        let lit = Self.track((0...n).map(p), eye).map { Self.light(px, $0) }
        let share = Double(lit.filter { $0 > 0.3 }.count) / Double(lit.count)
        #expect(share > 0.15 && share < 0.5, "\(share) of the circle is drawn")
    }
}
