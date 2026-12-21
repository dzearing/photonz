import Foundation
import simd
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Boards on a whole part lie on every face as cladding does, counted joint
/// by joint: a line level along a standing face crosses none, a line up it
/// one a board, at every turn. Before, a face the run met end on was a grid
/// of board ends (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Boards lie on every face")
struct PatternLiesOnFacesTests {

    /// Boards 10 cm wide and as long as can be, so the only joints are their
    /// sides.
    static let boards = MaterialPattern(kind: .stripes, size: 0.1, sharpness: 0.9, warp: 0, stretch: 200, relief: 0.001)

    /// How many joints a walk from `a` to `b` crosses on a face looking `facing`.
    static func joints(_ place: MaterialPlacement, steps: Int = 3000, at: (Float) -> (SIMD3<Float>, SIMD3<Float>)) throws -> Int {
        let walk = (0..<steps).map { at((Float($0) + 0.5) / Float(steps)) }
        let h = try #require(MaterialDisplacement.heights(walk.map(\.0), facing: walk.map(\.1), pattern: boards,
                                                          placement: place, middle: .zero))
        var count = 0
        for i in h.indices where h[i] < 0.5 && (i == 0 || h[i - 1] >= 0.5) { count += 1 }
        return count
    }

    @Test(arguments: [0.0, 45, 90, 135, 270])
    func noStandingFaceOfABoxShowsBoardEnds(turn: Double) throws {
        let place = MaterialPlacement(turn: turn)
        for (n, t) in [(SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1)), (SIMD3(-1, 0, 0), SIMD3(0, 0, 1)),
                       (SIMD3(0, 0, 1), SIMD3(1, 0, 0)), (SIMD3(0, 0, -1), SIMD3(1, 0, 0))] {
            let level = try Self.joints(place) { u in (n * 0.52 + t * (u - 0.5) + SIMD3(0, 0.05, 0), n) }
            let up = try Self.joints(place) { u in (n * 0.52 + t * 0.03 + SIMD3(0, u, 0), n) }
            #expect(level == 0, "turn \(turn), face \(n): \(level) joints along it")
            #expect((9...11).contains(up), "turn \(turn), face \(n): \(up) joints up it")
        }
        // The top turns with them: a line square to the run crosses the boards.
        let a = Float(turn * .pi / 180)
        let across = SIMD3<Float>(-sin(a), 0, -cos(a))
        let top = try Self.joints(place) { u in (across * (u - 0.5) + SIMD3(0, 1, 0), SIMD3(0, 1, 0)) }
        #expect((9...11).contains(top), "turn \(turn): \(top) joints across the top")
    }

    static let post = MaterialPlacement.Round(axis: Vec3(0, 1, 0), centre: .zero, radius: 0.25)

    static func round(_ u: Float, height: Float = 0.05) -> (SIMD3<Float>, SIMD3<Float>) {
        let a = u * 2 * .pi
        let n = SIMD3<Float>(cos(a), 0, sin(a))
        return (n * 0.25 + SIMD3(0, height, 0), n)
    }

    @Test func boardsGoRoundAPostAsHoopsAtAnyTurnOfTheWhole() throws {
        for turn in [0.0, 45, 90] {
            let place = MaterialPlacement(turn: turn).rolled(Self.post)
            let level = try Self.joints(place) { Self.round($0) }
            let up = try Self.joints(place) { u in (SIMD3(0.25, u, 0), SIMD3(1, 0, 0)) }
            // Nothing but where a hoop's two ends meet.
            #expect(level <= 1, "turn \(turn): \(level) joints round it")
            #expect((9...11).contains(up), "turn \(turn): \(up) joints up it")
        }
    }

    /// Every hoop is cut once, and no two beside each other in one line up the
    /// post: one seam from top to bottom reads as a label wrapped round a tin.
    @Test func hoopsMeetEachAtAPlaceOfItsOwn() throws {
        let place = MaterialPlacement(turn: 0).rolled(Self.post)
        let steps = 4000
        var cuts: [Double] = []
        for row in 0..<6 {
            let walk = (0..<steps).map { Self.round((Float($0) + 0.5) / Float(steps), height: 0.05 + 0.1 * Float(row)) }
            let h = try #require(MaterialDisplacement.heights(walk.map(\.0), facing: walk.map(\.1), pattern: Self.boards,
                                                              placement: place, middle: .zero))
            let low = h.indices.filter { h[$0] < 0.5 }
            let first = try #require(low.first, "row \(row) has no cut to show")
            #expect(low.count < steps / 50, "row \(row): one thin cut, not \(low.count) of \(steps)")
            cuts.append(Double(first) / Double(steps))
        }
        for (a, b) in zip(cuts, cuts.dropFirst()) {
            let d = abs(a - b)
            #expect(min(d, 1 - d) > 0.15, "cuts at \(a) and \(b) of the way round line up")
        }
    }

    @Test func turnedOnThePostItselfTheyStandInWholeBoards() throws {
        let place = MaterialPlacement(turn: 90, facing: Self.post.facing).rolled(Self.post)
        // 1.57 m round is sixteen boards of about 10 cm, no sliver where they meet.
        let level = try Self.joints(place) { Self.round($0) }
        let up = try Self.joints(place) { u in
            let a: Float = 0.06
            return (SIMD3(cos(a) * 0.25, u, sin(a) * 0.25), SIMD3(cos(a), 0, sin(a)))
        }
        #expect((16...17).contains(level), "\(level) joints round it")
        #expect(up == 0, "\(up) joints up a board")
    }

    @Test func aModelsRoundFaceIsFoundWhenBoardsAreLaid() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: Vec3(0.4, 0, 0.1), radius: 0.25), on: nil), .pushPull(.last, by: 0.6, newFace: false)])
        var mesh = try #require(PrimitiveModel.litMesh(body.mesh(detail: .standard), colorHex: "#C9A27A"))
        for i in mesh.surfaces.indices { mesh.surfaces[i].layers = LitSurface() }
        let laid = mesh.laying { _ in (Self.boards, MaterialPlacement()) }
        let rounds = laid.surfaces.compactMap { $0.layers?.placement?.round }
        #expect(rounds.count == 1, "the side, not the two ends")
        let side = try #require(rounds.first)
        #expect(abs(side.radius - 0.25) < 0.002)
        #expect((side.centre - Vec3(0.4, 0, 0.1)).length < 0.002, "in the model's own frame: \(side.centre)")
        // Stone fills space: nothing to roll.
        let stone = mesh.laying { _ in (MaterialPattern(kind: .noise), MaterialPlacement()) }
        #expect(stone.surfaces.allSatisfy { $0.layers?.placement?.round == nil })
        // The modelling view finds the same one.
        let shape = ModelerViewport.Shape(body)
        #expect(shape.rounds().count == 1)
    }
}
