import AppKit
import CoreGraphics
import Foundation
import ImageIO
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// A face drawn in the modelling view can be seen the moment it is finished
/// (task a-rectangle-drawn-in-the-modelling-view-is-plain). A 4 by 3
/// rectangle drawn on the ground came out the ground's own colour with its
/// edges lost in the dark: the view nudges faces a hair behind their edges,
/// which put a ground face under the ground's grid and shadow floor. And a
/// face seen from behind was lit with the normal facing away, so it read
/// near black. Here the view's own parts are drawn as the view draws them,
/// over the view's dark ground, and the pixels are read.
@Suite("Modelling view: a finished face reads at once, from either side")
struct ModelerViewportFaceTests {

    static let ground = NSColor(white: 0.13, alpha: 1)

    static func rectangle() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 3), on: nil)])
        return body
    }

    /// The view's scene: its three lights, its dark ground, the ground grid
    /// and a depth-writing floor where the view lays them for `shape`, and
    /// `shape` drawn Shaded.
    static func picture(_ shape: ModelerViewport.Shape, eye: SIMD3<Float>, display: ModelerDisplay = .shaded,
                        size: CGSize = CGSize(width: 320, height: 240),
                        dress: ModelerViewport.Dress = ModelerViewport.Dress()) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SCNScene()
        scene.background.contents = ground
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
        let groundY = ModelerViewport.groundHeight(below: shape)
        // The shadow floor: draws nothing of its own, writes depth.
        let plane = SCNPlane(width: 400, height: 400)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.colorBufferWriteMask = []
        plane.materials = [m]
        let floor = SCNNode(geometry: plane)
        floor.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        floor.position = SCNVector3(0, groundY - 0.0005, 0)
        floor.renderingOrder = -10
        if eye.y >= 0 { scene.rootNode.addChildNode(floor) }
        // The view's own ground, its grid in magenta so a line over the face shows.
        let (grid, axes) = ModelerViewport.ground(spacing: 1, axisColours: [:],
                                                  gridColour: NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        for node in [grid, axes] {
            node.position = SCNVector3(0, groundY, 0)
            scene.rootNode.addChildNode(node)
        }
        let look = ModelerViewport.Look(display: display, showsEdges: true, colourHex: ModeledSolid.defaultColor,
                                        dress: dress, dark: true, scale: CGFloat(Double(ProcessInfo.processInfo.environment["PHOTONZ_FACE_SCALE"] ?? "2") ?? 2))
        let made = ModelerViewport.model(shape, look: look)
        for node in [made.faces, made.depth, made.edges, made.loose].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = 5_000
        camera.camera?.fieldOfView = 40
        camera.simdPosition = eye
        camera.simdLook(at: SIMD3(0, 0, 0), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .none).cgImage(forProposedRect: nil,
                                                                                         context: nil, hints: nil)
    }

    /// The pixels of `image` as sRGB bytes.
    static func pixels(_ image: CGImage) -> (bytes: [UInt8], width: Int, height: Int) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        bytes.withUnsafeMutableBytes { raw in
            if let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        return (bytes, w, h)
    }

    /// The mean colour of a small patch in the middle of the picture (where
    /// the face is), clear of the middle grid lines, and the count of grid
    /// (magenta) pixels anywhere inside the face's middle.
    static func middle(_ image: CGImage) -> (rgb: SIMD3<Double>, gridPixels: Int) {
        let (bytes, w, h) = pixels(image)
        var sum = SIMD3<Double>(0, 0, 0), n = 0.0, grid = 0
        for y in (h / 2 - 18)..<(h / 2 + 18) {
            for x in (w / 2 - 24)..<(w / 2 + 24) {
                let i = (y * w + x) * 4
                let p = SIMD3(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])) / 255
                if p.x > 0.8, p.z > 0.8, p.y < 0.3 { grid += 1; continue }
                sum += p
                n += 1
            }
        }
        return (n > 0 ? sum / n : sum, grid)
    }

    /// Writes `image` into the folder PHOTONZ_FACE_PICTURES names, for a look.
    static func keep(_ image: CGImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PHOTONZ_FACE_PICTURES"] else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static func luminance(_ c: SIMD3<Double>) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.x) + 0.7152 * lin(c.y) + 0.0722 * lin(c.z)
    }

    static func contrast(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static let groundRGB = SIMD3<Double>(0.13, 0.13, 0.13)

    @Test("A rectangle finished on the ground reads at 3 to 1 or better against the ground, with no grid line over it")
    func aGroundFaceReadsFromAbove() throws {
        let shape = ModelerViewport.Shape(try Self.rectangle())
        let image = try #require(Self.picture(shape, eye: SIMD3(5, 6, 7)))
        let (rgb, grid) = Self.middle(image)
        Self.keep(image, "from-above")
        let c = Self.contrast(rgb, Self.groundRGB)
        print("[face] from above: rgb \(rgb), contrast \(c), grid pixels \(grid)")
        #expect(c >= 3)
        #expect(grid == 0)
    }

    @Test("The same face seen from below is lit, in a back tint plainly unlike its front")
    func aGroundFaceSeenFromBelowIsItsBack() throws {
        let shape = ModelerViewport.Shape(try Self.rectangle())
        let above = Self.middle(try #require(Self.picture(shape, eye: SIMD3(5, 6, 7)))).rgb
        let underneath = try #require(Self.picture(shape, eye: SIMD3(5, -6, 7)))
        Self.keep(underneath, "from-below")
        let below = Self.middle(underneath).rgb
        print("[face] above \(above), below \(below)")
        #expect(Self.contrast(below, Self.groundRGB) >= 3)
        // The front is the model's warm grey; the back is cool, blue over red.
        #expect(above.z - above.x < 0.02)
        #expect(below.z - below.x > 0.06)
    }

    @Test("A box seen from inside is lit, not black: every face is lit from the side the eye is on")
    func insideABoxIsLit() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 4), on: nil),
                      .pushPull(.last, by: 4, newFace: false)])
        let shape = ModelerViewport.Shape(body)
        // The eye inside, looking at the far wall, below the key light's
        // angle so the wall it sees faces away from the light outside.
        let image = try #require(Self.picture(shape, eye: SIMD3(0.5, 2, 1.2)))
        let (rgb, _) = Self.middle(image)
        print("[face] inside the box: \(rgb)")
        #expect(Self.contrast(rgb, Self.groundRGB) >= 3)
    }

    /// The darkest pixels along a line across the picture from `a` to `b`
    /// (picture points, top left), for reading an edge's ink.
    static func darkest(_ image: CGImage, along a: CGPoint, _ b: CGPoint) -> SIMD3<Double> {
        let (bytes, w, h) = pixels(image)
        var best = SIMD3<Double>(1, 1, 1)
        let steps = Int(max(abs(b.x - a.x), abs(b.y - a.y)))
        for k in 0...steps {
            let t = CGFloat(k) / CGFloat(max(steps, 1))
            let x = Int((a.x + (b.x - a.x) * t).rounded()), y = Int((a.y + (b.y - a.y) * t).rounded())
            guard x >= 0, y >= 0, x < w, y < h else { continue }
            let i = (y * w + x) * 4
            let p = SIMD3(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])) / 255
            if luminance(p) < luminance(best) { best = p }
        }
        return best
    }

    @Test("Seen from below, the face never covers its own edges: a point of ink at its near edge as from above")
    func edgesReadFromBelow() throws {
        let shape = ModelerViewport.Shape(try Self.rectangle())
        let image = try #require(Self.picture(shape, eye: SIMD3(0, -9, 0.001)))
        Self.keep(image, "from-underneath")
        let (bytes, w, _) = Self.pixels(image)
        // The near edge is a level line; count ink straight down the middle
        // column and straight up it, one edge each way.
        let ink = (0..<240).filter { y in
            let i = (y * w + 160) * 4
            return bytes[i] < 24 && bytes[i + 1] < 24 && bytes[i + 2] < 24
        }.count
        print("[face] from underneath, edge ink pixels down the middle: \(ink)")
        #expect(ink >= 4)
    }

    @Test("Its edges are drawn a point wide in near black, 4.5 to 1 or better against the face, and the face beside them is unbroken")
    func aGroundFaceHasCrispEdges() throws {
        let shape = ModelerViewport.Shape(try Self.rectangle())
        // Straight down, so the rectangle's near edge is a level line across
        // the picture: 4 m wide, 3 m deep about the middle.
        let size = CGSize(width: 320, height: 240)
        let image = try #require(Self.picture(shape, eye: SIMD3(0, 9, 0.001), size: size))
        Self.keep(image, "from-top")
        let face = Self.middle(image).rgb
        // Walk down from the middle across the near edge (z = +1.5) into the ground.
        let edge = Self.darkest(image, along: CGPoint(x: 160, y: 120), CGPoint(x: 160, y: 239))
        print("[face] top: face \(face), edge \(edge)")
        #expect(Self.contrast(face, edge) >= 4.5)
        #expect(Self.luminance(edge) < Self.luminance(Self.groundRGB))
        // A point wide at the test's 2 pixels a point: two pixels of ink
        // running down from the face, not the one a line primitive gave.
        let (bytes, w, _) = Self.pixels(image)
        let ink = (120..<240).filter { y in
            let i = (y * w + 160) * 4
            return bytes[i] < 24 && bytes[i + 1] < 24 && bytes[i + 2] < 24
        }.count
        print("[face] edge ink pixels down the middle: \(ink)")
        #expect(ink >= 2)
    }

    @Test("A modelled body's file draws its faces on both sides, so a flat face on the canvas never vanishes from below")
    func aBodysFileIsTwoSided() throws {
        let made = try #require(PrimitiveModel.make(try Self.rectangle(), colorHex: ModeledSolid.defaultColor))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("two-sided-\(UUID().uuidString).scn")
        try made.data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let scene = try SCNScene(url: url, options: nil)
        var materials: [SCNMaterial] = []
        scene.rootNode.enumerateHierarchy { node, _ in materials += node.geometry?.materials ?? [] }
        #expect(!materials.isEmpty)
        let twoSided = materials.allSatisfy { $0.isDoubleSided }
        #expect(twoSided)
    }

    /// Amber pixels (a loose line) and near black ones (an edge) in `image`.
    static func inks(_ image: CGImage) -> (amber: Int, dark: Int) {
        let (bytes, w, h) = pixels(image)
        var amber = 0, dark = 0
        for k in 0..<(w * h) {
            let r = Int(bytes[k * 4]), g = Int(bytes[k * 4 + 1]), b = Int(bytes[k * 4 + 2])
            if r > 180, g > 70, g < 160, b < 60 { amber += 1 }
            if r < 22, g < 22, b < 22 { dark += 1 }
        }
        return (amber, dark)
    }

    @Test("A line that divides nothing is drawn in amber, plainly not an edge; one that splits the face is drawn as an edge")
    func aLooseLineLooksLoose() throws {
        let eye = SIMD3<Float>(0.5, 5, 4)
        var loose = try Self.rectangle()
        try loose.drawEdges([Vec3(-2, 0, -0.5), Vec3(1.2, 0, 0.6)], on: .ground)
        #expect(loose.wires.count == 1)
        var split = try Self.rectangle()
        try split.drawEdges([Vec3(-2, 0, -0.5), Vec3(2, 0, 0.6)], on: .ground)
        #expect(split.faces.count == 2)
        for display in [ModelerDisplay.shaded, .wireframe] {
            guard let a = Self.picture(ModelerViewport.Shape(loose), eye: eye, display: display),
                  let b = Self.picture(ModelerViewport.Shape(split), eye: eye, display: display) else { return }
            Self.keep(a, "loose-\(display)")
            Self.keep(b, "split-\(display)")
            #expect(Self.inks(a).amber > 200, "\(display) \(Self.inks(a))")
            #expect(Self.inks(b).amber == 0, "\(display)")
            if display == .shaded { #expect(Self.inks(b).dark > Self.inks(a).dark + 100) }
        }
    }
}
