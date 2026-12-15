import Foundation
@testable import PhotonzCore
import Testing

/// While a person drags a sweep's path point, every move of the pointer is
/// checked before it is drawn. The full check (watertight, nothing passing
/// through anything) costs far more than a frame on a long path, so a drag is
/// checked only where it changed the sweep, and the full check runs once,
/// where the point lands. These hold the quick check to the full one's
/// answers.
@Suite("Follow Path: the check while a point is dragged")
struct ModelerSweepDragCheckTests {

    /// A U of moulding: out along x, across, and back. Pulling the last
    /// point in towards the first run brings the two runs' mouldings into
    /// each other.
    static let u = ModelerSweepPath(start: Vec3(0, 0, 0), segments: [
        .line(to: Vec3(2, 0, 0)), .line(to: Vec3(2, 0, 1)), .line(to: Vec3(0.4, 0, 1)),
    ])

    @Test("The quick check refuses and allows exactly the moves the full check does")
    func agreesWithTheFullCheck() throws {
        for hold in [ModelerSweepHold.level, .follow] {
            for side in [1.0, -1.0] {
                let sweep = ModelerSweep(profile: ModelerSweepTests.moulding(side: side), path: Self.u, hold: hold)
                var body = ModelerBody()
                let id = try body.addSweep(sweep)
                var refused = 0, allowed = 0
                for step in 0..<15 {
                    // The end point comes in towards the first run, and at last past it.
                    let moved = ModelerSweep(profile: sweep.profile,
                                             path: sweep.path.moving(anchor: 3, by: Vec3(0, 0, -0.08 * Double(step))),
                                             hold: hold)
                    var full = body, quick = body
                    let fullOK = (try? full.reshapeSweep(id, to: moved)) != nil
                    let quickOK = (try? quick.reshapeSweep(id, to: moved, whileDragging: true)) != nil
                    #expect(fullOK == quickOK, "hold \(hold), side \(side), step \(step): full \(fullOK), quick \(quickOK)")
                    if fullOK { allowed += 1 } else { refused += 1 }
                }
                #expect(refused > 0 && allowed > 0, "hold \(hold), side \(side): the family has both answers")
            }
        }
    }

    @Test("A move far from where the sweep runs near itself is checked only where it changed, and still allowed")
    func localMoveFarAway() throws {
        // The long wandering path: moving its middle point a little is a
        // sound move, and the quick check agrees.
        let long = ModelerSweep(profile: ModelerSweepTests.moulding(side: -1), path: ModelerSweepPerfTests.longPath(), hold: .level)
        var body = ModelerBody()
        let id = try body.addSweep(long)
        let moved = ModelerSweep(profile: long.profile, path: long.path.moving(anchor: 100, by: Vec3(0, 0, 0.03)), hold: .level)
        var quick = body
        try quick.reshapeSweep(id, to: moved, whileDragging: true)
        #expect(quick.sweeps?[id] == moved)
        // The region a drag checks is small: a few stretches round the
        // moved point, not the whole path.
        let region = try #require(ModelerSweep.reshapedRegion(from: long, to: moved))
        let all = ModelerSweep.extent(try long.mesh(detail: .coarse).positions)
        #expect((region.hi - region.lo).length < all / 5)
    }

    @Test("A change the region cannot bound (a new profile, a new hold, a stretch added) is checked whole")
    func wholeWhenUnbounded() {
        let s = ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: Self.u, hold: .level)
        var held = s
        held.hold = .follow
        #expect(ModelerSweep.reshapedRegion(from: s, to: held) == nil)
        var longer = s
        longer.path.segments.append(.line(to: Vec3(0.4, 0, 2)))
        #expect(ModelerSweep.reshapedRegion(from: s, to: longer) == nil)
        var other = s
        other.profile = ModelerSweepTests.pipe()
        #expect(ModelerSweep.reshapedRegion(from: s, to: other) == nil)
    }

    @Test("The watertight count reads the same from a mesh's shared corners as from its triangles one by one")
    func indexedSoundnessMatches() throws {
        for (name, sweep) in [("room", ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: ModelerSweepTests.room, hold: .level)),
                              ("pipe", ModelerSweep(profile: ModelerSweepTests.pipe(), path: ModelerSweepTests.sCurve))] {
            let m = try sweep.mesh()
            let size = ModelerSweep.extent(m.positions)
            let a = ModelerMeshSoundness(triangles: m.corners, size: size)
            let b = ModelerMeshSoundness(mesh: m, size: size)
            #expect(a == b, "\(name)")
        }
    }

    @Test("Mid drag the view can draw sweeps at the coarse cut the check already made, faces and edges as ever")
    func coarseSweepsMidDrag() throws {
        var body = ModelerBody()
        _ = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1), Vec3(0, 0, 1)]), on: .plane(.ground))
        _ = try body.addSweep(ModelerSweep(profile: ModelerSweepTests.moulding(side: 1), path: ModelerSweepTests.sCurve, hold: .level))
        let full = body.mesh(detail: .standard, cageLevel: .view)
        let rough = body.mesh(detail: .standard, cageLevel: .view, sweepDetail: .coarse)
        func count(_ m: PrimitiveMesh, _ prefix: String) -> Int {
            m.surfaces.filter { $0.name.hasPrefix(prefix) }.reduce(0) { $0 + $1.indices.count }
        }
        #expect(count(rough, "Face") == count(full, "Face"))
        #expect(count(rough, "Sweep") > 0 && count(rough, "Sweep") * 2 < count(full, "Sweep"))
        let fullRuns = body.edgeLines(detail: .standard).reduce(0) { $0 + $1.count }
        let roughRuns = body.edgeLines(detail: .standard, sweepDetail: .coarse).reduce(0) { $0 + $1.count }
        #expect(roughRuns < fullRuns)
    }
}
