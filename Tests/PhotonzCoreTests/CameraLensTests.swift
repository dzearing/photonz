import CoreGraphics
import Foundation
import PhotonzCore
import Testing

@Suite("A real camera lens: millimetres, f-stops and metres")
struct CameraLensTests {
    let canvas = CGSize(width: 1920, height: 1080)

    @Test("Focal length is the angle of view on a full frame sensor, 24 mm tall")
    func focalLengthMapsToAngleOfView() {
        #expect(abs(CameraLens.angleOfView(focalLength: 35) - 37.849) < 0.01)
        #expect(abs(CameraLens.angleOfView(focalLength: 85) - 16.07) < 0.01)
        #expect(abs(CameraLens.focalLength(angleOfView: 37.849) - 35) < 0.01)
        // The default 45 degrees is a 29 mm.
        #expect(abs(SceneCamera.default.focalLength - 28.97) < 0.05)
        // Held to what glass can be.
        #expect(abs(CameraLens.angleOfView(focalLength: 5) - CameraLens.angleOfView(focalLength: 12)) < 1e-9)
        #expect(abs(CameraLens.angleOfView(focalLength: 900) - CameraLens.angleOfView(focalLength: 200)) < 1e-9)
    }

    @Test("Setting a focal length sets the angle of view and opens a lens with nothing blurred")
    func settingFocalLength() {
        let camera = SceneCamera.default.applying(.number(85), for: .cameraFocalLength)
        #expect(abs(camera.perspective - 16.07) < 0.01)
        #expect(abs(camera.focalLength - 85) < 1e-6)
        #expect(camera.lens != nil)
        #expect(camera.lens?.aperture == nil)
        #expect(camera.current(.cameraFocalLength) == .number(camera.focalLength))
    }

    @Test("The thin lens's blur circle, worked by hand")
    func thinLensCircle() {
        // 50 mm f/2 focused at 2 m, a point at 5 m: (25 mm)(50 mm)(3 m) / (5 m * 1.95 m).
        let c = CameraLens.blurCircle(focalLength: 50, aperture: 2, focus: 2, subject: 5)
        #expect(abs(c - 0.38462) < 1e-4)
        // Across a 1080 picture: the circle over the sensor's 24 mm.
        let px = CameraLens.blurDiameter(focalLength: 50, aperture: 2, focus: 2, subject: 5, frameHeight: 1080)
        #expect(abs(px - 0.38462 / 24 * 1080) < 0.01)
        // In focus is sharp; stopped down twice as far is half as soft.
        #expect(CameraLens.blurCircle(focalLength: 50, aperture: 2, focus: 2, subject: 2) == 0)
        let half = CameraLens.blurCircle(focalLength: 50, aperture: 4, focus: 2, subject: 5)
        #expect(abs(half - c / 2) < 1e-9)
    }

    @Test("A traced pinhole with the right opening blurs as the thin lens does")
    func tracedRadiusMatchesThinLens() {
        // The pinhole's disc: 2R |1/S1 - 1/S2| over the frame's 2 tan(half).
        for mm in [35.0, 85, 135] {
            let s1 = 4.0, s2 = 7.0, n = 2.0, h = 1080.0
            let r = CameraLens.tracedApertureRadius(focalLength: mm, aperture: n, focus: s1)
            let tanHalf = CameraLens.sensorHeight / 2 / mm
            let traced = 2 * r * abs(1 / s1 - 1 / s2) / (2 * tanHalf) * h
            let thin = CameraLens.blurDiameter(focalLength: mm, aperture: n, focus: s1, subject: s2, frameHeight: h)
            #expect(abs(traced - thin) / thin < 1e-9)
        }
    }

    @Test("The camera stands where the canvas fills its view, in the real light stage's metres")
    func canvasDistance() {
        // A 35 mm: 3 m of wall over 24 mm of sensor at 35 mm is 4.375 m.
        let camera = SceneCamera.default.applying(.number(35), for: .cameraFocalLength)
        #expect(abs(camera.canvasDistance(canvas: canvas) - 4.375) < 1e-6)
        // A push of half the canvas's height brings it 1.5 m nearer.
        var pushed = camera
        pushed.depth = 540
        #expect(abs(pushed.canvasDistance(canvas: canvas) - 2.875) < 1e-6)
        // A depth and a distance are one another read two ways.
        #expect(abs(camera.depth(ofDistance: camera.distance(ofDepth: 200, canvas: canvas), canvas: canvas) - 200) < 1e-9)
        #expect(abs(camera.distance(ofDepth: 360, canvas: canvas) - 3.375) < 1e-9)
    }

    @Test("Aperture and focus distance key on the camera; nought is a pinhole and the canvas")
    func apertureAndFocusDistance() {
        var camera = SceneCamera.default.applying(.number(2.8), for: .cameraAperture)
        #expect(camera.aperture == 2.8)
        camera = camera.applying(.number(0.5), for: .cameraAperture)
        #expect(camera.aperture == 1.2)
        camera = camera.applying(.number(3), for: .cameraFocusDistance)
        #expect(camera.lens?.focusDistance == 3)
        #expect(camera.focusDistance(canvas: canvas) == 3)
        camera = camera.applying(.number(0), for: .cameraFocusDistance)
        #expect(camera.lens?.focusDistance == nil)
        #expect(camera.focusDistance(canvas: canvas) == camera.canvasDistance(canvas: canvas))
        camera = camera.applying(.number(0), for: .cameraAperture)
        #expect(camera.aperture == nil)
    }

    @Test("Keyed in millimetres, a focal length travels straight in millimetres")
    func focalLengthKeysInMillimetres() {
        var camera = SceneCamera.default
        camera.motions = [
            LayerMotion(property: .cameraFocalLength, from: .number(24), to: .number(96),
                        timing: MotionTiming(startMS: 0, durationMS: 1000), curve: .linear, repeats: .once),
        ]
        let middle = camera.shown(atMS: 500, cycleMS: 1000)
        #expect(abs(middle.focalLength - 60) < 0.01)
    }

    @Test("Unlit, an open lens is the canvas's depth of field near its focus")
    func unlitDepthOfField() throws {
        var camera = SceneCamera.default.applying(.number(85), for: .cameraFocalLength)
        #expect(camera.depthOfField(canvas: canvas) == nil)
        camera = camera.applying(.number(2), for: .cameraAperture)
        let d = camera.canvasDistance(canvas: canvas)
        camera = camera.applying(.number(d - 1), for: .cameraFocusDistance)
        let focus = try #require(camera.depthOfField(canvas: canvas))
        // One metre in front of the canvas is 360 points at 3 m a 1080 canvas.
        #expect(abs(focus.depth - 360) < 1e-6)
        // Near the focus the blur is the thin lens's disc as a gaussian.
        let s1 = d - 1
        let tenPoints = 10 * LitStage.metresPerPoint(canvas)
        let disc = CameraLens.blurDiameter(focalLength: 85, aperture: 2, focus: s1, subject: s1 + tenPoints,
                                           frameHeight: 1080)
        let radius = focus.blurRadius(atDepth: 350)
        #expect(abs(radius - disc * SceneCamera.discSoftness) / radius < 0.01)
        // A camera with an old focus and no lens keeps it.
        var old = SceneCamera.default
        old.focus = CameraFocus(depth: 40, amount: 4)
        #expect(old.depthOfField(canvas: canvas) == old.focus)
        // A followed piece's depth takes the focus's place.
        #expect(abs((camera.depthOfField(canvas: canvas, followDepth: 120)?.depth ?? 0) - 120) < 1e-6)
    }

    @Test("Focus on this: the aperture that blurs half a metre behind by a set number of pixels")
    func apertureForEmphasis() {
        let n = CameraLens.aperture(blurring: 8, at: 0.5, focalLength: 85, focus: 1.5, frameHeight: 1080)
        let behind = CameraLens.blurDiameter(focalLength: 85, aperture: n, focus: 1.5, subject: 2, frameHeight: 1080)
        let front = CameraLens.blurDiameter(focalLength: 85, aperture: n, focus: 1.5, subject: 1, frameHeight: 1080)
        #expect(abs(behind - 8) < 1e-6)
        #expect(front > 8)
        // A wide shot far off cannot, and gets the widest the lens opens.
        #expect(CameraLens.aperture(blurring: 8, at: 0.5, focalLength: 24, focus: 10, frameHeight: 1080) == 1.2)
    }

    @Test("A lens survives a round trip, and a camera written before lenses reads none")
    func coding() throws {
        let id = UUID()
        let camera = SceneCamera.default.withLens {
            $0.aperture = 1.8
            $0.focusDistance = 2.5
            $0.blades = 7
            $0.catsEye = 0.4
            $0.distortion = -0.2
            $0.follow = id
        }
        let data = try JSONEncoder().encode(camera)
        let back = try JSONDecoder().decode(SceneCamera.self, from: data)
        #expect(back == camera)
        let old = try JSONDecoder().decode(SceneCamera.self, from: Data(#"{"perspective":45}"#.utf8))
        #expect(old.lens == nil)
        // Nonsense is held to glass.
        let wild = try JSONDecoder().decode(CameraLens.self, from: Data(#"{"aperture":0.1,"blades":40,"catsEye":3}"#.utf8))
        #expect(wild.aperture == 1.2)
        #expect(wild.blades == 12)
        #expect(wild.catsEye == 1)
    }
}
