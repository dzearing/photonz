import Foundation
import Testing
@testable import PhotonzCore

/// A skeleton of balls turned into one closed, evenly meshed skin: the first
/// slice of sculpting organic forms. Every skin here is measured the way the
/// task asks: closed, not tangled, no triangle with an angle under 15
/// degrees, edges near the detail size.
struct SculptSkinTests {

    static func ball(_ x: Double, _ y: Double, _ z: Double, _ r: Double, from parent: Int? = nil) -> SculptBall {
        SculptBall(center: Vec3(x, y, z), radius: r, parent: parent)
    }

    /// A small four-legged creature facing +z, standing on the ground, the
    /// middle plane at x = 0: body, neck, head, two legs a side and a tail.
    /// Only the right side's legs are given; mirror makes the left.
    static let creature = SculptSkeleton(balls: [
        ball(0, 0.30, 0.00, 0.11),            // 0 chest
        ball(0, 0.30, -0.18, 0.10, from: 0),  // 1 hips
        ball(0, 0.42, 0.12, 0.06, from: 0),   // 2 neck
        ball(0, 0.50, 0.20, 0.08, from: 2),   // 3 head
        ball(0.07, 0.18, 0.04, 0.04, from: 0),  // 4 front shoulder
        ball(0.08, 0.04, 0.06, 0.03, from: 4),  // 5 front paw
        ball(0.07, 0.18, -0.20, 0.045, from: 1), // 6 back thigh
        ball(0.08, 0.04, -0.18, 0.03, from: 6),  // 7 back paw
        ball(0, 0.36, -0.30, 0.035, from: 1), // 8 tail root
        ball(0, 0.44, -0.40, 0.02, from: 8),  // 9 tail tip
    ], mirror: true)

    static func expectSound(_ m: SculptMesh, detail: Double, _ what: String = "") {
        let q = m.quality
        print("[sculpt] \(what): \(m.triangles.count) triangles, smallest angle \(q.smallestAngle), edges \(q.shortestEdge)...\(q.typicalEdge)...\(q.longestEdge) for detail \(detail), volume \(q.volume), pieces \(q.pieces)")
        #expect(q.openEdges == 0, "\(what): \(q.openEdges) open edges")
        #expect(q.tangledEdges == 0, "\(what): \(q.tangledEdges) tangled edges")
        #expect(q.volume > 0, "\(what): inside out, volume \(q.volume)")
        #expect(q.smallestAngle >= 15, "\(what): smallest angle \(q.smallestAngle) degrees")
        // Evenly meshed: no edge more than twice the detail, none a speck.
        #expect(q.longestEdge <= detail * 2, "\(what): longest edge \(q.longestEdge) for detail \(detail)")
        #expect(q.shortestEdge >= detail * 0.2, "\(what): shortest edge \(q.shortestEdge) for detail \(detail)")
    }

    @Test("One ball skins to a closed, even sphere of its size")
    func oneBall() throws {
        let s = SculptSkeleton(balls: [Self.ball(0, 0.5, 0, 0.2)], mirror: false)
        let detail = 0.03
        let m = try s.skin(detail: detail)
        Self.expectSound(m, detail: detail, "sphere")
        let exact = 4.0 / 3 * Double.pi * 0.008
        #expect(abs(m.quality.volume - exact) / exact < 0.03, "volume \(m.quality.volume) against \(exact)")
        for p in m.positions {
            let r = (Vec3(Double(p.x), Double(p.y), Double(p.z)) - Vec3(0, 0.5, 0)).length
            #expect(abs(r - 0.2) < detail * 0.1, "a point \(r) from the middle")
        }
        #expect(m.quality.pieces == 1)
    }

    @Test("A bent limb of three balls has no pinch where it bends")
    func bentLimb() throws {
        let s = SculptSkeleton(balls: [Self.ball(0, 0, 0, 0.1), Self.ball(0.3, 0, 0, 0.07, from: 0),
                                       Self.ball(0.3, 0.3, 0, 0.05, from: 1)], mirror: false)
        let detail = 0.02
        let m = try s.skin(detail: detail)
        Self.expectSound(m, detail: detail, "limb")
        #expect(m.quality.pieces == 1)
        // The skin passes over every ball: the outermost point of each, away
        // from the limb, lies on it.
        let outer = [Vec3(-0.1, 0, 0), Vec3(0.3, -0.07, 0), Vec3(0.3, 0.35, 0)]
        for o in outer {
            let nearest = m.positions.map { (Vec3(Double($0.x), Double($0.y), Double($0.z)) - o).length }.min() ?? 1
            #expect(nearest < detail, "\(o) is \(nearest) from the skin")
        }
        // The inside of the elbow is filled, not creased: the skin reaches
        // within the blend of the corner between the two segments.
        let corner = Vec3(0.3 - 0.07, 0.07, 0)
        let gap = m.positions.map { (Vec3(Double($0.x), Double($0.y), Double($0.z)) - corner).length }.min() ?? 1
        #expect(gap < 0.03, "the elbow's inside corner is \(gap) from the skin")
    }

    @Test("Mirror doubles every ball off the middle and shares the ones on it")
    func mirrorDoubles() throws {
        let all = try Self.creature.validated().mirroredBalls
        // 10 given, 4 off the middle (the legs), so 14.
        #expect(all.count == 14)
        let off = all.filter { abs($0.center.x) > 1e-9 }
        #expect(off.count == 8)
        for b in off where b.center.x > 0 {
            #expect(off.contains { abs($0.center.x + b.center.x) < 1e-9 && abs($0.center.y - b.center.y) < 1e-9 && abs($0.radius - b.radius) < 1e-12 })
        }
        // A mirrored ball grows from the mirror of its parent, or from the
        // shared one on the middle.
        for (i, b) in all.enumerated() {
            if let p = b.parent { #expect(p < i) }
        }
    }

    @Test("A mirrored creature is one closed, sound, even skin with the same volume each side")
    func creatureSkin() throws {
        let detail = 0.012
        let m = try Self.creature.skin(detail: detail)
        Self.expectSound(m, detail: detail, "creature")
        #expect(m.quality.pieces == 1)
        var left = 0.0, right = 0.0
        for t in m.triangles {
            let a = m.positions[Int(t.x)], b = m.positions[Int(t.y)], c = m.positions[Int(t.z)]
            let bc = SIMD3<Float>(b.y * c.z - b.z * c.y, b.z * c.x - b.x * c.z, b.x * c.y - b.y * c.x)
            let v = Double((a * bc).sum()) / 6
            if (a.x + b.x + c.x) > 0 { right += v } else { left += v }
        }
        // Signed volumes split by side only balance when both sides are alike.
        #expect(abs(left - right) / (left + right) < 0.05, "left \(left) right \(right)")
        // The paws stand on the ground: the lowest point is at their bottoms.
        let lowest = m.positions.map(\.y).min() ?? 1
        #expect(abs(Double(lowest) - 0.01) < detail * 0.5, "lowest point \(lowest)")
    }

    /// What a fresh agent built on 2026-12-21: a 1 cm ball (the nose) at a
    /// detail of 5 mm came out open with a 4 degree corner, because a ball
    /// two cells across meshes into sheets that touch.
    static let agentsFirstCub = SculptSkeleton(balls: [
        ball(0, 0.142, -0.035, 0.074),
        ball(0, 0.145, -0.105, 0.071, from: 0),
        ball(0, 0.155, 0.035, 0.066, from: 0),
        ball(0, 0.226, 0.095, 0.073, from: 2),
        ball(0, 0.208, 0.135, 0.036, from: 3),
        ball(0, 0.205, 0.166, 0.031, from: 4),
        ball(0, 0.216, 0.19, 0.01, from: 5),
        ball(0.04, 0.268, 0.088, 0.018, from: 3),
        ball(0.062, 0.284, 0.085, 0.024, from: 7),
        ball(0, 0.175, -0.155, 0.02, from: 1),
        ball(0, 0.188, -0.18, 0.02, from: 9),
        ball(0.04, 0.12, 0.045, 0.04, from: 2),
        ball(0.054, 0.034, 0.052, 0.033, from: 11),
        ball(0.055, 0.027, 0.074, 0.027, from: 12),
        ball(0.042, 0.11, -0.108, 0.048, from: 1),
        ball(0.056, 0.035, -0.112, 0.034, from: 14),
        ball(0.057, 0.027, -0.088, 0.027, from: 15),
    ], mirror: true)

    @Test("A ball thinner than the detail still skins closed: the detail is made fine enough for it")
    func thinBallStaysClosed() throws {
        let m = try Self.agentsFirstCub.skin(detail: 0.005)
        let q = m.quality
        print("[sculpt] agent's cub: \(m.triangles.count) triangles, smallest angle \(q.smallestAngle), open \(q.openEdges), tangled \(q.tangledEdges)")
        #expect(q.closed, "open \(q.openEdges), tangled \(q.tangledEdges)")
        #expect(q.smallestAngle >= 15)
        #expect(q.pieces == 1)
    }

    @Test("Random skeletons all skin closed, in one piece, with no corner under 15 degrees")
    func randomSkeletons() throws {
        var rng = ComboRandom(seed: 2026_12_21)
        var worst = 180.0
        for run in 0..<8 {
            var balls = [Self.ball(0, 0.3, 0, Double.random(in: 0.06...0.12, using: &rng))]
            let count = Int.random(in: 3...9, using: &rng)
            for _ in 0..<count {
                let p = Int.random(in: 0..<balls.count, using: &rng)
                let from = balls[p]
                let r = max(0.015, from.radius * Double.random(in: 0.4...1.1, using: &rng))
                let dir = Vec3(Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng)).normalized
                let reach = (from.radius + r) * Double.random(in: 0.3...1.6, using: &rng)
                let c = from.center + dir * reach
                balls.append(SculptBall(center: Vec3(abs(c.x), c.y, c.z), radius: r, parent: p))
            }
            let s = SculptSkeleton(balls: balls, mirror: run % 2 == 0)
            let (m, detail) = try s.skinned(detail: (balls.map(\.radius).min() ?? 0.02) / 2.5)
            let q = m.quality
            worst = min(worst, q.smallestAngle)
            #expect(q.closed, "run \(run): open \(q.openEdges), tangled \(q.tangledEdges)")
            #expect(q.smallestAngle >= 15, "run \(run): smallest angle \(q.smallestAngle) at detail \(detail)")
            #expect(q.volume > 0, "run \(run)")
        }
        print("[sculpt] random skeletons: smallest angle \(worst)")
    }

    @Test("Detail sets the triangle count: half the size is about four times the triangles")
    func detailScales() throws {
        let s = SculptSkeleton(balls: [Self.ball(0, 0, 0, 0.2), Self.ball(0.3, 0, 0, 0.12, from: 0)], mirror: false)
        let coarse = try s.skin(detail: 0.04).triangles.count
        let fine = try s.skin(detail: 0.02).triangles.count
        #expect(Double(fine) / Double(coarse) > 3 && Double(fine) / Double(coarse) < 5.5, "\(coarse) then \(fine)")
    }

    @Test("A skeleton that does not make sense is refused in a sentence")
    func refusals() {
        #expect(throws: SculptError.self) { try SculptSkeleton(balls: [], mirror: true).validated() }
        #expect(throws: SculptError.self) { try SculptSkeleton(balls: [Self.ball(0, 0, 0, 0)], mirror: true).validated() }
        #expect(throws: SculptError.self) { try SculptSkeleton(balls: [Self.ball(0, 0, 0, 0.1, from: 1), Self.ball(1, 0, 0, 0.1)], mirror: true).validated() }
        do {
            _ = try SculptSkeleton(balls: [Self.ball(0, 0, 0, 0.1), Self.ball(1, 0, 0, 0.1, from: 4)], mirror: true).validated()
        } catch let e as SculptError {
            #expect(e.description.contains("ball 1"))
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test("The skin's bytes are packed and read back exactly")
    func storedPacked() throws {
        let m = try Self.creature.skin(detail: 0.015)
        let data = try JSONEncoder().encode(m)
        // Floats and indices as packed bytes in base64: 12 bytes a point and
        // 12 a triangle, times 4/3.
        let packed = Double(m.positions.count * 12 + m.triangles.count * 12) * 4 / 3
        #expect(Double(data.count) < packed * 1.05 + 200, "\(data.count) bytes for \(m.triangles.count) triangles")
        let back = try JSONDecoder().decode(SculptMesh.self, from: data)
        #expect(back == m)
        #expect(back.hashValue == m.hashValue)
    }
}

/// A sculpt kept in a model's body, drawn, measured and stored like every
/// other thing in it.
struct SculptBodyTests {

    @Test("A body holds a sculpt: drawn as its own surface, in the volume and bounds, stored and read back")
    func bodyHoldsASculpt() throws {
        var body = ModelerBody()
        let s = SculptSkeleton(balls: [SculptSkinTests.ball(0, 0.2, 0, 0.2)], mirror: false)
        let id = try body.addSculpt(skeleton: s, detail: 0.04)
        let mesh = body.mesh()
        let named = mesh.surfaceNames
        #expect(named.contains("Sculpt\(id)"))
        let exact = 4.0 / 3 * Double.pi * 0.008
        #expect(abs(body.volume() - exact) / exact < 0.04)
        let (lo, hi) = try #require(body.bounds())
        #expect(abs(lo.y - 0) < 0.01 && abs(hi.y - 0.4) < 0.01)
        let back = try #require(ModelerBody(stored: body.stored()))
        #expect(back == body)
        #expect(back.sculpts?[id]?.skeleton == s)
        #expect(!body.isBlank)
    }

    @Test("Reskinning takes the edited skeleton and keeps it")
    func reskin() throws {
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptSkinTests.ball(0, 0, 0, 0.1)], mirror: false), detail: 0.03)
        let before = try #require(body.sculpts?[id]?.mesh.quality.volume)
        let grown = SculptSkeleton(balls: [SculptSkinTests.ball(0, 0, 0, 0.1), SculptSkinTests.ball(0.25, 0, 0, 0.08, from: 0)], mirror: false)
        try body.reskin(id, skeleton: grown, detail: nil)
        #expect(body.sculpts?[id]?.skeleton == grown)
        #expect(try #require(body.sculpts?[id]?.mesh.quality.volume) > before * 1.5)
        #expect(body.sculpts?[id]?.detail == 0.03)
    }

    @Test("A sculpt moves and grows with its body, skeleton and all, and keeps its id beside another body's")
    func movesWithItsBody() throws {
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptSkinTests.ball(0, 0, 0, 0.1)], mirror: false), detail: 0.03)
        try body.moveWhole(.move(Vec3(1, 0, 0)))
        let (lo, hi) = try #require(body.bounds())
        #expect(abs((lo.x + hi.x) / 2 - 1) < 0.005)
        #expect(body.sculpts?[id]?.skeleton?.balls.first?.center == Vec3(1, 0, 0))
        try body.moveWhole(.scale(centre: Vec3(1, 0, 0), factors: Vec3(2, 2, 2)))
        #expect(abs((body.sculpts?[id]?.skeleton?.balls.first?.radius ?? 0) - 0.2) < 1e-9)
        #expect(try #require(body.sculpts?[id]?.mesh.quality.volume) > 0, "a scale keeps it facing out")

        var box = ModelerBody()
        let f = try box.draw(.polygon([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1), Vec3(0, 0, 1)]), on: .plane(.ground))
        _ = try box.pushPull(f, by: 1)
        let both = box.placing(body)
        #expect(both.sculpts?.count == 1)
        #expect(both.sculpts?[id + box.placingShift] == body.sculpts?[id])
        #expect(both.volume() > 1 + 0.03)
    }
}

/// What an agent says to build a skeleton and skin it, and what it is told.
@Suite("Skeletons by model_solid")
struct SculptAgentTests {
    private func steps(_ json: String) throws -> [ModelerStep] {
        let args = try AgentJSON.parse(Data("{\"steps\": \(json)}".utf8))
        switch AgentTools.modelerRequest(try #require(args.objectValue), document: nil) {
        case .success(.modelSolid(_, let call)): return call.steps
        case .success(let other): Issue.record("not a model: \(other)"); return []
        case .failure(let e): throw e
        }
    }

    private func refusal(_ json: String) -> String {
        do {
            var b = ModelerBody()
            _ = try b.run(try steps(json))
        } catch let e as ModelerStepFailure { return e.words } catch let e as AgentToolError { return e.message } catch {
            return "\(error)"
        }
        return ""
    }

    @Test("A skeleton step makes a skinned sculpt the answer describes")
    func skeletonStep() throws {
        var b = ModelerBody()
        let made = try b.run(try steps(#"""
        [{"skeleton": [{"at": [0, 0.3, 0], "radius": 0.1},
                       {"at": [0.1, 0.15, 0], "radius": 0.04, "from": 0},
                       {"at": [0, 0.45, 0.1], "radius": 0.06, "from": 0}],
          "symmetry": "x", "detail": 0.02}]
        """#))
        let id = try #require(made.first)
        #expect(b.sculpts?[id]?.skeleton?.mirror == true)
        let read = ModelerRead(b)
        let s = try #require(read.sculpts?.first)
        #expect(s.id == id)
        #expect(s.balls == 3)
        #expect(s.symmetry)
        #expect(s.closed)
        #expect(s.triangles == b.sculpts?[id]?.mesh.triangles.count)
        #expect(s.smallestAngle >= 15)
        #expect(s.volume > 0)
        // Symmetry: the arm shows on both sides.
        #expect(s.bounds.min[0] < -0.1 && s.bounds.max[0] > 0.1)
    }

    @Test("A skeleton step on a sculpt reskins it with the new balls")
    func reskinStep() throws {
        var b = ModelerBody()
        let first = try b.run(try steps(#"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.1}], "mirror": false, "detail": 0.03}]"#))
        let id = try #require(first.first)
        try b.run(try steps(#"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.1}, {"at": [0, 0.3, 0], "radius": 0.06, "from": 0}], "sculpt": \#(id)}]"#))
        #expect(b.sculpts?.count == 1)
        #expect(b.sculpts?[id]?.skeleton?.balls.count == 2)
        #expect(b.sculpts?[id]?.skeleton?.mirror == false, "an edit keeps the mirror it had")
    }

    @Test("A wrong skeleton step says what is wrong")
    func wrongSteps() {
        #expect(refusal(#"[{"skeleton": []}]"#).contains("ball"))
        #expect(refusal(#"[{"skeleton": [{"at": [0, 0, 0]}]}]"#).contains("radius"))
        #expect(refusal(#"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.1, "from": 3}]}]"#).contains("from"))
        #expect(refusal(#"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.1}], "sculpt": 99}]"#).contains("99"))
    }
}
