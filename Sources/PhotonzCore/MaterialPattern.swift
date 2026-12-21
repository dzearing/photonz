import Foundation

// MARK: - A pattern made by code, laid on a material in real units
//
// Task `materials-go-on-any-part-of-a-model-and-lie-on-i`. A material
// (`NaturalMaterial`) says what a surface is made of; a pattern says how its
// colour, polish and relief vary across it: boards in a floor, tiles, stone's
// mottling, a log's growth rings. Each pattern is a few lines of generator
// code run where the light lands (`patternAt` in the real-light shader and
// the modelling view's Textured mode), never a stored picture, so the app
// stays small and a pattern is sharp at any distance.
//
// A pattern is SOLID: it fills space, and a surface shows the slice of it the
// surface passes through. That is what makes it wrap a corner, a cylinder or a
// curved blend with no seam at all: the colour at a point depends on where the
// point is, never on which face it is on. Where it lies is a placement
// (`MaterialPlacement`): which way its run goes (turned about the face it was
// set on, or about up for a whole part) and where it starts, in metres of the
// model's own frame.

/// A pattern made by code: its kind and the numbers it is made from, every
/// one in real units or 0 to 1.
public struct MaterialPattern: Hashable, Codable, Sendable {

    public enum Kind: String, CaseIterable, Hashable, Codable, Sendable {
        /// Soft mottling, clouds of colour: plaster, stone, concrete, worn
        /// paint. `size` is one blot.
        case noise
        /// Pieces each their own shade with a joint between them: tiles,
        /// flagstones, pebbles, cracked earth. `size` is one piece.
        case cells
        /// Bands across the run, each broken into lengths `stretch` times
        /// longer than wide and each its own shade: boards, planks, siding,
        /// stripes. `size` is one band's width.
        case stripes
        /// Growth rings about the run, wavering: wood's grain, seen as long
        /// lines along a board and as rings on its end. `size` is the
        /// distance from one ring to the next.
        case rings
        /// A person's own photo of a surface (`photo`), laid in whole
        /// pieces (`PhotoQuilt`) by box projection, its relief and polish read
        /// from its light and dark (`TileablePhoto`). `size` is how wide one copy of it is.
        case photo
        /// A built surface that fills space (`BuiltSurface.fillsSpace`): stone
        /// and concrete, whose veins carry over an edge. `size` is one
        /// feature of it.
        case stone
        /// A built surface laid on each face: paint over plaster, tile,
        /// brick, carpet. `size` is one piece's length.
        case built

        public var title: String {
            switch self {
            case .noise: "Noise"
            case .cells: "Cells"
            case .stripes: "Stripes"
            case .rings: "Rings"
            case .photo: "Photo"
            case .stone: "Stone"
            case .built: "Built Surface"
            }
        }

        /// The kinds an agent says by name; a built surface is said by its own
        /// (`BuiltSurface`).
        public static let said: [Kind] = [.noise, .cells, .stripes, .rings, .photo]
        /// The kinds a built surface is drawn as.
        public var isBuilt: Bool { self == .stone || self == .built }

        /// The plain kinds made by code, with no picture behind them.
        public static let made: [Kind] = [.noise, .cells, .stripes, .rings]

        /// A kind as a person or an agent says it, loosely.
        public init?(named said: String) {
            let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = Kind(rawValue: key), Self.said.contains(exact) {
                self = exact
                return
            }
            let loose: [String: Kind] = ["cell": .cells, "stripe": .stripes, "ring": .rings, "mottle": .noise,
                                         "tiles": .cells, "boards": .stripes, "planks": .stripes,
                                         "picture": .photo, "image": .photo, "photograph": .photo]
            guard let hit = loose[key] else { return nil }
            self = hit
        }
    }

    public var kind: Kind
    /// The size of one feature, in metres: a blot, a piece, a band, the gap
    /// between two rings.
    public var size: Double
    /// The colour the pattern runs toward, #RRGGBB, from the material's own.
    public var colorHex: String
    /// How far toward `colorHex` it goes where the pattern is fully on, 0 to 1.
    public var contrast: Double
    /// Soft (0) to hard edged (1).
    public var sharpness: Double
    /// How irregular it is, 0 (ruled) to 1 (wandering).
    public var warp: Double
    /// How many times longer a feature is along the run than across it, 1
    /// or more: a board's length to its width, grain drawn out along a log.
    public var stretch: Double
    /// The polish where the pattern is fully on, 0 (mirror) to 1 (chalk); nil
    /// keeps the material's own everywhere.
    public var roughness: Double?
    /// How deep it stands, in metres: the joint between tiles, the groove
    /// between boards, the raised grain of wood.
    public var relief: Double
    /// Which of the endless patterns of its kind it is.
    public var seed: Int
    /// A photo pattern's picture: the full path of the file on this Mac,
    /// read where it is and never copied in. Nil for a pattern made by code.
    public var photo: String?
    /// Boards' grain: metres between the growth lines each board is cut
    /// through, every board its own slice of one long log. Nil is none (a
    /// plain board of one shade, a painted stripe).
    public var grain: Double?
    /// Which wood boards or rings are, how they were cut and their figure
    /// (`WoodLook`); nil is grain with no species. Only on boards and rings.
    public var wood: WoodLook?
    /// How boards are laid (`BoardLayout`); nil is straight boards, which a
    /// beam, a post or a frame turns into one timber (`MaterialTimber`).
    /// Only on boards.
    public var layout: BoardLayout?
    /// Which stone, tile, brick, plaster, concrete or carpet it is
    /// (`BuiltLook`). Only on the two built kinds.
    public var built: BuiltLook?

    /// It has a body of its own, so the finish under it does not show: every
    /// built surface but a patina, which grows on its metal.
    public var hidesFinish: Bool { built.map { $0.surface != .patina } ?? false }

    public init(kind: Kind, size: Double? = nil, colorHex: String = "#000000", contrast: Double? = nil,
                sharpness: Double? = nil, warp: Double? = nil, stretch: Double? = nil, roughness: Double? = nil,
                relief: Double? = nil, seed: Int = 0, photo: String? = nil, grain: Double? = nil,
                wood: WoodLook? = nil, layout: BoardLayout? = nil, built: BuiltLook? = nil) {
        self.kind = kind
        let start = kind.startNumbers
        self.size = size ?? start.size
        self.colorHex = colorHex
        self.contrast = contrast ?? start.contrast
        self.sharpness = sharpness ?? start.sharpness
        self.warp = warp ?? start.warp
        self.stretch = stretch ?? start.stretch
        self.roughness = roughness
        self.relief = relief ?? start.relief
        self.seed = seed
        self.photo = photo
        self.grain = grain
        self.wood = wood
        self.layout = layout
        self.built = built
    }

    /// `look` at its real size and depth.
    public init(_ look: BuiltLook, seed: Int = 0) {
        self.init(kind: look.surface.kind, size: look.surface.size, colorHex: look.surface.colours[0], contrast: 1,
                  sharpness: 0.5, warp: 0.5, stretch: look.surface.aspect, relief: look.surface.relief, seed: seed, built: look)
    }

    /// A pattern of `kind` at the real size it has on `material`: a board on
    /// wood is a board's width and length with its grain, a tile on ceramic a
    /// tile, a stripe on cloth a woven stripe; nil is the kind's own.
    public init(kind: Kind, on material: NaturalMaterial?) {
        self.init(kind: kind)
        guard let material else { return }
        let t = kind.trueSize(on: material)
        size = t.size
        stretch = t.stretch ?? stretch
        relief = t.relief ?? relief
        grain = t.grain
        if let hex = t.colorHex { colorHex = hex }
        if let c = t.contrast { contrast = c }
        if let w = t.warp { warp = w }
    }

    /// The same look laid out another way: another of the endless patterns of
    /// its kind, its numbers kept. What Vary does; saved in the document, so
    /// it draws the same every time.
    public var varied: MaterialPattern {
        var p = self
        // An odd step against an even multiplier: never the seed it came from.
        p.seed = (bounded.seed * 1103 + 2741) % 10_000
        return p
    }

    /// The finest and coarsest grain, in metres between growth lines.
    public static let finestGrain = 0.000_5
    public static let coarsestGrain = 0.05

    /// The smallest feature drawn, in metres: a tenth of a millimetre.
    public static let smallest = 0.000_1
    /// The largest, in metres.
    public static let largest = 20.0
    /// The deepest relief, in metres.
    public static let deepest = 0.05
    /// The longest stretch.
    public static let longest = 200.0

    public var bounded: MaterialPattern {
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : (v == .infinity ? 1 : 0) }
        var p = self
        p.size = size.isFinite && size > 0 ? min(max(size, Self.smallest), Self.largest) : Self.smallest
        p.colorHex = LitColor.isHex(colorHex)
            ? "#" + colorHex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "").uppercased()
            : "#000000"
        p.contrast = unit(contrast)
        p.sharpness = unit(sharpness)
        p.warp = unit(warp)
        p.stretch = stretch.isFinite && stretch >= 1 ? min(stretch, Self.longest) : (stretch == .infinity ? Self.longest : 1)
        p.roughness = roughness.map(unit)
        p.relief = relief.isFinite && relief > 0 ? min(relief, Self.deepest, p.size * 0.5) : (relief == .infinity ? min(Self.deepest, p.size * 0.5) : 0)
        p.seed = abs(seed % 10_000)
        let path = photo?.trimmingCharacters(in: .whitespacesAndNewlines)
        p.photo = kind == .photo && path?.isEmpty == false ? path : nil
        if let g = grain, g.isFinite, g > 0 {
            p.grain = min(max(g, Self.finestGrain), Self.coarsestGrain)
        } else {
            p.grain = grain == .infinity ? Self.coarsestGrain : nil
        }
        p.wood = Self.woodKinds.contains(kind) ? wood?.bounded : nil
        if kind != .stripes { p.layout = nil }
        p.built = nil
        if kind.isBuilt {
            // A built kind is drawn as what its surface is, whichever was said.
            let look = (built ?? BuiltLook(kind == .stone ? .carrara : .orangePeel)).bounded
            p.built = look
            p.kind = look.surface.kind
        }
        return p
    }

    /// Some of a pattern's numbers, the rest left as they are: what an agent
    /// or a panel row says.
    public struct Change: Hashable, Sendable {
        public var kind: Kind?
        public var size: Double?
        public var colorHex: String?
        public var contrast: Double?
        public var sharpness: Double?
        public var warp: Double?
        public var stretch: Double?
        public var roughness: Double?
        public var relief: Double?
        public var seed: Int?
        /// A photo's full path: says the kind is a photo.
        public var photo: String?
        /// Metres between a board's growth lines; 0 takes the grain off.
        public var grain: Double?
        /// Which wood (`WoodLook`): boards of it, or rings of it on rings.
        public var species: WoodSpecies?
        public var cut: WoodCut?
        public var figure: WoodFigure?
        /// How knotty, 0 to 1.
        public var knots: Double?
        /// What was done to the wood, and its paint's or stain's colour.
        public var finish: WoodFinish?
        public var tintHex: String?
        /// How boards are laid: boards at once, at that layout's usual size.
        public var layout: BoardLayout?
        /// The side the first board lies along; `.some(nil)` lets the pattern
        /// start at the model's own origin again.
        public var start: PatternStart??
        /// Which built surface: its own real size and colours at once.
        public var surface: BuiltSurface?
        public var bond: BuiltLayout?
        public var builtFinish: BuiltFinish?
        public var groutHex: String?
        /// The joint's width, in metres.
        public var grout: Double?
        /// What its tiles are cut from; `.some(nil)` is glazed clay again.
        public var cutFrom: BuiltSurface??

        public init() {}

        /// The numbers by name, as they are said.
        public static let names = ["kind", "size", "color", "contrast", "sharpness", "warp", "stretch",
                                   "roughness", "relief", "seed", "photo", "grain", "species", "cut", "figure",
                                   "knots", "finish", "tint", "layout", "start", "surface", "grout", "joint", "cutFrom"]

        /// Says something about the wood.
        var saysWood: Bool {
            species != nil || cut != nil || figure != nil || knots != nil || finish != nil || tintHex != nil
        }

        /// Whether it is about a built surface: names one, or changes the one
        /// `pattern` is without naming another kind.
        func isBuilt(over pattern: MaterialPattern?) -> Bool {
            if surface != nil { return true }
            return pattern?.kind.isBuilt == true && kind == nil && photo == nil && species == nil && cut == nil && figure == nil
        }

        /// `pattern` with these said over it as a built surface; a surface
        /// newly named comes at its own size, keeping a colour, a joint and a
        /// finish already chosen where it takes them.
        func builtOver(_ pattern: MaterialPattern?) -> MaterialPattern {
            let old = pattern?.built
            var look = old ?? BuiltLook(surface ?? .orangePeel)
            if let surface { look.surface = surface }
            var p: MaterialPattern
            if let pattern, old?.surface == look.surface {
                p = pattern
            } else {
                // A glaze's grout is not a brick's mortar.
                if old?.surface.family != look.surface.family { look = BuiltLook(look.surface) }
                p = MaterialPattern(look, seed: pattern?.seed ?? 0)
            }
            if let builtFinish { look.finish = builtFinish }
            if let bond { look.layout = bond }
            if let hex = tintHex ?? colorHex { look.tintHex = hex }
            if let groutHex { look.groutHex = groutHex }
            if let grout { look.grout = grout }
            if let cutFrom { look.cutFrom = cutFrom }
            p.built = look
            if let size { p.size = size }
            if let relief { p.relief = relief }
            if let roughness { p.roughness = roughness }
            if let seed { p.seed = seed }
            if let contrast { p.contrast = contrast }
            return p.bounded
        }

        public var isEmpty: Bool { self == Change() }

        /// `pattern` with these said over it; a new kind starts from that
        /// kind's own numbers, at its true size on `material` when one is
        /// given, before the rest are said over it.
        public func applied(to pattern: MaterialPattern?, on material: NaturalMaterial? = nil) -> MaterialPattern {
            if isBuilt(over: pattern) { return builtOver(pattern) }
            let pattern = pattern?.kind.isBuilt == true ? nil : pattern
            var p: MaterialPattern
            // Wood is boards unless it is said to be rings.
            var kind = kind ?? (photo != nil ? .photo : nil)
            if layout != nil { kind = .stripes }
            if saysWood, !MaterialPattern.woodKinds.contains(kind ?? pattern?.kind ?? .noise) { kind = .stripes }
            if let kind, kind != pattern?.kind {
                p = MaterialPattern(kind: kind, on: material)
                if let pattern {
                    // A colour someone chose carries over; one that was only
                    // the last kind's start gives way to this one's.
                    if pattern.colorHex != "#000000" || material == nil { p.colorHex = pattern.colorHex }
                    p.seed = pattern.seed
                    // Boards of a wood turned to rings stay that wood.
                    if let look = pattern.wood, MaterialPattern.woodKinds.contains(kind) {
                        p.takeWood(look, from: nil, on: material)
                    }
                }
            } else {
                p = pattern ?? MaterialPattern(kind: .noise, on: material)
            }
            if let sharpness { p.sharpness = sharpness }
            if let warp { p.warp = warp }
            if let roughness { p.roughness = roughness }
            if let relief { p.relief = relief }
            if saysWood {
                // The wood first, so a number said beside it wins.
                let old = p.wood
                var look = old ?? WoodLook(species: species ?? WoodLook.species(for: material))
                if let species { look.species = species }
                if let cut { look.cut = cut }
                if let figure { look.figure = figure }
                if let knots { look.knots = knots }
                if let finish { look.finish = finish }
                if let tintHex {
                    look.tintHex = tintHex
                    // A colour alone is a stain, unless it is painted.
                    if look.finish?.takesTint != true { look.finish = .stained }
                }
                p.takeWood(look, from: old, on: material)
            }
            if let layout { p.takeLayout(layout, on: material) }
            if let size { p.size = size }
            if let colorHex { p.colorHex = colorHex }
            if let contrast { p.contrast = contrast }
            if let stretch { p.stretch = stretch }
            if let seed { p.seed = seed }
            if let photo { p.photo = photo }
            if let grain { p.grain = grain > 0 ? grain : nil }
            return p.bounded
        }
    }
}

extension MaterialPattern.Kind {
    fileprivate var startNumbers: (size: Double, contrast: Double, sharpness: Double, warp: Double, stretch: Double,
                                   relief: Double) {
        switch self {
        case .noise: (0.05, 0.35, 0.2, 0.4, 1, 0.000_5)
        case .cells: (0.3, 0.25, 0.85, 0.1, 1, 0.002)
        case .stripes: (0.15, 0.3, 0.9, 0.05, 8, 0.001)
        case .rings: (0.006, 0.5, 0.45, 0.5, 6, 0.000_2)
        case .photo: (1.0, 1, 0.5, 0, 1, 0.001)
        case .stone, .built: (0.1, 1, 0.5, 0.5, 1, 0)
        }
    }
}

// MARK: True size

extension MaterialPattern.Kind {
    /// What a pattern of this kind measures on `material` in the real world.
    /// Nil keeps the kind's own.
    struct TrueSize {
        var size: Double
        var stretch: Double?
        var relief: Double?
        var grain: Double?
        var colorHex: String?
        var contrast: Double?
        var warp: Double?
    }

    func trueSize(on material: NaturalMaterial) -> TrueSize {
        // A photo of a floor, a wall or a worktop spans about a metre.
        if self == .photo { return TrueSize(size: 1.0) }
        // A built surface comes at its own size, whatever it is laid on.
        if isBuilt { return TrueSize(size: 0.1) }
        switch material.family {
        case .wood:
            // Oak, ash or pine boards: 14 cm wide, 1.65 m long on average
            // (each board its own length between 0.9 and 2.4 m), cut
            // through growth lines 4 mm apart; a darker wood for the grain.
            let dark = material == .varnishedWood ? "#3E2412" : "#6A4626"
            switch self {
            case .stripes: return TrueSize(size: 0.14, stretch: 11.8, relief: 0.000_6, grain: 0.004,
                                           colorHex: dark, contrast: 0.5, warp: 0.5)
            case .rings: return TrueSize(size: 0.004, relief: 0.000_15, colorHex: dark, contrast: 0.55)
            case .cells: return TrueSize(size: 0.07, relief: 0.000_8, colorHex: dark, contrast: 0.3)
            case .noise: return TrueSize(size: 0.08, colorHex: dark, contrast: 0.25)
            case .photo, .stone, .built: return TrueSize(size: 1.0)
            }
        case .cloth, .soft:
            // A woven stripe or check, a fleck in the weave.
            switch self {
            case .stripes: return TrueSize(size: 0.012, stretch: 200, relief: 0.000_1)
            case .cells: return TrueSize(size: 0.008, relief: 0.000_1)
            case .rings: return TrueSize(size: 0.003)
            case .noise: return TrueSize(size: 0.02)
            case .photo, .stone, .built: return TrueSize(size: 1.0)
            }
        case .metal:
            // Tread plate, panels and brushed mottling.
            switch self {
            case .stripes: return TrueSize(size: 0.05, stretch: 20, relief: 0.000_3)
            case .cells: return TrueSize(size: 0.025, relief: 0.000_5)
            case .rings: return TrueSize(size: 0.002)
            case .noise: return TrueSize(size: 0.03)
            case .photo, .stone, .built: return TrueSize(size: 1.0)
            }
        case .other, .plastic, .glass, .water, .paint, .light, .plant:
            // Tiles 30 cm square, siding 10 cm, plaster's mottling.
            switch self {
            case .stripes: return TrueSize(size: 0.1, stretch: 30)
            case .cells: return TrueSize(size: 0.3, relief: 0.002)
            case .rings: return TrueSize(size: 0.006)
            case .noise: return TrueSize(size: 0.06)
            case .photo, .stone, .built: return TrueSize(size: 1.0)
            }
        }
    }
}

// MARK: Where a pattern lies

/// Where a pattern lies on what wears it: which way its run goes and where
/// it starts.
public struct MaterialPlacement: Hashable, Codable, Sendable {
    /// Degrees the run is turned about `facing`, anticlockwise seen from
    /// outside, 0 to 360.
    public var turn: Double
    /// How far the pattern is moved along its run, and across it, in metres.
    public var shiftAlong: Double
    public var shiftAcross: Double
    /// The way the face it was set on looks, in the model's own frame: the
    /// run is turned about it. Nil is up, for a whole part.
    public var facing: Vec3?
    /// The round face it lies on, found from the face's own triangles as it
    /// is drawn (`MaterialRound.swift`), never set in a document.
    public var round: Round?
    /// The timber it is, found the same way (`MaterialTimber.swift`), never
    /// set in a document.
    public var timber: Timber?
    /// The side of the surface the first board lies along, found from its
    /// triangles as it is drawn; nil starts at the model's own origin.
    public var start: PatternStart?

    public init(turn: Double = 0, shiftAlong: Double = 0, shiftAcross: Double = 0, facing: Vec3? = nil) {
        self.turn = turn
        self.shiftAlong = shiftAlong
        self.shiftAcross = shiftAcross
        self.facing = facing.map(\.normalized).flatMap { $0 == .zero ? nil : $0 }
    }

    public var bounded: MaterialPlacement {
        var p = self
        let t = turn.isFinite ? turn.truncatingRemainder(dividingBy: 360) : 0
        p.turn = t < 0 ? t + 360 : t
        p.shiftAlong = shiftAlong.isFinite ? shiftAlong : 0
        p.shiftAcross = shiftAcross.isFinite ? shiftAcross : 0
        if let f = facing, !(f.x.isFinite && f.y.isFinite && f.z.isFinite) { p.facing = nil }
        return p
    }

    /// The pattern's three directions in the model's frame: `along` its run,
    /// `across` it, and `facing` out of the surface. On a face (`facing`
    /// given, else this placement's own) the run starts level, as boards on a
    /// wall run side to side; then it is turned by `turn` about the face.
    public func axes(facing given: Vec3?) -> (along: Vec3, across: Vec3, facing: Vec3) {
        let w = (given ?? facing ?? Vec3(0, 1, 0)).normalized
        let normal = w == .zero ? Vec3(0, 1, 0) : w
        // Level: square to up and to the face. A face looking straight up or
        // down runs along x.
        var u = Vec3(0, 1, 0).cross(normal)
        if u.length < 1e-6 { u = Vec3(1, 0, 0) - normal * normal.x }
        u = u.normalized
        // On a level face the run goes along +x, as on a whole part.
        if abs(normal.y) > 1 - 1e-6 { u = Vec3(1, 0, 0) }
        if u.dot(Vec3(1, 0, 0)) < -1e-9 || (abs(u.x) < 1e-9 && u.z > 0) { u = -u }
        let v = normal.cross(u).normalized
        let a = bounded.turn * .pi / 180
        let along = u * cos(a) + v * sin(a)
        let across = normal.cross(along).normalized
        return (along, across, normal)
    }

    /// `point` (metres, the model's frame) in the pattern's own measure: how
    /// many features along the run, across it and out of the surface, from
    /// where the pattern starts. A solid pattern is a function of this alone.
    public func patternPoint(_ point: Vec3, size: Double, facing given: Vec3?) -> Vec3 {
        let a = axes(facing: given)
        let s = size > 0 && size.isFinite ? size : 1
        return Vec3((point.dot(a.along) - bounded.shiftAlong) / s, (point.dot(a.across) - bounded.shiftAcross) / s,
                    point.dot(a.facing) / s)
    }
}

// MARK: On a material

extension LitMaterial {
    /// This material with `pattern` laid on it where `placement` says; nil
    /// leaves it as it is.
    public func laid(_ pattern: MaterialPattern?, placement: MaterialPlacement?) -> LitMaterial {
        guard let pattern else { return self }
        var m = self
        var s = m.surface ?? LitSurface()
        s.pattern = pattern
        s.placement = placement
        // Boards with their own grain replace the wood's own, which always
        // runs one way whatever way the boards are turned.
        if pattern.grain != nil, s.detail == .wood { s.detailStrength = 0 }
        // A photo carries its own detail (its relief and polish are read
        // from it); the material's made detail would run across it.
        if pattern.kind == .photo { s.detailStrength = 0 }
        // A species is its own grain, whichever way its material's ran.
        if pattern.wood != nil { s.detailStrength = 0 }
        m.surface = s
        pattern.wood?.finish?.dress(&m)
        pattern.bounded.built?.dress(&m)
        return m
    }
}

// MARK: Worn on a model

extension ModelContent {

    /// The entry `surface` wears: its own, else the whole model's.
    func wornEntry(for surface: String?) -> ModelWorn? {
        if let surface, let own = worn?.first(where: { $0.surface == surface }) { return own }
        return worn?.first { $0.surface == nil }
    }

    /// The pattern on what `surface` wears: its own material's, else the
    /// whole model's. Nil with no pattern.
    public func pattern(for surface: String?) -> MaterialPattern? {
        wornEntry(for: surface)?.pattern
    }

    /// Where the pattern lies on `surface`.
    public func placement(for surface: String?) -> MaterialPlacement {
        wornEntry(for: surface)?.placement ?? MaterialPlacement()
    }

    /// Lays `pattern` on the material `surface` wears by its own choice (or
    /// the whole model's, nil); nil takes it off. A surface wearing no
    /// material of its own has nothing to lay it on and is left alone.
    public mutating func setPattern(_ pattern: MaterialPattern?, on surface: String?) {
        guard let at = worn?.firstIndex(where: { $0.surface == surface }) else { return }
        worn?[at].pattern = pattern?.bounded
    }

    /// Sets where the pattern on `surface`'s own material lies.
    public mutating func setPlacement(_ placement: MaterialPlacement?, on surface: String?) {
        guard let at = worn?.firstIndex(where: { $0.surface == surface }) else { return }
        worn?[at].placement = placement?.bounded
    }
}

extension ModelContent {

    /// What a set_model call says about a pattern, laid on: the surface
    /// takes the material it wears as its own first when it wears the whole
    /// model's, so the pattern is its alone; then the pattern, its turn and
    /// shift change as the call says. The call was checked first
    /// (`agentSetModel`).
    mutating func layPattern(_ call: AgentModelScreenCall) {
        let surface = call.surface
        if let surface, ownMaterial(for: surface) == nil, let inherited = material(for: surface) {
            let whole = wornEntry(for: nil)
            wear(inherited, on: surface)
            setPattern(whole?.pattern, on: surface)
            setPlacement(whole?.placement, on: surface)
        }
        if let made = call.pattern?.surface, worn?.contains(where: { $0.surface == surface }) != true { wear(made.under, on: surface) }
        guard worn?.contains(where: { $0.surface == surface }) == true else { return }
        if call.takesPatternOff {
            setPattern(nil, on: surface)
        } else if let change = call.pattern {
            let entry = wornEntry(for: surface)
            setPattern(change.applied(to: entry?.pattern, on: entry?.material), on: surface)
        }
        var place = wornEntry(for: surface)?.placement ?? MaterialPlacement()
        if let turn = call.turn { place.turn = turn }
        if let shift = call.shift, shift.count == 2 {
            place.shiftAlong = shift[0]
            place.shiftAcross = shift[1]
        }
        if let start = call.pattern?.start { place.start = start }
        if let facing = call.facing, surface != nil {
            let start = place.start
            place = MaterialPlacement(turn: place.turn, shiftAlong: place.shiftAlong, shiftAcross: place.shiftAcross, facing: facing)
            place.start = start
        }
        let plain = place.bounded == MaterialPlacement().bounded
        setPlacement(plain ? nil : place, on: surface)
    }
}

extension ModelerBody {
    /// The way the face a surface name (`Face<id>`) stands for looks, which a
    /// pattern set on it is turned about: a round face's is level and square
    /// to its axis (`MaterialPlacement.Round.facing`). Nil for a name that is
    /// no face, or a face the body has not got.
    public func patternFacing(of surface: String) -> Vec3? {
        guard surface.hasPrefix("Face"), let id = Int(surface.dropFirst(4)), let face = faces[id],
              case .plane(let plane) = face.surface else {
            return patternRound(of: surface)?.facing
        }
        return plane.normal
    }
}

extension ModelerUnits {
    /// The unit a pattern's size (`fine` false) or relief (`fine` true) is
    /// read and typed in, beside a model in this unit: a metric model's
    /// planks in centimetres and joints in millimetres, an imperial one's in
    /// inches. `per` is metres to one of it.
    public func patternMeasure(fine: Bool) -> (per: Double, mark: String) {
        switch unit {
        case .inches, .feetAndInches: (0.0254, "in")
        case .millimetres, .centimetres, .metres: fine ? (0.001, "mm") : (0.01, "cm")
        }
    }
}
