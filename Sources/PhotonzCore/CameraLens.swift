import CoreGraphics
import Foundation

// A real camera lens on the one camera (task
// a-real-camera-lens-focal-length-in-millimetres-a).
//
// The camera's angle of view is read and set as a focal length in millimetres
// on a full frame sensor, 24 mm tall, so a 14 mm is a wide angle and a 135 mm
// a telephoto. The canvas keeps filling the frame as the lens changes (the
// camera steps back for a long lens, the way a photographer keeps a subject
// framed), so a longer lens flattens the depth and a wider one stretches it.
//
// Depth of field is the thin lens: an aperture in f-stops, a distance held
// sharp in metres, and everything blurs by the circle of confusion a real
// lens of that focal length draws. Under a real light it is traced through
// the glass itself (`LightTransport`), the aperture's blades giving the
// bokeh its shape; unlit, it becomes the per layer blur the canvas already
// draws (`depthOfField(canvas:)`).
//
// The world's metres are the real light stage's: the canvas is a wall
// `LitStage.wallHeight` tall.

/// The glass on the camera: how wide it opens and how its opening is shaped.
/// The focal length is the camera's own angle of view (`SceneCamera
/// .focalLength`), so there is one number for it, not two.
public struct CameraLens: Hashable, Codable, Sendable {
    /// The aperture as an f-number: 1.4 is wide open and very soft behind,
    /// 16 nearly everything sharp. Nil is a pinhole: the lens sets the focal
    /// length and nothing blurs.
    public var aperture: Double?
    /// How far from the camera the plane held sharp stands, in metres. Nil is
    /// the canvas itself.
    public var focusDistance: Double?
    /// A piece the focus follows wherever it moves: its distance is read
    /// every frame and takes the place of `focusDistance`.
    public var follow: UUID?
    /// How many blades close the aperture: 0 is round, 5 to 9 give out of
    /// focus lights the polygon a real lens draws.
    public var blades: Int
    /// How much the opening is clipped toward the frame's edge, 0 to 1: the
    /// cat's eye bokeh of a fast lens wide open.
    public var catsEye: Double
    /// Barrel (negative) or pincushion (positive) bending of straight lines
    /// toward the edges, -1 to 1. Nought is none.
    public var distortion: Double
    /// A slight darkening toward the corners, 0 to 1.
    public var vignette: Double
    /// Tilt-shift: how far the plane held sharp is tipped, in degrees, about
    /// the frame's middle. Nought is square on, as an ordinary lens is.
    public var tilt: Double
    /// Which way it is tipped, in degrees on the screen: 0 tips it top to
    /// bottom (the miniature look of a scene from above), 90 side to side.
    public var tiltDirection: Double

    public init(aperture: Double? = nil, focusDistance: Double? = nil, follow: UUID? = nil, blades: Int = 0,
                catsEye: Double = 0, distortion: Double = 0, vignette: Double = 0, tilt: Double = 0,
                tiltDirection: Double = 0) {
        self.aperture = aperture
        self.focusDistance = focusDistance
        self.follow = follow
        self.blades = blades
        self.catsEye = catsEye
        self.distortion = distortion
        self.vignette = vignette
        self.tilt = tilt
        self.tiltDirection = tiltDirection
    }

    // MARK: Ranges

    /// A full frame sensor's height, in millimetres.
    public static let sensorHeight: Double = 24
    public static let focalLengths: ClosedRange<Double> = 12...200
    public static let apertures: ClosedRange<Double> = 1.2...22
    /// The nearest the lens focuses, in metres.
    public static let nearestFocus: Double = 0.1
    public static let farthestFocus: Double = 1000
    public static let bladeCounts: ClosedRange<Int> = 3...12
    public static let mostTilt: Double = 80

    /// The f-number a person gets when they first open the lens.
    public static let defaultAperture: Double = 2.8

    /// This lens with every value held to what glass can do.
    public var bounded: CameraLens {
        var lens = self
        lens.aperture = aperture.flatMap { $0.isFinite ? Self.clampAperture($0) : nil }
        lens.focusDistance = focusDistance.flatMap { $0.isFinite ? Self.clampFocus($0) : nil }
        lens.blades = blades <= 0 ? 0 : min(max(blades, Self.bladeCounts.lowerBound), Self.bladeCounts.upperBound)
        lens.catsEye = Self.unit(catsEye)
        lens.distortion = distortion.isFinite ? min(max(distortion, -1), 1) : 0
        lens.vignette = Self.unit(vignette)
        lens.tilt = tilt.isFinite ? min(max(tilt, -Self.mostTilt), Self.mostTilt) : 0
        lens.tiltDirection = tiltDirection.isFinite ? tiltDirection : 0
        return lens
    }

    public static func clampAperture(_ n: Double) -> Double { min(max(n, apertures.lowerBound), apertures.upperBound) }
    public static func clampFocus(_ m: Double) -> Double { min(max(m, nearestFocus), farthestFocus) }
    public static func clampFocalLength(_ mm: Double) -> Double {
        min(max(mm, focalLengths.lowerBound), focalLengths.upperBound)
    }
    private static func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    /// Whether anything blurs: a lens with an aperture.
    public var hasDepthOfField: Bool { aperture != nil }

    // MARK: Focal length and angle of view

    /// The vertical angle of view, in degrees, of a lens `mm` long on a full
    /// frame sensor.
    public static func angleOfView(focalLength mm: Double) -> Double {
        let f = clampFocalLength(mm.isFinite ? mm : 50)
        return 2 * atan(sensorHeight / 2 / f) * 180 / .pi
    }

    /// The focal length, in millimetres, whose vertical angle of view is
    /// `degrees`. A camera with no perspective is an infinitely long lens,
    /// held to the longest.
    public static func focalLength(angleOfView degrees: Double) -> Double {
        guard degrees.isFinite, degrees > 1e-6 else { return focalLengths.upperBound }
        return sensorHeight / 2 / tan(min(degrees, 179) * .pi / 360)
    }

    // MARK: The thin lens

    /// The diameter of the blur circle on the sensor, in millimetres, of a
    /// point `subject` metres from a lens `mm` long at f/`aperture` focused
    /// `focus` metres away: c = (f / N) * f * |S2 - S1| / (S2 * (S1 - f)).
    public static func blurCircle(focalLength mm: Double, aperture: Double, focus: Double, subject: Double) -> Double {
        let f = mm / 1000
        guard f > 0, aperture > 0, focus > f, subject > 0, focus.isFinite, subject.isFinite else { return 0 }
        let c = (f / aperture) * f * abs(subject - focus) / (subject * (focus - f))
        return c * 1000
    }

    /// The same circle across a picture `frameHeight` pixels tall, with the
    /// frame zoomed in `zoom` times (a crop magnifies its blur too).
    public static func blurDiameter(focalLength mm: Double, aperture: Double, focus: Double, subject: Double,
                                    frameHeight: Double, zoom: Double = 1) -> Double {
        blurCircle(focalLength: mm, aperture: aperture, focus: focus, subject: subject)
            / sensorHeight * frameHeight * max(zoom, 0)
    }

    /// The radius of the opening a traced camera, which sees through a
    /// pinhole and so has no focus breathing, needs for its blur to be the
    /// thin lens's to the pixel: the aperture's radius f / 2N, times
    /// S1 / (S1 - f).
    public static func tracedApertureRadius(focalLength mm: Double, aperture: Double, focus: Double) -> Double {
        let f = mm / 1000
        guard f > 0, aperture > 0, focus > f else { return 0 }
        return f / (2 * aperture) * focus / (focus - f)
    }

    /// The f-number that blurs a point `away` metres behind the plane held
    /// sharp (the softer side is in front, so behind is the one to reach) by
    /// `pixels` across a frame `frameHeight` tall: the widest of the range
    /// where even that cannot.
    public static func aperture(blurring pixels: Double, at away: Double, focalLength mm: Double, focus: Double,
                                frameHeight: Double, zoom: Double = 1) -> Double {
        let open = blurDiameter(focalLength: mm, aperture: 1, focus: focus, subject: focus + abs(away),
                                frameHeight: frameHeight, zoom: zoom)
        guard open > 0, pixels > 0 else { return apertures.upperBound }
        return clampAperture(open / pixels)
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey {
        case aperture, focusDistance, follow, blades, catsEye, distortion, vignette, tilt, tiltDirection
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(aperture, forKey: .aperture)
        try c.encodeIfPresent(focusDistance, forKey: .focusDistance)
        try c.encodeIfPresent(follow, forKey: .follow)
        if blades != 0 { try c.encode(blades, forKey: .blades) }
        if catsEye != 0 { try c.encode(catsEye, forKey: .catsEye) }
        if distortion != 0 { try c.encode(distortion, forKey: .distortion) }
        if vignette != 0 { try c.encode(vignette, forKey: .vignette) }
        if tilt != 0 { try c.encode(tilt, forKey: .tilt) }
        if tiltDirection != 0 { try c.encode(tiltDirection, forKey: .tiltDirection) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) throws -> Double {
            let v = try c.decodeIfPresent(Double.self, forKey: key) ?? 0
            return v.isFinite ? v : 0
        }
        aperture = try c.decodeIfPresent(Double.self, forKey: .aperture)
        focusDistance = try c.decodeIfPresent(Double.self, forKey: .focusDistance)
        follow = try c.decodeIfPresent(UUID.self, forKey: .follow)
        blades = try c.decodeIfPresent(Int.self, forKey: .blades) ?? 0
        catsEye = try number(.catsEye)
        distortion = try number(.distortion)
        vignette = try number(.vignette)
        tilt = try number(.tilt)
        tiltDirection = try number(.tiltDirection)
        self = bounded
    }
}

// MARK: - The camera wearing it

extension SceneCamera {

    /// The angle of view as a focal length in millimetres on a full frame
    /// sensor.
    public var focalLength: Double {
        CameraLens.focalLength(angleOfView: min(max(perspective, 0), SceneCamera.widestPerspective))
    }

    /// The f-number of the lens, nil where it is a pinhole.
    public var aperture: Double? { lens?.aperture }

    /// How far the camera stands from the canvas, in metres, along the way it
    /// looks: the canvas fills the frame at the angle of view (the real light
    /// stage's eye, `LitStage.camera(seenAs:)`), less any push in.
    public func canvasDistance(canvas: CGSize) -> Double {
        let unit = LitStage.metresPerPoint(canvas)
        let angle = min(max(perspective, 0.5), SceneCamera.widestPerspective) * .pi / 180
        let eye = LitStage.wallHeight / 2 / tan(angle / 2)
        let push = depth.isFinite ? depth * unit : 0
        return max(eye - push, eye * 0.02)
    }

    /// The distance held sharp, in metres from the camera: the lens's own,
    /// or the canvas where it has none.
    public func focusDistance(canvas: CGSize) -> Double {
        lens?.focusDistance ?? canvasDistance(canvas: canvas)
    }

    /// A depth toward the viewer, in document points, as a distance from the
    /// camera in metres.
    public func distance(ofDepth z: Double, canvas: CGSize) -> Double {
        canvasDistance(canvas: canvas) - z * LitStage.metresPerPoint(canvas)
    }

    /// A distance from the camera in metres as a depth toward the viewer, in
    /// document points.
    public func depth(ofDistance metres: Double, canvas: CGSize) -> Double {
        let unit = LitStage.metresPerPoint(canvas)
        guard unit > 0 else { return 0 }
        return (canvasDistance(canvas: canvas) - metres) / unit
    }

    /// The depth of field the canvas draws: the camera's own `focus`, or,
    /// with a lens open, the thin lens's blur near its focus as the
    /// per-layer blur the canvas knows (a disc's softness is about three
    /// tenths of its width as a gaussian). `followDepth` is the depth of the
    /// piece the focus follows, where it follows one.
    public func depthOfField(canvas: CGSize, followDepth: Double? = nil) -> CameraFocus? {
        guard let lens, let n = lens.aperture else { return focus.flatMap { $0.amount > 0 ? $0 : nil } }
        let unit = LitStage.metresPerPoint(canvas)
        let s1 = followDepth.map { distance(ofDepth: $0, canvas: canvas) } ?? focusDistance(canvas: canvas)
        let f = focalLength
        guard unit > 0, s1 > f / 1000 else { return nil }
        // The circle's width per point of depth, at the focus, in points.
        let perMetre = CameraLens.blurCircle(focalLength: f, aperture: n, focus: s1, subject: s1 + 1)
            * (s1 + 1) / s1 / CameraLens.sensorHeight * Double(canvas.height) * max(zoom, SceneCamera.narrowestZoom) / 100
        let amount = perMetre * unit * Self.discSoftness * 100
        return CameraFocus(depth: depth(ofDistance: s1, canvas: canvas), amount: amount)
    }

    /// A blur disc's width as a gaussian's radius: about three tenths.
    public static let discSoftness = 0.3

    /// The camera with its lens changed by `change`, a lens made where it had
    /// none.
    public func withLens(_ change: (inout CameraLens) -> Void) -> SceneCamera {
        var moved = self
        var lens = self.lens ?? CameraLens()
        change(&lens)
        moved.lens = lens.bounded
        return moved
    }
}
