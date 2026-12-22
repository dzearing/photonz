import Foundation

// MARK: - Plants in the wind
//
// How a grown plant (`PlantGrowth.swift`) moves when the scene plays: the
// whole plant leans downwind and back as gusts pass (slowly for a tall tree,
// quickly for grass), the gusts travel, so a row of trees or a lawn moves in
// a wave rather than all at once, and the leaves flutter each on its own on
// top of that. All of it grows with height, so the foot stays planted, and
// all of it is zero at the clock's start, so a still picture is exactly the
// grown plant. Worked out per corner from the corner's own place, the
// plant's box and the clock: nothing is stored or keyed.

extension PlantSpec {
    /// How hard the wind blows on it: what was said, else a light breeze
    /// outdoors and still air for a plant in a pot (it stands indoors).
    public var windNow: Double { min(max(wind ?? (kind.isPotted ? 0 : 0.3), 0), 1) }

    /// How this plant, grown in a box `size` big with its foot's middle at
    /// `foot`, moves. `variant` is the copy's own number
    /// (`PlantSpec.variant(of:)`), so two copies never move in step.
    public func sway(foot: SIMD3<Float>, size: SIMD3<Float>, variant: UInt64) -> PlantSway {
        PlantSway(kind: kind, wind: Float(windNow), foot: foot, size: size, variant: variant ^ UInt64(bitPattern: Int64(seed)))
    }
}

/// One plant's movement in the wind.
public struct PlantSway: Hashable, Sendable {
    public var kind: PlantKind
    public var wind: Float
    public var foot: SIMD3<Float>
    public var size: SIMD3<Float>
    /// Where in its gusts this copy is.
    let phase: Float
    /// Which way it leans, across the ground (the wind's way, turned a
    /// little per copy).
    let lean: SIMD3<Float>

    public init(kind: PlantKind, wind: Float, foot: SIMD3<Float>, size: SIMD3<Float>, variant: UInt64) {
        self.kind = kind
        self.wind = min(max(wind, 0), 1)
        self.foot = foot
        self.size = size
        var h = variant &* 0x9E37_79B9_7F4A_7C15
        h ^= h >> 31
        phase = Float(h >> 40) / Float(1 << 24) * 2 * .pi
        let turn = (Float((h >> 8) & 0xFFFF) / 65535 - 0.5) * 0.5
        lean = SIMD3(cos(turn), 0, sin(turn))
    }

    /// How each kind moves: how far its top leans for its height in a gale
    /// (`bend`), how quickly it sways (`hertz`), how far its leaves flutter
    /// for its width (`flutter`), and how quickly they do.
    struct Motion {
        var bend: Float
        var hertz: Float
        var flutter: Float
        var flutterHertz: Float
    }

    static func motion(_ kind: PlantKind) -> Motion {
        switch kind {
        case .broadleaf: Motion(bend: 0.03, hertz: 0.3, flutter: 0.012, flutterHertz: 2.2)
        case .birch: Motion(bend: 0.035, hertz: 0.38, flutter: 0.016, flutterHertz: 2.6)
        case .conifer: Motion(bend: 0.02, hertz: 0.28, flutter: 0.004, flutterHertz: 1.6)
        case .palm: Motion(bend: 0.035, hertz: 0.25, flutter: 0.02, flutterHertz: 1.4)
        case .shrub: Motion(bend: 0.04, hertz: 0.6, flutter: 0.012, flutterHertz: 2.4)
        case .hedge: Motion(bend: 0.01, hertz: 0.6, flutter: 0.008, flutterHertz: 2.4)
        case .lawn: Motion(bend: 0.45, hertz: 0.5, flutter: 0, flutterHertz: 0)
        case .tallGrass: Motion(bend: 0.25, hertz: 0.55, flutter: 0.01, flutterHertz: 1.8)
        case .housePlant, .fern, .succulent: Motion(bend: 0.03, hertz: 0.8, flutter: 0.01, flutterHertz: 2)
        }
    }

    /// How far the gust has carried a point standing `along` metres
    /// downwind, `t` seconds in: two waves, so it never repeats evenly.
    func gust(_ t: Float, along: Float, hertz: Float) -> Float {
        let reach: Float = kind == .lawn ? 3 : 12
        let a = 2 * Float.pi * (hertz * t - along / reach) + phase
        let b = 2 * Float.pi * (hertz * 2.13 * t - along / (reach * 0.6)) + phase * 1.7
        return 0.7 * sin(a) + 0.3 * sin(b)
    }

    /// How far the wind has moved the point `p` of the plant (as grown, in
    /// the same units as its box) `seconds` into the scene.
    public func offset(of p: SIMD3<Float>, seconds: Double) -> SIMD3<Float> {
        guard wind > 0, size.y > 1e-5, seconds != 0, seconds.isFinite else { return .zero }
        let rise = min(max((p.y - foot.y) / size.y, 0), 1)
        guard rise > 0 else { return .zero }
        let lift = rise * rise
        let m = Self.motion(kind)
        let t = Float(seconds.truncatingRemainder(dividingBy: 3600))
        // A lawn's blades each lean as the gust reaches them; anything else
        // leans as one, when the gust reaches its foot.
        let at = kind == .lawn ? p : foot
        let along = at.x * lean.x + at.z * lean.z
        let leaning = gust(t, along: along, hertz: m.hertz) - gust(0, along: along, hertz: m.hertz)
        var moved = lean * (m.bend * size.y * wind * lift * leaning)
        if m.flutter > 0 {
            let width = max(size.x, size.z)
            let scale = max(width * 0.07, 0.05)
            let here = 2 * Float.pi * (p.x * 0.61 + p.y * 0.43 + p.z * 0.67) / scale + phase
            let ff = 2 * Float.pi * m.flutterHertz * t
            let up = sin(ff + here) - sin(here)
            let across = sin(ff * 1.37 + here * 1.3) - sin(here * 1.3)
            let side = SIMD3<Float>(-lean.z, 0, lean.x)
            let amount = m.flutter * width * wind * lift
            moved += (SIMD3<Float>(lean.x * 0.35, 1, lean.z * 0.35) * up + side * (0.5 * across)) * amount
        }
        return moved
    }
}

extension ModeledSolid {
    /// Every plant part of the model by its id (`ModelerPart.plant`); empty
    /// when it has none.
    public var plants: [UUID: PlantSpec] {
        guard parts != nil else { return [:] }
        var out: [UUID: PlantSpec] = [:]
        for part in partTree.parts { if let plant = part.plant { out[part.id] = plant } }
        return out
    }
}
