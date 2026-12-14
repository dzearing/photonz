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

    /// A reshape in the body is a sweep plus its checks (watertight, and no
    /// part passing through another), and the second check is most of it:
    /// on 2026-12-14 the 200 stretch moulding read about 700 ms here in a
    /// debug build against 80 ms for the sweep alone, so a drag along a path
    /// that long is NOT yet inside a frame and that stays open on
    /// sweep-a-curved-profile-along-any-curved-path-the. The long budget is a
    /// guard against it getting worse, not the aim; a room's moulding (the
    /// usual case) is held to a 60 fps frame.
    @Test("Dragging a path point re-sweeps a room's moulding in the body inside a 60 fps frame; a 200 stretch path does not get slower")
    func reshapeSpeed() throws {
        var body = ModelerBody()
        let long = ModelerSweep(profile: ModelerSweepTests.moulding(side: -1), path: Self.longPath(), hold: .level)
        let id = try body.addSweep(long)
        var k = 0
        let longMS = CPUYardstick.calibratedMS(rounds: 5) {
            k += 1
            let moved = ModelerSweep(profile: long.profile, path: long.path.moving(anchor: 100, by: Vec3(0, 0, 0.01 * Double(k % 5))),
                                     hold: .level)
            _ = try? body.reshapeSweep(id, to: moved)
        }
        var roomBody = ModelerBody()
        let room = ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: ModelerSweepTests.room, hold: .level)
        let roomID = try roomBody.addSweep(room)
        let roomMS = CPUYardstick.calibratedMS(rounds: 7) {
            k += 1
            let moved = ModelerSweep(profile: room.profile, path: room.path.moving(anchor: 1, by: Vec3(0.01 * Double(k % 5), 0, 0)),
                                     hold: .level)
            _ = try? roomBody.reshapeSweep(roomID, to: moved)
        }
        print("Reshape speed: 200 stretch path \(String(format: "%.1f", longMS)) ms, room \(String(format: "%.2f", roomMS)) ms")
        if PerfGate.isOn {
            #expect(longMS < 1500, "200 stretch reshape \(longMS) ms")
            #expect(roomMS < 16, "room reshape \(roomMS) ms")
        }
    }
}
