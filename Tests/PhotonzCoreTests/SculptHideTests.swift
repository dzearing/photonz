import Foundation
@testable import PhotonzCore
import Testing

/// Skin laid over a sculpt, and the horns and spikes grown out of it: what
/// makes a creature read up close.
@Suite("Skin, horns and spikes")
struct SculptHideTests {

    static let ball = SculptBrushTests.ball
    static let over = SculptBrushTests.overTheTop

    static func stroke(_ brush: SculptBrush, size: Double = 0.012, radius: Double = 0.03) -> SculptStroke {
        var s = SculptBrushTests.stroke(brush, over, radius: radius, strength: 0.8, detail: nil)
        s.shape.size = size
        return s
    }

    /// How high each point near the top of the ball stands over it.
    static func heights(_ m: SculptMesh, within reach: Float = 0.015) -> [Float] {
        m.positions.filter { $0.y > 0 && abs($0.x) < reach && abs($0.z) < 0.025 }.map { sculptLength($0) - 0.1 }
    }

    @Test("Skin covers its area with raised forms, closed, with full triangles", arguments: [SculptBrush.scales, .pebbles, .wrinkles, .grain])
    func covers(brush: SculptBrush) throws {
        let m = try Self.ball.stroked(Self.stroke(brush), detail: 0.015)
        let q = m.quality
        #expect(q.closed && q.pieces == 1)
        #expect(q.smallestAngle >= 14.9, "a corner of \(q.smallestAngle)")
        let h = Self.heights(m), high = h.max() ?? 0, low = h.min() ?? 0
        #expect(high > 0.001, "stands \(high)")
        #expect(high < 0.012, "stands \(high)")
        // Between scales there is skin, never a pit into the ball (the ball's
        // own facets lie up to half a millimetre in).
        #expect(low > (brush == .grain ? -0.006 : -0.0015), "sinks \(low)")
        // Nothing past the brush is moved.
        #expect(m.positions.contains { $0.y < -0.09 } && (m.positions.map(\.y).min() ?? 0) == (Self.ball.positions.map(\.y).min() ?? 1))
    }

    @Test("Pressed lightly, skin stands lower, and it fades from one to the other along a stroke", arguments: [SculptBrush.scales, .pebbles, .wrinkles, .grain])
    func pressedSkin(brush: SculptBrush) throws {
        var s = Self.stroke(brush)
        let full = try Self.ball.stroked(s, detail: 0.015)
        s.pressure = [Double](repeating: 0.3, count: Self.over.count)
        let light = try Self.ball.stroked(s, detail: 0.015)
        s.pressure = Self.over.indices.map { Double($0) / Double(Self.over.count - 1) }
        let graded = try Self.ball.stroked(s, detail: 0.015)
        func stands(_ m: SculptMesh, _ z: ClosedRange<Float>) -> Float { m.positions.filter { $0.y > 0 && abs($0.x) < 0.015 && z.contains($0.z) }.map { sculptLength($0) - 0.1 }.max() ?? 0 }
        let all: ClosedRange<Float> = -0.03...0.03
        #expect(stands(light, all) < stands(full, all) * 0.5, "\(stands(light, all)) of \(stands(full, all))")
        #expect(stands(light, all) > 0.0002)
        // The stroke runs from the front, unpressed, to the back.
        let ends = (stands(graded, 0.025...0.04), stands(graded, -0.04 ... -0.025))
        #expect(min(ends.0, ends.1) < max(ends.0, ends.1) * 0.6, "\(ends)")
        #expect(graded.quality.closed && graded.quality.smallestAngle >= 14.9)
    }

    @Test("An area's pressure runs the length of its paths, not the first few points of them")
    func pressedArea() throws {
        var s = Self.stroke(.pebbles, radius: 0.025)
        s.path = Self.over.map { Vec3($0.x - 0.02, $0.y, $0.z) }
        s.more = [Self.over.map { Vec3($0.x + 0.02, $0.y, $0.z) }]
        s.pressure = [1, 1, 0.1]
        let m = try Self.ball.stroked(s, detail: 0.015)
        func stands(_ z: ClosedRange<Float>) -> Float { m.positions.filter { $0.y > 0 && abs($0.x) < 0.02 && z.contains($0.z) }.map { sculptLength($0) - 0.1 }.max() ?? 0 }
        // Full to half way, the top of the ball, and only then lighter.
        let front = max(stands(0.02...0.035), 0), top = stands(-0.008...0.008), back = stands(-0.04 ... -0.03)
        #expect(top > max(front, back) * 0.7, "\(front) \(top) \(back)")
        #expect(min(front, back) < max(front, back) * 0.7, "\(front) \(top) \(back)")
    }

    /// A horn on the ball's front, and pebbles drawn right across its foot.
    static func hornThenPebbles(between: (SculptMesh) throws -> SculptMesh) throws -> (horned: SculptMesh, after: SculptMesh) {
        var horn = SculptBrushTests.stroke(.horn, [Vec3(0, 0.09, 0), Vec3(0, 0.13, 0), Vec3(0, 0.17, 0)], radius: 0.03, strength: 0.4, detail: 0.005)
        horn.shape.flutes = 0
        let horned = try ball.stroked(horn, detail: 0.015)
        var s = stroke(.pebbles, size: 0.012, radius: 0.03)
        s.symmetry = []
        return (horned, try between(horned).stroked(s, detail: 0.015))
    }

    /// How many of the horn's own points, above the skin that climbs its
    /// root, are where they were.
    static func untouched(_ horned: SculptMesh, _ after: SculptMesh) -> Double {
        let up = horned.positions.filter { $0.y > 0.13 }, kept = Set(after.positions)
        return Double(up.filter(kept.contains).count) / Double(max(up.count, 1))
    }

    @Test("A horn drawn in one stroke stays clean of the pebbles drawn in the next, saved and opened between them or not")
    func hornKeepsClean() throws {
        let (horned, after) = try Self.hornThenPebbles { $0 }
        #expect(horned.positions.filter { $0.y > 0.13 }.count > 50)
        #expect(Self.untouched(horned, after) > 0.99, "\(Self.untouched(horned, after))")
        let (h2, a2) = try Self.hornThenPebbles { try JSONDecoder().decode(SculptMesh.self, from: JSONEncoder().encode($0)) }
        #expect(Self.untouched(h2, a2) > 0.99, "\(Self.untouched(h2, a2))")
        #expect(a2 == after)
        // Two calls make what one makes.
        var horn = SculptBrushTests.stroke(.horn, [Vec3(0, 0.09, 0), Vec3(0, 0.13, 0), Vec3(0, 0.17, 0)], radius: 0.03, strength: 0.4, detail: 0.005)
        horn.shape.flutes = 0
        var pebbles = Self.stroke(.pebbles, size: 0.012, radius: 0.03)
        pebbles.symmetry = []
        var edit = SculptEditMesh(Self.ball)
        try edit.lay(horn, detail: 0.015, last: false)
        try edit.lay(pebbles, detail: 0.015, last: true)
        let once = edit.mesh
        #expect(abs(once.triangles.count - after.triangles.count) < once.triangles.count / 50)
        let levels = { (m: SculptMesh) in (m.grown ?? []).filter { $0 > 1 }.count }
        #expect(abs(levels(once) - levels(after)) <= levels(once) / 20, "\(levels(once)) in one, \(levels(after)) in two")
    }

    @Test("What was grown is stored with the sculpt, kept through a cut, and a sculpt with none stores as it did")
    func grownIsStored() throws {
        let (horned, _) = try Self.hornThenPebbles { $0 }
        #expect(horned.grown?.count == horned.positions.count)
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.ball)) as? [String: Any]
        #expect(plain?.keys.sorted() == ["points", "triangles"])
        #expect(Self.ball.grown == nil)
        let cut = try horned.sliced(SculptCut(path: [Vec3(-0.2, -0.05, 0), Vec3(0.2, -0.05, 0)], through: Vec3(0, 0, -1)), detail: 0.015)
        #expect(cut.grown?.count == cut.positions.count)
        #expect((cut.grown ?? []).filter { $0 > 1 }.count == (horned.grown ?? []).filter { $0 > 1 }.count)
    }

    @Test("Skin smoothed away is gone: skin can be laid there again")
    func smoothedSkinIsGone() throws {
        let laid = try Self.ball.stroked(Self.stroke(.pebbles), detail: 0.015)
        func skinned(_ m: SculptMesh) -> Int { (m.grown ?? []).filter { $0 == 1 }.count }
        #expect(skinned(laid) > 50)
        let worn = try laid.stroked(SculptBrushTests.stroke(.smooth, Self.over, radius: 0.05, strength: 1, detail: nil), detail: 0.015)
        #expect(skinned(worn) < skinned(laid) / 4, "\(skinned(worn)) of \(skinned(laid))")
        let again = try worn.stroked(Self.stroke(.pebbles), detail: 0.015)
        #expect(skinned(again) > skinned(laid) / 2)
    }

    @Test("Scales are as many as their size says, and no two alike")
    func seats() throws {
        func seats(_ size: Double, vary: Double = 0.5) throws -> [SculptHide.Seat] {
            var stroke = Self.stroke(.scales, size: size)
            stroke.shape.vary = vary
            var edit = SculptEditMesh(Self.ball)
            var run = SculptBrushRun(stroke: stroke, target: Float(stroke.target(detail: 0.015)))
            run.setFrames(edit, at: SIMD3(0, 0.09, -0.045), reach: 0.1)
            run.dabs(&edit)
            return run.hide?.seats ?? []
        }
        let few = try seats(0.02), many = try seats(0.01)
        #expect(many.count > few.count * 2 && few.count > 6, "\(few.count) and \(many.count)")
        #expect(Set(many.map(\.size)).count > many.count / 2)
        #expect(Set(try seats(0.02, vary: 0).map(\.size)).count == 1)
        // None sits on another.
        for (i, a) in many.enumerated() {
            for b in many[(i + 1)...] { #expect(sculptLength(a.at - b.at) > 0.0035) }
        }
        // Their free ends go the way the stroke does.
        #expect(many.allSatisfy { $0.along.z > 0.5 })
    }

    @Test("No slots along the brush's rim, laid whole or by hand")
    func noSlots() throws {
        let stroke = Self.stroke(.scales)
        let whole = try Self.ball.stroked(stroke, detail: 0.015)
        let live = SculptLive(Self.ball, detail: 0.015)
        var byHand = stroke
        byHand.path = []
        try live.begin(byHand, at: Self.over[0])
        for p in Self.over.dropFirst() { live.move(to: p) }
        #expect(try live.end())
        for m in [whole, live.mesh] {
            #expect(m.quality.closed)
            // Well inside the area even the seams stand proud of the ball.
            let low = Self.heights(m, within: 0.008).sorted()
            #expect(low[low.count / 50] > 0, "a fiftieth lie at \(low[low.count / 50])")
        }
    }

    @Test("The same stroke lays the same skin every run, another seed another")
    func repeats() throws {
        var s = Self.stroke(.pebbles)
        let a = try Self.ball.stroked(s, detail: 0.015)
        #expect(try Self.ball.stroked(s, detail: 0.015) == a)
        s.shape.seed = 9
        #expect(try Self.ball.stroked(s, detail: 0.015) != a)
    }

    @Test("Rows drawn beside each other are one area, filled between")
    func rows() throws {
        func row(_ x: Double) -> [Vec3] { (0...4).map { k in
            let z = Double(k) * 0.02 - 0.04
            return Vec3(x, (0.01 - x * x - z * z).squareRoot(), z)
        } }
        var s = Self.stroke(.scales, radius: 0.012)
        s.path = row(-0.04)
        s.more = [row(0.04)]
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed)
        // Halfway between the two, 4 cm from either, there is skin.
        #expect((Self.heights(m, within: 0.004).max() ?? 0) > 0.001)
    }

    @Test("Drawn from the side, a stroke lands on what is seen there; past the outline it takes the edge")
    func through() throws {
        var s = SculptBrushTests.stroke(.draw, [Vec3(1, 0, -0.02), Vec3(1, 0, 0.02)])
        s.through = Vec3(-1, 0, 0)
        let m = try Self.ball.stroked(s)
        #expect((m.positions.map(\.x).max() ?? 0) > 0.105)
        #expect((m.positions.map(\.x).min() ?? 0) > -0.1005, "the far side is left")
        s.path = [Vec3(1, 0.1, 0), Vec3(1, 0.102, 0.01)]
        #expect(try Self.ball.stroked(s).quality.closed)
        s.path = [Vec3(1, 0.3, 0)]
        #expect(throws: SculptError.self) { try Self.ball.stroked(s) }
    }

    @Test("Many strokes laid as one are the strokes laid one after another")
    func batch() throws {
        let all = [Self.stroke(.scales), SculptBrushTests.stroke(.draw, [Vec3(0.1, 0, 0), Vec3(0.09, 0.04, 0)])]
        let together = try Self.ball.stroked(all, detail: 0.015, said: { _, error in error })
        let apart = try all.reduce(Self.ball) { try $0.stroked($1, detail: 0.015) }
        #expect(together.quality.closed && apart.quality.closed)
        #expect(abs(together.quality.volume - apart.quality.volume) < 0.01 * apart.quality.volume)
        #expect(abs(together.triangles.count - apart.triangles.count) < apart.triangles.count / 20)
    }

    @Test("In a model, a refused stroke names its own step and leaves the sculpt alone")
    func batchRefusal() throws {
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.1)], mirror: false), detail: 0.015)
        let was = body.sculpts?[id]?.mesh
        let good = SculptBrushTests.stroke(.draw, Self.over), bad = SculptBrushTests.stroke(.draw, [Vec3(3, 3, 3)])
        do {
            try body.run([.sculpt(.stroke(good, on: .last)), .sculpt(.stroke(good, on: .last)), .sculpt(.stroke(bad, on: .last))])
            Issue.record("the third should have been refused")
        } catch let failure as ModelerStepFailure {
            #expect(failure.step == 3)
        }
        #expect(body.sculpts?[id]?.mesh == was)
        try body.run([.sculpt(.stroke(good, on: .last)), .sculpt(.stroke(good, on: .last))])
        #expect(body.sculpts?[id]?.strokes == 2)
    }

    // MARK: Pieces of their own

    @Test("A horn goes where it is drawn and ends in a point, mirrored on the other side")
    func horn() throws {
        var s = SculptBrushTests.stroke(.horn, [Vec3(0.05, 0.085, 0), Vec3(0.09, 0.16, -0.01), Vec3(0.16, 0.2, -0.04)], radius: 0.02, symmetry: .x)
        s.shape.ridges = 12
        let m = try Self.ball.stroked(s, detail: 0.015)
        let q = m.quality
        #expect(q.closed && q.pieces == 1 && q.smallestAngle >= 14.9, "\(q.pieces) pieces, a corner of \(q.smallestAngle)")
        for x in [Float(0.16), -0.16] {
            #expect(m.positions.contains { sculptLength($0 - SIMD3(x, 0.2, -0.04)) < 0.004 })
        }
        // Thick at its root, a point at its end.
        func width(at y: Float) -> Float {
            let ring = m.positions.filter { $0.x > 0 && abs($0.y - y) < 0.004 }.map(\.z)
            return (ring.max() ?? 0) - (ring.min() ?? 0)
        }
        #expect(width(at: 0.12) > 0.025 && width(at: 0.195) < 0.02)
    }

    @Test("Spikes stand along the line, as long as asked, one down the middle and not two")
    func spikes() throws {
        var s = SculptBrushTests.stroke(.spikes, Self.over, radius: 0.005, symmetry: .x)
        s.shape.spacing = 0.02
        s.shape.length = 0.03
        s.shape.lean = Vec3(0, 1, 0)
        s.shape.vary = 0
        // Planted, each is a piece that can be counted.
        s.shape.root = 0
        let middle = try Self.ball.stroked(s, detail: 0.015)
        let n = middle.quality.pieces - 1
        #expect((4...6).contains(n), "\(n) spikes along 9 cm")
        #expect(middle.quality.closed)
        #expect(abs((middle.positions.map(\.y).max() ?? 0) - 0.13) < 0.006)
        s.path = Self.over.map { Vec3(0.05, ($0.y * $0.y - 0.0025).squareRoot(), $0.z) }
        #expect(try Self.ball.stroked(s, detail: 0.015).quality.pieces > n + 4, "a row each side")
    }

    @Test("A horn drawn from off the skin starts on it and still ends where it was drawn")
    func hornTip() throws {
        // The first point is 3 cm above the ball: the root comes down to the
        // skin and the tip stays.
        let tip = Vec3(0.12, 0.17, 0.02)
        let m = try Self.ball.stroked(SculptBrushTests.stroke(.horn, [Vec3(0, 0.13, 0), Vec3(0.07, 0.17, 0.01), tip], radius: 0.015), detail: 0.015)
        let near = m.positions.map { sculptLength($0 - SIMD3(Float(tip.x), Float(tip.y), Float(tip.z))) }.min() ?? 1
        #expect(near < 0.004, "\(near) m from where the tip was drawn")
        #expect(m.quality.closed && m.quality.pieces == 1)
    }

    /// The heights of `m` over the ball along its top, front to back.
    /// How far apart two skins are, at most, over the top of the ball.
    static func apart(_ a: SculptMesh, _ b: SculptMesh) -> Float {
        func height(_ m: SculptMesh, _ x: Double, _ z: Double) -> Float {
            guard let hit = m.hit(ModelerRay(origin: Vec3(x, 1, z), direction: Vec3(0, -1, 0))) else { return 0 }
            return Float(hit.point.y)
        }
        var most: Float = 0
        for i in -6...6 { for k in -6...6 { most = max(most, abs(height(a, Double(i) * 0.001, Double(k) * 0.001) - height(b, Double(i) * 0.001, Double(k) * 0.001))) } }
        return most
    }

    static func ridge(_ m: SculptMesh, from: Float, to: Float, at x: Float = 0) -> [Float] {
        stride(from: from, through: to, by: 0.001).map { z in
            m.positions.filter { $0.y > 0 && abs($0.z - z) < 0.0012 && abs($0.x - x) < 0.0015 }.map { sculptLength($0) }.max() ?? 0
        }
    }

    /// The sharpest turn between two triangles that share an edge, where
    /// `wanted`, in degrees.
    static func sharpest(_ m: SculptMesh, _ wanted: (SIMD3<Float>) -> Bool) -> Float {
        let e = SculptEditMesh(m)
        var most: Float = 0
        for t in m.triangles {
            for (a, b) in [(Int(t.x), Int(t.y)), (Int(t.y), Int(t.z)), (Int(t.z), Int(t.x))] where a < b && wanted(m.positions[a]) {
                let two = e.sharing(a, b).map { n -> SIMD3<Float> in let v = e.normal(ofTriangle: n); return v / max(sculptLength(v), 1e-12) }
                if two.count == 2 { most = max(most, acos(max(-1, min(1, sculptDot(two[0], two[1])))) * 180 / .pi) }
            }
        }
        return most
    }

    @Test("A horn grows out of the skin: one surface with a shallow crease at most where they meet, straight, lying back or on the middle line")
    func skinClimbs() throws {
        for (path, r, most) in [([Vec3(0, 0.1, 0), Vec3(0.01, 0.15, 0), Vec3(0.03, 0.18, 0)], 0.014, Float(65)),
                                // Lying back almost along the skin, a tight gully under it.
                                ([Vec3(0, 0.1, 0), Vec3(0, 0.11, -0.05), Vec3(0, 0.115, -0.1)], 0.012, 72)] {
            func grown(_ root: Double) throws -> SculptMesh {
                var s = SculptStroke(brush: .horn, path: path, radius: r, strength: 0.5, symmetry: [])
                s.shape.root = root
                return try Self.ball.stroked(s, detail: 0.015)
            }
            // Planted, it is a cone standing on a skin that has not moved.
            let planted = try grown(0)
            #expect(planted.quality.closed && planted.quality.pieces == 2)
            let m = try grown(0.8), q = m.quality
            #expect(q.closed && q.pieces == 1 && q.smallestAngle >= 14.9, "\(q.pieces) pieces, a corner of \(q.smallestAngle)")
            let turn = Self.sharpest(m) { $0.y > 0.08 && sculptLength($0 - SIMD3(0, 0.1, 0)) < Float(r) * 3 }
            #expect(turn < most, "a crease of \(turn) degrees")
            // Nothing changes away from the horn.
            #expect(m.positions.filter { $0.y < 0 }.allSatisfy { abs(sculptLength($0) - 0.1) < 0.001 })
        }
    }

    @Test("A flattened horn's skin climbs as thin as the horn is: no round collar where the blade starts")
    func bladeHasNoCollar() throws {
        var s = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.14, 0), Vec3(0.02, 0.18, 0)], radius: 0.014, strength: 0.5, symmetry: [])
        s.shape.root = 1
        s.shape.flat = 0.7
        let m = try Self.ball.stroked(s, detail: 0.015), q = m.quality
        #expect(q.closed && q.pieces == 1 && q.smallestAngle >= 14.9, "\(q)")
        // How thick it is the thin way, going up it from just over its foot.
        func thick(_ y: Float) -> Float {
            let ring = m.positions.filter { abs($0.y - y) < 0.0015 }
            return (ring.map(\.z).max() ?? 0) - (ring.map(\.z).min() ?? 0)
        }
        let up = stride(from: Float(0.108), through: 0.14, by: 0.002).map(thick)
        // Its own blade is half as thick as it is wide, 14 mm; skin round it
        // stands no further out than it must to turn the corner.
        #expect(up[5] < 0.0175, "\(up.map { ($0 * 10_000).rounded() / 10 }) mm")
        // It only narrows, a little at a time: nowhere a step.
        for (a, b) in zip(up.dropFirst(4), up.dropFirst(5)) { #expect(b < a * 1.03 && b > a * 0.86, "\(up)") }
    }

    @Test("Two horns whose roots meet, and teeth close together, still make one closed skin")
    func rootsMeet() throws {
        var s = SculptBrushTests.stroke(.horn, [Vec3(0.022, 0.097, 0), Vec3(0.04, 0.15, 0), Vec3(0.08, 0.18, 0)], radius: 0.018, symmetry: .x)
        s.shape.root = 1
        let two = try Self.ball.stroked(s, detail: 0.015).quality
        #expect(two.closed && two.pieces == 1 && two.smallestAngle >= 14, "\(two)")
        var t = SculptBrushTests.stroke(.spikes, Self.over, radius: 0.006)
        t.shape.spacing = 0.013
        t.shape.length = 0.03
        // Teeth stand on a finer skin than a bare ball's.
        let row = try Self.ball.stroked(SculptBrushTests.stroke(.smooth, Self.over, radius: 0.05, strength: 0.01, detail: 0.004), detail: 0.015).stroked(t, detail: 0.015).quality
        #expect(row.closed && row.pieces == 1 && row.smallestAngle >= 14, "\(row)")
    }


    @Test("Pebbles as long as the brush is wide are one row of plates, parted by grooves")
    func rowOfPlates() throws {
        // Laid over the top of a ball of 10 cm, x 0 down its middle.
        let path = [Vec3(0, 0.0866, -0.05), Vec3(0, 0.1, 0), Vec3(0, 0.0866, 0.05)]
        var s = SculptStroke(brush: .pebbles, path: path, radius: 0.01, strength: 0.6, symmetry: [])
        s.shape.size = 0.02
        s.shape.vary = 0
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9)
        // About five plates in 10 cm: every groove goes down to the skin.
        let up = stride(from: Float(-0.045), through: 0.045, by: 0.0005).map { z in
            (m.positions.filter { $0.y > 0 && abs($0.z - z) < 0.001 && abs($0.x) < 0.002 }.map { sculptLength($0) }.min() ?? 0.2) > 0.1015
        }
        let plates = zip(up, up.dropFirst()).filter { !$0 && $1 }.count + (up[0] ? 1 : 0)
        #expect((4...6).contains(plates), "\(plates) plates")
        // One plate wide: nothing beside it.
        #expect(Self.ridge(m, from: -0.03, to: 0.03, at: 0.014).allSatisfy { $0 < 0.1006 })
    }

    @Test("One touch of pebbles is one round plate as wide as the brush")
    func onePlate() throws {
        let m = try Self.ball.stroked(SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.012, strength: 0.6, symmetry: []), detail: 0.015)
        #expect(m.quality.closed)
        for a in stride(from: 0.0, to: 2 * .pi, by: .pi / 4) {
            func height(_ r: Double) -> Float {
                let x = Float(cos(a) * r), z = Float(sin(a) * r)
                return m.positions.filter { $0.y > 0 && abs($0.x - x) < 0.0012 && abs($0.z - z) < 0.0012 }.map { sculptLength($0) }.max() ?? 0
            }
            #expect(height(0.008) > 0.1008 && height(0.0145) < 0.1006, "at \(a): \(height(0.008)), \(height(0.0145))")
        }
    }

    @Test("Skin laid after other skin in one go fills in round it and leaves it as it was")
    func skinRoundSkin() throws {
        let plate = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.012, strength: 0.6, symmetry: [])
        let round = Self.stroke(.pebbles, size: 0.012, radius: 0.026)
        let alone = try Self.ball.stroked(plate, detail: 0.015)
        let both = try Self.ball.stroked([plate, round], detail: 0.015) { _, e in e }
        #expect(both.quality.closed && both.quality.smallestAngle >= 14.9, "a corner of \(both.quality.smallestAngle)")
        func top(_ m: SculptMesh) -> Float { m.positions.filter { $0.y > 0 && abs($0.x) < 0.006 && abs($0.z) < 0.006 }.map { sculptLength($0) }.max() ?? 0 }
        #expect(abs(top(alone) - top(both)) < 0.0002)
        // The rest is covered.
        #expect(both.positions.filter { $0.y > 0 && abs($0.x) < 0.004 && $0.z > 0.018 && $0.z < 0.03 }.contains { sculptLength($0) > 0.1007 })
    }

    @Test("Where skin ends on a horn it dips into a narrow crease the horn comes out of, and the skin beside it stands proud")
    func cuticle() throws {
        var s = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)], radius: 0.014, strength: 0.5, symmetry: [])
        s.shape.root = 0.8
        s.shape.flutes = 0
        s.shape.vary = 0
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed && m.quality.pieces == 1)
        // How far out it stands on one side, going up: in, to the bottom of
        // the crease, and out again onto the horn, which only narrows else.
        let out = stride(from: Float(0.103), through: 0.13, by: 0.0005).compactMap { y in
            m.positions.filter { abs($0.y - y) < 0.0006 && $0.x > 0 && abs($0.z) < 0.0025 }.map(\.x).max()
        }
        var most: Float = 0
        for i in 3..<(out.count - 3) { most = max(most, (out[i - 3] + out[i + 3]) / 2 - out[i]) }
        #expect(most > 0.0003, "a hollow of \(most * 1000) mm")
        #expect(most < 0.0025, "\(most * 1000) mm is a step, not a crease")
    }

    @Test("The skin stands in a thick roll round a horn's foot and hugs it, thicker the further it climbs, with no trench between them")
    func cuff() throws {
        let r: Float = 0.014
        // How far out it stands all the way up, and from that how thick the
        // skin is a little below the horn, past the horn a little above.
        func roll(_ root: Double) throws -> (thick: Float, hugs: Bool) {
            var s = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)], radius: Double(r), strength: 0.5, symmetry: [])
            (s.shape.root, s.shape.flutes, s.shape.vary) = (root, 0, 0)
            let m = try Self.ball.stroked(s, detail: 0.015)
            #expect(m.quality.closed && m.quality.pieces == 1 && m.quality.smallestAngle >= 14.9)
            let out = stride(from: Float(0.103), through: 0.13, by: 0.0005).compactMap { y -> Float? in
                let ring = m.positions.filter { abs($0.y - y) < 0.0005 }.map { ($0.x * $0.x + $0.z * $0.z).squareRoot() }
                return ring.isEmpty ? nil : ring.reduce(0, +) / Float(ring.count)
            }
            // Where it falls in the most is the horn's edge.
            var drop = 4, least = Float.infinity
            for i in 4..<(out.count - 8) {
                let fall = out[i + 2] - out[i - 2]
                if fall < least { (drop, least) = (i, fall) }
            }
            let horn = out[drop + 8], skin = out[max(0, drop - 8)..<drop].max() ?? 0
            let above = out[drop..<(drop + 8)].min() ?? 0
            return (skin - horn, above > horn - r * 0.05)
        }
        let some = try roll(0.4), most = try roll(0.9)
        #expect(most.thick > r * 0.24 && most.thick < r * 0.5, "\(most)")
        #expect(some.thick < most.thick * 0.9, "\(some) \(most)")
        #expect(some.hugs && most.hugs)
    }

    @Test("The roll round one horn's foot never pushes the horn beside it")
    func cuffLeavesHorns() throws {
        // The first lies over the place the second grows from.
        var first = SculptStroke(brush: .horn, path: [Vec3(-0.03, 0.095, 0), Vec3(-0.012, 0.116, 0), Vec3(0.016, 0.127, 0)], radius: 0.012, strength: 0.5, symmetry: [])
        var second = SculptStroke(brush: .horn, path: [Vec3(0.018, 0.098, 0), Vec3(0.036, 0.13, 0), Vec3(0.06, 0.16, 0)], radius: 0.014, strength: 0.5, symmetry: [])
        (first.shape.root, second.shape.root) = (0.4, 0.8)
        let one = try Self.ball.stroked(first, detail: 0.004), two = try one.stroked(second, detail: 0.004)
        #expect(two.quality.closed)
        let grown = try #require(one.grown), after = SculptBins(two.positions, cell: 0.002)
        // The outer half of the first horn: every point of it is still there.
        let tip = one.positions.indices.filter { grown[$0] == 2 && one.positions[$0].x > -0.01 }.map { one.positions[$0] }
        #expect(tip.count > 50, "\(tip.count)")
        let moved = tip.filter { p in !after.any(near: p) { sculptLength(two.positions[$0] - p) < 0.0004 } }.count
        #expect(moved == 0, "\(moved) of \(tip.count) points of the first horn moved")
    }

    @Test("A bent horn's rings turn evenly: no bands round it")
    func bentHornIsSmooth() throws {
        let line = (0...3).map { k -> SIMD3<Float> in let a = Float(k) / 3 * .pi / 2; return SIMD3(0.1 * sin(a), 0.1 * (1 - cos(a)), 0) }
        let m = try #require(SculptSpike(line: line, radius: 0.02, vary: 0).mesh(detail: 0.002)), e = SculptEditMesh(m)
        // Along its outside, from ring to ring, the way it faces never jumps.
        var most: Float = 0
        for t in m.triangles {
            for (a, b) in [(Int(t.x), Int(t.y)), (Int(t.y), Int(t.z)), (Int(t.z), Int(t.x))] where a < b {
                let p = m.positions[a], q = m.positions[b]
                guard p.z > 0.004, p.x > 0.02, p.x < 0.07, sculptLength(q - p) > 0 else { continue }
                let two = e.sharing(a, b).map { n -> SIMD3<Float> in let v = e.normal(ofTriangle: n); return v / max(sculptLength(v), 1e-12) }
                if two.count == 2 { most = max(most, acos(max(-1, min(1, sculptDot(two[0], two[1])))) * 180 / .pi) }
            }
        }
        #expect(most < 13, "a turn of \(most) degrees")
    }

    @Test("Skin laid round a horn stops at it: the horn stays as it was, the skin beside it is covered")
    func skinStopsAtHorn() throws {
        var horn = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)], radius: 0.012, strength: 0.5, symmetry: [])
        horn.shape.flutes = 0
        horn.shape.vary = 0
        var skin = Self.stroke(.pebbles, size: 0.006, radius: 0.045)
        skin.symmetry = []
        let bare = try Self.ball.stroked(horn, detail: 0.015)
        let both = try Self.ball.stroked([horn, skin], detail: 0.015) { _, e in e }
        #expect(both.quality.closed)
        func wide(_ m: SculptMesh, _ y: Float) -> Float { m.positions.filter { abs($0.y - y) < 0.002 }.map { max(abs($0.x), abs($0.z)) }.max() ?? 0 }
        for y in [Float(0.13), 0.15, 0.17] { #expect(abs(wide(bare, y) - wide(both, y)) < 0.0004, "at \(y)") }
        #expect(both.positions.contains { $0.y > 0.08 && $0.y < 0.1 && sculptLength($0) > 0.1007 && abs($0.x) < 0.045 })
    }

    @Test("Skin stops at a horn or a tooth with no root as well: what stands on its own foot is as firm", arguments: [SculptBrush.horn, .spikes])
    func skinStopsAtRootless(brush: SculptBrush) throws {
        var horn = SculptStroke(brush: brush, path: brush == .horn ? [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)] : [Vec3(0, 0.1, 0)], radius: 0.012, strength: 0.5, symmetry: [])
        (horn.shape.vary, horn.shape.root, horn.shape.swell) = (0, 0, 1)
        if brush == .spikes { horn.shape.length = 0.05 }
        // An area laid by eye from the side: the horn stands in front of some of it.
        var skin = SculptStroke(brush: .pebbles, path: [Vec3(-0.03, 0.08, 0.05), Vec3(0.03, 0.08, 0.05)], radius: 0.02, symmetry: [])
        (skin.shape.size, skin.through, skin.more) = (0.006, Vec3(0, 0, -1), [[Vec3(-0.02, 0.15, 0), Vec3(0.02, 0.15, 0)]])
        let bare = try Self.ball.stroked(horn, detail: 0.004), both = try bare.stroked(skin, detail: 0.004)
        let after = SculptBins(both.positions, cell: 0.002), tall = bare.positions.filter { $0.y > 0.106 }
        #expect(tall.count > 100, "\(tall.count)")
        let moved = tall.filter { p in !after.any(near: p) { sculptLength(both.positions[$0] - p) < 0.0002 } }.count
        #expect(moved < tall.count / 50, "\(moved) of \(tall.count) points moved")
    }

    @Test("Beside a horn pebbles gather smaller and longer along it; beside soft skin they take no notice")
    func gathersAtHorn() throws {
        func seats(after first: SculptStroke) throws -> [SculptHide.Seat] {
            var skin = Self.stroke(.pebbles, size: 0.006, radius: 0.045)
            skin.symmetry = []
            skin.shape.vary = 0
            var edit = SculptEditMesh(Self.ball)
            try edit.lay(first, detail: 0.015, last: false)
            var run = SculptBrushRun(stroke: skin, target: Float(skin.target(detail: 0.015)))
            run.setFrames(edit, at: SIMD3(0, 0.09, -0.045), reach: 0.1)
            run.dabs(&edit)
            return run.hide?.seats ?? []
        }
        var horn = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)], radius: 0.012, strength: 0.5, symmetry: [])
        horn.shape.flutes = 0
        horn.shape.vary = 0
        func off(_ s: SculptHide.Seat) -> Float { (s.at.x * s.at.x + s.at.z * s.at.z).squareRoot() }
        func mean(_ s: [SculptHide.Seat]) -> Float { s.map(\.size).reduce(0, +) / Float(max(s.count, 1)) }
        let grown = try seats(after: horn)
        let near = grown.filter { off($0) < 0.021 }, far = grown.filter { off($0) > 0.04 }
        #expect(near.count > 5 && far.count > 5, "\(near.count) and \(far.count)")
        #expect(mean(near) < mean(far) * 0.85, "\(mean(near)) and \(mean(far))")
        #expect((near.map(\.long).max() ?? 1) > 1.3)
        #expect(far.allSatisfy { $0.long < 1.05 })
        var soft = Self.stroke(.pebbles, size: 0.006, radius: 0.012)
        soft.symmetry = []
        let beside = try seats(after: soft)
        #expect(!beside.isEmpty && beside.allSatisfy { $0.long == 1 })
    }

    @Test("No pebble sits half under what was there before: beside a plate, a horn or skin they leave no slivers", arguments: [0.007, 0.01])
    func noSlivers(size: Double) throws {
        var horn = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0), Vec3(0, 0.2, 0)], radius: 0.012, strength: 0.5, symmetry: [])
        horn.shape.flutes = 0
        var soft = Self.stroke(.pebbles, size: 0.006, radius: 0.016)
        soft.symmetry = []
        let plate = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.014, strength: 0.6, symmetry: [])
        for first in [horn, soft, plate] {
            var skin = Self.stroke(.pebbles, size: size, radius: 0.03)
            skin.symmetry = []
            var edit = SculptEditMesh(Self.ball)
            try edit.lay(first, detail: 0.015, last: false)
            let taken = edit.positions.indices.filter { !edit.deadPoint[$0] && edit.isSkinned($0) && !edit.isClimbed($0) && edit.neighbours($0).contains { !edit.isSkinned($0) } }.map { edit.positions[$0] }
            var run = SculptBrushRun(stroke: skin, target: Float(skin.target(detail: 0.015)))
            run.setFrames(edit, at: SIMD3(0, 0.09, -0.045), reach: 0.1)
            run.dabs(&edit)
            let seats = run.hide?.seats ?? []
            #expect(seats.count > 8, "\(first.brush): \(seats.count)")
            let slivers = seats.filter { s in taken.contains { sculptLength($0 - s.at) < s.size * 0.24 } }
            #expect(slivers.isEmpty, "\(first.brush): \(slivers.count) of \(seats.count), sizes \(slivers.map(\.size)), off \(slivers.map { s in taken.map { sculptLength($0 - s.at) }.min() ?? 0 })")
        }
    }

    @Test("A strip too narrow for any pebble, far from the nearest one, stays where it was")
    func narrowStrip() throws {
        // Two bands of plates with a slot between them.
        func band(_ x: Double) -> SculptStroke {
            let path = stride(from: -0.05, through: 0.05, by: 0.01).map { z in Vec3(x, (0.01 - x * x - z * z).squareRoot(), z) }
            var s = SculptStroke(brush: .pebbles, path: path, radius: 0.013, strength: 0.4, symmetry: [])
            s.shape.size = 0.02
            return s
        }
        var skin = Self.stroke(.pebbles, size: 0.012, radius: 0.05)
        skin.symmetry = []
        let m = try Self.ball.stroked([band(-0.0145), band(0.0145), skin], detail: 0.015) { _, e in e }
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9, "a corner of \(m.quality.smallestAngle)")
        let far = m.positions.map { sculptLength($0) }
        #expect((far.min() ?? 0) > 0.095 && (far.max() ?? 1) < 0.108, "\(far.min() ?? 0) to \(far.max() ?? 0)")
    }

    @Test("Skin with nowhere left to lie changes nothing, and the next stroke still works")
    func noRoom() throws {
        let first = Self.stroke(.pebbles, size: 0.01, radius: 0.05), again = Self.stroke(.pebbles, size: 0.01, radius: 0.02)
        let once = try Self.ball.stroked(first, detail: 0.015), twice = try Self.ball.stroked([first, again], detail: 0.015) { _, e in e }
        #expect(twice.quality.closed)
        #expect(abs((once.positions.map(\.y).max() ?? 0) - (twice.positions.map(\.y).max() ?? 1)) < 0.0004)
    }

    @Test("Fine skin laid over plates marks them; laid the usual way it leaves them alone")
    func overPlates() throws {
        let plate = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.02, strength: 0.6, symmetry: [])
        var folds = Self.stroke(.wrinkles, size: 0.003, radius: 0.014)
        folds.strength = 0.5
        let bare = try Self.ball.stroked(plate, detail: 0.015)
        /// How far they moved the middle of the plate.
        func moved(_ over: Bool) throws -> Float {
            folds.shape.over = over
            let m = try Self.ball.stroked([plate, folds], detail: 0.015) { _, e in e }
            #expect(m.quality.closed)
            return Self.apart(m, bare)
        }
        let marked = try moved(true), left = try moved(false)
        #expect(marked > 0.0004 && left < 0.0002, "\(marked) and \(left)")
    }

    @Test("A plate much finer than the skin it stands on has full triangles all the way out", arguments: [0.004, 0.006, 0.008, 0.012])
    func finePlate(radius: Double) throws {
        let m = try Self.ball.stroked(SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: radius, strength: 0.8, symmetry: []), detail: 0.015)
        if let t = m.triangles.min(by: { corner(m, $0) < corner(m, $1) }) {
            let at = [t.x, t.y, t.z].map { m.positions[Int($0)] }
            print("[fine] radius \(radius): \(corner(m, t)) at \(at.map { sculptLength($0 - SIMD3(0, 0.1, 0)) }), sides \(sculptLength(at[0] - at[1])) \(sculptLength(at[1] - at[2])) \(sculptLength(at[2] - at[0]))")
        }
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9, "a corner of \(m.quality.smallestAngle)")
    }

    private func corner(_ m: SculptMesh, _ t: SIMD3<UInt32>) -> Double {
        SculptEditMesh.smallestCorner(m.positions[Int(t.x)], m.positions[Int(t.y)], m.positions[Int(t.z)])
    }

    @Test("Plates told which way to lean are studs: round behind, drawn to a point ahead")
    func studs() throws {
        var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.014, strength: 0.8, symmetry: [])
        s.shape.lean = Vec3(1, 0, 0)
        s.shape.vary = 0
        s.shape.root = 0
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9)
        let raised = m.positions.filter { $0.y > 0 && sculptLength($0) > 0.101 }
        // How wide it is across, near its back and near its point.
        func across(_ x: Float) -> Float { let r = raised.filter { abs($0.x - x) < 0.0012 }.map { abs($0.z) }; return r.max() ?? 0 }
        #expect(across(-0.006) > across(0.012) * 1.35, "\(across(-0.006)) and \(across(0.012))")
        #expect((raised.map(\.x).max() ?? 0) > -(raised.map(\.x).min() ?? 0) * 1.05)
    }

    @Test("A stud's point and a bead that wanders are whole, not cut off where the brush ends")
    func notCutOff() throws {
        /// The tallest wall there is right along the brush's rim.
        func step(_ change: (inout SculptStroke) -> Void) throws -> (rim: Float, high: Float, ahead: Float) {
            var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.014, strength: 0.8, symmetry: [])
            change(&s)
            let m = try Self.ball.stroked(s, detail: 0.015)
            #expect(m.quality.closed && m.quality.smallestAngle >= 14.9)
            var tall: Float = 0
            for t in m.triangles {
                for (i, j) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                    let a = m.positions[Int(i)], b = m.positions[Int(j)]
                    guard a.y > 0.05, b.y > 0.05 else { continue }
                    let out = [a, b].map { sculptLength($0 / sculptLength($0) * 0.1 - SIMD3(0, 0.1, 0)) }
                    guard abs(out[0] - 0.014) < 0.0012, abs(out[1] - 0.014) < 0.0012 else { continue }
                    tall = max(tall, abs(sculptLength(a) - sculptLength(b)))
                }
            }
            let up = m.positions.filter { $0.y > 0 }
            return (tall, up.map { sculptLength($0) - 0.1 }.max() ?? 0, up.filter { sculptLength($0) > 0.1006 }.map(\.x).max() ?? 0)
        }
        let stud = try step { $0.shape.lean = Vec3(1, 0, 0); $0.shape.vary = 0; $0.shape.root = 0.7 }
        #expect(stud.ahead > 0.0155, "its point ends \(stud.ahead) ahead")
        #expect(stud.rim < stud.high * 0.25, "a wall of \(stud.rim) on a stud \(stud.high) tall")
        for seed in [1, 2, 3] {
            let bead = try step { $0.shape.vary = 1; $0.shape.seed = seed }
            #expect(bead.rim < bead.high * 0.25, "a wall of \(bead.rim) on a bead \(bead.high) tall")
        }
    }

    @Test("A stud grows out of the skin behind and stands free ahead; later skin climbs its foot")
    func studGrowsOut() throws {
        func laid(_ root: Double) throws -> SculptMesh {
            var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.014, strength: 0.8, symmetry: [])
            s.shape.lean = Vec3(1, 0, 0)
            s.shape.vary = 0
            s.shape.root = root
            return try Self.ball.stroked(s, detail: 0.015)
        }
        func height(_ m: SculptMesh, _ x: Float) -> Float {
            m.positions.filter { $0.y > 0 && abs($0.x - x) < 0.0008 && abs($0.z) < 0.002 }.map { sculptLength($0) - 0.1 }.max() ?? 0
        }
        let grown = try laid(1), set = try laid(0)
        #expect(grown.quality.closed && grown.quality.smallestAngle >= 14.9)
        #expect(height(grown, -0.0115) < height(set, -0.0115) * 0.6, "\(height(grown, -0.0115)) and \(height(set, -0.0115))")
        #expect(abs(height(grown, 0.012) - height(set, 0.012)) < 0.0008)
        #expect(height(grown, 0.006) > height(grown, -0.008) * 1.5)
        // Pebbles laid next run up onto it, with no groove down to the skin
        // between; a stud set on the skin is parted from them by one.
        func lowest(_ root: Double) throws -> Float {
            var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.1, 0)], radius: 0.014, strength: 0.8, symmetry: [])
            s.shape.lean = Vec3(1, 0, 0)
            s.shape.vary = 0
            s.shape.root = root
            var skin = Self.stroke(.pebbles, size: 0.004, radius: 0.03)
            skin.symmetry = []
            let m = try Self.ball.stroked([s, skin], detail: 0.015) { _, e in e }
            #expect(m.quality.closed)
            return stride(from: Float(-0.013), through: -0.007, by: 0.0005).map { height(m, $0) }.min() ?? 0
        }
        let climbed = try lowest(1), parted = try lowest(0)
        #expect(climbed > 0.0003, "\(climbed) beside \(parted)")
    }

    @Test("A stud on a sharp edge fades as the surface drops away under it, and is not sliced off round the back", arguments: [0.0, 0.8])
    func studOnAnEdge(root: Double) throws {
        // A ball smaller than the stud: past a right angle lies its underside.
        let small = SculptMesh(positions: Self.ball.positions.map { $0 * 0.12 }, triangles: Self.ball.triangles)
        var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.012, 0)], radius: 0.014, strength: 0.8, symmetry: [])
        s.shape.lean = Vec3(1, 0, 0)
        s.shape.vary = 0
        s.shape.root = root
        let m = try small.stroked(s, detail: 0.002)
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9, "\(m.quality.smallestAngle)")
        let high = (m.positions.map { sculptLength($0) }.max() ?? 0) - 0.012
        let under = (m.positions.filter { $0.y < 0 }.map { sculptLength($0) }.max() ?? 0) - 0.012
        #expect(high > 0.004, "stands \(high)")
        #expect(under < high * 0.12, "\(under) of \(high) is still there underneath")
    }

    /// A row of plates over the top of a ball.
    static func plates(_ z: Double = 0, vary: Double = 0.7) -> SculptStroke {
        var s = SculptStroke(brush: .pebbles, path: stride(from: -0.04, through: 0.04, by: 0.01).map { Vec3($0, (0.01 - $0 * $0 - z * z).squareRoot(), z) }, radius: 0.012, strength: 0.85, symmetry: [])
        (s.shape.size, s.shape.vary, s.shape.flat) = (0.02, vary, 0.4)
        s.detail = 0.0006
        return s
    }

    @Test("The gap between two plates of a row has a floor the whole way across, not one that saws up and down")
    func plateGaps() throws {
        let m = try Self.ball.stroked(Self.plates(), detail: 0.002)
        #expect(m.quality.closed)
        let high = (m.positions.map { sculptLength($0) }.max() ?? 0) - 0.1
        #expect(high > 0.003, "stands \(high)")
        // Slices along the row: each finds how low the gaps get in it.
        var low = [Float](repeating: .infinity, count: 24)
        for p in m.positions where p.y > 0 && abs(p.x) < 0.025 && abs(p.z) < 0.006 {
            let k = min(23, Int((p.z + 0.006) / 0.0005))
            low[k] = min(low[k], sculptLength(p) - 0.1)
        }
        let worst = (low.max() ?? 0) - (low.min() ?? 0)
        #expect(worst < high * 0.06, "\(worst) of \(high)")
    }

    @Test("Bare ground the brush crossed but no plate stands on is still bare: small scales fill in right up to the plates")
    func bareRoundPlates() throws {
        let rowed = try Self.ball.stroked(Self.plates(), detail: 0.002)
        let grown = try #require(rowed.grown)
        let up = rowed.positions.map { sculptLength($0) - 0.1 }, high = up.max() ?? 0
        let plates = rowed.positions.indices.filter { up[$0] > high * 0.1 }.map { rowed.positions[$0] }
        let bins = SculptBins(plates, cell: 0.003)
        func isBeside(_ p: SIMD3<Float>) -> Bool { bins.any(near: p) { sculptLength(plates[$0] - p) < 0.003 } }
        let taken = rowed.positions.indices.filter { grown[$0] > 0 && up[$0] < high * 0.02 && !isBeside(rowed.positions[$0]) }.count
        #expect(taken == 0, "\(taken) points of ground away from any plate are taken")
        // Beside the last plate, where the row's line runs on past it.
        let bare = rowed.positions.filter { $0.y > 0 && abs($0.z) < 0.01 && abs($0.x) < 0.05 && !isBeside($0) }
        #expect(bare.count > 10, "\(bare.count) points of bare ground")
        var small = Self.stroke(.pebbles, size: 0.003, radius: 0.02)
        small.path = Self.plates().path
        small.symmetry = []
        let filled = try rowed.stroked(small, detail: 0.002)
        #expect(filled.quality.closed)
        let scales = filled.positions.filter { $0.y > 0.08 && sculptLength($0) - 0.1 > 0.0002 }
        let over = SculptBins(scales, cell: 0.002)
        let share = Float(bare.filter { p in over.any(near: p) { sculptLength(scales[$0] - p) < 0.002 } }.count) / Float(max(bare.count, 1))
        #expect(share > 0.8, "\(share) of it filled")
    }

    @Test("A plate laid against another row sinks to it, and is not sliced off along it")
    func plateAgainstPlates() throws {
        let both = try Self.ball.stroked(Self.plates(-0.008, vary: 0), detail: 0.002).stroked(Self.plates(0.009, vary: 0), detail: 0.002)
        #expect(both.quality.closed)
        // How steep the triangles are where the second meets the first.
        var climbs: [Float] = []
        for t in both.triangles {
            let a = both.positions[Int(t.x)], b = both.positions[Int(t.y)], c = both.positions[Int(t.z)], mid = (a + b + c) / 3
            guard mid.y > 0, abs(mid.x) < 0.02, mid.z > 0, mid.z < 0.008 else { continue }
            let n = sculptCross(b - a, c - a), up = sculptDot(n, mid) / max(sculptLength(n) * sculptLength(mid), 1e-20)
            climbs.append(up > 0.01 ? (1 / (up * up) - 1).squareRoot() : 100)
        }
        climbs.sort()
        let steep = climbs.isEmpty ? 100 : climbs[climbs.count * 97 / 100]
        #expect(steep < 20, "\(steep)")
    }

    @Test("A plate over a dent in the skin rises whole, and does not fold over itself")
    func plateOverDent() throws {
        var dent = SculptStroke(brush: .crease, path: [-0.03, -0.015, 0, 0.015, 0.03].map { Vec3(0.006, (0.01 - $0 * $0).squareRoot(), $0) }, radius: 0.008, strength: 1, symmetry: [])
        dent.detail = 0.001
        let dented = try Self.ball.stroked(dent, detail: 0.002), m = try dented.stroked(Self.plates(), detail: 0.002)
        #expect(m.quality.closed)
        func under(_ m: SculptMesh) -> Int {
            m.triangles.filter { t in
                let a = m.positions[Int(t.x)], b = m.positions[Int(t.y)], c = m.positions[Int(t.z)]
                return a.y > 0.05 && sculptDot(sculptCross(b - a, c - a), a) < 0
            }.count
        }
        #expect(under(m) <= under(dented), "\(under(m)) triangles face back into it, \(under(dented)) before the plates")
    }

    @Test("Fine triangles laid on a coarse round form lie on its curve, not on its flats")
    func curvedSplits() throws {
        func dip(curved: Bool) -> Float {
            var edit = SculptEditMesh(Self.ball)
            let all = Array(edit.positions.indices), rest = edit.positions.map { sculptLength($0) }.min() ?? 0
            edit.refine(all, detail: 0.002, ease: false, curved: curved)
            return rest - (edit.positions.indices.filter { !edit.deadPoint[$0] }.map { sculptLength(edit.positions[$0]) }.min() ?? 0)
        }
        let flat = dip(curved: false), round = dip(curved: true)
        #expect(flat > 0.0002, "\(flat)")
        #expect(round < flat * 0.4, "\(round) of \(flat)")
    }

    @Test("Beads told to be taller than they are long still stand in one row")
    func tallBeads() throws {
        let path = [Vec3(0, 0.0866, -0.05), Vec3(0, 0.1, 0), Vec3(0, 0.0866, 0.05)]
        var s = SculptStroke(brush: .pebbles, path: path, radius: 0.012, strength: 0.6, symmetry: [])
        s.shape.size = 0.012
        s.shape.vary = 0
        #expect(!s.isRow)
        s.shape.wide = 1.6
        #expect(s.isRow)
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed)
        // Across the row there is one plate and no groove.
        let top = Self.ridge(m, from: -0.004, to: 0.004, at: 0)
        #expect(!top.isEmpty)
        let across = m.positions.filter { $0.y > 0 && abs($0.z) < 0.03 && sculptLength($0) > 0.1015 }.map { abs($0.x) }.max() ?? 0
        #expect(across > 0.008, "\(across)")
    }

    @Test("Pebbles drawn by hand with a point are studs that follow the stroke")
    func studsByHand() throws {
        var desk = SculptDesk()
        desk.tool = .pebbles
        desk.settings[.point, .pebbles] = 1
        desk.settings[.width, .pebbles] = 1.4
        #expect(SculptExtra.of(.pebbles).contains(.point) && SculptExtra.of(.pebbles).contains(.width))
        func laid(_ point: Double) throws -> SculptMesh {
            var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.0866, -0.05), Vec3(0, 0.1, 0), Vec3(0, 0.0866, 0.05)], radius: 0.01, strength: 0.8, symmetry: [])
            s.shape.size = 0.02
            s.shape.vary = 0
            s.shape.point = point
            return try Self.ball.stroked(s, detail: 0.015)
        }
        let studs = try laid(1), plates = try laid(0)
        #expect(studs.quality.closed && Self.apart(studs, plates) > 0.001)
    }

    @Test("Flat pebbles are plates with a fine crack between, round ones beads with a wide gully")
    func cracked() throws {
        func share(_ flat: Double) throws -> Float {
            var s = Self.stroke(.pebbles, size: 0.012, radius: 0.04)
            s.shape.flat = flat
            s.shape.vary = 0
            let m = try Self.ball.stroked(s, detail: 0.015)
            #expect(m.quality.closed)
            // How much of it stands nearly as high as it gets.
            let h = m.positions.filter { $0.y > 0 && abs($0.x) < 0.015 && abs($0.z) < 0.02 }.map { sculptLength($0) - 0.1 }.sorted()
            let top = h[h.count * 95 / 100]
            return Float(h.filter { $0 > top * 0.8 }.count) / Float(h.count)
        }
        let plates = try share(1), beads = try share(0)
        #expect(plates > beads * 1.3, "\(plates) of the plates, \(beads) of the beads")
    }

    @Test("Lines worn across a row of plates cut them, and go no deeper than the plates")
    func wornPlates() throws {
        var s = SculptStroke(brush: .pebbles, path: [Vec3(0, 0.0866, -0.05), Vec3(0, 0.1, 0), Vec3(0, 0.0866, 0.05)], radius: 0.01, strength: 0.6, symmetry: [])
        s.shape.size = 0.02
        s.shape.vary = 0
        let plain = try Self.ball.stroked(s, detail: 0.015)
        s.shape.flutes = 5
        let worn = try Self.ball.stroked(s, detail: 0.015)
        #expect(worn.quality.closed)
        // The lines are in the middle plate, and nothing stands over it.
        #expect(Self.apart(worn, plain) > 0.0004, "\(Self.apart(worn, plain))")
        #expect((worn.positions.filter { $0.y > 0.08 }.map { sculptLength($0) }.min() ?? 0) > 0.0985)
    }

    @Test("A curve drawn with a handful of points is a curve, and a sharp turn a corner")
    func curves() {
        let ring = (0..<7).map { Vec3(cos(Double($0) * .pi / 6), sin(Double($0) * .pi / 6), 0) }
        let (path, at) = SculptStroke.curved(ring)
        #expect(path.allSatisfy { abs($0.length - 1) < 0.02 }, "\(path.map(\.length).min() ?? 0)")
        #expect(path.first == ring.first && path.last == ring.last && at.last == 6 && at.count == path.count)
        let square = SculptStroke.curved([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 1, 0)]).path
        #expect(square.allSatisfy { abs($0.y) < 1e-9 || abs($0.x - 1) < 1e-9 })
        #expect(SculptStroke.curved([Vec3(0, 0, 0), Vec3(1, 0, 0)]).path.count == 2)
    }

    @Test("Lines along a horn are deep at its root and gone at its tip")
    func flutes() throws {
        var spike = SculptSpike(line: [SIMD3(0, 0, 0), SIMD3(0, 0.1, 0)], radius: 0.02)
        spike.flutes = 10
        let m = try #require(spike.mesh(detail: 0.004))
        #expect(m.quality.closed && m.quality.smallestAngle >= 14.9)
        spike.flutes = 0
        let plain = try #require(spike.mesh(detail: 0.004))
        func spread(_ m: SculptMesh, _ y: Float) -> Float {
            // One ring of it: every point of it lies as far along.
            let at = m.positions.map(\.y).min { abs($0 - y) < abs($1 - y) } ?? y
            let ring = m.positions.filter { abs($0.y - at) < 1e-5 }.map { sculptLength(SIMD3($0.x, 0, $0.z)) }
            return ((ring.max() ?? 0) - (ring.min() ?? 0)) / max(ring.max() ?? 1, 1e-6)
        }
        #expect(spread(m, 0.02) - spread(plain, 0.02) > 0.05)
        #expect(spread(m, 0.093) - spread(plain, 0.093) < 0.03)
    }

    @Test("Lines on a horn are there a width up from its root, with finer ones between them")
    func linesFromTheRoot() throws {
        var spike = SculptSpike(line: [SIMD3(0, 0, 0), SIMD3(0, 0.12, 0)], radius: 0.02)
        (spike.flutes, spike.vary) = (10, 1)
        let m = try #require(spike.mesh(detail: 0.001))
        #expect(m.quality.closed)
        func ring(_ y: Float) -> [Float] {
            let at = m.positions.map(\.y).min { abs($0 - y) < abs($1 - y) } ?? y
            return m.positions.filter { abs($0.y - at) < 1e-6 }.map { sculptLength(SIMD3($0.x, 0, $0.z)) }
        }
        /// How much is cut away all round, a share of its thickness.
        func cut(_ r: [Float]) -> Float { let most = r.max() ?? 1; return r.reduce(0) { $0 + most - $1 } / Float(max(r.count, 1)) / most }
        #expect(cut(ring(0.02)) > cut(ring(0.05)) * 0.6, "\(cut(ring(0.02))) of \(cut(ring(0.05)))")
        let r = ring(0.05), n = r.count, most = r.max() ?? 0
        let lines = r.indices.filter { r[$0] < most * 0.996 && r[$0] < r[($0 + 1) % n] && r[$0] <= r[($0 + n - 1) % n] }.count
        #expect(lines > 12, "\(lines) lines")
    }

    @Test("The points of a horn wander with its lines, so no line steps from one column of triangles to the next")
    func linesKeepToTheirPoints() throws {
        var spike = SculptSpike(line: [SIMD3(0, 0, 0), SIMD3(0, 0.12, 0)], radius: 0.02)
        (spike.flutes, spike.vary) = (24, 1)
        let m = try #require(spike.mesh(detail: 0.001))
        #expect(m.quality.closed && m.quality.smallestAngle > 8, "\(m.quality.smallestAngle)")
        // Grown on a sculpt, what is thin of it is mended with the rest.
        var grown = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0.01, 0.15, 0), Vec3(0.03, 0.2, 0)], radius: 0.02, strength: 0.4, symmetry: [])
        (grown.shape.flutes, grown.shape.vary) = (24, 1)
        let q = try Self.ball.stroked(grown, detail: 0.002).quality
        #expect(q.closed && q.smallestAngle >= 14.9, "\(q.smallestAngle)")
        // Its rings, one after another as they were laid.
        var rings: [[Float]] = [[]], y = Float.infinity
        for p in m.positions {
            if abs(p.y - y) > 1e-6 { rings.append([]) }
            y = p.y
            rings[rings.count - 1].append(sculptLength(SIMD3(p.x, 0, p.z)))
        }
        func floors(_ r: [Float]) -> Set<Int> {
            let n = r.count, most = r.max() ?? 0
            return Set(r.indices.filter { r[$0] < most * 0.98 && r[$0] <= r[($0 + 1) % n] && r[$0] <= r[($0 + n - 1) % n] })
        }
        var kept = 0, all = 0
        for (a, b) in zip(rings, rings.dropFirst()) where a.count == b.count && a.count > 24 {
            let one = floors(a), two = floors(b)
            kept += one.intersection(two).count
            all += one.count
        }
        #expect(all > 200)
        #expect(Double(kept) > Double(all) * 0.985, "\(kept) of \(all)")
    }

    @Test("The last mend leaves a horn as fine as it grew: no edge joined, no hollow pressed where its lines run out")
    func mendLeavesTheHorn() throws {
        var spike = SculptSpike(line: [SIMD3(0, 0.097, 0), SIMD3(0.008, 0.118, 0), SIMD3(0.013, 0.141, 0)], radius: 0.0197)
        (spike.flutes, spike.vary, spike.seed) = (24, 0.8, 3)
        let m = try #require(spike.mesh(detail: 0.003))
        var edit = SculptEditMesh(Self.ball)
        let piece = edit.append(m)
        edit.mendRound(piece.points, detail: 0.003)
        let moved = zip(piece.points, m.positions).filter { p, q in edit.deadPoint[p] || sculptLength(edit.positions[p] - q) > 1e-7 }.map(\.1)
        // Its buried end and its very tip close to a point, and may be mended there.
        let seen = moved.filter { $0.y > 0.097 && $0.y < 0.139 }
        #expect(seen.isEmpty, "\(seen.count) of \(m.positions.count) points moved, from \(seen.map(\.y).min() ?? 0) to \(seen.map(\.y).max() ?? 0); \(moved.count) in all")
    }

    @Test("A swollen horn rolls under close to the skin: a round lip over a narrow foot, never a long neck")
    func swellRollsUnder() throws {
        var spike = SculptSpike(line: [SIMD3(0, 0, 0), SIMD3(0, 0.12, 0)], radius: 0.02, vary: 0)
        spike.swell = 1
        let m = try #require(spike.mesh(detail: 0.0004))
        // The widths at heights told in its own radius.
        func wide(_ at: Float) -> Float { 
            let r = m.positions.filter { abs($0.y - at * 0.02) < 0.0012 }.map { sculptLength(SIMD3($0.x, 0, $0.z)) }
            return r.reduce(0, +) / Float(max(r.count, 1)) / 0.02
        }
        // Narrow where it meets the skin, nearly full a third of its radius up, fullest soon after.
        #expect(wide(0) < 0.72, "\(wide(0))")
        #expect(wide(0.33) > 0.92, "\(wide(0.33))")
        // The lip turns in ever faster, as a ball does: most of it lowest down.
        #expect(wide(0.12) - wide(0) > wide(0.33) - wide(0.12))
        spike.swell = 0
        #expect(try #require(spike.core().first).radius >= 0.02)
    }

    @Test("A horn drawn by hand is one piece however many moves drew it")
    func hornByHand() throws {
        let live = SculptLive(Self.ball, detail: 0.015)
        try live.begin(SculptBrushTests.stroke(.horn, [], radius: 0.015, detail: nil), at: Vec3(0, 0.1, 0))
        for k in 1...12 { live.move(to: Vec3(0, 0.1 + 0.008 * Double(k), 0.004 * Double(k))) }
        #expect(try live.end())
        #expect(live.mesh.quality.closed && live.mesh.quality.pieces == 1)
        #expect((live.mesh.positions.map(\.y).max() ?? 0) > 0.185)
    }

    // MARK: Told by an agent, and by hand

    @Test("An agent's step says it all, and a wrong value is refused in words")
    func steps() throws {
        func read(_ json: String) throws -> Result<ModelerStep, AgentToolError> {
            AgentTools.strokeStep(try #require(JSONDecoder().decode(AgentJSON.self, from: Data(json.utf8)).objectValue))
        }
        let whole = #"{"stroke":"scales","paths":[[[0,1,0],[0,2,0]],[[1,1,0],[1,2,0]]],"through":[0,0,-1],"radius":0.1,"size":[0.02,0.04],"wide":2,"vary":0.3,"seed":4,"over":true}"#
        guard case .success(.sculpt(.stroke(let s, _))) = try read(whole) else { Issue.record("refused"); return }
        #expect(s.path.count == 2 && s.more.count == 1 && s.through == Vec3(0, 0, -1))
        #expect(s.shape.size == 0.04 && s.shape.along == [0.5, 1] && s.shape.wide == 2 && s.shape.vary == 0.3 && s.shape.seed == 4 && s.shape.over == true)
        for bad in [#""size":0"#, #""wide":20"#, #""vary":2"#, #""lean":[0,0,0]"#, #""ridges":-1"#, #""through":[1]"#, #""spacing":0"#, #""over":2"#] {
            guard case .failure = try read(#"{"stroke":"spikes","path":[[0,1,0]],"radius":0.1,\#(bad)}"#) else { Issue.record("\(bad) was let through"); continue }
        }
    }

    @Test("A full horn leaves the skin narrow and swells out over it; a plain one only narrows")
    func swell() throws {
        func widths(_ swell: Float) throws -> [Float] {
            var spike = SculptSpike(line: [.zero, SIMD3(0, 0.03, 0), SIMD3(0, 0.06, 0)], radius: 0.02, vary: 0)
            spike.swell = swell
            let m = try #require(spike.mesh(detail: 0.0015))
            return [Float(0), 0.015, 0.057].map { y in m.positions.filter { abs($0.y - y) < 0.0012 }.map { sculptLength(SIMD3($0.x, 0, $0.z)) }.max() ?? 0 }
        }
        let plain = try widths(0), full = try widths(1)
        #expect(plain[0] > plain[1], "\(plain)")
        #expect(full[1] > full[0] * 1.15 && full[1] > plain[1] * 1.05, "\(full) beside \(plain)")
        // Both still end in a point.
        #expect(full[2] < 0.004, "\(full[2])")
        var s = SculptStroke(brush: .horn, path: [Vec3(0, 0.1, 0), Vec3(0, 0.15, 0.01), Vec3(0, 0.19, 0.03)], radius: 0.02, symmetry: [])
        s.shape.swell = 1
        s.shape.root = 0.15
        let m = try Self.ball.stroked(s, detail: 0.015)
        #expect(m.quality.closed && m.quality.pieces == 1 && m.quality.smallestAngle >= 14.9)
    }

    @Test("In hand, scales are a share of the ring and as fine as they are small")
    func desk() throws {
        var d = SculptDesk()
        d.take(.scales)
        #expect(SculptExtra.of(.scales).map { $0.title(for: .scales) } == ["Scale Size", "Scale Width", "Variety", "Over Skin"] && SculptExtra.of(.draw).isEmpty)
        let s = try #require(d.stroke(metresPerPoint: 0.001, detail: 0.02))
        #expect(abs((s.shape.size ?? 0) - s.radius / 3) < 1e-9)
        #expect((s.detail ?? 1) < 0.0012)
        d.settings[.size, .scales] = 0.3
        d.settings[.vary, .scales] = 4
        d.settings[.width, .scales] = 3
        let big = try #require(d.stroke(metresPerPoint: 0.001, detail: 0.02))
        #expect(abs((big.shape.size ?? 0) - 0.03) < 1e-9 && big.shape.vary == 1 && big.shape.wide == 3)
        d.take(.spikes)
        #expect(abs((d.stroke(metresPerPoint: 0.001)?.shape.length ?? 0) - 0.03) < 1e-9)
        d.take(.horn)
        #expect(d.stroke(metresPerPoint: 0.001)?.shape.flutes == 12)
        for tool in SculptTool.allCases {
            for extra in SculptExtra.of(tool) {
                #expect(extra.range.contains(extra.standard(for: tool)) && extra.title(for: tool).count <= 30)
            }
        }
        // Settings saved before these were there still open.
        let old = try JSONDecoder().decode(SculptBrushSettings.self, from: Data(#"{"size":40,"strength":0.5,"falloff":"smooth"}"#.utf8))
        #expect(old[.lines, .horn] == 12)
    }
}

/// What a sculpt's own numbers say, however big it is.
@Suite("A sculpt measured")
struct SculptQualityTests {

    /// The plain way: a table of every edge.
    static func slowly(_ m: SculptMesh) -> (open: Int, tangled: Int, smallest: Double, lengths: [Float]) {
        var uses: [SIMD2<UInt32>: (up: Int, down: Int)] = [:]
        var smallest = Double.pi
        for t in m.triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                if a < b { uses[SIMD2(a, b), default: (0, 0)].up += 1 } else { uses[SIMD2(b, a), default: (0, 0)].down += 1 }
            }
            smallest = min(smallest, SculptEditMesh.smallestCorner(m.positions[Int(t.x)], m.positions[Int(t.y)], m.positions[Int(t.z)]))
        }
        return (uses.values.filter { $0.up + $0.down == 1 }.count, uses.values.filter { $0.up + $0.down != 1 && ($0.up != 1 || $0.down != 1) }.count,
                smallest * 180 / .pi, uses.keys.map { sculptLength(m.positions[Int($0.x)] - m.positions[Int($0.y)]) }.sorted())
    }

    @Test("Measured quickly, it is what counting every edge says, sound or torn")
    func asCounted() {
        let sound = SculptBrushTests.ball
        var torn = sound
        torn.triangles.removeSubrange(10..<14)
        torn.triangles.append(torn.triangles[0])
        let last = torn.triangles[40]
        torn.triangles[40] = SIMD3(last.y, last.x, last.z)
        for m in [sound, torn] {
            let q = m.quality, slow = Self.slowly(m)
            #expect(q.openEdges == slow.open && q.tangledEdges == slow.tangled)
            #expect(abs(q.smallestAngle - slow.smallest) < 1e-3)
            #expect(q.shortestEdge == Double(slow.lengths[0]) && q.longestEdge == Double(slow.lengths.last ?? 0))
            #expect(q.typicalEdge == Double(slow.lengths[slow.lengths.count / 2]))
            #expect(q.volume == m.volume)
        }
        #expect(sound.quality.closed && !torn.quality.closed)
        #expect(SculptMesh().quality.volume == 0)
    }
}
