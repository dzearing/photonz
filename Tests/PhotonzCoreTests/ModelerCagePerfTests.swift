import Foundation
@testable import PhotonzCore
import Testing

/// Smooth objects' speed: a 5,000 quad cage at level 3 (320,000 surface
/// quads). The plan is made once when a drag starts; each frame of the drag
/// runs only the plan's weighted sums and normals for the moved points.
/// Read against the CPU ruler (`CPUYardstick`), so a busy machine does not
/// turn it red.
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

    /// NOT yet at the bar. On 2026-12-15 a drag frame read 484 ms here (debug
    /// build, CPU ruler) and making the plan 3.3 s: every frame recomputes
    /// all 640,000 triangles. The 60 fps aim (16 ms) stays open on
    /// smooth-modelling-by-shaping-a-cage-subdivision-s; the way there is to
    /// recompute only the surface points and normals a moved cage point
    /// reaches (a few hundred at level 3). These budgets guard against it
    /// getting worse, they are not the aim.
    @Test("A 5,000 quad cage at level 3: a drag frame and the plan do not get slower")
    func drag() throws {
        let cage = try Self.torus(around: 100, across: 50).validated()
        #expect(cage.faces.count == 5000)
        var planMS = 0.0
        var plan: ModelerSubdivision?
        planMS = CPUYardstick.calibratedMS(rounds: 1) { plan = try? ModelerSubdivision(cage, level: 3) }
        let p = try #require(plan)
        #expect(p.faceCount == 5000 * 64)
        var moved = cage.points
        var k = 0
        let frameMS = CPUYardstick.calibratedMS(rounds: 3) {
            k += 1
            moved[17] = cage.points[17] + Vec3(0, 0.01 * Double(k % 7), 0)
            _ = p.mesh(moved)
        }
        let m = p.mesh(moved)
        print("Smooth object speed: 5k quad cage, level 3 (\(m.triangles.count) triangles): plan \(String(format: "%.1f", planMS)) ms, drag frame \(String(format: "%.2f", frameMS)) ms")
        if PerfGate.isOn {
            #expect(frameMS < 700, "drag frame \(frameMS) ms")
            #expect(planMS < 5000, "plan \(planMS) ms")
        }
    }
}
