import Foundation
@testable import PhotonzCore
import Testing

/// Rounding the loop round a face whose corners are already round: the round
/// follows each corner's curve at one width, inside the box's own outline
/// (sent back by a second pair of eyes on 2026-12-25: a sharp point on top, a
/// lip over the upright round, and a spike and a loose flap at small sizes).
@Suite("Modeler rounding a loop past rounded corners")
struct ModelerLoopRoundTests {

    static let size = Vec3(2.75, 1.75, 3.75)

    /// The reported box with its uprights softened in order round the top,
    /// and the four edges round its top.
    static func box(_ uprights: [(ModelerSoftening.Shape, Double)]) throws -> (body: ModelerBody, top: [Int], uprights: [Int]) {
        let (w, h, d) = (size.x, size.y, size.z)
        var body = try ModelerSoftenTests.box(w, h, d)
        let at = [Vec3(w, 0, d), Vec3(0, 0, d), Vec3(w, 0, 0), Vec3(0, 0, 0)]
        var ids: [Int] = []
        for (corner, one) in zip(at, uprights) {
            let id = try #require(ModelerSoftenTests.edge(body, corner, corner + Vec3(0, h, 0)))
            try body.soften([id], ModelerSoftening(one.0, size: one.1))
            ids.append(id)
        }
        let ring = [Vec3(0, h, 0), Vec3(w, h, 0), Vec3(w, h, d), Vec3(0, h, d)]
        let top = try (0..<4).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }
        return (body, top, ids)
    }

    typealias Uprights = [(ModelerSoftening.Shape, Double)]
    static let one: Uprights = [(.round, 0.386)]
    static let three: Uprights = [(.round, 0.386), (.round, 0.821), (.bevel, 0.523)]

    /// What is wrong with a body as drawn, in words; empty when it is right:
    /// closed, nothing inside out, and no bigger or smaller than its box.
    static func wrong(_ body: ModelerBody, _ detail: ModelerDetail = .standard) -> [String] {
        let s = body.softened(detail: detail)
        var out: [String] = []
        if !s.isSound || !body.isWhole(s) { out.append("not whole") }
        if !s.dropped.isEmpty { out.append("left sharp \(s.dropped)") }
        if ModelerBody.folds(s) > 0 { out.append("\(ModelerBody.folds(s)) inside out") }
        let sharp = body.vertices.values.map(\.position), drawn = s.triangles.flatMap { [$0.p.0, $0.p.1, $0.p.2] }
        for (name, axis) in [("width", Vec3(1, 0, 0)), ("height", Vec3(0, 1, 0)), ("depth", Vec3(0, 0, 1))] {
            for way in [axis, axis * -1] {
                let past = (drawn.map { $0.dot(way) }.max() ?? 0) - (sharp.map { $0.dot(way) }.max() ?? 0)
                if past > 1e-7 { out.append("\(name) past its outline by \(past)") }
            }
        }
        return out
    }

    static func patches(_ body: ModelerBody, _ detail: ModelerDetail = .standard) -> [(Vec3, Vec3)] {
        body.softened(detail: detail).triangles.flatMap { t -> [(Vec3, Vec3)] in
            if case .corner = t.owner { [(t.p.0, t.n.0), (t.p.1, t.n.1), (t.p.2, t.n.2)] } else { [] }
        }
    }

    // MARK: The loop rounded

    @Test("The loop rounded or bevelled at any size stays inside the box, closed and right way out",
          arguments: [0.02, 0.05, 0.08, 0.1, 0.15, 0.214, 0.3, 0.386, 0.45, 0.523, 0.6, 0.7, 0.82])
    func insideTheBox(r: Double) throws {
        for ups in [Self.one, Self.three] {
            for to in [ModelerSoftening(.round, size: r), ModelerSoftening(.bevel, size: r), ModelerSoftening(.bevel, size: r, segments: 3),
                       ModelerSoftening(.round, size: r, profile: 0.7), ModelerSoftening(.round, size: r, segments: 4)] {
                var (body, top, _) = try Self.box(ups)
                let done = try body.soften(top, to)
                #expect(done.clamped.isEmpty)
                for detail in [ModelerDetail.coarse, .standard] { #expect(Self.wrong(body, detail) == [], "\(ups.count) uprights, \(to)") }
            }
        }
    }

    @Test("A smaller round follows the corner's curve at one width: a true ring, with a curved corner left on top",
          arguments: [0.05, 0.1, 0.214, 0.38])
    func ring(r: Double) throws {
        var (body, top, uprights) = try Self.box(Self.one)
        try body.soften(top, ModelerSoftening(.round, size: r))
        let big = 0.386, middle = Vec3(Self.size.x - big, Self.size.y - r, Self.size.z - big)
        let patch = Self.patches(body)
        #expect(!patch.isEmpty)
        for (p, n) in patch {
            let out = Vec3(p.x - middle.x, 0, p.z - middle.z)
            let core = middle + out.normalized * (big - r)
            #expect(abs((p - core).length - r) < 1e-9)
            #expect(n.dot((p - core).normalized) > 0.999_99)
        }
        // The top's curved corner is an arc of the radius left.
        let face = try ModelerSeenPickingTests.face(body, Vec3(0, 1, 0))
        let arcs = try #require(body.seenSides(face)).sides.compactMap { side -> Double? in
            if case .arc(_, let radius, _, _) = side.curve { radius } else { nil }
        }
        #expect(arcs.count == 1 && abs(arcs[0] - (big - r)) < 1e-9)
        #expect(ModelerSoftenTests.measure(body).worstSeam < 0.1)
        #expect(body.softening(of: uprights[0])?.size == 0.386, "the upright is as it was")
        // The volume worked out by hand: the ring's own section swept round.
        let k = 1 - Double.pi / 4, (w, h, d) = (Self.size.x, Self.size.y, Self.size.z)
        let area = w * d - big * big * k
        let slices = 2000
        var volume = area * (h - r)
        for i in 0..<slices {
            let up = r * (Double(i) + 0.5) / Double(slices), inset = r - (r * r - up * up).squareRoot()
            let left = big - inset
            volume += ((w - 2 * inset) * (d - 2 * inset) - left * left * k) * r / Double(slices)
        }
        #expect(abs(ModelerSoftenTests.measure(body, detail: .exact).volume - volume) < 2e-4)
    }

    @Test("Bigger than the corner: the corner's round runs up between the two and dies out, smooth all the way", arguments: [0.45, 0.6, 0.8])
    func diesOut(r: Double) throws {
        var (body, top, _) = try Self.box(Self.one)
        try body.soften(top, ModelerSoftening(.round, size: r))
        #expect(ModelerSoftenTests.measure(body).worstSeam < 0.1)
        // Every place on it is on a ball of the corner's radius touching both rounds.
        let small = 0.386, (w, h, d) = (Self.size.x, Self.size.y, Self.size.z)
        for (p, n) in Self.patches(body) {
            let c = p - n * small
            #expect(abs(hypot(c.x - (w - r), c.y - (h - r)) - (r - small)) < 1e-6)
            #expect(abs(hypot(c.z - (d - r), c.y - (h - r)) - (r - small)) < 1e-6)
        }
    }

    @Test("Any corners, any sizes, on a box and on slanted plans: always inside, closed and right way out")
    func anyCorners() throws {
        var random = ComboRandom(seed: 20_261_225)
        let plans: [[Vec3]] = [
            [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(3, 0, 2), Vec3(0, 0, 2)],
            [Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(3, 0, 2.5), Vec3(1, 0, 2.5)],
            [Vec3(1, 0, 0), Vec3(3, 0, 0), Vec3(4, 0, 1.7), Vec3(3, 0, 3.4), Vec3(1, 0, 3.4), Vec3(0, 0, 1.7)],
            [Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 2), Vec3(2, 0, 2), Vec3(2, 0, 4), Vec3(0, 0, 4)],
        ]
        for run in 0..<160 {
            let plan = plans[run % plans.count]
            var body = ModelerBody()
            let f = try body.draw(.polygon(plan), on: .plane(.ground))
            _ = try body.pushPull(f, by: 1.5)
            var said = "run \(run):"
            for p in plan where Bool.random(using: &random) {
                let to = ModelerSoftening(Bool.random(using: &random) ? .round : .bevel, size: Double.random(in: 0.05...0.6, using: &random))
                try body.soften([try #require(ModelerSoftenTests.edge(body, p, p + Vec3(0, 1.5, 0)))], to)
                said += " \(to.word) \(to.size)"
            }
            let up = Vec3(0, 1.5, 0)
            let top = try plan.indices.map { try #require(ModelerSoftenTests.edge(body, plan[$0] + up, plan[($0 + 1) % plan.count] + up)) }
            let r = Double.random(in: 0.02...0.55, using: &random)
            let to = ModelerSoftening(Bool.random(using: &random) ? .round : .bevel, size: r)
            do { try body.soften(top, to) } catch { continue }
            #expect(Self.wrong(body) == [], "\(said), the loop \(to.word) \(r)")
        }
    }

    @Test("One edge rounded bigger than the bevel beside it never lands torn", arguments: [1, 3])
    func neverTorn(steps: Int) throws {
        var (body, top, _) = try Self.box([])
        let up = try #require(ModelerSoftenTests.edge(body, Vec3(2.75, 0, 3.75), Vec3(2.75, 1.75, 3.75)))
        try body.soften([up], ModelerSoftening(.bevel, size: 0.4, segments: steps))
        #expect(try body.soften([top[1]], ModelerSoftening(.round, size: 0.6)).clamped.isEmpty)
        for detail in [ModelerDetail.coarse, .standard] { #expect(body.isWhole(body.softened(detail: detail))) }
    }

    // MARK: What is picked after

    /// Steps landed the way the app lands them.
    static func land(_ steps: [ModelerStep], _ s: inout ModelerSession) throws {
        var body = s.body
        try body.run(steps)
        s.replaceBody(body)
    }

    static func rounded(_ ups: Uprights, _ r: Double, mode: ModelerPickKind? = .edge) throws -> ModelerSession {
        let (body, _, _) = try Self.box(ups)
        var s = ModelerSeenPickingTests.session(body, mode)
        s.pickLoop(ModelerSeenPickingTests.ray(Vec3(1.4, 6, 1.9), Vec3(1.4, 1.75, 3.745)))
        let steps = try #require(s.softenSteps(ModelerSoftening(.round, size: r)))
        try Self.land(steps, &s)
        return s
    }

    @Test("Rounded, the loop is one band: its rounds and the piece at each corner lit, counted as rounds", arguments: [0.1, 0.214, 0.6])
    func band(r: Double) throws {
        for ups in [Self.one, Self.three] {
            let s = try Self.rounded(ups, r)
            let corners = s.picker.soft?.surfacesSeen.compactMap { if case .corner(let v) = $0 { v } else { nil } } ?? []
            let lit = s.litSurfaces
            #expect(corners.count == ups.count)
            for v in corners { #expect(lit.contains("Corner\(v)")) }
            #expect(lit.count == 4 + ups.count, "\(lit)")
            #expect(ModelerPickFacts.countText(s.picks, parts: s.pickedParts, in: s.picker, mode: s.pickMode) == "4 rounds")
            #expect(s.softMix?.edges.count == 4)
        }
    }

    @Test("The loop inside the band runs along the curve left on top, and a double click finds it")
    func innerLoop() throws {
        var s = try Self.rounded(Self.one, 0.1)
        s.pickLoop(ModelerSeenPickingTests.ray(Vec3(1.4, 6, 1.9), Vec3(1.4, 1.75, 3.645)))
        #expect(ModelerSeenPickingTests.closes(s.pickMarks().edges))
        let want = 2 * (2.55 + 3.55) - 2 * 0.286 + Double.pi / 2 * 0.286
        #expect(abs(try ModelerSeenPickingTests.several(s).length - want) < 0.002)
    }

    // MARK: Edges softened differently

    @Test("A loop of a round, a bevel and two sharp edges reads as mixed, and a size typed keeps each its own shape")
    func mixed() throws {
        let (body, top, ups) = try Self.box([(.round, 0.386), (.round, 0.2), (.bevel, 0.523)])
        var s = ModelerSeenPickingTests.session(body, .edge)
        // The right hand side, between the round and the bevel.
        s.pickLoop(ModelerSeenPickingTests.ray(Vec3(8, 0.9, 1.9), Vec3(2.75, 1.745, 1.9)))
        let mix = try #require(s.softMix)
        #expect(mix.shape == nil && mix.size == nil && mix.isMixed)
        #expect(mix.sizeLabel == "Size of All 4")
        try Self.land(try #require(s.softenSteps(changing: { $0.size = 0.2 })), &s)
        #expect(s.body.softening(of: ups[0]) == ModelerSoftening(.round, size: 0.2))
        #expect(s.body.softening(of: ups[2]) == ModelerSoftening(.bevel, size: 0.2))
        #expect(s.body.softening(of: top[1]) == ModelerSoftening(.round, size: 0.2), "a sharp edge becomes a round")
        #expect(Self.wrong(s.body).isEmpty)
        let now = try #require(s.softMix)
        #expect(now.shape == nil && now.size == 0.2 && now.sizeLabel == "Size")
    }

    @Test("Edges all softened alike read as one, and changing them is one step")
    func alike() throws {
        let s = try Self.rounded(Self.one, 0.1)
        let mix = try #require(s.softMix)
        #expect(!mix.isMixed && mix.shape == .round && mix.size == 0.1 && mix.sizeLabel == "Size")
        #expect(s.softenSteps(changing: { $0.size = 0.15 })?.count == 1)
    }
}
