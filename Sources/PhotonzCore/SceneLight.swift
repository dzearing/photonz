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
    /// The light's keys, read with the same machinery as the camera's: the
    /// properties are its four numbers (`MotionProperty.lightProperties`), on
    /// the document's own clock, in the light's own units (degrees, and 0 to
    /// 1 for softness and strength). Nil is a light that holds still.
    public var motions: [LayerMotion]?

    // MARK: The set dressed with light

    /// Sun through a window: a soft pattern of a window's panes falling
    /// across the set and the pieces from where the light comes from, each
    /// piece catching it shifted by how far it stands off the set, so the
    /// panes bend over it. 0 (none) to 1.
    public var window: Double
    /// Light bounced off glass or water: a caustic shimmer drifting slowly
    /// over the surfaces. 0 to 1.
    public var shimmer: Double
    /// Soft colour each surface picks up from what is near it, the way a
    /// warm card throws a little of its colour on the wall beside it. 0 to 1.
    public var bounce: Double
    /// The air lit: a soft haze from where the light comes from and a few
    /// out of focus motes drifting through it. 0 to 1.
    public var haze: Double

    // MARK: Light shafts

    /// Shafts of light streaming from where the light stands across the
    /// frame, cut by every piece in front of it, so the pieces leave darker
    /// gaps in the rays behind them. 0 (none) to 1.
    public var shafts: Double
    /// How far the shafts reach from the light, as a share of the way to it:
    /// 0 short, 1 the whole way across.
    public var shaftLength: Double
    /// The colour of the light in the shafts, #RRGGBB. A real light shines
    /// this colour too.
    public var shaftColorHex: String

    // MARK: Real light

    /// The kind of real light the scene is rendered by (`LitStage`): a
    /// spot, a bare bulb, the sun or a window, placed where Angle and
    /// Altitude say. The set becomes a wall, every other piece a card cut to
    /// its picture standing off it, and the picture is traced from the light
    /// through the air (`LightTransport`). Nil is the painted Global Light
    /// above, every document written before real light existed.
    public var real: LitLight.Kind?
    /// How much dust floats in a real light's air, 0 to 1: the motes its
    /// beam picks out. Haze is how thick the air is.
    public var dust: Double = SceneLight.standardDust
    public static let standardDust: Double = 0.25

    // MARK: The set lit like a product film

    /// A real spot's cone, in degrees from one edge to the other: narrow it
    /// for a blade of light, widen it to wash the set.
    public var cone: Double = SceneLight.standardCone
    public static let standardCone: Double = 34
    public static let narrowestCone: Double = 3
    public static let widestCone: Double = 120
    /// A second real light beside the key: a rim light raking in from its
    /// own side, so every piece throws a second shadow and catches a second
    /// edge of light. Nil is the key alone.
    public var rim: SceneRimLight?
    /// A floor the pieces of a real light's set stand on, glossy enough to
    /// mirror them or matte. Nil is the wall alone.
    public var floor: SceneFloor?
    /// The light all round a real light's set: a studio's soft boxes, a sky,
    /// a room's window or the person's own HDR picture of a place, lighting
    /// every piece from every way and mirrored in every gloss. Nil is the
    /// room's plain even light.
    public var environment: LitEnvironment?

    // MARK: The day over a model

    /// The sun and sky over the document's modelled solids, by place, date
    /// and time (`Daylight`): each then shows as a photograph taken standing
    /// in it (`ModelContent.placeCamera`), the outdoors all round. It takes
    /// the place of the light above. Nil is none.
    public var daylight: Daylight?
    /// How that photograph is exposed, balanced and developed; nil is the
    /// camera left to judge (`LitPhoto.standard`).
    public var photo: LitPhoto?

    /// Whether the picture is traced from real light, a set's or the sky's.
    public var isTraced: Bool { real != nil || daylight != nil }

    /// The moment, on the document's clock, this light is drawn at: what
    /// makes the shimmer and haze drift. Set by `shown(atMS:cycleMS:)` only
    /// while some ambience is on, so a light without any never learns the
    /// time, and never written to a file.
    public var clockMS: Int = 0

    /// Whether the light throws shafts, now or at any key.
    public var hasShafts: Bool {
        shafts > 0 || (motions ?? []).contains { $0.isOn && $0.property == .lightShafts }
    }

    /// Whether the light draws anything into the frame beyond its shadows:
    /// the set dressed with light, or shafts through the air.
    public var isDressed: Bool { hasAmbience || hasShafts || isTraced }

    /// Where the shafts stream from, in the frame's points (y down): from
    /// the middle toward where the light comes from, further off the lower
    /// it stands, so a high light shines from just inside the frame's edge
    /// and a low one from well beyond it.
    public func shaftSource(in frame: CGSize) -> CGPoint {
        let light = bounded
        let radians = light.angle * .pi / 180
        let reach = Double(frame.height) * (0.5 + 0.75 * cos(light.altitude * .pi / 180))
        return CGPoint(x: Double(frame.width) / 2 + cos(radians) * reach,
                       y: Double(frame.height) / 2 - sin(radians) * reach)
    }

    /// Whether any of the four effects is on, now or at any key.
    public var hasAmbience: Bool {
        window > 0 || shimmer > 0 || bounce > 0 || haze > 0
            || (motions ?? []).contains { $0.isOn && $0.property.isAmbience }
    }

    /// The amount an effect turned on with one step (the panel's switch,
    /// a set_light with only the effect's name) starts at: enough to read
    /// on a light set, never enough to take the words under it.
    public static func onAmount(_ property: MotionProperty) -> Double {
        switch property {
        case .lightWindow: 0.6
        case .lightShimmer: 0.35
        case .lightBounce: 0.5
        case .lightHaze: 0.4
        case .lightShafts: 0.6
        default: 0
        }
    }

    public static let standard = SceneLight()

    /// A photographer's studio in one go: one big soft box high on the left,
    /// soft boxes all round, clear air, and a floor that curves up into the
    /// wall, catches reflections and takes a soft shadow. What a finished
    /// model is shown under, and what the modelling view's Textured mode is
    /// lit by while the document has no real light of its own.
    public static let studio: SceneLight = {
        var light = SceneLight(angle: 112, altitude: 38, softness: 1, strength: 0.3, shaftColorHex: "#FFFFFF")
        light.real = .area
        light.dust = 0
        light.floor = SceneFloor(gloss: 0.6, colorHex: "#4A4B4E", sweep: 0.3)
        light.environment = LitEnvironment(.studio)
        return light
    }()

    /// Whether it is the studio as `studio` sets it, whatever its keys.
    public var isStudio: Bool {
        var plain = self
        plain.motions = nil
        plain.clockMS = 0
        return plain == .studio
    }
    /// The haze a real light turned on in clear air starts with.
    public static let realHaze: Double = 0.45
    public static let lowestAltitude: Double = 10
    /// The shafts' standard length and colour: most of the way across, a
    /// warm sunlight.
    public static let standardShaftLength: Double = 0.7
    public static let standardShaftColor = "#FFF1D6"

    public init(angle: Double = 120, altitude: Double = 60, softness: Double = 0.5,
                strength: Double = 0.5, shadowColorHex: String = "#000000", motions: [LayerMotion]? = nil,
                window: Double = 0, shimmer: Double = 0, bounce: Double = 0, haze: Double = 0,
                shafts: Double = 0, shaftLength: Double = SceneLight.standardShaftLength,
                shaftColorHex: String = SceneLight.standardShaftColor) {
        self.shafts = shafts
        self.shaftLength = shaftLength
        self.shaftColorHex = shaftColorHex
        self.window = window
        self.shimmer = shimmer
        self.bounce = bounce
        self.haze = haze
        self.angle = angle
        self.altitude = altitude
        self.softness = softness
        self.strength = strength
        self.shadowColorHex = shadowColorHex
        self.motions = motions
    }

    // MARK: Keys

    /// The light's value of one of its four properties, or nil for a
    /// property that is not the light's.
    public func current(_ property: MotionProperty) -> MotionValue? {
        switch property {
        case .lightAngle: .number(angle)
        case .lightAltitude: .number(altitude)
        case .lightSoftness: .number(softness)
        case .lightStrength: .number(strength)
        case .lightWindow: .number(window)
        case .lightShimmer: .number(shimmer)
        case .lightBounce: .number(bounce)
        case .lightHaze: .number(haze)
        case .lightShafts: .number(shafts)
        case .lightShaftLength: .number(shaftLength)
        case .lightHour: .number((daylight ?? .standard).hour)
        case .lightExposure: .number((photo ?? .standard).stops)
        case .lightSurround: .number((environment ?? LitEnvironment(.studio)).intensity)
        default: nil
        }
    }

    /// The light wearing `value` for `property`, held to its range.
    public func applying(_ value: MotionValue, for property: MotionProperty) -> SceneLight {
        guard case let .number(number) = value, number.isFinite else { return self }
        var lit = self
        switch property {
        case .lightAngle: lit.angle = number
        case .lightAltitude: lit.altitude = number
        case .lightSoftness: lit.softness = number
        case .lightStrength: lit.strength = number
        case .lightWindow: lit.window = number
        case .lightShimmer: lit.shimmer = number
        case .lightBounce: lit.bounce = number
        case .lightHaze: lit.haze = number
        case .lightShafts: lit.shafts = number
        case .lightShaftLength: lit.shaftLength = number
        case .lightHour:
            lit.daylight = lit.daylight ?? .standard
            lit.daylight?.hour = number
        case .lightExposure:
            lit.photo = lit.photo ?? .standard
            lit.photo?.stops = number
        case .lightSurround:
            lit.environment = lit.environment ?? LitEnvironment(.studio)
            lit.environment?.intensity = number
        default: return self
        }
        return lit.bounded
    }

    /// The light as it is `ms` along a clock whose lap is `cycleMS`: every
    /// key sampled, nothing stored. The keys stay on what comes back, so it
    /// can be asked again.
    public func shown(atMS ms: Int, cycleMS: Int) -> SceneLight {
        var lit = self
        if isDressed { lit.clockMS = ms }
        guard let motions, motions.contains(where: \.isOn) else { return lit }
        for motion in motions where motion.isOn && motion.property.isLight {
            lit = lit.applying(motion.value(atMS: ms, cycleMS: cycleMS), for: motion.property)
        }
        return lit
    }

    /// A value as the light keeps it: held to its range, the way the light's
    /// own value would be.
    static func held(_ property: MotionProperty, _ value: Double) -> Double {
        guard case let .number(number)? = SceneLight.standard.applying(.number(value), for: property)
            .current(property) else { return value }
        return number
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
        func share(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        light.window = share(window)
        light.shimmer = share(shimmer)
        light.bounce = share(bounce)
        light.haze = share(haze)
        light.shafts = share(shafts)
        light.shaftLength = shaftLength.isFinite ? min(max(shaftLength, 0), 1) : Self.standardShaftLength
        light.dust = dust.isFinite ? min(max(dust, 0), 1) : Self.standardDust
        light.cone = cone.isFinite ? min(max(cone, Self.narrowestCone), Self.widestCone) : Self.standardCone
        light.rim = rim?.bounded
        light.floor = floor?.bounded
        light.environment = environment?.bounded
        light.daylight = daylight?.bounded
        light.photo = photo?.bounded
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
        case angle, altitude, softness, strength, shadowColorHex, motions, window, shimmer, bounce, haze
        case shafts, shaftLength, shaftColorHex, real, dust, cone, rim, floor, environment, daylight, photo
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(angle, forKey: .angle)
        try c.encode(altitude, forKey: .altitude)
        try c.encode(softness, forKey: .softness)
        try c.encode(strength, forKey: .strength)
        try c.encode(shadowColorHex, forKey: .shadowColorHex)
        if let motions, !motions.isEmpty { try c.encode(motions, forKey: .motions) }
        // Only when on, so a light written before the set had any is the
        // same file it always was.
        if window != 0 { try c.encode(window, forKey: .window) }
        if shimmer != 0 { try c.encode(shimmer, forKey: .shimmer) }
        if bounce != 0 { try c.encode(bounce, forKey: .bounce) }
        if haze != 0 { try c.encode(haze, forKey: .haze) }
        if shafts != 0 { try c.encode(shafts, forKey: .shafts) }
        if shaftLength != Self.standardShaftLength { try c.encode(shaftLength, forKey: .shaftLength) }
        if shaftColorHex != Self.standardShaftColor { try c.encode(shaftColorHex, forKey: .shaftColorHex) }
        if let real { try c.encode(real, forKey: .real) }
        if dust != Self.standardDust { try c.encode(dust, forKey: .dust) }
        if cone != Self.standardCone { try c.encode(cone, forKey: .cone) }
        if let rim { try c.encode(rim, forKey: .rim) }
        if let floor { try c.encode(floor, forKey: .floor) }
        if let environment { try c.encode(environment, forKey: .environment) }
        if let daylight { try c.encode(daylight, forKey: .daylight) }
        if let photo, photo != .standard { try c.encode(photo, forKey: .photo) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = SceneLight()
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? standard.angle
        altitude = try c.decodeIfPresent(Double.self, forKey: .altitude) ?? standard.altitude
        softness = try c.decodeIfPresent(Double.self, forKey: .softness) ?? standard.softness
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? standard.strength
        shadowColorHex = try c.decodeIfPresent(String.self, forKey: .shadowColorHex) ?? standard.shadowColorHex
        motions = try c.decodeIfPresent([LayerMotion].self, forKey: .motions)
        window = try c.decodeIfPresent(Double.self, forKey: .window) ?? 0
        shimmer = try c.decodeIfPresent(Double.self, forKey: .shimmer) ?? 0
        bounce = try c.decodeIfPresent(Double.self, forKey: .bounce) ?? 0
        haze = try c.decodeIfPresent(Double.self, forKey: .haze) ?? 0
        shafts = try c.decodeIfPresent(Double.self, forKey: .shafts) ?? 0
        shaftLength = try c.decodeIfPresent(Double.self, forKey: .shaftLength) ?? Self.standardShaftLength
        shaftColorHex = try c.decodeIfPresent(String.self, forKey: .shaftColorHex) ?? Self.standardShaftColor
        // A kind a later version adds reads as the painted light, never a
        // file that will not open.
        real = (try? c.decodeIfPresent(LitLight.Kind.self, forKey: .real)) ?? nil
        dust = try c.decodeIfPresent(Double.self, forKey: .dust) ?? Self.standardDust
        cone = try c.decodeIfPresent(Double.self, forKey: .cone) ?? Self.standardCone
        rim = try c.decodeIfPresent(SceneRimLight.self, forKey: .rim)
        floor = try c.decodeIfPresent(SceneFloor.self, forKey: .floor)
        // A kind of environment a later version adds reads as none.
        environment = (try? c.decodeIfPresent(LitEnvironment.self, forKey: .environment)) ?? nil
        daylight = (try? c.decodeIfPresent(Daylight.self, forKey: .daylight)) ?? nil
        photo = (try? c.decodeIfPresent(LitPhoto.self, forKey: .photo)) ?? nil
    }
}

// MARK: - The rim light and the floor

/// The second light of a real light's set: a light from its own side, as
/// bright as Strength says and tinted its own colour, raking across the
/// pieces so each throws a second shadow and catches a second edge.
public struct SceneRimLight: Hashable, Codable, Sendable {
    /// Where it comes from around the picture, degrees counter-clockwise
    /// from the right, as the key's Angle.
    public var angle: Double
    /// How high it stands over the picture, degrees: low rakes.
    public var altitude: Double
    /// How bright, 0 to 1.
    public var strength: Double
    /// Its colour, #RRGGBB: a cool rim against a warm key reads as two lights.
    public var colorHex: String
    /// How soft, 0 to 1: how big a light it is, from a bare spot to a studio
    /// soft box, so its gleam on glass is a broad streak and its shadows fade
    /// at their edges. Nil follows the key's Softness, as a rim did before it
    /// had its own (`softness(withKey:)` is what it then is).
    public var softness: Double?

    public static let standard = SceneRimLight()

    public init(angle: Double = 60, altitude: Double = 25, strength: Double = 0.6, colorHex: String = "#D6E4FF",
                softness: Double? = nil) {
        self.angle = angle
        self.altitude = altitude
        self.strength = strength
        self.colorHex = colorHex
        self.softness = softness
    }

    /// The rim's size in the room, in metres (its radius), at Softness 0 and 1.
    public static let smallestSize = 0.03
    public static let largestSize = 1.2
    /// How big a rim that follows the key gets at the key's softest: the
    /// size it always had (`LitStage.rim`).
    static let followedSize = 0.45

    /// The Softness this rim is: its own, or the one that makes it exactly
    /// the light it has always been under a key of Softness `key`.
    public func softness(withKey key: Double) -> Double {
        if let softness { return softness }
        let k = key.isFinite ? min(max(key, 0), 1) : 0.5
        return k * Self.followedSize / (Self.largestSize - Self.smallestSize)
    }

    public var bounded: SceneRimLight {
        var rim = self
        let turned = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : Self.standard.angle
        rim.angle = turned < 0 ? turned + 360 : turned
        rim.altitude = altitude.isFinite ? min(max(altitude, SceneLight.lowestAltitude), 90) : Self.standard.altitude
        rim.strength = strength.isFinite ? min(max(strength, 0), 1) : Self.standard.strength
        rim.softness = softness.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        return rim
    }
}

/// The floor a real light's set stands on: from the wall out toward the
/// eye, at the foot of the lowest piece. Gloss 1 is black glass that
/// mirrors the pieces, 0 a matte floor that only takes their shadows.
public struct SceneFloor: Hashable, Codable, Sendable {
    /// How glossy, 0 (matte) to 1 (a mirror).
    public var gloss: Double
    /// Its colour, #RRGGBB.
    public var colorHex: String
    /// How far the floor curves up into the wall behind it, as a share of
    /// the wall's height: a photographer's seamless sweep (a cyc), so no
    /// corner shows where floor meets wall. Nil or 0 is a plain corner.
    public var sweep: Double?
    /// A real material the floor is made of (`NaturalMaterial`), in its
    /// colour where the material takes one: varnished wood, ceramic tile,
    /// velvet. Nil is the plain finish its gloss says.
    public var material: NaturalMaterial?

    public static let standard = SceneFloor()
    /// The most a sweep rises, as a share of the wall: past this it is a
    /// wall of its own.
    public static let mostSweep = 0.6

    public init(gloss: Double = 0.85, colorHex: String = "#121214", sweep: Double? = nil,
                material: NaturalMaterial? = nil) {
        self.gloss = gloss
        self.colorHex = colorHex
        self.sweep = sweep
        self.material = material
    }

    public var bounded: SceneFloor {
        var floor = self
        floor.gloss = gloss.isFinite ? min(max(gloss, 0), 1) : Self.standard.gloss
        floor.sweep = sweep.flatMap { $0.isFinite && $0 > 0.001 ? min($0, Self.mostSweep) : nil }
        return floor
    }

    /// The finishes the Light section's Floor menu offers, by name.
    public static let finishes: [(title: String, gloss: Double)] = [
        ("Matte", 0), ("Satin", 0.5), ("Glossy", 0.85), ("Mirror", 1),
    ]

    /// The finish nearest this floor's gloss, by name.
    public var finish: String {
        Self.finishes.min { abs($0.gloss - gloss) < abs($1.gloss - gloss) }?.title ?? "Glossy"
    }
}

extension PhotonzDocument {
    /// A real spot's cone, in degrees, held to its range.
    public mutating func setLightCone(_ degrees: Double) {
        guard degrees.isFinite else { return }
        var light = self.light ?? .standard
        light.cone = degrees
        self.light = light.bounded
    }

    /// The rim light switched on, mirrored across the picture from the key
    /// so it rakes in from the other side, or taken away.
    public mutating func setRimLight(on: Bool) {
        var light = self.light ?? .standard
        if on {
            guard light.rim == nil else { return }
            var rim = SceneRimLight.standard
            rim.angle = 180 - light.bounded.angle
            light.rim = rim.bounded
        } else {
            light.rim = nil
        }
        self.light = light
    }

    /// One of the rim light's values changed, switching it on first.
    public mutating func setRimLight(_ change: (inout SceneRimLight) -> Void) {
        if light?.rim == nil { setRimLight(on: true) }
        guard var light, var rim = light.rim else { return }
        change(&rim)
        light.rim = rim.bounded
        self.light = light
    }

    /// The floor put down (at the standard gloss) or taken up.
    public mutating func setFloor(on: Bool) {
        var light = self.light ?? .standard
        if on {
            if light.floor == nil { light.floor = .standard }
        } else {
            light.floor = nil
        }
        let stood = hasLitFloor
        self.light = light
        if !stood, hasLitFloor { standBlocksSquare() }
    }

    /// One of the floor's values changed, putting it down first.
    public mutating func setFloor(_ change: (inout SceneFloor) -> Void) {
        if light?.floor == nil { setFloor(on: true) }
        guard var light, var floor = light.floor else { return }
        change(&floor)
        light.floor = floor.bounded
        self.light = light
    }

    /// The light all round the set made one of the built-in kinds, keeping
    /// the strength and turn it had, or taken away for nil.
    public mutating func setEnvironment(_ kind: LitEnvironment.Kind?) {
        var light = self.light ?? .standard
        if let kind {
            var env = light.environment ?? LitEnvironment(kind)
            env.kind = kind
            if kind != .picture { env.picturePath = nil }
            light.environment = env.bounded
        } else {
            light.environment = nil
        }
        self.light = light
    }

    /// The person's own HDR or EXR picture of a place put round the set.
    public mutating func setEnvironment(picture path: String) {
        var light = self.light ?? .standard
        var env = light.environment ?? LitEnvironment(.picture)
        env.kind = .picture
        env.picturePath = path
        light.environment = env.bounded
        self.light = light
    }

    /// One of the environment's values changed, putting a studio round the
    /// set first where there was none.
    public mutating func setEnvironment(_ change: (inout LitEnvironment) -> Void) {
        if light?.environment == nil { setEnvironment(.studio) }
        guard var light, var env = light.environment else { return }
        change(&env)
        light.environment = env.bounded
        self.light = light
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

    /// The colour of the light's shafts, #RRGGBB.
    public mutating func setLightShaftColor(_ hex: String) {
        var light = self.light ?? .standard
        light.shaftColorHex = hex.uppercased()
        self.light = light
    }

    /// The standard light switched on, or the light taken away.
    /// The light rendered as a real light of `kind`, or as the painted
    /// Global Light for nil, switching the standard light on first. A room
    /// with clear air shows no beam, so turning real light on where there is
    /// no haze yet gives it some, and going back takes that haze away again.
    public mutating func setLightKind(_ kind: LitLight.Kind?) {
        // Another kind takes the sky's place, so what it opened closes.
        setDaylight(on: false)
        var light = self.light ?? .standard
        if kind != nil, light.real == nil, light.haze <= 0 { light.haze = SceneLight.realHaze }
        // Back to the painted light, the haze real light brought goes with
        // it: the painted light draws haze its own way, and had none.
        if kind == nil, light.real != nil, light.haze == SceneLight.realHaze { light.haze = 0 }
        light.real = kind
        let stood = hasLitFloor
        self.light = light
        if !stood, hasLitFloor { standBlocksSquare() }
    }

    public mutating func turnLight(on: Bool) {
        if on {
            if light == nil { light = .standard }
        } else {
            // The models the sky opened go back to their boxes with it.
            setDaylight(on: false)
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

// MARK: - The light's keys, on the document's own clock

extension PhotonzDocument {

    /// The light's value of one of its four properties at `ms`, nil with no
    /// light on.
    public func lightValue(_ property: MotionProperty, atDocumentTimeMS ms: Int) -> Double? {
        guard property.isLight, let light else { return nil }
        if let keyed = light.motions?.first(where: { $0.property == property }),
           case let .number(number) = keyed.value(atMS: ms, cycleMS: max(1, documentDurationMS)) {
            return SceneLight.held(property, number)
        }
        if case let .number(number)? = light.bounded.current(property) { return number }
        return nil
    }

    /// How many keys a light value has.
    public func lightKeyCount(_ property: MotionProperty) -> Int {
        light?.motions?.first { $0.property == property }?.keyframes.count ?? 0
    }

    /// What the diamond beside a light value shows with the playhead at `ms`.
    public func lightKeyDiamond(_ property: MotionProperty, atDocumentTimeMS ms: Int) -> KeyDiamond {
        guard let keyed = light?.motions?.first(where: { $0.property == property }) else { return .dormant }
        return keyed.keyframes.contains { abs($0.atMS - ms) <= PropertyKeys.nearMS } ? .onKey : .betweenKeys
    }

    /// A light value set at `ms`: a key there where it is keyed, the light's
    /// own value otherwise. Switches the standard light on where there was
    /// none, as the panel's rows do.
    public mutating func setLightValue(_ property: MotionProperty, _ value: Double,
                                       atDocumentTimeMS ms: Int, ease: KeyEase? = nil) {
        guard property.isLight, value.isFinite else { return }
        // A day passes evenly unless said otherwise.
        let ease = ease ?? (property == .lightHour ? .linear : nil)
        var light = self.light ?? .standard
        if let keyed = light.motions?.first(where: { $0.property == property }) {
            let next = keyed.settingKey(atMS: max(0, ms), value: .number(SceneLight.held(property, value)), ease: ease)
            light.motions = light.motions?.map { $0.id == keyed.id ? next : $0 }
        } else {
            light = light.applying(.number(value), for: property)
        }
        self.light = light
    }

    /// A light value keyed at `ms`, starting its keys if it had none: what
    /// set_light does with seconds.
    public mutating func keyLightValue(_ property: MotionProperty, _ value: Double,
                                       atDocumentTimeMS ms: Int, ease: KeyEase? = nil) {
        guard property.isLight, value.isFinite else { return }
        let ease = ease ?? (property == .lightHour ? .linear : nil)
        var light = self.light ?? .standard
        let held = MotionValue.number(SceneLight.held(property, value))
        if let keyed = light.motions?.first(where: { $0.property == property }) {
            let next = keyed.settingKey(atMS: max(0, ms), value: held, ease: ease)
            light.motions = light.motions?.map { $0.id == keyed.id ? next : $0 }
        } else {
            light.motions = (light.motions ?? []) + [.keyed(property, atMS: max(0, ms), value: held, ease: ease)]
        }
        self.light = light
    }

    /// The light value's diamond, clicked: not keyed, it starts keying with
    /// one key at `ms` holding what it shows; on a key, that key goes (the
    /// last one going leaves the value it held); between keys, a key is
    /// added. Nothing with the light off.
    public mutating func toggleLightKey(_ property: MotionProperty, atDocumentTimeMS ms: Int,
                                        ease: KeyEase? = nil) {
        guard property.isLight, var light, let value = lightValue(property, atDocumentTimeMS: ms) else { return }
        let ease = ease ?? (property == .lightHour ? .linear : nil)
        var motions = light.motions ?? []
        switch lightKeyDiamond(property, atDocumentTimeMS: ms) {
        case .dormant:
            motions.append(.keyed(property, atMS: max(0, ms), value: .number(value), ease: ease))
        case .betweenKeys:
            motions = motions.map {
                $0.property == property ? $0.settingKey(atMS: max(0, ms), value: .number(value), ease: ease) : $0
            }
        case .onKey:
            motions = motions.compactMap { motion in
                guard motion.property == property else { return motion }
                guard let next = motion.removingKey(atMS: ms) else {
                    light = light.applying(.number(value), for: property)
                    return nil
                }
                return next
            }
        }
        light.motions = motions.isEmpty ? nil : motions
        self.light = light
    }
}
