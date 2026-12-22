import Foundation

// MARK: - What a person has in hand while sculpting
//
// The modelling view's Sculpt tool (K) swaps the tool bar for these: the
// balls a creature is roughed out with, then the brushes. Their letters are
// Blender's sculpting ones, live only while the sculpting bar is up. Shift
// smooths and Option turns a brush round whichever is in hand, so neither
// needs a button.

public enum SculptTool: String, CaseIterable, Codable, Hashable, Sendable {
    case balls
    case draw, clay, inflate
    case grab, pull
    case smooth, flatten, pinch, crease

    /// The bar's runs of buttons, a line between each: balls, what adds,
    /// what moves, what evens and cuts.
    public static let groups: [[SculptTool]] = [[.balls], [.draw, .clay, .inflate], [.grab, .pull], [.smooth, .flatten, .pinch, .crease]]

    /// The brush it lays; nil for the balls.
    public var brush: SculptBrush? {
        switch self {
        case .balls: nil
        case .draw: .draw
        case .clay: .clay
        case .inflate: .inflate
        case .grab: .grab
        case .pull: .snakeHook
        case .smooth: .smooth
        case .flatten: .flatten
        case .pinch: .pinch
        case .crease: .crease
        }
    }

    public var title: String { rawValue.capitalized }

    public var letter: Character {
        switch self {
        case .balls: "b"
        case .draw: "x"
        case .clay: "c"
        case .inflate: "i"
        case .grab: "g"
        case .pull: "k"
        case .smooth: "s"
        case .flatten: "t"
        case .pinch: "p"
        case .crease: "r"
        }
    }

    public var keyName: String { String(letter).uppercased() }

    public static func tool(forLetter letter: Character) -> SculptTool? {
        allCases.first { String($0.letter) == letter.lowercased() }
    }

    /// The tooltip's second line.
    public var detail: String {
        switch self {
        case .balls: "Drag a ball to grow the next"
        case .draw: "Raises. \u{2325} cuts in, \u{21E7} smooths"
        case .clay: "Builds up flat. \u{2325} scrapes"
        case .inflate: "Swells. \u{2325} shrinks"
        case .grab: "Drag moves the surface"
        case .pull: "Drag pulls out a horn or a limb"
        case .smooth: "Evens out bumps"
        case .flatten: "Levels the surface"
        case .pinch: "Sharpens a ridge"
        case .crease: "Cuts a line. \u{2325} raises one"
        }
    }

    public var symbol: String {
        switch self {
        case .balls: "point.3.connected.trianglepath.dotted"
        case .draw: "paintbrush.pointed"
        case .clay: "square.3.layers.3d.down.right"
        case .inflate: "circle.dashed.inset.filled"
        case .grab: "hand.draw"
        case .pull: "arrow.up.right.and.arrow.down.left"
        case .smooth: "drop"
        case .flatten: "rectangle.compress.vertical"
        case .pinch: "arrow.right.and.line.vertical.and.arrow.left"
        case .crease: "scribble.variable"
        }
    }
}

/// How a brush is set. Each brush keeps its own.
public struct SculptBrushSettings: Hashable, Codable, Sendable {
    /// The ring's width on the screen, in points: zoomed in, the same brush
    /// works finer.
    public var size: Double
    /// 0 to 1.
    public var strength: Double
    public var falloff: SculptFalloff

    public init(size: Double = 40, strength: Double = 0.5, falloff: SculptFalloff = .smooth) {
        self.size = size
        self.strength = strength
        self.falloff = falloff
    }

    public static let sizes: ClosedRange<Double> = 4...600

    /// What a brush starts as: the ones that move the surface are wide, the
    /// ones that cut a line narrow.
    public static func standard(for tool: SculptTool) -> SculptBrushSettings {
        switch tool {
        case .grab: SculptBrushSettings(size: 110, strength: 1)
        case .pull: SculptBrushSettings(size: 80, strength: 1)
        case .smooth: SculptBrushSettings(size: 80, strength: 0.5)
        case .crease: SculptBrushSettings(size: 36, strength: 0.6)
        case .pinch: SculptBrushSettings(size: 40, strength: 0.6)
        case .balls, .draw, .clay, .inflate, .flatten: SculptBrushSettings()
        }
    }

    /// `[` and `]`: the picture's own steps, a point at a time when small
    /// and by a tenth when large.
    public mutating func grow(_ up: Bool) {
        let step = max(1, (size / 10).rounded())
        size = min(max(size + (up ? step : -step), Self.sizes.lowerBound), Self.sizes.upperBound)
    }
}

/// The sculpting tools as they are set now.
public struct SculptDesk: Hashable, Codable, Sendable {
    public var tool: SculptTool
    private var kept: [SculptTool: SculptBrushSettings]
    /// Everything done on one side is done on the other.
    public var mirror: Bool
    /// How long a line the brush is towed on, 0 to 1 of twice its width.
    public var steady: Double
    /// The brush taken up when the skin is made.
    private var lastBrush: SculptTool

    public init() {
        tool = .balls
        kept = [:]
        mirror = true
        steady = 0
        lastBrush = .draw
    }

    /// The tool in hand's settings.
    public var settings: SculptBrushSettings {
        get { settings(for: tool) }
        set { kept[tool] = newValue }
    }

    public func settings(for tool: SculptTool) -> SculptBrushSettings { kept[tool] ?? .standard(for: tool) }

    public mutating func take(_ next: SculptTool) {
        tool = next
        if next != .balls { lastBrush = next }
    }

    /// Make Skin: the balls put down, the last brush used taken up.
    public mutating func takeBrush() { tool = lastBrush }

    /// Which brush a press lays: Shift smooths with any brush in hand.
    public func brush(shift: Bool) -> SculptTool? {
        guard tool != .balls else { return nil }
        return shift ? .smooth : tool
    }

    /// The stroke a press at `metresPerPoint` begins. Shift smooths at the
    /// hand's own size with Smooth's strength; Option turns the brush round.
    /// Its triangles are an eighth of its radius, never coarser than the
    /// sculpt's own `detail`: a smaller brush cuts finer.
    public func stroke(metresPerPoint: Double, detail: Double? = nil, shift: Bool = false, option: Bool = false) -> SculptStroke? {
        guard let laid = brush(shift: shift), let brush = laid.brush else { return nil }
        let own = settings, with = settings(for: laid)
        let radius = max(own.size / 2 * metresPerPoint, 1e-5)
        return SculptStroke(brush: brush, path: [], radius: radius, strength: with.strength, invert: option, falloff: with.falloff,
                            symmetry: mirror ? .x : [], detail: min(detail ?? .infinity, radius / 8))
    }

    /// The line the brush is towed on, metres.
    public func line(radius: Double) -> Double { steady * radius * 4 }
}

extension ModelerCamera {
    /// How many metres one point on the screen is at `point`, in a view
    /// `height` points tall.
    public func metresPerPoint(at point: Vec3, height: Double) -> Double {
        guard height > 0 else { return 0 }
        let deep = parallel ? distance : max((point - eye).dot(forward), 1e-6)
        return halfHeightAtTarget / max(distance, 1e-9) * deep * 2 / height
    }
}
