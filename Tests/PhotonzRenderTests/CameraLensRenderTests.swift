import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The real light's camera traced through a thin lens
/// (a-real-camera-lens-focal-length-in-millimetres-a): a small bright point
/// three metres behind the plane held sharp spreads into the blur circle the
/// thin lens formula gives, at 35, 85 and 135 mm, to within a tenth.
@Suite("A real lens: the traced blur circle is the thin lens's", .serialized)
struct CameraLensRenderTests {
    nonisolated(unsafe) static let renderer = LightTransport()

    static let height = 720
    static let focus = 2.0
    static let point = 5.0

    /// A dark room with one small white cube `point` metres ahead, lit from
    /// behind the camera, seen through a `mm` lens at f/`n` focused `focus`
    /// metres away.
    static func scene(mm: Double, n: Double, cube: Double, blades: Int = 0, catsEye: Double = 0,
                      at place: Vec3? = nil) -> LitScene {
        let fov = CameraLens.angleOfView(focalLength: mm)
        let optics = LitOptics(radius: CameraLens.tracedApertureRadius(focalLength: mm, aperture: n, focus: focus),
                               focusDistance: focus, blades: blades, catsEye: catsEye)
        let camera = LitCamera(position: .zero, target: Vec3(0, 0, -1), fieldOfView: fov, optics: optics)
        let sun = LitLight(kind: .sun, position: Vec3(0, 0, 10), target: .zero, intensity: 40, size: 0.5)
        let cubeSolid = LitSolid.box(size: Vec3(cube, cube, cube), at: place ?? Vec3(0, 0, -point),
                                     material: LitMaterial(colorHex: "#FFFFFF", roughness: 1))
        return LitScene(camera: camera, lights: [sun], solids: [cubeSolid], air: LitAir(density: 0, dust: 0),
                        lens: LitLens(bloom: 0, flare: 0, exposure: 0), ambient: 0)
    }

    struct Spot { var diameter: Double; var width: Double; var height: Double; var centre: CGPoint }

    /// The spot's size. Its diameter is read from how far its light spreads
    /// from its middle: a uniform circle D across has a mean squared radius
    /// of D^2 / 8, robust to the grain a few samples leave in it, less what
    /// the cube's own square face (`cube` pixels a side) adds. Its width and
    /// height are where it is brighter than a quarter of its middle.
    static func spot(_ image: CGImage, cube: Double = 0) -> Spot {
        let shot = LightTransportMeasureTests.Shot(image)
        let w = shot.width, h = shot.height
        var sx = 0.0, sy = 0.0, sw = 0.0
        for y in 0..<h { for x in 0..<w {
            let v = Double(shot.linear[y * w + x])
            sx += Double(x) * v; sy += Double(y) * v; sw += v
        } }
        let cx = sx / max(sw, 1e-9), cy = sy / max(sw, 1e-9)
        var r2 = 0.0
        for y in 0..<h { for x in 0..<w {
            let v = Double(shot.linear[y * w + x])
            let dx = Double(x) - cx, dy = Double(y) - cy
            r2 += (dx * dx + dy * dy) * v
        } }
        r2 /= max(sw, 1e-9)
        // A pixel's own square adds 1/6 of a pixel squared, the cube's face
        // its side squared over 6.
        let spread = max(r2 - (cube * cube + 1) / 6, 0)
        // Width and height from a smoothed copy, so grain does not break the edge.
        var smooth = [Double](repeating: 0, count: w * h)
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            var t = 0.0
            for dy in -1...1 { for dx in -1...1 { t += Double(shot.linear[(y + dy) * w + x + dx]) } }
            smooth[y * w + x] = t / 9
        } }
        let middle = smooth[Int(cy.rounded()) * w + Int(cx.rounded())]
        var minX = w, maxX = 0, minY = h, maxY = 0
        for y in 0..<h { for x in 0..<w where smooth[y * w + x] > middle * 0.25 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        return Spot(diameter: (8 * spread).squareRoot(), width: Double(max(maxX - minX + 1, 0)),
                    height: Double(max(maxY - minY + 1, 0)), centre: CGPoint(x: cx, y: cy))
    }

    static func render(_ scene: LitScene, width: Int = height) -> CGImage? {
        renderer?.render(scene, size: CGSize(width: width, height: height),
                         quality: LightTransport.Quality(samples: 1024, airSteps: 1, bounces: 0, samplesPerPass: 32))?.image
    }

    @Test("A point 3 m behind focus blurs into the thin lens's circle at 35, 85 and 135 mm", arguments: [
        (35.0, 1.2), (85.0, 2.8), (135.0, 5.6),
    ])
    func blurCircleMatchesThinLens(mm: Double, n: Double) throws {
        let expected = CameraLens.blurDiameter(focalLength: mm, aperture: n, focus: Self.focus, subject: Self.point,
                                               frameHeight: Double(Self.height))
        // A cube an eighth of the circle across, so its own size hardly
        // widens the spot.
        let metresPerPixel = Self.point * CameraLens.sensorHeight / mm / Double(Self.height)
        let cube = expected / 8 * metresPerPixel
        let image = try #require(Self.render(Self.scene(mm: mm, n: n, cube: cube)))
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            LightTransportDumpTests.write(image, "lens-circle-\(Int(mm))mm.png")
        }
        let measured = Self.spot(image, cube: expected / 8).diameter
        print("[lens] \(Int(mm)) mm f/\(n): circle \(String(format: "%.2f", measured)) px, thin lens \(String(format: "%.2f", expected)) px")
        #expect(abs(measured - expected) / expected < 0.1,
                "the traced circle is \(measured) px where the thin lens says \(expected)")
    }

    @Test("In focus is sharp: the same point on the plane held sharp is a dot")
    func inFocusIsSharp() throws {
        var scene = Self.scene(mm: 85, n: 2.8, cube: 0.0008)
        scene.solids[0].position = Vec3(0, 0, -Self.focus)
        let image = try #require(Self.render(scene))
        let spot = Self.spot(image)
        print("[lens] in focus: \(String(format: "%.2f", spot.diameter)) px")
        #expect(spot.diameter < 4)
    }

    @Test("Six blades draw a hexagon; a cat's eye squeezes a circle near the frame's edge")
    func bladesAndCatsEye() throws {
        let mm = 85.0, n = 2.0
        let expected = CameraLens.blurDiameter(focalLength: mm, aperture: n, focus: Self.focus, subject: Self.point,
                                               frameHeight: Double(Self.height))
        let metresPerPixel = Self.point * CameraLens.sensorHeight / mm / Double(Self.height)
        let cube = expected / 24 * metresPerPixel
        // A hexagon with a corner at the top is as tall as the circle and
        // narrower across: cos 30 of it.
        let hex = try #require(Self.render(Self.scene(mm: mm, n: n, cube: cube, blades: 6)))
        let h = Self.spot(hex)
        print("[lens] six blades: \(h.width) x \(h.height)")
        #expect(h.width / h.height < 0.93)
        #expect(h.width / h.height > 0.8)
        // Off to the right near the frame's edge, wide open with a full cat's
        // eye: squeezed across (toward the middle), not up and down.
        let frameHalf = Self.point * CameraLens.sensorHeight / mm / 2
        let side = Vec3(frameHalf * 0.85, 0, -Self.point)
        let round = try #require(Self.render(Self.scene(mm: mm, n: n, cube: cube, at: side)))
        let cat = try #require(Self.render(Self.scene(mm: mm, n: n, cube: cube, catsEye: 1, at: side)))
        let r = Self.spot(round), c = Self.spot(cat)
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            LightTransportDumpTests.write(hex, "lens-hexagon.png")
            LightTransportDumpTests.write(cat, "lens-cats-eye.png")
        }
        print("[lens] edge round \(r.width) x \(r.height), cat's eye \(c.width) x \(c.height)")
        #expect(r.width / r.height > 0.9)
        #expect(c.width / c.height < 0.8)
    }

    @Test("Tilt-shift: a plane held sharp tipped across the frame keeps its middle sharp and the top and bottom soft")
    func tiltShift() throws {
        // Five small cubes in a column, all two metres off, under an 85 mm
        // at f/1.4: square on, every one is a dot; tipped 30 degrees, only
        // the middle one is. The plane of focus tipped 60 degrees is what a
        // tilt-shift lens tipped a few degrees gives (Scheimpflug).
        let mm = 85.0, n = 1.4, distance = 2.0
        let fov = CameraLens.angleOfView(focalLength: mm)
        let half = distance * tan(fov * .pi / 360)
        let cube = 0.001
        func scene(tilt: Double) -> LitScene {
            let optics = LitOptics(radius: CameraLens.tracedApertureRadius(focalLength: mm, aperture: n, focus: distance),
                                   focusDistance: distance, tilt: tilt)
            let camera = LitCamera(position: .zero, target: Vec3(0, 0, -1), fieldOfView: fov, optics: optics)
            let sun = LitLight(kind: .sun, position: Vec3(0, 0, 10), target: .zero, intensity: 40, size: 0.5)
            let cubes = (0..<5).map { i in
                LitSolid.box(size: Vec3(cube, cube, cube), at: Vec3(0, half * (Double(i) - 2) * 0.4, -distance),
                             material: LitMaterial(colorHex: "#FFFFFF", roughness: 1))
            }
            return LitScene(camera: camera, lights: [sun], solids: cubes, air: LitAir(density: 0, dust: 0),
                            lens: LitLens(bloom: 0, flare: 0, exposure: 0), ambient: 0)
        }
        func spots(_ image: CGImage) -> [Double] {
            // Each cube's own horizontal band of the picture.
            let h = image.height
            return (0..<5).map { i -> Double in
                let middle = Double(h) / 2 - Double(h) / 2 * (Double(i) - 2) * 0.4
                let top = max(0, Int(middle) - h / 12), rows = min(h / 6, h - top)
                guard let band = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: rows)) else { return 0 }
                return Self.spot(band, cube: 0).diameter
            }
        }
        let square = try #require(Self.render(scene(tilt: 0)))
        let tipped = try #require(Self.render(scene(tilt: 60)))
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            LightTransportDumpTests.write(tipped, "lens-tilt.png")
        }
        let flat = spots(square), tilted = spots(tipped)
        print("[lens] tilt 0: \(flat.map { String(format: "%.1f", $0) }), tilt 60: \(tilted.map { String(format: "%.1f", $0) })")
        #expect(flat.allSatisfy { $0 < 4 }, "square on, every cube is a dot")
        #expect(tilted[2] < 4, "the middle stays sharp")
        #expect(min(tilted[0], tilted[4]) >= tilted[2] * 3, "the top and bottom are three times as soft")
    }
}
