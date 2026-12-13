import CoreGraphics
import Foundation

// MARK: - Solids made from numbers
//
// Things for a real light to play on that nobody had to model: a sphere, a
// rounded block, a cylinder, a cone, a ring, a display plinth, an arched
// panel, a turned shape from a profile, cloth draped over a block and a
// curtain hanging in pleats. Each is a TOOL, made from a handful of numbers
// (how deep, how round, what the cloth lies over), never a stored subject:
// the same numbers give the same solid, any numbers give a solid.
//
// A solid lands as a model layer (`ModelContent.primitive` remembers what it
// was made from), so it is placed, turned, dressed in a real material per
// surface (`NaturalMaterial`), lit and shadowed exactly as a model a person
// brings in is. The mesh is built here, pure; PhotonzRender writes it out as
// the model's file.

/// What kind of solid.
public enum SolidKind: String, CaseIterable, Codable, Hashable, Sendable {
    case sphere
    /// A block with its edges rounded over by `roundness`.
    case box
    case cylinder
    case cone
    /// A ring: `thickness` is the tube's share of the ring's width.
    case torus
    /// A display plinth: wide, low, its top and bottom edges softened.
    case pedestal
    /// A panel with a round top, standing on its flat foot.
    case arch
    /// A shape turned on a lathe from a profile of points (radius, height).
    case turned
    /// A sheet dropped over a block (`drapeOver`) that settles in folds.
    case cloth
    /// A sheet hanging from its top edge in pleats.
    case curtain

    public var title: String {
        switch self {
        case .sphere: "Sphere"
        case .box: "Rounded Box"
        case .cylinder: "Cylinder"
        case .cone: "Cone"
        case .torus: "Torus"
        case .pedestal: "Pedestal"
        case .arch: "Arch"
        case .turned: "Turned Shape"
        case .cloth: "Draped Cloth"
        case .curtain: "Curtain"
        }
    }

    /// What a new one of this kind is called in the Layers list.
    public var layerName: String { title }

    /// The kinds a person adds from the Layer menu, in its order. A turned
    /// shape needs a profile, so it is the agent's.
    public static let menuKinds: [SolidKind] = [.sphere, .box, .cylinder, .cone, .torus, .pedestal, .arch,
                                                .cloth, .curtain]
}

/// What a draped cloth lies over.
public enum DrapeSupport: String, CaseIterable, Codable, Hashable, Sendable {
    case cylinder, box, sphere
}

/// One point of a turned solid's profile: how far out from its axis and how
/// high, in the shape's own units (they are fitted to the layer's box).
public struct ProfilePoint: Hashable, Codable, Sendable {
    public var radius: Double
    public var height: Double

    public init(_ radius: Double, _ height: Double) {
        self.radius = radius
        self.height = height
    }
}

/// A solid made from numbers. Its size is its layer's box: these say its
/// proportions and how it is made.
public struct SolidPrimitive: Hashable, Codable, Sendable {
    public var kind: SolidKind
    /// Its colour, #RRGGBB: what plastic, cloth, ceramic, glass and the like
    /// wear (bare metal and wood wear their own).
    public var colorHex: String
    /// Front to back, as a share of its width: a block, a plinth, an arch.
    /// Nil is the kind's own.
    public var depth: Double?
    /// How round its edges are, 0 (sharp) to 1 (as round as it can be).
    /// Nil is the kind's own.
    public var roundness: Double?
    /// Its height as a share of its width, where the kind has one (a block,
    /// a cylinder, a cone, a plinth, an arch, a curtain). Nil is the kind's own.
    public var height: Double?
    /// A ring's tube as a share of the ring's width, 0.05 to 0.45.
    public var thickness: Double?
    /// A plinth with square corners rather than round.
    public var square: Bool?
    /// What a cloth lies over. Nil is a cylinder.
    public var drapeOver: DrapeSupport?
    /// Which of the ways a cloth or a curtain could fall: another number
    /// is another fall of the same cloth.
    public var seed: Int?
    /// A turned solid's outline, bottom to top, radius then height.
    public var profile: [ProfilePoint]?
    /// It stands on the lit set's floor (or on the solid under it) wherever
    /// its frame lays it, at any depth and turn, still or keyed to move:
    /// add_solid floor. Nil stands it where it is laid, resting on what is
    /// just under it (`LitRest`).
    public var standsOnFloor: Bool?

    public init(kind: SolidKind, colorHex: String = "#D9D6D0", depth: Double? = nil, roundness: Double? = nil,
                height: Double? = nil, thickness: Double? = nil, square: Bool? = nil,
                drapeOver: DrapeSupport? = nil, seed: Int? = nil, profile: [ProfilePoint]? = nil) {
        self.kind = kind
        self.colorHex = colorHex
        self.depth = depth
        self.roundness = roundness
        self.height = height
        self.thickness = thickness
        self.square = square
        self.drapeOver = drapeOver
        self.seed = seed
        self.profile = profile
    }

    /// Its numbers brought into range, the kind's own filled in.
    public var bounded: Bounded {
        func clamp(_ v: Double?, _ fallback: Double, _ lo: Double, _ hi: Double) -> Double {
            guard let v, v.isFinite else { return fallback }
            return min(max(v, lo), hi)
        }
        let standard = Self.standard(for: kind)
        return Bounded(kind: kind,
                       depth: clamp(depth, standard.depth, 0.02, 4),
                       roundness: clamp(roundness, standard.roundness, 0, 1),
                       height: clamp(height, standard.height, 0.05, 6),
                       thickness: clamp(thickness, 0.3, 0.05, 0.45),
                       square: square ?? false,
                       drapeOver: drapeOver ?? .cylinder,
                       seed: seed ?? 1,
                       profile: Self.usable(profile))
    }

    /// The numbers it is made from, every one set.
    public struct Bounded: Hashable, Sendable {
        public var kind: SolidKind
        public var depth: Double
        public var roundness: Double
        public var height: Double
        public var thickness: Double
        public var square: Bool
        public var drapeOver: DrapeSupport
        public var seed: Int
        public var profile: [ProfilePoint]
    }

    /// A kind's own proportions: (depth, roundness, height), each a share of
    /// its width.
    static func standard(for kind: SolidKind) -> (depth: Double, roundness: Double, height: Double) {
        switch kind {
        case .sphere: (1, 1, 1)
        case .box: (1, 0.25, 1)
        case .cylinder: (1, 0.1, 1.2)
        case .cone: (1, 0.1, 1.1)
        case .torus: (1, 1, 0.3)
        case .pedestal: (1, 0.35, 0.55)
        case .arch: (0.14, 0.3, 1.45)
        case .turned: (1, 0, 1)
        case .cloth: (1, 0.3, 0.6)
        case .curtain: (0.12, 0, 0.8)
        }
    }

    /// A profile with at least two points, every number finite and the radii
    /// not below the axis; the standard (a smooth vase-free capsule) otherwise.
    static func usable(_ profile: [ProfilePoint]?) -> [ProfilePoint] {
        let points = (profile ?? []).filter { $0.radius.isFinite && $0.height.isFinite }
            .map { ProfilePoint(max($0.radius, 0), $0.height) }
        if points.count >= 2, points.contains(where: { $0.radius > 1e-6 }) { return points }
        return [ProfilePoint(0, 0), ProfilePoint(0.5, 0), ProfilePoint(0.5, 1), ProfilePoint(0, 1)]
    }

    /// The solid as triangles, centred on its middle, about a unit wide.
    public func mesh(detail: PrimitiveMesh.Detail = .fine) -> PrimitiveMesh {
        PrimitiveMesh.make(bounded, detail: detail)
    }

    /// The names of the surfaces it is made of, in order: what a material
    /// or a picture can be put on.
    public var surfaceNames: [String] {
        let b = bounded
        switch kind {
        case .pedestal, .cylinder: return ["Top", "Side", "Base"]
        case .cone: return ["Side", "Base"]
        case .cloth: return ["Cloth", "Under"]
        case .curtain: return ["Curtain"]
        case .box where b.square: return ["Box"]
        default: return [kind.title.replacingOccurrences(of: "Rounded ", with: "")]
        }
    }

    /// How wide it is for its height: the shape of the box it lands in.
    public var aspect: Double {
        let e = mesh(detail: .coarse).extent
        return e.y > 1e-6 ? Double(e.x / e.y) : 1
    }

    /// The box a solid of this `aspect` (width over height) stands in when
    /// asked for `frame`: as wide as asked on the bottom edge asked, as tall
    /// as its shape makes it, or, where its shape is the taller, as tall as
    /// asked and narrower, centred. The solid is drawn fitted inside its box,
    /// so a box of another shape would say its top is where it is not.
    public static func box(_ frame: CGRect, aspect: Double) -> CGRect {
        guard aspect.isFinite, aspect > 0, frame.width > 0, frame.height > 0 else { return frame }
        let height = (frame.width / CGFloat(aspect)).rounded()
        if height <= frame.height {
            return CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        }
        let width = (frame.height * CGFloat(aspect)).rounded()
        return CGRect(x: (frame.midX - width / 2).rounded(), y: frame.minY, width: width, height: frame.height)
    }
}

extension ModelContent {
    /// Whether the model is a solid made from numbers rather than a file.
    public var isPrimitive: Bool { primitive != nil }
}
