import Foundation

// MARK: - Lamps built by rules
//
// A pendant, a recessed downlight, a wall sconce, a light strip, a table lamp
// and a floor lamp for a model, each built from a handful of numbers to fill
// a box, giving light in lumens at a warmth in kelvins the way a bulb's packet
// says it. Like a plant (`PlantGrowth.swift`) a lamp is a PART of a modelled
// model (`ModelerPart.lamp`) whose body is the box it fills, so it moves,
// copies, undoes and keys as any part does. Under a sun and sky its bulb is a
// real light (`LampSpec.lights`); drawn any other way it is a shape whose
// bulb wears the Light material.

/// What kind of lamp.
public enum LampKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// A dome on a cord, hung from the ceiling: its box's top is the ceiling.
    case pendant
    /// A ring set in the ceiling with its lamp above it, shining down.
    case downlight
    /// A metal tube on a wall, shining up it and down it.
    case sconce
    /// A bar of light under a shelf, in a cove or over a mirror.
    case strip
    /// A foot, a stem and a cloth shade, for a table.
    case table = "table-lamp"
    /// The same standing on the floor.
    case floor = "floor-lamp"

    public var title: String {
        switch self {
        case .pendant: "Pendant"
        case .downlight: "Downlight"
        case .sconce: "Wall Sconce"
        case .strip: "Light Strip"
        case .table: "Table Lamp"
        case .floor: "Floor Lamp"
        }
    }

    /// Its size when none is said, in metres: width, height, depth.
    public var standardSize: Vec3 {
        switch self {
        case .pendant: Vec3(0.4, 1, 0.4)
        case .downlight: Vec3(0.1, 0.012, 0.1)
        case .sconce: Vec3(0.1, 0.24, 0.13)
        case .strip: Vec3(1, 0.015, 0.02)
        case .table: Vec3(0.36, 0.55, 0.36)
        case .floor: Vec3(0.45, 1.55, 0.45)
        }
    }

    /// What it gives when nothing is said, as its usual bulb does.
    public var standardLumens: Double {
        switch self {
        case .pendant: 1100
        case .downlight: 700
        case .sconce: 500
        case .strip: 900
        case .table: 500
        case .floor: 1000
        }
    }

    public var standardKelvin: Double { self == .downlight || self == .strip ? 3000 : 2700 }

    /// It hangs: `at` is where it meets the ceiling, its box below.
    public var hangs: Bool { self == .pendant || self == .downlight }
    /// It stands against a wall, so which way it faces matters.
    public var faces: Bool { self == .sconce }

    /// A kind as a person or an agent says it, loosely.
    public init?(named said: String) {
        let key = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        if let exact = LampKind(rawValue: key) { self = exact; return }
        let loose: [String: LampKind] = [
            "hanging": .pendant, "pendant-light": .pendant, "pendant-lamp": .pendant, "ceiling-lamp": .pendant,
            "recessed": .downlight, "recessed-downlight": .downlight, "recessed-light": .downlight, "can": .downlight,
            "can-light": .downlight, "spotlight": .downlight, "wall-sconce": .sconce, "wall-light": .sconce,
            "wall-lamp": .sconce, "led-strip": .strip, "light-strip": .strip, "strip-light": .strip, "cove": .strip,
            "table": .table, "desk-lamp": .table, "bedside-lamp": .table, "lamp": .table, "floor": .floor,
            "standing-lamp": .floor,
        ]
        guard let hit = loose[key] else { return nil }
        self = hit
    }
}

/// A lamp by its numbers.
public struct LampSpec: Hashable, Codable, Sendable {
    public var kind: LampKind
    /// How much light its bulb gives full on.
    public var lumens: Double
    /// How warm: 2700 a warm bulb, 4000 an office, 6500 daylight.
    public var kelvin: Double
    /// Its dimmer: 0 off, 1 full on.
    public var level: Double
    /// Which way a wall light faces, in degrees about up from the model's
    /// front (+z): 90 is toward +x.
    public var facing: Double
    /// A strip shining up instead of down, as in a cove.
    public var up: Bool

    public init(kind: LampKind, lumens: Double? = nil, kelvin: Double? = nil, level: Double = 1, facing: Double = 0,
                up: Bool = false) {
        self.kind = kind
        self.lumens = lumens ?? kind.standardLumens
        self.kelvin = kelvin ?? kind.standardKelvin
        self.level = level
        self.facing = facing
        self.up = up
    }

    public static let lumensRange: ClosedRange<Double> = 0...20_000
    public static let kelvinRange: ClosedRange<Double> = 1800...10_000

    public var isOn: Bool { level > 0 && lumens > 0 }

    public var bounded: LampSpec {
        func held(_ v: Double, _ r: ClosedRange<Double>, _ or: Double) -> Double {
            v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : or
        }
        var s = self
        s.lumens = held(lumens, Self.lumensRange, kind.standardLumens)
        s.kelvin = held(kelvin, Self.kelvinRange, kind.standardKelvin)
        s.level = held(level, 0...1, 1)
        let f = facing.isFinite ? facing.truncatingRemainder(dividingBy: 360) : 0
        s.facing = f < 0 ? f + 360 : f
        return s
    }

    private enum CodingKeys: String, CodingKey { case kind, lumens, kelvin, level, facing, up }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = ((try? c.decodeIfPresent(LampKind.self, forKey: .kind)) ?? nil) ?? .table
        self.init(kind: kind, lumens: try c.decodeIfPresent(Double.self, forKey: .lumens),
                  kelvin: try c.decodeIfPresent(Double.self, forKey: .kelvin),
                  level: try c.decodeIfPresent(Double.self, forKey: .level) ?? 1,
                  facing: try c.decodeIfPresent(Double.self, forKey: .facing) ?? 0,
                  up: try c.decodeIfPresent(Bool.self, forKey: .up) ?? false)
    }

    // MARK: Where it stands

    /// The box it fills for a lamp said to be at `at`: hung from there, on
    /// that point of a wall, or standing there. A wall light's depth runs
    /// out from the wall the way it faces.
    public func box(at: Vec3, size: Vec3) -> (foot: Vec3, size: Vec3) {
        if kind.hangs { return (Vec3(at.x, at.y - size.y, at.z), size) }
        guard kind.faces else { return (at, size) }
        // Square to the room: turned a quarter, its width and depth change places.
        let out = Vec3(Double(self.out.x), 0, Double(self.out.z))
        let across = abs(out.x) > 0.5
        let turned = across ? Vec3(size.z, size.y, size.x) : size
        return (Vec3(at.x, at.y - size.y / 2, at.z) + out * (size.z / 2), turned)
    }

    /// The point it was said to be at, from the box it fills: `box`'s inverse.
    public func anchor(_ lo: Vec3, _ hi: Vec3) -> Vec3 {
        let mid = (lo + hi) * 0.5
        if kind.hangs { return Vec3(mid.x, hi.y, mid.z) }
        guard kind.faces else { return Vec3(mid.x, lo.y, mid.z) }
        let deep = abs(out.x) > 0.5 ? hi.x - lo.x : hi.z - lo.z
        return mid - Vec3(Double(out.x), 0, Double(out.z)) * (deep / 2)
    }

    /// The way out from the wall a wall light is on, square to the room.
    private var out: SIMD3<Float> {
        let a = facing * .pi / 180
        return abs(sin(a)) > abs(cos(a)) ? SIMD3(sin(a) > 0 ? 1 : -1, 0, 0) : SIMD3(0, 0, cos(a) >= 0 ? 1 : -1)
    }

    // MARK: Its light

    /// The lights its bulb is, filling the box from `lo` to `hi`: none when
    /// it is off. Real units (`LitLight.bulb`).
    public func lights(_ lo: Vec3, _ hi: Vec3) -> [LitLight] {
        let s = bounded, give = s.lumens * s.level
        guard give > 0 else { return [] }
        let size = hi - lo, m = Shape(size: size)
        let mid = Vec3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
        // A filament's glow warms as it is dimmed, a little.
        let kelvin = s.kelvin - 500 * (1 - s.level) * (s.kelvin < 3500 ? 1 : 0)
        switch kind {
        case .pendant:
            return [.bulb(at: mid + Vec3(0, m.shade * 0.34, 0), lumens: give, kelvin: kelvin, size: m.bulb * 2)]
        case .table, .floor:
            return [.bulb(at: mid + Vec3(0, size.y - m.shade * 0.5, 0), lumens: give, kelvin: kelvin, size: m.bulb * 2)]
        case .downlight:
            let from = mid - Vec3(0, 0.002, 0)
            return [.beam(at: from, toward: from - Vec3(0, 1, 0), lumens: give, kelvin: kelvin, cone: 110, softEdge: 0.8,
                          size: min(size.x, size.z) * 0.72)]
        case .sconce:
            let o = out, r = m.tube
            let c = mid + Vec3(Double(o.x), 0, Double(o.z)) * (abs(o.x) > 0.5 ? size.x / 2 - r : size.z / 2 - r)
            return [1.0, -1].map { way in
                let from = Vec3(c.x, way > 0 ? hi.y - 0.004 : lo.y + 0.004, c.z)
                return .beam(at: from, toward: from + Vec3(0, way, 0), lumens: give / 2, kelvin: kelvin, cone: 100,
                             softEdge: 0.8, size: r * 1.5)
            }
        case .strip:
            let along = size.x >= size.z
            let y = up ? hi.y + 0.001 : lo.y - 0.001
            let from = Vec3(mid.x, y, mid.z)
            var l = LitLight.bulb(at: from, lumens: give * 4, kelvin: kelvin)
            l.kind = .area
            l.target = from + Vec3(0, up ? 1 : -1, 0)
            l.panel = LitGlowPanel(across: along ? Vec3(1, 0, 0) : Vec3(0, 0, 1), halfWidth: max(size.x, size.z) / 2 * 0.98,
                                   halfHeight: min(size.x, size.z) / 2 * 0.8, halfThickness: 0)
            return [l]
        }
    }

    // MARK: Its shape

    /// The sizes its parts share, in metres.
    struct Shape {
        var radius: Double
        var shade: Double
        var bulb: Double
        var tube: Double

        init(size: Vec3) {
            radius = min(size.x, size.z) / 2
            shade = min(size.y * 0.45, radius * 1.25)
            bulb = min(0.03, radius * 0.3)
            tube = min(size.x, size.z) * 0.45
        }
    }

    /// Its surfaces: the shade (a dome's white inside, a lampshade's cloth),
    /// the metal and the bulb, on the box faces a plant's leaves, bark and
    /// pot lie on (`PlantFaces`).
    public static let shade = PlantFaces.generic.leaves, metal = PlantFaces.generic.bark, bulb = PlantFaces.generic.pot

    /// The lamp built to fill `size` metres, its foot's middle at the origin.
    public func grow(size given: Vec3) -> PrimitiveMesh {
        let size = Vec3(max(given.x, 0.004), max(given.y, 0.004), max(given.z, 0.004))
        let m = Shape(size: size)
        let H = Float(size.y), R = Float(m.radius), shade = Float(m.shade), b = Float(m.bulb)
        var g = LampBuilder()
        switch kind {
        case .pendant:
            // The rose on the ceiling, the cord, a dome with a white inside.
            let rose = min(0.05, R * 0.4)
            g.lathe(Self.metal, [(0, H), (rose, H), (rose, H - 0.012), (rose * 0.8, H - 0.022), (0.004, H - 0.022)])
            g.lathe(Self.metal, [(0.003, H - 0.02), (0.003, shade)])
            let neck = min(0.026, R * 0.3)
            func dome(_ r: Float, _ top: Float) -> [(Float, Float)] {
                (0...14).map { i in
                    let a = Float(i) / 14 * .pi / 2
                    return (neck * 0.6 + (r - neck * 0.6) * sin(a), top * cos(a))
                }
            }
            g.lathe(Self.metal, [(0.003, shade), (neck * 0.6, shade)])
            g.lathe(Self.metal, dome(R, shade * 0.999))
            g.lathe(Self.shade, dome(R - 0.0015, shade - 0.0015))
            g.lathe(Self.metal, [(R, 0), (R - 0.0015, 0)])
            g.ball(Self.bulb, SIMD3(0, shade * 0.34, 0), b)
        case .table, .floor:
            // A weighted foot, a stem, a drum of cloth open top and bottom.
            let foot = kind == .table ? R * 0.42 : R * 0.6, thick = kind == .table ? Float(0.018) : 0.022
            g.lathe(Self.metal, [(0, 0), (foot, 0), (foot, thick * 0.7), (foot * 0.94, thick), (0.006, thick)])
            let stem = min(0.007, R * 0.1)
            g.lathe(Self.metal, [(stem, thick), (stem, H - shade * 0.62)])
            g.lathe(Self.metal, [(stem * 2.2, H - shade * 0.72), (stem * 2.2, H - shade * 0.6), (0, H - shade * 0.6)])
            g.ball(Self.bulb, SIMD3(0, H - shade * 0.5, 0), b)
            g.lathe(Self.shade, [(R * 0.8, H), (R, H - shade)])
            // The wires round the shade's top and bottom.
            for (r, y) in [(R * 0.8, H - 0.0015), (R, H - shade + 0.0015)] {
                g.lathe(Self.metal, [(r - 0.0015, y - 0.0015), (r, y - 0.0015), (r, y + 0.0015), (r - 0.0015, y + 0.0015)])
            }
        case .downlight:
            // A ring just proud of the ceiling round a white baffle.
            g.lathe(Self.metal, [(R, H), (R, H * 0.3), (R * 0.96, 0), (R * 0.78, 0), (R * 0.75, H * 0.5)])
            g.lathe(Self.bulb, [(R * 0.76, H * 0.5), (0, H * 0.5)])
        case .sconce:
            let o = out, r = Float(m.tube), depth = abs(o.x) > 0.5 ? Float(size.x) : Float(size.z)
            let c = o * (depth / 2 - r)
            g.lathe(Self.metal, [(r, 0), (r, H)], at: c)
            g.lathe(Self.shade, [(r - 0.002, H), (r - 0.002, 0)], at: c)
            for y in [Float(0), H] { g.lathe(Self.metal, [(r - 0.002, y), (r, y)], at: c) }
            // The lamp inside, seen from above and below.
            g.lathe(Self.bulb, [(0, H * 0.72), (r - 0.002, H * 0.72)], at: c)
            g.lathe(Self.bulb, [(0, H * 0.28), (r - 0.002, H * 0.28)], at: c)
            // Its plate on the wall, and the arm between.
            let side = SIMD3<Float>(abs(o.z), 0, abs(o.x))
            func box(_ from: Float, _ to: Float, _ half: Float, _ y0: Float, _ y1: Float) {
                let p = o * from - side * half, q = o * to + side * half
                g.box(Self.metal, SIMD3(min(p.x, q.x), y0, min(p.z, q.z)), SIMD3(max(p.x, q.x), y1, max(p.z, q.z)))
            }
            box(-depth / 2, -depth / 2 + 0.008, abs(o.x) > 0.5 ? Float(size.z) / 2 : Float(size.x) / 2, H * 0.3, H * 0.7)
            box(-depth / 2 + 0.008, depth / 2 - 2 * r + 0.004, 0.012, H * 0.45, H * 0.55)
        case .strip:
            let x = Float(size.x) / 2, z = Float(size.z) / 2
            let split = up ? H * 0.3 : H * 0.7
            let bar = up ? (Float(0), H * 0.8) : (H * 0.2, H)
            g.box(Self.metal, SIMD3(-x, bar.0, -z), SIMD3(x, bar.1, z))
            let w = min(x, z) * 0.12
            g.box(Self.bulb, SIMD3(-x + w, up ? split : 0, -z + w), SIMD3(x - w, up ? H : split, z - w))
        }
        g.mesh.extent = SIMD3(Float(size.x), H, Float(size.z))
        return g.mesh
    }

    /// The lamp in place of its box's own faces, its surfaces named for them.
    public func fill(box: PrimitiveMesh) -> PrimitiveMesh {
        guard let faces = PlantFaces(box: box) else { return box }
        let (lo, hi) = box.bounds, size = hi - lo
        var made = grow(size: Vec3(Double(size.x), Double(size.y), Double(size.z)))
        made.translate(SIMD3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2))
        for i in made.surfaces.indices {
            switch made.surfaces[i].name {
            case Self.shade: made.surfaces[i].name = faces.leaves
            case Self.metal: made.surfaces[i].name = faces.bark
            case Self.bulb: made.surfaces[i].name = faces.pot
            default: break
            }
        }
        made.extent = size
        return made
    }

    // MARK: Dressing

    /// What its surfaces wear until someone says otherwise.
    public func dress(_ faces: PlantFaces) -> [ModelWorn] {
        let cloth = kind == .table || kind == .floor
        let warm = LitPhoto.white(kelvin: bounded.kelvin), most = max(warm.x, max(warm.y, warm.z))
        let glow = LitColor.hex(LitColor.encoded(warm * (1 / most)))
        let light: ModelWorn = isOn
            ? ModelWorn(surface: faces.pot, material: .light, finish: MaterialTuning(colorHex: glow))
            : ModelWorn(surface: faces.pot, material: .ceramic, finish: MaterialTuning(colorHex: "#F2EFE8"))
        return [ModelWorn(surface: faces.leaves, material: cloth ? .fabric : .powderCoat,
                          finish: MaterialTuning(colorHex: cloth ? "#EFE7D8" : "#F1EFEA")),
                ModelWorn(surface: faces.bark, material: .powderCoat,
                          finish: MaterialTuning(colorHex: kind == .downlight ? "#EFEDE8" : kind == .strip ? "#B9B8B4" : "#2B2A28")),
                light]
    }
}

/// Turned, boxed and round pieces, both sides of each drawn by the renderer.
private struct LampBuilder {
    var mesh = PrimitiveMesh()
    static let around = 48

    /// A profile of (radius, height) turned about the upright through `at`.
    mutating func lathe(_ surface: String, _ profile: [(Float, Float)], at: SIMD3<Float> = .zero) {
        let n = Self.around
        for (p, q) in zip(profile, profile.dropFirst()) {
            let dr = q.0 - p.0, dy = q.1 - p.1
            // Out from the axis for a wall, up or down for a flat ring.
            let tilt = meshNormalized(SIMD3(-dy, dr, 0), or: SIMD3(0, 1, 0))
            let s: Float = tilt.x < -1e-5 ? -1 : 1
            var rows: [(UInt32, UInt32)] = []
            for i in 0...n {
                let a = Float(i % n) / Float(n) * 2 * .pi, c = cos(a), z = sin(a)
                let normal = SIMD3(tilt.x * s * c, tilt.y * s, tilt.x * s * z)
                rows.append((mesh.vertex(at + SIMD3(p.0 * c, p.1, p.0 * z), normal, SIMD2(Float(i) / Float(n), 0)),
                             mesh.vertex(at + SIMD3(q.0 * c, q.1, q.0 * z), normal, SIMD2(Float(i) / Float(n), 1))))
            }
            for i in 0..<n {
                let (a, b) = rows[i], (d, c) = rows[i + 1]
                // Wound the way its normals look.
                let across = meshCross(mesh.positions[Int(b)] - mesh.positions[Int(a)],
                                       mesh.positions[Int(c)] - mesh.positions[Int(a)])
                let other = meshCross(mesh.positions[Int(c)] - mesh.positions[Int(a)],
                                      mesh.positions[Int(d)] - mesh.positions[Int(a)])
                if meshDot(across + other, mesh.normals[Int(a)]) >= 0 {
                    mesh.quad(surface, a, b, c, d)
                } else {
                    mesh.quad(surface, a, d, c, b)
                }
            }
        }
    }

    mutating func ball(_ surface: String, _ at: SIMD3<Float>, _ r: Float) {
        let steps = 12
        lathe(surface, (0...steps).map { i in
            let a = Float(i) / Float(steps) * .pi
            return (r * sin(a), at.y - r * cos(a))
        }, at: SIMD3(at.x, 0, at.z))
    }

    mutating func box(_ surface: String, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>) {
        guard hi.x > lo.x, hi.y > lo.y, hi.z > lo.z else { return }
        func face(_ n: SIMD3<Float>, _ c: [SIMD3<Float>]) {
            let v = c.map { mesh.vertex($0, n) }
            mesh.quad(surface, v[0], v[1], v[2], v[3])
        }
        func p(_ x: Bool, _ y: Bool, _ z: Bool) -> SIMD3<Float> { SIMD3(x ? hi.x : lo.x, y ? hi.y : lo.y, z ? hi.z : lo.z) }
        face(SIMD3(0, 0, 1), [p(false, false, true), p(true, false, true), p(true, true, true), p(false, true, true)])
        face(SIMD3(0, 0, -1), [p(true, false, false), p(false, false, false), p(false, true, false), p(true, true, false)])
        face(SIMD3(1, 0, 0), [p(true, false, true), p(true, false, false), p(true, true, false), p(true, true, true)])
        face(SIMD3(-1, 0, 0), [p(false, false, false), p(false, false, true), p(false, true, true), p(false, true, false)])
        face(SIMD3(0, 1, 0), [p(false, true, true), p(true, true, true), p(true, true, false), p(false, true, false)])
        face(SIMD3(0, -1, 0), [p(false, false, false), p(true, false, false), p(true, false, true), p(false, false, true)])
    }
}

// MARK: - What a part grows in its box

/// A part drawn as something grown in its box: a plant or a lamp.
public enum ModelerGrowth: Hashable, Sendable {
    case plant(PlantSpec)
    case lamp(LampSpec)

    /// Built to fill `size` metres, its foot's middle at the origin.
    public func grow(size: Vec3, variant: UInt64) -> PrimitiveMesh {
        switch self {
        case .plant(let s): s.grow(size: size, variant: variant)
        case .lamp(let s): s.grow(size: size)
        }
    }

    public func fill(box: PrimitiveMesh, variant: UInt64) -> PrimitiveMesh {
        switch self {
        case .plant(let s): s.fill(box: box, variant: variant)
        case .lamp(let s): s.fill(box: box)
        }
    }

    public func dress(_ faces: PlantFaces) -> [ModelWorn] {
        switch self {
        case .plant(let s): s.dress(faces)
        case .lamp(let s): s.dress(faces)
        }
    }
}

extension ModelerPart {
    /// What is drawn in its box in its place, or nil for its body.
    public var growth: ModelerGrowth? { plant.map(ModelerGrowth.plant) ?? lamp.map(ModelerGrowth.lamp) }
}

extension ModeledSolid {
    /// Every lamp of the model by its part's id.
    public var lamps: [UUID: LampSpec] {
        guard parts != nil else { return [:] }
        var out: [UUID: LampSpec] = [:]
        for part in partTree.parts { if let lamp = part.lamp { out[part.id] = lamp } }
        return out
    }
}
