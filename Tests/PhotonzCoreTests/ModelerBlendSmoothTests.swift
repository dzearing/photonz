import Foundation
import Testing
@testable import PhotonzCore

/// A surface blended through a row of sections is one smooth surface: the
/// points of a section that lie along a curve are read as that curve, the
/// sections are matched point for point, and the run through them has no jump
/// in curvature where a section stands. Corners that are corners stay crisp.
@Suite("A blend through sections shades as one smooth surface")
struct ModelerBlendSmoothTests {

    // MARK: Shapes

    /// A wide panel (a bonnet's proportions): seven points over a crowned top
    /// that rises along the way, and a flat underside. Widths vary too.
    static func panelSection(_ t: Double) -> [ModelerXY] {
        let half = 0.5 + 0.06 * sin(t * 2.2)
        let deck = 0.16 + 0.10 * t - 0.05 * t * t
        return [1, 0.66, 0.33, 0, -0.33, -0.66, -1].map { z in
            ModelerXY(half * z, deck + 0.09 * pow(abs(z), 1.8) * (1 - 0.5 * t))
        } + [ModelerXY(-half, 0), ModelerXY(half, 0)]
    }

    static func loft(_ sections: [[ModelerXY]], at: [Double]? = nil, length: Double = 1.2) -> ModelerSweep {
        let n = sections.count
        let places = at ?? (0..<n).map { Double($0) / Double(n - 1) }
        let shapes = sections.map { ModelerProfile(outline: .polygon($0)) }
        return ModelerSweep(profile: shapes[0],
                            path: ModelerSweepPath(start: .zero, segments: [.line(to: Vec3(0, 0, -length))]),
                            blend: ModelerBlend(sections: (1..<n).map { ModelerBlendSection(profile: shapes[$0], at: places[$0]) }))
    }

    static func panel(_ n: Int = 11) -> ModelerSweep { loft((0..<n).map { panelSection(Double($0) / Double(n - 1)) }) }

    static func match(_ sweep: ModelerSweep) throws -> ModelerBlendMatch {
        try ModelerBlendMatch(start: sweep.profile, blend: try #require(sweep.blend), detail: .standard)
    }

    // MARK: Measuring

    /// The shading normal of the topmost surface straight above (x, z).
    static func normal(_ m: ModelerSweepMesh, _ x: Double, _ z: Double) -> Vec3? {
        var best: (y: Double, n: Vec3)?
        for t in m.triangles {
            let a = m.positions[t.0], b = m.positions[t.1], c = m.positions[t.2]
            guard x >= min(a.x, b.x, c.x), x <= max(a.x, b.x, c.x), z >= min(a.z, b.z, c.z), z <= max(a.z, b.z, c.z) else { continue }
            let d = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
            guard abs(d) > 1e-14 else { continue }
            let v = ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / d
            let w = ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / d
            guard v >= -1e-9, w >= -1e-9, v + w <= 1 + 1e-9 else { continue }
            let y = a.y + (b.y - a.y) * v + (c.y - a.y) * w
            if best == nil || y > (best?.y ?? 0) {
                best = (y, (m.normals[t.0] * (1 - v - w) + m.normals[t.1] * v + m.normals[t.2] * w).normalized)
            }
        }
        return best?.n
    }

    /// The brightness (0 to 255) a wide soft light gives along a line over the
    /// top, and the largest step out of the curve through its neighbours: how
    /// far each reading stands from the cubic through two either side.
    static func worstStep(_ m: ModelerSweepMesh, from a: (Double, Double), to b: (Double, Double), samples: Int = 400) -> Double {
        let light = Vec3(0.35, 0.75, 0.55).normalized
        let levels = (0...samples).compactMap { i -> Double? in
            let t = Double(i) / Double(samples)
            return normal(m, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t).map { 255 * max(0, $0.dot(light)) }
        }
        var worst = 0.0
        for i in 2..<max(2, levels.count - 2) {
            let smooth = (4 * (levels[i - 1] + levels[i + 1]) - levels[i - 2] - levels[i + 2]) / 6
            worst = max(worst, abs(levels[i] - smooth))
        }
        return levels.count > samples - 4 ? worst : .infinity
    }

    // MARK: The bar

    @Test("Across and along a panel blended through eleven sections, brightness never steps by more than one level of 255")
    func noBands() throws {
        let m = try Self.panel().mesh()
        let across = Self.worstStep(m, from: (-0.46, -0.655), to: (0.46, -0.655))
        let along = Self.worstStep(m, from: (0.21, -0.02), to: (0.21, -1.18))
        let slant = Self.worstStep(m, from: (-0.4, -0.05), to: (0.4, -1.15))
        print("[blend bands] worst step across \(across), along \(along), slant \(slant) levels of 255")
        #expect(across < 1)
        #expect(along < 1)
        #expect(slant < 1)
    }

    @Test("Curvature runs on through every section: no jump at a join, along the panel or round it")
    func curvatureContinuous() throws {
        let sweep = Self.panel()
        let match = try Self.match(sweep)
        let h = 1e-4
        var most = 0.0, jump = 0.0
        for k in 1..<(match.at.count - 1) {
            let t = match.at[k]
            let p = [-2.0, -1, 0, 1, 2].map { match.shape(at: t + $0 * h) }
            for c in p[0].indices {
                let before = (p[0][c].y - 2 * p[1][c].y + p[2][c].y) / (h * h)
                let after = (p[2][c].y - 2 * p[3][c].y + p[4][c].y) / (h * h)
                most = max(most, abs(before), abs(after))
                jump = max(jump, abs(after - before))
            }
        }
        print("[blend bands] curvature at the sections up to \(most), jump \(jump)")
        #expect(jump < 0.02 * max(most, 0.01))
    }

    @Test("The surface passes through every point that was drawn")
    func throughThePoints() throws {
        let sweep = Self.panel()
        let match = try Self.match(sweep)
        for (k, t) in match.at.enumerated() {
            let row = match.shape(at: t)
            for p in Self.panelSection(Double(k) / 10) {
                #expect(row.contains { hypot($0.x - p.x, $0.y - p.y) < 1e-9 }, "section \(k) misses \(p)")
            }
        }
    }

    @Test("The panel is sound, and only its four real corners are drawn as edges")
    func soundWithFourEdges() throws {
        try ModelerBlendTests.expectSound(Self.panel(), "panel")
        #expect(try Self.match(Self.panel()).cornerAll.filter { $0 }.count == 4)
        #expect(try Self.match(Self.panel()).cornerAny.filter { $0 }.count == 4)
    }

    // MARK: Crisp stays crisp

    @Test("An octagon, a box and a box with a shallow ridge keep every edge they were drawn with")
    func crispStays() throws {
        func ring(_ n: Int, _ r: Double) -> [ModelerXY] {
            (0..<n).map { ModelerXY(r * cos(Double($0) * 2 * .pi / Double(n)), r * sin(Double($0) * 2 * .pi / Double(n))) }
        }
        let box = [ModelerXY(1, 0), ModelerXY(1, 1), ModelerXY(-1, 1), ModelerXY(-1, 0)]
        let ridge = [ModelerXY(1, 0), ModelerXY(1, 1), ModelerXY(0, 1.2), ModelerXY(-1, 1), ModelerXY(-1, 0)]
        for (name, shape) in [("octagon", ring(8, 0.4)), ("box", box), ("ridge", ridge)] {
            let sweep = Self.loft([0.1, 0.16, 0.12, 0.2].map { s in shape.map { ModelerXY($0.x * s, $0.y * s) } })
            let match = try Self.match(sweep)
            #expect(match.cornerAll.filter { $0 }.count == shape.count, "\(name)")
            try ModelerBlendTests.expectSound(sweep, "\(name)")
        }
    }

    @Test("A long flat side between rounded corners drawn as points stays flat")
    func flatSideStaysFlat() throws {
        // A rounded box: each corner five points on a quarter round.
        func rounded(_ w: Double, _ r: Double) -> [ModelerXY] {
            [(w - r, w - r, 0.0), (r - w, w - r, 90), (r - w, r - w, 180), (w - r, r - w, 270)].flatMap { cx, cy, from in
                (0...4).map { i in
                    let a = (from + 22.5 * Double(i)) * .pi / 180
                    return ModelerXY(cx + r * cos(a), cy + r * sin(a))
                }
            }
        }
        let match = try Self.match(Self.loft([rounded(0.5, 0.06), rounded(0.6, 0.08), rounded(0.5, 0.06)]))
        #expect(match.cornerAny.allSatisfy { !$0 })
        for p in match.rows[0] { #expect(max(abs(p.x), abs(p.y)) < 0.5 + 1e-3, "\(p) bulges") }
    }

    @Test("Two shapes standing close together change quickly and do not throw the surface out beyond them")
    func closeSectionsDoNotOvershoot() throws {
        let small = ModelerBlendTests.square(0.1), big = ModelerBlendTests.square(0.2)
        let sweep = ModelerSweep(profile: small, path: ModelerBlendTests.straight, blend: ModelerBlend(sections: [
            ModelerBlendSection(profile: small, at: 0.5), ModelerBlendSection(profile: big, at: 0.51), ModelerBlendSection(profile: big, at: 1)]))
        let match = try Self.match(sweep)
        for i in 0...200 { for p in match.shape(at: Double(i) / 200) {
            #expect(max(abs(p.x), abs(p.y)) < 0.215)
            #expect(max(abs(p.x), abs(p.y)) > 0.085)
        } }
    }

    @Test("Sections drawn with curves and the same stretches are matched stretch for stretch, and sound")
    func curvedSections() throws {
        func section(_ t: Double) -> ModelerProfile {
            let w = 0.4 + 0.1 * sin(3 * t), h = 0.2 + 0.1 * t
            return ModelerProfile(outline: ModelerProfileLoop(start: ModelerXY(w, 0), segments: [
                .line(to: ModelerXY(w, h * 0.5)),
                .curve(ModelerXY(w * 0.6, h * (1.1 + 0.3 * t)), ModelerXY(-w * 0.6, h * (1.1 + 0.3 * t)), to: ModelerXY(-w, h * 0.5)),
                .line(to: ModelerXY(-w, 0)),
            ]))
        }
        let sweep = ModelerSweep(profile: section(0), path: ModelerBlendTests.straight, blend: ModelerBlend(sections: (1...8).map {
            ModelerBlendSection(profile: section(Double($0) / 8), at: Double($0) / 8)
        }))
        try ModelerBlendTests.expectSound(sweep, "curved sections")
        let match = try Self.match(sweep)
        #expect(match.cornerAny.filter { $0 }.count == 4)
        #expect(match.cornerAll.filter { $0 }.count == 4)
        let m = try sweep.mesh()
        #expect(Self.worstStep(m, from: (-0.3, -0.45), to: (0.3, -0.45)) < 1)
        #expect(Self.worstStep(m, from: (0.12, -0.02), to: (0.12, -0.98)) < 1)
    }
}
