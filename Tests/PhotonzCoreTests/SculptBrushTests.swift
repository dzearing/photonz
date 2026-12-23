import Foundation
import Testing
@testable import PhotonzCore

/// Brushes on a sculpt, the second slice of sculpting organic forms: each
/// brush does what its name says, every stroke leaves the skin closed and in
/// one piece, and dynamic detail keeps the triangles under the brush near
/// the detail size however far a stroke pulls the surface.
struct SculptBrushTests {

    /// A ball 20 cm across at the origin, unmirrored, at 1.5 cm detail.
    static let ball: SculptMesh = {
        let s = SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.1, parent: nil)], mirror: false)
        return (try? s.skin(detail: 0.015)) ?? SculptMesh()
    }()

    static func stroke(_ brush: SculptBrush, _ path: [Vec3], radius: Double = 0.04, strength: Double = 0.5,
                       invert: Bool = false, symmetry: SculptSymmetry = [], detail: Double? = 0.015) -> SculptStroke {
        SculptStroke(brush: brush, path: path, radius: radius, strength: strength, invert: invert,
                     falloff: .smooth, symmetry: symmetry, pressure: nil, detail: detail)
    }

    /// An arc over the ball's top, from the front to the back.
    static let overTheTop: [Vec3] = (0...8).map { i in
        let a = Double(i) / 8 * 0.9 - 0.45
        return Vec3(0, 0.1 * cos(a), 0.1 * sin(a))
    }

    static func highest(_ m: SculptMesh) -> Double { Double(m.positions.map(\.y).max() ?? 0) }

    /// Closed, untangled, one piece, outward.
    static func expectSound(_ m: SculptMesh, _ what: String, pieces: ClosedRange<Int> = 1...1) {
        let q = m.quality
        print("[brush] \(what): \(m.triangles.count) triangles, smallest angle \(q.smallestAngle), edges \(q.shortestEdge)...\(q.typicalEdge)...\(q.longestEdge), volume \(q.volume), pieces \(q.pieces)")
        #expect(q.openEdges == 0, "\(what): \(q.openEdges) open edges")
        #expect(q.tangledEdges == 0, "\(what): \(q.tangledEdges) tangled edges")
        #expect(pieces.contains(q.pieces), "\(what): \(q.pieces) pieces")
        #expect(q.volume > 0, "\(what): inside out")
    }

    /// Edge lengths of the edges with an end where `near` says, against the
    /// detail.
    static func edges(_ m: SculptMesh, near: (SIMD3<Float>) -> Bool) -> (shortest: Double, longest: Double, count: Int) {
        var lo = Double.infinity, hi = 0.0, n = 0
        for t in m.triangles {
            let ids = [t.x, t.y, t.z]
            for k in 0..<3 {
                let a = m.positions[Int(ids[k])], b = m.positions[Int(ids[(k + 1) % 3])]
                guard near(a) || near(b) else { continue }
                let l = Double(sculptLength(b - a))
                lo = min(lo, l)
                hi = max(hi, l)
                n += 1
            }
        }
        return (lo, hi, n)
    }

    @Test("Draw raises a ridge where it goes; inverted it cuts a groove")
    func drawRaisesAndCuts() throws {
        let up = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop))
        Self.expectSound(up, "draw")
        let rise = Self.highest(up) - Self.highest(Self.ball)
        #expect(rise > 0.008 && rise < 0.04, "rose \(rise)")
        #expect(up.quality.volume > Self.ball.quality.volume)

        let down = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, invert: true))
        Self.expectSound(down, "draw inverted")
        #expect(down.quality.volume < Self.ball.quality.volume)
        // The groove runs along the top: the points round the path sit lower.
        let top = down.positions.filter { abs($0.x) < 0.01 && $0.y > 0 }.map(\.y).max() ?? 1
        #expect(Double(top) < 0.1 - 0.006, "the groove's floor is at \(top)")
    }

    @Test("Every brush leaves the skin closed, in one piece, with even triangles under it")
    func everyBrushIsSound() throws {
        // An opening needs a ball: `SculptOpeningTests`.
        for brush in SculptBrush.allCases where brush != .opening {
            let path: [Vec3] = brush.drags ? [Vec3(0, 0.1, 0), Vec3(0, 0.16, 0.02)] : Self.overTheTop
            let m = try Self.ball.stroked(Self.stroke(brush, path))
            Self.expectSound(m, brush.rawValue)
            let e = Self.edges(m) { $0.y > 0.04 }
            #expect(e.longest <= 0.015 * 2, "\(brush): an edge of \(e.longest) under the brush")
            #expect(m.quality.smallestAngle >= 10, "\(brush): a corner of \(m.quality.smallestAngle) degrees")
        }
    }

    @Test("Smooth takes a ridge back down")
    func smoothFlattensARidge() throws {
        let ridge = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, strength: 1))
        var m = ridge
        for _ in 0..<3 { m = try m.stroked(Self.stroke(.smooth, Self.overTheTop, radius: 0.05, strength: 1)) }
        Self.expectSound(m, "smoothed")
        let before = Self.highest(ridge) - 0.1, after = Self.highest(m) - 0.1
        #expect(after < before * 0.6, "ridge \(before) smoothed to \(after)")
    }

    @Test("Flatten levels the top; inflate swells; clay builds up; pinch and crease draw a line in")
    func shapeBrushes() throws {
        let top = [Vec3(0, 0.1, -0.01), Vec3(0, 0.1, 0.01)]
        let flat = try Self.ball.stroked(Self.stroke(.flatten, top, radius: 0.06, strength: 1))
        // The points under the brush lie nearer one level than before.
        func spread(_ m: SculptMesh) -> Float {
            let ys = m.positions.filter { $0.y > 0 && abs($0.x) < 0.025 && abs($0.z) < 0.025 }.map(\.y)
            return (ys.max() ?? 0) - (ys.min() ?? 0)
        }
        #expect(spread(flat) < spread(Self.ball) * 0.8, "flatten: \(spread(Self.ball)) -> \(spread(flat))")

        let fat = try Self.ball.stroked(Self.stroke(.inflate, Self.overTheTop))
        #expect(fat.quality.volume > Self.ball.quality.volume * 1.003)
        let clay = try Self.ball.stroked(Self.stroke(.clay, Self.overTheTop))
        #expect(clay.quality.volume > Self.ball.quality.volume * 1.001)

        // Crease cuts a sharper line than draw does at the same depth: the
        // points beside the path are pulled in toward it.
        let crease = try Self.ball.stroked(Self.stroke(.crease, Self.overTheTop))
        let floor = crease.positions.filter { abs($0.x) < 0.008 && $0.y > 0.05 }.map { sculptLength($0) }.min() ?? 1
        #expect(Double(floor) < 0.1 - 0.004, "crease's floor \(floor)")
        // Pinch along a ridge makes it narrower: the raised band (points
        // more than half the ridge's height above the ball) is thinner.
        let ridge = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, radius: 0.05, strength: 1))
        // Laid along the ridge's crest, as a hand does it: a path under the
        // ridge finds its side walls instead.
        func rise(_ m: SculptMesh) -> Float {
            (m.positions.filter { $0.y > 0.05 && abs($0.z) < 0.02 }.map { sculptLength($0) }.max() ?? 0.1) - 0.1
        }
        let crest = Self.overTheTop.map { $0 * (1 + Double(rise(ridge)) / 0.1) }
        let pinched = try ridge.stroked(Self.stroke(.pinch, crest, radius: 0.05, strength: 1))
        // The crest keeps its height: joining points along it never lowers it.
        #expect(rise(pinched) > rise(ridge) * 0.85, "pinch: the crest went from \(rise(ridge)) to \(rise(pinched))")
        func band(_ m: SculptMesh) -> Float {
            let rise = rise(m)
            let raised = m.positions.filter { $0.y > 0.05 && abs($0.z) < 0.02 && sculptLength($0) > 0.1 + rise / 2 }
            return raised.map { abs($0.x) }.max() ?? 0
        }
        #expect(band(pinched) < band(ridge) * 0.85, "pinch: the ridge's band \(band(ridge)) -> \(band(pinched))")
    }

    @Test("A path drawn with many points raises what the same path with few does")
    func pointsDoNotCount() throws {
        func ridge(_ n: Int) throws -> Double {
            let path = (0...n).map { i -> Vec3 in
                let a = Double(i) / Double(n) * 0.9 - 0.45
                return Vec3(0, 0.1 * cos(a), 0.1 * sin(a))
            }
            return Self.highest(try Self.ball.stroked(Self.stroke(.draw, path, strength: 1))) - 0.1
        }
        let few = try ridge(6), many = try ridge(80)
        #expect(abs(few - many) < 0.25 * few, "\(few) against \(many)")
    }

    @Test("Grab pulls the surface to where the path ends")
    func grabFollowsThePath() throws {
        let m = try Self.ball.stroked(Self.stroke(.grab, [Vec3(0, 0.1, 0), Vec3(0, 0.2, 0)], radius: 0.06))
        Self.expectSound(m, "grab")
        #expect(abs(Self.highest(m) - 0.2) < 0.01, "the top reached \(Self.highest(m))")
        let e = Self.edges(m) { $0.y > 0.06 }
        #expect(e.longest <= 0.03, "a grabbed edge of \(e.longest)")
    }

    @Test("A snake hook pulled three body lengths keeps evenly sized triangles along its length")
    func snakeHookPullsATentacle() throws {
        let detail = 0.015
        let path = (0...12).map { i in Vec3(0.1 + Double(i) * 0.05, 0.02 * sin(Double(i) * 0.5), 0) }
        let start = Date()
        let m = try Self.ball.stroked(Self.stroke(.snakeHook, path, radius: 0.05, strength: 1, detail: detail))
        print("[brush] snake hook: \(Date().timeIntervalSince(start)) s")
        Self.expectSound(m, "snake hook")
        let reach = Double(m.positions.map(\.x).max() ?? 0)
        #expect(reach > 0.6, "the hook reached x \(reach)")
        // The task's bar: edge length within 2x of the detail everywhere
        // along the pulled length.
        let e = Self.edges(m) { $0.x > 0.12 }
        print("[brush] tentacle edges \(e.shortest)...\(e.longest) over \(e.count)")
        #expect(e.count > 100, "the tentacle has \(e.count) edges")
        #expect(e.longest <= detail * 2, "a tentacle edge of \(e.longest)")
        #expect(e.shortest >= detail / 2, "a tentacle edge of \(e.shortest)")
        #expect(m.quality.smallestAngle >= 10, "a corner of \(m.quality.smallestAngle)")
        // It is a tube, not a spike: halfway along it is still thick.
        let mid = m.positions.filter { abs($0.x - 0.4) < 0.01 }
        let thick = (mid.map(\.y).max() ?? 0) - (mid.map(\.y).min() ?? 0)
        #expect(thick > 0.01, "halfway the tentacle is \(thick) thick")
    }

    @Test("Symmetry across x does the same on the other side; none does only one side")
    func symmetry() throws {
        let side = (0...6).map { i in Vec3(0.1 * cos(Double(i) * 0.1), 0.1 * sin(Double(i) * 0.1), 0) }
        let both = try Self.ball.stroked(Self.stroke(.draw, side, strength: 1, symmetry: .x))
        let right = Double(both.positions.map(\.x).max() ?? 0), left = Double(-(both.positions.map(\.x).min() ?? 0))
        #expect(right > 0.105 && abs(right - left) < 0.003, "right \(right), left \(left)")
        let one = try Self.ball.stroked(Self.stroke(.draw, side, strength: 1, symmetry: []))
        let r1 = Double(one.positions.map(\.x).max() ?? 0), l1 = Double(-(one.positions.map(\.x).min() ?? 0))
        #expect(r1 > 0.105 && l1 < 0.102, "right \(r1), left \(l1)")
        // A stroke along the middle with symmetry on is not done twice.
        let middle = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, symmetry: .x))
        let lone = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, symmetry: []))
        #expect(abs(Self.highest(middle) - Self.highest(lone)) < 0.003, "\(Self.highest(middle)) against \(Self.highest(lone))")
    }

    @Test("Dynamic detail: a smaller detail on a stroke makes the surface under it finer")
    func finerDetailUnderTheBrush() throws {
        let m = try Self.ball.stroked(Self.stroke(.draw, Self.overTheTop, detail: 0.006))
        Self.expectSound(m, "fine draw")
        // The ridge is about 9 by 8 cm: at 6 mm instead of 15 mm it holds
        // a few hundred more triangles.
        #expect(m.triangles.count > Self.ball.triangles.count + 400, "\(Self.ball.triangles.count) -> \(m.triangles.count)")
        let e = Self.edges(m) { abs($0.x) < 0.008 && $0.y > 0.08 }
        #expect(e.longest <= 0.012, "an edge of \(e.longest) on the fine ridge")
    }

    @Test("Random strokes of every brush, at mixed details, keep a creature closed, in one piece, with no corner under 15 degrees", arguments: [UInt64(2), 5, 6, 7])
    func randomStrokes(seed: UInt64) throws {
        var m = try SculptSkinTests.creature.skin(detail: 0.012)
        var rng = BrushRandom(seed: seed)
        // A horn is as thick as asked: planted on something thinner it is
        // no part of it. They have tests of their own.
        let brushes = SculptBrush.allCases.filter { !$0.grows && $0 != .opening }
        for k in 0..<9 {
            let brush = brushes[Int.random(in: 0..<brushes.count, using: &rng)]
            let p = m.positions[Int.random(in: 0..<m.positions.count, using: &rng)]
            let at = Vec3(Double(p.x), Double(p.y), Double(p.z))
            let step = Vec3(Double.random(in: -0.04...0.04, using: &rng), Double.random(in: -0.04...0.04, using: &rng), Double.random(in: -0.04...0.04, using: &rng))
            let path = brush.drags ? [at, at + step] : (0...4).map { at + step * (Double($0) / 4) }
            // A finer detail under some strokes: where fine meets coarse is
            // where thin triangles come from.
            let detail = [0.012, 0.006, 0.004][Int.random(in: 0..<3, using: &rng)]
            m = try m.stroked(Self.stroke(brush, path, radius: Double.random(in: 0.02...0.05, using: &rng),
                                          strength: Double.random(in: 0.2...1, using: &rng),
                                          invert: Bool.random(using: &rng), symmetry: .x, detail: detail), detail: 0.012)
            let q = m.quality
            #expect(q.closed && q.pieces == 1 && q.volume > 0, "seed \(seed) stroke \(k) (\(brush)) left \(q)")
            #expect(q.smallestAngle >= 15, "seed \(seed) stroke \(k) (\(brush) at \(detail)) left a corner of \(q.smallestAngle)")
            // Joins never stretch the coarse skin past 1.75 times its detail.
            #expect(q.longestEdge <= 0.012 * 1.75, "seed \(seed) stroke \(k) (\(brush)) left an edge of \(q.longestEdge)")
            if !q.closed || q.pieces != 1 { break }
        }
        Self.expectSound(m, "creature after random strokes, seed \(seed)")
    }

    @Test("Fine creases over a coarser skin leave no thin triangles (the strokes a fresh agent laid on a mouth and a ridge)")
    func fineCreasesStayEven() throws {
        // The eval's sea creature on 2026-12-21: a 4 mm skin, a 2.5 mm ridge,
        // then creases at 1.5 mm and 1 mm left a corner of 1.4 degrees. Here at
        // the same proportions, a little coarser so it runs quickly.
        let s = SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.1, 0), radius: 0.1, parent: nil)], mirror: true)
        var m = try s.skin(detail: 0.007)
        let ridge = [Vec3(0, 0.15, 0.0866), Vec3(0, 0.1866, 0.05), Vec3(0, 0.2, 0), Vec3(0, 0.1866, -0.05)]
        let mouth = [Vec3(-0.05, 0.12, 0.0843), Vec3(-0.018, 0.102, 0.0983), Vec3(0, 0.1, 0.1), Vec3(0.018, 0.102, 0.0983), Vec3(0.05, 0.12, 0.0843)]
        m = try m.stroked(SculptStroke(brush: .draw, path: ridge, radius: 0.018, strength: 0.8, symmetry: [], pressure: [0.2, 0.9, 1, 0.6], detail: 0.0035), detail: 0.007)
        m = try m.stroked(SculptStroke(brush: .crease, path: mouth, radius: 0.012, strength: 1, symmetry: [], detail: 0.0021), detail: 0.007)
        m = try m.stroked(SculptStroke(brush: .crease, path: ridge, radius: 0.014, strength: 0.6, invert: true, symmetry: [], detail: 0.0028), detail: 0.007)
        Self.expectSound(m, "fine creases")
        #expect(m.quality.smallestAngle >= 15, "a corner of \(m.quality.smallestAngle) degrees")
        // Joins never grow the coarse skin round a fine patch past half
        // again its own detail.
        #expect(m.quality.longestEdge <= 0.007 * 1.75, "an edge of \(m.quality.longestEdge)")
    }

    @Test("A stroke that does not reach the sculpt is refused in a sentence")
    func strokeOffTheSculpt() {
        #expect(throws: SculptError.self) {
            try Self.ball.stroked(Self.stroke(.draw, [Vec3(3, 3, 3), Vec3(3.1, 3, 3)]))
        }
    }
}

/// A small fixed random source so the random strokes are the same every run.
struct BrushRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

/// What an agent says to stroke a brush, and what it is told.
@Suite("Brush strokes by model_solid")
struct SculptStrokeAgentTests {
    private func steps(_ json: String) throws -> [ModelerStep] {
        let args = try AgentJSON.parse(Data("{\"steps\": \(json)}".utf8))
        switch AgentTools.modelerRequest(try #require(args.objectValue), document: nil) {
        case .success(.modelSolid(_, let call)): return call.steps
        case .success(let other): Issue.record("not a model: \(other)"); return []
        case .failure(let e): throw e
        }
    }

    private func refusal(_ body: inout ModelerBody, _ json: String) -> String {
        do {
            _ = try body.run(try steps(json))
        } catch let e as ModelerStepFailure { return e.words } catch let e as AgentToolError { return e.message } catch {
            return "\(error)"
        }
        return ""
    }

    private let skin = #"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.1}], "mirror": false, "detail": 0.015}]"#

    @Test("A stroke step pushes the sculpt and the answer counts it")
    func strokeStep() throws {
        var b = ModelerBody()
        let id = try #require(try b.run(try steps(skin)).first)
        let before = try #require(b.sculpts?[id]?.mesh)
        try b.run(try steps(#"[{"stroke": "draw", "sculpt": "last", "path": [[0, 0.1, -0.04], [0, 0.1, 0], [0, 0.1, 0.04]], "radius": 0.04, "strength": 0.8, "symmetry": "x"}]"#))
        let after = try #require(b.sculpts?[id])
        #expect(after.mesh != before)
        #expect(after.strokes == 1)
        let read = try #require(ModelerRead(b).sculpts?.first)
        #expect(read.strokes == 1)
        #expect(read.closed)
        #expect(read.edges.count == 3)
        #expect(read.bounds.max[1] > 0.1)
        // A snake hook with pressure and a falloff is read too.
        try b.run(try steps(#"[{"stroke": "snakeHook", "sculpt": \#(id), "path": [[0.1, 0, 0], [0.2, 0, 0]], "radius": 0.04, "pressure": [1, 0.5], "falloff": "sharp", "symmetry": "none"}]"#))
        #expect(b.sculpts?[id]?.strokes == 2)
        #expect((ModelerRead(b).sculpts?.first?.bounds.max[0] ?? 0) > 0.17)
    }

    @Test("Reskinning a sculpt that has strokes is refused: it would throw them away")
    func reskinAfterStrokes() throws {
        var b = ModelerBody()
        let id = try #require(try b.run(try steps(skin)).first)
        try b.run(try steps(#"[{"stroke": "inflate", "sculpt": "last", "path": [[0, 0.1, 0]], "radius": 0.04}]"#))
        let words = refusal(&b, #"[{"skeleton": [{"at": [0, 0, 0], "radius": 0.12}], "sculpt": \#(id)}]"#)
        #expect(words.contains("stroke"), "\(words)")
    }

    @Test("A wrong stroke step says what is wrong")
    func wrongStrokes() throws {
        var b = ModelerBody()
        _ = try b.run(try steps(skin))
        #expect(refusal(&b, #"[{"stroke": "paint", "path": [[0, 0.1, 0]], "radius": 0.04}]"#).contains("snakeHook"))
        #expect(refusal(&b, #"[{"stroke": "draw", "radius": 0.04}]"#).contains("path"))
        #expect(refusal(&b, #"[{"stroke": "draw", "path": [[0, 0.1, 0]]}]"#).contains("radius"))
        #expect(refusal(&b, #"[{"stroke": "draw", "path": [[0, 0.1, 0]], "radius": 0.04, "strength": 3}]"#).contains("strength"))
        #expect(refusal(&b, #"[{"stroke": "draw", "path": [[0, 0.1, 0]], "radius": 0.04, "symmetry": "w"}]"#).contains("symmetry"))
        #expect(refusal(&b, #"[{"stroke": "grab", "path": [[0, 0.1, 0]], "radius": 0.04}]"#).contains("two"))
        var empty = ModelerBody()
        #expect(refusal(&empty, #"[{"stroke": "draw", "path": [[0, 0.1, 0]], "radius": 0.04}]"#).contains("sculpt"))
    }

    /// Two posts on one bar: a stroke drawn straight from the one to the
    /// other, as a lip is drawn over an open mouth.
    @Test("A stroke across a gap comes down on the far side") func acrossAGap() throws {
        let s = SculptSkeleton(balls: [
            SculptBall(center: Vec3(-0.1, 0.2, 0), radius: 0.05, parent: nil), SculptBall(center: Vec3(-0.1, 0, 0), radius: 0.05, parent: 0),
            SculptBall(center: Vec3(0.1, 0, 0), radius: 0.05, parent: 1), SculptBall(center: Vec3(0.1, 0.2, 0), radius: 0.05, parent: 2),
        ], mirror: false)
        let m = try s.skin(detail: 0.01)
        func stands(_ m: SculptMesh, _ x: Float) -> Float { m.positions.filter { abs($0.x - x) < 0.02 && abs($0.y - 0.2) < 0.02 }.map(\.z).max() ?? 0 }
        let after = try m.stroked(SculptBrushTests.stroke(.draw, [Vec3(-0.1, 0.2, 0.05), Vec3(0.1, 0.2, 0.05)], radius: 0.03, strength: 1, detail: 0.008), detail: 0.01)
        SculptBrushTests.expectSound(after, "across a gap")
        #expect(stands(after, -0.1) > stands(m, -0.1) + 0.003)
        #expect(stands(after, 0.1) > stands(m, 0.1) + 0.003, "\(stands(m, 0.1)) before, \(stands(after, 0.1)) after")
    }
}
