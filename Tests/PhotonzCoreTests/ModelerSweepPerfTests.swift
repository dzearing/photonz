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

    /// A drag on a path point does, on each move of the pointer: the quick
    /// check (the coarse cut, watertight, nothing passing through anything
    /// where the drag changed it), then the view's triangles and edges at
    /// the drawn detail (one sweep, kept for both). The full check runs once,
    /// where the point lands, and the view draws the sweep mid drag at the
    /// check's coarse cut. On 2026-12-14 every move ran the full check and
    /// the 200 stretch moulding read about 750 ms here (a debug build; 80 ms
    /// in a release build, measured with the sources built -O); a room's
    /// moulding is held to a 60 fps frame even in a debug build, and the long
    /// path to a fifth of what a move cost before.
    @Test("Dragging a path point re-sweeps a room's moulding inside a 60 fps frame, and a 200 stretch moulding at a fifth of the full check")
    func reshapeSpeed() throws {
        var body = ModelerBody()
        let long = ModelerSweep(profile: ModelerSweepTests.moulding(side: -1), path: Self.longPath(), hold: .level)
        let id = try body.addSweep(long)
        var k = 0
        // Every move a new place, so nothing is read back from an earlier one.
        func move(_ b: ModelerBody, _ sweepID: Int, _ s: ModelerSweep, anchor: Int, full: Bool, draw: Bool) {
            k += 1
            let moved = ModelerSweep(profile: s.profile, path: s.path.moving(anchor: anchor, by: Vec3(0, 0, 0.0005 * Double(k))),
                                     hold: s.hold)
            var trial = b
            guard (try? trial.reshapeSweep(sweepID, to: moved, whileDragging: !full)) != nil else { return }
            guard draw else { return }
            // The view draws the sweep mid drag at the coarse cut the check made.
            _ = trial.mesh(detail: .standard, cageLevel: .view, sweepDetail: full ? nil : .coarse)
            _ = trial.edgeLines(detail: .standard, sweepDetail: full ? nil : .coarse)
        }
        let checkMS = CPUYardstick.calibratedMS(rounds: 5) { move(body, id, long, anchor: 100, full: false, draw: false) }
        let landMS = CPUYardstick.calibratedMS(rounds: 3) { move(body, id, long, anchor: 100, full: true, draw: false) }
        let longMS = CPUYardstick.calibratedMS(rounds: 5) { move(body, id, long, anchor: 100, full: false, draw: true) }
        var roomBody = ModelerBody()
        let room = ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: ModelerSweepTests.room, hold: .level)
        let roomID = try roomBody.addSweep(room)
        let roomMS = CPUYardstick.calibratedMS(rounds: 7) { move(roomBody, roomID, room, anchor: 1, full: false, draw: true) }
        print("Reshape speed: 200 stretch path \(String(format: "%.1f", checkMS)) ms to check a move against \(String(format: "%.1f", landMS)) ms for the full check, \(String(format: "%.1f", longMS)) ms a move with the view's triangles; room \(String(format: "%.2f", roomMS)) ms a move")
        if PerfGate.isOn {
            #expect(checkMS < landMS / 10, "200 stretch drag check \(checkMS) ms against \(landMS) ms for the full check")
            #expect(longMS < 120, "200 stretch drag \(longMS) ms a move")
            #expect(roomMS < 16, "room drag \(roomMS) ms a move")
        }
    }
}
