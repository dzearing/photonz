import Foundation
@testable import PhotonzCore
import Testing

/// The kept surface (`ModelerCageLive.swift`): asked again with points moved,
/// it works out only what they reach, and is always the surface a plan made
/// from nothing gives.
struct ModelerCageLiveTests {

    static func same(_ a: ModelerCageMesh, _ b: ModelerCageMesh) -> Bool {
        guard a.positions.count == b.positions.count, a.normals.count == b.normals.count,
              a.triangles.count == b.triangles.count, a.triangleFace == b.triangleFace,
              a.surfacePoints.count == b.surfacePoints.count else { return false }
        for i in a.positions.indices where (a.positions[i] - b.positions[i]).length > 1e-9 { return false }
        for i in a.normals.indices where (a.normals[i] - b.normals[i]).length > 1e-7 { return false }
        for i in a.surfacePoints.indices where (a.surfacePoints[i] - b.surfacePoints[i]).length > 1e-9 { return false }
        return true
    }

    @Test("A cage asked again with one point moved gives the surface a fresh plan gives, creases and all")
    func onePointMoved() throws {
        var cage = ModelerCagePerfTests.torus(around: 12, across: 8)
        cage.setCrease(ModelerCage.EdgeKey(0, 1), 1)
        cage.setCrease(ModelerCage.EdgeKey(1, 2), 0.5)
        cage.setCrease(point: 9, 0.7)
        for level in 1...3 {
            _ = try cage.mesh(level: level)
            var moved = cage
            for step in 1...5 {
                moved.points[1] = cage.points[1] + Vec3(0.05 * Double(step), -0.02, 0.03)
                moved.points[40] = cage.points[40] + Vec3(0, 0.1 * Double(step), 0)
                let kept = try moved.mesh(level: level)
                let fresh = try ModelerSubdivision(moved, level: level).mesh(moved.points)
                #expect(Self.same(kept, fresh), "level \(level), step \(step)")
            }
        }
    }

    @Test("Many points moved at once, then the shape changed, still give the right surface")
    func manyMovedThenNewShape() throws {
        var cage = ModelerCage.box()
        _ = try cage.mesh(level: 2)
        cage.points = cage.points.map { $0 * 1.5 }
        #expect(Self.same(try cage.mesh(level: 2), try ModelerSubdivision(cage, level: 2).mesh(cage.points)))
        _ = try cage.extrude(faces: [1], by: 0.5)
        cage.points[3] = cage.points[3] + Vec3(0.2, 0, 0)
        #expect(Self.same(try cage.mesh(level: 2), try ModelerSubdivision(cage, level: 2).mesh(cage.points)))
        // Back to the first shape: its kept surface catches up with it.
        var box = ModelerCage.box()
        box.points[0] = box.points[0] + Vec3(-0.3, 0, 0)
        #expect(Self.same(try box.mesh(level: 2), try ModelerSubdivision(box, level: 2).mesh(box.points)))
    }

    @Test("Random drags on a random edited cage always match a fresh plan")
    func randomDrags() throws {
        var rng = SystemRandomNumberGenerator()
        var cage = ModelerCage.box()
        _ = try cage.loopCut(through: ModelerCage.EdgeKey(0, 1), count: 2)
        _ = try cage.extrude(faces: [1], by: 0.4)
        for _ in 0..<40 {
            let n = Int.random(in: 1...3, using: &rng)
            for _ in 0..<n {
                let i = Int.random(in: 0..<cage.points.count, using: &rng)
                cage.points[i] = cage.points[i] + Vec3(Double.random(in: -0.1...0.1, using: &rng),
                                                       Double.random(in: -0.1...0.1, using: &rng),
                                                       Double.random(in: -0.1...0.1, using: &rng))
            }
            let level = Int.random(in: 1...3, using: &rng)
            #expect(Self.same(try cage.mesh(level: level), try ModelerSubdivision(cage, level: level).mesh(cage.points)))
        }
    }

    @Test("A surface changed in part says which corners changed, so a drawing of the one before needs only those")
    func saysWhatChanged() throws {
        let plans = ModelerCagePlanCache()
        var cage = ModelerCagePerfTests.torus(around: 14, across: 9)
        cage.setCrease(ModelerCage.EdgeKey(0, 1), 1)
        let first = try plans.mesh(cage, level: 2)
        var positions = first.positions, normals = first.normals
        var revision = first.revision
        for step in 1...4 {
            cage.points[3].y += 0.07 * Double(step)
            let m = try plans.mesh(cage, level: 2)
            #expect(m.plan == first.plan)
            #expect(m.basis == revision)
            #expect(Set(m.changed).count == m.changed.count, "each corner once")
            #expect(!m.changed.isEmpty && m.changed.count < m.positions.count / 3)
            for g in m.changed {
                positions[Int(g)] = m.positions[Int(g)]
                normals[Int(g)] = m.normals[Int(g)]
            }
            revision = m.revision
            #expect(positions == m.positions)
            #expect(normals == m.normals)
        }
        // Asked again with nothing moved: the same state, nothing to take.
        #expect(try plans.mesh(cage, level: 2).revision == revision)
        // Everything moved: made whole, a state no partial change leads to.
        for i in cage.points.indices { cage.points[i].x += 1 }
        let whole = try plans.mesh(cage, level: 2)
        #expect(whole.plan == first.plan)
        #expect(whole.basis != revision && whole.revision != revision)
        // Another shape is another plan.
        cage.setCrease(ModelerCage.EdgeKey(0, 1), 0)
        #expect(try plans.mesh(cage, level: 2).plan != first.plan)
    }
}
