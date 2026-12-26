import Foundation

// MARK: - One viewport or four
//
// The modelling view shows one viewport or four (`pages/modeler.html`, state
// Four viewports): Top, Front and Right, flat and in Wireframe, and Iso in
// perspective, Shaded, in reading order. Each has its own view, display mode
// and what it shows; one of them is active, outlined in the accent, and is
// what View's rows, their keys and an agent's commands act on. Shown alone,
// the active one fills the view; Control Option Q splits it into four and,
// from four, shows the active one alone (Blender's Toggle Quad View). Kept
// with the document beside each viewport's camera, per model. The app draws
// what this says.

public enum ModelerLayout: String, CaseIterable, Codable, Sendable, Hashable {
    case one, four

    /// A layout by a name a person or an agent gives.
    public init?(named name: String) {
        switch name.trimmingCharacters(in: .whitespaces).lowercased() {
        case "one", "1", "single", "alone", "maximized", "maximised": self = .one
        case "four", "4", "quad", "four up", "four-up", "split": self = .four
        default: return nil
        }
    }
}

/// One viewport's way of looking: the view its camera starts at on a model
/// it has not looked at yet, how it draws the model, and what else it shows.
public struct ModelerPane: Hashable, Codable, Sendable {
    public var view: ModelerStandardView
    public var display: ModelerDisplay
    public var showsEdges: Bool
    public var showsGrid: Bool
    public var showsAxes: Bool
    public var showsGroundShadow: Bool

    public init(view: ModelerStandardView, display: ModelerDisplay, showsEdges: Bool = true, showsGrid: Bool = true,
                showsAxes: Bool = true, showsGroundShadow: Bool = true) {
        self.view = view
        self.display = display
        self.showsEdges = showsEdges
        self.showsGrid = showsGrid
        self.showsAxes = showsAxes
        self.showsGroundShadow = showsGroundShadow
    }

    /// The four, in reading order, as the mock draws them.
    public static let defaults: [ModelerPane] = [
        ModelerPane(view: .top, display: .wireframe),
        ModelerPane(view: .front, display: .wireframe),
        ModelerPane(view: .right, display: .wireframe),
        ModelerPane(view: .iso, display: .shaded),
    ]

    private enum CodingKeys: String, CodingKey { case view, display, showsEdges, showsGrid, showsAxes, showsGroundShadow }

    /// What a later app adds reads at its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        view = (try? c.decodeIfPresent(String.self, forKey: .view)).flatMap { $0.flatMap(ModelerStandardView.init(rawValue:)) } ?? .iso
        display = (try? c.decodeIfPresent(String.self, forKey: .display)).flatMap { $0.flatMap(ModelerDisplay.init(rawValue:)) } ?? .shaded
        showsEdges = try c.decodeIfPresent(Bool.self, forKey: .showsEdges) ?? true
        showsGrid = try c.decodeIfPresent(Bool.self, forKey: .showsGrid) ?? true
        showsAxes = try c.decodeIfPresent(Bool.self, forKey: .showsAxes) ?? true
        showsGroundShadow = try c.decodeIfPresent(Bool.self, forKey: .showsGroundShadow) ?? true
    }
}

extension ModelerViewSettings {

    /// How many viewports the four-up shows.
    public static let paneCount = 4
    /// The Iso one: the single viewport before there were four.
    public static let mainPane = 3

    /// The viewports drawn now, in reading order.
    public var visiblePanes: [Int] { layout == .four ? Array(0..<Self.paneCount) : [active] }

    /// Makes `pane` the one View's rows act on; out of range is ignored.
    public mutating func activate(_ pane: Int) {
        guard panes.indices.contains(pane) else { return }
        active = pane
    }

    /// Control Option Q: one splits into four; four shows the active one alone.
    public mutating func toggleLayout() {
        layout = layout == .one ? .four : .one
    }

    /// Show This Viewport Alone.
    public mutating func showAlone(_ pane: Int) {
        activate(pane)
        layout = .one
    }

    /// Which of the viewports' `cameras` a model is left at when the view
    /// closes: the one shown alone; of four, the active one if it is in
    /// perspective, else the Iso one, else any in perspective.
    public func leavingCamera(_ cameras: [ModelerCamera]) -> ModelerCamera? {
        let order = layout == .one ? [active] : [active, Self.mainPane] + visiblePanes
        let seen = order.compactMap { cameras.indices.contains($0) ? cameras[$0] : nil }
        return layout == .one ? seen.first : seen.first { !$0.parallel } ?? (cameras.indices.contains(Self.mainPane) ? cameras[Self.mainPane] : seen.first)
    }

    /// The viewport a model Done has left opens in at the angle it was left.
    public var leavingPane: Int { layout == .one ? active : Self.mainPane }

    /// The camera `pane` starts at on a model it has not looked through:
    /// its view, framing the model's box (`bounds`), or the starting camera
    /// turned to its view on an empty model.
    public func startCamera(pane: Int, bounds: (Vec3, Vec3)?) -> ModelerCamera {
        let view = panes.indices.contains(pane) ? panes[pane].view : .iso
        let camera = bounds.map { ModelerCamera.framing($0.0, $0.1) } ?? .start
        return view == .iso ? camera : camera.looking(from: view)
    }

    /// A viewport by a name an agent gives: its number in reading order (1
    /// to 4) or its place (top left, top right, bottom left, bottom right).
    public static func pane(named name: String) -> Int? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        switch key {
        case "top left": return 0
        case "top right": return 1
        case "bottom left": return 2
        case "bottom right": return 3
        default:
            guard let n = Int(key), (1...paneCount).contains(n) else { return nil }
            return n - 1
        }
    }
}

/// What a viewport's model drawing depends on beyond the body: two viewports
/// that agree on it share one drawing of the model.
public struct ModelerPaneLook: Hashable, Sendable {
    public var display: ModelerDisplay
    public var showsEdges: Bool

    public init(display: ModelerDisplay, showsEdges: Bool) {
        self.display = display
        self.showsEdges = showsEdges
    }
}

extension ModelerViewSettings {

    /// The model drawings the viewports on screen need, one per look they
    /// do not share, in reading order, and which of them each viewport
    /// draws (by pane). Four-up in Wireframe, Wireframe, Wireframe and
    /// Shaded is two drawings, not four.
    public var drawings: (looks: [ModelerPaneLook], slot: [Int: Int]) {
        var looks: [ModelerPaneLook] = []
        var slot: [Int: Int] = [:]
        for pane in visiblePanes {
            let p = panes[pane]
            // Edges are always drawn in Wireframe and X-ray, so Show ▸ Edges
            // makes no second drawing there.
            let look = ModelerPaneLook(display: p.display, showsEdges: p.display.drawsEdges(showEdges: p.showsEdges))
            if let i = looks.firstIndex(of: look) {
                slot[pane] = i
            } else {
                slot[pane] = looks.count
                looks.append(look)
            }
        }
        return (looks, slot)
    }
}
