import Foundation
import Testing
@testable import PhotonzCore

/// A ready part stood on a sculpt.
@Suite("Sculpt insert")
struct SculptInsertTests {

    private static func corners(_ lo: Vec3, _ hi: Vec3) -> [Vec3] {
        [lo.x, hi.x].flatMap { x in [lo.y, hi.y].flatMap { y in [lo.z, hi.z].map { Vec3(x, y, $0) } } }
    }

    private static func put(_ p: Vec3, _ m: [ModelerMotion]) -> Vec3 { m.reduce(p) { $1.apply($0) } }
    private static func near(_ a: Vec3, _ b: Vec3, _ far: Double = 1e-6) -> Bool { (a - b).length < far }

    private let lo = Vec3(2, 1, -0.5), hi = Vec3(2.4, 2, -0.3)

    @Test("Its foot lies on the surface as wide as the ring, its top the way the surface faces",
          arguments: [Vec3(0, 1, 0), Vec3(1, 0, 0), Vec3(0.3, -0.5, 0.8), Vec3(0, -1, 0)])
    func stands(_ n: Vec3) {
        let at = Vec3(0.2, 0.5, 0.1)
        let m = SculptInsert(at: at, normal: n, width: 0.1, turn: 25, sink: 0).motions(low: lo, high: hi)
        #expect(Self.near(Self.put(Vec3(2.2, 1, -0.4), m), at))
        #expect(Self.near(Self.put(Vec3(2.2, 2, -0.4), m), at + n.normalized * 0.25))
        #expect(abs((Self.put(Vec3(2, 1, -0.4), m) - Self.put(Vec3(2.4, 1, -0.4), m)).length - 0.1) < 1e-9)
    }

    @Test("Sunk by a share of its height")
    func sinks() {
        let m = SculptInsert(at: .zero, normal: Vec3(0, 0, 1), width: 0.4, sink: 0.2).motions(low: lo, high: hi)
        #expect(Self.near(Self.put(Vec3(2.2, 1, -0.4), m), Vec3(0, 0, -0.2)))
    }

    @Test("The mirrored one is where the other's reflection is, a reflected part included")
    func mirrors() {
        let one = SculptInsert(at: Vec3(0.3, 0.6, 0.2), normal: Vec3(0.7, 0.5, 0.4), width: 0.2, turn: 40)
        let m = one.motions(low: lo, high: hi), other = one.mirrored.motions(low: lo, high: hi, reflected: true)
        let asIs = one.mirrored.motions(low: lo, high: hi)
        for p in Self.corners(lo, hi) {
            let r = Self.put(p, m)
            #expect(Self.near(Self.put(Vec3(-p.x, p.y, p.z), other), Vec3(-r.x, r.y, r.z)))
        }
        // One that cannot be reflected stands in the same place, its own way round.
        let foot = Vec3(2.2, 1, -0.4), r = Self.put(foot, m)
        #expect(Self.near(Self.put(foot, asIs), Vec3(-r.x, r.y, r.z)))
    }

    @Test("A part with no size goes nowhere")
    func nothing() {
        #expect(SculptInsert(at: .zero, normal: Vec3(0, 1, 0), width: 1).motions(low: lo, high: lo).isEmpty)
        #expect(SculptInsert(at: .zero, normal: .zero, width: 1).motions(low: lo, high: hi).isEmpty)
    }

    private static func ball(_ at: Vec3 = .zero) throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.sculpt(.skeleton([SculptBall(center: at, radius: 0.5, parent: nil)], mirror: false, detail: 0.05, on: nil))])
        return b
    }

    @Test("The nearest place on a sculpt, and the way it faces")
    func surface() throws {
        let found = try #require(try Self.ball().sculptSurface(near: Vec3(0, 0.3, 0.7)))
        let out = Vec3(0, 0.3, 0.7).normalized
        #expect(Self.near(found.point, out * 0.5, 0.05) && found.normal.dot(out) > 0.99)
        #expect(ModelerBody().sculptSurface(near: .zero) == nil)
    }

    @Test("A sculpt is turned into its reflection, still right side out; a box is left alone")
    func reflects() throws {
        let one = try Self.ball(Vec3(1, 0, 0)), other = try #require(one.reflected)
        let (a, b) = (try #require(one.bounds()), try #require(other.bounds()))
        #expect(abs(a.0.x + b.1.x) < 1e-6 && abs(a.1.x + b.0.x) < 1e-6)
        #expect(other.volume() > 0 && abs(one.volume() - other.volume()) < 1e-6)
        var box = ModelerBody()
        try box.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil)])
        #expect(box.reflected == nil)
    }
}
