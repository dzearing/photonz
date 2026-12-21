import Foundation

// MARK: - The surfaces a building is made of
//
// Task `architectural-surfaces-textured-painted-walls-ma`. Painted walls over
// a plaster texture, stone, tile, brick, concrete and carpet, each grown by
// code where the light lands (`pzBuilt` in `BuiltSurfaceShader`) from a
// handful of real sizes and colours, never a stored picture. Stone fills
// space, so a vein runs over a counter's edge and round its corner; the rest
// lie on each face the way a tiler or a plasterer lays them.

/// Which surface.
public enum BuiltSurface: String, CaseIterable, Hashable, Codable, Sendable {
    // Paint over a wall's texture.
    case smooth
    case orangePeel = "orange-peel"
    case knockdown
    case skipTrowel = "skip-trowel"
    case sandSwirl = "sand-swirl"
    case skimCoat = "skim-coat"
    case venetian = "venetian-plaster"
    case limewash
    case stucco
    // Stone.
    case carrara
    case calacatta
    case blackMarble = "black-marble"
    case graniteGrey = "grey-granite"
    case graniteBlack = "black-granite"
    case graniteGold = "gold-granite"
    case graniteRed = "red-granite"
    case quartz
    case travertine
    case slate
    case soapstone
    // Tile.
    case square = "square-tile"
    case subway = "subway-tile"
    case hexagon = "hexagon-tile"
    case penny = "penny-tile"
    case large = "large-tile"
    case brick
    // Concrete.
    case concrete
    case boardFormed = "board-formed-concrete"
    case polishedConcrete = "polished-concrete"
    case terrazzo
    // Carpet.
    case cutPile = "cut-pile"
    case loopPile = "loop-pile"
    case shag
    case flatWeave = "flat-weave"
    /// Verdigris and brown tarnish on brass, bronze or copper.
    case patina

    public enum Family: String, CaseIterable, Hashable, Sendable {
        case wall, stone, tile, brick, concrete, carpet, metal

        public var title: String {
            switch self {
            case .wall: "Paint and Plaster"
            case .stone: "Stone"
            case .tile: "Tile"
            case .brick: "Brick"
            case .concrete: "Concrete"
            case .carpet: "Carpet"
            case .metal: "Patina"
            }
        }

        public var surfaces: [BuiltSurface] { BuiltSurface.allCases.filter { $0.family == self } }
    }

    public var family: Family {
        switch self {
        case .smooth, .orangePeel, .knockdown, .skipTrowel, .sandSwirl, .skimCoat, .venetian, .limewash, .stucco: .wall
        case .carrara, .calacatta, .blackMarble, .graniteGrey, .graniteBlack, .graniteGold, .graniteRed, .quartz,
             .travertine, .slate, .soapstone: .stone
        case .square, .subway, .hexagon, .penny, .large: .tile
        case .brick: .brick
        case .concrete, .boardFormed, .polishedConcrete, .terrazzo: .concrete
        case .cutPile, .loopPile, .shag, .flatWeave: .carpet
        case .patina: .metal
        }
    }

    public var title: String {
        switch self {
        case .smooth: "Smooth"
        case .orangePeel: "Orange Peel"
        case .knockdown: "Knockdown"
        case .skipTrowel: "Skip Trowel"
        case .sandSwirl: "Sand Swirl"
        case .skimCoat: "Skim Coat"
        case .venetian: "Venetian Plaster"
        case .limewash: "Limewash"
        case .stucco: "Stucco"
        case .carrara: "Carrara Marble"
        case .calacatta: "Calacatta Marble"
        case .blackMarble: "Black Marble"
        case .graniteGrey: "Grey Granite"
        case .graniteBlack: "Black Granite"
        case .graniteGold: "Gold Granite"
        case .graniteRed: "Red Granite"
        case .quartz: "Quartz"
        case .travertine: "Travertine"
        case .slate: "Slate"
        case .soapstone: "Soapstone"
        case .square: "Square Tile"
        case .subway: "Subway Tile"
        case .hexagon: "Hexagon Tile"
        case .penny: "Penny Tile"
        case .large: "Large Tile"
        case .brick: "Brick"
        case .concrete: "Smooth Concrete"
        case .boardFormed: "Board Formed"
        case .polishedConcrete: "Polished Concrete"
        case .terrazzo: "Terrazzo"
        case .cutPile: "Cut Pile"
        case .loopPile: "Loop Pile"
        case .shag: "Shag"
        case .flatWeave: "Flat Weave"
        case .patina: "Patina"
        }
    }

    /// A surface as a person or an agent says it, loosely.
    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "gray", with: "grey")
        let loose: [String: BuiltSurface] = [
            "paint": .smooth, "painted": .smooth, "plain": .smooth, "roller": .smooth, "plaster": .skimCoat,
            "skim": .skimCoat, "venetian": .venetian, "marmorino": .venetian, "lime-wash": .limewash, "swirl": .sandSwirl,
            "render": .stucco, "marble": .carrara, "white-marble": .carrara, "carrara-marble": .carrara,
            "calacatta-marble": .calacatta, "calcatta": .calacatta, "marquina": .blackMarble, "nero-marquina": .blackMarble,
            "granite": .graniteGrey, "granite-grey": .graniteGrey, "granite-black": .graniteBlack,
            "granite-gold": .graniteGold, "granite-red": .graniteRed, "quartz-counter": .quartz, "engineered-stone": .quartz,
            "tile": .square, "tiles": .square, "square": .square, "subway": .subway, "metro": .subway, "metro-tile": .subway,
            "hexagon": .hexagon, "hex": .hexagon, "hex-tile": .hexagon, "penny": .penny, "penny-round": .penny,
            "large-format": .large, "large-format-tile": .large, "bricks": .brick, "smooth-concrete": .concrete,
            "cement": .concrete, "board-formed": .boardFormed, "board-form": .boardFormed, "shuttered": .boardFormed,
            "carpet": .cutPile, "cut": .cutPile, "loop": .loopPile, "berber": .loopPile, "shag-carpet": .shag,
            "flatweave": .flatWeave, "kilim": .flatWeave, "sisal": .flatWeave, "verdigris": .patina, "tarnish": .patina,
        ]
        guard let hit = BuiltSurface(rawValue: key) ?? loose[key] else { return nil }
        self = hit
    }

    /// Whether its pattern fills space (a vein carries over an edge) rather
    /// than lying on each face.
    public var fillsSpace: Bool {
        switch self {
        case .carrara, .calacatta, .blackMarble, .graniteGrey, .graniteBlack, .graniteGold, .graniteRed, .quartz,
             .travertine, .soapstone, .concrete, .polishedConcrete, .terrazzo, .patina: true
        // Slate splits in sheets along the face it is laid by.
        default: false
        }
    }

    /// What it is laid on where nothing is worn yet: the nearest finish, for
    /// a picture drawn with no real light.
    public var under: NaturalMaterial {
        switch family {
        case .wall, .concrete, .brick: .paper
        case .stone, .tile: .ceramic
        case .carpet: .fabric
        case .metal: .bronze
        }
    }

    /// The pattern kind it is drawn as.
    public var kind: MaterialPattern.Kind { fillsSpace ? .stone : .built }

    /// Its colours, #RRGGBB: its body first (what a tint replaces, where it
    /// takes one), then what runs through it.
    public var colours: [String] {
        switch self {
        case .smooth, .orangePeel, .knockdown, .skipTrowel, .skimCoat: ["#ECE8DF"]
        case .sandSwirl: ["#EDE9E0"]
        case .venetian: ["#CFC4B2"]
        case .limewash: ["#CDBFAA"]
        case .stucco: ["#DDCDB4"]
        case .carrara: ["#E6E7E6", "#B9BEC2", "#8B9299"]
        case .calacatta: ["#F0EDE8", "#8C8A88", "#B08D5B"]
        case .blackMarble: ["#141416", "#E9E6E1", "#4B4A4C"]
        case .graniteGrey: ["#DEDCD6", "#857F78", "#222224", "#BDB0A0"]
        case .graniteBlack: ["#1B1C1E", "#3A3D42", "#0A0A0B", "#7C838C"]
        case .graniteGold: ["#D8BE93", "#8E6B47", "#2B221C", "#EBDDC4"]
        case .graniteRed: ["#B4664C", "#8A8580", "#241D1C", "#D59A7C"]
        case .quartz: ["#EFEEEA", "#D5D3CD", "#A7A49E"]
        case .travertine: ["#DCC9AB", "#C2A680", "#8D6F4E"]
        case .slate: ["#4A5057", "#2F3439", "#7A5F49"]
        case .soapstone: ["#4C5452", "#363D3C", "#A9B3AE"]
        case .square, .hexagon: ["#EDEBE4"]
        case .subway: ["#F1F0EC"]
        case .penny: ["#F3F2EE"]
        case .large: ["#B9B3A8"]
        case .brick: ["#9C4A32", "#C06A43", "#5A3630", "#D8CDBB"]
        case .concrete: ["#A9A8A3", "#8D8C88", "#C3C1BB"]
        case .boardFormed: ["#A6A49E", "#86847F", "#BDBAB3"]
        case .polishedConcrete: ["#A3A19B", "#6F6A66", "#8C7B6C", "#C4BFB5"]
        case .terrazzo: ["#E7E3DA", "#8E8A84", "#B98768", "#3E4246"]
        case .cutPile: ["#B9AE9E"]
        case .loopPile: ["#CFC5B2", "#8B7B66"]
        case .shag: ["#DCD5C8"]
        case .flatWeave: ["#D8CBB4", "#5E6B73"]
        case .patina: ["#6FA695", "#3B2A1C", "#A9CDBF"]
        }
    }

    /// Whether a colour of a person's own goes on it: paint, tile, carpet,
    /// brick. Stone keeps its own.
    public var takesTint: Bool {
        switch family {
        case .wall, .tile, .carpet, .brick: true
        case .concrete: true
        case .stone, .metal: false
        }
    }

    /// Metres across one feature in the real world: a tile or a brick's
    /// length, a tuft, a splat of plaster, a stone's veins.
    public var size: Double {
        switch self {
        case .smooth: 0.002
        case .orangePeel: 0.006
        case .knockdown: 0.035
        case .skipTrowel: 0.09
        case .sandSwirl: 0.36
        case .skimCoat: 0.3
        case .venetian: 0.2
        case .limewash: 0.25
        case .stucco: 0.012
        case .carrara, .calacatta, .blackMarble: 0.4
        case .soapstone, .travertine, .slate: 0.3
        case .graniteGrey, .graniteBlack: 0.006
        case .graniteGold, .graniteRed: 0.01
        case .quartz: 0.003
        case .square: 0.1
        case .subway: 0.15
        case .hexagon: 0.1
        case .penny: 0.022
        case .large: 0.6
        case .brick: 0.215
        case .concrete, .polishedConcrete: 0.5
        case .boardFormed: 0.12
        case .terrazzo: 0.012
        case .cutPile: 0.004
        case .loopPile: 0.009
        case .shag: 0.03
        case .flatWeave: 0.006
        case .patina: 0.05
        }
    }

    /// How deep it stands, in metres.
    public var relief: Double {
        switch self {
        case .smooth: 0.000_06
        case .orangePeel: 0.000_5
        case .knockdown: 0.001_3
        case .skipTrowel: 0.001_4
        case .sandSwirl: 0.001
        case .skimCoat: 0.001_2
        case .venetian: 0.000_1
        case .limewash: 0.000_15
        case .stucco: 0.002
        case .carrara, .calacatta, .blackMarble, .graniteGrey, .graniteBlack, .graniteGold, .graniteRed, .quartz, .soapstone,
             .terrazzo, .polishedConcrete: 0
        case .travertine: 0.001_2
        case .slate: 0.002_5
        case .square, .subway, .hexagon: 0.002
        case .penny: 0.001_5
        case .large: 0.001_5
        case .brick: 0.006
        case .concrete: 0.000_7
        case .boardFormed: 0.003
        case .cutPile: 0.002
        case .loopPile: 0.003_5
        case .shag: 0.01
        case .flatWeave: 0.001_2
        case .patina: 0.000_1
        }
    }

    /// The ways its pieces can be laid, its usual one first; empty for a
    /// surface with no pieces.
    public var layouts: [BuiltLayout] {
        switch self {
        case .square, .large: [.stack, .running, .herringbone]
        case .subway: [.running, .stack, .herringbone]
        case .brick: [.running, .stack, .flemish, .herringbone]
        default: []
        }
    }

    /// What can be done to it, its usual one first.
    public var finishes: [BuiltFinish] {
        switch self {
        case .smooth, .orangePeel, .knockdown, .skipTrowel, .sandSwirl, .skimCoat: [.flat, .eggshell, .satin, .semiGloss]
        case .venetian: [.satin, .flat, .semiGloss]
        case .limewash, .stucco: [.flat]
        case .carrara, .calacatta, .blackMarble, .graniteGrey, .graniteBlack, .graniteGold, .graniteRed, .quartz:
            [.polished, .honed, .leathered]
        case .travertine, .slate, .soapstone: [.honed, .polished]
        case .square, .subway, .hexagon, .penny: [.glossy, .matte]
        case .large: [.matte, .glossy]
        case .brick: [.natural, .weathered, .painted]
        case .concrete, .boardFormed: [.natural, .weathered]
        case .polishedConcrete, .terrazzo: [.polished, .honed]
        case .cutPile, .loopPile, .shag, .flatWeave, .patina: []
        }
    }

    /// How long a piece is beside how wide: a subway tile two to one.
    public var aspect: Double {
        switch self {
        case .subway: 2
        case .brick: 215.0 / 65.0
        default: 1
        }
    }

    /// The gap between pieces, in metres, and the grout's or mortar's
    /// colour. Nil for a surface with none.
    public var joint: (width: Double, hex: String)? {
        switch self {
        case .square: (0.003, "#C9C4B9")
        case .subway: (0.002, "#D3D0C8")
        case .hexagon: (0.003, "#A5A29B")
        case .penny: (0.002_5, "#C2BEB4")
        case .large: (0.003, "#8E897F")
        case .brick: (0.01, "#BDB3A2")
        default: nil
        }
    }
}

/// How tiles and bricks are laid.
public enum BuiltLayout: String, CaseIterable, Hashable, Codable, Sendable {
    case stack, running, flemish, herringbone

    public var title: String {
        switch self {
        case .stack: "Stack Bond"
        case .running: "Running Bond"
        case .flemish: "Flemish Bond"
        case .herringbone: "Herringbone"
        }
    }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: " bond", with: "")
        let loose: [String: BuiltLayout] = ["stacked": .stack, "grid": .stack, "straight": .stack, "offset": .running,
                                            "brick": .running, "stretcher": .running, "half": .running]
        guard let hit = BuiltLayout(rawValue: key) ?? loose[key] else { return nil }
        self = hit
    }

    /// What the shader calls it.
    public var code: Int {
        switch self {
        case .stack: 0
        case .running: 1
        case .flemish: 2
        case .herringbone: 3
        }
    }
}

/// How a surface is finished: a paint's sheen, a stone's polish, a tile's
/// glaze, a brick's age.
public enum BuiltFinish: String, CaseIterable, Hashable, Codable, Sendable {
    case flat, eggshell, satin
    case semiGloss = "semi-gloss"
    case polished, honed, leathered, glossy, matte, natural, weathered, painted

    public var title: String { self == .semiGloss ? "Semi-Gloss" : rawValue.capitalized }

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
        let loose: [String: BuiltFinish] = ["semigloss": .semiGloss, "gloss": .glossy, "matt": .matte, "brushed": .leathered,
                                            "raw": .natural, "aged": .weathered, "old": .weathered, "new": .natural]
        guard let hit = BuiltFinish(rawValue: key) ?? loose[key] else { return nil }
        self = hit
    }

    /// How rough it leaves the surface, 0 (a mirror) to 1 (chalk).
    public var roughness: Double {
        switch self {
        case .flat: 0.92
        case .eggshell: 0.6
        case .satin: 0.42
        case .semiGloss: 0.27
        case .polished: 0.07
        case .honed: 0.42
        case .leathered: 0.34
        case .glossy: 0.08
        case .matte: 0.5
        case .natural: 0.9
        case .weathered: 0.95
        case .painted: 0.55
        }
    }

    /// The one of `offered` that is meant, where a surface does not come in
    /// this one: gloss is a glaze on tile and a polish on stone.
    func nearest(in offered: [BuiltFinish]) -> BuiltFinish? {
        if offered.contains(self) { return self }
        let kin: [[BuiltFinish]] = [[.glossy, .polished, .semiGloss], [.matte, .honed, .flat, .natural], [.satin, .eggshell]]
        guard let group = kin.first(where: { $0.contains(self) }) else { return nil }
        return group.first { offered.contains($0) }
    }
}

/// Which built surface a pattern is, how it is laid and finished.
public struct BuiltLook: Hashable, Codable, Sendable {
    public var surface: BuiltSurface
    /// Nil is the surface's usual one.
    public var finish: BuiltFinish?
    public var layout: BuiltLayout?
    /// A colour of a person's own for its body: the paint, the glaze.
    public var tintHex: String?
    /// The grout or mortar: its colour, and its width in metres.
    public var groutHex: String?
    public var grout: Double?
    /// The stone or concrete its tiles are cut from; nil is glazed clay.
    public var cutFrom: BuiltSurface?

    public init(_ surface: BuiltSurface, finish: BuiltFinish? = nil, layout: BuiltLayout? = nil, tintHex: String? = nil,
                groutHex: String? = nil, grout: Double? = nil, cutFrom: BuiltSurface? = nil) {
        self.surface = surface
        self.finish = finish
        self.layout = layout
        self.tintHex = tintHex
        self.groutHex = groutHex
        self.grout = grout
        self.cutFrom = cutFrom
    }

    /// The widest a joint is drawn, in metres.
    public static let widestJoint = 0.03

    public var bounded: BuiltLook {
        var b = self
        b.finish = finish.flatMap { $0.nearest(in: surface.finishes) }
        b.layout = layout.flatMap { surface.layouts.contains($0) ? $0 : nil }
        b.tintHex = surface.takesTint ? tintHex.flatMap { LitColor.isHex($0) ? $0 : nil } : nil
        b.groutHex = surface.joint == nil ? nil : groutHex.flatMap { LitColor.isHex($0) ? $0 : nil }
        b.grout = surface.joint == nil ? nil : grout.flatMap { $0.isFinite ? min(max($0, 0), Self.widestJoint) : nil }
        b.cutFrom = surface.family == .tile ? cutFrom.flatMap { $0.family == .stone || $0 == .terrazzo ? $0 : nil } : nil
        return b
    }

    /// What it shows with nothing chosen.
    public var shownFinish: BuiltFinish? { finish ?? surface.finishes.first }
    public var shownLayout: BuiltLayout? { layout ?? surface.layouts.first }
    public var shownTintHex: String {
        // Brick is painted white unless a colour is said.
        tintHex ?? (surface == .brick && shownFinish == .painted ? "#E8E4DB" : surface.colours[0])
    }
    public var shownGroutHex: String? { surface.joint.map { groutHex ?? $0.hex } }
    public var shownGrout: Double? { surface.joint.map { grout ?? $0.width } }

    /// Its body's colours as drawn: a person's own in place of the first.
    public var colours: [String] {
        var c = (cutFrom ?? surface).colours
        if cutFrom == nil, shownTintHex != c[0] {
            // Its other shades follow it, as pale brick has pale shades.
            if surface == .brick || surface.family == .concrete || surface == .loopPile, surface != .terrazzo {
                c = c.enumerated().map { i, hex in i == 3 ? hex : Self.follow(hex, from: c[0], to: shownTintHex) }
            }
            c[0] = shownTintHex
        }
        while c.count < 4 { c.append(c[c.count - 1]) }
        return c
    }

    /// `hex` as far from `to` as it was from `from`.
    private static func follow(_ hex: String, from: String, to: String) -> String {
        let a = LitMaterial(colorHex: hex).rgb, b = LitMaterial(colorHex: from).rgb, c = LitMaterial(colorHex: to).rgb
        func step(_ a: Double, _ b: Double, _ c: Double) -> Int { Int((min(max(a / max(b, 0.02) * c, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", step(a.x, b.x, c.x), step(a.y, b.y, c.y), step(a.z, b.z, c.z))
    }

    /// Finishes `m`: a body of its own, whatever finish it was laid on, bar
    /// a patina, which grows on the metal it is on.
    public func dress(_ m: inout LitMaterial) {
        guard surface != .patina else { return }
        let wear = m.surface?.wear
        var s = LitSurface(ior: 1.5)
        s.pattern = m.surface?.pattern
        s.placement = m.surface?.placement
        // Its polish is its finish's; nothing else smudges it.
        s.wear = wear.map { min($0, 0.1) }
        m.colorHex = shownTintHex
        m.metalness = 0
        m.clearcoat = 0
        m.transmission = 0
        m.roughness = shownFinish?.roughness ?? 0.95
        switch surface.family {
        case .carpet:
            // Fibres stand up off it and catch the light at a graze.
            s.ior = 1.2
            s.sheen = surface == .flatWeave ? 0.15 : 0.35
            s.sheenHex = shownTintHex
            s.sheenRoughness = 0.5
        case .stone where surface.colours.count > 1 && [.carrara, .calacatta, .quartz].contains(surface):
            // White marble is a little clear: light goes in and comes back.
            s.subsurface = 0.25
            s.subsurfaceHex = "#F4EFE6"
        case .wall where surface != .venetian && (shownFinish == .flat):
            s.ior = 1.3
        default: break
        }
        m.surface = s
    }
}
