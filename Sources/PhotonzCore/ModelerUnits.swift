import Foundation

// MARK: - The modelling view's units
//
// A model is kept in metres, always (`ModelerBody`): what a person picks is
// the unit it is READ and TYPED in, and how finely, as SketchUp's Model Info
// > Units does. The document keeps the choice with the modelling view's
// settings (`ModelerViewSettings.units`), so every readout beside the
// pointer, every size in the panel and every typed number speaks it.
//
// A bare number typed is in the model's unit (2500 in millimetres is 2.5 m;
// in feet and inches a bare number is inches, as a builder's tape and
// SketchUp's architectural units read it). A number with a unit of its own
// is that unit whatever the model's is, so 2' typed in a metric model is
// 609.6 mm. The snapping grid follows the unit: a round step in it.

/// The unit a model is read and typed in.
public enum ModelerUnit: String, CaseIterable, Hashable, Codable, Sendable {
    case millimetres = "mm"
    case centimetres = "cm"
    case metres = "m"
    case inches = "in"
    case feetAndInches = "ftin"

    /// The unit's name in the panel's list.
    public var title: String {
        switch self {
        case .millimetres: "Millimetres"
        case .centimetres: "Centimetres"
        case .metres: "Metres"
        case .inches: "Inches"
        case .feetAndInches: "Feet and Inches"
        }
    }

    /// What one bare typed number is, in metres.
    public var metres: Double {
        switch self {
        case .millimetres: 0.001
        case .centimetres: 0.01
        case .metres: 1
        case .inches, .feetAndInches: 0.0254
        }
    }

    /// The mark after a number in a readout; nil for feet and inches, which
    /// carry their own (8' 2 1/2").
    public var mark: String? {
        switch self {
        case .millimetres: "mm"
        case .centimetres: "cm"
        case .metres: "m"
        case .inches: "\""
        case .feetAndInches: nil
        }
    }

    /// The snapping grid's step: a round number in the unit.
    public var grid: Double {
        switch self {
        case .millimetres, .centimetres: 0.1
        case .metres: 0.25
        case .inches: 0.1524 // 6"
        case .feetAndInches: 0.3048 // 1'
        }
    }

    /// The ground grid's line spacing: a metre, or a yard of three feet,
    /// which looks as open as the metre grid at house scale.
    public var groundLine: Double {
        isImperial ? 0.9144 : 1
    }

    public var isImperial: Bool { self == .inches || self == .feetAndInches }

    /// The precisions offered, finest last. For decimal units each is a
    /// count of decimal places; for feet and inches the inch is split into
    /// 2 to the power of it (0 whole inches, 3 eighths).
    public var precisions: ClosedRange<Int> {
        switch self {
        case .millimetres: 0...2
        case .centimetres: 0...3
        case .metres: 0...4
        case .inches: 0...3
        case .feetAndInches: 0...6
        }
    }

    /// The precision a model starts with: SketchUp's defaults, a millimetre
    /// in every metric unit.
    public var defaultPrecision: Int {
        switch self {
        case .millimetres: 0
        case .centimetres: 1
        case .metres: 3
        case .inches: 2
        case .feetAndInches: 3
        }
    }
}

/// The model's unit and how finely it is read.
public struct ModelerUnits: Hashable, Codable, Sendable {
    public var unit: ModelerUnit
    /// Decimal places, or for feet and inches the inch split into 2^n
    /// (`ModelerUnit.precisions`).
    public var precision: Int

    public init(_ unit: ModelerUnit = .metres, precision: Int? = nil) {
        self.unit = unit
        self.precision = Self.held(precision ?? unit.defaultPrecision, unit)
    }

    /// A precision read back is kept inside what its unit offers.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let unit = (try? c.decodeIfPresent(String.self, forKey: .unit)).flatMap { $0.flatMap(ModelerUnit.init(rawValue:)) }
            ?? .metres
        let precision = (try? c.decodeIfPresent(Int.self, forKey: .precision)) ?? nil
        self.init(unit, precision: precision)
    }

    private static func held(_ precision: Int, _ unit: ModelerUnit) -> Int {
        min(max(precision, unit.precisions.lowerBound), unit.precisions.upperBound)
    }

    /// The same model read in another unit, at that unit's usual precision.
    public func switched(to unit: ModelerUnit) -> ModelerUnits {
        ModelerUnits(unit, precision: unit == self.unit ? precision : nil)
    }

    /// The snapping grid's step, in metres.
    public var grid: Double { unit.grid }

    // MARK: Reading

    /// A length as a number in the unit, no mark: "2500", "2.5", "98.43".
    /// Feet and inches read whole (8' 2 1/2"), as there is no bare number.
    public func number(_ metres: Double) -> String {
        if unit == .feetAndInches { return feetAndInches(metres) }
        return Self.decimal(metres / unit.metres, places: precision)
    }

    /// A length with its unit: "2.5 m", "2500 mm", "98.43\"", "8' 2 1/2\"".
    public func words(_ metres: Double) -> String {
        guard let mark = unit.mark else { return feetAndInches(metres) }
        return mark == "\"" ? number(metres) + mark : "\(number(metres)) \(mark)"
    }

    /// Several lengths sharing one mark at the end: "5 × 2 m", "0, 4, 2.6 m";
    /// in inches and feet and inches each carries its own (5" × 2").
    public func words(_ lengths: [Double], separator: String) -> String {
        words([lengths], separator: separator, between: "")
    }

    /// Groups of lengths, one mark at the very end: "0, 4, 2.6 → 5, 4, 2.6 m".
    public func words(_ groups: [[Double]], separator: String, between: String) -> String {
        guard let mark = unit.mark, mark != "\"" else {
            return groups.map { $0.map(words).joined(separator: separator) }.joined(separator: between)
        }
        return groups.map { $0.map(number).joined(separator: separator) }.joined(separator: between) + " \(mark)"
    }

    /// How finely a precision reads, for the panel's list: "0.01 m",
    /// "1 mm", "1/8\"".
    public func precisionTitle(_ p: Int) -> String {
        switch unit {
        case .feetAndInches:
            return p == 0 ? "1\"" : "1/\(1 << p)\""
        default:
            let step = p == 0 ? "1" : "0." + String(repeating: "0", count: p - 1) + "1"
            return unit.mark == "\"" ? step + "\"" : "\(step) \(unit.mark ?? "")"
        }
    }

    /// An area: square metres in a metric model (a room reads 12.5 m², not
    /// 12500000 mm²), square feet in feet and inches, square inches in
    /// inches.
    public func area(_ squareMetres: Double) -> String {
        switch unit {
        case .millimetres, .centimetres, .metres:
            return "\(Self.decimal(squareMetres, places: max(2, precision))) m²"
        case .inches:
            return "\(Self.decimal(squareMetres / (0.0254 * 0.0254), places: precision)) in²"
        case .feetAndInches:
            return "\(Self.decimal(squareMetres / (0.3048 * 0.3048), places: 2)) ft²"
        }
    }

    /// The mark after the panel's number box; nil when the box carries its
    /// own (feet and inches).
    public var fieldMark: String? {
        unit == .feetAndInches ? nil : unit == .inches ? "in" : unit.mark
    }

    // MARK: Typing

    /// The sizes typed, in metres: a bare number in this unit, a number
    /// with a unit in that one ("2'" in a metric model); nil when it does not
    /// read as sizes.
    public func values(_ text: String) -> [Double]? {
        ModelerTyped.values(text, bare: unit.metres)
    }

    /// One length typed in the panel's box, in metres; nil for anything
    /// else.
    public func length(_ text: String) -> Double? {
        guard let v = values(text), v.count == 1 else { return nil }
        return v[0]
    }

    // MARK: Spelling numbers

    static func decimal(_ v: Double, places: Int) -> String {
        let scale = pow(10, Double(places))
        var s = String(format: "%.\(places)f", (v * scale).rounded() / scale)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }

    /// 8' 2 1/2", 6", 1/8", 12', to the nearest 1/2^precision of an inch.
    func feetAndInches(_ metres: Double) -> String {
        let parts = 1 << precision
        var n = Int((abs(metres) / 0.0254 * Double(parts)).rounded())
        if n == 0 { return "0\"" }
        let sign = metres < 0 ? "-" : ""
        let perFoot = 12 * parts
        let feet = n / perFoot
        n %= perFoot
        let whole = n / parts
        var top = n % parts
        var bottom = parts
        while top > 0, top % 2 == 0 {
            top /= 2
            bottom /= 2
        }
        var inches = ""
        if whole > 0 { inches = "\(whole)" }
        if top > 0 { inches += (inches.isEmpty ? "" : " ") + "\(top)/\(bottom)" }
        if feet == 0 { return sign + inches + "\"" }
        return sign + "\(feet)'" + (inches.isEmpty ? "" : " \(inches)\"")
    }
}
