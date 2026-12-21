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
        /// How strong the thin dark line at each year's end is, 0 to 1:
        /// cherry's and walnut's fine drawn arches.
        public var line: Double = 0.3
        /// How much each year darkens slowly toward its end, 0 to 1.
        public var swell: Double = 0.2
        /// How strong the fine streaks along the grain are, 0 to 1.
        public var fibre: Double = 0.5
        /// How fast its logs narrow: how many rings come up through a plain
        /// sawn face in one ring's width of board (0.02 is an arch every
        /// 50 rings or so).
        public var taper: Double = 0.02
        /// How much its rings wander, 0 (straight as fir) to 2 (birch).
        public var wander: Double = 0.8
        /// Dark mineral streaks through a few years, 0 to 1: walnut, teak.
        public var streaks: Double = 0
    }

    public var numbers: Numbers {
        switch self {
        case .redOak:
            Numbers(lightHex: "#C7AC90", darkHex: "#7C614A", grain: 0.0032, rays: 0.45, pores: 1, late: 0.2,
                    spread: 0.24, knots: 0.15, line: 0.6, swell: 0.45, fibre: 0.7,
                    taper: 0.026, wander: 0.7, streaks: 0)
        case .whiteOak:
            Numbers(lightHex: "#CBA888", darkHex: "#937557", grain: 0.004, rays: 0.9, pores: 0.5, late: 0.12,
                    spread: 0.2, knots: 0.12, line: 0.25, swell: 0.35, fibre: 0.32,
                    taper: 0.02, wander: 1.6, streaks: 0.12)
        case .walnut:
            Numbers(lightHex: "#7F634F", darkHex: "#39271D", grain: 0.006, rays: 0.08, pores: 0.35, late: 0.05,
                    spread: 0.26, knots: 0.04, line: 0.4, swell: 0.7, fibre: 0.4,
                    taper: 0.016, wander: 3, streaks: 0.5)
        case .maple:
            Numbers(lightHex: "#E8D3AC", darkHex: "#AE8C62", grain: 0.0036, rays: 0.12, pores: 0.04, late: 0.04,
                    spread: 0.14, knots: 0.04, line: 0.55, swell: 0.2, fibre: 0.5,
                    taper: 0.028, wander: 1.3, streaks: 0.12)
        case .cherry:
            Numbers(lightHex: "#C48F69", darkHex: "#91593A", grain: 0.0044, rays: 0.1, pores: 0.05, late: 0.03,
                    spread: 0.18, knots: 0.2, line: 0.65, swell: 0.25, fibre: 0.3,
                    taper: 0.018, wander: 2.4, streaks: 0.1)
        case .ash:
            Numbers(lightHex: "#D5B99F", darkHex: "#7E644E", grain: 0.0027, rays: 0.06, pores: 0.45, late: 0.2,
                    spread: 0.18, knots: 0.06, line: 0.85, swell: 0.2, fibre: 0.5,
                    taper: 0.03, wander: 1.3, streaks: 0.02)
        case .pine:
            Numbers(lightHex: "#E4C592", darkHex: "#B27A42", grain: 0.0036, rays: 0, pores: 0, late: 0.42,
                    spread: 0.26, knots: 1, line: 0.35, swell: 0.4, fibre: 0.5,
                    taper: 0.022, wander: 0.45, streaks: 0)
        case .douglasFir:
            Numbers(lightHex: "#DBB085", darkHex: "#96582F", grain: 0.0028, rays: 0, pores: 0, late: 0.5,
                    spread: 0.24, knots: 0.3, line: 0.55, swell: 0.35, fibre: 0.45,
                    taper: 0.026, wander: 0.35, streaks: 0)
        case .teak:
            Numbers(lightHex: "#B78659", darkHex: "#54352A", grain: 0.0056, rays: 0.05, pores: 0.35, late: 0.08,
                    spread: 0.26, knots: 0.08, line: 0.85, swell: 0.3, fibre: 0.42,
                    taper: 0.014, wander: 1.6, streaks: 0.4)
        case .mahogany:
            Numbers(lightHex: "#A56B53", darkHex: "#6F3D2C", grain: 0.009, rays: 0.1, pores: 0.45, late: 0.03,
                    spread: 0.16, knots: 0.06, line: 0.12, swell: 0.35, fibre: 0.42,
                    taper: 0.012, wander: 2.6, streaks: 0.08)
        case .birch:
            Numbers(lightHex: "#E3CDA6", darkHex: "#B99166", grain: 0.003, rays: 0.05, pores: 0.08, late: 0.05,
                    spread: 0.13, knots: 0.12, line: 0.35, swell: 0.12, fibre: 0.4,
                    taper: 0.036, wander: 1.7, streaks: 0.1)
        case .hickory:
            Numbers(lightHex: "#DEC29A", darkHex: "#85603F", grain: 0.004, rays: 0.1, pores: 0.85, late: 0.25,
                    spread: 0.8, knots: 0.25, line: 0.4, swell: 0.2, fibre: 0.55,
                    taper: 0.031, wander: 0.7, streaks: 0.25)
        case .bamboo:
            Numbers(lightHex: "#E0C08A", darkHex: "#B08A52", grain: 0.0012, rays: 0, pores: 0.3, late: 0.3,
                    spread: 0.15, knots: 0, nodes: true, line: 0, swell: 0, fibre: 0.5,
                    taper: 0.01, wander: 0.3, streaks: 0)
        case .reclaimed:
            Numbers(lightHex: "#A67E52", darkHex: "#4E351A", grain: 0.0024, rays: 0.3, pores: 1, late: 0.2,
                    spread: 0.36, knots: 0.12, worn: 1, line: 0.3, swell: 0.25, fibre: 0.7,
                    taper: 0.021, wander: 0.8, streaks: 0.1)
        case .weatheredGrey:
            Numbers(lightHex: "#A9A49B", darkHex: "#5E5A53", grain: 0.003, rays: 0, pores: 0.3, late: 0.35,
                    spread: 0.28, knots: 0.4, worn: 2, line: 0.4, swell: 0.3, fibre: 0.9,
                    taper: 0.024, wander: 0.5, streaks: 0)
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

/// What was done to the wood after it was cut.
public enum WoodFinish: String, CaseIterable, Hashable, Codable, Sendable {
    case raw, oiled, satin, gloss, painted, stained, whitewashed, weathered

    public var title: String { rawValue.capitalized }

    /// Takes a colour of its own: the paint's or the stain's.
    public var takesTint: Bool { self == .painted || self == .stained }

    /// The colour it has until one is chosen.
    public var standardTint: String { self == .painted ? "#E9E6DE" : "#5A3A22" }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: " ")
        let loose: [String: WoodFinish] = [
            "unfinished": .raw, "bare": .raw, "oil": .oiled, "waxed": .oiled, "wax": .oiled, "matte": .oiled,
            "semi gloss": .satin, "varnished": .satin, "lacquered": .gloss, "high gloss": .gloss, "glossy": .gloss,
            "polished": .gloss, "paint": .painted, "stain": .stained, "limed": .whitewashed, "whitewash": .whitewashed,
            "pickled": .whitewashed, "aged": .weathered,
        ]
        guard let hit = WoodFinish(rawValue: key) ?? loose[key] else { return nil }
        self = hit
    }

    /// The species' pale and dark wood once it is finished: oil wets them
    /// deeper, a stain pulls both toward its colour and keeps them apart,
    /// paint covers them and leaves the grain a shade deeper, whitewash lies
    /// in the pores and pales the rest, weather takes the colour out.
    public func colours(light: String, dark: String, tint: String?) -> (light: String, dark: String) {
        let l = LitColor.linear(LitColor.rgb(light)), d = LitColor.linear(LitColor.rgb(dark))
        let t = LitColor.linear(LitColor.rgb(tint ?? standardTint))
        func hex(_ c: Vec3) -> String { LitColor.hex(LitColor.encoded(c)) }
        /// Deeper and richer, as wet wood is.
        func wet(_ c: Vec3, _ by: Double) -> Vec3 { Vec3(pow(c.x, 1 + by * 0.8), pow(c.y, 1 + by), pow(c.z, 1 + by * 1.15)) }
        switch self {
        case .raw: return (light, dark)
        case .oiled: return (hex(wet(l, 0.22)), hex(wet(d, 0.2)))
        case .satin: return (hex(wet(l, 0.12)), hex(wet(d, 0.12)))
        case .gloss: return (hex(wet(l, 0.18)), hex(wet(d, 0.2)))
        case .painted: return (hex(t), hex(t * 0.8))
        case .stained: return (hex(l.mixed(with: t, by: 0.82)), hex(d.mixed(with: t * 0.42, by: 0.82)))
        case .whitewashed:
            let white = Vec3(0.78, 0.77, 0.74)
            return (hex(l.mixed(with: white, by: 0.62)), hex(d.mixed(with: white, by: 0.42)))
        case .weathered:
            return (hex(l.mixed(with: Vec3(0.36, 0.35, 0.33), by: 0.72)), hex(d.mixed(with: Vec3(0.1, 0.095, 0.085), by: 0.72)))
        }
    }

    /// How deep its relief still stands: a thick coat fills the pores.
    public var reliefShare: Double {
        switch self {
        case .raw, .whitewashed, .stained: 1
        case .oiled: 0.85
        case .satin: 0.6
        case .gloss: 0.3
        case .painted: 0.7
        case .weathered: 1.8
        }
    }

    /// Finishes `m`'s surface: how polished the wood is and the clear coat
    /// over it.
    public func dress(_ m: inout LitMaterial) {
        let look: (rough: Double, coat: Double, coatRough: Double) = switch self {
        case .raw: (0.82, 0, 0.5)
        case .oiled: (0.52, 0.2, 0.42)
        case .satin: (0.5, 0.75, 0.3)
        case .gloss: (0.45, 1, 0.035)
        case .painted: (0.45, 0.35, 0.34)
        case .stained: (0.6, 0.15, 0.45)
        case .whitewashed: (0.8, 0, 0.5)
        case .weathered: (0.95, 0, 0.5)
        }
        m.roughness = look.rough
        m.clearcoat = look.coat
        m.surface?.coatRoughness = look.coatRough
        if self == .painted { m.surface?.subsurface = 0 }
    }
}

/// Which wood boards or rings are, and how it was cut.
public struct WoodLook: Hashable, Codable, Sendable {
    public var species: WoodSpecies
    public var cut: WoodCut
    public var figure: WoodFigure
    /// How knotty, 0 (clear) to 1 (rustic); nil is the species' usual grade.
    public var knots: Double?
    /// What was done to it; nil leaves the material's own polish.
    public var finish: WoodFinish?
    /// The paint's or stain's colour, #RRGGBB; nil is the finish's own.
    public var tintHex: String?

    public init(species: WoodSpecies, cut: WoodCut = .plain, figure: WoodFigure = .none, knots: Double? = nil,
                finish: WoodFinish? = nil, tintHex: String? = nil) {
        self.species = species
        self.cut = cut
        self.figure = figure
        self.knots = knots
        self.finish = finish
        self.tintHex = tintHex
    }

    public var bounded: WoodLook {
        var w = self
        w.tintHex = tintHex.flatMap { LitColor.isHex($0) ? $0 : nil }
        if let k = knots { w.knots = k.isFinite ? min(max(k, 0), 1) : (k == .infinity ? 1 : 0) }
        return w
    }

    /// The two colours it is drawn in once finished; `dark` is the pattern's
    /// own colour, which a person may have chosen.
    public func colours(dark: String) -> (light: String, dark: String) {
        let light = species.numbers.lightHex
        return finish?.colours(light: light, dark: dark, tint: tintHex) ?? (light, dark)
    }

    /// Its wear: the species' own, or what a weathered finish did.
    public var worn: Int { finish == .weathered ? 2 : species.numbers.worn }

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
