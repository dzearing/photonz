import Foundation
@testable import PhotonzCore
import Testing

/// The clays a sculpt is worked in: how a surface bends, which darkens its
/// hollows and lightens its ridges, and the ball each clay is.
@Suite("The clays a sculpt is worked in")
struct SculptClayTests {

    /// A sheet of clay, `side` metres across and flat but for `height`, in
    /// even triangles as every sculpt is.
    static func sheet(_ side: Float = 0.4, step: Float = 0.005, _ height: (Float, Float) -> Float) -> SculptMesh {
        let tall = step * Float(3).squareRoot() / 2, n = Int(side / step), rows = Int(side / tall)
        var positions: [SIMD3<Float>] = [], triangles: [SIMD3<UInt32>] = []
        for j in 0...rows {
            for i in 0...n {
                let x = (Float(i) + (j % 2 == 0 ? 0 : 0.5)) * step - side / 2, z = Float(j) * tall - side / 2
                positions.append(SIMD3(x, height(x, z), z))
                if i < n, j < rows {
                    let a = UInt32(j * (n + 1) + i), up = a + UInt32(n + 1)
                    triangles += j % 2 == 0 ? [SIMD3(a, up, a + 1), SIMD3(a + 1, up, up + 1)] : [SIMD3(a, up, up + 1), SIMD3(a, up + 1, a + 1)]
                }
            }
        }
        return SculptMesh(positions: positions, triangles: triangles)
    }

    static func bend(_ mesh: SculptMesh, near p: SIMD3<Float>) throws -> Float {
        let at = try #require(mesh.drawn.min { sculptLength($0.position - p) < sculptLength($1.position - p) })
        return at.bend
    }

    @Test("A ball bends out by one over its radius, all over")
    func ball() throws {
        let mesh = try SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.2, parent: nil)], mirror: false).skin(detail: 0.02)
        let bends = mesh.drawn.map(\.bend).sorted()
        #expect(abs(bends[bends.count / 2] - 5) < 0.4)
        #expect(bends[0] > 3)
        #expect(bends[bends.count - 1] < 7)
    }

    @Test("A groove bends in and a ridge bends out, by the same whichever way it runs")
    func whicheverWay() throws {
        var seen: [Float] = []
        for degrees in stride(from: Float(0), to: 180, by: 30) {
            let (s, c) = (sin(degrees * .pi / 180), cos(degrees * .pi / 180))
            func groove(_ depth: Float) -> SculptMesh {
                Self.sheet { x, z in
                    let across = x * c + z * s
                    return -depth * exp(-across * across / (2 * 0.02 * 0.02))
                }
            }
            let cut = try Self.bend(groove(0.004), near: SIMD3(0, -0.004, 0)), raised = try Self.bend(groove(-0.004), near: SIMD3(0, 0.004, 0))
            // Half the tightest circle in it, the mean of across and along.
            #expect(cut < -4 && raised > 4 && cut > -6)
            #expect(abs(cut + raised) < 0.1 * raised)
            seen.append(cut)
        }
        #expect((seen.max() ?? 0) - (seen.min() ?? 0) < 0.15 * abs(seen[0]))
    }

    @Test("Flat clay does not bend")
    func flat() throws {
        #expect(abs(try Self.bend(Self.sheet { _, _ in 0 }, near: .zero)) < 1e-4)
    }

    @Test("What a brush hands out, move by move, bends as the whole sculpt says it does")
    func live() throws {
        let live = try SculptLiveTests.live()
        var kept: [UInt32: Float] = [:]
        for p in live.everything().points { kept[p.index] = p.bend }
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.06, strength: 1, symmetry: []), at: Vec3(0, 0.3, 0.2))
        var bent: Float = 0
        for x in [0.02, 0.05, 0.08] {
            _ = live.move(to: Vec3(x, 0.3, 0.19))
            for p in live.takeChanges().points {
                kept[p.index] = p.bend
                bent = max(bent, abs(p.bend - 5))
            }
        }
        // Every point, those no change named too.
        for p in live.everything().points {
            let same = try #require(kept[p.index])
            #expect(abs(p.bend - same) < 1e-3 * max(1, abs(p.bend)))
        }
        #expect(bent > 3, "the stroke bent nothing")
    }

    @Test("Asked for a change first, before anything whole, a brush's points bend as they do")
    func changeFirst() throws {
        let live = try SculptLiveTests.live()
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.06, strength: 1, symmetry: []), at: Vec3(0, 0.3, 0.2))
        _ = live.move(to: Vec3(0.05, 0.3, 0.193))
        let change = live.takeChanges()
        var whole: [UInt32: Float] = [:]
        for p in live.everything().points { whole[p.index] = p.bend }
        #expect(!change.points.isEmpty)
        for p in change.points { #expect(abs(p.bend - (whole[p.index] ?? 1e9)) < 1e-3 * max(1, abs(p.bend))) }
    }

    /// A ball with a crease drawn across its front by a brush three times finer
    /// than the ball, so big triangles are split into small ones round it.
    static func creased() throws -> SculptMesh {
        let live = SculptLive(try SculptMesh.ball(at: .zero, radius: 0.1, detail: 0.004), detail: 0.0012)
        func at(_ t: Double) -> Vec3 { Vec3(sin(t) * 0.1, 0, cos(t) * 0.1) }
        try live.begin(SculptStroke(brush: .crease, path: [], radius: 0.014, strength: 1, symmetry: []), at: at(-0.4))
        for k in 1...20 { _ = live.move(to: at(-0.4 + Double(k) * 0.04)) }
        try live.end()
        return live.mesh
    }

    @Test("Beside a crease the clay is as smooth as it was: the triangles a brush splits do not show")
    func noGrain() throws {
        let mesh = try Self.creased()
        var worst: Float = 0, sum: Float = 0, count: Float = 0, deepest: Float = 0
        for p in mesh.drawn {
            let marks = SculptClay.Look.bent(p.bend * 0.5)
            let along = atan2(p.position.x, p.position.z)
            let beside = max(abs(p.position.y), max(abs(along) - 0.4, 0) * 0.1)
            if beside > 0.0145 {
                worst = max(worst, max(marks.hollow, marks.ridge))
                sum += marks.hollow + marks.ridge
                count += 1
            } else { deepest = max(deepest, marks.hollow) }
        }
        print("[clay] grain beside a crease: worst \(worst), mean \(sum / count); in it \(deepest)")
        // Read off where the points stand it was 0.65, and pits showed at
        // the crease's ends. A tenth, at one point, does not show.
        #expect(worst < 0.15)
        #expect(sum / count < 0.001)
        #expect(deepest > 0.5)
    }

    @Test("The mesh a model is drawn from bends as the sculpt does")
    func primitive() throws {
        let mesh = try SculptLiveTests.ball()
        var drawn = PrimitiveMesh()
        drawn.append("Sculpt1", mesh)
        drawn.append("Face1", mesh)
        let bends = drawn.bends(PrimitiveMesh.isSculpt), n = mesh.positions.count
        #expect(bends.count == drawn.positions.count)
        #expect(bends[n...].allSatisfy { $0 == 0 })
        for p in mesh.drawn { #expect(abs(bends[Int(p.index)] - p.bend) < 0.02 * max(1, abs(p.bend))) }
    }

    @Test("A clay darkens a hollow and lightens a ridge, and leaves smooth clay as its ball is", arguments: SculptClay.allCases)
    func hollows(_ clay: SculptClay) {
        func grey(_ c: SIMD3<Float>) -> Float { sculptDot(c, SIMD3(0.2126, 0.7152, 0.0722)) }
        let look = clay.look
        for n in [SIMD3<Float>(0, 0, 1), SIMD3(0.6, 0, 0.8), SIMD3(-0.48, -0.64, 0.6)] {
            #expect(look.colour(n, bend: SculptClay.Look.least) == look.ball(n))
            #expect(grey(look.colour(n, bend: -60)) < 0.75 * grey(look.ball(n)))
            #expect(grey(look.colour(n, bend: 200)) > grey(look.ball(n)))
        }
    }

    @Test("The deeper the hollow the darker, and no further than its darkest")
    func deeper() {
        var last: Float = 1
        for bend in stride(from: Float(-10), through: -400, by: -30) {
            let into = SculptClay.Look.bent(bend).hollow
            #expect(into > (last == 1 ? 0 : last) && into < 1)
            last = into
        }
    }

    @Test("Six clays, each found by its name, each a ball of its own", arguments: SculptClay.allCases)
    func names(_ clay: SculptClay) {
        #expect(SculptClay.allCases.count == 6)
        #expect(SculptClay(named: " \(clay.title.uppercased()) ") == clay)
        #expect(clay.title.count <= 10 && clay.purpose.count <= 32)
        let ball = clay.look.ballPicture(24)
        #expect(ball.count == 24 * 24 * 4)
        for other in SculptClay.allCases where other != clay {
            let theirs = other.look.ballPicture(24)
            let apart = zip(ball, theirs).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            #expect(apart > 24 * 24 * 3 * 8, "\(clay) and \(other) look alike")
        }
        // Nothing blown out to white or lost in black.
        #expect(ball.enumerated().filter { $0.offset % 4 == 1 }.allSatisfy { $0.element > 4 && $0.element < 254 })
    }

    @Test("There is no clay by a name nobody gave one")
    func noSuchClay() { #expect(SculptClay(named: "porridge") == nil) }

    @Test("Masked clay is darker, and a painted region keeps its own colour in every clay", arguments: SculptClay.allCases)
    func worn(_ clay: SculptClay) {
        let c = clay.look.colour(SIMD3(-0.3, 0.3, 0.9)), mid = clay.look.mid
        #expect(sculptLength(SculptClay.Look.worn(c, by: SIMD3(repeating: 1), mid: mid) - c) < 1e-5)
        #expect(sculptLength(SculptClay.Look.worn(c, by: SIMD3(repeating: 0.22), mid: mid)) < 0.3 * sculptLength(c))
        for region in 1...3 {
            let tint = SculptRegionTint.rgb(region), seen = SculptClay.Look.worn(c, by: tint, mid: mid)
            let most = (0..<3).max { tint[$0] < tint[$1] }
            #expect((0..<3).max { seen[$0] < seen[$1] } == most, "region \(region) in \(clay)")
        }
    }
}
