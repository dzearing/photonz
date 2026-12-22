import Foundation
import Testing
@testable import PhotonzCore

/// Remesh: a whole part made into one closed, evenly meshed sculpt, whatever
/// it was made of (overlapping sculpts, a pushed box, a smooth cage), as a
/// voxel remesh does. Pieces that overlap come out as one surface, the
/// inside parts gone.
struct SculptRemeshTests {

    static func ball(_ x: Double, _ y: Double, _ z: Double, _ r: Double) -> SculptSkeleton {
        SculptSkeleton(balls: [SculptBall(center: Vec3(x, y, z), radius: r, parent: nil)], mirror: false)
    }

    /// A box from the ground up, pushed as a person would.
    static func box(_ w: Double, _ h: Double, _ d: Double, at o: Vec3 = .zero) throws -> ModelerBody {
        var b = ModelerBody()
        let f = try b.draw(.polygon([o, o + Vec3(w, 0, 0), o + Vec3(w, 0, d), o + Vec3(0, 0, d)]), on: .plane(.ground))
        _ = try b.pushPull(f, by: h)
        return b
    }

    @Test("Two overlapping balls remesh to one even piece holding both")
    func twoBallsJoin() throws {
        var body = ModelerBody()
        _ = try body.addSculpt(skeleton: Self.ball(0, 0.2, 0, 0.1), detail: 0.012)
        _ = try body.addSculpt(skeleton: Self.ball(0.12, 0.2, 0, 0.1), detail: 0.012)
        let detail = 0.01
        let id = try body.remesh(detail: detail)
        #expect(body.sculpts?.count == 1)
        let s = try #require(body.sculpts?[id])
        #expect(s.skeleton == nil)
        SculptSkinTests.expectSound(s.mesh, detail: detail, "two balls remeshed")
        #expect(s.mesh.quality.pieces == 1)
        let r = 0.1, d = 0.12
        let lens = Double.pi * (4 * r + d) * pow(2 * r - d, 2) / 12
        let union = 2 * 4.0 / 3 * Double.pi * pow(r, 3) - lens
        #expect(abs(s.mesh.quality.volume - union) / union < 0.03, "volume \(s.mesh.quality.volume) against \(union)")
    }

    @Test("A pushed box turns into a sculpt of the same size")
    func boxBecomesSculpt() throws {
        var body = try Self.box(0.4, 0.3, 0.2)
        let detail = 0.01
        let id = try body.remesh(detail: detail)
        #expect(body.faces.isEmpty, "the box's faces are gone")
        let s = try #require(body.sculpts?[id])
        SculptSkinTests.expectSound(s.mesh, detail: detail, "box remeshed")
        let v = s.mesh.quality.volume
        #expect(abs(v - 0.024) / 0.024 < 0.04, "volume \(v) against 0.024")
        let (lo, hi) = try #require(s.mesh.bounds)
        #expect(abs(Double(hi.x - lo.x) - 0.4) < detail, "width \(hi.x - lo.x)")
        #expect(abs(Double(hi.y - lo.y) - 0.3) < detail, "height \(hi.y - lo.y)")
        #expect(abs(Double(lo.y)) < detail, "it still stands on the ground: \(lo.y)")
    }

    /// How far a box's upright edge strays from straight: the reach of the
    /// sculpt toward the corner, window by window up the edge.
    static func wobble(_ mesh: SculptMesh, toward d: SIMD3<Float>, from: Float, to: Float, detail: Float) -> Float {
        var most: [Int: Float] = [:]
        // Points along every side of a triangle too: that is what is seen.
        for t in mesh.triangles {
            let p = [t.x, t.y, t.z].map { mesh.positions[Int($0)] }
            for (a, b) in [(p[0], p[1]), (p[1], p[2]), (p[2], p[0])] {
                for k in 0...8 {
                    let q = a + (b - a) * Float(k) / 8
                    guard q.y > from, q.y < to else { continue }
                    let w = Int(((q.y - from) / (detail / 2)).rounded(.down))
                    most[w] = max(most[w] ?? -.infinity, (q * d).sum())
                }
            }
        }
        // The last window may be a sliver.
        let reach = most.keys.sorted().dropLast().compactMap { most[$0] }
        return (reach.max() ?? 0) - (reach.min() ?? 0)
    }

    @Test("A box's edges stay straight when it becomes a sculpt")
    func edgesStayStraight() throws {
        var body = try Self.box(0.4, 0.3, 0.2)
        let detail = 0.01
        let id = try body.remesh(detail: detail)
        let mesh = try #require(body.sculpts?[id]).mesh
        let r = Float(0.5).squareRoot()
        for d in [SIMD3<Float>(r, 0, r), SIMD3(-r, 0, r), SIMD3(r, 0, -r)] {
            let off = Self.wobble(mesh, toward: d, from: 0.04, to: 0.26, detail: Float(detail))
            #expect(off < Float(detail) * 0.12, "the edge toward \(d) strays by \(off / Float(detail)) of a triangle")
        }
    }

    @Test("A box and a ball overlapping in one part remesh into one sculpt")
    func hardAndSoftJoin() throws {
        var body = try Self.box(0.2, 0.2, 0.2)
        _ = try body.addSculpt(skeleton: Self.ball(0.1, 0.25, 0.1, 0.09), detail: 0.01)
        let id = try body.remesh(detail: 0.008)
        #expect(body.sculpts?.count == 1)
        let m = try #require(body.sculpts?[id]).mesh
        SculptSkinTests.expectSound(m, detail: 0.008, "box and ball")
        #expect(m.quality.pieces == 1)
        // Nothing of the ball's buried half is left inside the box.
        let inside = m.positions.filter { (p: SIMD3<Float>) -> Bool in
            let lo = SIMD3<Float>(0.02, 0.02, 0.02), hi = SIMD3<Float>(0.18, 0.12, 0.18)
            return all(p .> lo) && all(p .< hi)
        }
        #expect(inside.isEmpty, "\(inside.count) points inside the box")
    }

    @Test("A smooth cage remeshes into a sculpt and keeps its volume")
    func cageBecomesSculpt() throws {
        var body = try Self.box(0.3, 0.3, 0.3)
        let any = try #require(body.faces.keys.min())
        _ = try body.smooth(solidWith: any)
        let before = body.mesh(cageLevel: .render)
        let soup = before.surfaces.flatMap(\.indices)
        var was = 0.0
        for k in stride(from: 0, to: soup.count, by: 3) {
            let a = before.positions[Int(soup[k])], b = before.positions[Int(soup[k + 1])], c = before.positions[Int(soup[k + 2])]
            was += Double(sculptDot(a, sculptCross(b, c))) / 6
        }
        let id = try body.remesh(detail: 0.01)
        let m = try #require(body.sculpts?[id]).mesh
        SculptSkinTests.expectSound(m, detail: 0.01, "cage remeshed")
        #expect(body.cages?.isEmpty != false)
        #expect(abs(m.quality.volume - was) / was < 0.04, "volume \(m.quality.volume) against \(was)")
    }

    @Test("A sculpt with a pulled horn remeshes evenly and can be stroked again")
    func strokedSculptRemeshes() throws {
        var body = ModelerBody()
        let id0 = try body.addSculpt(skeleton: Self.ball(0, 0.2, 0, 0.1), detail: 0.015)
        var s = try #require(body.sculpts?[id0])
        s.mesh = try s.mesh.stroked(SculptStroke(brush: .snakeHook, path: [Vec3(0, 0.3, 0), Vec3(0, 0.45, 0.02)], radius: 0.03,
                                                 symmetry: []), detail: s.detail)
        body.sculpts?[id0] = s
        let id = try body.remesh(detail: nil)
        let m = try #require(body.sculpts?[id]).mesh
        SculptSkinTests.expectSound(m, detail: 0.015, "horned ball remeshed at its own detail")
        let tip = m.positions.map(\.y).max() ?? 0
        #expect(tip > 0.4, "the horn is still there: top \(tip)")
        let again = try m.stroked(SculptStroke(brush: .draw, path: [Vec3(0.1, 0.2, 0)], radius: 0.03), detail: 0.015)
        #expect(again.quality.closed)
    }

    @Test("An open sheet is refused in a sentence")
    func openRefused() throws {
        var body = ModelerBody()
        _ = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1), Vec3(0, 0, 1)]), on: .plane(.ground))
        #expect(throws: SculptError.self) { try body.remesh(detail: 0.05) }
        do {
            _ = try body.remesh(detail: 0.05)
        } catch let e as SculptError {
            #expect(e.description.contains("closed"), "\(e.description)")
        }
    }

    @Test("A remesh too fine for its size is refused, not left running")
    func tooFineRefused() throws {
        var body = try Self.box(2, 2, 2)
        #expect(throws: SculptError.self) { try body.remesh(detail: 0.0005) }
    }

    @Test("model_solid's remesh step makes a part one sculpt and answers for it")
    func agentStep() throws {
        let parsed = try #require(AgentTools.sculptStep(["remesh": .bool(true), "detail": .number(0.01)]))
        guard case .success(let step) = parsed else { Issue.record("not parsed: \(parsed)"); return }
        var body = try Self.box(0.2, 0.2, 0.2)
        _ = try body.run([step])
        #expect(body.sculpts?.count == 1)
        #expect(body.faces.isEmpty)
        let bad = AgentTools.sculptStep(["remesh": .bool(true), "detail": .number(-1)])
        guard case .failure = bad else { Issue.record("a detail below 0 is refused"); return }
    }
}
