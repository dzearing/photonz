import Foundation
import Testing
@testable import PhotonzCore

/// Symmetry is off until it is turned on, belongs to the sculpt, and never
/// moves what is there.
@Suite struct SculptSymmetryTests {

    private func ball(_ x: Double, _ y: Double = 0, _ z: Double = 0, r: Double = 0.1, from: Int? = nil) -> SculptBall {
        SculptBall(center: Vec3(x, y, z), radius: r, parent: from)
    }
    private func body(_ balls: [SculptBall], mirror: Bool? = nil, detail: Double = 0.02) throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.sculpt(.skeleton(balls, mirror: mirror, detail: detail, on: nil))])
        return b
    }
    private func only(_ b: ModelerBody) throws -> ModelerSculpt { try #require(b.sculpts?.values.first) }
    /// How far the furthest point on one side is from having one across.
    private func lopsided(_ m: SculptMesh, _ at: SculptMiddle = .x) -> Double {
        // The surface itself is compared: how far out it is along rays through
        // the middle and through what is across.
        var most = 0.0
        guard let (lo, hi) = m.bounds else { return .infinity }
        let c = at.onto((lo + hi) * 0.5), far = (hi - lo).length * 2
        for i in 0..<24 {
            for k in 1..<12 {
                // No ray runs exactly along an edge, of the seam or of the
                // grid a ball is skinned on, where rounding may miss it.
                let a = (Double(i) + 0.3) / 24 * 2 * .pi, t = (Double(k) + 0.2) / 12 * .pi
                let d = Vec3(sin(t) * cos(a), cos(t), sin(t) * sin(a)), e = at.flipped(d)
                let p = m.hit(ModelerRay(origin: c + d * far, direction: d * -1)), q = m.hit(ModelerRay(origin: c + e * far, direction: e * -1))
                guard let p, let q else {
                    if (p == nil) != (q == nil) { most = .infinity }
                    continue
                }
                most = max(most, abs(p.distance - q.distance))
            }
        }
        return most
    }
    /// The same balls whatever their order: places and sizes, and those of
    /// what each grows from.
    private func places(_ s: SculptSkeleton) -> [String] {
        let all = s.mirroredBalls
        func name(_ b: SculptBall) -> String { String(format: "%.5f %.5f %.5f %.5f", b.center.x + 0.0, b.center.y, b.center.z, b.radius).replacingOccurrences(of: "-0.00000", with: "0.00000") }
        return all.map { name($0) + " < " + ($0.parent.map { name(all[$0]) } ?? "") }.sorted()
    }

    // MARK: Off until asked for

    @Test("A new sculpt has no symmetry, by balls, by an agent, or made of something hard")
    func offAtFirst() throws {
        #expect(try !only(body([ball(0)])).isSymmetric)
        var b = ModelerBody()
        try b.run(AgentModelerTests.call(#"{"steps": [{"skeleton": [{"at": [0.2, 0, 0], "radius": 0.1}], "detail": 0.02}]}"#).steps)
        #expect(try !only(b).isSymmetric)
        #expect(try only(b).mesh.pieces == 1)
        var hard = ModelerBody()
        try hard.run(AgentModelerTests.call(#"{"steps": [{"draw": "rectangle", "on": "ground", "center": [0, 0, 0], "width": 1, "height": 1}, {"pushPull": "last", "distance": 1}, {"remesh": true, "detail": 0.1}]}"#).steps)
        #expect(try !only(hard).isSymmetric)
    }

    @Test("One stroke changes one side, by hand and by an agent; with symmetry on, both")
    func oneSide() throws {
        let desk = { var d = SculptDesk(); d.take(.clayLayers); return d }()
        for on in [false, true] {
            var b = try body([ball(0, r: 0.5)], detail: 0.04)
            if on { try b.run([.sculpt(.symmetry(true, on: .last))]) }
            let was = try only(b).mesh
            var agent = b
            var stroke = try #require(desk.stroke(metresPerPoint: 0.004, detail: 0.04, across: on ? only(b).ownMiddle : nil))
            stroke.path = [Vec3(0.35, 0.1, 0.34), Vec3(0.35, -0.1, 0.34)]
            try b.run([.sculpt(.stroke(stroke, on: .last))])
            try agent.run(AgentModelerTests.call(#"{"steps": [{"stroke": "clayLayers", "path": [[0.35, 0.1, 0.34], [0.35, -0.1, 0.34]], "radius": 0.12}]}"#).steps)
            for made in [try only(b).mesh, try only(agent).mesh] {
                let left = made.positions.filter { $0.x < -0.05 }.map { sculptLength($0) }.max() ?? 0
                let right = made.positions.filter { $0.x > 0.05 }.map { sculptLength($0) }.max() ?? 0
                #expect(right > 0.515)
                #expect(on ? left > 0.515 : left < 0.502, "left \(left)")
                if !on { #expect(Set(was.positions.filter { $0.x < -0.2 }).isSubset(of: Set(made.positions))) }
            }
        }
    }

    // MARK: Turning it on and off

    @Test("Turning it on or off moves nothing, brushed or not, lopsided or not")
    func movesNothing() throws {
        let lopsided = [ball(0, r: 0.3), ball(0.5, 0.1, from: 0), ball(-0.4, -0.2, from: 0), ball(0.7, 0.1, from: 1)]
        for brushed in [false, true] {
            var b = try body(lopsided)
            if brushed { try b.run([.sculpt(.stroke(SculptStroke(brush: .draw, path: [Vec3(0.1, 0.28, 0)], radius: 0.05, symmetry: []), on: .last))]) }
            let was = try only(b)
            try b.run([.sculpt(.symmetry(true, on: .last))])
            #expect(try only(b).isSymmetric)
            #expect(try only(b).mesh == was.mesh)
            if !brushed { #expect(try places(#require(only(b).skeleton)) == places(#require(was.skeleton))) }
            try b.run([.sculpt(.symmetry(false, on: .last))])
            #expect(try !only(b).isSymmetric)
            #expect(try only(b).mesh == was.mesh)
        }
    }

    @Test("Turned off, the copies are balls of their own; turned on again they are pairs, and one that has moved stands alone")
    func copiesBecomeBalls() throws {
        let half = [ball(0, r: 0.3), ball(0.4, 0.1, from: 0), ball(0.6, 0.1, from: 1), ball(0, 0.5, from: 0)]
        let both = SculptSkeleton(balls: half, mirror: true)
        let (off, _) = both.symmetric(false)
        #expect(off.balls.count == 6)
        #expect(!off.mirror)
        #expect(places(off) == places(both))
        let (on, now) = off.symmetric(true)
        #expect(on.balls == half)
        #expect(now == [0, 1, 2, 3, 1, 2])
        // The far hand moved: its arm is still a pair.
        var moved = off
        moved.balls[5].center.y = 0.4
        let one = moved.symmetric(true).skeleton
        #expect(places(one) == places(moved))
        #expect(one.balls.contains { $0.alone == true })
        _ = try one.validated()
    }

    @Test("Any balls at all are the same balls after on and off", arguments: 0..<40)
    func anyBalls(_ seed: Int) throws {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1
        func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 1_000) / 1_000
        }
        var s = SculptSkeleton(balls: [ball(0, r: 0.3)], mirror: seed % 2 == 0)
        for i in 1..<12 {
            let from = Int(next() * Double(i))
            var x = (next() * 2 - 1).rounded(toPlaces: 1)
            // Many exactly across from one before.
            if next() < 0.4 { x = -s.balls[from].center.x }
            s.balls.append(ball(x, next() < 0.4 ? s.balls[from].center.y : next(), r: next() < 0.7 ? 0.1 : 0.2, from: from))
        }
        var t = s
        for on in [true, false, true, false] {
            t = t.symmetric(on).skeleton
            #expect(places(t) == places(s))
            _ = try t.validated()
        }
    }

    @Test("What is drawn once it is on grows on both sides; from a ball that stands alone, on its own")
    func growing() throws {
        let eye = SculptSketch.Eye(forward: Vec3(0, 0, -1), metresPerPoint: 0.001)
        func ray(_ x: Double, _ y: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, y, 5), direction: Vec3(0, 0, -1)) }
        func drag(_ s: inout SculptSketch, _ a: (Double, Double), _ b: (Double, Double)) throws {
            let hit = try #require(s.hit(ray(a.0, a.1), eye: eye))
            s.press(hit, ray: ray(a.0, a.1), eye: eye)
            s.move(ray(b.0, b.1))
            _ = s.release()
        }
        // The first ball a hair off the middle, as a hand puts it.
        var s = SculptSketch(SculptSkeleton(balls: [ball(0.01, r: 0.3), ball(0.6, r: 0.1, from: 0)]))
        s.setSymmetry(true)
        #expect(s.skeleton.mirroredBalls.count == 2)
        try drag(&s, (0.01, 0.1), (0.4, 0.5))
        #expect(s.skeleton.mirroredBalls.count == 4)
        try drag(&s, (0.6, 0), (0.9, 0))
        #expect(s.skeleton.mirroredBalls.count == 5)
        // The copy is taken hold of as itself; there is none of the lone arm.
        #expect(s.hit(ray(-0.4, 0.5), eye: eye)?.flipped == true)
        #expect(s.hit(ray(-0.9, 0), eye: eye) == nil)
    }

    // MARK: Whose it is

    @Test("One sculpt's symmetry is its own, stored with it, and goes on through a remesh and a move")
    func itsOwn() throws {
        var b = try body([ball(0, r: 0.3)])
        try b.run([.sculpt(.skeleton([ball(2, r: 0.3)], mirror: nil, detail: 0.03, on: nil))])
        let ids = try #require(b.sculpts?.keys.sorted())
        try b.run([.sculpt(.symmetry(true, on: .id(ids[1])))])
        #expect(b.sculpts?[ids[0]]?.isSymmetric == false)
        #expect(b.sculpts?[ids[1]]?.isSymmetric == true)
        // About itself, not about the model's middle.
        #expect(b.sculpts?[ids[1]]?.ownMiddle == SculptMiddle(x: 2))
        let back = try #require(ModelerBody(stored: b.stored()))
        #expect(back.sculpts?[ids[1]]?.isSymmetric == true)
        #expect(back.sculpts?[ids[1]]?.ownMiddle == SculptMiddle(x: 2))
        #expect(back.sculpts?[ids[0]]?.isSymmetric == false)
        let one = try #require(b.sculpts?[ids[1]]).moved(.move(Vec3(-1.5, 3, 0)))
        #expect(abs(one.ownMiddle.offset - 0.5) < 1e-9)
        var made = try body([ball(0, r: 0.3)])
        try made.run([.sculpt(.symmetry(true, on: .last)), .sculpt(.remesh(detail: 0.04))])
        #expect(try only(made).isSymmetric)
    }

    @Test("Moved and turned, a stroke on one side is still laid on the other")
    func movedWithIt() throws {
        for motions: [ModelerMotion] in [[.move(Vec3(1.7, 0.2, 0))], [.rotate(centre: Vec3(0.3, 0, 0), axis: Vec3(0, 1, 0), degrees: 35)],
                                         [.rotate(centre: .zero, axis: Vec3(0.3, 0.2, 1).normalized, degrees: -70), .move(Vec3(0, 1, 2))]] {
            var b = try body([ball(0, r: 0.5)], detail: 0.04)
            try b.run([.sculpt(.symmetry(true, on: .last))])
            var place = Vec3(0.35, 0, 0.35)
            for m in motions {
                b.sculpts = b.sculpts?.mapValues { $0.moved(m) }
                place = m.apply(place)
            }
            let s = try only(b)
            try b.run(AgentModelerTests.call(#"{"steps": [{"stroke": "clayLayers", "path": [[\#(place.x), \#(place.y), \#(place.z)]], "radius": 0.15, "strength": 1}]}"#).steps)
            let made = try only(b).mesh
            #expect(made.volume > s.mesh.volume * 1.001)
            #expect(lopsided(made, s.ownMiddle) < 0.02, "\(motions): \(lopsided(made, s.ownMiddle))")
        }
    }

    @Test("A sculpt saved before this opens as it was, its balls still paired")
    func savedBefore() throws {
        var b = try body([ball(0, r: 0.3), ball(0.4, 0.1, from: 0)], mirror: true)
        var text = try #require(String(data: try JSONEncoder().encode(only(b)), encoding: .utf8))
        // As it was written then: nothing of its own but the skeleton's.
        #expect(!text.contains("symmetry") && !text.contains("middle") && !text.contains("alone"))
        let was = try JSONDecoder().decode(ModelerSculpt.self, from: Data(text.utf8))
        #expect(was.isSymmetric)
        #expect(was.ownMiddle == .x)
        #expect(was.skeleton?.mirroredBalls.count == 3)
        #expect(try was.mesh == only(b).mesh)
        try b.run([.sculpt(.symmetry(false, on: .last))])
        text = String(data: try JSONEncoder().encode(only(b)), encoding: .utf8) ?? ""
        #expect(try JSONDecoder().decode(ModelerSculpt.self, from: Data(text.utf8)).skeleton?.balls.count == 3)
    }

    // MARK: Copying a side

    @Test("A side copied: the kept one untouched, the other its reflection, closed", arguments: [true, false])
    func copySide(right: Bool) throws {
        var b = try body([ball(0, r: 0.5)], detail: 0.05)
        try b.run([.sculpt(.stroke(SculptStroke(brush: .clayLayers, path: [Vec3(0.3, 0.1, 0.4), Vec3(0.4, -0.2, 0.2)], radius: 0.15, strength: 1, symmetry: []), on: .last)),
                   .sculpt(.stroke(SculptStroke(brush: .crease, path: [Vec3(-0.3, 0.2, 0.35), Vec3(-0.4, -0.2, 0.2)], radius: 0.08, strength: 1, symmetry: []), on: .last))])
        let was = try only(b)
        #expect(lopsided(was.mesh) > 0.02)
        try b.run([.sculpt(.copySide(right: right, on: .last))])
        let made = try only(b)
        #expect(made.mesh.quality.closed)
        #expect(made.mesh.pieces == 1)
        #expect(lopsided(made.mesh) < 1e-4, "\(lopsided(made.mesh))")
        #expect(!made.isSymmetric)
        let turn: Float = right ? 1 : -1
        let kept = Set(was.mesh.positions.filter { $0.x * turn > 0.06 })
        #expect(kept.isSubset(of: Set(made.mesh.positions)))
        #expect(made.mesh.volume > 0)
        #expect(made.strokes == 3)
    }

    @Test("Balls copied across: a trunk a little off goes on the middle, limbs on the far side go, and none is lost under another")
    func copyBalls() throws {
        let s = SculptSkeleton(balls: [ball(0.02, r: 0.3), ball(-0.5, 0.2, from: 0), ball(0.5, from: 0), ball(0.8, from: 2), ball(-0.9, 0.3, from: 1)])
        let r = try s.copied(right: true)
        #expect(!r.mirror)
        #expect(r.balls.count == 5)
        #expect(r.balls[0].center.x == 0)
        #expect(places(r) == places(SculptSkeleton(balls: [ball(0, r: 0.3), ball(0.5, from: 0), ball(0.8, from: 1)], mirror: true)))
        var on = s.symmetric(true).skeleton
        on = try on.copied(right: false)
        #expect(on.mirror)
        #expect(on.balls.allSatisfy { $0.alone == nil })
        #expect(on.mirroredBalls.count == 5)
        #expect(throws: SculptError.self) { try SculptSkeleton(balls: [self.ball(1)]).copied(right: false) }
        // Unbrushed, the skin follows the balls.
        var b = try body(s.balls)
        try b.run([.sculpt(.copySide(right: true, on: .last))])
        #expect(try only(b).mesh.quality.closed)
        #expect(try lopsided(only(b).mesh) < 0.01)
        #expect(try only(b).strokes == nil)
    }

    @Test("A sculpt that is cut, masked and full of horns copies across closed")
    func copyWorked() throws {
        var b = try body([ball(0, r: 0.5), ball(0.3, 0.6, from: 0), ball(-0.5, 0.4, r: 0.2, from: 0)], detail: 0.04)
        try b.run(AgentModelerTests.call(#"""
            {"steps": [{"stroke": "horn", "path": [[0.05, 0.45, 0.2], [0.1, 0.8, 0.5], [0, 1.0, 0.8]], "radius": 0.08},
                       {"stroke": "mask", "path": [[0.3, 0, 0.4], [-0.1, 0.1, 0.48]], "radius": 0.1, "strength": 1},
                       {"slice": [[-1, -0.3, 0], [1, -0.2, 0]], "away": [0, -1, 0]}]}
            """#).steps)
        for right in [true, false] {
            var one = b
            try one.run([.sculpt(.copySide(right: right, on: .last))])
            let m = try only(one).mesh
            #expect(m.quality.closed)
            #expect(m.mask?.count == m.positions.count)
            #expect(lopsided(m) < 1e-3)
        }
    }

    // MARK: Agents

    @Test("An agent turns it on, reads it back, and copies a side; a wrong word is refused")
    func agent() throws {
        var b = ModelerBody()
        try b.run(AgentModelerTests.call(#"{"steps": [{"skeleton": [{"at": [0, 0, 0], "radius": 0.2}, {"at": [0.4, 0, 0], "radius": 0.1, "from": 0}], "symmetry": "x", "detail": 0.03}]}"#).steps)
        #expect(try only(b).isSymmetric)
        #expect(try only(b).skeleton?.mirroredBalls.count == 3)
        #expect(ModelerRead.sculpts(b)?.first?.symmetry == true)
        try b.run(AgentModelerTests.call(#"{"steps": [{"symmetry": "none"}]}"#).steps)
        #expect(try only(b).skeleton?.balls.count == 3)
        #expect(ModelerRead.sculpts(b)?.first?.symmetry == false)
        try b.run(AgentModelerTests.call(#"{"steps": [{"copySide": "right"}]}"#).steps)
        #expect(throws: (any Error).self) { try AgentModelerTests.call(#"{"steps": [{"copySide": "up"}]}"#) }
        #expect(throws: (any Error).self) { try AgentModelerTests.call(#"{"steps": [{"symmetry": "y"}]}"#) }
    }

    @Test("A part put on stands across the sculpt's middle, wherever that is")
    func insertAcross() {
        let at = SculptMiddle(normal: Vec3(1, 0, 0.4).normalized, offset: 0.7)
        let one = SculptInsert(at: Vec3(1.2, 0.5, 0.3), normal: Vec3(0.6, 0.2, 0.7).normalized, width: 0.2, turn: 25)
        let sides = one.sides(across: at)
        #expect(sides.count == 2)
        func run(_ s: SculptInsert, _ p: Vec3, _ reflected: Bool) -> Vec3 {
            s.motions(low: Vec3(-0.1, 0, -0.1), high: Vec3(0.1, 0.3, 0.1), reflected: reflected).reduce(p) { $1.apply($0) }
        }
        // Reflected first, it is the first one's reflection point for point.
        for p in [Vec3(0.1, 0, 0), Vec3(0.03, 0.3, -0.1), Vec3(-0.05, 0.1, 0.08)] {
            #expect((run(sides[1], Vec3(-p.x, p.y, p.z), true) - at.over(run(one, p, false))).length < 1e-9)
        }
        // Alike on its own two sides, it need not be.
        #expect((run(sides[1], Vec3(0, 0.3, 0.1), false) - at.over(run(one, Vec3(0, 0.3, 0.1), false))).length < 1e-9)
    }

    // MARK: Pulled to the middle

    /// How many of many rays through the sculpt meet it out of turn: from
    /// outside, a surface that is right side out is gone into, then out of,
    /// then into. One whose sides have passed through each other is not.
    static func insideOut(_ m: SculptMesh) -> Double {
        guard let (lo, hi) = m.bounds else { return 1 }
        let c = (lo + hi) * 0.5, far = (hi - lo).length, n = 48
        var wrong = 0, met = 0
        let found = sculptMap(3 * n * n, least: 16) { k -> Int in
            // From the front, from above and from a corner; never along an edge.
            let way = [Vec3(0.013, 0.021, -1), Vec3(0.017, -1, 0.011), Vec3(-0.6, -0.5, -0.7)][k / (n * n)].normalized
            let u = way.cross(Vec3(0.3, 0.9, 0.2)).normalized, v = way.cross(u)
            let x = (Double(k % n) + 0.37) / Double(n) - 0.5, y = (Double(k / n % n) + 0.41) / Double(n) - 0.5
            let o = c + u * (x * far) + v * (y * far) - way * far
            let from = SIMD3(Float(o.x), Float(o.y), Float(o.z)), d = SIMD3(Float(way.x), Float(way.y), Float(way.z))
            var hits: [(Float, Bool)] = []
            for t in m.triangles {
                let a = m.positions[Int(t.x)], e1 = m.positions[Int(t.y)] - a, e2 = m.positions[Int(t.z)] - a
                let p = sculptCross(d, e2), det = sculptDot(e1, p)
                guard abs(det) > 1e-14 else { continue }
                let s = from - a, b = sculptDot(s, p) / det
                guard b >= 0, b <= 1 else { continue }
                let q = sculptCross(s, e1), g = sculptDot(d, q) / det
                guard g >= 0, b + g <= 1 else { continue }
                hits.append((sculptDot(e2, q) / det, det > 0))
            }
            guard !hits.isEmpty else { return 0 }
            hits.sort { $0.0 < $1.0 }
            return hits.enumerated().allSatisfy { $0.element.1 == ($0.offset % 2 == 0) } ? 1 : 2
        }
        for f in found where f > 0 { (met, wrong) = (met + 1, wrong + (f == 2 ? 1 : 0)) }
        return Double(wrong) / Double(max(met, 1))
    }

    /// The furthest any point is from having one across. Rays past the lip of
    /// an overhang would jump; this does not.
    static func unpaired(_ m: SculptMesh) -> Double {
        let points = m.positions
        return Double(sculptMap(points.count) { i -> Float in
            let q = points[i] * SIMD3(-1, 1, 1)
            return points.reduce(Float.infinity) { min($0, sculptDot($1 - q, $1 - q)) }.squareRoot()
        }.max() ?? 0)
    }

    static let ground = try? SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.5, parent: nil)]).skin(detail: 0.03)

    /// Pulls that go to the middle, past it, along it and away from it.
    static let pulls: [(String, Vec3, Vec3)] = [
        ("past it", Vec3(-0.15, 0, 0.476), Vec3(0.3, 0, 0)), ("a little past it", Vec3(0.12, -0.1, 0.475), Vec3(-0.2, 0, 0)),
        ("far past it", Vec3(0.25, 0.1, 0.42), Vec3(-0.6, 0, 0)), ("past it and out", Vec3(-0.15, 0, 0.476), Vec3(0.3, 0.1, 0.2)),
        ("away from it", Vec3(0.05, 0, 0.497), Vec3(0.3, 0, 0)), ("up from the line", Vec3(0, 0.5, 0), Vec3(0, 0.25, 0)),
        ("aside from the line", Vec3(0, 0.1, 0.489), Vec3(0.25, 0, 0)),
    ]

    @Test("A pull across the middle stops there, the surface right side out and both sides alike", arguments: [SculptBrush.grab, .grabConnected, .snakeHook], 0..<7)
    func pullsMeet(_ brush: SculptBrush, _ which: Int) throws {
        let ground = try #require(Self.ground), (name, from, by) = Self.pulls[which]
        for on in [false, true] {
            let live = SculptLive(ground, detail: 0.03)
            var stroke = SculptStroke(brush: brush, path: [], radius: 0.22, strength: 1, symmetry: on ? .x : [])
            stroke.detail = 0.022
            try live.begin(stroke, at: from)
            for k in 1...20 { live.move(to: from + by * (Double(k) / 20)) }
            _ = try live.end()
            let m = live.mesh, wrong = Self.insideOut(m)
            print("[meet] \(brush.rawValue) \(name) symmetry \(on): inside out \(wrong), unpaired \(on ? Self.unpaired(m) : 0), smallest angle \(m.quality.smallestAngle)")
            guard on else { continue }
            #expect(wrong < 0.002)
            #expect(m.quality.openEdges == 0 && m.quality.tangledEdges == 0)
            // Two triangulations of one shape are half an edge apart.
            #expect(Self.unpaired(m) < 0.022)
        }
    }

    @Test("Any pull no longer than the brush is wide leaves a turned sculpt, or one alike two ways, right side out", arguments: 0..<24)
    func anyPull(_ seed: Int) throws {
        let ground = try #require(Self.ground)
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 7
        func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 1_000) / 500 - 1
        }
        var stroke = SculptStroke(brush: [.grab, .grabConnected, .snakeHook][seed % 3], path: [], radius: 0.22, strength: 1, symmetry: seed % 2 == 0 ? .x : [.x, .y])
        stroke.detail = 0.022
        if seed % 4 == 0 { stroke.middle = SculptMiddle(normal: Vec3(1, 0.4, -0.3).normalized, offset: 0.02) }
        let live = SculptLive(ground, detail: 0.03)
        // Near the middle, on the front.
        let from = Vec3(next() * 0.2, next() * 0.2, 1).normalized * 0.5, by = Vec3(next(), next(), next() * 0.5).normalized * (0.22 + 0.11 * next())
        try live.begin(stroke, at: from)
        for k in 1...12 { live.move(to: from + by * (Double(k) / 12)) }
        // And half the way back.
        for k in 1...6 { live.move(to: from + by * (1 - Double(k) / 12)) }
        _ = try live.end()
        let m = live.mesh, wrong = Self.insideOut(m)
        #expect(wrong < 0.002, "\(stroke.brush.rawValue) from \(from) by \(by): \(wrong)")
        #expect(m.quality.openEdges == 0 && m.quality.tangledEdges == 0 && m.quality.pieces == 1)
    }

}

private extension Double {
    func rounded(toPlaces n: Int) -> Double { let k = pow(10, Double(n)); return (self * k).rounded() / k }
}
