import Foundation
@testable import PhotonzCore
import Testing

/// Sculpting's speed at the size the task asks for: a remesh of 500,000
/// triangles, and a brush dab on a sculpt of 500,000 triangles while dynamic
/// detail remakes the triangles under it. The dab is what a person's drag
/// costs each frame once the sculpt is open for the stroke; the stroke's
/// opening and closing (reading the mesh in and packing it out) happen once
/// a stroke, not once a frame, and are read separately.
/// Budgets from 72 and 0.1 ms, read on 2026-12-24 compiled optimised.
@Suite("Sculpt speed", .serialized)
struct SculptPerfTests {

    /// A sphere of `rings` x `rings * 2` quads, about 4 x rings^2 triangles.
    static func sphere(rings: Int, radius: Float = 0.2, at c: SIMD3<Float> = SIMD3(0, 0.25, 0)) -> SculptMesh {
        var m = SculptMesh()
        let around = rings * 2
        m.positions.append(c + SIMD3(0, radius, 0))
        for i in 1..<rings {
            let th = Float.pi * Float(i) / Float(rings)
            for j in 0..<around {
                let ph = 2 * Float.pi * Float(j) / Float(around)
                m.positions.append(c + radius * SIMD3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)))
            }
        }
        m.positions.append(c + SIMD3(0, -radius, 0))
        let bottom = UInt32(m.positions.count - 1)
        func at(_ i: Int, _ j: Int) -> UInt32 { UInt32(1 + (i - 1) * around + (j % around)) }
        for j in 0..<around { m.triangles.append(SIMD3(0, at(1, j + 1), at(1, j))) }
        for i in 1..<(rings - 1) {
            for j in 0..<around {
                m.triangles.append(SIMD3(at(i, j), at(i, j + 1), at(i + 1, j)))
                m.triangles.append(SIMD3(at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)))
            }
        }
        for j in 0..<around { m.triangles.append(SIMD3(bottom, at(rings - 1, j), at(rings - 1, j + 1))) }
        return m
    }

    static func wallMS(_ work: () throws -> Void) rethrows -> Double {
        let t0 = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    }

    /// The task's bar is set on an optimized build at 500,000 triangles:
    /// `Scripts/perf/sculpt-bench.sh` reads it (a remesh of 500,000 in 0.75 s
    /// against 2, a dab on 650,000 in 2.7 ms against a frame's 16, on
    /// 2026-12-22). This is the same work at 30,000 in the unoptimized test
    /// build, on the CPU ruler, so a slow-down of a few times turns it red.
    @Test("A remesh of 30,000 triangles, and a dab on the sculpt it makes")
    func remeshAndDab() throws {
        let input = Self.sphere(rings: 88)
        #expect(input.quality.closed)
        let detail = (4 * Double.pi * 0.04 * 2.3 / 30_000).squareRoot()
        var out = SculptMesh()
        let flat = input.triangles.flatMap { [$0.x, $0.y, $0.z] }
        let remeshMS = CPUYardstick.calibratedMS(rounds: 1) {
            out = (try? SculptRemesher.remesh(positions: input.positions, indices: flat, detail: detail)) ?? SculptMesh()
        }
        #expect(out.triangles.count > 30_000)
        #expect(out.quality.closed)
        let path = (0..<40).map { k -> Vec3 in
            let a = Double(k) * 0.01
            return Vec3(0.2 * sin(a), 0.25, 0.2 * cos(a))
        }
        let dabs = Double(SculptBrushRun(stroke: SculptStroke(brush: .draw, path: path, radius: 0.02), target: Float(detail))
            .samples(spacing: 0.02 * 0.2).count)
        let one = CPUYardstick.calibratedMS(rounds: 3) {
            _ = try? out.stroked(SculptStroke(brush: .draw, path: [path[0]], radius: 0.02, symmetry: []), detail: detail)
        }
        let many = CPUYardstick.calibratedMS(rounds: 3) {
            _ = try? out.stroked(SculptStroke(brush: .draw, path: path, radius: 0.02, symmetry: []), detail: detail)
        }
        let perDab = (many - one) / max(1, dabs - 1)
        print("Sculpt speed: remesh \(input.triangles.count) -> \(out.triangles.count) triangles \(String(format: "%.0f", remeshMS)) ms; a stroke opened and closed \(String(format: "%.0f", one)) ms; \(String(format: "%.1f", perDab)) ms a dab")
        if PerfGate.isOn {
            #expect(remeshMS < 200, "remesh \(remeshMS) ms")
            #expect(perDab < 0.5, "a dab \(perDab) ms")
        }
    }
}
