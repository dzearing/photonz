import Foundation

// MARK: - The textures the Texturing brush lays
//
// One brush, many surfaces. Each is grown over the form out of seats
// (`SculptHide`), staggered or squared the way that surface sits, and turned
// the way the stroke goes, so it bends with the model and never repeats a
// picture. None is a picture kept in the app: what stands where is worked out
// (`SculptTextureHeights.swift`), as deep, as big and as unruly as asked for.
//
// Until 2026-12-24 the first four were brushes of their own, and their names
// still work wherever an agent gives one.

public enum SculptTextureKind: String, CaseIterable, Codable, Hashable, Sendable {
    // What grows on an animal.
    case scales, pebbles, wrinkles, pores, feathers, fur
    // What the ground and the sea make.
    case bark, coral, rock, mud, grain
    // What hands make.
    case brick, hammered, cloth, knit

    public var title: String {
        switch self {
        case .mud: "Cracked Mud"
        case .cloth: "Woven Cloth"
        case .hammered: "Hammered"
        default: rawValue.capitalized
        }
    }

    /// What a person might also call it, for the command search and agents.
    public var also: [String] {
        switch self {
        case .scales: ["Fish Scales", "Snake Skin"]
        case .pebbles: ["Lizard Skin", "Leather"]
        case .wrinkles: ["Folds"]
        case .pores: ["Skin Pores", "Human Skin"]
        case .feathers: ["Plumage"]
        case .fur: ["Hair"]
        case .bark: ["Tree Bark"]
        case .coral: ["Brain Coral"]
        case .rock: ["Stone"]
        case .mud: ["Dry Earth"]
        case .grain: ["Noise", "Rough Stone"]
        case .brick: ["Bricks", "Brick Wall"]
        case .hammered: ["Hammered Metal", "Beaten Metal"]
        case .cloth: ["Fabric", "Canvas Weave"]
        case .knit: ["Knitting", "Wool"]
        }
    }

    /// The one an agent or an old file means by `name`: its own word, its
    /// title or one of its other names, in any case.
    public static func named(_ name: String) -> SculptTextureKind? {
        func plain(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        let asked = plain(name)
        return allCases.first { kind in ([kind.rawValue, kind.title] + kind.also).contains { plain($0) == asked } }
    }

    /// How it is built.
    struct Weave {
        /// How far apart two sit, along and across, in sizes: nearer than
        /// this there is no room for another.
        var apart: SIMD2<Float>
        /// Where the ones round each are looked for, in paces, and how long a
        /// pace is each way, in sizes.
        var steps: [SIMD2<Float>] = Weave.staggered
        var pace: SIMD2<Float>
        /// How far each is turned and moved at random when the variety is
        /// all there is, a turn in radians and a share of its size.
        var turn: Float
        var jitter: Float
        /// How unlike in size they are at the most.
        var luck: Float
        /// Courses that keep the way they began, whatever the hand does
        /// after: a wall that bent with every wobble would come apart.
        var isRegular = false
        /// How far from its middle one is felt, in sizes.
        var reach: Float
        /// How far past the brush a new one can change what lies there.
        var margin: Float { min(1.6, max(1, reach)) }
        /// How deep it is at full strength, in sizes.
        var depth: Float
        /// How many triangles stand along one, and how long one is in the
        /// brush's radii when nobody says. Together they are what a hand can
        /// be kept up with: about 45 triangles to a radius.
        var fineness: Double
        var share: Double

        static let staggered: [SIMD2<Float>] = [SIMD2(1, 0.5), SIMD2(1, -0.5), SIMD2(0, 1), SIMD2(0, -1), SIMD2(-1, 0.5), SIMD2(-1, -0.5)]
        /// Plates as wide as the area stand one behind another too.
        static let behind = staggered + [SIMD2(1, 0), SIMD2(-1, 0)]
    }

    /// `wide`: how many times wider than usual they are.
    func weave(wide: Float = 1) -> Weave {
        switch self {
        case .scales:
            let p = SIMD2<Float>(0.6, 0.86 * wide)
            return Weave(apart: p, steps: Weave.behind, pace: p, turn: 0.16, jitter: 0, luck: 0.16, reach: 1.3 * max(1, wide), depth: 0.62, fineness: 15, share: 1 / 3)
        case .pebbles:
            let p = SIMD2<Float>(0.87, wide)
            return Weave(apart: p, steps: Weave.behind, pace: p, turn: 0.16, jitter: 0.25, luck: 0.45, reach: 1.3 * max(1, wide), depth: 0.42, fineness: 12, share: 1 / 3)
        case .wrinkles:
            let p = SIMD2<Float>(2.3, 0.62)
            return Weave(apart: p, steps: Weave.behind, pace: p, turn: 0.35, jitter: 0.25, luck: 0.16, reach: 2.6 * max(1, wide), depth: 0.6, fineness: 9, share: 0.2)
        case .grain:
            return Weave(apart: SIMD2(1, 1), steps: [], pace: .zero, turn: 0, jitter: 0, luck: 0, reach: 1.3, depth: 0.35, fineness: 5, share: 1 / 6)
        case .pores:
            let p = SIMD2<Float>(0.8, 0.9)
            return Weave(apart: p, pace: p, turn: 0.6, jitter: 0.6, luck: 0.4, reach: 1.6, depth: 0.2, fineness: 13, share: 0.27)
        case .feathers:
            let p = SIMD2<Float>(0.56, 0.52)
            return Weave(apart: p, pace: p, turn: 0.25, jitter: 0.1, luck: 0.2, reach: 0.98, depth: 0.36, fineness: 37, share: 0.95)
        case .fur:
            let p = SIMD2<Float>(0.42, 0.34)
            return Weave(apart: p, pace: p, turn: 0.5, jitter: 0.3, luck: 0.3, reach: 0.92, depth: 0.34, fineness: 38, share: 0.95)
        case .bark:
            let p = SIMD2<Float>(2, 0.8)
            return Weave(apart: p, pace: p, turn: 0.2, jitter: 0.4, luck: 0.4, reach: 3.2, depth: 0.36, fineness: 17, share: 0.38)
        case .coral:
            let p = SIMD2<Float>(0.87, 1)
            return Weave(apart: p, pace: p, turn: 3, jitter: 0.4, luck: 0.4, reach: 1.6, depth: 0.42, fineness: 24, share: 0.52)
        case .rock:
            let p = SIMD2<Float>(0.8, 0.9)
            return Weave(apart: p, pace: p, turn: 3, jitter: 0.6, luck: 0.4, reach: 1.7, depth: 0.55, fineness: 22, share: 0.5)
        case .mud:
            let p = SIMD2<Float>(0.87, 1)
            return Weave(apart: p, pace: p, turn: 3, jitter: 0.6, luck: 0.4, reach: 1.9, depth: 0.26, fineness: 27, share: 0.65)
        case .brick:
            // Courses run along the stroke, each half a brick on from the last.
            return Weave(apart: SIMD2(1, 0.44), steps: [SIMD2(0.5, 1), SIMD2(0.5, -1), SIMD2(1, 0), SIMD2(-1, 0), SIMD2(-0.5, 1), SIMD2(-0.5, -1)], pace: SIMD2(1, 0.42),
                         turn: 0, jitter: 0, luck: 0, isRegular: true, reach: 1.1, depth: 0.17, fineness: 28, share: 0.65)
        case .hammered:
            let p = SIMD2<Float>(0.8, 0.9)
            return Weave(apart: p, pace: p, turn: 3, jitter: 0.8, luck: 0.7, reach: 1.9, depth: 0.42, fineness: 15, share: 0.36)
        case .cloth:
            // One repeat: two threads each way.
            return Weave(apart: SIMD2(0.68, 0.68), steps: [SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(-1, -1)], pace: SIMD2(0.5, 0.5),
                         turn: 0, jitter: 0, luck: 0, isRegular: true, reach: 1.1, depth: 0.3, fineness: 13, share: 0.28)
        case .knit:
            // A column of stitches is as wide as one is said to be.
            return Weave(apart: SIMD2(0.6, 0.95), steps: [SIMD2(1, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1)], pace: SIMD2(0.6, 1),
                         turn: 0, jitter: 0, luck: 0, isRegular: true, reach: 1.3, depth: 0.42, fineness: 20, share: 0.45)
        }
    }

    /// Made of seats; grain is worked out from where a point lies alone.
    var isSeated: Bool { self != .grain }

    /// How long one is when nobody says, in the brush's radii.
    func size(radius: Double) -> Double { radius * weave().share }

    /// One of the four that were brushes of their own.
    var wasBrush: Bool { SculptBrush.allCases.contains { $0.texture == self } }
}

extension SculptBrush {
    /// The texture its own name stands for: the four that were brushes.
    var texture: SculptTextureKind? {
        switch self {
        case .scales: .scales
        case .pebbles: .pebbles
        case .wrinkles: .wrinkles
        case .grain: .grain
        default: nil
        }
    }
}

extension SculptStroke {
    /// The texture it lays over the skin; nil for every other brush.
    public var texturing: SculptTextureKind? { brush == .texturing ? shape.kind ?? .scales : brush.texture }
}
