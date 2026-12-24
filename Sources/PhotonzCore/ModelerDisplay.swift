import Foundation

// MARK: - How the modelling view draws a model
//
// The display mode the viewport header and View ▸ Display pick
// (`pages/modeler.html`): Wireframe draws every edge, hidden ones dotted and
// dimmer, and no faces; Shaded draws plain lit solid with its edges on or
// off; Textured draws each face's colour, finish and picture as the
// real-light picture does; X-ray draws the faces see-through, so an edge
// behind one can be seen and picked; Rendered traces it as the picture will
// be, under its sun and sky. Kept with the document
// (`PhotonzDocument.modelerView`) with what else the view shows, so a model
// opens the way it was last looked at. The app draws what this says.

public enum ModelerDisplay: String, CaseIterable, Codable, Sendable, Hashable {
    case wireframe, shaded, textured, xray, rendered

    /// The menu row's and the header's words.
    public var title: String {
        switch self {
        case .wireframe: "Wireframe"
        case .shaded: "Shaded"
        case .textured: "Textured"
        case .xray: "X-ray"
        case .rendered: "Rendered"
        }
    }

    /// The digit it takes with Control, in menu order (UX-PATTERNS §7, the
    /// modelling view's keys).
    public var keyDigit: Character {
        switch self {
        case .wireframe: "1"
        case .shaded: "2"
        case .textured: "3"
        case .xray: "4"
        case .rendered: "5"
        }
    }

    /// Its menu row's symbol.
    public var symbol: String {
        switch self {
        case .wireframe: "cube"
        case .shaded: "cube.fill"
        case .textured: "photo"
        case .xray: "cube.transparent"
        case .rendered: "sun.max"
        }
    }

    /// A mode by a name a person or an agent gives: its title or raw name,
    /// any case, with or without the hyphen, or "wire".
    public init?(named name: String) {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "-", with: "")
        if key == "wire" {
            self = .wireframe
            return
        }
        if key == "render" {
            self = .rendered
            return
        }
        guard let found = Self.allCases.first(where: { $0.rawValue == key }) else { return nil }
        self = found
    }

    /// Faces are drawn at all.
    public var drawsFaces: Bool { self != .wireframe }
    /// Faces are drawn see-through, edges behind them showing.
    public var facesSeeThrough: Bool { self == .xray }
    /// Edges hidden behind a face are drawn, dotted and dimmer.
    public var showsHiddenEdges: Bool { self == .wireframe || self == .xray }
    /// Faces wear their materials and pictures. Rendered does too: it is what
    /// shows while the view moves, until the light is traced.
    public var wearsMaterials: Bool { self == .textured || self == .rendered }
    /// The picture is traced as it will be, by the sun, the sky and its lamps.
    public var isTraced: Bool { self == .rendered }
    /// Nothing hides an edge from the pointer: it can be picked through a
    /// face.
    public var picksThroughFaces: Bool { showsHiddenEdges }

    /// Edges are drawn: always in Wireframe and X-ray, where they are what
    /// there is to see; in Shaded and Textured as Show ▸ Edges says.
    public func drawsEdges(showEdges: Bool) -> Bool { showsHiddenEdges || showEdges }
}

/// How the modelling view looks at the model, kept with the document: one
/// viewport or four, each viewport's display mode and what else it shows
/// (`ModelerLayout.swift`), which one is active, and each model's views
/// (`ModelerViews.swift`). The display mode and Show rows read and write the
/// active viewport's.
public struct ModelerViewSettings: Hashable, Codable, Sendable {
    /// The four viewports' looks, in reading order (`ModelerPane.defaults`).
    public var panes: [ModelerPane]
    /// One viewport (the active one, alone) or all four.
    public var layout: ModelerLayout
    /// The viewport View's rows act on, outlined in four-up.
    public internal(set) var active: Int
    /// Each model's viewports' last cameras and saved views, by its layer's id.
    public var views: [String: ModelerModelViews]
    /// The tape measure's guides, in every viewport (View ▸ Show ▸ Guides):
    /// hidden, they are neither drawn nor drawn to.
    public var showsGuides = true
    /// The document's blueprints, in the viewports that show them (View ▸
    /// Show ▸ Blueprints, `ModelerBlueprint`).
    public var showsBlueprints = true
    /// Inside a part, everything else hidden rather than drawn faint (View ▸
    /// Show ▸ Hide Rest of Model, SketchUp's): hidden, it is neither drawn
    /// nor drawn on nor snapped to.
    public var hidesRestOfModel = false
    /// The unit sizes are read and typed in, and how finely
    /// (`ModelerUnits`): the document's, for every model in it.
    public var units = ModelerUnits()

    public init(display: ModelerDisplay = .shaded, showsEdges: Bool = true, showsGrid: Bool = true,
                showsAxes: Bool = true, showsGroundShadow: Bool = true, views: [String: ModelerModelViews] = [:]) {
        panes = ModelerPane.defaults
        layout = .one
        active = Self.mainPane
        self.views = views
        self.display = display
        self.showsEdges = showsEdges
        self.showsGrid = showsGrid
        self.showsAxes = showsAxes
        self.showsGroundShadow = showsGroundShadow
    }

    /// The active viewport's display mode.
    public var display: ModelerDisplay {
        get { panes[active].display }
        set { panes[active].display = newValue }
    }
    /// The model's edges in Shaded and Textured, in the active viewport.
    public var showsEdges: Bool {
        get { panes[active].showsEdges }
        set { panes[active].showsEdges = newValue }
    }
    /// The ground's metre grid, in the active viewport.
    public var showsGrid: Bool {
        get { panes[active].showsGrid }
        set { panes[active].showsGrid = newValue }
    }
    /// The three axes through the origin, in the active viewport.
    public var showsAxes: Bool {
        get { panes[active].showsAxes }
        set { panes[active].showsAxes = newValue }
    }
    /// The model's soft shadow on the ground, in Shaded and Textured, in the
    /// active viewport.
    public var showsGroundShadow: Bool {
        get { panes[active].showsGroundShadow }
        set { panes[active].showsGroundShadow = newValue }
    }

    private enum CodingKeys: String, CodingKey {
        case display, showsEdges, showsGrid, showsAxes, showsGroundShadow, views, panes, layout, active, showsGuides, units
        case showsBlueprints, hidesRestOfModel
    }

    /// A setting a later app added reads at its default, and a mode this app
    /// does not know reads as Shaded, rather than failing the whole file. A
    /// file from before four viewports reads as one, its settings the Iso
    /// viewport's.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let read = (try? c.decodeIfPresent([ModelerPane].self, forKey: .panes)) ?? nil
        let whole = read.map { $0.count == Self.paneCount } ?? false
        panes = whole ? (read ?? ModelerPane.defaults) : ModelerPane.defaults
        layout = (try? c.decodeIfPresent(String.self, forKey: .layout)).flatMap { $0.flatMap(ModelerLayout.init(rawValue:)) } ?? .one
        let index = (try? c.decodeIfPresent(Int.self, forKey: .active)) ?? nil
        active = index.flatMap { (0..<Self.paneCount).contains($0) ? $0 : nil } ?? Self.mainPane
        views = (try? c.decodeIfPresent([String: ModelerModelViews].self, forKey: .views)) ?? [:]
        showsGuides = ((try? c.decodeIfPresent(Bool.self, forKey: .showsGuides)) ?? nil) ?? true
        showsBlueprints = ((try? c.decodeIfPresent(Bool.self, forKey: .showsBlueprints)) ?? nil) ?? true
        hidesRestOfModel = ((try? c.decodeIfPresent(Bool.self, forKey: .hidesRestOfModel)) ?? nil) ?? false
        units = ((try? c.decodeIfPresent(ModelerUnits.self, forKey: .units)) ?? nil) ?? ModelerUnits()
        if !whole {
            let raw = try c.decodeIfPresent(String.self, forKey: .display)
            display = raw.flatMap(ModelerDisplay.init(rawValue:)) ?? .shaded
            showsEdges = try c.decodeIfPresent(Bool.self, forKey: .showsEdges) ?? true
            showsGrid = try c.decodeIfPresent(Bool.self, forKey: .showsGrid) ?? true
            showsAxes = try c.decodeIfPresent(Bool.self, forKey: .showsAxes) ?? true
            showsGroundShadow = try c.decodeIfPresent(Bool.self, forKey: .showsGroundShadow) ?? true
        }
    }

    /// The active viewport's settings are written where an app from before
    /// four viewports looks for them, the four after them.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(display, forKey: .display)
        try c.encode(showsEdges, forKey: .showsEdges)
        try c.encode(showsGrid, forKey: .showsGrid)
        try c.encode(showsAxes, forKey: .showsAxes)
        try c.encode(showsGroundShadow, forKey: .showsGroundShadow)
        if !views.isEmpty { try c.encode(views, forKey: .views) }
        try c.encode(panes, forKey: .panes)
        if layout != .one { try c.encode(layout, forKey: .layout) }
        if active != Self.mainPane { try c.encode(active, forKey: .active) }
        if !showsGuides { try c.encode(showsGuides, forKey: .showsGuides) }
        if !showsBlueprints { try c.encode(showsBlueprints, forKey: .showsBlueprints) }
        if hidesRestOfModel { try c.encode(hidesRestOfModel, forKey: .hidesRestOfModel) }
        if units != ModelerUnits() { try c.encode(units, forKey: .units) }
    }
}

// MARK: Dashed guides

extension ModelerDisplay {
    /// `runs` cut into dashes `length` long with gaps as long, each run's
    /// first dash at its start; a dash that reaches a bend (a corner, or a
    /// step round a curved edge) bends with it, so it is one run of points.
    /// At most `limit` dashes, so a huge model seen from far stays cheap.
    public static func dashes(_ runs: [[Vec3]], length: Double, limit: Int = 200_000) -> [[Vec3]] {
        guard length > 0 else { return [] }
        var out: [[Vec3]] = []
        for run in runs where run.count > 1 {
            var phase = 0.0 // how far into the current dash or gap
            var on = true
            var dash: [Vec3] = [run[0]]
            for i in 0..<(run.count - 1) {
                let a = run[i], b = run[i + 1]
                let span = (b - a).length
                guard span > 1e-12 else { continue }
                let dir = (b - a) * (1 / span)
                var t = 0.0
                while span - t > 1e-12 {
                    let step = min(length - phase, span - t)
                    t += step
                    phase += step
                    let p = a + dir * t
                    if on { dash.append(p) }
                    if length - phase <= 1e-12 {
                        if on {
                            out.append(dash)
                            if out.count >= limit { return out }
                        } else {
                            dash = [p]
                        }
                        on.toggle()
                        phase = 0
                    }
                }
            }
            if on, dash.count > 1 {
                out.append(dash)
                if out.count >= limit { return out }
            }
        }
        return out
    }
}
