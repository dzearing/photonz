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

    @Test("A fine crease gone over twice on coarse clay has clean sides, with symmetry too: teeth stood along a shut eye's",
          arguments: [SculptSymmetry.x, []])
    func noTeeth(_ symmetry: SculptSymmetry) throws {
        // As a newcomer drew a lash line: clay of 18 mm, a brush 36 mm wide.
        let live = SculptLive(try SculptMesh.ball(at: .zero, radius: 1, detail: 0.03), detail: 0.018)
        func at(_ x: Double, _ y: Double) -> Vec3 { Vec3(x, y, sqrt(1 - x * x - y * y)) }
        let line = [(0.2, 0.0), (0.26, -0.024), (0.34, -0.024), (0.4, 0.0)]
        for _ in 0..<2 {
            for (a, b) in zip(line, line.dropFirst()) {
                try live.begin(SculptStroke(brush: .crease, path: [], radius: 0.018, strength: 0.5, symmetry: symmetry), at: at(a.0, a.1))
                for k in 1...16 {
                    let t = Double(k) / 16
                    _ = live.move(to: at(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
                }
                _ = try live.end()
            }
        }
        // Beside the line the clay keeps to the ball it was: how far any
        // point there stands off it, and how it bends.
        var off: Float = 0, bent: Float = 0, n = 0
        for p in live.mesh.drawn where p.position.x > 0.15 && p.position.x < 0.45 && p.position.z > 0 {
            let x = Double(p.position.x), y = Double(p.position.y)
            let gap = zip(line, line.dropFirst()).map { a, b -> Double in
                let t = max(0, min(1, ((x - a.0) * (b.0 - a.0) + (y - a.1) * (b.1 - a.1)) / (pow(b.0 - a.0, 2) + pow(b.1 - a.1, 2))))
                return hypot(x - a.0 - (b.0 - a.0) * t, y - a.1 - (b.1 - a.1) * t)
            }.min() ?? 0
            guard gap > 0.012, gap < 0.05 else { continue }
            n += 1
            off = max(off, abs(sculptLength(p.position) - 1))
            let marks = SculptClay.Look.bent(p.bend * 0.05)
            bent = max(bent, max(marks.hollow, marks.ridge))
        }
        let q = live.mesh.quality
        print("[clay] teeth beside a fine crease, symmetry \(symmetry.rawValue): off \(off), bent \(bent) over \(n) points, corner \(q.smallestAngle)")
        #expect(off < 0.0015)
    }

    @Test("A fine crease over clay other brushes have worked has clean sides: a lash line's crumbled",
          arguments: [SculptSymmetry.x, []])
    func noRubble(_ symmetry: SculptSymmetry) throws {
        // As a newcomer worked an eye: smoothed, a lid laid on in clay,
        // smoothed again, and a line a tenth as wide drawn along it.
        let live = SculptLive(try SculptMesh.ball(at: .zero, radius: 1, detail: 0.018), detail: 0.018)
        func at(_ x: Double, _ y: Double) -> Vec3 { live.hit(ModelerRay(origin: Vec3(x, y, 5), direction: Vec3(0, 0, -1)))?.point ?? .zero }
        func draw(_ brush: SculptBrush, _ radius: Double, _ strength: Double, _ line: [(Double, Double)]) throws {
            let stroke = SculptStroke(brush: brush, path: [], radius: radius, strength: strength, symmetry: symmetry)
            for (a, b) in zip(line, line.dropFirst()) {
                try live.begin(stroke, at: at(a.0, a.1))
                for k in 1...12 {
                    let t = Double(k) / 12
                    _ = live.move(to: at(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
                }
                _ = try live.end()
            }
        }
        // How far each point beside the line is from the shade of those round
        // it, 0 to 1, on average: a tooth is one dark point among light ones.
        func grit() -> Float {
            let m = live.mesh, shades = m.drawn.map { p -> Float in
                let (into, out) = SculptClay.Look.bent(p.bend * 2)
                return out - into
            }
            var sum = [Float](repeating: 0, count: shades.count), count = sum
            for t in m.triangles {
                for (p, q) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { (sum[Int(p)], count[Int(p)]) = (sum[Int(p)] + shades[Int(q)], count[Int(p)] + 1) }
            }
            var total: Float = 0, n: Float = 0
            for (p, at) in m.positions.enumerated() where at.z > 0 && at.x > 0.12 && at.x < 0.36 && count[p] > 0 {
                let dip: Float = at.x > 0.2 && at.x < 0.3 ? 0.005 : 0.02
                guard at.y < dip - 0.014, at.y > dip - 0.045 else { continue }
                (total, n) = (total + abs(shades[p] - sum[p] / count[p]), n + 1)
            }
            return total / max(n, 1)
        }
        // Points of the window there, 800 to the ball's width, as it was drawn.
        func along(_ brush: SculptBrush, _ size: Double, _ strength: Double, _ lines: [[Double]]) throws {
            for l in lines {
                let from = ((587 - l[0]) / 400, (384 - l[1]) / 400), to = ((587 - l[2]) / 400, (384 - l[3]) / 400)
                try draw(brush, size / 800, strength, [from, to])
            }
        }
        try along(.smooth, 90, 0.8, [[420, 345, 540, 345], [540, 370, 420, 370], [420, 390, 540, 390], [480, 340, 480, 390]])
        try along(.clay, 75, 0.4, [[465, 362, 505, 362]])
        try along(.clay, 70, 0.4, [[425, 340, 425, 395], [435, 390, 435, 335], [415, 370, 440, 360]])
        try along(.smooth, 110, 0.8, [[410, 340, 540, 340], [540, 370, 410, 370], [410, 395, 540, 395], [540, 355, 410, 355], [410, 370, 540, 370], [540, 390, 410, 390]])
        try along(.clay, 62, 0.45, [[462, 360, 510, 360], [510, 365, 462, 365]])
        try along(.smooth, 60, 0.8, [[440, 360, 530, 360]])
        for _ in 0..<2 { try along(.crease, 18, 0.5, [[440, 370, 470, 382], [468, 382, 508, 382], [506, 382, 538, 370]]) }
        let grit = grit()
        print("[clay] grit beside a crease on worked clay, symmetry \(symmetry.rawValue): \(grit)")
        #expect(grit < 0.05)
    }

    @Test("A fine line drawn across a dent with a fold in it leaves no crumbs in the shading beside it")
    func noCrumbs() throws {
        // As a hand made it: a wide Push, a smaller one in it, then Crease at
        // a tenth of the first, on the clay a new sculpt starts with.
        let radius = 0.034, line = [(-0.72, 0.127), (-0.23, 0.102)]
        let live = SculptLive(try SculptMesh.ball(at: .zero, radius: 1, detail: 0.03), detail: 0.03)
        func on(_ x: Double, _ y: Double) throws -> Vec3 { try #require(live.hit(ModelerRay(origin: Vec3(x, y, 5), direction: Vec3(0, 0, -1)))).point }
        for (r, y, far) in [(0.317, 0.224, 0.146), (0.146, 0.127, 0.098)] {
            let at = try on(-0.52, y), way = at.normalized * -1
            try live.begin(SculptStroke(brush: .grab, path: [], radius: r, strength: 1, symmetry: .x), at: at)
            for k in 1...10 { _ = live.move(to: at + way * (far * Double(k) / 10)) }
            _ = try live.end()
        }
        // How far each point round the line is from the shade of those round it.
        func grit(_ m: SculptMesh) -> Float {
            let shades = m.drawn.map { p -> Float in
                let (into, out) = SculptClay.Look.bent(p.bend * 2)
                return out - into
            }
            var sum = [Float](repeating: 0, count: shades.count), count = sum
            for t in m.triangles {
                for (p, q) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { (sum[Int(p)], count[Int(p)]) = (sum[Int(p)] + shades[Int(q)], count[Int(p)] + 1) }
            }
            var total: Float = 0, n: Float = 0
            for (p, at) in m.positions.enumerated() where at.z > 0 && count[p] > 0 {
                let x = Double(at.x), y = Double(at.y)
                let gap = zip(line, line.dropFirst()).map { a, b -> Double in
                    let t = max(0, min(1, ((x - a.0) * (b.0 - a.0) + (y - a.1) * (b.1 - a.1)) / (pow(b.0 - a.0, 2) + pow(b.1 - a.1, 2))))
                    return hypot(x - a.0 - (b.0 - a.0) * t, y - a.1 - (b.1 - a.1) * t)
                }.min() ?? 0
                guard gap > radius * 1.3, gap < radius + 0.07 else { continue }
                (total, n) = (total + abs(shades[p] - sum[p] / count[p]), n + 1)
            }
            return total / max(n, 1)
        }
        let before = grit(live.mesh)
        let (a, b) = (line[0], line[1])
        try live.begin(SculptStroke(brush: .crease, path: [], radius: radius, strength: 0.6, symmetry: .x), at: on(a.0, a.1))
        for k in 1...24 { _ = live.move(to: try on(a.0 + (b.0 - a.0) * Double(k) / 24, a.1 + (b.1 - a.1) * Double(k) / 24)) }
        _ = try live.end()
        let after = grit(live.mesh)
        print("[clay] crumbs beside a line across a fold: \(before) before it, \(after) after")
        #expect(after < 0.005)
    }

    @Test("A remesh knows it takes fine lines away: a crease is finer than the clay, plain clay is not")
    func finerThanDetail() throws {
        let ball = try SculptMesh.ball(at: .zero, radius: 1, detail: 0.03)
        #expect(!ball.hasFiner(than: 0.03) && ball.hasFiner(than: 0.1))
        let line = (0...8).map { k -> Vec3 in
            let a = (Double(k) - 4) * 0.08
            return Vec3(sin(a), 0, cos(a))
        }
        let cut = try ball.stroked(SculptStroke(brush: .crease, path: line, radius: 0.04, symmetry: []), detail: 0.03)
        #expect(cut.hasFiner(than: 0.03))
        #expect(!(try SculptRemesher.remesh(positions: cut.positions, indices: cut.triangles.flatMap { [$0.x, $0.y, $0.z] }, detail: 0.03)).hasFiner(than: 0.03))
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
