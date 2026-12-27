import Foundation
import Testing
@testable import PhotonzCore

/// A lump of clay blended into another where they touch: one closed skin, a
/// hollow curve between them, and nothing further off changed.
struct SculptJoinTests {

    static let detail = 0.03
    static let ball: SculptMesh = { try! SculptMesh.ball(at: Vec3(0, 1, 0), radius: 1, detail: detail) }()

    /// How sharply the surface turns at its sharpest edge near where two
    /// balls cross, degrees.
    static func sharpest(_ m: SculptMesh, where near: (Vec3) -> Bool) -> Double {
        var faces: [UInt64: [SIMD3<Float>]] = [:]
        for t in m.triangles {
            let a = m.positions[Int(t.x)], b = m.positions[Int(t.y)], c = m.positions[Int(t.z)]
            guard near(SculptMesh.vec((a + b + c) / 3)) else { continue }
            let n = sculptCross(b - a, c - a)
            for (p, q) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { faces[UInt64(min(p, q)) << 32 | UInt64(max(p, q)), default: []].append(n) }
        }
        return faces.values.filter { $0.count == 2 }.map { sculptAngle($0[0], $0[1]) * 180 / .pi }.max() ?? 0
    }

    static func expectWhole(_ m: SculptMesh, _ what: String, corner: Double = 12) {
        let q = m.quality
        print("[join] \(what): \(m.triangles.count) triangles, smallest \(q.smallestAngle), edges \(q.shortestEdge)...\(q.longestEdge), pieces \(q.pieces), volume \(q.volume)")
        #expect(q.closed, "\(what): \(q.openEdges) open, \(q.tangledEdges) tangled")
        #expect(q.pieces == 1, "\(what): \(q.pieces) pieces")
        #expect(q.smallestAngle >= corner, "\(what): a corner of \(q.smallestAngle)")
        #expect(q.volume > 0)
    }

    @Test("A lump put on a ball is one skin with it, the join as hollow as it is asked to be")
    func lumpOnBall() throws {
        let r = 0.35, at = Vec3(0, 1, 1)
        let lump = try SculptMesh.ball(at: at, radius: r, detail: Self.detail)
        func seam(_ p: Vec3) -> Bool { abs((p - Vec3(0, 1, 0)).length - 1) < 0.12 && abs((p - at).length - r) < 0.12 }
        var volumes: [Double] = []
        for soft in [0.0, 0.1, 0.25] {
            let m = try #require(try Self.ball.joined(with: lump, blend: soft, detail: Self.detail))
            Self.expectWhole(m, "blend \(soft)")
            volumes.append(m.volume)
            let turn = Self.sharpest(m, where: seam)
            print("[join] blend \(soft): sharpest \(turn)")
            if soft == 0 { #expect(turn > 45, "a hard join keeps its line") } else { #expect(turn < 40, "blend \(soft) leaves a crease of \(turn)") }
        }
        #expect(volumes[0] < volumes[1] && volumes[1] < volumes[2], "a softer join holds more clay")
        #expect(volumes[0] > Self.ball.volume * 1.01)
    }

    @Test("Nothing away from the join moves: every point there is where it was")
    func restStays() throws {
        let lump = try SculptMesh.ball(at: Vec3(0, 1, 1), radius: 0.3, detail: Self.detail)
        let m = try #require(try Self.ball.joined(with: lump, blend: 0.15, detail: Self.detail))
        let now = Set(m.positions)
        let away = Self.ball.positions.filter { (SculptMesh.vec($0) - Vec3(0, 1, 1)).length > 0.7 }
        #expect(away.count > 5_000 && away.allSatisfy(now.contains))
    }

    @Test("A lump that goes right through an arm joins it on both sides")
    func throughAnArm() throws {
        let arm = try SculptSkeleton(balls: [SculptBall(center: Vec3(-1, 0, 0), radius: 0.15), SculptBall(center: Vec3(1, 0, 0), radius: 0.15, parent: 0)], mirror: false).skin(detail: 0.02)
        let lump = try SculptMesh.ball(at: .zero, radius: 0.35, detail: 0.02)
        let m = try #require(try arm.joined(with: lump, blend: 0.1, detail: 0.02))
        Self.expectWhole(m, "through an arm")
        #expect(m.positions.map(\.y).max() ?? 0 > 0.34)
        #expect(!m.holds(SIMD3(0, 0.4, 0)) && m.holds(SIMD3(0, 0, 0)))
    }

    @Test("Apart they are not one, and a lump all inside changes nothing")
    func apartAndInside() throws {
        let far = try SculptMesh.ball(at: Vec3(3, 1, 0), radius: 0.3, detail: Self.detail)
        #expect(try Self.ball.joined(with: far, blend: 0.1, detail: Self.detail) == nil)
        let corner = try SculptMesh.ball(at: Vec3(0.95, 1.95, 0), radius: 0.2, detail: Self.detail)
        #expect(try Self.ball.joined(with: corner, blend: 0.1, detail: Self.detail) == nil, "in its box and not touching")
        let inside = try SculptMesh.ball(at: Vec3(0, 1, 0), radius: 0.3, detail: Self.detail)
        #expect(try Self.ball.joined(with: inside, blend: 0.1, detail: Self.detail) == Self.ball)
        #expect(try inside.joined(with: Self.ball, blend: 0.1, detail: Self.detail) == Self.ball)
    }

    @Test("Lump after lump on a brushed sculpt stays one sound skin", arguments: [0, 1, 2, 3, 4, 5, 25, 28])
    func many(_ seed: Int) throws {
        var luck = SystemishRandom(UInt64(seed) &+ 11)
        var m = Self.ball
        m = try m.stroked(SculptStroke(brush: .snakeHook, path: [Vec3(1, 1, 0), Vec3(1.7, 1.2, 0)], radius: 0.18, symmetry: []), detail: Self.detail)
        m = try m.stroked(SculptStroke(brush: .crease, path: [Vec3(-0.4, 1.3, 0.87), Vec3(0.4, 1.3, 0.87)], radius: 0.06, symmetry: []), detail: Self.detail)
        for k in 0..<4 {
            let p = m.positions[Int(luck.next() * Double(m.positions.count - 1))]
            let r = 0.1 + 0.35 * luck.next(), soft = r * luck.next()
            let lump = try SculptMesh.ball(at: SculptMesh.vec(p), radius: r, detail: Self.detail)
            guard let next = try m.joined(with: lump, blend: soft, detail: Self.detail) else { Issue.record("seed \(seed) lump \(k) did not touch"); return }
            Self.expectWhole(next, "seed \(seed) lump \(k) r \(r) soft \(soft)", corner: 10)
            m = next
        }
    }
}

/// The same luck every run.
struct SystemishRandom {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }
}
