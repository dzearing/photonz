import Foundation
import Testing
@testable import PhotonzCore

/// Masks: painted onto a sculpt, they keep strokes off what they cover, are
/// inverted, blurred and cleared, and an area of one becomes a shell.
struct SculptMaskTests {

    static let ball = SculptBrushMarksTests.ball, ballRadius = SculptBrushMarksTests.ballRadius

    /// The ball masked over the cap facing z, `radius` wide.
    static func masked(_ radius: Double = 0.06, on m: SculptMesh = ball) throws -> SculptMesh {
        try m.stroked(SculptStroke(brush: .mask, path: [Vec3(0, 0, ballRadius)], radius: radius, strength: 1, symmetry: []), detail: 0.008)
    }

    static func maskAt(_ m: SculptMesh, _ p: Vec3) -> Double {
        let q = SIMD3(Float(p.x), Float(p.y), Float(p.z))
        let i = m.positions.indices.min { sculptLength(m.positions[$0] - q) < sculptLength(m.positions[$1] - q) } ?? 0
        return Double(m.mask?[i] ?? 0) / 255
    }

    @Test("The mask's edge runs smooth beside a long stroke, never frayed by the dabs after it")
    func smoothEdge() throws {
        let ball = try SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.5, parent: nil)], mirror: false).skin(detail: 0.03)
        let path = (0...20).map { i -> Vec3 in
            let x = -0.25 + 0.025 * Double(i)
            return Vec3(x, 0, (0.25 - x * x).squareRoot())
        }
        let m = try ball.stroked(SculptStroke(brush: .mask, path: path, radius: 0.075, strength: 1, symmetry: []), detail: 0.03)
        let mask = try #require(m.mask)
        // The line where it is half masked, against a capsule's outline.
        var length = 0.0
        for t in m.triangles {
            let c = [Int(t.x), Int(t.y), Int(t.z)]
            var ends: [SIMD3<Float>] = []
            for i in 0..<3 {
                let a = c[i], b = c[(i + 1) % 3]
                guard (mask[a] >= 128) != (mask[b] >= 128) else { continue }
                let share = (127.5 - Float(mask[a])) / (Float(mask[b]) - Float(mask[a]))
                ends.append(m.positions[a] + (m.positions[b] - m.positions[a]) * share)
            }
            if ends.count == 2 { length += Double(sculptLength(ends[1] - ends[0])) }
        }
        let ideal = 2 * 2 * asin(0.25 / 0.5) * 0.5 + 2 * Double.pi * 0.075 * 0.85
        #expect(length / ideal < 1.04, "\(length) for \(ideal)")
    }

    @Test("The mask brush marks the surface, moves none of it, and Option takes the mark away")
    func paints() throws {
        let m = try Self.masked()
        #expect(Self.maskAt(m, Vec3(0, 0, 0.1)) == 1)
        #expect(Self.maskAt(m, Vec3(0, 0, -0.1)) == 0)
        for p in m.positions { #expect(abs(sculptLength(p) - 0.1) < 0.0009, "moved to \(sculptLength(p))") }
        #expect(m.quality.closed && m.quality.smallestAngle >= 15, "\(m.quality.smallestAngle)")
        let off = try m.stroked(SculptStroke(brush: .mask, path: [Vec3(0, 0, 0.1)], radius: 0.09, strength: 1, invert: true, symmetry: []), detail: 0.008)
        #expect(off.mask == nil, "a mask with nothing left in it is no mask")
    }

    @Test("Going over a place twice masks it no more than once, and strength is how much")
    func holdsAtStrength() throws {
        var m = Self.ball
        for _ in 0..<3 { m = try m.stroked(SculptStroke(brush: .mask, path: [Vec3(0, 0, 0.1)], radius: 0.05, strength: 0.5, symmetry: []), detail: 0.008) }
        #expect(abs(Self.maskAt(m, Vec3(0, 0, 0.1)) - 0.5) < 0.01)
    }

    @Test("No brush moves what is wholly masked", arguments: SculptBrush.allCases.filter { $0 != .mask && $0 != .opening })
    func protects(_ brush: SculptBrush) throws {
        let m = try Self.masked()
        let path = brush.drags ? [Vec3(0, 0.03, 0.095), Vec3(0, 0.09, 0.16)] : (0...12).map { i -> Vec3 in
            let a = Double(i) / 12 * 2 - 1
            return Vec3(0, 0.1 * sin(a), 0.1 * cos(a))
        }
        var stroke = SculptStroke(brush: brush, path: path, radius: 0.04, strength: 1, symmetry: [])
        // Skin is far finer than this sculpt left to itself; masked triangles
        // are never remade to meet it.
        if brush.isSkin { stroke.detail = 0.006 }
        let after = try m.stroked(stroke, detail: 0.008)
        // Every point wholly masked is where it was.
        let was = Set(zip(m.positions, m.mask ?? []).filter { $0.1 == 255 }.map(\.0))
        let now = Set(after.positions)
        #expect(!was.isEmpty && was.isSubset(of: now), "\(was.subtracting(now).count) of \(was.count) masked points moved")
        #expect(after != m || brush == .smooth || brush == .flatten || brush == .polish || brush == .trim || brush == .clay, "\(brush) did nothing at all")
        let q = after.quality
        #expect(q.closed && q.smallestAngle >= 12, "smallest corner \(q.smallestAngle)")
        #expect(after.mask?.count == after.positions.count)
    }

    @Test("Invert swaps what is covered; Blur softens its edge and leaves the middle; Clear takes it away")
    func changes() throws {
        let m = try Self.masked()
        let turned = m.masked(.invert)
        #expect(Self.maskAt(turned, Vec3(0, 0, 0.1)) == 0 && Self.maskAt(turned, Vec3(0, 0, -0.1)) == 1)
        #expect(turned.masked(.invert).mask == m.mask)
        #expect(Self.ball.masked(.invert).mask?.allSatisfy { $0 == 255 } == true)
        let soft = m.masked(.blur)
        func between(_ s: SculptMesh) -> Int { s.mask?.filter { $0 > 12 && $0 < 243 }.count ?? 0 }
        #expect(between(soft) > between(m) * 5 / 4, "\(between(m)) then \(between(soft))")
        #expect(Self.maskAt(soft, Vec3(0, 0, 0.1)) > 0.95)
        #expect(m.masked(.clear).mask == nil)
    }

    @Test("A mask is stored with its sculpt, and a sculpt without one stores as it did")
    func stores() throws {
        let m = try Self.masked()
        let back = try JSONDecoder().decode(SculptMesh.self, from: JSONEncoder().encode(m))
        #expect(back == m && back.mask == m.mask)
        let plain = try #require(String(data: JSONEncoder().encode(Self.ball), encoding: .utf8))
        #expect(!plain.contains("mask"))
    }

    @Test("A stroke drawn live is kept off the mask, and what is drawn again says how masked it is")
    func live() throws {
        let live = SculptLive(Self.ball, detail: 0.008)
        _ = live.everything()
        try live.begin(SculptStroke(brush: .mask, path: [], radius: 0.05, strength: 1, symmetry: []), at: Vec3(0, 0, 0.1))
        #expect(try live.end())
        #expect(live.takeChanges().points.contains { $0.mask == 255 })
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.03, strength: 1, symmetry: []), at: Vec3(0, 0, 0.1))
        #expect(try live.end())
        #expect(live.mesh.positions.allSatisfy { sculptLength($0) < 0.101 })
    }

    // MARK: Extract

    @Test("A masked area becomes a closed shell of its thickness, standing on the surface, with a smooth rim")
    func extracts() throws {
        let m = try Self.masked(0.06)
        let shell = try m.extracted(thickness: 0.006, detail: 0.008)
        let q = shell.quality
        #expect(q.closed && q.pieces == 1 && q.smallestAngle >= 15, "closed \(q.closed), \(q.pieces) pieces, \(q.smallestAngle)")
        let far = shell.positions.map { Double(sculptLength($0)) }
        #expect(abs((far.max() ?? 0) - 0.106) < 0.0012, "out to \(far.max() ?? 0)")
        #expect((far.min() ?? 0) > 0.0975 && (far.min() ?? 0) < 0.1, "in to \(far.min() ?? 0)")
        // The rim is a circle round z: how far out its points stand hardly
        // varies. A rim along the ball's own triangles wanders by one of them.
        var outer: [Int: Float] = [:]
        for p in shell.positions where sculptLength(p) > 0.1 {
            let turn = Double(atan2(p.y, p.x)) / (2 * Double.pi) + 0.5
            outer[Int(turn * 40), default: 0] = max(outer[Int(turn * 40)] ?? 0, (p.x * p.x + p.y * p.y).squareRoot())
        }
        let wide = (outer.values.max() ?? 0) - (outer.values.min() ?? 0)
        #expect(outer.count >= 38 && wide < 0.002, "the rim wanders \(wide)")
        #expect(shell.mask == nil)
    }

    @Test("Extract with nothing masked, or everything, or no thickness says so")
    func extractRefusals() throws {
        #expect(throws: SculptError.self) { try Self.ball.extracted(thickness: 0.005, detail: 0.008) }
        #expect(throws: SculptError.self) { try Self.masked().extracted(thickness: 0, detail: 0.008) }
        // All of it masked is a skin round the whole ball.
        let all = try Self.ball.masked(.invert).extracted(thickness: 0.006, detail: 0.008)
        #expect(all.quality.closed)
    }

    // MARK: Steps

    @Test("model_solid paints a mask, extracts it into a part of its own and clears it")
    func steps() throws {
        let call = AgentTools.sculptStep(["stroke": "mask", "path": .array([.array([.number(0), .number(0), .number(0.1)])]), "radius": .number(0.05), "strength": .number(1), "symmetry": "none"])
        guard case .success(let paint)? = call else { Issue.record("\(String(describing: call))"); return }
        guard case .success(let lift)? = AgentTools.sculptStep(["extract": .number(0.006), "name": "Helmet"]) else { Issue.record("extract"); return }
        guard case .success(let clear)? = AgentTools.sculptStep(["mask": "clear"]) else { Issue.record("mask"); return }
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.1, parent: nil)], mirror: false), detail: 0.008)
        _ = try body.run([paint, lift, clear])
        #expect(body.sculpts?.count == 2 && body.sculpts?[id]?.mesh.mask == nil)
        let taken = body.takeExtracted()
        #expect(taken.map(\.name) == ["Helmet"] && body.sculpts?.count == 1 && taken.first?.body.sculpts?.count == 1)
        guard case .failure? = AgentTools.sculptStep(["mask": "sideways"]) else { Issue.record("a mask step takes invert, blur or clear"); return }
    }
}
