import Foundation
@testable import PhotonzCore
import Testing

/// Smooth objects' speed: a 5,000 quad cage at level 3 (320,000 surface
/// quads). The plan is made once when a drag starts; each frame of the drag
/// runs only the plan's weighted sums and normals for the moved points.
/// Read against the CPU ruler (`CPUYardstick`), so a busy machine does not
/// turn it red.
/// Budgets from 0.9 and 275 ms, read on 2026-12-24 compiled optimised.
@Suite("Smooth object speed", .serialized)
struct ModelerCagePerfTests {

    /// A torus of `around` by `across` quads.
    static func torus(around: Int, across: Int) -> ModelerCage {
        var pts: [Vec3] = []
        for i in 0..<around {
            let a = 2 * Double.pi * Double(i) / Double(around)
            for j in 0..<across {
                let b = 2 * Double.pi * Double(j) / Double(across)
                let r = 2 + 0.6 * cos(b)
                pts.append(Vec3(r * cos(a), 0.6 * sin(b), r * sin(a)))
            }
        }
        var faces: [[Int]] = []
        for i in 0..<around {
            for j in 0..<across {
                let i2 = (i + 1) % around, j2 = (j + 1) % across
                faces.append([i * across + j, i * across + j2, i2 * across + j2, i2 * across + j])
            }
        }
        return ModelerCage(points: pts, faces: faces)
    }

    /// The plan is made once, when the cage's shape is first asked for;
    /// then every frame of a drag asks for the surface again with a point
    /// moved, and only the surface that point reaches is worked out again
    /// (`ModelerCageLive.swift`). On 2026-12-15, before that, a frame
    /// recomputed all 640,000 triangles: 484 ms here (debug, CPU ruler).
    /// The 60 fps aim is 16 ms a frame for the surface; what the view does
    /// with it is measured in the app.
    @Test("A 5,000 quad cage at level 3: a drag frame of the surface under 16 ms, the plan made once")
    func drag() throws {
        ModelerCagePlanCache.shared.clear()
        var cage = try Self.torus(around: 100, across: 50).validated()
        #expect(cage.faces.count == 5000)
        var first: ModelerCageMesh?
        let planMS = CPUYardstick.calibratedMS(rounds: 1) { first = try? cage.mesh(level: 3) }
        #expect(first?.triangles.count == 5000 * 64 * 2)
        let rest = cage.points[17]
        var k = 0
        // The first moved frame reads the plan backwards once.
        cage.points[17] = rest + Vec3(0, 0.005, 0)
        _ = try cage.mesh(level: 3)
        var last: ModelerCageMesh?
        let frameMS = CPUYardstick.calibratedMS(rounds: 5) {
            k += 1
            cage.points[17] = rest + Vec3(0, 0.01 * Double(k % 7 + 1), 0)
            last = try? cage.mesh(level: 3)
        }
        let m = try #require(last)
        let fresh = try ModelerSubdivision(cage, level: 3).mesh(cage.points)
        #expect(ModelerCageLiveTests.same(m, fresh))
        print("Smooth object speed: 5k quad cage, level 3 (\(m.triangles.count) triangles): plan \(String(format: "%.1f", planMS)) ms, drag frame \(String(format: "%.2f", frameMS)) ms")
        if PerfGate.isOn {
            #expect(frameMS < 2.5, "drag frame \(frameMS) ms")
            #expect(planMS < 700, "plan \(planMS) ms")
        }
    }
}
