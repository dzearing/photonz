import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Under a real light the camera's motion blur smears the whole traced frame
/// once (`PhotonzDocument.frameSmear`). The smear must carry what is on
/// screen as far as the camera really carried it while the shutter was open:
/// a pushed-in pan that moves the picture 7 px a frame smears about 3.5 px
/// under a 180 degree shutter, not three times that. The user's note on The
/// room follows the screen (2026-12-09), "every frame is blurry", measured
/// a 12 px smear where the picture moved 7 px a frame.
@Suite("Frame smear: how far the picture really went")
struct FrameSmearTravelTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    /// A close pan under a real light, keyed the way The room follows the
    /// screen's timeline shot is: pushed in to 760, tipped 4, swinging from
    /// 6 to -2 while it slides across.
    static func closePan(swingFrom: Double = 6, swingTo: Double = -2, depth: Double = 760) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: canvas)
        doc.layers = [Layer(name: "Set", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#888888", start: .zero,
            end: CGPoint(x: canvas.width, y: canvas.height), fillColorHex: "#888888")),
            frame: CGRect(origin: .zero, size: canvas))]
        doc.durationMS = 20_000
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        var camera = doc.camera ?? .default
        camera.perspective = 50
        doc.camera = camera
        doc.writeCameraKeys(.cameraX, [(14_950, -150, .linear), (17_900, 130, .easeInAndOut)])
        doc.writeCameraKeys(.cameraY, [(14_950, 150, .linear), (17_900, 150, .easeInAndOut)])
        doc.writeCameraKeys(.cameraDepth, [(14_950, depth, .linear), (17_900, depth, .easeInAndOut)])
        doc.writeCameraKeys(.cameraTip, [(14_950, 4, .linear), (17_900, 4, .easeInAndOut)])
        doc.writeCameraKeys(.cameraSwing, [(14_950, swingFrom, .linear), (17_900, swingTo, .easeInAndOut)])
        return doc
    }

    /// The point of the set at depth `z` that `seen` draws at `screen`.
    static func underneath(_ screen: CGPoint, z: Double, _ seen: Projection3D) throws -> Point3D {
        var p = Point3D(x: Double(screen.x), y: Double(screen.y), z: z)
        for _ in 0..<40 {
            let at = try #require(seen.project(p))
            let ex = Double(screen.x - at.x), ey = Double(screen.y - at.y)
            if hypot(ex, ey) < 1e-4 { break }
            let ax = try #require(seen.project(Point3D(x: p.x + 1, y: p.y, z: z)))
            let ay = try #require(seen.project(Point3D(x: p.x, y: p.y + 1, z: z)))
            let a = Double(ax.x - at.x), b = Double(ay.x - at.x), c = Double(ax.y - at.y), d = Double(ay.y - at.y)
            let det = a * d - b * c
            p.x += (d * ex - b * ey) / det
            p.y += (-c * ex + a * ey) / det
        }
        return p
    }

    /// How far a point on screen travels while the shutter is open, really
    /// (the set's point under it seen through the camera as the shutter opens
    /// and as it closes) and as the frame's smear carries it.
    static func travel(_ doc: PhotonzDocument, atMS ms: Int, screen: CGPoint, z: Double = 0) throws -> (real: Double, smeared: Double) {
        let camera = try #require(doc.camera)
        let shutter = camera.shutterMS
        let cycle = max(1, doc.documentDurationMS)
        func seen(_ t: Double) -> Projection3D {
            // Between whole milliseconds the camera is read in a straight line,
            // as the smear reads it.
            let below = Int(t.rounded(.down)), part = t - Double(below)
            let a = camera.shown(atMS: below, cycleMS: cycle), b = camera.shown(atMS: below + 1, cycleMS: cycle)
            var mix = a
            mix.x = a.x + (b.x - a.x) * part
            mix.y = a.y + (b.y - a.y) * part
            mix.depth = a.depth + (b.depth - a.depth) * part
            mix.tip = a.tip + (b.tip - a.tip) * part
            mix.swing = a.swing + (b.swing - a.swing) * part
            return Projection3D(camera: mix, canvas: canvas)
        }
        let point = try underneath(screen, z: z, seen(Double(ms)))
        let opens = try #require(seen(Double(ms) - shutter / 2).project(point))
        let closes = try #require(seen(Double(ms) + shutter / 2).project(point))
        let real = hypot(Double(closes.x - opens.x), Double(closes.y - opens.y))

        let smear = try #require(doc.drawn(atTimeMS: ms).camera?.frameSmear, "the frame is smeared")
        let first = screen.applying(try #require(smear.samples.first))
        let last = screen.applying(try #require(smear.samples.last))
        return (real, hypot(Double(last.x - first.x), Double(last.y - first.y)))
    }

    @Test("A pushed-in pan smears the middle of the frame as far as it really went")
    func aPushedInPanSmearsAsFarAsItWent() throws {
        let doc = Self.closePan()
        for ms in [15_500, 16_400, 17_000] {
            for screen in [CGPoint(x: 960, y: 540), CGPoint(x: 300, y: 200), CGPoint(x: 1600, y: 900)] {
                let (real, smeared) = try Self.travel(doc, atMS: ms, screen: screen)
                #expect(real > 1, "the camera moves at \(ms): \(real)")
                #expect(abs(smeared - real) <= max(0.5, real * 0.25),
                        "at \(ms) ms, \(screen): the picture went \(real) px, the smear carries it \(smeared) px")
            }
        }
    }

    @Test("A swing alone, at the canvas's own distance, smears as far as it went")
    func aSwingAloneMatches() throws {
        let doc = Self.closePan(swingFrom: 6, swingTo: -2, depth: 0)
        let (real, smeared) = try Self.travel(doc, atMS: 16_400, screen: CGPoint(x: 960, y: 540))
        #expect(abs(smeared - real) <= max(0.5, real * 0.25), "went \(real), smeared \(smeared)")
    }

    @Test("A point on screen traced back onto the set lands where the camera drew it")
    func unprojectingRoundTrips() throws {
        for camera in [SceneCamera(perspective: 50, depth: 760, x: -40, y: 150, tip: 4, swing: 6),
                       SceneCamera(perspective: 50, depth: 0, swing: -30),
                       SceneCamera(perspective: 0, x: 20, zoom: 140, tip: 10, swing: 12),
                       SceneCamera(perspective: 45, depth: 300, roll: 8)] {
            let seen = Projection3D(camera: camera, canvas: Self.canvas)
            for z in [0.0, 63, -66] {
                for screen in [CGPoint(x: 0, y: 0), CGPoint(x: 960, y: 540), CGPoint(x: 1920, y: 1080), CGPoint(x: 1500, y: 120)] {
                    let point = try #require(seen.unproject(screen, atDepth: z), "\(camera) \(screen)")
                    #expect(abs(point.z - z) < 1e-6)
                    let back = try #require(seen.project(point))
                    #expect(hypot(back.x - screen.x, back.y - screen.y) < 1e-6, "\(camera) z \(z): \(screen) -> \(back)")
                }
            }
        }
    }

    @Test("A straight pan at the canvas's own distance still smears exactly as far as it went")
    func aStraightPanStillMatches() throws {
        let doc = Self.closePan(swingFrom: 0, swingTo: 0, depth: 0)
        let (real, smeared) = try Self.travel(doc, atMS: 16_400, screen: CGPoint(x: 960, y: 540))
        #expect(real > 1)
        #expect(abs(smeared - real) <= max(0.5, real * 0.1), "went \(real), smeared \(smeared)")
    }
}

