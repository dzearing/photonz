import Foundation

// MARK: - Plants grown by rules
//
// Trees, shrubs, a clipped hedge, a lawn, tall grass and potted plants for a
// model, so an architectural render feels lived in. Every one is GROWN here
// from a handful of numbers (its kind, a seed, the season, the box it fills)
// by general rules: a trunk that forks into branches and twigs, leaves
// scattered over the outside of a crown, needles in tiers on a cone, fronds
// arching off a stem, blades over soil. Nothing is a stored model or picture
// (task `foliage-and-water-in-a-model-trees-shrubs-grass`, the user's "no
// shipped libraries"), so the app stays small and no two copies are alike.
//
// A plant is a PART of a modelled model (`ModelerPart.plant`) whose body is
// the box it grows in: the box is what is moved, sized, copied and keyed, by
// the tools that already do that to any part, and the box is swapped for the
// grown plant wherever the model is drawn for its picture and its light
// (`fill`). The box's faces name the plant's surfaces (`PlantFaces`), so a
// material worn on a face dresses the leaves, the bark, the pot or the soil.

/// What kind of plant.
public enum PlantKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// A round-crowned tree in leaf: an oak, a maple, a plane.
    case broadleaf
    /// A cone of needles in tiers: a fir, a spruce, a pine.
    case conifer
    /// A tall bare trunk with a crown of arching fronds.
    case palm
    /// A slender pale trunk and a light, drooping crown of small leaves.
    case birch
    /// A dense, rounded bush.
    case shrub
    /// A hedge clipped to its box (or to `PlantClip`).
    case hedge
    /// A lawn: blades over the soil they grow from, as big as its box.
    case lawn
    /// A clump of tall ornamental grass, arching out.
    case tallGrass = "tall-grass"
    /// A broad-leaved indoor plant in a pot.
    case housePlant = "indoor-plant"
    /// A fern in a pot, its fronds arching out.
    case fern
    /// A rosette of thick leaves in a small pot.
    case succulent

    public var title: String {
        switch self {
        case .broadleaf: "Broadleaf Tree"
        case .conifer: "Conifer"
        case .palm: "Palm"
        case .birch: "Birch"
        case .shrub: "Shrub"
        case .hedge: "Hedge"
        case .lawn: "Lawn"
        case .tallGrass: "Tall Grass"
        case .housePlant: "Indoor Plant"
        case .fern: "Fern"
        case .succulent: "Succulent"
        }
    }

    /// It drops its leaves for the winter.
    public var isDeciduous: Bool { [.broadleaf, .birch, .shrub].contains(self) }
    /// It grows in a pot.
    public var isPotted: Bool { [.housePlant, .fern, .succulent].contains(self) }

    /// Its size when none is said, in metres: width, height, depth.
    public var standardSize: Vec3 {
        switch self {
        case .broadleaf: Vec3(6, 8, 6)
        case .conifer: Vec3(3.5, 9, 3.5)
        case .palm: Vec3(5, 7, 5)
        case .birch: Vec3(3.5, 9, 3.5)
        case .shrub: Vec3(1.2, 1, 1.2)
        case .hedge: Vec3(3, 1.5, 0.8)
        case .lawn: Vec3(4, 0.06, 4)
        case .tallGrass: Vec3(0.8, 1, 0.8)
        case .housePlant: Vec3(0.7, 1, 0.7)
        case .fern: Vec3(0.7, 0.55, 0.7)
        case .succulent: Vec3(0.2, 0.14, 0.2)
        }
    }

    /// A kind as a person or an agent says it, loosely.
    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        if let exact = PlantKind(rawValue: key) { self = exact; return }
        let loose: [String: PlantKind] = [
            "tree": .broadleaf, "broadleaf-tree": .broadleaf, "deciduous": .broadleaf, "oak": .broadleaf,
            "maple": .broadleaf, "plane": .broadleaf, "elm": .broadleaf, "beech": .broadleaf,
            "pine": .conifer, "fir": .conifer, "spruce": .conifer, "cedar": .conifer, "evergreen": .conifer,
            "christmas-tree": .conifer, "palm-tree": .palm, "birch-tree": .birch, "aspen": .birch,
            "bush": .shrub, "boxwood": .shrub, "topiary": .shrub, "hedgerow": .hedge, "grass": .lawn,
            "turf": .lawn, "tallgrass": .tallGrass, "ornamental-grass": .tallGrass, "reeds": .tallGrass,
            "houseplant": .housePlant, "house-plant": .housePlant, "pot-plant": .housePlant, "potted-plant": .housePlant,
            "indoor-plant": .housePlant, "monstera": .housePlant, "rubber-plant": .housePlant, "ferns": .fern,
            "cactus": .succulent, "echeveria": .succulent, "aloe": .succulent,
        ]
        guard let hit = loose[key] else { return nil }
        self = hit
    }
}

/// The time of year a plant is grown for.
public enum PlantSeason: String, CaseIterable, Codable, Hashable, Sendable {
    case spring, summer, autumn, winter

    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = PlantSeason(rawValue: key) { self = exact; return }
        switch key {
        case "fall": self = .autumn
        default: return nil
        }
    }
}

/// The shape a hedge or a shrub is clipped to.
public enum PlantClip: String, CaseIterable, Codable, Hashable, Sendable {
    /// Square to its box, the way a formal hedge is cut.
    case box
    /// A box with its corners and edges rounded.
    case rounded
    /// A ball (an ellipsoid, as wide and deep as its box).
    case ball
    /// A cone standing on its box's floor.
    case cone
}

/// A plant: what it is and which of the endless plants of its kind.
public struct PlantSpec: Hashable, Codable, Sendable {
    public var kind: PlantKind
    /// Which plant of its kind: another number grows another.
    public var seed: Int
    /// The time of year; nil is summer.
    public var season: PlantSeason?
    /// What a hedge or shrub is clipped to; nil is the kind's own (a hedge
    /// square, a shrub left natural).
    public var clip: PlantClip?
    /// How hard the wind blows on it when the scene plays, 0 still to 1 a
    /// gale (`PlantSway.swift`); nil is the kind's own (`windNow`).
    public var wind: Double?

    public init(kind: PlantKind, seed: Int = 1, season: PlantSeason? = nil, clip: PlantClip? = nil,
                wind: Double? = nil) {
        self.kind = kind
        self.seed = seed
        self.season = season
        self.clip = clip
        self.wind = wind
    }

    public var seasonNow: PlantSeason { season ?? .summer }

    /// A number that makes copies of one plant (component copies, a row of
    /// trees made with copies) grow alike but not the same: from the part's
    /// own id, so a copy grows the same plant every time it is drawn.
    public static func variant(of id: UUID) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        withUnsafeBytes(of: id.uuid) { bytes in
            for b in bytes { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        }
        return h
    }

    /// The steps that build the box a plant grows in, `size` metres (width
    /// along x, height, depth along z), its floor's middle at `at`.
    public static func boxSteps(at: Vec3, size: Vec3) -> [ModelerStep] {
        let w = max(size.x, 0.01) / 2, d = max(size.z, 0.01) / 2
        let h = max(size.y, 0.01)
        // Wound anticlockwise seen from above, so it faces up and pulls up.
        let square = [Vec3(at.x - w, at.y, at.z + d), Vec3(at.x + w, at.y, at.z + d),
                      Vec3(at.x + w, at.y, at.z - d), Vec3(at.x - w, at.y, at.z - d)]
        return [.draw(.polygon(square), on: .air), .pushPull(.last, by: h, newFace: false)]
    }

    // MARK: Growing

    /// The plant grown to fill `size` metres (width, height, depth), its
    /// foot's middle at the origin. Its surfaces are named `Leaves`, `Bark`,
    /// `Pot` and `Soil` (`PlantFaces.generic`).
    public func grow(size: Vec3, variant: UInt64 = 0) -> PrimitiveMesh {
        let s = SIMD3<Float>(Float(max(size.x, 0.01)), Float(max(size.y, 0.01)), Float(max(size.z, 0.01)))
        var g = PlantGrower(seed: UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 ^ variant
                                &+ UInt64(PlantKind.allCases.firstIndex(of: kind) ?? 0) &* 0xD1B5_4A32_D192_ED03,
                            size: s, season: seasonNow)
        switch kind {
        case .broadleaf: g.broadTree(birch: false)
        case .birch: g.broadTree(birch: true)
        case .conifer: g.conifer()
        case .palm: g.palm()
        case .shrub: g.clipped(clip ?? .ball, natural: clip == nil, hedge: false)
        case .hedge: g.clipped(clip ?? .box, natural: false, hedge: true)
        case .lawn: g.lawn()
        case .tallGrass: g.tallGrass()
        case .housePlant: g.housePlant()
        case .fern: g.fern()
        case .succulent: g.succulent()
        }
        g.fit()
        return g.mesh
    }

    /// The plant grown in `box` (a part's box as its model draws it, its
    /// surfaces named by its faces): standing on the box's floor, filling it,
    /// each of its surfaces named after the face that dresses it
    /// (`PlantFaces`). The box itself unchanged where its faces cannot be
    /// told apart.
    public func fill(box: PrimitiveMesh, variant: UInt64) -> PrimitiveMesh {
        guard let faces = PlantFaces(box: box) else { return box }
        let (lo, hi) = box.bounds
        let size = hi - lo
        var plant = grow(size: Vec3(Double(size.x), Double(size.y), Double(size.z)), variant: variant)
        plant.translate(SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2))
        let names = PlantFaces.generic
        for i in plant.surfaces.indices {
            switch plant.surfaces[i].name {
            case names.leaves: plant.surfaces[i].name = faces.leaves
            case names.bark: plant.surfaces[i].name = faces.bark
            case names.pot: plant.surfaces[i].name = faces.pot
            case names.soil: plant.surfaces[i].name = faces.soil
            default: break
            }
        }
        plant.extent = size
        return plant
    }

    // MARK: Dressing

    /// What each of its surfaces wears, as its kind and the season colour
    /// it: green leaves in summer, autumn's each their own warm shade, a
    /// birch's pale bark, a pot of fired clay.
    public func dress(_ faces: PlantFaces) -> [ModelWorn] {
        let look = PlantLook(self)
        var out = [ModelWorn(surface: faces.leaves, material: .leaf, pattern: look.leafPattern,
                             finish: MaterialTuning(colorHex: look.leaf))]
        out.append(ModelWorn(surface: faces.bark, material: .bark, pattern: look.barkPattern,
                             finish: MaterialTuning(colorHex: look.bark)))
        if let pot = look.pot {
            out.append(ModelWorn(surface: faces.pot, material: .ceramic, finish: MaterialTuning(colorHex: pot)))
        }
        if let soil = look.soil {
            out.append(ModelWorn(surface: faces.soil, material: .bark, finish: MaterialTuning(colorHex: soil)))
        }
        return out
    }
}

/// Which of a plant's box's faces names which of its surfaces: the top its
/// leaves, the bottom its bark, the side toward +x its pot, toward -x its
/// soil. Wearing a material on one of those faces dresses that surface.
public struct PlantFaces: Hashable, Sendable {
    public var leaves: String
    public var bark: String
    public var pot: String
    public var soil: String

    public init(leaves: String, bark: String, pot: String, soil: String) {
        self.leaves = leaves
        self.bark = bark
        self.pot = pot
        self.soil = soil
    }

    /// The names a plant grown on its own gives its surfaces.
    public static let generic = PlantFaces(leaves: "Leaves", bark: "Bark", pot: "Pot", soil: "Soil")

    /// The faces of a box as a model draws it, told apart by which way each
    /// looks. Nil where it has no top, bottom and two sides.
    public init?(box: PrimitiveMesh) {
        var looks: [(name: String, n: SIMD3<Float>)] = []
        for s in box.surfaces {
            var sum = SIMD3<Float>.zero
            var seen = Set<UInt32>()
            for i in s.indices where seen.insert(i).inserted { sum += box.normals[Int(i)] }
            looks.append((s.name, meshNormalized(sum, or: .zero)))
        }
        guard let top = looks.max(by: { $0.n.y < $1.n.y }), top.n.y > 0.7,
              let bottom = looks.min(by: { $0.n.y < $1.n.y }), bottom.n.y < -0.7 else { return nil }
        let sides = looks.filter { abs($0.n.y) < 0.3 }
        guard let east = sides.max(by: { $0.n.x < $1.n.x }), let west = sides.min(by: { $0.n.x < $1.n.x }),
              east.name != west.name else { return nil }
        self.init(leaves: top.name, bark: bottom.name, pot: east.name, soil: west.name)
    }
}

/// The colours and patterns a plant wears, by kind and season.
struct PlantLook {
    var leaf: String
    var leafPattern: MaterialPattern?
    var bark: String
    var barkPattern: MaterialPattern?
    var pot: String?
    var soil: String?

    init(_ spec: PlantSpec) {
        let season = spec.seasonNow
        // One autumn tree turns orange, another red, another gold.
        let autumn = [("#C9692A", "#8E2A1C"), ("#B8321E", "#E09A2E"), ("#D9A02E", "#9A5A1E")]
        let turn = autumn[abs(spec.seed) % autumn.count]
        // Leaves vary leaf to leaf: each cell of the pattern a leaf-sized
        // patch of its own shade.
        func mottle(_ hex: String, _ contrast: Double, size: Double = 0.18) -> MaterialPattern {
            MaterialPattern(kind: .cells, size: size, colorHex: hex, contrast: contrast, sharpness: 0.2, warp: 0.8,
                            relief: 0, seed: spec.seed)
        }
        bark = "#5E5146"
        switch spec.kind {
        case .broadleaf, .shrub:
            switch season {
            case .spring: leaf = "#7FA83A"; leafPattern = mottle("#A9C552", 0.4)
            case .summer: leaf = "#4C7A2C"; leafPattern = mottle("#6E8F2E", 0.35)
            case .autumn: leaf = turn.0; leafPattern = mottle(turn.1, 0.65)
            case .winter: leaf = "#7A5A36"; leafPattern = nil
            }
            if spec.kind == .shrub { bark = "#4E4236" }
        case .birch:
            switch season {
            case .spring: leaf = "#94B845"; leafPattern = mottle("#B7CC5A", 0.4, size: 0.12)
            case .summer: leaf = "#5E8A32"; leafPattern = mottle("#86A43C", 0.35, size: 0.12)
            case .autumn: leaf = "#D8B034"; leafPattern = mottle("#E8CC5A", 0.5, size: 0.12)
            case .winter: leaf = "#8A6A3E"; leafPattern = nil
            }
            // Pale papery bark, marked across with dark lenticels.
            bark = "#E4DFD4"
            barkPattern = MaterialPattern(kind: .stripes, size: 0.05, colorHex: "#2C2A27", contrast: 0.7,
                                          sharpness: 0.6, warp: 0.9, stretch: 4, relief: 0, seed: spec.seed)
        case .conifer:
            leaf = season == .winter ? "#243A26" : season == .spring ? "#3E6436" : "#2E4A2C"
            leafPattern = mottle(season == .spring ? "#6A8E48" : "#3C5A34", 0.35, size: 0.3)
            bark = "#5A4434"
        case .palm:
            leaf = season == .winter ? "#56743A" : "#5E8A3A"
            leafPattern = mottle("#8C9A48", 0.4, size: 0.4)
            bark = "#8A7B66"
        case .hedge:
            // Clipped evergreen: dark and glossy through the year.
            leaf = season == .winter ? "#2E4626" : season == .spring ? "#527F2E" : "#3C5E28"
            leafPattern = mottle("#5C7A34", 0.3, size: 0.1)
            bark = "#4A3C30"
        case .lawn:
            switch season {
            case .spring: leaf = "#4E8A2C"
            case .summer: leaf = "#3F7A26"
            case .autumn: leaf = "#557A2C"
            case .winter: leaf = "#7C8048"
            }
            leafPattern = mottle("#6A9238", 0.3, size: 0.5)
            soil = season == .winter ? "#4E5230" : "#2E4A1E"
        case .tallGrass:
            switch season {
            case .spring: leaf = "#7EA448"
            case .summer: leaf = "#6E9440"
            case .autumn: leaf = "#C2A46A"
            case .winter: leaf = "#B49A6E"
            }
            leafPattern = mottle("#B8B070", 0.35, size: 0.15)
        case .housePlant:
            leaf = "#2F6A2C"
            leafPattern = mottle("#3E7E34", 0.3, size: 0.12)
            pot = "#B5653E"
            soil = "#3A2C22"
        case .fern:
            leaf = "#4F8A34"
            leafPattern = mottle("#6E9E3C", 0.3, size: 0.08)
            pot = "#E6E1D8"
            soil = "#3A2C22"
        case .succulent:
            leaf = "#7FA08C"
            leafPattern = mottle("#B08AA0", 0.35, size: 0.03)
            pot = "#6E7C83"
            soil = "#4A3A2C"
        }
        if spec.kind.isPotted { bark = leaf }
    }
}

// MARK: - The grower

/// A small, fixed random series: the same seed always grows the same plant,
/// on any Mac and in any version (Swift's own hashing is seeded per run).
struct PlantRandom {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 to 1.
    mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * unit() }
    mutating func int(_ a: Int, _ b: Int) -> Int { a + Int(next() % UInt64(max(b - a + 1, 1))) }

    /// A direction evenly over the sphere.
    mutating func direction() -> SIMD3<Float> {
        let z = range(-1, 1), a = range(0, 2 * .pi)
        let r = (1 - z * z).squareRoot()
        return SIMD3(r * cos(a), z, r * sin(a))
    }
}

/// Grows one plant's triangles, in metres, its foot at the origin.
struct PlantGrower {
    var mesh = PrimitiveMesh()
    var rng: PlantRandom
    let size: SIMD3<Float>
    let season: PlantSeason

    init(seed: UInt64, size: SIMD3<Float>, season: PlantSeason) {
        rng = PlantRandom(state: seed)
        self.size = size
        self.season = season
    }

    var w: Float { size.x }
    var h: Float { size.y }
    var d: Float { size.z }
    let leaves = PlantFaces.generic.leaves
    let bark = PlantFaces.generic.bark

    static let up = SIMD3<Float>(0, 1, 0)

    /// Stretched or squeezed to exactly its box: foot on the floor, top at
    /// the box's top, as wide and deep as it, centred.
    mutating func fit() {
        let (lo, hi) = mesh.bounds
        let span = hi - lo
        guard span.x > 1e-6, span.y > 1e-6, span.z > 1e-6 else { return }
        let scale = SIMD3<Float>(w / span.x, h / span.y, d / span.z)
        let middle = SIMD3<Float>((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
        for i in mesh.positions.indices { mesh.positions[i] = (mesh.positions[i] - middle) * scale }
        for i in mesh.normals.indices { mesh.normals[i] = meshNormalized(mesh.normals[i] / scale) }
        mesh.extent = size
    }

    // MARK: Pieces

    /// A tapering tube along `points`, `radii` at each: a trunk, a branch, a
    /// stem. Rings are carried along the path so it never twists.
    mutating func tube(_ points: [SIMD3<Float>], _ radii: [Float], sides: Int, surface: String) {
        guard points.count >= 2 else { return }
        var rings: [[UInt32]] = []
        var carried: SIMD3<Float>?
        for (i, p) in points.enumerated() {
            let t = meshNormalized(points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)])
            var n: SIMD3<Float>
            if let c = carried, meshLength(c - t * meshDot(c, t)) > 1e-4 {
                n = meshNormalized(c - t * meshDot(c, t))
            } else {
                let ref: SIMD3<Float> = abs(t.y) < 0.9 ? Self.up : SIMD3(1, 0, 0)
                n = meshNormalized(meshCross(t, ref))
            }
            carried = n
            let b = meshCross(t, n)
            let r = radii[min(i, radii.count - 1)]
            var ring: [UInt32] = []
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let out = n * cos(a) + b * sin(a)
                ring.append(mesh.vertex(p + out * r, out, SIMD2(Float(k) / Float(sides), Float(i))))
            }
            rings.append(ring)
        }
        for i in 0..<(rings.count - 1) {
            for k in 0..<sides {
                let k1 = (k + 1) % sides
                mesh.quad(surface, rings[i][k], rings[i][k1], rings[i + 1][k1], rings[i + 1][k])
            }
        }
    }

    /// A curved path from `from` heading `dir` for `length`, bent by `bend`
    /// (added to its heading along the way): a branch reaching out and up,
    /// a frond drooping.
    func path(from: SIMD3<Float>, dir: SIMD3<Float>, length: Float, bend: SIMD3<Float>, steps: Int) -> [SIMD3<Float>] {
        var out = [from]
        var p = from
        let step = length / Float(steps)
        for i in 1...steps {
            let t = Float(i) / Float(steps)
            let heading = meshNormalized(dir + bend * t)
            p += heading * step
            out.append(p)
        }
        return out
    }

    /// A leaf from `base` along `dir`, its face toward `normal`: a pointed
    /// oval folded a little along its midrib, `length` long and `width` wide,
    /// its tip drooping by `droop` of its length.
    mutating func leaf(_ base: SIMD3<Float>, dir: SIMD3<Float>, normal: SIMD3<Float>, length: Float, width: Float,
                       droop: Float = 0.12, fold: Float = 0.15, surface: String? = nil) {
        let along = meshNormalized(dir)
        let side = meshNormalized(meshCross(along, normal), or: SIMD3(1, 0, 0))
        let n = meshNormalized(meshCross(side, along))
        let sag = SIMD3<Float>(0, -1, 0) * (length * droop)
        let tip = base + along * length + sag
        let m1 = base + along * (length * 0.32) + sag * 0.1, m2 = base + along * (length * 0.68) + sag * 0.45
        let lift = n * (width * fold)
        let name = surface ?? leaves
        let b = mesh.vertex(base, n), t = mesh.vertex(tip, n)
        let l1 = mesh.vertex(m1 - side * (width * 0.5) + lift, meshNormalized(n - side * 0.3))
        let r1 = mesh.vertex(m1 + side * (width * 0.5) + lift, meshNormalized(n + side * 0.3))
        let l2 = mesh.vertex(m2 - side * (width * 0.36) + lift, meshNormalized(n - side * 0.3))
        let r2 = mesh.vertex(m2 + side * (width * 0.36) + lift, meshNormalized(n + side * 0.3))
        mesh.triangle(name, b, r1, l1)
        mesh.quad(name, l1, r1, r2, l2)
        mesh.triangle(name, l2, r2, t)
    }

    /// A leaf facing out from the middle of a crown at `p`, held up toward
    /// the light, pointing anywhere across.
    mutating func crownLeaf(at p: SIMD3<Float>, out: SIMD3<Float>, length: Float, width: Float) {
        let facing = meshNormalized(out * 0.8 + Self.up * 0.9 + rng.direction() * 0.6)
        var across = meshCross(facing, rng.direction())
        if meshLength(across) < 1e-3 { across = SIMD3(1, 0, 0) }
        across = meshNormalized(across + out * 0.4 + SIMD3(0, -0.2, 0))
        leaf(p, dir: across, normal: facing, length: length * rng.range(0.8, 1.2), width: width * rng.range(0.8, 1.15),
             droop: rng.range(0.05, 0.25))
    }

    // MARK: Trees

    /// A broadleaf tree (or, `birch`, a slender pale one with a lighter,
    /// drooping crown): a trunk that forks into limbs, branches and, bare,
    /// twigs, and leaves over the outside of the crown.
    mutating func broadTree(birch: Bool) {
        let trunkTop = h * (birch ? rng.range(0.36, 0.44) : rng.range(0.28, 0.36))
        let trunkR = h * (birch ? 0.012 : 0.022) * rng.range(0.9, 1.15)
        let centre = SIMD3<Float>(0, trunkTop + (h - trunkTop) * 0.5, 0)
        let radii = SIMD3<Float>(w / 2, (h - trunkTop) / 2, d / 2)
        // The trunk, leaning a little, on up through the crown as a leader.
        let lean = SIMD3<Float>(rng.range(-0.05, 0.05), 0, rng.range(-0.05, 0.05))
        let leaderTop = birch ? 0.95 * h : 0.72 * h
        let trunk = path(from: .zero, dir: Self.up + lean, length: leaderTop, bend: -lean * 1.5, steps: 8)
        // Full to where the limbs leave it, then thinning to a twig.
        tube(trunk, (0...8).map { i in trunkR * (i < 4 ? 1.15 - Float(i) * 0.06 : 0.95 * (1 - Float(i - 3) / 5.6)) },
             sides: 10, surface: bark)
        func crownPoint(_ dir: SIMD3<Float>, _ r: Float) -> SIMD3<Float> { centre + dir * radii * r }
        let limbs = birch ? rng.int(8, 11) : rng.int(5, 8)
        var tips: [SIMD3<Float>] = []
        let bare = season == .winter
        for i in 0..<limbs {
            let around = (Float(i) + rng.range(-0.3, 0.3)) / Float(limbs) * 2 * .pi
            let rise = birch ? rng.range(0.55, 0.85) : rng.range(0.35, 0.75)
            let heading = meshNormalized(SIMD3(cos(around), rise, sin(around)))
            let startAt = trunk[min(Int(rng.range(birch ? 3.5 : 2.8, 6.5)), trunk.count - 1)]
            // Each limb ends inside the crown, among its leaves, never
            // hanging bare below them.
            let end = crownPoint(meshNormalized(SIMD3(cos(around), max(rise * 0.9 - (birch ? 0.2 : 0), 0.15), sin(around))), 0.72)
            let length = meshLength(end - startAt)
            let limb = path(from: startAt, dir: meshNormalized(end - startAt + SIMD3(0, length * 0.3, 0)), length: length,
                            bend: birch ? SIMD3(0, -0.45, 0) : SIMD3(0, 0.1, 0), steps: 4)
            let r0 = trunkR * (birch ? 0.45 : 0.55)
            tube(limb, (0...4).map { r0 * (1 - Float($0) / 5) }, sides: 7, surface: bark)
            tips.append(limb[limb.count - 1])
            // Branches off each limb, and twigs off those when bare.
            for _ in 0..<rng.int(2, 3) {
                let at = limb[rng.int(1, 3)]
                // Aimed at a point inside the crown, so no branch reaches
                // out past the leaves.
                var toward = meshNormalized(heading + rng.direction() * 0.9 + SIMD3(0, birch ? -0.1 : 0.2, 0))
                toward.y = max(toward.y, -0.35)
                let target = crownPoint(toward, 0.8)
                let off = meshNormalized(target - at)
                let reach = meshLength(target - at) * rng.range(0.7, 0.9)
                let branch = path(from: at, dir: off, length: reach, bend: birch ? SIMD3(0, -0.3, 0) : SIMD3(0, 0.05, 0),
                                  steps: 3)
                tube(branch, (0...3).map { r0 * 0.45 * (1 - Float($0) / 4) }, sides: 5, surface: bark)
                tips.append(branch[branch.count - 1])
                guard bare else { continue }
                for _ in 0..<3 {
                    let tAt = branch[rng.int(1, 3)]
                    let tTarget = crownPoint(meshNormalized(toward + rng.direction() * 0.6), 0.92)
                    let tOff = meshNormalized(tTarget - tAt)
                    let twig = path(from: tAt, dir: tOff, length: meshLength(tTarget - tAt) * rng.range(0.4, 0.7),
                                    bend: SIMD3(0, birch ? -0.8 : 0.3, 0), steps: 2)
                    tube(twig, (0...2).map { r0 * 0.18 * (1 - Float($0) / 3) }, sides: 4, surface: bark)
                }
            }
        }
        guard !bare else { return }
        // Leaves over the outside of the crown, thicker toward its skin, as
        // a real crown's are (the inside is shaded and sheds them).
        let crownSize = min(radii.x, radii.y, radii.z)
        var length = min(max(crownSize * (birch ? 0.085 : 0.1), 0.05), birch ? 0.22 : 0.34)
        var count = birch ? 3600 : 3400
        switch season {
        case .spring: length *= 0.8; count = count * 9 / 10
        case .autumn: count = count * 3 / 4
        default: break
        }
        let inner = SIMD3<Float>(max(radii.x - length, radii.x * 0.5), max(radii.y - length, radii.y * 0.5),
                                 max(radii.z - length, radii.z * 0.5))
        for _ in 0..<count {
            var dir = rng.direction()
            // A birch's crown hangs: more leaves low on it.
            if birch { dir = meshNormalized(dir + SIMD3(0, -0.25, 0)) }
            let r = 0.5 + 0.5 * rng.unit().squareRoot()
            // Lumpy: clumps of leaves at the ends of branches.
            let lump = 1 + 0.12 * sin(dir.x * 7 + Float(rng.state & 7)) * cos(dir.z * 6)
            let p = centre + dir * inner * (r * lump)
            crownLeaf(at: p, out: dir, length: length, width: length * (birch ? 0.6 : 0.62))
        }
    }

    /// A conifer: a straight trunk to the top and tiers of drooping branches
    /// shrinking up a cone, clothed in flat sprays of needles.
    mutating func conifer() {
        let trunkR = h * 0.016 * rng.range(0.9, 1.1)
        tube([.zero, SIMD3(0, h * 0.5, 0), SIMD3(0, h * 0.9, 0)], [trunkR, trunkR * 0.6, trunkR * 0.05], sides: 8, surface: bark)
        let base = h * rng.range(0.08, 0.16)
        let tiers = 24
        let spray = max(min(w, d) * 0.11, 0.06)
        for j in 0..<tiers {
            let t = (Float(j) + rng.range(0, 0.6)) / Float(tiers)
            let y = base + (h * 0.94 - base) * t
            let reach = (min(w, d) / 2 - spray) * pow(1 - t, 0.95) * rng.range(0.85, 1)
            guard reach > spray * 0.5 else { continue }
            let branches = rng.int(5, 8)
            for i in 0..<branches {
                let around = (Float(i) + rng.range(-0.35, 0.35)) / Float(branches) * 2 * .pi
                let out = SIMD3<Float>(cos(around), 0, sin(around))
                let limb = path(from: SIMD3(0, y, 0), dir: out + SIMD3(0, 0.15, 0), length: reach,
                                bend: SIMD3(0, -0.55, 0), steps: 3)
                tube(limb, [trunkR * 0.3, trunkR * 0.2, trunkR * 0.1, trunkR * 0.02], sides: 4, surface: bark)
                // Sprays along it, either side, lying near flat.
                let side = meshCross(out, Self.up)
                for k in 1...3 {
                    let p = limb[k]
                    let heading = meshNormalized(limb[min(k + 1, 3)] - limb[k - 1])
                    for s: Float in [-1, 1] {
                        let dir = meshNormalized(heading * 0.55 + side * s + SIMD3(0, -0.15, 0))
                        leaf(p, dir: dir, normal: meshNormalized(Self.up + rng.direction() * 0.3),
                             length: spray * rng.range(0.9, 1.3), width: spray * 0.6, droop: 0.2, fold: 0.05)
                    }
                    leaf(p, dir: meshNormalized(heading + SIMD3(0, -0.1, 0)), normal: Self.up,
                         length: spray * rng.range(1, 1.4), width: spray * 0.6, droop: 0.15, fold: 0.05)
                }
            }
        }
        // The leading shoot at the top: a spire of sprays narrowing to the
        // tip, clothing the trunk's end.
        for i in 0..<18 {
            let t = Float(i) / 17
            let a = Float(i) * 2.4
            let y = h * (0.86 + 0.13 * t)
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            leaf(SIMD3(0, y, 0), dir: meshNormalized(out * (0.9 - 0.5 * t) + Self.up * (0.45 + 0.5 * t)),
                 normal: meshNormalized(out * 0.3 + Self.up), length: spray * (1.3 - 0.9 * t) + (h - y) * t,
                 width: spray * 0.5, droop: 0.1 * (1 - t), fold: 0.05)
        }
    }

    /// A palm: a tall, slightly curved trunk and a crown of arching fronds,
    /// each a stem with narrow leaflets along both sides.
    mutating func palm() {
        let top = h * rng.range(0.72, 0.8)
        let around = rng.range(0, 2 * .pi)
        let bend = SIMD3<Float>(cos(around), 0, sin(around)) * rng.range(0.1, 0.25)
        let trunk = path(from: .zero, dir: Self.up + bend * 0.5, length: top, bend: -bend * 0.6, steps: 10)
        let r = h * 0.022
        tube(trunk, (0...10).map { i in r * (1.25 - 0.4 * Float(i) / 10) }, sides: 9, surface: bark)
        let crown = trunk[trunk.count - 1]
        let fronds = rng.int(11, 14)
        let reach = min(w, d) * 0.5
        for i in 0..<fronds {
            let a = (Float(i) + rng.range(-0.3, 0.3)) / Float(fronds) * 2 * .pi
            let rise = rng.range(-0.35, 1.1)
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            let rachis = path(from: crown, dir: out + SIMD3(0, rise, 0), length: reach * rng.range(0.85, 1),
                              bend: SIMD3(0, -1.6, 0), steps: 10)
            tube(rachis, (0...10).map { r * 0.18 * (1 - Float($0) / 11) }, sides: 4, surface: leaves)
            for k in 1..<rachis.count {
                let t = Float(k) / Float(rachis.count)
                let heading = meshNormalized(rachis[min(k + 1, rachis.count - 1)] - rachis[k - 1])
                let side = meshNormalized(meshCross(heading, Self.up), or: SIMD3(1, 0, 0))
                let leafLength = reach * 0.32 * sin(.pi * min(t * 1.1, 1)) + reach * 0.04
                for s: Float in [-1, 1] {
                    let dir = meshNormalized(heading * 0.5 + side * s + SIMD3(0, -0.35, 0))
                    leaf(rachis[k], dir: dir, normal: meshNormalized(Self.up + side * (-s * 0.5)),
                         length: leafLength, width: leafLength * 0.13, droop: 0.3, fold: 0.3)
                }
            }
        }
    }

    // MARK: Shrubs and hedges

    /// A point on the shape's skin at (u, v), each 0 to 1, and which way the
    /// skin looks there, inside a box `w` by `h` by `d` standing on the floor.
    func skin(_ clip: PlantClip, _ u: Float, _ v: Float, lumpy: Bool) -> (SIMD3<Float>, SIMD3<Float>) {
        let half = SIMD3<Float>(w / 2, h / 2, d / 2)
        let middle = SIMD3<Float>(0, h / 2, 0)
        let a = u * 2 * .pi
        switch clip {
        case .cone:
            let y = v * h
            let r = (1 - v)
            let p = SIMD3<Float>(cos(a) * half.x * r, y, sin(a) * half.z * r)
            return (p, meshNormalized(SIMD3(cos(a) * h / half.x, 1, sin(a) * h / half.z)))
        case .ball, .rounded, .box:
            let theta = v * .pi
            let dir = SIMD3<Float>(sin(theta) * cos(a), -cos(theta), sin(theta) * sin(a))
            // A superellipsoid: power 2 a ball, higher squarer.
            let power: Float = clip == .ball ? 2 : clip == .rounded ? 4 : 12
            let norm = pow(pow(abs(dir.x), power) + pow(abs(dir.y), power) + pow(abs(dir.z), power), 1 / power)
            var q = dir / max(norm, 1e-6)
            if lumpy {
                let bump = 1 + 0.1 * sin(dir.x * 5 + 1.3) * cos(dir.z * 4 + 0.7) + 0.06 * sin(dir.y * 7)
                q *= min(bump, 1)
            }
            let p = middle + q * half
            let g = SIMD3<Float>(pow(abs(q.x), power - 1) * (q.x < 0 ? -1 : 1) / half.x,
                                 pow(abs(q.y), power - 1) * (q.y < 0 ? -1 : 1) / half.y,
                                 pow(abs(q.z), power - 1) * (q.z < 0 ? -1 : 1) / half.z)
            return (p, meshNormalized(g, or: dir))
        }
    }

    /// A shrub or a hedge: a few stems from the ground, a dense core and
    /// leaves over the skin of its shape (`clip`), left natural (lumpy) or
    /// clipped smooth. A shrub drops its leaves in winter; a hedge does not.
    mutating func clipped(_ clip: PlantClip, natural: Bool, hedge: Bool) {
        let bare = season == .winter && !hedge
        // A square-cut hedge is a row of plants; anything round grows from
        // one root in the middle, its stems kept inside its shape.
        let row = hedge && (clip == .box || clip == .rounded)
        let stems = row ? max(Int(w * 3), 3) : rng.int(5, 8)
        let reach: Float = clip == .box || clip == .rounded ? 0.7 : 0.45
        for i in 0..<stems {
            let a = Float(i) / Float(stems) * 2 * .pi + rng.range(-0.3, 0.3)
            let foot = row ? SIMD3<Float>(rng.range(-0.45, 0.45) * w, 0, rng.range(-0.2, 0.2) * d)
                           : SIMD3<Float>(cos(a), 0, sin(a)) * (min(w, d) * 0.05)
            let out = meshNormalized(SIMD3(cos(a) * 0.5, 1, sin(a) * 0.5))
            let stem = path(from: foot, dir: out, length: h * reach, bend: SIMD3(cos(a), 0, sin(a)) * (reach - 0.1), steps: 3)
            let r = min(w, d, h) * 0.025
            tube(stem, [r, r * 0.7, r * 0.45, r * 0.2], sides: 5, surface: bark)
            guard bare else { continue }
            for _ in 0..<4 {
                let at = stem[rng.int(1, 3)]
                let twig = path(from: at, dir: meshNormalized(out + rng.direction()), length: h * rng.range(0.2, 0.35),
                                bend: SIMD3(0, 0.3, 0), steps: 2)
                tube(twig, [r * 0.3, r * 0.2, r * 0.05], sides: 4, surface: bark)
            }
        }
        guard !bare else { return }
        // The area of its skin, for how many leaves cover it.
        let area: Float = {
            switch clip {
            case .box: return w * d + 2 * h * (w + d)
            case .cone: return .pi * (w + d) / 4 * ((w + d) / 4 * (w + d) / 4 + h * h).squareRoot()
            case .ball, .rounded: return 4 * .pi * pow((w * h / 4 + w * d / 4 + h * d / 4) / 3, 1)
            }
        }()
        let count = min(max(Int(area * (hedge ? 900 : 1100)), 600), 5200)
        let length = min(max((area / Float(count)).squareRoot() * 1.9, 0.025), 0.16)
        // The core: the shape a little inside its skin, so nothing shows
        // through between the leaves but more leaves.
        let core: Float = 0.9
        let rows = 10, cols = 18
        var grid: [[UInt32]] = []
        for i in 0...rows {
            var row: [UInt32] = []
            for j in 0...cols {
                let (p, n) = skin(clip, Float(j) / Float(cols), Float(i) / Float(rows), lumpy: natural)
                let pulled = SIMD3<Float>(p.x * core, p.y * core + h * (1 - core) * 0.5, p.z * core)
                row.append(mesh.vertex(pulled, n))
            }
            grid.append(row)
        }
        for i in 0..<rows { for j in 0..<cols { mesh.quad(leaves, grid[i][j], grid[i][j + 1], grid[i + 1][j + 1], grid[i + 1][j]) } }
        for _ in 0..<count {
            let (p, n) = clip == .box ? boxSkin() : skin(clip, rng.unit(), Self.evenV(rng.unit(), clip), lumpy: natural)
            // Into the skin a little, never past it: a clipped edge is crisp.
            let at = p - n * (length * rng.range(0.3, 1.1))
            let facing = meshNormalized(n * 1.2 + rng.direction() * 0.7)
            var along = meshCross(facing, rng.direction())
            if meshLength(along) < 1e-3 { along = SIMD3(1, 0, 0) }
            leaf(at, dir: meshNormalized(along), normal: facing, length: length * rng.range(0.75, 1.15),
                 width: length * 0.62, droop: 0.05)
        }
    }

    /// The latitude for a skin point spread evenly over a ball's area.
    static func evenV(_ r: Float, _ clip: PlantClip) -> Float {
        guard clip != .cone else { return 1 - (1 - r).squareRoot() }
        return acos(1 - 2 * r) / .pi
    }

    /// A point on a box's sides and top (not its floor), by area, and its
    /// face's way out.
    mutating func boxSkin() -> (SIMD3<Float>, SIMD3<Float>) {
        let faces: [(Float, SIMD3<Float>)] = [(w * d, SIMD3(0, 1, 0)), (h * d, SIMD3(1, 0, 0)), (h * d, SIMD3(-1, 0, 0)),
                                              (w * h, SIMD3(0, 0, 1)), (w * h, SIMD3(0, 0, -1))]
        var pick = rng.unit() * faces.reduce(0) { $0 + $1.0 }
        var n = faces[0].1
        for f in faces {
            if pick < f.0 { n = f.1; break }
            pick -= f.0
        }
        let u = rng.range(-0.5, 0.5), v = rng.range(-0.5, 0.5)
        let p: SIMD3<Float>
        if n.y > 0.5 { p = SIMD3(u * w, h, v * d) }
        else if abs(n.x) > 0.5 { p = SIMD3(n.x * w / 2, (v + 0.5) * h, u * d) }
        else { p = SIMD3(u * w, (v + 0.5) * h, n.z * d / 2) }
        return (p, n)
    }

    // MARK: Grass

    /// A lawn: soil the size of the box and blades standing on it, as many
    /// as the area wants up to a limit, past which each blade grows wider.
    mutating func lawn() {
        // The soil a little above the blades' feet, so it is never drawn
        // level with a floor under it, flickering into it.
        let top = min(h * 0.05, 0.004)
        let a = mesh.vertex(SIMD3(-w / 2, top, -d / 2), Self.up), b = mesh.vertex(SIMD3(w / 2, top, -d / 2), Self.up)
        let c = mesh.vertex(SIMD3(w / 2, top, d / 2), Self.up), e = mesh.vertex(SIMD3(-w / 2, top, d / 2), Self.up)
        mesh.quad(PlantFaces.generic.soil, a, e, c, b)
        let wanted = w * d * 3400
        let count = Int(min(max(wanted, 200), 60_000))
        let wider = (wanted / Float(count)).squareRoot()
        for _ in 0..<count {
            let foot = SIMD3<Float>(rng.range(-0.5, 0.5) * w, 0, rng.range(-0.5, 0.5) * d)
            let tall = h * rng.range(0.55, 1)
            let lean = SIMD3<Float>(rng.range(-0.35, 0.35), 0, rng.range(-0.35, 0.35)) * tall
            let facing = rng.range(0, 2 * .pi)
            let side = SIMD3<Float>(cos(facing), 0, sin(facing)) * (0.0035 * wider)
            let n = meshNormalized(SIMD3(-sin(facing), 0.35, cos(facing)))
            let l = mesh.vertex(foot - side, n), r = mesh.vertex(foot + side, n)
            let t = mesh.vertex(foot + lean + SIMD3(0, tall, 0), n)
            mesh.triangle(leaves, l, r, t)
        }
    }

    /// A blade of grass from `foot`: a strip that tapers to a point,
    /// arching out along `out` and bowing over at its end.
    mutating func blade(_ foot: SIMD3<Float>, out: SIMD3<Float>, length: Float, width: Float, arch: Float) {
        let steps = 4
        let p = path(from: foot, dir: Self.up + out * 0.25, length: length, bend: out * arch + SIMD3(0, -arch * 0.8, 0),
                     steps: steps)
        let side = meshNormalized(meshCross(out, Self.up), or: SIMD3(1, 0, 0))
        var pairs: [(UInt32, UInt32)] = []
        for (i, q) in p.enumerated() where i < steps {
            let half = width * 0.5 * (1 - Float(i) / Float(steps))
            let heading = meshNormalized(p[i + 1] - q)
            let n = meshNormalized(meshCross(side, heading))
            pairs.append((mesh.vertex(q - side * half, n), mesh.vertex(q + side * half, n)))
        }
        for i in 0..<(pairs.count - 1) { mesh.quad(leaves, pairs[i].0, pairs[i].1, pairs[i + 1].1, pairs[i + 1].0) }
        let tip = mesh.vertex(p[steps], meshNormalized(meshCross(side, meshNormalized(p[steps] - p[steps - 1]))))
        if let last = pairs.last { mesh.triangle(leaves, last.0, last.1, tip) }
    }

    /// A clump of tall grass: blades from a tight crown, arching out.
    mutating func tallGrass() {
        let count = rng.int(120, 170)
        for _ in 0..<count {
            let a = rng.range(0, 2 * .pi)
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            let foot = out * (min(w, d) * 0.08 * rng.unit().squareRoot())
            blade(foot, out: out, length: h * rng.range(0.6, 1.05), width: max(h * 0.012, 0.004),
                  arch: rng.range(0.4, 1.3))
        }
    }

    // MARK: In a pot

    /// A pot turned on a lathe, `height` tall, its rim `top` across and its
    /// foot `foot`, with a lip; soil just under the rim. Returns how high the
    /// soil lies.
    mutating func pot(height: Float, foot: Float, top: Float) -> Float {
        let pot = PlantFaces.generic.pot, soil = PlantFaces.generic.soil
        let lip = height * 0.08
        let profile: [(Float, Float)] = [(0, 0), (foot, 0), (top, height - lip), (top * 1.07, height - lip),
                                         (top * 1.07, height), (top * 0.96, height), (top * 0.94, height * 0.88)]
        let sides = 24
        var rings: [[UInt32]] = []
        for (i, (r, y)) in profile.enumerated() {
            let next = profile[min(i + 1, profile.count - 1)], prev = profile[max(i - 1, 0)]
            let slope = SIMD2<Float>(next.0 - prev.0, next.1 - prev.1)
            var ring: [UInt32] = []
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let outward = SIMD3<Float>(cos(a), 0, sin(a))
                let n = meshNormalized(outward * slope.y - Self.up * slope.x, or: outward)
                ring.append(mesh.vertex(SIMD3(cos(a) * r, y, sin(a) * r), n))
            }
            rings.append(ring)
        }
        for i in 0..<(rings.count - 1) {
            for k in 0..<sides {
                let k1 = (k + 1) % sides
                mesh.quad(pot, rings[i][k], rings[i + 1][k], rings[i + 1][k1], rings[i][k1])
            }
        }
        let soilAt = height * 0.88
        let middle = mesh.vertex(SIMD3(0, soilAt, 0), Self.up)
        var rim: [UInt32] = []
        for k in 0..<sides {
            let a = Float(k) / Float(sides) * 2 * .pi
            rim.append(mesh.vertex(SIMD3(cos(a) * top * 0.94, soilAt, sin(a) * top * 0.94), Self.up))
        }
        for k in 0..<sides { mesh.triangle(soil, middle, rim[(k + 1) % sides], rim[k]) }
        return soilAt
    }

    /// A broad-leaved house plant: stems arching up out of a pot, each
    /// holding one big leaf out to the light.
    mutating func housePlant() {
        let soil = pot(height: h * 0.3, foot: w * 0.17, top: w * 0.23)
        let stems = rng.int(7, 10)
        for i in 0..<stems {
            let a = (Float(i) + rng.range(-0.3, 0.3)) / Float(stems) * 2 * .pi
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            let foot = SIMD3<Float>(0, soil, 0) + out * (w * 0.05 * rng.unit())
            let rise = rng.range(0.6, 1.6)
            let stem = path(from: foot, dir: out * 0.35 + SIMD3(0, rise, 0), length: (h - soil) * rng.range(0.45, 0.75),
                            bend: out * 0.9, steps: 4)
            let r = h * 0.007
            tube(stem, [r, r * 0.9, r * 0.8, r * 0.7, r * 0.6], sides: 5, surface: leaves)
            let end = stem[stem.count - 1]
            let heading = meshNormalized(out + SIMD3(0, rng.range(-0.3, 0.4), 0))
            let length = h * rng.range(0.24, 0.32)
            bigLeaf(end, dir: heading, normal: meshNormalized(Self.up + out * 0.25), length: length, width: length * 0.78)
        }
    }

    /// A big leaf in five bands along its length, its halves folded up off
    /// the midrib and its tip hanging.
    mutating func bigLeaf(_ base: SIMD3<Float>, dir: SIMD3<Float>, normal: SIMD3<Float>, length: Float, width: Float) {
        let along = meshNormalized(dir)
        let side = meshNormalized(meshCross(along, normal), or: SIMD3(1, 0, 0))
        let n = meshNormalized(meshCross(side, along))
        let bands = 6
        var rows: [(UInt32, UInt32, UInt32)] = []
        for i in 0...bands {
            let t = Float(i) / Float(bands)
            let mid = base + along * (length * t) + SIMD3(0, -1, 0) * (length * 0.35 * t * t)
            let half = width * 0.5 * pow(sin(.pi * min(t * 0.95 + 0.05, 1)), 0.8)
            let lift = n * (half * 0.25)
            rows.append((mesh.vertex(mid - side * half + lift, meshNormalized(n - side * 0.4)),
                         mesh.vertex(mid, n),
                         mesh.vertex(mid + side * half + lift, meshNormalized(n + side * 0.4))))
        }
        for i in 0..<bands {
            let a = rows[i], b = rows[i + 1]
            mesh.quad(leaves, a.0, a.1, b.1, b.0)
            mesh.quad(leaves, a.1, a.2, b.2, b.1)
        }
    }

    /// A fern: fronds arching out of a pot and down over its rim, each a
    /// stem with leaflets shrinking toward its tip.
    mutating func fern() {
        let soil = pot(height: h * 0.38, foot: w * 0.15, top: w * 0.2)
        let fronds = rng.int(16, 22)
        for i in 0..<fronds {
            let a = (Float(i) + rng.range(-0.4, 0.4)) / Float(fronds) * 2 * .pi
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            let rise = rng.range(0.6, 2.2)
            let frond = path(from: SIMD3(0, soil, 0) + out * (w * 0.03), dir: out + SIMD3(0, rise, 0),
                             length: w * 0.5 * rng.range(0.8, 1), bend: SIMD3(0, -2.2, 0) + out * 0.3, steps: 10)
            tube(frond, (0...10).map { h * 0.004 * (1 - Float($0) / 11) }, sides: 3, surface: leaves)
            for k in 1..<frond.count {
                let t = Float(k) / Float(frond.count)
                let heading = meshNormalized(frond[min(k + 1, frond.count - 1)] - frond[k - 1])
                let side = meshNormalized(meshCross(heading, Self.up), or: SIMD3(1, 0, 0))
                let leafLength = w * 0.12 * (1 - t * 0.8)
                for s: Float in [-1, 1] {
                    leaf(frond[k], dir: meshNormalized(heading * 0.35 + side * s), normal: Self.up,
                         length: leafLength, width: leafLength * 0.32, droop: 0.15, fold: 0.1)
                }
            }
        }
    }

    /// A succulent: a rosette of thick pointed leaves rising from the
    /// middle of a small pot.
    mutating func succulent() {
        let soil = pot(height: h * 0.45, foot: w * 0.32, top: w * 0.42)
        let rings: [(count: Int, rise: Float, length: Float)] = [(9, 0.25, 0.45), (8, 0.6, 0.36), (6, 1.0, 0.26), (4, 1.6, 0.16)]
        for (j, ring) in rings.enumerated() {
            for i in 0..<ring.count {
                let a = (Float(i) + Float(j) * 0.5 + rng.range(-0.15, 0.15)) / Float(ring.count) * 2 * .pi
                let out = SIMD3<Float>(cos(a), 0, sin(a))
                let dir = meshNormalized(out + SIMD3(0, ring.rise, 0))
                thickLeaf(SIMD3(0, soil, 0) + out * (w * 0.03), dir: dir, length: w * ring.length * rng.range(0.9, 1.1),
                          width: w * ring.length * 0.42)
            }
        }
    }

    /// A thick, pointed leaf: a wedge with a diamond section.
    mutating func thickLeaf(_ base: SIMD3<Float>, dir: SIMD3<Float>, length: Float, width: Float) {
        let side = meshNormalized(meshCross(dir, Self.up), or: SIMD3(1, 0, 0))
        let n = meshNormalized(meshCross(side, dir))
        let mid = base + dir * (length * 0.45)
        let tip = base + dir * length
        let corners = [mid + side * (width / 2), mid + n * (width * 0.22), mid - side * (width / 2), mid - n * (width * 0.22)]
        let b = mesh.vertex(base, -dir), t = mesh.vertex(tip, dir)
        let ids = corners.map { mesh.vertex($0, meshNormalized($0 - mid)) }
        for k in 0..<4 {
            let k1 = (k + 1) % 4
            mesh.triangle(leaves, ids[k], ids[k1], t)
            mesh.triangle(leaves, ids[k1], ids[k], b)
        }
    }
}
