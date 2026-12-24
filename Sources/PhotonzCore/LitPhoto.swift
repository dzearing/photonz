import Foundation

// MARK: - A camera that exposes and balances like a real one

/// How the camera takes the picture of a daylit scene: how much light it
/// lets in, what it takes white to be, and how it draws bright and dark.
/// The scene's light is in real units (`SkyModel`), so a room at noon and
/// the same room by one lamp are thousands of times apart, and the camera is
/// what brings both to a picture.
public struct LitPhoto: Hashable, Codable, Sendable {
    public enum Look: String, Codable, Sendable, CaseIterable {
        /// Colours as they are, bright ones held in at the very top.
        case neutral
        /// Film's long shoulder: highlights roll off and pale as they go.
        case filmic

        public var title: String { self == .neutral ? "Neutral" : "Filmic" }
    }

    /// The exposure set by hand, as photographers count it (EV at ISO 100:
    /// 15 is full sun, 8 a bright room, 5 a lamp-lit one), or nil for the
    /// camera to meter each picture itself.
    public var ev: Double?
    /// Brighter or darker than that, in stops.
    public var stops: Double
    /// What the camera takes as white, in kelvins, or nil for it to judge.
    public var kelvin: Double?
    public var look: Look

    public init(ev: Double? = nil, stops: Double = 0, kelvin: Double? = nil, look: Look = .filmic) {
        self.ev = ev
        self.stops = stops
        self.kelvin = kelvin
        self.look = look
    }

    public static let standard = LitPhoto()
    public static let evRange: ClosedRange<Double> = -6...20
    public static let stopsRange: ClosedRange<Double> = -4...4
    public static let kelvinRange: ClosedRange<Double> = 2000...12_000

    public var bounded: LitPhoto {
        var p = self
        p.ev = ev.flatMap { $0.isFinite ? min(max($0, Self.evRange.lowerBound), Self.evRange.upperBound) : nil }
        p.stops = stops.isFinite ? min(max(stops, Self.stopsRange.lowerBound), Self.stopsRange.upperBound) : 0
        p.kelvin = kelvin.flatMap { $0.isFinite ? min(max($0, Self.kelvinRange.lowerBound), Self.kelvinRange.upperBound) : nil }
        return p
    }

    // MARK: Exposure

    /// What the light is multiplied by at an EV, for a scene in thousands
    /// of candela a square metre: the standard saturation speed, where 1 is
    /// as bright as the picture holds.
    public static func scale(ev: Double) -> Double { 1000 / (1.2 * pow(2, ev)) }
    public static func ev(scale: Double) -> Double { log2(1000 / (1.2 * max(scale, 1e-12))) }

    /// The scale a meter reading asks for: a middling tone put a little
    /// over middle grey by day, and a little under it the darker the place is, as eyes
    /// and photographers both leave a night looking like night. Below about a
    /// candela a square metre (a room with every lamp off) it holds back
    /// further, up to 2.2 stops, so moonlight is not lifted to noon.
    public static func scale(metered luminance: Double) -> Double {
        let l = max(luminance, 1e-7)
        let dim = max(min(0.9 * log10(l / 0.001), 0), -2.2)
        let under = min(0.22 * log10(l / 1.5), 0) + dim
        return 0.26 * pow(2, under) / l
    }

    // MARK: White

    /// The colour of a glowing black body at `kelvin`, linear red, green and
    /// blue with a brightness of 1 (the CIE daylight and Planckian fits of
    /// Kim and others, 2002), white at 6500.
    public static func white(kelvin: Double) -> Vec3 {
        let t = min(max(kelvin, 1667), 25_000)
        let a = 1e9 / (t * t * t), b = 1e6 / (t * t), c = 1e3 / t
        let x = t < 4000 ? -0.266_123_9 * a - 0.234_358_9 * b + 0.877_695_6 * c + 0.179_91
            : -3.025_846_9 * a + 2.107_037_9 * b + 0.222_634_7 * c + 0.240_39
        let y: Double
        if t < 2222 {
            y = -1.106_381_4 * x * x * x - 1.348_110_2 * x * x + 2.185_558_32 * x - 0.202_196_83
        } else if t < 4000 {
            y = -0.954_947_6 * x * x * x - 1.374_185_93 * x * x + 2.091_370_15 * x - 0.167_488_67
        } else {
            y = 3.081_758 * x * x * x - 5.873_386_7 * x * x + 3.751_129_97 * x - 0.370_014_83
        }
        let X = x / y, Z = (1 - x - y) / y
        let rgb = Vec3(3.2406 * X - 1.5372 - 0.4986 * Z, -0.9689 * X + 1.8758 + 0.0415 * Z,
                       0.0557 * X - 0.2040 + 1.0570 * Z)
        return Vec3(max(rgb.x, 0.002), max(rgb.y, 0.002), max(rgb.z, 0.002))
    }

    /// How warm light of this colour is, in kelvins: the black body whose
    /// red to blue is nearest.
    public static func kelvin(of rgb: Vec3) -> Double {
        guard rgb.x > 0, rgb.z > 0 else { return rgb.x > rgb.z ? 2000 : 12_000 }
        let want = log(rgb.x / rgb.z)
        // In mireds, where equal steps look equal.
        var lo = 1e6 / 12_000, hi = 1e6 / 1700
        for _ in 0..<30 {
            let mid = (lo + hi) / 2, w = white(kelvin: 1e6 / mid)
            if log(w.x / w.z) < want { lo = mid } else { hi = mid }
        }
        return 1e6 / ((lo + hi) / 2)
    }

    /// What a camera left to judge takes as white when the light in front of
    /// it is this warm: part of the way there, and further the warmer the
    /// light is, as photographers do, so a room by lamplight is warm and not
    /// orange while a low sun stays golden and dusk blue.
    public static func judged(kelvin: Double) -> Double {
        let seen = 1e6 / min(max(kelvin, 2400), 9000), day = 1e6 / 5600
        let warm = min(max((seen - 222) / 150, 0), 1)
        return 1e6 / (day + (seen - day) * (0.6 + 0.22 * warm))
    }

    /// The colour a camera left to judge takes as white for light of colour
    /// `seen`: part of the way there from warm to cool, and nearly all of
    /// the way from green to pink, where no real light is meant to look it.
    public static func judged(white seen: Vec3) -> Vec3 {
        guard seen.x > 0, seen.y > 0, seen.z > 0 else { return white(kelvin: 5600) }
        let warm = kelvin(of: seen), on = white(kelvin: warm), to = white(kelvin: judged(kelvin: warm))
        // How green it is over a glowing body as warm, the brightness kept.
        let green = (seen.y / (seen.x * seen.z).squareRoot()) / (on.y / (on.x * on.z).squareRoot())
        let off = pow(min(max(green, 0.7), 1.4), 0.85 * 2 / 3)
        let side = 1 / off.squareRoot()
        return Vec3(to.x * side, to.y * off, to.z * side)
    }

    /// What red, green and blue are multiplied by for light of `kelvin` to
    /// come out white, keeping brightness (by Bradford's cone responses,
    /// close to it on the diagonal of linear colour).
    public static func balance(kelvin: Double) -> Vec3 {
        let w = white(kelvin: kelvin)
        return Vec3(1 / w.x, 1 / w.y, 1 / w.z)
    }

    private enum CodingKeys: String, CodingKey { case ev, stops, kelvin, look }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ev = try c.decodeIfPresent(Double.self, forKey: .ev)
        stops = try c.decodeIfPresent(Double.self, forKey: .stops) ?? 0
        kelvin = try c.decodeIfPresent(Double.self, forKey: .kelvin)
        look = ((try? c.decodeIfPresent(Look.self, forKey: .look)) ?? nil) ?? .filmic
    }
}

// MARK: - Light in real units

extension LitLight {
    /// Brightness as `SkyModel` counts it, in thousands, from a lamp's
    /// lumens and warmth.
    private static func paint(kelvin: Double, candela: Double) -> (hex: String, intensity: Double) {
        let w = LitPhoto.white(kelvin: kelvin)
        let most = max(w.x, max(w.y, w.z))
        return (LitColor.hex(LitColor.encoded(w * (1 / most))), candela / 1000 * most)
    }

    /// A bulb giving `lumens` every way.
    public static func bulb(at position: Vec3, lumens: Double, kelvin: Double, size: Double = 0.06) -> LitLight {
        let p = paint(kelvin: kelvin, candela: max(lumens, 0) / (4 * .pi))
        return .omni(at: position, colorHex: p.hex, intensity: p.intensity, size: size)
    }

    /// A reflector lamp giving `lumens` in a cone.
    public static func beam(at position: Vec3, toward target: Vec3, lumens: Double, kelvin: Double, cone: Double,
                            softEdge: Double = 0.6, size: Double = 0.08) -> LitLight {
        // The cone's soft edge eases by the cosine, evenly about its middle,
        // so it holds just half the light it would whole.
        let outer = min(max(cone, 1), 170) / 2, inner = outer * (1 - min(max(softEdge, 0), 1))
        let cosOuter = cos(outer * .pi / 180), cosInner = cos(inner * .pi / 180)
        let solid = 2 * .pi * ((1 - cosInner) + (cosInner - cosOuter) / 2)
        let p = paint(kelvin: kelvin, candela: max(lumens, 0) / max(solid, 1e-3))
        return .spot(at: position, aimedAt: target, coneAngle: cone, softEdge: softEdge, colorHex: p.hex,
                     intensity: p.intensity, size: size)
    }

    /// The sun or the moon, as strong as `light` (thousands of lux) square on.
    public static func disc(toward: Vec3, light: Vec3, radius: Double) -> LitLight? {
        let most = max(light.x, max(light.y, light.z))
        guard most > 0, most.isFinite else { return nil }
        return .sun(from: toward * 100, colorHex: LitColor.hex(LitColor.encoded(light * (1 / most))), intensity: most,
                    angularSize: radius * 2)
    }
}
