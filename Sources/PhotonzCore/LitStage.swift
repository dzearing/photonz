import CoreGraphics
import Foundation

// MARK: - A document stood up in a lit room
//
// How a document's pieces become a scene a real light can shine on
// (`SceneLight.real`, rendered by `LightTransport`). The set (whatever fills
// the frame at the bottom of the stack) is the back wall, seen whole by a
// camera square on to it. Every other piece is a card cut to its own picture,
// standing off the wall by its lift and shrunk toward the eye by exactly as
// much as standing forward grows it, so it lands on screen on the very frame
// it was laid out in. The scene light is placed in the room where its Angle
// and Altitude say, and the air between the wall and the eye carries its
// haze and dust.
//
// Pure: the pictures themselves are named, never held, and the renderer
// supplies them.

/// One piece of a document as the stage stands it up: the picture's name in
/// the render's set of pictures, where on the canvas that picture covers
/// (points, top-left origin), and how far in front of the set it stands
/// (points; the piece's own depth).
public struct LitStagePiece: Hashable, Sendable {
    public var name: String
    public var frame: CGRect
    public var lift: Double

    public init(name: String, frame: CGRect, lift: Double) {
        self.name = name
        self.frame = frame
        self.lift = lift
    }
}

public enum LitStage {
    /// How tall the wall the canvas is drawn on stands, in metres: a room's
    /// height, so a light a couple of metres off behaves like one in a room.
    public static let wallHeight = 3.0
    /// The camera's vertical field of view, in degrees.
    public static let fieldOfView = 34.0
    /// How far a piece of no depth of its own stands off the wall, as a
    /// share of the wall's height: far enough that its shadow is thrown
    /// clear of it and the beam behind it shows a gap.
    public static let standardLift = 0.07
    /// The nearest a piece stands to the wall, in metres, whatever its depth.
    public static let nearestLift = 0.02
    /// How much light the air catches per metre at full Haze. Light crosses
    /// the room twice (to the wall and back to the eye, nine metres or so),
    /// so this is thin: full haze still lets a third of the wall through.
    public static let hazeDensity = 0.13
    /// A card's thickness, in metres.
    public static let cardThickness = 0.004

    /// Metres per document point for a canvas.
    public static func metresPerPoint(_ canvas: CGSize) -> Double {
        wallHeight / Double(max(canvas.height, 1))
    }

    /// How far the camera stands from the wall so the wall fills the frame.
    public static func eyeDistance() -> Double {
        wallHeight / 2 / tan(fieldOfView * .pi / 360)
    }

    public static func camera() -> LitCamera {
        LitCamera(position: Vec3(0, 0, eyeDistance()), target: .zero, fieldOfView: fieldOfView)
    }

    /// The scene for a document: its canvas, its light (rendered as
    /// `light.real`, a spot where that is nil), the set's picture by name
    /// (nil for a bare wall), the pieces in front of it bottom first, and the
    /// moment drawn.
    public static func scene(canvas: CGSize, light: SceneLight, setPicture: String?,
                             setColorHex: String = "#2A2724", pieces: [LitStagePiece],
                             seconds: Double) -> LitScene {
        let light = light.bounded
        let unit = metresPerPoint(canvas)
        let width = Double(max(canvas.width, 1)) * unit
        let height = wallHeight
        let eye = eyeDistance()

        var solids: [LitSolid] = []
        solids.append(.box(size: Vec3(width, height, 0.1), at: Vec3(0, 0, -0.05),
                           material: LitMaterial(colorHex: setColorHex, roughness: 0.82, clearcoat: 0.05),
                           name: "Set", pictureName: setPicture))

        let standing = standardLift * height
        for piece in pieces {
            let frame = piece.frame.standardized
            guard frame.width > 0, frame.height > 0 else { continue }
            let lift = min(max(standing + (piece.lift.isFinite ? piece.lift : 0) * unit, nearestLift),
                           eye * 0.8)
            // Forward is bigger to the eye; shrink by as much so the piece
            // covers on screen exactly the frame it was laid out in.
            let shrink = (eye - lift) / eye
            let centre = Vec3((Double(frame.midX) - Double(canvas.width) / 2) * unit * shrink,
                              (Double(canvas.height) / 2 - Double(frame.midY)) * unit * shrink,
                              lift)
            solids.append(LitSolid(name: piece.name,
                                   shape: .cutout(width: Double(frame.width) * unit * shrink,
                                                  height: Double(frame.height) * unit * shrink),
                                   position: centre,
                                   material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.5, clearcoat: 0.2),
                                   pictureName: piece.name))
        }

        let room = LitBounds(min: Vec3(-width * 0.75, -height * 0.75, -0.02),
                             max: Vec3(width * 0.75, height * 0.75, eye * 0.92))
        return LitScene(camera: camera(), lights: [self.light(light, width: width, height: height)],
                        solids: solids,
                        air: LitAir(density: light.haze * LitStage.hazeDensity, forwardScatter: 0.45, colorHex: "#FFFFFF",
                                    dust: light.dust, wisps: 0.35, room: room),
                        lens: LitLens(bloom: 0.3, flare: 0.4, exposure: 0),
                        backgroundHex: "#000000", backgroundIntensity: 0,
                        ambient: 0.015 + 0.1 * (1 - light.strength),
                        seconds: seconds)
    }

    /// Which way the light is from the middle of the set: Angle round the
    /// picture (counter-clockwise from the right), Altitude up off it toward
    /// the eye.
    public static func direction(of light: SceneLight) -> Vec3 {
        let a = light.angle * .pi / 180, e = light.altitude * .pi / 180
        return Vec3(cos(a) * cos(e), sin(a) * cos(e), sin(e))
    }

    /// The scene light as a real light of its kind, placed in the room.
    static func light(_ light: SceneLight, width: Double, height: Double) -> LitLight {
        let toward = direction(of: light)
        let soft = light.softness
        // Strength is how bright the light is against the room.
        let power = 0.35 + 1.65 * light.strength
        let color = light.shaftColorHex
        switch light.real ?? .spot {
        case .spot:
            let reach = height * 1.5
            return .spot(at: toward * reach, aimedAt: Vec3(0, 0, 0), coneAngle: 34,
                         softEdge: 0.15 + 0.6 * soft, colorHex: color, intensity: 240 * power,
                         size: 0.03 + 0.45 * soft)
        case .omni:
            // A bare bulb hangs in the room, near enough that it may be in view.
            let reach = height * 0.6
            return .omni(at: toward * reach, colorHex: color, intensity: 26 * power, size: 0.03 + 0.3 * soft)
        case .sun:
            return .sun(from: toward * (height * 4), colorHex: color, intensity: 3.2 * power,
                        angularSize: 0.5 + 8 * soft)
        case .area:
            // Far enough off that the window itself is out of view: what
            // shows is the soft light it throws.
            let reach = height * 1.9
            return .area(at: toward * reach, aimedAt: .zero, size: 0.5 + 1.5 * soft, colorHex: color,
                         intensity: 150 * power)
        }
    }
}
