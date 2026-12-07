import CoreGraphics
import Foundation

/// What a lens and film do to the brightest parts of the picture
/// (`EffectKind.bloom`): a soft glow spread round them, film's warm red
/// halation fringe round a bright edge, and a touch of colour fringing toward
/// the corners where a real lens splits red from blue.
///
/// The same glow the camera's Bloom and Halation draw over a lit scene
/// (`SceneCamera.bloom`, `LensGlow` in PhotonzRender), worn as an effect so a
/// colour grade over the whole edit can carry it: the finish pass a launch
/// film ends on (task `a-finish-pass-for-the-whole-edit-one-look-with-g`).
/// One glow, drawn by one routine, wherever it is asked for.
///
/// Every value is a percent and nought is nothing, so a bloom with all three
/// at nought draws the picture exactly as it is.
public struct BloomEffect: Hashable, Codable, Sendable {
    /// How much glow spreads round the brightest parts.
    public var amount: Double
    /// How much warm red film halation fringes a bright edge.
    public var halation: Double
    /// How far red and blue split toward the corners: chromatic aberration.
    /// Nothing in the middle of the frame, most at its edges.
    public var fringe: Double
    /// Whether it draws at all. Off keeps every value on it.
    public var isOn: Bool

    public static let range: ClosedRange<Double> = 0...100
    /// What a bloom added from the plus arrives as: plainly visible on a lit
    /// highlight, nothing a person has to hunt for, and no fringe.
    public static let startingAmount: Double = 40

    public init(amount: Double = BloomEffect.startingAmount, halation: Double = 0, fringe: Double = 0,
                isOn: Bool = true) {
        self.amount = Self.held(amount)
        self.halation = Self.held(halation)
        self.fringe = Self.held(fringe)
        self.isOn = isOn
    }

    public static func held(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Whether it changes the picture at all.
    public var paints: Bool { isOn && (amount > 0 || halation > 0 || fringe > 0) }

    private enum CodingKeys: String, CodingKey { case amount, halation, fringe, isOn }

    /// A value left out reads as nought, so a file written with only what a
    /// bloom does opens with the rest as nothing.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(amount: try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0,
                  halation: try c.decodeIfPresent(Double.self, forKey: .halation) ?? 0,
                  fringe: try c.decodeIfPresent(Double.self, forKey: .fringe) ?? 0,
                  isOn: try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if amount != 0 { try c.encode(amount, forKey: .amount) }
        if halation != 0 { try c.encode(halation, forKey: .halation) }
        if fringe != 0 { try c.encode(fringe, forKey: .fringe) }
        if !isOn { try c.encode(isOn, forKey: .isOn) }
    }
}

extension BloomEffect {
    /// One of the three values, by the key that moves it. Nil for anything
    /// that is not a bloom's.
    public func value(of property: MotionProperty) -> Double? {
        switch property {
        case .bloomAmount: amount
        case .bloomHalation: halation
        case .bloomFringe: fringe
        default: nil
        }
    }

    /// Sets one of the three values, held inside its range. Anything that is
    /// not a bloom's changes nothing.
    public mutating func set(_ property: MotionProperty, to value: Double) {
        switch property {
        case .bloomAmount: amount = Self.held(value)
        case .bloomHalation: halation = Self.held(value)
        case .bloomFringe: fringe = Self.held(value)
        default: break
        }
    }
}

extension MotionProperty {
    /// A bloom's values, in the order its section lists them.
    public static let bloomProperties: [MotionProperty] = [.bloomAmount, .bloomHalation, .bloomFringe]

    /// One of a bloom's values.
    public var isBloom: Bool { Self.bloomProperties.contains(self) }
}

extension LayerStyle {
    /// The bloom at a place in the list, or nil when the entry there is
    /// something else.
    public func bloomEffect(at index: Int) -> BloomEffect? { effect(at: index)?.bloom }

    /// Changes one bloom in place, and nothing at all when the entry there is
    /// not a bloom.
    public mutating func updateBloomEffect(at index: Int, _ mutate: (inout BloomEffect) -> Void) {
        guard var bloom = bloomEffect(at: index) else { return }
        mutate(&bloom)
        effects[index] = .bloom(bloom)
    }

    /// The bloom that changes the picture, or nil when there is none, it is
    /// off, or every value is at nought.
    public var bloom: BloomEffect? {
        effects.compactMap(\.bloom).first(where: \.paints)
    }
}

extension LayerStyleSelection {
    /// The picked layers holding a bloom at `index`: what one Bloom row's
    /// sliders speak for.
    public func blooms(at index: Int) -> LayerStyleSelection {
        LayerStyleSelection(members: members.filter { $0.style.bloomEffect(at: index) != nil },
                            selectionCount: selectionCount)
    }
}
