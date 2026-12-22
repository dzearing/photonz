import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Slicing: a line, a curve or a lasso drawn over a sculpt takes away
/// everything on one side, and the cut face is closed with even triangles.
struct SculptSliceTests {

    static let ball = SculptBrushMarksTests.ball

    static func sound(_ m: SculptMesh, _ what: String, corner: Double = 15, _ at: SourceLocation = #_sourceLocation) {
        let q = m.quality
        #expect(q.closed && q.smallestAngle >= corner, "\(what): closed \(q.closed), smallest corner \(q.smallestAngle)", sourceLocation: at)
    }

    /// Looking along -z, as from the front.
    static func cut(_ path: [Vec3], closed: Bool = false, away: Vec3? = nil, invert: Bool = false) -> SculptCut {
        SculptCut(path: path, through: Vec3(0, 0, -1), closed: closed, away: away, invert: invert)
    }

    @Test("A line takes one side of a ball away and leaves a flat face of even triangles")
    func line() throws {
        let m = try Self.ball.sliced(Self.cut([Vec3(-0.02, 0.03, 0), Vec3(0.02, 0.03, 0)], away: Vec3(0, 0.1, 0)), detail: 0.008)
        Self.sound(m, "line")
        let top = m.positions.map(\.y).max() ?? 0
        #expect(abs(top - 0.03) < 1e-5, "cut at \(top)")
        // A cap 0.07 tall is gone from a ball of 0.1.
        let gone = Double.pi * 0.07 * 0.07 * (0.3 - 0.07) / 3, whole = Self.ball.quality.volume
        #expect(abs(whole - m.quality.volume - gone) < whole * 0.01)
        // The face is flat and has points inside it, a detail or so apart.
        let face = m.positions.filter { abs($0.y - 0.03) < 1e-5 }
        #expect(face.count > 250, "\(face.count) points on the face")
        // Away from the cut nothing moved.
        let was = Set(Self.ball.positions.filter { $0.y < 0.01 })
        #expect(was.isSubset(of: Set(m.positions)))
        #expect(q(m).longestEdge < 0.016)
    }

    private func q(_ m: SculptMesh) -> SculptMesh.Quality { m.quality }

    @Test("Lines at any angle cut cleanly", arguments: 0..<12)
    func angles(_ k: Int) throws {
        let a = Double(k) * 0.53 + 0.1, off = Double(k % 5) * 0.017 - 0.03
        let way = Vec3(cos(a), sin(a), 0), side = Vec3(-sin(a), cos(a), 0)
        let m = try Self.ball.sliced(Self.cut([side * off, side * off + way * 0.01], away: side), detail: 0.008)
        Self.sound(m, "angle \(k)")
        for p in m.positions { #expect(Double(p.x) * side.x + Double(p.y) * side.y < off + 1e-5) }
    }

    @Test("A curve cuts along itself and runs on straight past its ends")
    func curve() throws {
        let path = (0...20).map { i -> Vec3 in
            let x = Double(i) / 20 * 0.1 - 0.05
            return Vec3(x, 0.02 + 0.02 * cos(x / 0.05 * .pi / 2), 0)
        }
        let m = try Self.ball.sliced(Self.cut(path, away: Vec3(0, 0.2, 0)), detail: 0.008)
        Self.sound(m, "curve")
        let middle = m.positions.filter { abs($0.x) < 0.006 }.map(\.y).max() ?? 0
        #expect(abs(middle - 0.04) < 0.001, "\(middle) at the middle")
        #expect((m.positions.filter { $0.x > 0.07 }.map(\.y).max() ?? 0) < 0.01)
    }

    @Test("A lasso over the edge bites a piece out")
    func lassoBite() throws {
        let loop = (0..<24).map { i -> Vec3 in
            let a = Double(i) / 24 * 2 * .pi
            return Vec3(0.1 + 0.05 * cos(a), 0.05 * sin(a), 0)
        }
        let m = try Self.ball.sliced(Self.cut(loop, closed: true), detail: 0.008)
        Self.sound(m, "bite")
        for p in m.positions { #expect(hypot(Double(p.x) - 0.1, Double(p.y)) > 0.0493) }
        #expect(m.quality.volume < Self.ball.quality.volume * 0.93)
    }

    @Test("A lasso inside the outline drills a hole right through")
    func lassoHole() throws {
        let loop = (0..<24).map { i -> Vec3 in
            let a = Double(i) / 24 * 2 * .pi
            return Vec3(0.02 + 0.03 * cos(a), 0.03 * sin(a), 0)
        }
        let m = try Self.ball.sliced(Self.cut(loop, closed: true), detail: 0.008)
        Self.sound(m, "hole")
        #expect(m.hit(ModelerRay(origin: Vec3(0.02, 0, 1), direction: Vec3(0, 0, -1))) == nil)
        // One handle: points - edges + faces is 0.
        #expect(m.positions.count - m.triangles.count / 2 == 0)
        // Option keeps the plug instead.
        let plug = try Self.ball.sliced(Self.cut(loop, closed: true, invert: true), detail: 0.008)
        Self.sound(plug, "plug")
        #expect(abs(m.quality.volume + plug.quality.volume - Self.ball.quality.volume) < Self.ball.quality.volume * 0.01)
    }

    @Test("A lasso that overshoots its start loses the tail, not the cut")
    func overshotLasso() throws {
        let ring = (0..<20).map { i -> Vec3 in
            let a = Double(i) / 20 * 2 * .pi
            return Vec3(0.03 * cos(a), 0.03 * sin(a), 0)
        }
        let tail = ring + [Vec3(0.032, 0.006, 0), Vec3(0.02, 0.014, 0)]
        let plain = try Self.ball.sliced(Self.cut(ring, closed: true), detail: 0.008)
        let tailed = try Self.ball.sliced(Self.cut(tail, closed: true), detail: 0.008)
        Self.sound(tailed, "overshot")
        #expect(abs(plain.quality.volume - tailed.quality.volume) < Self.ball.quality.volume * 0.01)
    }

    @Test("A deep hook with its ends drawn in cuts the notch it was drawn as")
    func hook() throws {
        // Down, round and up again, the ends leaning in, over the top edge.
        let u = [Vec3(-0.025, 0.12, 0), Vec3(-0.03, 0.08, 0), Vec3(-0.02, 0.05, 0), Vec3(0, 0.04, 0), Vec3(0.02, 0.05, 0), Vec3(0.03, 0.08, 0), Vec3(0.025, 0.12, 0)]
        let m = try Self.ball.sliced(Self.cut(u), detail: 0.008)
        Self.sound(m, "hook")
        let (lo, hi) = try #require(m.bounds)
        // The notch goes, the sides stay.
        #expect(m.hit(ModelerRay(origin: Vec3(0, 0.07, 1), direction: Vec3(0, 0, -1))) == nil)
        #expect(lo.x < -0.095 && hi.x > 0.095 && lo.y < -0.095)
        #expect(m.quality.volume < Self.ball.quality.volume * 0.95)
    }

    @Test("A hard part made a sculpt takes a mask, Extract and a slice, each closed")
    func onHardParts() throws {
        var b = ModelerBody()
        try b.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil), .pushPull(.last, by: 0.5, newFace: false),
                   .sculpt(.remesh(detail: 0.04)),
                   .sculpt(.stroke(SculptStroke(brush: .mask, path: [Vec3(0, 0.5, 0)], radius: 0.3, strength: 1, symmetry: []), on: .last)),
                   .sculpt(.extract(thickness: 0.08, name: "Lid", on: .last))])
        let lid = b.takeExtracted()
        #expect(lid.map(\.name) == ["Lid"])
        let shell = try #require(lid.first?.body.sculpts?.values.first)
        Self.sound(shell.mesh, "lid")
        // Through the middle, as seen from the front: a flat side to a half.
        try b.run([.sculpt(.slice(SculptCut(path: [Vec3(0, -1, 0), Vec3(0, 1, 0)], through: Vec3(0, 0, -1), away: Vec3(1, 0, 0)), mirror: false, on: .last))])
        let half = try #require(b.sculpts?.values.first)
        Self.sound(half.mesh, "half a box")
        #expect(abs(half.mesh.quality.volume - 0.25) < 0.01)
    }

    @Test("The mirror cuts the other side the same, and a cut across the middle once")
    func mirrored() throws {
        let slant = Self.cut([Vec3(0.05, 0.1, 0), Vec3(0.1, 0.03, 0)], away: Vec3(0.2, 0.2, 0))
        let m = try Self.ball.sliced(slant, detail: 0.008, mirror: true)
        Self.sound(m, "mirrored")
        let (lo, hi) = try #require(m.bounds)
        #expect(abs(lo.x + hi.x) < 0.0015)
        for p in m.positions {
            let past = 0.07 * (abs(Double(p.x)) - 0.05) + 0.05 * (Double(p.y) - 0.1)
            #expect(past < 1e-5)
        }
        let level = Self.cut([Vec3(-1, 0.03, 0), Vec3(1, 0.03, 0)], away: Vec3(0, 1, 0))
        #expect(try Self.ball.sliced(level, detail: 0.008, mirror: true) == Self.ball.sliced(level, detail: 0.008))
    }

    @Test("Seen from an eye, the cut follows its lines of sight")
    func perspective() throws {
        var cut = Self.cut([Vec3(-0.1, 0.05, 0), Vec3(0.1, 0.05, 0)], away: Vec3(0, 1, 0))
        cut.eye = Vec3(0, 0, 0.5)
        let m = try Self.ball.sliced(cut, detail: 0.008)
        Self.sound(m, "perspective")
        // The plane through the eye and the line: y = (0.5 - z) / 10.
        for p in m.positions { #expect(Double(p.y) < (0.5 - Double(p.z)) / 10 + 1e-4) }
    }

    @Test("Several arms are cut at once, each closed")
    func arms() throws {
        let s = SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.06, parent: nil),
                                       SculptBall(center: Vec3(0.15, 0.1, 0), radius: 0.02, parent: 0),
                                       SculptBall(center: Vec3(0.12, 0.15, 0.05), radius: 0.02, parent: 0)], mirror: true)
        let m = try s.skin(detail: 0.006)
        let cut = try m.sliced(Self.cut([Vec3(0, 0.075, 0), Vec3(0.1, 0.075, 0)], away: Vec3(0, 1, 0)), detail: 0.006)
        Self.sound(cut, "arms")
        #expect(cut.quality.pieces == 1)
    }

    @Test("Carving and mask away from the cut stay as they were; the new face is not masked")
    func keepsTheRest() throws {
        let carved = try Self.ball.stroked(SculptStroke(brush: .crease, path: SculptBrushMarksTests.path.map { Vec3($0.x, -0.05, $0.z * 0.86) }, radius: 0.012, strength: 1, symmetry: []), detail: 0.008)
            .masked(.invert)
        let m = try carved.sliced(Self.cut([Vec3(0, 0.03, 0), Vec3(0.1, 0.03, 0)], away: Vec3(0, 1, 0)), detail: 0.008)
        Self.sound(m, "carved")
        #expect(Set(carved.positions.filter { $0.y < 0.01 }).isSubset(of: Set(m.positions)))
        #expect(m.mask?.count == m.positions.count)
        let covers = m.mask ?? []
        for (i, p) in m.positions.enumerated() where abs(p.y - 0.03) < 1e-5 && hypot(p.x, p.z) < 0.08 { #expect(covers[i] == 0) }
    }

    @Test("A cut that misses, or takes it all, says so")
    func refusals() throws {
        let miss = Self.cut([Vec3(0, 0.3, 0), Vec3(1, 0.3, 0)], away: Vec3(0, 1, 0))
        #expect(throws: SculptError.self) { try Self.ball.sliced(miss, detail: 0.008) }
        var all = miss
        all.invert = true
        #expect(throws: SculptError.self) { try Self.ball.sliced(all, detail: 0.008) }
    }

    @Test("Left alone, the smaller side goes")
    func smallerSide() throws {
        for y in [0.04, -0.04] {
            let m = try Self.ball.sliced(Self.cut([Vec3(-0.1, y, 0), Vec3(0.1, y, 0)]), detail: 0.008)
            #expect(m.quality.volume > Self.ball.quality.volume / 2)
        }
    }

    @Test("Sculpts of every shape take random cuts and stay closed and even", arguments: 0..<10)
    func random(_ seed: Int) throws {
        var r = SliceDice(seed: UInt64(seed) &* 7919 &+ 3)
        func u(_ a: Double, _ b: Double) -> Double { a + (b - a) * r.unit() }
        var m = Self.ball
        for k in 0..<3 {
            let at = Vec3(u(-0.05, 0.05), u(-0.05, 0.05), 0), look = Vec3(u(-1, 1), u(-1, 1), u(-1, 1)).normalized
            let a = u(0, 6.28)
            var cut = SculptCut(path: [at, at + Vec3(cos(a), sin(a), 0) * 0.05], through: look, closed: false)
            if k == 1 {
                cut.path = (0..<16).map { i in
                    let b = Double(i) / 16 * 2 * .pi, w = 0.03 + 0.01 * sin(3 * b)
                    return at + Vec3(cos(b) * w, sin(b) * w, 0)
                }
                cut.closed = true
            }
            guard let next = try? m.sliced(cut, detail: 0.008) else { continue }
            Self.sound(next, "seed \(seed) cut \(k)", corner: 10)
            m = next
        }
        #expect(m != Self.ball)
    }

    // MARK: Steps and the drag

    @Test("model_solid slices")
    func step() throws {
        func at(_ x: Double, _ y: Double, _ z: Double) -> AgentJSON { .array([.number(x), .number(y), .number(z)]) }
        guard case .success(let step)? = AgentTools.sculptStep(["slice": .array([at(-0.1, 0.03, 0), at(0.1, 0.03, 0)]), "through": at(0, 0, -1), "away": at(0, 0.1, 0)]) else {
            Issue.record("no step")
            return
        }
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.1, parent: nil)], mirror: false), detail: 0.008)
        _ = try body.run([step])
        #expect(abs((body.sculpts?[id]?.mesh.bounds?.1.y ?? 0) - 0.03) < 1e-5)
        guard case .failure? = AgentTools.sculptStep(["slice": .array([at(0, 0, 0)])]) else { Issue.record("one point is no line"); return }
    }

    @Test("A cut's edge is drawn hard: its flat face lit as flat right up to the edge, and a smooth ball keeps one normal a point")
    func hardEdge() throws {
        var whole = PrimitiveMesh()
        whole.append("Sculpt1", Self.ball)
        #expect(whole.positions.count == Self.ball.positions.count)
        #expect(!Self.ball.hardPoints.contains(true))
        let m = try Self.ball.sliced(Self.cut([Vec3(-0.02, 0.03, 0), Vec3(0.02, 0.03, 0)], away: Vec3(0, 0.1, 0)), detail: 0.008)
        var cut = PrimitiveMesh()
        cut.append("Sculpt1", m)
        let ix = cut.surfaces[0].indices
        #expect(ix.count == m.triangles.count * 3 && cut.positions.count == cut.normals.count && cut.uvs.count == cut.positions.count)
        var face = 0, worst: Float = 1
        for t in stride(from: 0, to: ix.count, by: 3) {
            let c = (0..<3).map { Int(ix[t + $0]) }
            let p = c.map { cut.positions[$0] }
            let n = sculptCross(p[1] - p[0], p[2] - p[0]), flat = n / sculptLength(n)
            if p.allSatisfy({ abs($0.y - 0.03) < 1e-5 }) { face += 1 }
            for k in c { worst = min(worst, sculptDot(cut.normals[k], flat)) }
        }
        #expect(face > 300 && worst > 0.9, "\(face) on the face, lit up to \(acos(worst) * 180 / .pi) degrees off")
        // The points that are hard are the ones on the rim, and a sculpt open
        // under a brush says the same of each.
        let hard = m.hardPoints
        let rim = m.positions.indices.filter { abs(m.positions[$0].y - 0.03) < 1e-5 && hypot(m.positions[$0].x, m.positions[$0].z) > 0.0945 }
        #expect(rim.count > 40 && rim.allSatisfy { hard[$0] } && hard.filter { $0 }.count == rim.count)
        let live = SculptLive(m, detail: 0.008).everything()
        #expect(live.points.allSatisfy { $0.hard == hard[Int($0.index)] })
    }

    @Test("A drag draws the line, levelled with Shift; a freehand one is smoothed and thinned")
    func drag() throws {
        var line = SculptSliceDrag(tool: .sliceLine, from: CGPoint(x: 100, y: 100))
        #expect(!line.isCut)
        line.move(to: CGPoint(x: 300, y: 112), shift: true)
        #expect(line.isCut && line.points.last?.y == 100)
        var hand = SculptSliceDrag(tool: .sliceLasso, from: CGPoint(x: 200, y: 100))
        for i in 1..<400 {
            let a = Double(i) / 400 * 2 * .pi
            hand.move(to: CGPoint(x: 200 + 80 * sin(a) + Double(i % 3), y: 180 - 80 * cos(a) + Double(i % 2)))
        }
        let p = hand.points
        #expect(p.count >= 12 && p.count <= 96, "\(p.count) points")
        #expect(p.allSatisfy { abs(hypot($0.x - 201, $0.y - 180) - 80) < 4 })
    }
}

/// A small seeded generator, so a random cut that fails fails again.
private struct SliceDice {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
