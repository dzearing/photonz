import Foundation
import Testing
@testable import PhotonzCore

/// Rounds through push-pull (the user, 2026-12-17: "if i extrude this face,
/// the round edge goes away", and "if i bevel and then extrude the new face,
/// the whole model disappears"). A round is kept per edge, so every edit that
/// renumbers edges must carry it: a round on the pushed face's outline moves
/// with the face, a round elsewhere stays exactly, the sides a push stands up
/// are sharp, and a round that can no longer be built is taken off and named,
/// never left to tear the solid or blank it.
@Suite("Modeler rounds through push-pull")
struct ModelerRoundsThroughPushTests {

    static let round = ModelerSoftening(.round, size: 0.193, profile: 0.5)

    /// A 2 m cube with every edge rounded as the user had it.
    static func roundedCube() throws -> ModelerBody {
        var b = try ModelerSoftenTests.box(2, 2, 2)
        try b.soften(b.softenableEdges(), round)
        return b
    }

    /// The flat face at z = `z` looking +z (the front), lowest id first.
    static func fronts(_ b: ModelerBody, z: Double = 2) -> [Int] {
        b.faces.compactMap { id, f in
            guard case .plane(let p) = f.surface, abs(p.normal.z - 1) < 1e-9, abs(p.origin.z - z) < 1e-9 else { return nil }
            return id
        }.sorted()
    }

    /// The face holding `p` among `ids`.
    static func face(_ b: ModelerBody, _ ids: [Int], containing p: Vec3) -> Int? {
        ids.first { id in
            guard let pts = b.outline(of: id) else { return false }
            let lo = pts.reduce(Vec3(9, 9, 9)) { Vec3(min($0.x, $1.x), min($0.y, $1.y), min($0.z, $1.z)) }
            let hi = pts.reduce(Vec3(-9, -9, -9)) { Vec3(max($0.x, $1.x), max($0.y, $1.y), max($0.z, $1.z)) }
            return p.x > lo.x && p.x < hi.x && p.y > lo.y && p.y < hi.y
        }
    }

    /// The softening on the edge from `a` to `b`, either way round.
    static func soft(_ b: ModelerBody, _ a: Vec3, _ c: Vec3) -> ModelerSoftening? {
        ModelerSoftenTests.edge(b, a, c).flatMap { b.softenings?[$0] }
    }

    /// Closed, right way out, no specks, smooth into its faces, and drawn
    /// (never nothing).
    static func expectWhole(_ b: ModelerBody, _ comment: Comment? = nil) {
        #expect(b.check().isEmpty, comment)
        let built = b.softened(detail: .standard)
        #expect(!built.triangles.isEmpty, comment)
        #expect(built.isSound, comment)
        #expect(built.dropped.isEmpty, comment)
        ModelerSoftenTests.expectSound(ModelerSoftenTests.measure(b), comment)
    }

    @Test("The user's strip: split off the top of the front, push it out 1.25 m; only the strip moves and every round comes with it")
    func userStrip() throws {
        var b = try Self.roundedCube()
        let front = try #require(Self.fronts(b).first)
        _ = try b.split(front, from: Vec3(0, 1, 2), to: Vec3(2, 1, 2))
        // Splitting keeps the round on both halves of each side edge.
        #expect(Self.soft(b, Vec3(0, 0, 2), Vec3(0, 1, 2)) == Self.round)
        #expect(Self.soft(b, Vec3(0, 1, 2), Vec3(0, 2, 2)) == Self.round)
        Self.expectWhole(b, "after the split")
        let split = b
        let strip = try #require(Self.face(b, Self.fronts(b), containing: Vec3(1, 1.5, 2)))
        let rest = try #require(Self.face(b, Self.fronts(b), containing: Vec3(1, 0.5, 2)))

        let r = try b.pushPullSettling(strip, by: 1.25)
        #expect(r.droppedRounds.isEmpty)
        Self.expectWhole(b, "after the push")
        // Only the strip moved: the rest of the front is where it was, with
        // its rounds exactly as they were.
        #expect(b.faces[rest] == split.faces[rest])
        for (a, c) in [(Vec3(0, 0, 2), Vec3(2, 0, 2)), (Vec3(0, 0, 2), Vec3(0, 1, 2)), (Vec3(2, 0, 2), Vec3(2, 1, 2))] {
            #expect(Self.soft(b, a, c) == Self.round, "untouched edge \(a) to \(c)")
        }
        // The strip's outline carried its rounds out to z = 3.25.
        #expect(Self.soft(b, Vec3(0, 2, 3.25), Vec3(2, 2, 3.25)) == Self.round)
        #expect(Self.soft(b, Vec3(0, 1, 3.25), Vec3(0, 2, 3.25)) == Self.round)
        #expect(Self.soft(b, Vec3(2, 1, 3.25), Vec3(2, 2, 3.25)) == Self.round)
        // The top's long edges ran on with the push and stay round end to end.
        #expect(Self.soft(b, Vec3(0, 2, 0), Vec3(0, 2, 3.25)) == Self.round)
        #expect(Self.soft(b, Vec3(2, 2, 0), Vec3(2, 2, 3.25)) == Self.round)
        // The sides the push stood up are sharp: the strip's underside and
        // the corners down to it.
        #expect(ModelerSoftenTests.edge(b, Vec3(0, 1, 3.25), Vec3(2, 1, 3.25)).map { b.softenings?[$0] == nil } == true)
        #expect(ModelerSoftenTests.edge(b, Vec3(0, 1, 2), Vec3(0, 1, 3.25)).map { b.softenings?[$0] == nil } == true)
        #expect(ModelerSoftenTests.edge(b, Vec3(2, 1, 2), Vec3(2, 1, 3.25)).map { b.softenings?[$0] == nil } == true)
        // Nothing left pointing at an edge that is gone.
        #expect((b.softenings ?? [:]).keys.allSatisfy { b.edges[$0] != nil })
    }

    @Test("Every edge rounded, the whole front pushed out: all twelve rounds stay, the long ones run the new length")
    func wholeFrontOut() throws {
        var b = try Self.roundedCube()
        let before = b
        let front = try #require(Self.fronts(b).first)
        let r = try b.pushPullSettling(front, by: 1.25)
        #expect(r.droppedRounds.isEmpty)
        Self.expectWhole(b)
        #expect(b.softenings?.count == 12)
        // The back's rounds are the same edges with the same settings.
        for id in [7, 15, 17, 20] { #expect(b.softenings?[id] == before.softenings?[id], "back edge \(id)") }
        for (a, c) in [(Vec3(0, 0, 0), Vec3(0, 0, 3.25)), (Vec3(2, 0, 0), Vec3(2, 0, 3.25)),
                       (Vec3(0, 2, 0), Vec3(0, 2, 3.25)), (Vec3(2, 2, 0), Vec3(2, 2, 3.25)),
                       (Vec3(0, 0, 3.25), Vec3(2, 0, 3.25)), (Vec3(0, 2, 3.25), Vec3(2, 2, 3.25)),
                       (Vec3(0, 0, 3.25), Vec3(0, 2, 3.25)), (Vec3(2, 0, 3.25), Vec3(2, 2, 3.25))] {
            #expect(Self.soft(b, a, c) == Self.round, "\(a) to \(c)")
        }
        // A longer rounded box: the old volume plus the new length's section.
        let grown = ModelerSoftenTests.measure(b).volume - ModelerSoftenTests.measure(before).volume
        let section = 4 - 4 * (1 - Double.pi / 4) * 0.193 * 0.193
        #expect(abs(grown - section * 1.25) < 1e-3)
    }

    @Test("The user's bevel then push: the four front edges rounded, the front pushed out or in, and the solid is still there")
    func frontOnlyRoundedNeverVanishes() throws {
        for shape in ModelerSoftening.Shape.allCases {
            for d in [1.25, -0.5] {
                var b = try ModelerSoftenTests.box(2, 2, 2)
                let front = try #require(Self.fronts(b).first)
                let s = ModelerSoftening(shape, size: 0.193)
                try b.soften(b.softenableEdges(ofFace: front), s)
                _ = try b.pushPull(front, by: d)
                Self.expectWhole(b, "\(shape) by \(d)")
                #expect(b.softenings?.count == 4)
                let z = 2 + d
                for (a, c) in [(Vec3(0, 0, z), Vec3(2, 0, z)), (Vec3(0, 2, z), Vec3(2, 2, z)),
                               (Vec3(0, 0, z), Vec3(0, 2, z)), (Vec3(2, 0, z), Vec3(2, 2, z))] {
                    #expect(Self.soft(b, a, c) == s, "\(shape) by \(d): \(a) to \(c)")
                }
                let v = ModelerSoftenTests.measure(b).volume
                #expect(v > 4 * (2 + d) * 0.95 && v < 4 * (2 + d), "\(shape) by \(d): volume \(v)")
            }
        }
    }

    @Test("Pulling a rounded face in until there is no room takes the rounds off, names each and why, and the solid stays whole")
    func tooShortIsDroppedAndNamed() throws {
        var b = try Self.roundedCube()
        let front = try #require(Self.fronts(b).first)
        let r = try b.pushPullSettling(front, by: -1.7)
        #expect(!r.droppedRounds.isEmpty)
        #expect(r.droppedRounds.allSatisfy { $0.label == "too short" && $0.softening == Self.round })
        // Each one named is gone from the body, and nothing else is.
        for d in r.droppedRounds { #expect(b.softenings?[d.edge] == nil) }
        #expect((b.softenings?.count ?? 0) + r.droppedRounds.count == 12)
        #expect(b.check().isEmpty)
        let built = b.softened(detail: .standard)
        #expect(!built.triangles.isEmpty)
        ModelerSoftenTests.expectSound(ModelerSoftenTests.measure(b))
        #expect(ModelerSession.roundsNotice(r.droppedRounds) == "Dropped \(r.droppedRounds.count) rounds: too short")
        // The toast the person sees is read the same way off the step.
        let before = try Self.roundedCube()
        #expect(ModelerSession.roundsNotice([.pushPull(.id(front), by: -1.7, newFace: false)], before: before)
                == ModelerSession.roundsNotice(r.droppedRounds))
        #expect(ModelerSession.roundsNotice([.pushPull(.id(front), by: 1.25, newFace: false)], before: before) == nil)
    }

    @Test("A body whose rounds all point at edges that are gone is drawn sharp, never as nothing")
    func staleRoundsDrawSharp() throws {
        var b = try ModelerSoftenTests.box(2, 2, 2)
        b.softenings = [9999: Self.round]
        let built = b.softened(detail: .standard)
        #expect(!built.triangles.isEmpty)
        #expect(built.isSound)
        #expect(built.openEdges == 0)
        #expect(abs(ModelerSoftenTests.measure(b).volume - 8) < 1e-9)
        #expect(!b.triangles(detail: .standard).isEmpty)
    }

    @Test("A copied face (Option push) takes the rounds out with it and leaves its old outline sharp")
    func copiedFace() throws {
        var b = try ModelerSoftenTests.box(2, 2, 2)
        let front = try #require(Self.fronts(b).first)
        try b.soften(b.softenableEdges(ofFace: front), Self.round)
        _ = try b.pushPull(front, by: 1, newFace: true)
        #expect(b.check().isEmpty)
        #expect(b.softenings?.count == 4)
        #expect(Self.soft(b, Vec3(0, 0, 3), Vec3(2, 0, 3)) == Self.round)
        #expect(Self.soft(b, Vec3(0, 0, 2), Vec3(2, 0, 2)) == nil)
        #expect(!b.softened(detail: .standard).triangles.isEmpty)
    }

    @Test("Undo is the body as it was: the stored body before the push reads back with every round, and the push redone matches")
    func undoRedoKeepsRounds() throws {
        let before = try Self.roundedCube()
        let stored = before.stored()
        var b = try #require(ModelerBody(stored: stored))
        #expect(b == before)
        let front = try #require(Self.fronts(b).first)
        try b.run([.pushPull(.id(front), by: 1.25, newFace: false)])
        let after = b.stored()
        // Undo puts back the stored ref from before the step: every round.
        let undone = try #require(ModelerBody(stored: stored))
        #expect(undone.softenings == before.softenings)
        // Redo puts back the ref from after it: the rounds where the push took them.
        let redone = try #require(ModelerBody(stored: after))
        #expect(redone.softenings == b.softenings)
        #expect(redone.softenings?.count == 12)
        Self.expectWhole(redone)
    }

    @Test("Pushing every face of a rounded box in turn, out and in, always leaves it whole")
    func everyFaceEachWay() throws {
        let cube = try Self.roundedCube()
        for fid in cube.faces.keys.sorted() {
            for d in [0.8, -0.6] {
                var b = cube
                let r = try b.pushPullSettling(fid, by: d)
                #expect(r.droppedRounds.isEmpty, "face \(fid) by \(d)")
                #expect(b.softenings?.count == 12, "face \(fid) by \(d)")
                Self.expectWhole(b, "face \(fid) by \(d)")
            }
        }
    }
}
