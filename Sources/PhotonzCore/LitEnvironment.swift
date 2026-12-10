import Foundation

// MARK: - The light all round a scene

/// The light that reaches a real-light scene from every way at once: a
/// photographer's studio with its soft boxes, an overcast or a sunset sky, a
/// dark room lit through one window, or the person's own HDR or EXR picture
/// of a place. It lights every surface from all round, shows in every
/// reflection, and leaves soft shadows wherever two things meet, because the
/// renderer traces it like any light (`LightTransport`).
///
/// The built-in ones are made from a handful of numbers here, never stored:
/// a soft box is a rectangle of sky at an angle and a brightness, a sky a
/// formula. `radiance(toward:)` is the whole of what they are.
public struct LitEnvironment: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A studio: a dim cyc with soft boxes overhead, a key, a fill and
        /// a kicker behind.
        case studio
        /// An even grey sky, three times as bright overhead as at the
        /// horizon (the standard overcast sky), over a dull ground.
        case overcast
        /// A low warm sun and its glow, a blue sky above, a dark ground.
        case sunset
        /// A dark room lit through one tall window.
        case windowRoom
        /// The person's own HDR or EXR picture of a place, wrapped round.
        case picture

        /// The built-in ones, made here from numbers.
        public static let procedural: [Kind] = [.studio, .overcast, .sunset, .windowRoom]

        /// The name a person sees.
        public var title: String {
            switch self {
            case .studio: "Studio"
            case .overcast: "Overcast sky"
            case .sunset: "Sunset"
            case .windowRoom: "Room with a window"
            case .picture: "Your own picture"
            }
        }

        /// The word set_light and read_document use.
        public var agentWord: String {
            switch self {
            case .windowRoom: "window room"
            default: rawValue
            }
        }

        /// A kind by its name as an agent or a person might write it.
        public init?(named name: String) {
            let key = name.lowercased().filter { $0.isLetter }
            switch key {
            case "studio", "softbox", "softboxes", "cyc": self = .studio
            case "overcast", "overcastsky", "cloudy", "sky": self = .overcast
            case "sunset", "sunsetsky", "dusk", "goldenhour": self = .sunset
            case "windowroom", "roomwithawindow", "darkroom", "window", "room": self = .windowRoom
            case "picture", "yourownpicture", "hdr", "exr", "file", "hdri": self = .picture
            default: return nil
            }
        }
    }

    public var kind: Kind
    /// How bright the whole dome is: 1 as made, 0 none.
    public var intensity: Double
    /// How far the dome is turned round the vertical, in degrees: what was
    /// ahead of the camera moves round to its right at 90.
    public var turn: Double
    /// For `.picture`, the HDR or EXR file on disk.
    public var picturePath: String?

    public static let mostIntensity: Double = 8

    public init(_ kind: Kind, intensity: Double = 1, turn: Double = 0, picturePath: String? = nil) {
        self.kind = kind
        self.intensity = intensity
        self.turn = turn
        self.picturePath = picturePath
    }

    /// Made here from numbers (everything but a picture).
    public var isProcedural: Bool { kind != .picture }

    /// The numbers held to their ranges: the turn brought round into 0 to
    /// 360, the brightness to 0 to `mostIntensity`.
    public var bounded: LitEnvironment {
        var env = self
        env.intensity = intensity.isFinite ? min(max(intensity, 0), Self.mostIntensity) : 1
        let t = turn.isFinite ? turn.truncatingRemainder(dividingBy: 360) : 0
        env.turn = t < 0 ? t + 360 : t
        return env
    }

    // MARK: The map

    /// Where a direction lands on the dome's map, 0 to 1 each way: across
    /// is round the vertical (the far wall, straight ahead of a camera on
    /// the +z side looking in, is the middle), down is from straight up (0)
    /// to straight down (1).
    public static func mapPosition(of d: Vec3) -> (u: Double, v: Double) {
        let n = d.normalized
        var u = atan2(n.x, -n.z) / (2 * .pi) + 0.5
        if u >= 1 { u -= 1 }
        if u < 0 { u += 1 }
        let v = acos(min(max(n.y, -1), 1)) / .pi
        return (u, v)
    }

    /// The direction at a place on the map (`mapPosition(of:)` undone).
    public static func direction(u: Double, v: Double) -> Vec3 {
        let theta = v * .pi, phi = (u - 0.5) * 2 * .pi
        return Vec3(sin(theta) * sin(phi), cos(theta), -sin(theta) * cos(phi))
    }

    // MARK: The light

    /// The light arriving from direction `d` (toward the dome, from the
    /// scene), as linear red, green and blue. Zero for a picture, which the
    /// renderer reads itself.
    public func radiance(toward d: Vec3) -> Vec3 {
        let env = bounded
        guard env.isProcedural, env.intensity > 0 else { return .zero }
        // The dome turned: what it shows toward d is what the unturned one
        // shows toward d turned back.
        let r = env.turn * .pi / 180
        let n = d.normalized
        let back = Vec3(n.x * cos(r) - n.z * sin(r), n.y, n.x * sin(r) + n.z * cos(r))
        let c: Vec3
        switch env.kind {
        case .studio: c = Self.studio(back)
        case .overcast: c = Self.overcast(back)
        case .sunset: c = Self.sunset(back)
        case .windowRoom: c = Self.windowRoom(back)
        case .picture: c = .zero
        }
        return c * env.intensity
    }

    /// A direction from a compass bearing round the vertical (0 the far
    /// wall, 90 the right, 180 toward the camera, 270 the left) and a
    /// height above the horizon, both in degrees.
    static func bearing(_ azimuth: Double, _ elevation: Double) -> Vec3 {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        return Vec3(cos(e) * sin(a), sin(e), -cos(e) * cos(a))
    }

    static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A rectangle of light on the dome: centred on a bearing, `halfWide`
    /// and `halfTall` degrees from its middle to its edges, its edge
    /// feathered over `feather` degrees, and its diffusion a little brighter
    /// in the middle than at the edge, the way a soft box's cloth is.
    /// 0 outside, about 1 in its middle.
    static func panel(_ d: Vec3, azimuth: Double, elevation: Double, halfWide: Double, halfTall: Double,
                      feather: Double = 1.2) -> Double {
        let c = bearing(azimuth, elevation)
        let facing = d.dot(c)
        guard facing > 0 else { return 0 }
        // The panel's own across and up, square to where it is.
        var right = Vec3(0, 1, 0).cross(c).normalized
        if right == .zero { right = Vec3(1, 0, 0) }
        let up = c.cross(right).normalized
        let across = abs(atan2(d.dot(right), facing)) * 180 / .pi
        let tall = abs(atan2(d.dot(up), facing)) * 180 / .pi
        let inside = (1 - smooth(halfWide - feather, halfWide + feather, across))
            * (1 - smooth(halfTall - feather, halfTall + feather, tall))
        guard inside > 0 else { return 0 }
        let fall = 1 - 0.18 * (across / max(halfWide, 1e-3)) * (across / max(halfWide, 1e-3))
            - 0.12 * (tall / max(halfTall, 1e-3)) * (tall / max(halfTall, 1e-3))
        return inside * max(fall, 0.6)
    }

    /// A photographer's studio: a dim cyc that brightens toward a pale
    /// floor, a big soft box overhead, a tall key strip at the front left, a
    /// weaker fill at the front right and a kicker strip behind on the right.
    static func studio(_ d: Vec3) -> Vec3 {
        let up = d.y
        // The cyc: dim grey walls, a little lighter low down where the
        // floor's bounce reaches; the floor itself a pale lit grey.
        let wall = 0.05 + 0.035 * (1 - abs(up))
        let floor = 0.09
        let base = up >= 0 ? wall : wall + (floor - wall) * smooth(0, 0.15, -up)
        var c = Vec3(1.0, 0.98, 0.95) * base
        let white = Vec3(1.0, 0.985, 0.96)
        c = c + white * (3.2 * panel(d, azimuth: 175, elevation: 68, halfWide: 24, halfTall: 13, feather: 1.5))
        c = c + white * (5.0 * panel(d, azimuth: 235, elevation: 24, halfWide: 8, halfTall: 21))
        c = c + white * (1.6 * panel(d, azimuth: 118, elevation: 16, halfWide: 13, halfTall: 15))
        c = c + white * (3.4 * panel(d, azimuth: 35, elevation: 18, halfWide: 4.5, halfTall: 19))
        return c
    }

    /// The standard overcast sky (brightness 1 + 2 cos of the angle from
    /// the zenith, over 3) over a dull green-grey ground.
    static func overcast(_ d: Vec3) -> Vec3 {
        let zenith = 1.05
        let skyTint = Vec3(0.93, 0.97, 1.0)
        let sky = skyTint * (zenith * (1 + 2 * max(d.y, 0)) / 3)
        let ground = Vec3(0.13, 0.135, 0.115)
        // A thin haze at the horizon, so the sky meets the ground softly.
        let t = smooth(-0.04, 0.02, d.y)
        return ground + (sky - ground) * t
    }

    /// Where the sunset's sun is: low, behind on the left.
    static let sunBearing = (azimuth: 300.0, elevation: 4.0)
    /// The sun's angular radius, degrees: a little bigger than the real
    /// sun's, as a low sun swells in the haze.
    static let sunRadius = 0.9

    /// A low warm sun with a glow round it, the sky warm at the horizon and
    /// deep blue overhead, the ground dark.
    static func sunset(_ d: Vec3) -> Vec3 {
        let sun = bearing(sunBearing.azimuth, sunBearing.elevation)
        let toSun = acos(min(max(d.dot(sun), -1), 1)) * 180 / .pi
        // How near the sun's side of the sky the direction is, round the
        // vertical only.
        let flatD = Vec3(d.x, 0, d.z).normalized, flatS = Vec3(sun.x, 0, sun.z).normalized
        let side = max(flatD.dot(flatS), 0)
        let elevation = asin(min(max(d.y, -1), 1)) * 180 / .pi
        var c: Vec3
        if d.y >= 0 {
            let t = min(elevation / 90, 1)
            let zenith = Vec3(0.045, 0.085, 0.24)
            let horizon = Vec3(1.15, 0.52, 0.22) * (0.55 + 1.6 * side * side)
            let w = pow(1 - t, 4)
            c = zenith + (horizon - zenith) * w
            // A rosy band above the horizon away from the sun.
            c = c + Vec3(0.12, 0.05, 0.09) * (pow(1 - t, 2) * (1 - side))
        } else {
            let glowFloor = Vec3(0.05, 0.035, 0.028) + Vec3(0.12, 0.06, 0.03) * (side * side)
            c = glowFloor * (1 - smooth(0, 25, -elevation) * 0.55)
        }
        // The glow round the sun, wide and warm, then the disc itself.
        c = c + Vec3(2.6, 1.15, 0.42) * exp(-toSun / 5.5)
        c = c + Vec3(0.9, 0.42, 0.16) * exp(-toSun / 22)
        let disc = 1 - smooth(sunRadius * 0.85, sunRadius * 1.15, toSun)
        c = c + Vec3(1.0, 0.62, 0.3) * (1800 * disc)
        return c
    }

    /// A dark room with one tall window on the left: daylight through its
    /// panes, brighter sky above the bars and a dimmer view below, a pool of
    /// light on the floor under it, and nearly nothing else.
    static func windowRoom(_ d: Vec3) -> Vec3 {
        var c = Vec3(1.0, 0.9, 0.8) * 0.014
        let az = 270.0, el = 20.0, halfWide = 21.0, halfTall = 27.0
        let pane = panel(d, azimuth: az, elevation: el, halfWide: halfWide, halfTall: halfTall, feather: 0.6)
        if pane > 0 {
            // The window's own frame to tell bars from glass.
            let centre = bearing(az, el)
            var right = Vec3(0, 1, 0).cross(centre).normalized
            if right == .zero { right = Vec3(1, 0, 0) }
            let up = centre.cross(right).normalized
            let facing = max(d.dot(centre), 1e-6)
            let across = atan2(d.dot(right), facing) * 180 / .pi
            let tall = atan2(d.dot(up), facing) * 180 / .pi
            let bar = 0.7
            let mullion = 1 - smooth(bar * 0.5, bar, abs(across))
            let transom = 1 - smooth(bar * 0.5, bar, abs(tall - halfTall * 0.3))
            let glass = 1 - max(mullion, transom)
            // Sky in the upper panes, the brighter part high up; the world
            // outside dimmer in the lower ones.
            let skyward = smooth(-halfTall, halfTall, tall)
            let daylight = Vec3(0.88, 0.95, 1.05) * (2.2 + 4.2 * skyward)
            c = c + daylight * (pane * glass)
        }
        // The pool the window throws on the floor.
        c = c + Vec3(1.0, 0.96, 0.9) * (0.32 * panel(d, azimuth: az, elevation: -38, halfWide: 22, halfTall: 12,
                                                    feather: 8))
        return c
    }
}
