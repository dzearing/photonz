import Foundation

// MARK: - How the modelling view draws a model
//
// The display mode the viewport header and View ▸ Display pick
// (`pages/modeler.html`): Wireframe draws every edge, hidden ones dashed and
// dimmer, and no faces; Shaded draws plain lit solid with its edges on or
// off; Textured draws each face's colour, finish and picture as the
// real-light picture does; X-ray draws the faces see-through, so an edge
// behind one can be seen and picked. Kept with the document
// (`PhotonzDocument.modelerView`) with what else the view shows, so a model
// opens the way it was last looked at. The app draws what this says.

public enum ModelerDisplay: String, CaseIterable, Codable, Sendable, Hashable {
    case wireframe, shaded, textured, xray

    /// The menu row's and the header's words.
    public var title: String {
        switch self {
        case .wireframe: "Wireframe"
        case .shaded: "Shaded"
        case .textured: "Textured"
        case .xray: "X-ray"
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
        }
    }

    /// Its menu row's symbol.
    public var symbol: String {
        switch self {
        case .wireframe: "cube"
        case .shaded: "cube.fill"
        case .textured: "photo"
        case .xray: "cube.transparent"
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
        guard let found = Self.allCases.first(where: { $0.rawValue == key }) else { return nil }
        self = found
    }

    /// Faces are drawn at all.
    public var drawsFaces: Bool { self != .wireframe }
    /// Faces are drawn see-through, edges behind them showing.
    public var facesSeeThrough: Bool { self == .xray }
    /// Edges hidden behind a face are drawn, dashed and dimmer.
    public var showsHiddenEdges: Bool { self == .wireframe || self == .xray }
    /// Faces wear their materials and pictures.
    public var wearsMaterials: Bool { self == .textured }
    /// Nothing hides an edge from the pointer: it can be picked through a
    /// face.
    public var picksThroughFaces: Bool { showsHiddenEdges }

    /// Edges are drawn: always in Wireframe and X-ray, where they are what
    /// there is to see; in Shaded and Textured as Show ▸ Edges says.
    public func drawsEdges(showEdges: Bool) -> Bool { showsHiddenEdges || showEdges }
}

/// How the modelling view looks at the model, kept with the document: the
/// display mode, what else is shown, and each model's views
/// (`ModelerViews.swift`).
public struct ModelerViewSettings: Hashable, Codable, Sendable {
    public var display: ModelerDisplay
    /// The model's edges in Shaded and Textured.
    public var showsEdges: Bool
    /// The ground's metre grid.
    public var showsGrid: Bool
    /// The three axes through the origin.
    public var showsAxes: Bool
    /// The model's soft shadow on the ground, in Shaded and Textured.
    public var showsGroundShadow: Bool
    /// Each model's last camera and saved views, by its layer's id.
    public var views: [String: ModelerModelViews]

    public init(display: ModelerDisplay = .shaded, showsEdges: Bool = true, showsGrid: Bool = true,
                showsAxes: Bool = true, showsGroundShadow: Bool = true, views: [String: ModelerModelViews] = [:]) {
        self.display = display
        self.showsEdges = showsEdges
        self.showsGrid = showsGrid
        self.showsAxes = showsAxes
        self.showsGroundShadow = showsGroundShadow
        self.views = views
    }

    private enum CodingKeys: String, CodingKey {
        case display, showsEdges, showsGrid, showsAxes, showsGroundShadow, views
    }

    /// A setting a later app added reads at its default, and a mode this app
    /// does not know reads as Shaded, rather than failing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent(String.self, forKey: .display)
        display = raw.flatMap(ModelerDisplay.init(rawValue:)) ?? .shaded
        showsEdges = try c.decodeIfPresent(Bool.self, forKey: .showsEdges) ?? true
        showsGrid = try c.decodeIfPresent(Bool.self, forKey: .showsGrid) ?? true
        showsAxes = try c.decodeIfPresent(Bool.self, forKey: .showsAxes) ?? true
        showsGroundShadow = try c.decodeIfPresent(Bool.self, forKey: .showsGroundShadow) ?? true
        views = (try? c.decodeIfPresent([String: ModelerModelViews].self, forKey: .views)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(display, forKey: .display)
        try c.encode(showsEdges, forKey: .showsEdges)
        try c.encode(showsGrid, forKey: .showsGrid)
        try c.encode(showsAxes, forKey: .showsAxes)
        try c.encode(showsGroundShadow, forKey: .showsGroundShadow)
        if !views.isEmpty { try c.encode(views, forKey: .views) }
    }
}

// MARK: Hidden edges, dashed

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
