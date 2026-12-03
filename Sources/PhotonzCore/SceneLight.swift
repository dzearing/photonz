import CoreGraphics
import Foundation

// MARK: - One light for the whole scene

/// The one light a document's pieces are lit by, a setting of the frame like
/// the camera (`SceneCamera`): never a style on a layer.
///
/// Every piece casts its shadow from it onto whatever is behind it, and the
/// shadow is decided by how far the piece is from what it lands on (`cast`):
/// a piece lifted further throws a shadow further off, softer and lighter,
/// and one that nearly touches gets a tight dark contact shadow as well. Two
/// pieces at the same depth throw nothing on each other, the way two cards
/// lying on a table do not.
///
/// Its two angles are Photoshop's Global Light: Angle is where the light
/// comes from around the picture (120, its default, is the top left), and
/// Altitude how high it stands over it (90 is straight overhead, which throws
/// every shadow straight under its piece).
///
/// Nil on a document is no light, which is every document written before the
/// light existed, drawn exactly as it was.
public struct SceneLight: Hashable, Codable, Sendable {
    /// Where the light comes from, in degrees counter-clockwise from the
    /// right of the picture: 90 is the top, 180 the left.
    public var angle: Double
    /// How high the light stands over the picture, in degrees: 90 is
    /// overhead, lower throws longer shadows.
    public var altitude: Double
    /// How big the light is, from 0 (a point: crisp shadows) to 1 (a wide
    /// soft box: shadows that fade out over their own length).
    public var softness: Double
    /// How dark its shadows are, 0 to 1. Nought casts none.
    public var strength: Double
    /// The colour shadows are tinted, #RRGGBB.
    public var shadowColorHex: String

    public static let standard = SceneLight()
    public static let lowestAltitude: Double = 10

    public init(angle: Double = 120, altitude: Double = 60, softness: Double = 0.5,
                strength: Double = 0.5, shadowColorHex: String = "#000000") {
        self.angle = angle
        self.altitude = altitude
        self.softness = softness
        self.strength = strength
        self.shadowColorHex = shadowColorHex
    }

    /// This light with every value held to its range: the angle brought
    /// round into 0 to 360, the rest clamped.
    public var bounded: SceneLight {
        var light = self
        let turned = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : 120
        light.angle = turned < 0 ? turned + 360 : turned
        light.altitude = altitude.isFinite ? min(max(altitude, Self.lowestAltitude), 90) : 60
        light.softness = softness.isFinite ? min(max(softness, 0), 1) : 0.5
        light.strength = strength.isFinite ? min(max(strength, 0), 1) : 0.5
        return light
    }

    // MARK: What a piece casts

    /// One shadow a piece throws onto what is behind it: how far it falls
    /// (document space, y down), how soft (a Gaussian sigma) and how dark.
    public struct Shadow: Hashable, Sendable {
        public var offset: CGSize
        public var blur: Double
        public var opacity: Double
    }

    /// How far within which two pieces count as nearly touching, in points.
    static let contactReach: Double = 48
    /// The gap, in points, over which a cast shadow fades to half its
    /// darkness: spread over more, it is lighter.
    static let fadeGap: Double = 250

    /// The shadows a piece `gap` points in front of what it lands on throws:
    /// a contact shadow while the two nearly touch, then the cast shadow.
    /// Empty where it is not in front, or the light casts nothing. `unit` is
    /// how many drawn pixels a document point is, so a picture drawn bigger
    /// throws the same shadow bigger.
    public func cast(gap: Double, unit: Double = 1) -> [Shadow] {
        let light = bounded
        guard gap.isFinite, unit.isFinite, unit > 0, gap > 0.5 * unit, light.strength > 0 else { return [] }
        let points = gap / unit
        let radians = light.angle * .pi / 180
        // Away from the light, in the picture's y-down space.
        let away = CGVector(dx: -cos(radians), dy: sin(radians))
        let tilt = light.altitude >= 90 ? 0 : 1 / tan(light.altitude * .pi / 180)
        let reach = gap * tilt
        var shadows: [Shadow] = []
        if points < Self.contactReach {
            let closeness = 1 - points / Self.contactReach
            shadows.append(Shadow(offset: CGSize(width: away.dx * reach * 0.15, height: away.dy * reach * 0.15),
                                  blur: 0.5 * unit + gap * 0.12,
                                  opacity: light.strength * closeness))
        }
        shadows.append(Shadow(offset: CGSize(width: away.dx * reach, height: away.dy * reach),
                              blur: unit + gap * (0.05 + light.softness * 0.3),
                              opacity: light.strength * 0.7 / (1 + points / Self.fadeGap)))
        return shadows
    }

    // MARK: Codable: every key optional

    private enum CodingKeys: String, CodingKey {
        case angle, altitude, softness, strength, shadowColorHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = SceneLight()
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? standard.angle
        altitude = try c.decodeIfPresent(Double.self, forKey: .altitude) ?? standard.altitude
        softness = try c.decodeIfPresent(Double.self, forKey: .softness) ?? standard.softness
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? standard.strength
        shadowColorHex = try c.decodeIfPresent(String.self, forKey: .shadowColorHex) ?? standard.shadowColorHex
    }
}

// MARK: - Editing

extension PhotonzDocument {
    /// One of the light's values set, held to its range, switching the
    /// standard light on first where there was none.
    public mutating func setLightValue(_ value: WritableKeyPath<SceneLight, Double>, _ number: Double) {
        guard number.isFinite else { return }
        var light = self.light ?? .standard
        light[keyPath: value] = number
        self.light = light.bounded
    }

    /// The light's shadow colour, #RRGGBB.
    public mutating func setLightShadowColor(_ hex: String) {
        var light = self.light ?? .standard
        light.shadowColorHex = hex.uppercased()
        self.light = light
    }

    /// The standard light switched on, or the light taken away.
    public mutating func turnLight(on: Bool) {
        if on {
            if light == nil { light = .standard }
        } else {
            light = nil
        }
    }
}

extension PhotonzDocument {
    /// Depth of field on the camera: the depth that stays sharp and how much
    /// everything blurs per hundred points away from it. Either left nil
    /// stays; a blur of nought takes depth of field away.
    public mutating func setCameraFocus(depth: Double?, blur: Double?) {
        var camera = self.camera ?? .default
        var focus = camera.focus ?? CameraFocus()
        if let depth, depth.isFinite { focus.depth = depth }
        if let blur, blur.isFinite { focus.amount = max(blur, 0) }
        camera.focus = focus.amount > 0 ? focus : nil
        self.camera = camera == .default ? nil : camera
    }
}
