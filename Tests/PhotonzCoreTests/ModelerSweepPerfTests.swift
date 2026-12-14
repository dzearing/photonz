import Foundation
@testable import PhotonzCore
import Testing

/// Follow Path's speed: sweeping the crown moulding along a 200 stretch path
/// (100 straight runs and 100 Bezier bends, wandering in 3D) is under 100 ms,
/// and reshaping a sweep a person is dragging (one re-sweep of a room's
/// moulding) fits a 60 fps frame. Read against the CPU ruler
/// (`CPUYardstick`), so a busy machine does not turn it red.
@Suite("Follow Path speed", .serialized)
struct ModelerSweepPerfTests {

    static func longPath() -> ModelerSweepPath {
        var segs: [ModelerPathSegment] = []
        var p = Vec3(0, 0, 0)
        var heading = 0.0
        for k in 0..<100 {
            let d = Vec3(cos(heading), 0, sin(heading))
            let a = p + d * 0.6
            segs.append(.line(to: a))
            heading += (k % 2 == 0 ? 1 : -1) * 0.9
            let d2 = Vec3(cos(heading), 0, sin(heading))
            let to = a + d * 0.3 + d2 * 0.3 + Vec3(0, 0.02, 0)
            segs.append(.curve(a + d * 0.2, to - d2 * 0.2, to: to))
            p = to
        }
        return ModelerSweepPath(start: .zero, segments: segs)
    }

    @Test("Sweeping the moulding along a 200 stretch path takes under 100 ms; a room's moulding re-sweeps inside a 60 fps frame")
    func speed() throws {
        let long = ModelerSweep(profile: ModelerSweepTests.moulding(side: -1), path: Self.longPath())
        #expect(long.path.segments.count == 200)
        let check = try long.mesh()
        ModelerSweepTests.expectClean(check, "long path")
        let longMS = CPUYardstick.calibratedMS(rounds: 5) { _ = try? long.mesh() }
        let room = ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: ModelerSweepTests.room)
        let roomMS = CPUYardstick.calibratedMS(rounds: 7) { _ = try? room.mesh() }
        print("Follow Path speed: 200 stretch path \(String(format: "%.1f", longMS)) ms (\(check.triangles.count) triangles), room re-sweep \(String(format: "%.2f", roomMS)) ms")
        if PerfGate.isOn {
            #expect(longMS < 100, "200 stretch sweep \(longMS) ms")
            #expect(roomMS < 16, "room re-sweep \(roomMS) ms")
        }
    }
}
