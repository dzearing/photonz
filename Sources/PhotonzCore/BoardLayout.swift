import Foundation

// MARK: - How a floor's boards are laid
//
// Task `realistic-wood-species-grain-cuts-and-finishes-p`. One setting on a
// surface, not a board modelled at a time: `pzBoardAt` in the pattern shader
// says which board a point is on, and each board then grows its own slice of
// grain along its own length.

/// The patterns floors are laid in.
public enum BoardLayout: String, CaseIterable, Hashable, Codable, Sendable {
    /// Straight boards of random lengths, no two joints side by side.
    case plank
    /// The same, boards 22 cm wide.
    case widePlank = "wide-plank"
    /// Short boards at 45 degrees, each butting the side of the next.
    case herringbone
    /// The same zigzag with ends cut at 45 degrees, meeting in straight lines.
    case chevron
    /// Squares of boards, each turned from the next.
    case basketweave
    /// Square panels: a lattice woven at 45 degrees inside a frame.
    case versailles
    /// Blocks stood on end, their rings showing.
    case block

    public var title: String {
        switch self {
        case .plank: "Plank"
        case .widePlank: "Wide Plank"
        case .herringbone: "Herringbone"
        case .chevron: "Chevron"
        case .basketweave: "Basketweave"
        case .versailles: "Versailles"
        case .block: "End Grain Block"
        }
    }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        let loose: [String: BoardLayout] = [
            "straight": .plank, "planks": .plank, "wide": .widePlank, "wide-planks": .widePlank, "fishbone": .chevron,
            "hungarian-point": .chevron, "parquet": .basketweave, "basket-weave": .basketweave, "basket": .basketweave,
            "mosaic": .basketweave, "parquet-de-versailles": .versailles, "end-grain": .block,
            "end-grain-block": .block, "blocks": .block,
        ]
        guard let hit = BoardLayout(rawValue: key) ?? loose[key] else { return nil }
        self = hit
    }

    /// What `pzBoardAt` calls it; 0 is straight boards.
    public var code: Int {
        switch self {
        case .plank, .widePlank, .block: 0
        case .herringbone: 1
        case .chevron: 2
        case .basketweave: 3
        case .versailles: 4
        }
    }

    /// A usual board of it, in metres across, and how many of its widths long.
    public var usual: (size: Double, stretch: Double) {
        switch self {
        case .plank: (0.14, 11.8)
        case .widePlank: (0.22, 10)
        case .herringbone: (0.09, 5)
        case .chevron: (0.09, 6)
        case .basketweave: (0.07, 5)
        case .versailles: (0.09, 5)
        case .block: (0.09, 1)
        }
    }
}

extension MaterialPattern {
    /// `self` with its boards laid as `new`, at that layout's usual size; a
    /// block floor stands its boards on end, any other lays them flat again.
    mutating func takeLayout(_ new: BoardLayout, on material: NaturalMaterial?) {
        kind = .stripes
        if layout != new {
            size = new.usual.size
            stretch = new.usual.stretch
        }
        if new == .block {
            wood?.cut = .end
        } else if layout == .block, wood?.cut == .end {
            wood?.cut = .plain
        }
        layout = new
    }
}
