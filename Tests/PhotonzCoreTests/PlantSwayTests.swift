import Foundation
import Testing
import simd
@testable import PhotonzCore

/// Plants move in the wind when the scene plays: a tree's crown leans and
/// comes back, its leaves flutter, a lawn rolls in waves, and the foot of
/// every plant stays where it is planted (task
/// `foliage-and-water-in-a-model-trees-shrubs-grass`, "sway when the scene
/// is animated").
@Suite("Plants, swaying in the wind")
struct PlantSwayTests {

    static let tree = PlantSpec(kind: .broadleaf)
    static let size = SIMD3<Float>(6, 8, 6)

    static func sway(_ spec: PlantSpec = tree, size: SIMD3<Float> = size, variant: UInt64 = 0) -> PlantSway {
        spec.sway(foot: .zero, size: size, variant: variant)
    }

    /// The crown's points: a ring a little under the top.
    static let crown: [SIMD3<Float>] = (0..<24).map { i in
        let a = Float(i) / 24 * 2 * .pi
        return SIMD3(cos(a) * 2.6, 6.5, sin(a) * 2.6)
    }

    @Test func aStillPictureIsTheGrownPlant() {
        // At the clock's start nothing has moved, so a still picture (and
        // every picture made before sway) is exactly the grown plant.
        let s = Self.sway()
        for p in Self.crown + [SIMD3(0, 0, 0), SIMD3(0, 8, 0)] {
            #expect(simd_length(s.offset(of: p, seconds: 0)) < 1e-6)
        }
    }

    @Test func theCrownMovesAndTheFootStaysPlanted() {
        let s = Self.sway()
        var most: Float = 0
        for t in stride(from: 0.1, through: 4.0, by: 0.1) {
            #expect(simd_length(s.offset(of: SIMD3(0.1, 0, 0.1), seconds: t)) < 1e-5, "the foot at \(t)")
            for p in Self.crown { most = max(most, simd_length(s.offset(of: p, seconds: t))) }
        }
        // A breeze moves an 8 m oak's crown by centimetres, not millimetres
        // and not metres.
        #expect(most > 0.04, "crown moved \(most) m")
        #expect(most < 0.4, "crown moved \(most) m")
        // Low on the trunk moves far less than the crown.
        var trunk: Float = 0
        for t in stride(from: 0.1, through: 4.0, by: 0.1) {
            trunk = max(trunk, simd_length(s.offset(of: SIMD3(0, 1.5, 0), seconds: t)))
        }
        #expect(trunk < most * 0.25, "trunk \(trunk) against crown \(most)")
    }

    @Test func noWindNoMovementAndMoreWindMore() {
        func most(_ wind: Double) -> Float {
            var spec = Self.tree
            spec.wind = wind
            let s = Self.sway(spec)
            var m: Float = 0
            for t in stride(from: 0.1, through: 4.0, by: 0.1) {
                for p in Self.crown { m = max(m, simd_length(s.offset(of: p, seconds: t))) }
            }
            return m
        }
        #expect(most(0) == 0)
        #expect(most(0.8) > most(0.3) * 2, "\(most(0.8)) against \(most(0.3))")
    }

    @Test func indoorPlantsHoldStillUnlessToldOtherwise() {
        let pot = PlantSpec(kind: .housePlant)
        #expect(pot.windNow == 0)
        #expect(Self.tree.windNow > 0)
        #expect(PlantSpec(kind: .lawn).windNow > 0)
    }

    @Test func itMovesSmoothlyFrameToFrame() {
        // No pops: a 60th of a second on, a point has moved a small part of
        // how far it ever moves.
        let s = Self.sway()
        var most: Float = 0, step: Float = 0
        for k in 0..<240 {
            let t = Double(k) / 60
            for p in Self.crown {
                let a = s.offset(of: p, seconds: t), b = s.offset(of: p, seconds: t + 1.0 / 60)
                most = max(most, simd_length(a))
                step = max(step, simd_length(b - a))
            }
        }
        #expect(step < most * 0.2, "step \(step) of \(most)")
    }

    @Test func twoCopiesDoNotMoveInStep() {
        let a = Self.sway(variant: 1), b = Self.sway(variant: 2)
        let p = SIMD3<Float>(0, 6.5, 2.6)
        var apart: Float = 0
        for t in stride(from: 0.2, through: 3.0, by: 0.2) {
            apart = max(apart, simd_length(a.offset(of: p, seconds: t) - b.offset(of: p, seconds: t)))
        }
        #expect(apart > 0.01, "\(apart)")
    }

    @Test func leavesFlutterOneByOne() {
        // Neighbouring leaves a hand apart move differently at the same
        // moment: the crown shimmers, it does not move as one rigid ball.
        let s = Self.sway()
        let a = SIMD3<Float>(1.0, 6.0, 2.0), b = SIMD3<Float>(1.35, 6.0, 2.0)
        var apart: Float = 0
        for t in stride(from: 0.1, through: 2.0, by: 0.1) {
            apart = max(apart, simd_length(s.offset(of: a, seconds: t) - s.offset(of: b, seconds: t)))
        }
        #expect(apart > 0.003, "\(apart)")
    }

    @Test func aLawnRollsInWaves() {
        // Blade tips across a lawn lean at different moments: a gust
        // travels over it.
        let lawn = PlantSpec(kind: .lawn)
        let s = lawn.sway(foot: .zero, size: SIMD3(10, 0.06, 10), variant: 0)
        let tips = stride(from: Float(-4.5), through: 4.5, by: 1.5).map { SIMD3<Float>($0, 0.06, 0) }
        let moved = tips.map { simd_length(s.offset(of: $0, seconds: 1.3)) }
        #expect((moved.max() ?? 0) > 0.004, "\(moved)")
        #expect((moved.max() ?? 0) - (moved.min() ?? 0) > 0.002, "\(moved)")
    }

    @Test func windIsSaidAndKept() throws {
        var spec = PlantSpec(kind: .birch)
        spec.wind = 0.7
        let back = try JSONDecoder().decode(PlantSpec.self, from: JSONEncoder().encode(spec))
        #expect(back == spec)
        // An older file without wind reads as the kind's own breeze.
        let old = try JSONDecoder().decode(PlantSpec.self, from: Data(#"{"kind":"birch","seed":1}"#.utf8))
        #expect(old.wind == nil && old.windNow > 0)
    }

    @Test func anAgentSaysTheWind() throws {
        let call = try AgentPlantCall.parse(["kind": "palm", "wind": .number(0.6)]).get()
        #expect(call.spec(over: nil)?.wind == 0.6)
        guard case .failure = AgentPlantCall.parse(["kind": "palm", "wind": 3]) else {
            Issue.record("wind 3 should be refused")
            return
        }
    }
}
