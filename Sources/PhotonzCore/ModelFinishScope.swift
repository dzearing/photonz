import Foundation

// MARK: - Whose finish and pattern it is
//
// The modelling panel's Finish section always says whose look its rows are:
// the whole model's, or the picked face's or part's own, and on the whole
// model how many faces wear their own, so nobody reads the model's Turn as
// the top's (`materials-go-on-any-part-of-a-model-and-lie-on-i`).

/// Whose look the Finish section shows.
public enum ModelFinishScope: Hashable, Sendable {
    /// Nothing picked: the whole model's, and how many of its surfaces wear
    /// something of their own.
    case whole(differing: Int)
    /// The pick's own.
    case own(ModelFinishPick)
    /// The pick shows the whole model's.
    case shared
    /// Nothing is worn there or on the whole model.
    case unset(ModelFinishPick)

    /// The words on the Finish header.
    public var note: String {
        switch self {
        case .whole(0): "Whole model"
        case .whole(1): "Whole model, 1 face differs"
        case .whole(let n): "Whole model, \(n) faces differ"
        case .own(let pick): "This \(pick.rawValue) only"
        case .shared: "Same as model"
        case .unset(let pick): "This \(pick.rawValue)"
        }
    }
}

/// What is picked, as the Finish header says it.
public enum ModelFinishPick: String, Hashable, Sendable {
    case face, surface, panel, part, group

    /// A surface's own kind, off the name the model's file gives it.
    public init(surface name: String) {
        self = name.hasPrefix("Panel") ? .panel : (name.hasPrefix("Surface") ? .surface : .face)
    }
}

extension ModelContent {

    /// Whose look the Finish section shows for `surfaces` picked as `pick`;
    /// nil is nothing picked, the whole model.
    public func finishScope(of surfaces: [String]?, as pick: ModelFinishPick) -> ModelFinishScope {
        let whole = worn?.first { $0.surface == nil }
        guard let surfaces else {
            let here = Set(materials)
            let own = (worn ?? []).filter { entry in
                guard let name = entry.surface, here.contains(name) else { return false }
                var alike = entry
                alike.surface = nil
                return alike != whole
            }
            return .whole(differing: Set(own.compactMap(\.surface)).count)
        }
        if (worn ?? []).contains(where: { $0.surface.map(surfaces.contains) == true }) { return .own(pick) }
        return whole == nil ? .unset(pick) : .shared
    }

    /// The pattern every one of `surfaces` shows, and whether they differ.
    public func pattern(across surfaces: [String]) -> (pattern: MaterialPattern?, placement: MaterialPlacement, several: Bool) {
        let first = surfaces.first
        let pattern = pattern(for: first), placement = placement(for: first)
        let several = surfaces.dropFirst().contains { self.pattern(for: $0) != pattern || self.placement(for: $0).turn != placement.turn }
        return (pattern, placement, several)
    }

    /// Lays, changes, turns or takes off the pattern on every one of
    /// `surfaces` at once: a part's boards, lying on all its faces the way a
    /// whole model's do. A surface wearing nothing is left alone.
    public mutating func layPattern(_ change: MaterialPattern.Change?, off: Bool = false, turn: Double? = nil,
                                    shift: [Double]? = nil, on surfaces: [String]) {
        for surface in surfaces where material(for: surface) != nil || change?.surface != nil {
            var call = AgentModelScreenCall(layer: "", surface: surface, show: nil, touchesScreen: false)
            call.pattern = change
            call.takesPatternOff = off
            call.turn = turn
            call.shift = shift
            layPattern(call)
        }
    }
}
