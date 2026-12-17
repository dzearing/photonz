import Foundation

// MARK: - Wood that reads as a particular wood
//
// Task `realistic-wood-species-grain-cuts-and-finishes-p`. Boards (`stripes`
// with grain) and growth rings (`rings`) can say which wood they are: a
// species, how the log was cut, and its figure. Each species is a handful of
// numbers measured off the real thing (its pale and dark wood, how far apart
// its growth rings are, how strong its rays, pores and late wood are, how
// knotty it is, how much one board differs from the next), never a picture,
// and the shader grows the grain from them (`pzWood` in
// `MaterialPatternShader`): rings round a heart, rays as thin radial sheets,
// pores in the early wood, knots as branches out of the heart. So every
// species is sharp at any distance and costs nothing to ship.

/// Which wood.
public enum WoodSpecies: String, CaseIterable, Hashable, Codable, Sendable {
    case redOak = "red-oak"
    case whiteOak = "white-oak"
    case walnut
    case maple
    case cherry
    case ash
    case pine
    case douglasFir = "douglas-fir"
    case teak
    case mahogany
    case birch
    case hickory
    case bamboo
    case reclaimed
    case weatheredGrey = "weathered-grey"

    public var title: String {
        switch self {
        case .redOak: "Red Oak"
        case .whiteOak: "White Oak"
        case .walnut: "Walnut"
        case .maple: "Maple"
        case .cherry: "Cherry"
        case .ash: "Ash"
        case .pine: "Pine"
        case .douglasFir: "Douglas Fir"
        case .teak: "Teak"
        case .mahogany: "Mahogany"
        case .birch: "Birch"
        case .hickory: "Hickory"
        case .bamboo: "Bamboo"
        case .reclaimed: "Reclaimed"
        case .weatheredGrey: "Weathered Grey"
        }
    }

    /// A species as a person or an agent says it, loosely.
    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        if let exact = WoodSpecies(rawValue: key) {
            self = exact
            return
        }
        let loose: [String: WoodSpecies] = [
            "oak": .whiteOak, "redoak": .redOak, "whiteoak": .whiteOak, "fir": .douglasFir, "douglas": .douglasFir,
            "doug-fir": .douglasFir, "weathered": .weatheredGrey, "weathered-gray": .weatheredGrey, "grey": .weatheredGrey,
            "gray": .weatheredGrey, "driftwood": .weatheredGrey, "barnwood": .reclaimed, "barn-wood": .reclaimed,
            "salvaged": .reclaimed, "black-walnut": .walnut, "hard-maple": .maple, "sugar-maple": .maple,
            "american-cherry": .cherry, "spruce": .pine, "pinewood": .pine, "white-ash": .ash,
        ]
        guard let hit = loose[key] else { return nil }
        self = hit
    }

    /// What the species is made of, as the shader reads it.
    public struct Numbers: Hashable, Sendable {
        /// The early wood's colour, the pale part of each ring, #RRGGBB.
        public var lightHex: String
        /// The late wood's, the dark line of each ring.
        public var darkHex: String
        /// Metres between growth rings.
        public var grain: Double
        /// How strong the rays are, 0 to 1: the flecks quarter sawn oak shows.
        public var rays: Double
        /// How open the pores are, 0 to 1: the dark dashes of oak and ash.
        public var pores: Double
        /// How hard the late wood's line is, 0 (a soft swell) to 1 (a sharp
        /// dark band, as in fir).
        public var late: Double
        /// How much one board differs from the next, 0 to 1.
        public var spread: Double
        /// How knotty a usual grade is, 0 (clear) to 1 (rustic).
        public var knots: Double
        /// Bamboo's nodes, dark bands across each strip, in place of knots.
        public var nodes: Bool = false
        /// Wear: 0 none, 1 reclaimed (nail holes, checks), 2 weathered (grain
        /// raised, silvered, checks).
        public var worn: Int = 0
    }

    public var numbers: Numbers {
        switch self {
        case .redOak:
            Numbers(lightHex: "#D3A27C", darkHex: "#93593A", grain: 0.0035, rays: 0.55, pores: 1, late: 0.5,
                    spread: 0.35, knots: 0.2)
        case .whiteOak:
            Numbers(lightHex: "#CDAA7E", darkHex: "#80603C", grain: 0.003, rays: 1, pores: 0.8, late: 0.45,
                    spread: 0.3, knots: 0.2)
        case .walnut:
            Numbers(lightHex: "#8C6446", darkHex: "#3F2718", grain: 0.004, rays: 0.1, pores: 0.5, late: 0.25,
                    spread: 0.5, knots: 0.15)
        case .maple:
            Numbers(lightHex: "#EAD5B1", darkHex: "#C7A47A", grain: 0.003, rays: 0.15, pores: 0.05, late: 0.2,
                    spread: 0.18, knots: 0.05)
        case .cherry:
            Numbers(lightHex: "#C88B60", darkHex: "#8A4E31", grain: 0.003, rays: 0.1, pores: 0.1, late: 0.25,
                    spread: 0.35, knots: 0.05)
        case .ash:
            Numbers(lightHex: "#DDC6A0", darkHex: "#9A7A52", grain: 0.005, rays: 0.1, pores: 1, late: 0.55,
                    spread: 0.2, knots: 0.1)
        case .pine:
            Numbers(lightHex: "#E7C793", darkHex: "#B4783C", grain: 0.006, rays: 0, pores: 0, late: 0.8,
                    spread: 0.3, knots: 1)
        case .douglasFir:
            Numbers(lightHex: "#E2B386", darkHex: "#9C572C", grain: 0.004, rays: 0, pores: 0, late: 0.95,
                    spread: 0.3, knots: 0.4)
        case .teak:
            Numbers(lightHex: "#BA8A55", darkHex: "#77522A", grain: 0.005, rays: 0.05, pores: 0.5, late: 0.3,
                    spread: 0.3, knots: 0.05)
        case .mahogany:
            Numbers(lightHex: "#A65B3B", darkHex: "#6C3320", grain: 0.006, rays: 0.1, pores: 0.4, late: 0.15,
                    spread: 0.25, knots: 0.02)
        case .birch:
            Numbers(lightHex: "#E5CEA4", darkHex: "#C2A177", grain: 0.003, rays: 0.05, pores: 0.05, late: 0.2,
                    spread: 0.15, knots: 0.1)
        case .hickory:
            Numbers(lightHex: "#E3C8A0", darkHex: "#8B6340", grain: 0.004, rays: 0.1, pores: 0.9, late: 0.5,
                    spread: 0.9, knots: 0.2)
        case .bamboo:
            Numbers(lightHex: "#E2C38D", darkHex: "#BF975C", grain: 0.0012, rays: 0, pores: 0.3, late: 0.3,
                    spread: 0.15, knots: 0, nodes: true)
        case .reclaimed:
            Numbers(lightHex: "#AF8961", darkHex: "#5C4027", grain: 0.004, rays: 0.4, pores: 0.7, late: 0.5,
                    spread: 0.8, knots: 0.5, worn: 1)
        case .weatheredGrey:
            Numbers(lightHex: "#AAA59C", darkHex: "#5E5A53", grain: 0.005, rays: 0, pores: 0.3, late: 0.6,
                    spread: 0.3, knots: 0.4, worn: 2)
        }
    }
}

/// How a board was cut from its log, which decides what its face shows.
public enum WoodCut: String, CaseIterable, Hashable, Codable, Sendable {
    /// Through the log flat: wide arches of grain (cathedrals).
    case plain
    /// Square to the rings: straight close lines, and oak's ray flecks.
    case quarter
    /// Between the two: straight lines, no flecks.
    case rift
    /// Across the log: the rings themselves, as a butcher block shows.
    case end

    public var title: String {
        switch self {
        case .plain: "Plain Sawn"
        case .quarter: "Quarter Sawn"
        case .rift: "Rift Sawn"
        case .end: "End Grain"
        }
    }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        let words = key.split(separator: " ").map(String.init)
        guard let first = words.first else { return nil }
        let loose: [String: WoodCut] = ["plain": .plain, "flat": .plain, "crown": .plain, "quarter": .quarter,
                                        "quartersawn": .quarter, "quartered": .quarter, "rift": .rift,
                                        "riftsawn": .rift, "end": .end, "endgrain": .end, "butcher": .end]
        guard let hit = loose[first] ?? loose[words.joined()] else { return nil }
        self = hit
    }
}

/// A board's figure: what a few logs grow beyond plain grain.
public enum WoodFigure: String, CaseIterable, Hashable, Codable, Sendable {
    case none
    /// Wavy fibres: bands across the grain that shimmer as the light moves
    /// (tiger, fiddleback).
    case curly
    /// Swirling grain round clusters of tiny eyes.
    case burl

    public var title: String {
        switch self {
        case .none: "Straight"
        case .curly: "Curly"
        case .burl: "Burl"
        }
    }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let loose: [String: WoodFigure] = ["none": .none, "plain": .none, "straight": .none, "curly": .curly,
                                           "tiger": .curly, "fiddleback": .curly, "flame": .curly, "wavy": .curly,
                                           "burl": .burl, "burr": .burl, "burled": .burl]
        guard let hit = loose[key] else { return nil }
        self = hit
    }
}

/// Which wood boards or rings are, and how it was cut.
public struct WoodLook: Hashable, Codable, Sendable {
    public var species: WoodSpecies
    public var cut: WoodCut
    public var figure: WoodFigure
    /// How knotty, 0 (clear) to 1 (rustic); nil is the species' usual grade.
    public var knots: Double?

    public init(species: WoodSpecies, cut: WoodCut = .plain, figure: WoodFigure = .none, knots: Double? = nil) {
        self.species = species
        self.cut = cut
        self.figure = figure
        self.knots = knots
    }

    public var bounded: WoodLook {
        var w = self
        if let k = knots { w.knots = k.isFinite ? min(max(k, 0), 1) : (k == .infinity ? 1 : 0) }
        return w
    }

    /// How knotty it is drawn.
    public var knotAmount: Double { bounded.knots ?? species.numbers.knots }

    /// The species a material's own wood is nearest: a dark varnished wood
    /// reads as walnut, anything else as oak.
    public static func species(for material: NaturalMaterial?) -> WoodSpecies {
        material == .varnishedWood ? .walnut : .whiteOak
    }
}

extension MaterialPattern {
    /// The kinds a wood look goes on.
    public static let woodKinds: Set<Kind> = [.stripes, .rings]

    /// An end-grain block's length to its width.
    static let endGrainStretch = 1.0

    /// `self` as `look`'s wood: its dark wood for the grain at full contrast,
    /// its ring spacing, and for end grain, blocks about as long as wide.
    mutating func takeWood(_ look: WoodLook, from old: WoodLook?, on material: NaturalMaterial?) {
        let n = look.species.numbers
        if old?.species != look.species {
            colorHex = n.darkHex
            contrast = 1
            if kind == .rings { size = n.grain } else { grain = n.grain }
        }
        if kind == .stripes, old?.cut != look.cut {
            if look.cut == .end {
                stretch = Self.endGrainStretch
            } else if old?.cut == .end || stretch <= 2 {
                stretch = material.map { Kind.stripes.trueSize(on: $0).stretch ?? 11.8 } ?? 11.8
            }
        }
        wood = look
    }
}
