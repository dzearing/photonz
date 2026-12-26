import Foundation

// MARK: - What a person tunes about a finish
//
// A finish (`NaturalMaterial`) is a whole material at standard settings. A
// few have settings that are what people pick that material FOR: a car
// paint's flake and gloss, how dark a window's tint is, how bright a lamp is.
// Those, and a colour of its own for one part of a model, are a `MaterialTuning`,
// worn beside the material on the whole model or on one surface
// (`ModelWorn.finish`). Everything is optional: what is left out is the
// material's own.

/// The settings of a finish that are a person's to change. Nil leaves the
/// material's own.
public struct MaterialTuning: Hashable, Codable, Sendable {
    /// The surface's own colour, `#RRGGBB`, in place of the model's.
    public var colorHex: String?
    /// Car paint: how much metal flake is in it, 0 (a solid colour) to 1.
    public var flake: Double?
    /// Car paint: how big one flake is across, in metres.
    public var flakeSize: Double?
    /// Carbon fibre: how wide one tow of its weave is, in metres.
    public var weave: Double?
    /// How polished the clear coat is: 0 satin, 1 a mirror.
    public var gloss: Double?
    /// Tinted glass: how much of the light a window as thick as a car's
    /// stops, 0 clear to 1 (nearly) black.
    public var tint: Double?
    /// A light: how bright it is, in lit panels (`LitGlow.strength`).
    public var brightness: Double?
    /// A light: how much of a beam it shines ahead of itself, as a headlamp
    /// does, 0 (a glow all round) to 1. The camera's lens flares as it looks
    /// down the beam.
    public var beam: Double?
    /// Water: how hard the wind blows over it, 0 (still, a mirror) to 1
    /// (whitecap weather): how steep its waves are and how long.
    public var wind: Double?

    public init(colorHex: String? = nil, flake: Double? = nil, flakeSize: Double? = nil, weave: Double? = nil,
                gloss: Double? = nil, tint: Double? = nil, brightness: Double? = nil,
                beam: Double? = nil, wind: Double? = nil) {
        self.colorHex = colorHex
        self.flake = flake
        self.flakeSize = flakeSize
        self.weave = weave
        self.gloss = gloss
        self.tint = tint
        self.brightness = brightness
        self.beam = beam
        self.wind = wind
    }

    public static let standardFlake = 0.5
    /// Bigger than a real flake (a twentieth of a millimetre), as a custom
    /// paint's is, so it sparkles close up.
    public static let standardFlakeSize = 0.0004
    public static let flakeSizes = 0.000_05...0.005
    public static let standardWeave = 0.002
    public static let weaves = 0.000_2...0.1
    public static let standardGloss = 0.95
    public static let standardTint = 0.35
    public static let standardBrightness = 4.0
    /// A light breeze: water ripples in short, shallow waves.
    public static let standardWind = 0.25

    public var isEmpty: Bool { self == MaterialTuning() }

    public var bounded: MaterialTuning {
        func held(_ v: Double?, _ range: ClosedRange<Double>) -> Double? {
            v.flatMap { $0.isFinite ? min(max($0, range.lowerBound), range.upperBound) : nil }
        }
        return MaterialTuning(colorHex: colorHex.flatMap { LitColor.isHex($0) ? $0.uppercased() : nil },
                          flake: held(flake, 0...1), flakeSize: held(flakeSize, Self.flakeSizes),
                          weave: held(weave, Self.weaves),
                          gloss: held(gloss, 0...1), tint: held(tint, 0...1),
                          brightness: held(brightness, 0...LitGlow.brightest), beam: held(beam, 0...1),
                          wind: held(wind, 0...1))
    }

    /// This look with what `change` says laid over it.
    public func changed(by change: MaterialTuning) -> MaterialTuning {
        MaterialTuning(colorHex: change.colorHex ?? colorHex, flake: change.flake ?? flake,
                   flakeSize: change.flakeSize ?? flakeSize, weave: change.weave ?? weave, gloss: change.gloss ?? gloss,
                   tint: change.tint ?? tint, brightness: change.brightness ?? brightness,
                   beam: change.beam ?? beam, wind: change.wind ?? wind).bounded
    }

    /// One thing about a finish a person can tune.
    public enum Tune: String, CaseIterable, Hashable, Sendable {
        case color, flake, flakeSize, weave, gloss, tint, brightness, beam, wind
    }

    /// The number it sets for `tune`; a colour has none.
    public subscript(_ tune: Tune) -> Double? {
        get {
            switch tune {
            case .color: nil
            case .flake: flake
            case .flakeSize: flakeSize
            case .weave: weave
            case .gloss: gloss
            case .tint: tint
            case .brightness: brightness
            case .beam: beam
            case .wind: wind
            }
        }
        set {
            switch tune {
            case .color: break
            case .flake: flake = newValue
            case .flakeSize: flakeSize = newValue
            case .weave: weave = newValue
            case .gloss: gloss = newValue
            case .tint: tint = newValue
            case .brightness: brightness = newValue
            case .beam: beam = newValue
            case .wind: wind = newValue
            }
        }
    }

    /// Only what `tunes` has: the rest let go.
    public func keeping(_ tunes: [Tune]) -> MaterialTuning {
        MaterialTuning(colorHex: tunes.contains(.color) ? colorHex : nil, flake: tunes.contains(.flake) ? flake : nil,
                   flakeSize: tunes.contains(.flakeSize) ? flakeSize : nil,
                   weave: tunes.contains(.weave) ? weave : nil, gloss: tunes.contains(.gloss) ? gloss : nil,
                   tint: tunes.contains(.tint) ? tint : nil, brightness: tunes.contains(.brightness) ? brightness : nil,
                   beam: tunes.contains(.beam) ? beam : nil, wind: tunes.contains(.wind) ? wind : nil)
    }

    /// What it says, as the tunes it sets.
    public var says: [Tune] {
        [colorHex == nil ? nil : .color, flake == nil ? nil : .flake, flakeSize == nil ? nil : .flakeSize, weave == nil ? nil : .weave,
         gloss == nil ? nil : .gloss, tint == nil ? nil : .tint, brightness == nil ? nil : .brightness,
         beam == nil ? nil : .beam, wind == nil ? nil : .wind]
            .compactMap { $0 }
    }

    /// A clear coat's roughness at `gloss`: satin at 0, a mirror at 1.
    static func coatRoughness(_ gloss: Double) -> Double { 0.4 + (LitMaterial.smoothest - 0.4) * gloss.squareRoot() }
}

extension NaturalMaterial {
    /// What of this material a person or an agent tunes, in the order the
    /// panel shows it.
    public var tunes: [MaterialTuning.Tune] {
        switch self {
        case .carPaint: [.color, .flake, .flakeSize, .gloss]
        case .carbonFiber: [.color, .weave, .gloss]
        case .tintedGlass: [.color, .tint]
        case .light: [.color, .brightness, .gloss, .beam]
        case .water: [.color, .wind]
        default: takesColor ? [.color] : []
        }
    }
}

extension NaturalMaterial {
    /// How polished it is until someone says: a light is a clear lens (0 is
    /// a paper or frosted shade).
    public var standardGloss: Double { self == .light ? 1 : MaterialTuning.standardGloss }
}

extension NaturalMaterial {
    /// Whether it comes in a colour of its own rather than the model's: what
    /// carbon, a tinted window and a lamp look like is not the paint round
    /// them, and powder coat is black until someone says otherwise. A person
    /// can still colour each (`MaterialTuning.colorHex`).
    public var comesInItsOwnColor: Bool {
        switch self {
        case .carbonFiber, .tintedGlass, .light, .powderCoat, .water: true
        default: false
        }
    }
}

// MARK: Window glass

extension LitSurface {
    /// How thick the glass is that `window` says the tint of: a car's side
    /// window, in metres.
    public static let windowThickness = 0.006
    /// How much deeper than that the thickest glass is, as a power of the
    /// tint: a canopy modelled as one solid block is still a window.
    public static let windowDeepest = 1.25

    /// Tinted window glass: light goes straight through it and is stopped by
    /// its tint, deeper where it is thicker but only so far.
    public var isWindow: Bool { window != nil }

    /// The share of light of each colour a window as thick as a car's lets
    /// through: `color` (linear) as a tint, most of the way to grey as window
    /// film is, as dark as `window` says.
    public func windowPane(color: Vec3) -> Vec3 {
        let clear = 1 - min(max(window ?? 0, 0), 0.98)
        func luma(_ c: Vec3) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        let y = max(luma(color), 1e-4)
        let hue = (color * (1 / y)).mixed(with: Vec3(1, 1, 1), by: 0.72)
        func held(_ v: Double) -> Double { min(max(v * clear, 0.001), 0.99) }
        return Vec3(held(hue.x), held(hue.y), held(hue.z))
    }

    /// The power of the pane's tint light takes crossing `metres` of it.
    public static func windowDepth(_ metres: Double) -> Double {
        let d = max(metres, 0)
        return windowDeepest * d / (d + (windowDeepest - 1) * windowThickness)
    }

    /// What is left of light crossing `metres` of the window.
    public func windowTransmittance(color: Vec3, through metres: Double) -> Vec3 {
        let pane = windowPane(color: color), p = Self.windowDepth(metres)
        return Vec3(pow(pane.x, p), pow(pane.y, p), pow(pane.z, p))
    }
}

extension LitMaterial {
    /// Its colour as light: linear red, green and blue.
    public var rgbLinear: Vec3 {
        func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let c = rgb
        return Vec3(f(c.x), f(c.y), f(c.z))
    }
}

// MARK: Worn on a model

extension ModelContent {
    /// The look tuned on `surface`'s finish: its own where it wears a
    /// material of its own, else the whole model's. Nil where nothing is.
    public func finish(for surface: String?) -> MaterialTuning? {
        if let surface, let own = worn?.first(where: { $0.surface == surface }) { return own.finish }
        return worn?.first { $0.surface == nil }?.finish
    }

    /// Tunes the finish `surface` wears (the whole model's with nil): what
    /// `change` names, where the material has it. A surface wearing the whole
    /// model's finish takes it as its own first, so only it changes. Nothing
    /// where no material is worn.
    public mutating func tune(_ change: MaterialTuning, on surface: String?) {
        if let surface, ownMaterial(for: surface) == nil, let whole = worn?.first(where: { $0.surface == nil }) {
            wear(whole.material, on: surface)
            if let at = worn?.firstIndex(where: { $0.surface == surface }) {
                worn?[at].pattern = whole.pattern
                worn?[at].placement = whole.placement
                worn?[at].finish = whole.finish
            }
        }
        guard let at = worn?.firstIndex(where: { $0.surface == surface }), let was = worn?[at] else { return }
        let look = (was.finish ?? MaterialTuning()).changed(by: change).keeping(was.material.tunes)
        worn?[at].finish = look.isEmpty ? nil : look
    }
}

extension PhotonzDocument {
    /// Puts the whole scene in the photographer's studio (`SceneLight.studio`)
    /// in one step, in place of whatever light it had.
    public mutating func setStudioLight() {
        setDaylight(on: false)
        light = .studio
    }
}
