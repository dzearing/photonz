import Foundation
import Testing
@testable import PhotonzCore

/// A picture on a brush: stamped whole by a press, rolled out by a stroke,
/// laid small over an area, through any brush that presses on the surface.
struct SculptTextureTests {

    static let ball = SculptBrushMarksTests.ball, R = SculptBrushMarksTests.ballRadius

    /// A picture that is no way round the same: a white block in its top
    /// left quarter, black elsewhere.
    static let corner = picture(32, 32) { x, y in x < 16 && y < 16 ? 255 : 0 }
    /// Two bars across, one near the top and one, half as bright, below.
    static let bars = picture(32, 32) { _, y in (4..<10).contains(y) ? 255 : (20..<26).contains(y) ? 128 : 0 }

    static func picture(_ w: Int, _ h: Int, _ at: (Int, Int) -> UInt8) -> SculptTexture {
        SculptTexture(name: "Test", width: w, height: h, values: (0..<h).flatMap { y in (0..<w).map { at($0, y) } })!
    }

    /// How far out the surface stands over the ball at `x`, `y`, seen from
    /// the front, in brush radii.
    static func height(_ m: SculptMesh, _ x: Double, _ y: Double, _ radius: Double) -> Double {
        guard let hit = m.hit(ModelerRay(origin: Vec3(x, y, 1), direction: Vec3(0, 0, -1))) else { return 0 }
        return (hit.point.length - R) / radius
    }

    static func stroke(_ texture: SculptTexture, _ brush: SculptBrush = .draw, path: [Vec3] = [Vec3(0, 0, R)], radius: Double = 0.03) -> SculptStroke {
        var s = SculptStroke(brush: brush, path: path, radius: radius, strength: 1, falloff: .flat, symmetry: [])
        s.shape.texture = texture
        return s
    }

    @Test("A press stamps the picture whole, upright and the right way round")
    func stamps() throws {
        let m = try Self.ball.stroked(Self.stroke(Self.corner), detail: 0.008)
        let r = 0.03, d = 0.35 * r
        #expect(Self.height(m, -d, d, r) > 0.35, "\(Self.height(m, -d, d, r))")
        for (x, y) in [(d, d), (-d, -d), (d, -d)] { #expect(abs(Self.height(m, x, y, r)) < 0.06, "\(x) \(y): \(Self.height(m, x, y, r))") }
        #expect(m.quality.closed && m.quality.smallestAngle >= 15, "\(m.quality.smallestAngle)")
    }

    @Test("One press is as fine as the picture, however coarse the clay was")
    func pressIsFine() throws {
        let dot = Self.picture(64, 64) { x, y in hypot(Double(x) - 31.5, Double(y) - 31.5) < 24 ? 255 : 0 }
        let r = 0.03
        for brush in [SculptBrush.draw, .clay] {
            let m = try Self.ball.stroked(Self.stroke(dot, brush), detail: 0.008)
            let top = Self.height(m, 0, 0, r)
            // Where its rim is, all the way round: a disc's is one circle.
            let rims = (0..<48).map { i -> Double in
                let a = Double(i) / 48 * 2 * .pi
                return (1...60).map { Double($0) / 60 * r }.last { Self.height(m, $0 * cos(a), $0 * sin(a), r) > top / 2 } ?? 0
            }
            let mean = rims.reduce(0, +) / 48, off = rims.map { abs($0 - mean) }.max()! / r
            print("[texture] \(brush) one press: top \(top), rim off round by \(off) of the radius")
            #expect(top > 0.2 && off < 0.05, "\(brush): \(off)")
        }
    }

    @Test("Rolled out, it leaves no lines across where each dab ended")
    func rollIsSmooth() throws {
        let stripe = Self.picture(32, 32) { x, _ in (8..<24).contains(x) ? 255 : 0 }
        let r = 0.02
        let path = (0...16).map { i -> Vec3 in
            let a = (Double(i) / 16 - 0.5) * 1.6
            return Vec3(Self.R * sin(a), 0, Self.R * cos(a))
        }
        for brush in [SculptBrush.draw, .clay] {
            let m = try Self.ball.stroked(Self.stroke(stripe, brush, path: path, radius: r), detail: 0.008)
            let along = (0...400).map { i -> Double in
                let a = (Double(i) / 400 - 0.5) * 0.9
                let out = Vec3(sin(a), 0, cos(a))
                return ((m.hit(ModelerRay(origin: out * 1, direction: out * -1))?.point.length ?? Self.R) - Self.R) / r
            }
            // Against its own middle over a dab or two either side.
            let ripple = (20...380).map { i -> Double in
                let near = along[(i - 20)...(i + 20)].reduce(0, +) / 41
                return abs(along[i] - near)
            }.max()!
            let mean = along.reduce(0, +) / 401
            print("[texture] \(brush) rolled: mean \(mean), ripple \(ripple)")
            #expect(mean > 0.2 && ripple < mean * 0.006, "\(brush): \(ripple) of \(mean)")
        }
    }

    @Test("A press on coarse clay ends at the ring: no spur runs out along a long triangle")
    func noSpur() throws {
        let white = Self.picture(32, 32) { x, y in x + y == 0 ? 0 : 255 }
        let coarse = try SculptSkeleton(balls: [SculptBall(center: .zero, radius: Self.R, parent: nil)], mirror: false).skin(detail: 0.02)
        for (brush, r) in [(SculptBrush.draw, 0.03), (.clay, 0.03), (.draw, 0.02)] {
            let m = try coarse.stroked(Self.stroke(white, brush, path: [Vec3(0, 0, Self.R)], radius: r), detail: 0.02)
            func height(_ share: Double, _ turn: Double) -> Double {
                let a = r * share / Self.R, t = turn * .pi / 180
                let out = Vec3(sin(a) * cos(t), sin(a) * sin(t), cos(a))
                return ((m.hit(ModelerRay(origin: out, direction: out * -1))?.point.length ?? 0) - Self.R) / r
            }
            let past = stride(from: 0.0, to: 360, by: 3).map { height(1.2, $0) }
            #expect(past.max()! < 0.05, "\(brush) \(r)")
        }
    }

    @Test("Rolled over coarse clay it ends at the ring: no spur runs out along a long triangle")
    func noSpurRolled() throws {
        let leaf = Self.picture(64, 96) { x, y in abs(Double(x) - 31.5) < 31 * sin(Double(y) / 95 * .pi) ? 255 : 0 }
        let sk = SculptSkeleton(balls: [
            SculptBall(center: Vec3(0, 0.5, 0), radius: 0.3, parent: nil), SculptBall(center: Vec3(0, 0.72, 0.36), radius: 0.2, parent: 0),
            SculptBall(center: Vec3(0.18, 0.12, 0.12), radius: 0.08, parent: 0), SculptBall(center: Vec3(0.18, 0.12, -0.14), radius: 0.08, parent: 0)], mirror: true)
        let coarse = try sk.skin(detail: 0.02)
        for r in [0.045, 0.06, 0.07] {
            let path = (0...40).compactMap { i -> Vec3? in
                coarse.hit(ModelerRay(origin: Vec3(2, 0.35, -0.22 + 0.42 * Double(i) / 40), direction: Vec3(-1, 0, 0)))?.point
            }
            let m = try coarse.stroked(Self.stroke(leaf, .clay, path: path, radius: r), detail: 0.02)
            var worst = 0.0, at = Vec3.zero
            for (p, n) in zip(m.positions, m.normals) where p.x > 0 {
                let q = Vec3(Double(p.x), Double(p.y), Double(p.z)), away = path.map { ($0 - q).length }.min()!
                guard away > r * 1.04, away < r * 2 else { continue }
                let out = Vec3(Double(n.x), Double(n.y), Double(n.z))
                guard let hit = coarse.hit(ModelerRay(origin: q + out * 0.05, direction: out * -1)) else { continue }
                let up = 0.05 - (hit.point - (q + out * 0.05)).length
                if abs(up) > worst { (worst, at) = (abs(up), q) }
            }
            // The clay beside the print is as fine as the print, or its foot
            // shades out along a long triangle.
            let lift = zip(m.positions, m.normals).map { p, n -> Double in
                guard p.x > 0 else { return 0 }
                let q = Vec3(Double(p.x), Double(p.y), Double(p.z)), out = Vec3(Double(n.x), Double(n.y), Double(n.z))
                guard path.contains(where: { ($0 - q).length < r * 1.3 }) else { return 0 }
                // Down to the clay as it was, by its nearest point along the way out.
                return coarse.hit(ModelerRay(origin: q + out * 0.2, direction: out * -1)).map { 0.2 - ($0.point - (q + out * 0.2)).length } ?? 0
            }
            var long: [Double] = []
            for t in m.triangles {
                let c = [Int(t.x), Int(t.y), Int(t.z)]
                guard c.contains(where: { lift[$0] > r * 0.05 }) else { continue }
                for (a, b) in [(0, 1), (1, 2), (2, 0)] { long.append(Double(sculptLength(m.positions[c[a]] - m.positions[c[b]]))) }
            }
            long.sort()
            #expect((long.last ?? 1) < 2 * (long.isEmpty ? 0 : long[long.count / 2]), "\(r): a long triangle on the print")
            #expect(worst < r * 0.02, "\(r): lifted \(worst / r) of the radius at \(at)")
        }
    }

    @Test("Its mirror is the picture mirrored")
    func mirrors() throws {
        var s = Self.stroke(Self.corner, path: [Vec3(0.045, 0, 0.0893)], radius: 0.025)
        s.symmetry = .x
        let m = try Self.ball.stroked(s, detail: 0.008)
        let d = 0.3 * 0.025
        #expect(Self.height(m, 0.045 - d, d, 0.025) > 0.3 && Self.height(m, -0.045 + d, d, 0.025) > 0.3)
        #expect(abs(Self.height(m, 0.045 + d, d, 0.025)) < 0.08 && abs(Self.height(m, -0.045 - d, d, 0.025)) < 0.08)
    }

    @Test("Along a stroke it rolls out, its top the way the stroke goes, one after another")
    func rolls() throws {
        let r = 0.02
        let path = (0...16).map { i -> Vec3 in
            let a = (Double(i) / 16 - 0.5) * 1.6
            return Vec3(Self.R * sin(a), 0, Self.R * cos(a))
        }
        let m = try Self.ball.stroked(Self.stroke(Self.bars, path: path, radius: r), detail: 0.008)
        // Along the middle of the stroke, as far as it was drawn on the ball.
        let along = (0...160).map { i -> Double in
            let a = (Double(i) / 160 - 0.5) * 1.4
            let out = Vec3(sin(a), 0, cos(a))
            return ((m.hit(ModelerRay(origin: out * 1, direction: out * -1))?.point.length ?? Self.R) - Self.R) / r
        }
        // Each bar is a run that stands up; its height is the most in it.
        var tops: [Double] = [], isUp = false
        for h in along {
            if h > 0.15 {
                if isUp { tops[tops.count - 1] = max(tops[tops.count - 1], h) } else { tops.append(h) }
            }
            isUp = h > 0.15
        }
        print("[texture] tops along the roll \(tops.map { String(format: "%.2f", $0) })")
        // 0.14 m of it over 0.04 m a picture: three and a half, two bars each.
        #expect((6...8).contains(tops.count), "\(tops.count)")
        // The ends may be cut off part way through a bar.
        for (a, b) in zip(tops.dropFirst().dropLast(), tops.dropFirst(2).dropLast()) { #expect(abs(a / b - 2) < 0.6 || abs(b / a - 2) < 0.6, "bright and dim take turns: \(a) \(b)") }
        #expect(m.quality.closed && m.quality.smallestAngle >= 15, "\(m.quality.smallestAngle)")
    }

    @Test("Smaller, it covers the ring with many; with variety no two are alike")
    func covers() throws {
        let dot = Self.picture(32, 32) { x, y in hypot(Double(x) - 15.5, Double(y) - 15.5) < 9 ? 255 : 0 }
        var s = Self.stroke(dot)
        s.shape.textureSize = 0.25
        func bumps(_ m: SculptMesh) -> Double {
            // How much of the ring stands up.
            var up = 0, all = 0
            for i in -20...20 { for j in -20...20 {
                let x = Double(i) / 20 * 0.024, y = Double(j) / 20 * 0.024
                guard hypot(x, y) < 0.02 else { continue }
                all += 1
                if Self.height(m, x, y, 0.03) > 0.2 { up += 1 }
            } }
            return Double(up) / Double(all)
        }
        let even = try Self.ball.stroked(s, detail: 0.008)
        #expect((0.12...0.4).contains(bumps(even)), "\(bumps(even))")
        s.shape.vary = 1
        let odd = try Self.ball.stroked(s, detail: 0.008)
        #expect(odd != even && (0.08...0.5).contains(bumps(odd)), "\(bumps(odd))")
        #expect(odd == (try Self.ball.stroked(s, detail: 0.008)), "the same stroke is the same mark")
    }

    @Test("Every brush that presses takes one and leaves the black part alone", arguments: SculptBrush.allCases.filter(SculptTexture.fits))
    func everyBrush(brush: SculptBrush) throws {
        // Something to smooth, flatten and shave.
        let rough = try SculptBrushMarksTests.laid(.rake)
        let m = try rough.stroked(Self.stroke(Self.corner, brush), detail: 0.008)
        #expect(m.quality.closed && m.quality.smallestAngle >= 14, "\(brush): \(m.quality.smallestAngle)")
        let q = SIMD3<Float>(0.012, -0.012, 0.0985)
        if brush == .mask {
            #expect(SculptMaskTests.maskAt(m, Vec3(0.012, -0.012, 0.0985)) == 0 && SculptMaskTests.maskAt(m, Vec3(-0.01, 0.01, 0.099)) > 0.9)
        } else {
            let was = Self.height(rough, Double(q.x), Double(q.y), 0.03), now = Self.height(m, Double(q.x), Double(q.y), 0.03)
            #expect(abs(now - was) < 0.05, "\(brush) moved the black part \(was) to \(now)")
        }
    }

    @Test("A pull takes none and says so; a grey picture presses as deep as a white one")
    func refuses() throws {
        #expect(throws: SculptError.self) {
            try Self.ball.stroked(Self.stroke(Self.corner, .snakeHook, path: [Vec3(0, 0, 0.1), Vec3(0, 0, 0.2)]), detail: 0.008)
        }
        #expect(SculptTexture(name: "", width: 2, height: 1, values: [100, 140])?.values == [0, 255])
        #expect(SculptTexture(name: "", width: 2, height: 1, values: [90, 90]) == nil)
        #expect(SculptTexture(name: "", width: 2, height: 2, values: [0, 1]) == nil)
    }

    @Test("A hand's stroke leaves the same roll as an agent's")
    func byHand() throws {
        let live = SculptLive(Self.ball, detail: 0.008)
        var s = Self.stroke(Self.bars, radius: 0.02)
        s.shape.seed = 3
        try live.begin(s, at: Vec3(0, 0, Self.R))
        _ = try live.end()
        #expect(live.mesh.quality.closed)
        let agent = try Self.ball.stroked(s, detail: 0.008)
        #expect(abs(live.mesh.volume - agent.volume) < Self.ball.volume * 0.001)
    }
}
