import Foundation

// MARK: - Real materials, layer by layer
//
// A real surface is not a look, it is layers: a body that scatters light
// under the surface (plastic, wax, a ceramic's clay), a specular skin whose
// strength comes from what it is made of (a metal's measured n and k, a
// dielectric's index of refraction), grooves that stretch its highlight
// (brushed metal), a varnish or glaze over it all, and for cloth a sheen
// from fibres standing up off it. `LitSurface` carries those layers beside
// the base colour, roughness, metal, coat and transmission `LitMaterial`
// always had, and the real-light renderer draws each one
// (`LightTransportShaders`, `natureAt`). `NaturalMaterial` names the
// combinations people know: tools, sized in real units, never a stored
// picture of anything.
//
// An iridescent finish (a soap film, oil on water, a beetle's shell) fits
// this model as one more layer: a thin film of a given thickness over the
// specular skin, which turns its reflectance into a colour that shifts with
// the angle. It belongs here, beside the coat, when it is built.

/// A metal's optical constants at red, green and blue (about 650, 550 and
/// 450 nanometres): the real part of its index of refraction (n) and how
/// strongly it absorbs (k). Its colour and how it whitens at a graze both
/// come from these, never from a picked colour.
public struct LitConductor: Hashable, Codable, Sendable {
    public var n: Vec3
    public var k: Vec3

    public init(n: Vec3, k: Vec3) {
        self.n = n
        self.k = k
    }

    // Measured values (refractiveindex.info, as tabulated for renderers).
    public static let gold = LitConductor(n: Vec3(0.143, 0.374, 1.442), k: Vec3(3.983, 2.385, 1.603))
    public static let silver = LitConductor(n: Vec3(0.155, 0.117, 0.138), k: Vec3(4.828, 3.122, 2.147))
    public static let copper = LitConductor(n: Vec3(0.200, 0.924, 1.102), k: Vec3(3.912, 2.452, 2.142))
    public static let aluminum = LitConductor(n: Vec3(1.657, 0.880, 0.521), k: Vec3(9.224, 6.270, 4.837))
    /// The plating on trim and wheels: an even, faintly cool mirror.
    public static let chromium = LitConductor(n: Vec3(3.110, 3.181, 2.323), k: Vec3(3.331, 3.329, 3.135))
    /// Brass, 70 parts copper to 30 zinc.
    public static let brass = LitConductor(n: Vec3(0.444, 0.527, 1.094), k: Vec3(3.695, 2.765, 1.829))
    /// Iron, which steel's surface is.
    public static let iron = LitConductor(n: Vec3(2.911, 2.950, 2.584), k: Vec3(3.089, 2.932, 2.767))

    /// How much light it mirrors at `cosine` of the angle from its normal,
    /// out of air: the exact Fresnel equations for a conductor, as the
    /// renderer works them (`fresnelConductor`).
    public func reflectance(cosine: Double) -> Vec3 {
        Vec3(Self.fresnel(cosine, n.x, k.x), Self.fresnel(cosine, n.y, k.y), Self.fresnel(cosine, n.z, k.z))
    }

    static func fresnel(_ cosine: Double, _ n: Double, _ k: Double) -> Double {
        let c = min(max(cosine, 0), 1)
        let c2 = c * c, s2 = 1 - c2
        let n2 = n * n, k2 = k * k
        let t0 = n2 - k2 - s2
        let a2b2 = (t0 * t0 + 4 * n2 * k2).squareRoot()
        let t1 = a2b2 + c2
        let a = max(0.5 * (a2b2 + t0), 0).squareRoot()
        let t2 = 2 * a * c
        let rs = (t1 - t2) / max(t1 + t2, 1e-12)
        let t3 = c2 * a2b2 + s2 * s2
        let t4 = t2 * s2
        let rp = rs * (t3 - t4) / max(t3 + t4, 1e-12)
        return min(max(0.5 * (rp + rs), 0), 1)
    }
}

/// Fine detail a surface carries in itself, worked out where the light lands
/// rather than looked up in a stored picture: it shades the colour, varies
/// the polish and tilts the surface a little.
public enum LitDetail: String, Hashable, Codable, Sendable, CaseIterable {
    case none
    /// Growth rings and the fibres along them: `detailScale` is the
    /// distance between rings.
    case wood
    /// Fine grooves drawn one way: `detailScale` is the width of a streak.
    case brushed
    /// Threads over and under each other: `detailScale` is one thread's
    /// spacing.
    case weave
    /// Fibres, pile or a blasted finish, with no direction: `detailScale` is
    /// the size of a speck.
    case grain
    /// Flat tows of fibre woven two over, two under, the cloth carbon parts
    /// are laid up in: `detailScale` is one tow's width.
    case twill
    /// Waves on water, driven by the wind and moving with time:
    /// `detailScale` is the length of the longest wave, `detailStrength`
    /// the wind (`MaterialTuning.wind`). Drawn on faces that look up.
    case waves
}

/// What a person or an agent tunes about fibres, each 0 to 1: how long they
/// are, how close together, how much they curl, how much they gather into
/// tufts, and how much one fibre's colour differs from the next.
public struct FibreLook: Hashable, Codable, Sendable {
    public var length: Double
    public var density: Double
    public var curl: Double
    public var clumping: Double
    public var variation: Double

    public init(length: Double, density: Double, curl: Double, clumping: Double, variation: Double) {
        self.length = length
        self.density = density
        self.curl = curl
        self.clumping = clumping
        self.variation = variation
    }

    /// Some of a look's controls, the rest left as they are (what an agent
    /// says).
    public struct Change: Hashable, Sendable {
        public var length: Double?
        public var density: Double?
        public var curl: Double?
        public var clumping: Double?
        public var variation: Double?

        public init(length: Double? = nil, density: Double? = nil, curl: Double? = nil, clumping: Double? = nil,
                    variation: Double? = nil) {
            self.length = length
            self.density = density
            self.curl = curl
            self.clumping = clumping
            self.variation = variation
        }

        /// The controls by name, as they are said.
        public static let names = ["length", "density", "curl", "clumping", "variation"]

        public func applied(to look: FibreLook) -> FibreLook {
            FibreLook(length: length ?? look.length, density: density ?? look.density, curl: curl ?? look.curl,
                      clumping: clumping ?? look.clumping, variation: variation ?? look.variation).bounded
        }
    }

    public var bounded: FibreLook {
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : (v == .infinity ? 1 : 0) }
        return FibreLook(length: unit(length), density: unit(density), curl: unit(curl), clumping: unit(clumping),
                         variation: unit(variation))
    }
}

/// Fibres standing up off a surface, in real units: fur, plush, felt. The
/// real-light renderer draws each one as a strand rooted in the surface,
/// lit as hair is (light off its skin, through it and back out), so a back
/// light makes a furry edge glow and its outline is broken by fibres.
public struct LitFibre: Hashable, Codable, Sendable {
    /// Root to tip, in metres.
    public var length: Double
    /// The gap between neighbouring fibres, in metres.
    public var spacing: Double
    /// Half a fibre's width at its root, in metres.
    public var radius: Double
    /// How far the fibres lie down along the surface, combed downward: 0
    /// stands them straight up (plush), 1 lays them nearly flat.
    public var lie: Double
    public var curl: Double
    public var clumping: Double
    public var variation: Double

    public init(length: Double, spacing: Double, radius: Double, lie: Double, curl: Double, clumping: Double,
                variation: Double) {
        self.length = length
        self.spacing = spacing
        self.radius = radius
        self.lie = lie
        self.curl = curl
        self.clumping = clumping
        self.variation = variation
    }

    /// Half a millimetre at a length of 0 to five centimetres at 1, evenly
    /// by ratio, so each step of the control looks like the same change.
    static let shortest = 0.000_5
    static let lengthRange = 100.0
    /// Four fibres to the square centimetre at 0 to a thousand at 1.
    static let sparsest = 4.0
    static let densityRange = 250.0
    /// A fibre's width as a share of the gap between fibres.
    static let widthShare = 0.3

    /// The fibres a look makes, lying down by `lie`.
    public init(look: FibreLook, lie: Double) {
        let l = look.bounded
        let perSquareCentimetre = Self.sparsest * pow(Self.densityRange, l.density)
        let spacing = 0.01 / perSquareCentimetre.squareRoot()
        self.init(length: Self.shortest * pow(Self.lengthRange, l.length), spacing: spacing,
                  radius: spacing * Self.widthShare, lie: lie, curl: l.curl, clumping: l.clumping,
                  variation: l.variation)
    }

    /// The look that makes these fibres.
    public var look: FibreLook {
        let b = bounded
        let perSquareCentimetre = pow(0.01 / b.spacing, 2)
        return FibreLook(length: log(b.length / Self.shortest) / log(Self.lengthRange),
                         density: log(perSquareCentimetre / Self.sparsest) / log(Self.densityRange),
                         curl: b.curl, clumping: b.clumping, variation: b.variation).bounded
    }

    public var bounded: LitFibre {
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        var f = self
        f.length = length.isFinite ? min(max(length, 0.000_2), 0.08) : 0.01
        f.spacing = spacing.isFinite ? min(max(spacing, 0.000_1), 0.02) : 0.001
        f.radius = radius.isFinite && radius > 0 ? min(radius, f.spacing * 0.45) : f.spacing * Self.widthShare
        f.lie = unit(lie)
        f.curl = unit(curl)
        f.clumping = unit(clumping)
        f.variation = unit(variation)
        return f
    }
}

extension LitSurface {
    /// How much duller a smudge leaves the polish of a wholly worn surface,
    /// as roughness, and how much of a surface smudges cover on average. A
    /// smudge is drawn only where it is seen big enough to read as one
    /// (`spansEnough` in the trace); anywhere else a worn surface is this
    /// much duller all over.
    public static let smudgeDulls = 0.2
    public static let smudgeShare = 0.27
}

extension LitMaterial {
    /// The material as its wear leaves it seen from too far off to tell one
    /// smudge from another. A mirror stays a mirror, as in the trace.
    public var dulledByWear: LitMaterial {
        guard var layers = surface, let wear = layers.wear, wear > 0 else { return self }
        let by = wear * LitSurface.smudgeDulls * LitSurface.smudgeShare
        let edge = transmission > 0 ? 0.1 : 0.2
        var m = self
        m.roughness = min(roughness + by, roughness < edge ? max(edge - 0.01, roughness) : 1)
        layers.coatRoughness = min(layers.coatRoughness + by, 1)
        m.surface = layers
        return m
    }
}

/// The layers of a real surface beyond the base colour, roughness, metal,
/// coat and transmission of its `LitMaterial`.
public struct LitSurface: Hashable, Codable, Sendable {
    /// A metal's measured constants: when set, its reflectance (and so its
    /// colour) comes from them, not from the base colour.
    public var conductor: LitConductor?
    /// A dielectric's index of refraction: how strongly paint, plastic or
    /// a glaze reflects, and how far glass bends what is seen through it.
    public var ior: Double
    /// How far light travels through glass before it has taken the base
    /// colour once, in metres: thin edges stay clear and thick ones deepen,
    /// as coloured glass does. 0 tints it where light enters, as before.
    public var absorptionDistance: Double
    /// How far the highlight is drawn out across the grooves of a brushed
    /// surface, 0 (round) to 1. The grooves run along the solid's own x.
    public var anisotropy: Double
    /// How rough the clear coat (a varnish, a glaze) is.
    public var coatRoughness: Double
    /// The soft glow at the edges of cloth, 0 to 1, from fibres standing up
    /// off it, in `sheenHex`, spread by `sheenRoughness`.
    public var sheen: Double
    public var sheenHex: String
    public var sheenRoughness: Double
    /// How much light goes under the surface and comes back out softened,
    /// 0 to 1: plastic, wax, a ceramic's body, rubber, paper. It wraps light
    /// past the line where the surface turns away, tinted `subsurfaceHex`.
    public var subsurface: Double
    public var subsurfaceHex: String
    public var detail: LitDetail
    /// The size of one ring, streak, thread or speck, in metres.
    public var detailScale: Double
    /// How strongly the detail shows, 0 to 1.
    public var detailStrength: Double
    /// How worn it is, 0 to 1: smudges in its polish, fine scratches that
    /// catch the light and the odd speck of dust, sized in metres like its
    /// detail. Nil (a plain surface, an older one saved) is none.
    public var wear: Double?
    /// Fibres standing up off it (fur, plush, felt). Nil for a bare surface.
    public var fibre: LitFibre?
    /// A pattern made by code over its colour, polish and relief
    /// (`MaterialPattern`), and where it lies. Nil is none.
    public var pattern: MaterialPattern?
    public var placement: MaterialPlacement?
    /// Metal flake in a paint, under its clear coat: how much, 0 to 1, and
    /// how big one is across, in metres. Nil is none.
    public var flake: Double?
    public var flakeSize: Double?
    /// Window glass (`MaterialTuning.tint`): how much light a pane as thick as a
    /// car's stops. Light goes straight through it. Nil is glass that bends.
    public var window: Double?
    /// The light it gives off in its own colour, in lit panels
    /// (`LitGlow.strength`). Nil is none.
    public var emission: Double?
    /// How much of that light is a beam ahead of each face
    /// (`MaterialTuning.beam`), which flares a lens looking into it. Nil is
    /// none.
    public var beam: Double?
    /// A thin sheet light passes through (a leaf, a petal, a paper
    /// lantern's skin): how much of the light falling on its back comes out
    /// of its front, scattered every way and taking its colour, 0 to 1. A
    /// leaf with the sun behind it glows. Nil is none.
    public var translucency: Double?

    public init(conductor: LitConductor? = nil, ior: Double = 1.5, absorptionDistance: Double = 0,
                anisotropy: Double = 0, coatRoughness: Double = 0.075, sheen: Double = 0,
                sheenHex: String = "#FFFFFF", sheenRoughness: Double = 0.3, subsurface: Double = 0,
                subsurfaceHex: String = "#FFFFFF", detail: LitDetail = .none, detailScale: Double = 0.001,
                detailStrength: Double = 0) {
        self.conductor = conductor
        self.ior = ior
        self.absorptionDistance = absorptionDistance
        self.anisotropy = anisotropy
        self.coatRoughness = coatRoughness
        self.sheen = sheen
        self.sheenHex = sheenHex
        self.sheenRoughness = sheenRoughness
        self.subsurface = subsurface
        self.subsurfaceHex = subsurfaceHex
        self.detail = detail
        self.detailScale = detailScale
        self.detailStrength = detailStrength
    }

    public var bounded: LitSurface {
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        var s = self
        s.ior = ior.isFinite ? min(max(ior, 1), 3) : 1.5
        s.absorptionDistance = absorptionDistance.isFinite ? max(absorptionDistance, 0) : 0
        s.anisotropy = unit(anisotropy)
        s.coatRoughness = coatRoughness.isFinite ? min(max(coatRoughness, LitMaterial.smoothest), 1) : 0.075
        s.sheen = unit(sheen)
        s.sheenRoughness = sheenRoughness.isFinite ? min(max(sheenRoughness, 0.07), 1) : 0.3
        s.subsurface = unit(subsurface)
        s.detailScale = detailScale.isFinite && detailScale > 0 ? min(detailScale, 1) : 0.001
        s.detailStrength = unit(detailStrength)
        s.wear = wear.map(unit)
        s.fibre = fibre?.bounded
        s.pattern = pattern?.bounded
        s.placement = placement?.bounded
        s.flake = flake.map(unit)
        s.flakeSize = flakeSize.map { $0.isFinite ? min(max($0, 0.000_01), 0.05) : MaterialTuning.standardFlakeSize }
        s.window = window.map(unit)
        s.emission = emission.map { $0.isFinite ? min(max($0, 0), LitGlow.brightest) : 0 }
        s.beam = beam.map(unit)
        s.translucency = translucency.map(unit)
        return s
    }

    /// How much a smooth dielectric of index `ior` mirrors square on.
    /// How far light goes through water before it has taken the water's
    /// colour once, in metres: a glass of water is clear, a deep pool blue.
    public static let waterColourDepth = 2.5

    /// The length of the longest wave the wind raises, in metres, `wind`
    /// 0 to 1: a breath of air ripples it in centimetres, a strong wind
    /// raises waves a metre long.
    public static func waveLength(wind: Double) -> Double {
        let w = wind.isFinite ? min(max(wind, 0), 1) : 0
        return 0.05 + 1.45 * pow(w, 1.5)
    }

    public static func reflectance(ior: Double) -> Double {
        let r = (ior - 1) / (ior + 1)
        return r * r
    }

    /// What is left of light crossing `distance` metres of glass of `color`:
    /// the colour once over every `absorptionDistance` (Beer and Lambert).
    public func transmittance(color: Vec3, through distance: Double) -> Vec3 {
        guard absorptionDistance > 0 else { return color }
        let p = max(distance, 0) / absorptionDistance
        return Vec3(pow(max(color.x, 0), p), pow(max(color.y, 0), p), pow(max(color.z, 0), p))
    }

    public var sheenRGB: Vec3 { LitColor.rgb(sheenHex) }
    public var subsurfaceRGB: Vec3 { LitColor.rgb(subsurfaceHex) }
}

// MARK: The materials people name

/// A real material by name: what a person picks in the Inspector and an
/// agent asks for. Each is built from the layers it needs, sized in metres.
public enum NaturalMaterial: String, CaseIterable, Hashable, Codable, Sendable {
    case clearGlass = "clear-glass"
    case frostedGlass = "frosted-glass"
    case polishedSteel = "polished-steel"
    case brushedAluminum = "brushed-aluminum"
    case anodizedAluminum = "anodized-aluminum"
    case gold
    case copper
    case glossyPlastic = "glossy-plastic"
    case softTouchPlastic = "soft-touch-plastic"
    case varnishedWood = "varnished-wood"
    case rawWood = "raw-wood"
    case velvet
    case fabric
    case ceramic
    case rubber
    case paper
    case fur
    case plush
    case felt
    case carPaint = "car-paint"
    case chrome
    case tintedGlass = "tinted-glass"
    case carbonFiber = "carbon-fiber"
    case light
    case brushedStainless = "brushed-stainless"
    case powderCoat = "powder-coat"
    case wroughtIron = "wrought-iron"
    case brass
    case bronze
    case water
    /// A green leaf: waxy on top, and a thin sheet that glows in its own
    /// colour with the light behind it.
    case leaf
    /// A tree's bark: deep, rough and ridged, the colour of its kind.
    case bark

    public enum Family: String, CaseIterable, Hashable, Sendable {
        case paint, glass, water, metal, plastic, wood, plant, cloth, soft, other, light

        public var title: String {
            switch self {
            case .paint: "Paint"
            case .glass: "Glass"
            case .water: "Water"
            case .metal: "Metal"
            case .plastic: "Plastic"
            case .wood: "Wood"
            case .plant: "Leaves and Bark"
            case .cloth: "Cloth"
            case .soft: "Fur, Plush and Felt"
            case .other: "Ceramic, Rubber, Carbon and Paper"
            case .light: "Light"
            }
        }
    }

    public var title: String {
        switch self {
        case .clearGlass: "Clear Glass"
        case .frostedGlass: "Frosted Glass"
        case .polishedSteel: "Polished Steel"
        case .brushedAluminum: "Brushed Aluminum"
        case .anodizedAluminum: "Anodized Aluminum"
        case .gold: "Gold"
        case .copper: "Copper"
        case .glossyPlastic: "Glossy Plastic"
        case .softTouchPlastic: "Soft-Touch Plastic"
        case .varnishedWood: "Varnished Wood"
        case .rawWood: "Raw Wood"
        case .velvet: "Velvet"
        case .fabric: "Fabric"
        case .ceramic: "Ceramic"
        case .rubber: "Rubber"
        case .paper: "Paper"
        case .fur: "Fur"
        case .plush: "Plush"
        case .felt: "Felt"
        case .carPaint: "Car Paint"
        case .chrome: "Chrome"
        case .tintedGlass: "Tinted Glass"
        case .carbonFiber: "Carbon Fiber"
        case .light: "Glowing Light"
        case .brushedStainless: "Brushed Stainless"
        case .powderCoat: "Powder Coat"
        case .wroughtIron: "Wrought Iron"
        case .brass: "Brass"
        case .bronze: "Bronze"
        case .water: "Water"
        case .leaf: "Leaf"
        case .bark: "Bark"
        }
    }

    public var family: Family {
        switch self {
        case .carPaint: .paint
        case .clearGlass, .frostedGlass, .tintedGlass: .glass
        case .polishedSteel, .brushedAluminum, .anodizedAluminum, .gold, .copper, .chrome, .brushedStainless, .powderCoat,
             .wroughtIron, .brass, .bronze: .metal
        case .glossyPlastic, .softTouchPlastic: .plastic
        case .varnishedWood, .rawWood: .wood
        case .velvet, .fabric: .cloth
        case .ceramic, .rubber, .paper, .carbonFiber: .other
        case .light: .light
        case .fur, .plush, .felt: .soft
        case .water: .water
        case .leaf, .bark: .plant
        }
    }

    /// Whether it wears the layer's own colour (plastic, cloth, coloured
    /// glass) or has its own (a bare metal, wood).
    public var takesColor: Bool {
        switch self {
        case .polishedSteel, .brushedAluminum, .gold, .copper, .chrome, .varnishedWood, .rawWood, .brushedStainless,
             .wroughtIron, .brass, .bronze: false
        default: true
        }
    }

    /// Its colour when the layer gives none, or when it keeps its own.
    public var defaultColorHex: String {
        switch self {
        case .clearGlass: "#F4F9F7"
        case .frostedGlass: "#F2F6F6"
        case .polishedSteel, .brushedAluminum: "#C8C9CB"
        case .anodizedAluminum: "#3C6EA8"
        case .gold: "#E8C063"
        case .copper: "#D9825B"
        case .glossyPlastic: "#C8352B"
        case .softTouchPlastic: "#2E3034"
        case .varnishedWood: "#8E5B34"
        case .rawWood: "#C9A27A"
        case .velvet: "#6B1C36"
        case .fabric: "#8C98A3"
        case .ceramic: "#EFEBE3"
        case .rubber: "#262729"
        case .paper: "#F0EDE6"
        case .fur: "#B39478"
        case .plush: "#C98DA0"
        case .felt: "#4F8A6F"
        case .carPaint: "#8E0A12"
        case .chrome: "#CFD0D1"
        case .tintedGlass: "#1F262B"
        case .carbonFiber: "#55575B"
        case .light: "#FFF4E2"
        case .brushedStainless: "#C2C3C4"
        case .powderCoat: "#1D1E20"
        case .wroughtIron: "#3A3A3C"
        case .brass: "#D6B25E"
        case .bronze: "#8C6540"
        // Clear water seen through a metre or two: the faint blue-green
        // water itself is, before a pool's tiles or a pond's bed add theirs.
        case .water: "#A9D8D3"
        // A summer leaf in full sun, and a broadleaf's grey-brown bark.
        case .leaf: "#4C7A2C"
        case .bark: "#5E5146"
        }
    }

    /// The nearest of the painted looks, for the picture drawn without a
    /// real light.
    public var paintedFinish: ExtrusionFinish {
        switch self {
        case .clearGlass, .frostedGlass, .tintedGlass, .water: .glass
        case .polishedSteel, .gold, .copper, .chrome, .brass, .bronze: .metal
        case .brushedAluminum, .anodizedAluminum, .brushedStainless: .brushed
        case .glossyPlastic, .ceramic, .carPaint, .carbonFiber, .light: .gloss
        case .varnishedWood, .leaf: .satin
        case .softTouchPlastic, .rawWood, .velvet, .fabric, .rubber, .paper, .fur, .plush, .felt, .powderCoat, .wroughtIron, .bark: .matte
        }
    }

    /// How worn it is (`LitSurface.wear`): a polished thing shows every
    /// smudge and scratch, cloth and paper hardly any.
    public var wear: Double {
        switch family {
        // A show car's finish: washed, polished and photographed.
        case .paint, .light: 0.05
        case .metal where self == .chrome: 0.1
        case .metal where self == .powderCoat || self == .wroughtIron: 0.25
        // A handrail is wiped by every hand that runs along it.
        case .metal where self == .brushedStainless: 0.15
        case .metal where self == .brass || self == .bronze: 0.35
        case .glass where self == .tintedGlass: 0.05
        case .other where self == .carbonFiber: 0.05
        case .metal: 0.7
        case .glass: 0.55
        case .plastic: 0.5
        case .wood: 0.4
        case .other: self == .paper ? 0.25 : 0.45
        case .cloth: 0.2
        case .soft: 0.1
        // Water heals itself: no smudge or scratch stays on it.
        case .water: 0
        // A leaf is clean and new each season; bark's ridges are its detail.
        case .plant: 0.05
        }
    }

    /// Its fibres as a person tunes them, nil for a material without any.
    public var fibreLook: FibreLook? {
        switch self {
        case .fur: FibreLook(length: 0.8, density: 0.55, curl: 0.15, clumping: 0.6, variation: 0.45)
        case .plush: FibreLook(length: 0.5, density: 0.8, curl: 0.08, clumping: 0.15, variation: 0.15)
        case .felt: FibreLook(length: 0.12, density: 0.9, curl: 0.85, clumping: 0, variation: 0.3)
        default: nil
        }
    }

    /// How far its fibres lie down: fur is combed flat-ish, plush stands up,
    /// felt's fuzz is matted every way.
    public var fibreLie: Double {
        switch self {
        case .fur: 0.25
        case .plush: 0.12
        case .felt: 0.45
        default: 0
        }
    }

    /// The material in full, wearing `tintHex` when it takes a colour.
    public func material(tintHex: String?) -> LitMaterial { material(tintHex: tintHex, fibres: nil) }

    /// The material in full, wearing `tintHex` when it takes a colour and,
    /// for one with fibres, the look `fibres` (its own when nil).
    public func material(tintHex: String?, fibres: FibreLook?) -> LitMaterial {
        material(tintHex: tintHex, fibres: fibres, finish: nil)
    }

    /// The material in full, tuned as `finish` says (`MaterialTuning`), whose
    /// colour wins over `tintHex`.
    public func material(tintHex: String?, fibres: FibreLook? = nil, finish: MaterialTuning?) -> LitMaterial {
        let look = finish?.bounded ?? MaterialTuning()
        let colour = takesColor ? (look.colorHex ?? tintHex ?? defaultColorHex) : defaultColorHex
        let coatRoughness = MaterialTuning.coatRoughness(look.gloss ?? MaterialTuning.standardGloss)
        func lit(_ roughness: Double, metal: Double = 0, coat: Double = 0, transmission: Double = 0,
                 _ surface: LitSurface) -> LitMaterial {
            var m = LitMaterial(colorHex: colour, roughness: roughness, metalness: metal, clearcoat: coat,
                                transmission: transmission)
            var worn = surface
            worn.wear = worn.wear ?? wear
            m.surface = worn
            return m
        }
        let rgb = LitColor.rgb(colour)
        let lighter = LitColor.hex(rgb.mixed(with: Vec3(1, 1, 1), by: 0.45))
        // What a matte thing sends back besides its colour goes as the colour
        // darkens: the light under its skin and off its fibres is paler than
        // it is only where there is colour to pale, and its broken-up skin
        // mirrors next to nothing (`mattedIndex`).
        let lit01 = Self.lightness(ofMatte: rgb)
        let under = LitColor.hex(rgb.mixed(with: Vec3(1, 1, 1), by: 0.45 * lit01))
        // Fibres catch the light as a brighter, purer version of their own
        // colour, not a paler one (the square root of the colour in light).
        let pure = Vec3(rgb.x.squareRoot(), rgb.y.squareRoot(), rgb.z.squareRoot())
        let fibre = LitColor.hex(rgb.mixed(with: pure, by: lit01))
        // The faint bloom on rubber and soft-touch paint is dust-fine and
        // lit by what is under it: grey on a pale one, nearly none on black.
        // A fixed grey lifted black tyres to mid grey.
        func bloom(_ grey: Double) -> String {
            let y = min(max(rgb.x, rgb.y, rgb.z) / 0.5, 1)
            return LitColor.hex(Vec3(grey, grey, grey) * y)
        }
        func matted(_ index: Double) -> Double { Self.mattedIndex(index, lightness: lit01) }
        switch self {
        case .clearGlass:
            return lit(LitMaterial.smoothest, transmission: 1, LitSurface(ior: 1.52, absorptionDistance: 0.08))
        case .frostedGlass:
            return lit(0.32, transmission: 1, LitSurface(ior: 1.52, absorptionDistance: 0.08))
        case .polishedSteel:
            return lit(0.07, metal: 1, LitSurface(conductor: .iron, detail: .grain, detailScale: 0.000_2,
                                                  detailStrength: 0.15))
        case .brushedAluminum:
            return lit(0.28, metal: 1, LitSurface(conductor: .aluminum, anisotropy: 0.8, detail: .brushed,
                                                  detailScale: 0.001, detailStrength: 0.7))
        case .anodizedAluminum:
            // Dyed oxide over the metal: the dye's colour in the reflection,
            // a fine blasted grain, a little of the brushing showing through.
            return lit(0.34, metal: 1, LitSurface(anisotropy: 0.2, detail: .grain, detailScale: 0.000_12,
                                                  detailStrength: 0.35))
        case .gold:
            return lit(0.14, metal: 1, LitSurface(conductor: .gold, detail: .grain, detailScale: 0.000_2,
                                                  detailStrength: 0.15))
        case .copper:
            return lit(0.17, metal: 1, LitSurface(conductor: .copper, detail: .grain, detailScale: 0.000_2,
                                                 detailStrength: 0.2))
        case .brushedStainless:
            return lit(0.3, metal: 1, LitSurface(conductor: .iron, anisotropy: 0.75, detail: .brushed,
                                                 detailScale: 0.000_6, detailStrength: 0.6))
        case .powderCoat:
            // Paint baked on as powder: an even satin with a fine skin.
            return lit(0.48, LitSurface(ior: 1.5, detail: .grain, detailScale: 0.000_6, detailStrength: 0.35))
        case .wroughtIron:
            // Hammered, blackened and waxed.
            return lit(0.5, metal: 0.75, LitSurface(detail: .grain, detailScale: 0.004, detailStrength: 0.9))
        case .brass:
            return lit(0.16, metal: 1, LitSurface(conductor: .brass, detail: .grain, detailScale: 0.000_2,
                                                 detailStrength: 0.2))
        case .bronze:
            return lit(0.3, metal: 1, LitSurface(detail: .grain, detailScale: 0.000_3, detailStrength: 0.3))
        case .glossyPlastic:
            return lit(0.1, LitSurface(ior: 1.49, subsurface: 0.3, subsurfaceHex: lighter))
        case .softTouchPlastic:
            return lit(0.62, LitSurface(ior: matted(1.49), sheen: 0.18, sheenHex: bloom(0.784), sheenRoughness: 0.5,
                                        subsurface: 0.12, subsurfaceHex: under, detail: .grain,
                                        detailScale: 0.000_08, detailStrength: 0.25))
        case .varnishedWood:
            return lit(0.5, coat: 1, LitSurface(ior: 1.5, coatRoughness: 0.05, subsurface: 0.1,
                                                subsurfaceHex: "#D9A066", detail: .wood, detailScale: 0.004,
                                                detailStrength: 0.75))
        case .rawWood:
            return lit(0.78, LitSurface(ior: 1.5, subsurface: 0.12, subsurfaceHex: "#E2B98A", detail: .wood,
                                        detailScale: 0.0035, detailStrength: 0.85))
        case .velvet:
            return lit(0.95, LitSurface(ior: matted(1.5), sheen: 1, sheenHex: fibre, sheenRoughness: 0.35, subsurface: 0.1,
                                        subsurfaceHex: under, detail: .grain, detailScale: 0.000_15,
                                        detailStrength: 0.3))
        case .fabric:
            return lit(0.9, LitSurface(ior: matted(1.5), sheen: 0.4, sheenHex: fibre, sheenRoughness: 0.5, subsurface: 0.1,
                                       subsurfaceHex: under, detail: .weave, detailScale: 0.0008,
                                       detailStrength: 0.8))
        case .ceramic:
            return lit(0.45, coat: 1, LitSurface(ior: 1.5, coatRoughness: 0.04, subsurface: 0.35,
                                                 subsurfaceHex: "#FFF2E0"))
        case .rubber:
            return lit(0.72, LitSurface(ior: matted(1.52), sheen: 0.12, sheenHex: bloom(0.604), sheenRoughness: 0.6,
                                        subsurface: 0.15, subsurfaceHex: under, detail: .grain,
                                        detailScale: 0.000_15, detailStrength: 0.4))
        case .paper:
            return lit(0.93, LitSurface(ior: 1.5, subsurface: 0.35, subsurfaceHex: "#FFFFFF", detail: .grain,
                                        detailScale: 0.000_25, detailStrength: 0.5))
        case .carPaint:
            // The colour coat with flakes of metal lying in it, nearly flat:
            // they mirror the light in the paint's colour and tip it, so the
            // colour is bright where light glances and deep where it does
            // not. Over it, the lacquer.
            let flake = look.flake ?? MaterialTuning.standardFlake
            var s = LitSurface(ior: 1.5, coatRoughness: coatRoughness)
            guard flake > 0 else { return lit(0.55, coat: 1, s) }
            s.flake = flake
            s.flakeSize = look.flakeSize ?? MaterialTuning.standardFlakeSize
            return lit(0.36 + 0.1 * flake, metal: 0.55 + 0.35 * flake.squareRoot(), coat: 1, s)
        case .chrome:
            return lit(LitMaterial.smoothest, metal: 1, LitSurface(conductor: .chromium))
        case .tintedGlass:
            var s = LitSurface(ior: 1.52, absorptionDistance: LitSurface.windowThickness)
            s.window = look.tint ?? MaterialTuning.standardTint
            return lit(LitMaterial.smoothest, transmission: 1, s)
        case .carbonFiber:
            return lit(0.44, metal: 0.85, coat: 1, LitSurface(ior: 1.55, anisotropy: 0.7, coatRoughness: coatRoughness,
                                                             detail: .twill, detailScale: look.weave ?? MaterialTuning.standardWeave,
                                                             detailStrength: 1))
        case .light:
            // A lit lens: its own light, behind clear glossy plastic, or
            // with no gloss a paper or frosted shade's plain face.
            let gloss = look.gloss ?? standardGloss
            var s = LitSurface(ior: 1.49, coatRoughness: 0.05)
            s.emission = look.brightness ?? MaterialTuning.standardBrightness
            s.beam = look.beam
            return lit(0.4 + 0.55 * (1 - gloss), coat: gloss, s)
        case .water:
            // Water bends light by 1.333 and takes its colour over metres;
            // the wind ruffles its top (`LitDetail.waves`).
            let wind = look.wind ?? MaterialTuning.standardWind
            return lit(LitMaterial.smoothest, transmission: 1,
                       LitSurface(ior: 1.333, absorptionDistance: LitSurface.waterColourDepth, detail: .waves,
                                  detailScale: LitSurface.waveLength(wind: wind), detailStrength: wind))
        case .leaf:
            // A leaf's waxy cuticle mirrors a soft sheen over a body that
            // scatters light inside it; it is thin enough that what falls on
            // its back comes through in its own, deeper green
            // (`LitSurface.translucency`): about as much passes as is sent
            // back, measured for green leaves (Jacquemoud and Ustin).
            var s = LitSurface(ior: 1.45, subsurface: 0.25, subsurfaceHex: lighter, detail: .grain,
                               detailScale: 0.000_6, detailStrength: 0.35)
            s.translucency = 0.85
            return lit(0.42, s)
        case .bark:
            // Ridged and fissured: deep grain that breaks up every highlight.
            return lit(0.92, LitSurface(ior: matted(1.5), subsurface: 0.05, subsurfaceHex: under, detail: .grain,
                                        detailScale: 0.004, detailStrength: 1))
        case .fur, .plush, .felt:
            // The skin or backing under the fibres is matte; the fibres
            // themselves catch the light (`LitFibre`).
            var surface = LitSurface(ior: 1.55)
            surface.fibre = (fibres ?? fibreLook).map { LitFibre(look: $0, lie: fibreLie) }
            return lit(1, surface)
        }
    }

    /// How light a matte thing of colour `rgb` is for its skin: 0 at black
    /// and near-black, 1 from a mid-dark colour up, where rubber, soft-touch
    /// paint and cloth are drawn exactly as measured.
    static func lightness(ofMatte rgb: Vec3) -> Double {
        let t = min(max((max(rgb.x, rgb.y, rgb.z) - 0.1) / 0.3, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// How much of its mirror a black matte skin keeps: enough to show its
    /// shape, too little to grey it.
    static let blackMirror = 0.05

    /// The index of refraction of a matte skin over a colour `lightness`
    /// light. A rough skin spreads the four percent it mirrors over
    /// everything in front of it, so under a studio's soft boxes it always
    /// finds one and black reads mid grey, where a glossy black mirrors a
    /// dark part of the room. Real black rubber and cloth are broken up finely
    /// enough to swallow most of it, so the mirror thins out with the colour.
    static func mattedIndex(_ index: Double, lightness: Double) -> Double {
        guard lightness < 1 else { return index }
        let mirrored = LitSurface.reflectance(ior: index) * (blackMirror + (1 - blackMirror) * lightness)
        let r = mirrored.squareRoot()
        return (1 + r) / (1 - r)
    }

    /// The material a person or an agent means, said loosely: its name or
    /// title in any case, with spaces, dashes or underscores, British
    /// spellings, or just its family ("glass", "metal", "wood").
    public init?(named said: String) {
        var key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for (from, to) in [("_", "-"), (" ", "-"), ("aluminium", "aluminum"), ("anodised", "anodized"),
                           ("softtouch", "soft-touch"), ("fibre", "fiber")] {
            key = key.replacingOccurrences(of: from, with: to)
        }
        while key.contains("--") { key = key.replacingOccurrences(of: "--", with: "-") }
        if let exact = NaturalMaterial(rawValue: key) {
            self = exact
            return
        }
        let loose: [String: NaturalMaterial] = [
            "glass": .clearGlass, "frosted": .frostedGlass, "metal": .polishedSteel, "steel": .polishedSteel,
            "aluminum": .brushedAluminum, "brushed": .brushedAluminum,
            "brushed-metal": .brushedAluminum, "anodized": .anodizedAluminum, "plastic": .glossyPlastic,
            "soft-touch": .softTouchPlastic, "matte-plastic": .softTouchPlastic, "wood": .varnishedWood,
            "cloth": .fabric, "linen": .fabric, "cotton": .fabric, "porcelain": .ceramic, "glaze": .ceramic,
            "furry": .fur, "faux-fur": .fur, "pelt": .fur, "fuzzy": .plush, "fleece": .plush, "plushy": .plush,
            "wool-felt": .felt, "felted": .felt,
            "paint": .carPaint, "metallic-paint": .carPaint, "metallic": .carPaint, "clear-coat": .carPaint,
            "clearcoat": .carPaint, "automotive-paint": .carPaint, "carbon": .carbonFiber,
            "window-glass": .tintedGlass, "smoked-glass": .tintedGlass, "tyre": .rubber, "tire": .rubber,
            "tyre-rubber": .rubber, "tire-rubber": .rubber, "emissive": .light, "glowing": .light,
            "glowing-light": .light, "lamp": .light,
            "stainless": .brushedStainless, "stainless-steel": .brushedStainless, "polished-stainless": .polishedSteel,
            "powder-coated": .powderCoat, "iron": .wroughtIron,
            "pool": .water, "pool-water": .water, "pond": .water, "lake": .water, "sea": .water, "ocean": .water,
            "river": .water, "fountain": .water, "sea-water": .water,
            "leaves": .leaf, "foliage": .leaf, "green-leaf": .leaf, "plant": .leaf, "grass": .leaf,
            "tree-bark": .bark, "trunk": .bark,
        ]
        guard let hit = loose[key] else { return nil }
        self = hit
    }
}

extension Extrusion {
    /// Dresses the solid in a real material (nil takes it off): the painted
    /// look follows with the nearest finish, and real light draws it in full.
    public mutating func wear(_ material: NaturalMaterial?) {
        self.material = material
        fibres = nil
        if let material { finish = material.paintedFinish }
    }

    /// The fibres it shows: a person's own look where they tuned one, else
    /// its material's. Nil for a material without fibres.
    public var fibreLook: FibreLook? {
        guard let own = material?.fibreLook else { return nil }
        return fibres ?? own
    }
}
