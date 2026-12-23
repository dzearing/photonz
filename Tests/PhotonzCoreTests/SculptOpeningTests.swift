import Foundation
import Testing
@testable import PhotonzCore

/// Lids laid over a ball (`SculptOpening.swift`).
@Suite struct SculptOpeningTests {

    /// A ball of flesh, and the eye set in its front.
    static let flesh: SculptMesh = {
        (try? SculptSkeleton(balls: [SculptBall(center: .init(0, 0, 0), radius: 0.1)], mirror: false).skin(detail: 0.006)) ?? SculptMesh()
    }()
    static let eye = SculptBall(center: Vec3(0, 0, 0.075), radius: 0.03)

    /// An almond 36 mm wide and 16 mm high, facing front.
    static func almond(x: Double = 0) -> [Vec3] {
        (0..<24).map { i in
            let a = Double(i) / 24 * 2 * .pi, c = cos(a), s = sin(a)
            return Vec3(x + 0.018 * c, 0.008 * s * (1 - 0.5 * c * c), 0.1)
        }
    }

    static func stroke(_ line: [Vec3], _ ball: SculptBall = eye) -> SculptStroke {
        var s = SculptStroke(brush: .opening, path: line, radius: 0.02, strength: 1, symmetry: [], detail: 0.0012)
        s.shape.ball = ball
        s.shape.size = 0.004
        s.through = Vec3(0, 0, -1)
        return s
    }

    /// How far the skin stands off the ball where it is seen at (x, y).
    private func gap(_ m: SculptMesh, _ x: Float, _ y: Float) throws -> Float {
        let seen = m.positions.filter { $0.z > 0.05 && abs($0.x - x) < 0.0012 && abs($0.y - y) < 0.0012 }
        let p = try #require(seen.max { $0.z < $1.z })
        return sculptLength(p - SIMD3(0, 0, 0.075)) - 0.03
    }

    @Test("the ball shows everywhere inside the line and nowhere outside it")
    func fits() throws {
        let m = try Self.flesh.stroked(Self.stroke(Self.almond()), detail: 0.006)
        #expect(m.quality.closed && m.quality.pieces == 1 && m.quality.smallestAngle >= 14.9)
        for (x, y) in [(0, 0), (0.01, 0), (-0.01, 0), (0.013, 0), (-0.013, 0), (0, 0.0055), (0, -0.0055)] as [(Float, Float)] {
            let off = try gap(m, x, y)
            #expect(off < 0, "skin \(off * 1000) mm over the ball at \(x), \(y)")
        }
        for (x, y) in [(0.021, 0), (-0.021, 0), (0, 0.011), (0, -0.011), (0.012, 0.0105), (-0.012, -0.0105)] as [(Float, Float)] {
            let off = try gap(m, x, y)
            #expect(off > 0.001 && off < 0.0055, "the lid at \(x), \(y) is \(off * 1000) mm")
        }
    }

    @Test("skin further off than the brush reaches is left as it was")
    func leaves() throws {
        let m = try Self.flesh.stroked(Self.stroke(Self.almond()), detail: 0.006)
        #expect(!m.positions.contains { $0.z < 0.04 && abs(sculptLength($0) - 0.1) > 0.002 })
    }

    @Test("its mirror is cut on the other side")
    func mirrors() throws {
        var s = Self.stroke([], SculptBall(center: Vec3(0.045, 0, 0.065), radius: 0.02))
        s.path = Self.almond().map { Vec3($0.x * 0.6 + 0.045, $0.y * 0.6, 0.09) }
        s.radius = 0.014
        s.symmetry = .x
        s.shape.size = 0.003
        let m = try Self.flesh.stroked(s, detail: 0.006)
        #expect(m.quality.closed)
        for side in [Float(1), -1] {
            let inside = m.positions.filter { sculptLength(SIMD3($0.x * side - 0.045, $0.y, 0)) < 0.004 && $0.z > 0.04 }
            #expect(!inside.isEmpty && inside.allSatisfy { sculptLength($0 - SIMD3(0.045 * side, 0, 0.065)) < 0.02 })
        }
    }

    @Test("skin laid after it goes round the opening, not into it")
    func skin() throws {
        var pebbles = SculptStroke(brush: .pebbles, path: [Vec3(-0.02, 0, 0.098), Vec3(0.02, 0, 0.098)], radius: 0.03, strength: 0.6, symmetry: [])
        pebbles.shape.size = 0.004
        let m = try Self.flesh.stroked([Self.stroke(Self.almond()), pebbles], detail: 0.006) { _, e in e }
        #expect(m.quality.closed)
        #expect(try gap(m, 0, 0) < 0)
    }

    @Test("what is masked stays, whatever the lids do")
    func masked() throws {
        let m = try Self.flesh.stroked([SculptStroke(brush: .mask, path: [Vec3(0, 0, 0.1)], radius: 0.12, strength: 1, falloff: .flat, symmetry: []), Self.stroke(Self.almond())], detail: 0.006) { _, e in e }
        #expect(!m.positions.contains { sculptLength($0 - SIMD3(0, 0, 0.1)) < 0.04 && abs(sculptLength($0) - 0.1) > 0.001 })
    }

    @Test("an eye beside the face is found as a ball, each of a mirrored pair its own")
    func finds() throws {
        let pair = try SculptSkeleton(balls: [SculptBall(center: Vec3(0.045, 0.01, 0.065), radius: 0.02)], mirror: true).skin(detail: 0.004)
        let balls = pair.balls.sorted { $0.center.x < $1.center.x }
        try #require(balls.count == 2)
        #expect(abs(balls[1].center.x - 0.045) < 0.001 && abs(balls[0].center.x + 0.045) < 0.001 && abs(balls[1].radius - 0.02) < 0.001)
        let limb = try SculptSkeleton(balls: [SculptBall(center: .init(0, 0, 0), radius: 0.02), SculptBall(center: Vec3(0, 0.06, 0), radius: 0.02, parent: 0)], mirror: false).skin(detail: 0.004)
        #expect(limb.balls.isEmpty)
        var body = ModelerBody()
        body.sculpts = [1: ModelerSculpt(skeleton: nil, detail: 0.006, mesh: Self.flesh), 2: ModelerSculpt(skeleton: nil, detail: 0.004, mesh: pair)]
        // Pressed a little beside the left eye, from the front: that one.
        let hit = body.ball(near: ModelerRay(origin: Vec3(-0.06, 0.01, 1), direction: Vec3(0, 0, -1)), besides: 1)
        #expect((hit?.center.x ?? 0) < -0.04)
        #expect(body.ball(near: ModelerRay(origin: Vec3(0.3, 0.01, 1), direction: Vec3(0, 0, -1)), besides: 1) == nil)
    }

    @Test("a person's stroke: nothing moves until the line is let go, then the lids are cut")
    func byHand() throws {
        let live = SculptLive(Self.flesh, detail: 0.006), line = Self.almond()
        var s = Self.stroke([])
        s.path = []
        func on(_ p: Vec3) -> Vec3 { let l = (p.x * p.x + p.y * p.y).squareRoot(); return Vec3(p.x, p.y, (0.01 - l * l).squareRoot()) }
        try live.begin(s, at: on(line[0]))
        for p in line.dropFirst() { live.move(to: on(p)) }
        #expect(live.mesh == Self.flesh)
        #expect(try live.end())
        #expect(try gap(live.mesh, 0, 0) < 0 && gap(live.mesh, 0, 0.011) > 0.001)
    }

    @Test("with no ball, or a line that goes nowhere round it, it is refused")
    func refuses() {
        var s = Self.stroke(Self.almond())
        s.shape.ball = nil
        #expect(throws: SculptError.self) { try Self.flesh.stroked(s, detail: 0.006) }
        #expect(throws: SculptError.self) { try Self.flesh.stroked(Self.stroke([Vec3(0, 0, 0.1), Vec3(0.01, 0, 0.1)]), detail: 0.006) }
    }
}
