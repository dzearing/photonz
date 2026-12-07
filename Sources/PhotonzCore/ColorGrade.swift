import CoreGraphics
import Foundation

/// A colour grade on a layer's own picture (`EffectKind.colorGrade`): the five
/// controls an editor reaches for first, the ones Premiere's Lumetri Color puts
/// at the top of Basic Correction.
///
/// Every value has a MIDDLE, and a grade with all five at their middles is no
/// grade at all: the picture is drawn exactly as it would be without one, not
/// passed through five filters that each happen to do nearly nothing. So a
/// clip with its sliders put back is the clip, byte for byte.
///
/// Like a key or a crop, it is done to what the layer is made of rather than
/// laid over it, so a shadow is thrown by the graded picture and a border
/// drawn round it is the colour it was set to (`DocumentRenderer`).
public struct ColorGradeEffect: Hashable, Codable, Sendable {
    /// Cooler below nought, warmer above, on Lumetri's -100 to 100.
    public var temperature: Double
    /// Greener below nought, more magenta above.
    public var tint: Double
    /// Darker or brighter, in stops.
    public var exposure: Double
    /// Flatter below nought, punchier above.
    public var contrast: Double
    /// How colourful, as a percent: nought is grey, 100 is as recorded, 300
    /// is the mock's top.
    public var saturation: Double
    /// The blacks raised or crushed, -100 to 100: Lumetri's Shadows wheel,
    /// DaVinci's Lift. Above nought the darkest part of the picture is a
    /// soft charcoal rather than black, the lifted blacks of a launch film.
    public var lift: Double
    /// The middle tones brighter above nought, darker below: the Midtones
    /// wheel, the Gamma. Black and white stay where they are.
    public var gamma: Double
    /// The whites brighter above nought, held down below: the Highlights
    /// wheel, the Gain.
    public var gain: Double
    /// The one colour the look keeps, as a hue in degrees round the colour
    /// wheel: nought red, 120 green, 240 blue. Only does anything with
    /// `accent` above nought.
    public var accentHue: Double
    /// How far every other colour falls toward grey while the accent keeps
    /// its own, as a percent: Lumetri's HSL Secondary at its simplest. At 100
    /// the picture is black and white with only the accent in colour.
    public var accent: Double
    /// The corners darkened, as a percent: Lumetri's Vignette. The middle of
    /// the frame is untouched; at 100 the corners fall most of the way to
    /// black.
    public var vignette: Double
    /// Whether it grades at all. Off keeps every value on it.
    public var isOn: Bool

    public static let temperatureRange: ClosedRange<Double> = -100...100
    public static let tintRange: ClosedRange<Double> = -100...100
    public static let exposureRange: ClosedRange<Double> = -4...4
    public static let contrastRange: ClosedRange<Double> = -100...100
    public static let saturationRange: ClosedRange<Double> = 0...300
    public static let liftRange: ClosedRange<Double> = -100...100
    public static let gammaRange: ClosedRange<Double> = -100...100
    public static let gainRange: ClosedRange<Double> = -100...100
    public static let accentHueRange: ClosedRange<Double> = 0...360
    public static let accentRange: ClosedRange<Double> = 0...100
    public static let vignetteRange: ClosedRange<Double> = 0...100

    /// Every value at its middle: the picture as it is.
    public static let neutral = ColorGradeEffect()

    /// What a grade looks like the moment it is added: the mock's Warm grade,
    /// a little warmer, a little punchier and a little more colourful than
    /// the recording, so the press visibly did something and the next thing
    /// you do is tune it.
    public static let starting = ColorGradeEffect(temperature: 20, contrast: 10, saturation: 110)

    public init(temperature: Double = 0, tint: Double = 0, exposure: Double = 0,
                contrast: Double = 0, saturation: Double = 100,
                lift: Double = 0, gamma: Double = 0, gain: Double = 0,
                accentHue: Double = 0, accent: Double = 0, vignette: Double = 0,
                isOn: Bool = true) {
        self.temperature = Self.held(temperature, Self.temperatureRange)
        self.tint = Self.held(tint, Self.tintRange)
        self.exposure = Self.held(exposure, Self.exposureRange)
        self.contrast = Self.held(contrast, Self.contrastRange)
        self.saturation = Self.held(saturation, Self.saturationRange)
        self.lift = Self.held(lift, Self.liftRange)
        self.gamma = Self.held(gamma, Self.gammaRange)
        self.gain = Self.held(gain, Self.gainRange)
        self.accentHue = Self.held(accentHue, Self.accentHueRange)
        self.accent = Self.held(accent, Self.accentRange)
        self.vignette = Self.held(vignette, Self.vignetteRange)
        self.isOn = isOn
    }

    static func held(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.contains(0) ? 0 : range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Whether every value is at its middle.
    public var isNeutral: Bool {
        temperature == 0 && tint == 0 && exposure == 0 && contrast == 0 && saturation == 100
            && hasNoTones && accent == 0 && vignette == 0
    }

    /// Whether lift, gamma and gain are all at their middles.
    public var hasNoTones: Bool { lift == 0 && gamma == 0 && gain == 0 }

    /// Whether it changes the picture at all.
    public var paints: Bool { isOn && !isNeutral }

    private enum CodingKeys: String, CodingKey {
        case temperature, tint, exposure, contrast, saturation, lift, gamma, gain, accentHue, accent, vignette, isOn
    }

    /// A value left out reads as its middle, so a grade is written with only
    /// what it changes and opens with the rest as they were.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(temperature: try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0,
                  tint: try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0,
                  exposure: try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0,
                  contrast: try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0,
                  saturation: try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 100,
                  lift: try c.decodeIfPresent(Double.self, forKey: .lift) ?? 0,
                  gamma: try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 0,
                  gain: try c.decodeIfPresent(Double.self, forKey: .gain) ?? 0,
                  accentHue: try c.decodeIfPresent(Double.self, forKey: .accentHue) ?? 0,
                  accent: try c.decodeIfPresent(Double.self, forKey: .accent) ?? 0,
                  vignette: try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0,
                  isOn: try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if temperature != 0 { try c.encode(temperature, forKey: .temperature) }
        if tint != 0 { try c.encode(tint, forKey: .tint) }
        if exposure != 0 { try c.encode(exposure, forKey: .exposure) }
        if contrast != 0 { try c.encode(contrast, forKey: .contrast) }
        if saturation != 100 { try c.encode(saturation, forKey: .saturation) }
        if lift != 0 { try c.encode(lift, forKey: .lift) }
        if gamma != 0 { try c.encode(gamma, forKey: .gamma) }
        if gain != 0 { try c.encode(gain, forKey: .gain) }
        if accentHue != 0 { try c.encode(accentHue, forKey: .accentHue) }
        if accent != 0 { try c.encode(accent, forKey: .accent) }
        if vignette != 0 { try c.encode(vignette, forKey: .vignette) }
        if !isOn { try c.encode(isOn, forKey: .isOn) }
    }

    /// One of the five values, by the key that moves it. Nil for anything
    /// that is not a grade's.
    public func value(of property: MotionProperty) -> Double? {
        switch property {
        case .gradeTemperature: temperature
        case .gradeTint: tint
        case .gradeExposure: exposure
        case .gradeContrast: contrast
        case .gradeSaturation: saturation
        case .gradeLift: lift
        case .gradeGamma: gamma
        case .gradeGain: gain
        case .gradeAccentHue: accentHue
        case .gradeAccent: accent
        case .gradeVignette: vignette
        default: nil
        }
    }

    /// Sets one of the five values, held inside its range. Anything that is
    /// not a grade's value changes nothing.
    public mutating func set(_ property: MotionProperty, to value: Double) {
        switch property {
        case .gradeTemperature: temperature = Self.held(value, Self.temperatureRange)
        case .gradeTint: tint = Self.held(value, Self.tintRange)
        case .gradeExposure: exposure = Self.held(value, Self.exposureRange)
        case .gradeContrast: contrast = Self.held(value, Self.contrastRange)
        case .gradeSaturation: saturation = Self.held(value, Self.saturationRange)
        case .gradeLift: lift = Self.held(value, Self.liftRange)
        case .gradeGamma: gamma = Self.held(value, Self.gammaRange)
        case .gradeGain: gain = Self.held(value, Self.gainRange)
        case .gradeAccentHue: accentHue = Self.held(value, Self.accentHueRange)
        case .gradeAccent: accent = Self.held(value, Self.accentRange)
        case .gradeVignette: vignette = Self.held(value, Self.vignetteRange)
        default: break
        }
    }
}

extension MotionProperty {
    /// The values of a colour grade, in the order its section lists them:
    /// Lumetri's, the white balance, then the light (exposure, contrast and
    /// the three tone wheels), then the colour, then the vignette last.
    public static let gradeProperties: [MotionProperty] =
        [.gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast,
         .gradeLift, .gradeGamma, .gradeGain,
         .gradeSaturation, .gradeAccentHue, .gradeAccent, .gradeVignette]

    /// One of a colour grade's values.
    public var isGrade: Bool { Self.gradeProperties.contains(self) }

    /// Where a grade's value sits when the picture is as recorded.
    public var gradeMiddle: Double? {
        guard isGrade else { return nil }
        return self == .gradeSaturation ? 100 : 0
    }

    /// The range a grade's value is held to.
    public var gradeRange: ClosedRange<Double>? {
        switch self {
        case .gradeTemperature: ColorGradeEffect.temperatureRange
        case .gradeTint: ColorGradeEffect.tintRange
        case .gradeExposure: ColorGradeEffect.exposureRange
        case .gradeContrast: ColorGradeEffect.contrastRange
        case .gradeSaturation: ColorGradeEffect.saturationRange
        case .gradeLift: ColorGradeEffect.liftRange
        case .gradeGamma: ColorGradeEffect.gammaRange
        case .gradeGain: ColorGradeEffect.gainRange
        case .gradeAccentHue: ColorGradeEffect.accentHueRange
        case .gradeAccent: ColorGradeEffect.accentRange
        case .gradeVignette: ColorGradeEffect.vignetteRange
        default: nil
        }
    }
}

extension LayerStyle {
    /// The grade at a place in the list, or nil when the entry there is
    /// something else.
    public func colorGradeEffect(at index: Int) -> ColorGradeEffect? { effect(at: index)?.colorGrade }

    /// Changes one grade in place, and does nothing at all when the entry
    /// there is not a grade.
    public mutating func updateColorGradeEffect(at index: Int, _ mutate: (inout ColorGradeEffect) -> Void) {
        guard var grade = colorGradeEffect(at: index) else { return }
        mutate(&grade)
        effects[index] = .colorGrade(grade)
    }

    /// The grade that changes the picture, or nil when there is none, it is
    /// off, or every value is at its middle.
    public var colorGrade: ColorGradeEffect? {
        effects.compactMap(\.colorGrade).first(where: \.paints)
    }
}
