import Foundation
@testable import PhotonzCore
import Testing

/// Two softened edges meeting at a corner whose third edge is sharp: the
/// smaller runs straight on until the bigger cuts it off, and what is left of
/// the bigger ends on the flat face (found by a second pair of eyes on
/// 2026-12-26: Make Sharp on one piece of a rounded loop left the top jutting
/// out past the rounded and the bevelled corner with nothing under it).
@Suite("Modeler rounds running out where the next edge is sharp")
struct ModelerRunOutTests {

    static let (w, h, d) = (1.75, 1.5, 3.5)

    /// The reported box: uprights rounded 0.386 and 0.7, a third bevelled
    /// 0.523, and the four edges round its top (front, right, back, left).
    static func reported(_ uprights: [(ModelerSoftening.Shape, Double)] = [(.round, 0.386), (.round, 0.7), (.bevel, 0.523)])
        throws -> (body: ModelerBody, top: [Int], uprights: [Int]) {
        var body = try ModelerSoftenTests.box(w, h, d)
        var ids: [Int] = []
        for (at, one) in zip([Vec3(0, 0, d), Vec3(w, 0, d), Vec3(w, 0, 0), Vec3(0, 0, 0)], uprights) {
            let id = try #require(ModelerSoftenTests.edge(body, at, at + Vec3(0, h, 0)))
            try body.soften([id], ModelerSoftening(one.0, size: one.1))
            ids.append(id)
        }
        let ring = [Vec3(0, h, d), Vec3(w, h, d), Vec3(w, h, 0), Vec3(0, h, 0)]
        return (body, try (0..<4).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }, ids)
    }

    /// How far a drawn point stands in what a softened edge has cut away: the
    /// most any does. Worked out from the edge's own size, not the drawing.
    static func overhang(_ body: ModelerBody, _ detail: ModelerDetail = .standard) -> Double {
        let points = body.softened(detail: detail).triangles.flatMap { [$0.p.0, $0.p.1, $0.p.2] }
        var worst = 0.0
        for (id, s) in body.softenings ?? [:] {
            guard let g = body.softGeometry(id, s), g.isOutside else { continue }
            let middle = (g.wL + g.wR).normalized, half = g.theta / 2, long = (g.b - g.a).length
            // A rounded inside corner fills the end of the edge that runs into
            // it, and the round runs round the fill there.
            func filled(_ v: Int) -> Double {
                (body.softenings ?? [:]).compactMap { body.softGeometry($0.key, $0.value) }
                    .filter { !$0.isOutside && ($0.start == v || $0.end == v) }.map(\.setback).max() ?? 0
            }
            let from = filled(g.start), to = long - filled(g.end)
            for p in points {
                let off = p - g.a, across = off - g.d * off.dot(g.d)
                // Beside the edge and behind both its faces: not off past its
                // ends, nor another part of the body out in front of a wall.
                guard off.dot(g.d) > from - 1e-9, off.dot(g.d) < to + 1e-9,
                      off.dot(g.nL) < 1e-9, off.dot(g.nR) < 1e-9 else { continue }
                if s.shape == .bevel, s.segments ?? 1 == 1 {
                    worst = max(worst, g.setback * cos(half) - across.dot(middle))
                } else if s.shape == .round, s.profile == 0.5, s.matchesBend != true {
                    // In the wedge between where the round leaves each face.
                    let centre = middle * (g.radius / sin(half)), out = across - centre
                    if across.dot(g.wL) < g.setback, across.dot(g.wR) < g.setback { worst = max(worst, out.length - g.radius) }
                }
            }
        }
        return worst
    }

    static func wrong(_ body: ModelerBody) -> [String] {
        [ModelerDetail.coarse, .standard].flatMap { detail in
            var out = ModelerLoopRoundTests.wrong(body, detail)
            let over = overhang(body, detail)
            if over > 1e-7 { out.append("juts out \(over) over a corner that is cut away") }
            return out
        }
    }

    static func sharpened(_ ids: [Int], _ body: ModelerBody) throws -> ModelerBody {
        var body = body
        try body.run([.soften(.ids(ids), nil)])
        return body
    }

    // MARK: As reported

    @Test("One piece of the rounded loop made sharp: the top follows the round and the bevel, nothing juts out",
          arguments: [0.02, 0.08, 0.15, 0.3, 0.38])
    func makeSharp(r: Double) throws {
        var (body, top, uprights) = try Self.reported()
        try body.soften(top, ModelerSoftening(.round, size: r))
        for i in 0..<4 {
            let now = try Self.sharpened([top[i]], body)
            #expect(Self.wrong(now) == [], "edge \(i) sharp, \(r)")
            #expect(now.softening(of: top[i]) == nil)
            #expect(uprights.map { now.softening(of: $0)?.size } == [0.386, 0.7, 0.523])
        }
        // The two beside the bevel at once, as its corner piece picks them.
        #expect(Self.wrong(try Self.sharpened([top[1], top[2]], body)) == [])
    }

    @Test("One straight top edge between a rounded and a bevelled corner, at the size Round gives it and every other: it ends at the corners, and too big is held to the largest that fits",
          arguments: [0.386, 0.7], ModelerSoftening.Shape.allCases)
    func oneEdge(corner: Double, shape: ModelerSoftening.Shape) throws {
        // The edge clicked runs from the round to the bevel.
        let (body, top, uprights) = try Self.reported([(.round, corner == 0.7 ? 0.386 : 0.7), (.round, corner), (.bevel, 0.523)])
        let edge = top[1]
        let most = try #require(body.largestSoftSize(edge, shape: shape, together: [edge]))
        // A quarter of the most is what the panel's Round starts at.
        for size in [most * 0.25, 0.1, 0.02, corner - 0.001, corner, corner + 0.001, 0.523, most * 0.75, most * 0.999] where size <= most {
            var now = body
            try now.run([.soften(.ids([edge]), ModelerSoftening(shape, size: size))])
            let said: Comment = "\(shape) \(size) beside \(corner)"
            #expect(Self.wrong(now) == [], said)
            #expect(Combo.unpicked(ModelerPicker(now)) == [], said)
            #expect(uprights.map { now.softening(of: $0) } == uprights.map { body.softening(of: $0) }, said)
        }
        var now = body
        let result = try now.soften([edge], ModelerSoftening(shape, size: most * 3))
        #expect(result.clamped[edge] == now.softening(of: edge)?.size, "says what it was held to")
        #expect(Self.wrong(now) == [], "\(shape) held to the largest beside \(corner)")
    }

    @Test("The top's outline runs along the round and the bevel beside the sharp edge")
    func outline() throws {
        var (body, top, _) = try Self.reported()
        try body.soften(top, ModelerSoftening(.round, size: 0.08))
        let now = try Self.sharpened([top[1]], body)
        let face = try ModelerSeenPickingTests.face(now, Vec3(0, 1, 0))
        let sides = try #require(now.seenSides(face)).sides
        // The big round's own curve, and the ring left inside the small one's.
        let radii = sides.compactMap { side -> Double? in
            if case .arc(_, let r, _, _) = side.curve { r } else { nil }
        }.sorted()
        try #require(radii.count == 2)
        #expect(abs(radii[0] - (0.386 - 0.08)) < 1e-6 && abs(radii[1] - 0.7) < 1e-6)
        #expect(sides.contains { abs($0.start.0 - $0.end.0) > 0.4 && abs($0.start.1 - $0.end.1) > 0.4 && { if case .line = $0.curve { true } else { false } }($0) }, "the bevel's own slanted line")
    }

    @Test("The volume is the box less what each edge cuts, counted once where they cross")
    func volume() throws {
        // One top edge rounded beside one rounded upright.
        for (R, r) in [(0.7, 0.08), (0.7, 0.3), (0.2, 0.5), (0.4, 0.4), (0.3, 0.299)] {
            var (body, top, _) = try Self.reported([(.round, R)])
            try body.soften([top[0]], ModelerSoftening(.round, size: r))
            func inset(_ depth: Double, _ s: Double) -> Double { depth >= s ? 0 : s - (s * s - (s - depth) * (s - depth)).squareRoot() }
            // Slices level with the front: each loses the top strip and the
            // upright's, less the corner both take.
            let n = 20_000, far = max(R, r)
            var lost = 0.0
            for i in 0..<n {
                let depth = far * (Double(i) + 0.5) / Double(n), a = inset(depth, r), b = inset(depth, R)
                lost += (Self.w * a + Self.h * b - a * b) * far / Double(n)
            }
            #expect(abs(ModelerSoftenTests.measure(body, detail: .exact).volume - (Self.w * Self.h * Self.d - lost)) < 2e-4, "\(R) and \(r)")
            #expect(Self.wrong(body) == [], "\(R) and \(r)")
        }
    }

    // MARK: Every kind, every size

    static let kinds: [ModelerSoftening] = [.init(.round, size: 1), .init(.bevel, size: 1), .init(.bevel, size: 1, segments: 3),
                                            .init(.round, size: 1, profile: 0.7), .init(.round, size: 1, segments: 4),
                                            .init(.round, size: 1, matchesBend: true)]

    @Test("Any two kinds and sizes at a corner with a sharp third edge: closed, inside, picked, nothing jutting out")
    func everyKind() throws {
        for up in Self.kinds {
            for along in Self.kinds {
                for (a, b) in [(0.4, 0.1), (0.1, 0.4), (0.3, 0.3), (0.3, 0.29)] {
                    var (body, top, _) = try Self.reported([])
                    let upright = try #require(ModelerSoftenTests.edge(body, Vec3(Self.w, 0, Self.d), Vec3(Self.w, Self.h, Self.d)))
                    var (x, y) = (up, along)
                    (x.size, y.size) = (a, b)
                    try body.soften([upright], x)
                    try body.soften([top[0]], y)
                    let said: Comment = "\(x) beside \(y)"
                    #expect(Self.wrong(body) == [], said)
                    #expect(Combo.unpicked(ModelerPicker(body)) == [], said)
                }
            }
        }
    }

    @Test("Any plan, any corners, any edges of the loop sharp: inside, closed, right way out")
    func anyPlan() throws {
        var random = ComboRandom(seed: 20_261_226)
        let plans: [[Vec3]] = [
            [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(3, 0, 2), Vec3(0, 0, 2)],
            [Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(3, 0, 2.5), Vec3(1, 0, 2.5)],
            [Vec3(1, 0, 0), Vec3(3, 0, 0), Vec3(4, 0, 1.7), Vec3(3, 0, 3.4), Vec3(1, 0, 3.4), Vec3(0, 0, 1.7)],
            [Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 2), Vec3(2, 0, 2), Vec3(2, 0, 4), Vec3(0, 0, 4)],
        ]
        for run in 0..<200 {
            let plan = plans[run % plans.count]
            var body = ModelerBody()
            _ = try body.pushPull(try body.draw(.polygon(plan), on: .plane(.ground)), by: 1.5)
            var said = "run \(run):"
            for p in plan where Double.random(in: 0...1, using: &random) < 0.7 {
                let to = ModelerSoftening(Bool.random(using: &random) ? .round : .bevel, size: Double.random(in: 0.05...0.6, using: &random))
                try body.soften([try #require(ModelerSoftenTests.edge(body, p, p + Vec3(0, 1.5, 0)))], to)
                said += " \(p.x),\(p.z) \(to.word) \(to.size)"
            }
            let up = Vec3(0, 1.5, 0)
            let top = try plan.indices.map { try #require(ModelerSoftenTests.edge(body, plan[$0] + up, plan[($0 + 1) % plan.count] + up)) }
            let to = ModelerSoftening(Bool.random(using: &random) ? .round : .bevel, size: Double.random(in: 0.02...0.55, using: &random))
            do { try body.soften(top, to) } catch { continue }
            let sharp = top.filter { _ in Bool.random(using: &random) }
            guard !sharp.isEmpty, sharp.count < top.count else { continue }
            let was = body
            do { try body.run([.soften(.ids(sharp), nil)]) } catch {
                #expect(body == was, "\(said) refused and changed it")
                Issue.record("\(said), the loop \(to.word) \(to.size), sharp \(sharp.map { top.firstIndex(of: $0) ?? -1 }): \(error)")
                continue
            }
            #expect(Self.wrong(body) == [], "\(said), the loop \(to.word) \(to.size), sharp \(sharp.map { top.firstIndex(of: $0) ?? -1 })")
        }
    }

    @Test("A radius that changes along an edge runs out the same way, beside a plain round and a bevel")
    func changingRadius() throws {
        for (x, y) in [(0.7, 0.1), (0.386, 0.2), (0.15, 0.3)] {
            for shape in ModelerSoftening.Shape.allCases {
                for upright in [true, false] {
                    var (body, top, _) = try Self.reported([])
                    let up = try #require(ModelerSoftenTests.edge(body, Vec3(Self.w, 0, Self.d), Vec3(Self.w, Self.h, Self.d)))
                    let size = upright ? x : y
                    let changing = ModelerSoftening(.round, size: size, radii: [.init(at: 0, radius: size), .init(at: 0.5, radius: size * 0.6), .init(at: 1, radius: size)])
                    try body.soften([up], upright ? changing : ModelerSoftening(shape, size: x))
                    try body.soften([top[0]], upright ? ModelerSoftening(shape, size: y) : changing)
                    for detail in [ModelerDetail.coarse, .standard] {
                        #expect(ModelerLoopRoundTests.wrong(body, detail) == [], "\(shape) \(x) \(y) \(upright)")
                    }
                    // The top stops where the upright's own cut is.
                    let centre = Vec3(Self.w - x, 0, Self.d - x)
                    let over = body.softened(detail: .standard).triangles.flatMap { [$0.p.0, $0.p.1, $0.p.2] }.filter { $0.y > Self.h - 1e-9 }
                        .map { p -> Double in
                            let (a, b) = (p.x - centre.x, p.z - centre.z)
                            guard a > 0, b > 0 else { return 0 }
                            return upright || shape == .round ? hypot(a, b) - x : a + b - x
                        }.max() ?? 0
                    #expect(over < 1e-6, "\(shape) \(x) \(y) \(upright)")
                    #expect(Combo.unpicked(ModelerPicker(body)) == [])
                }
            }
        }
    }

    // MARK: With the other tools

    /// Every edge of `b` softened, a few of them spread over all.
    static func some(_ b: ModelerBody, _ n: Int) -> [Int] {
        let all = (b.softenings ?? [:]).keys.sorted()
        return all.count <= n ? all : (0..<n).map { all[$0 * all.count / n] }
    }

    @Test("Make Sharp on what every other tool leaves, and every other tool on what Make Sharp leaves",
          arguments: [ComboStart.roundedBox, .oneRound, .oneBevel, .twoRounds, .roundedRim])
    func withEveryTool(_ start: ComboStart) throws {
        let base = try start.body()
        for tool in ComboTool.allCases {
            var none: ComboRandom?
            var b = base
            if let step = Combo.step(tool, on: Combo.defaultFace(b), in: b, rng: &none), Combo.run(step, on: &b, picking: false) == .works {
                for e in Self.some(b, 4) {
                    let step = ModelerStep.soften(.ids([e]), nil)
                    var now = b
                    do { try now.run([step]) } catch {
                        // Only half of an edge a line cut in two, whose round
                        // cannot stop part way along: said, and left alone.
                        #expect(now == b)
                        var forced = b
                        forced.unsoften([e])
                        #expect(!forced.softened(detail: .coarse).dropped.isEmpty, "\(start) then \(tool), edge \(e): \(error)")
                        guard let failure = error as? ModelerStepFailure, let reason = failure.reason else { Issue.record("\(error)"); continue }
                        #expect(failure.words.contains("were not made sharp"))
                        #expect(ModelerSession.label(for: reason, of: step) == "The round can't stop there")
                        continue
                    }
                    let picked = tool == .round || tool == .bevel
                    #expect(Combo.problems(now, before: b, step: step, picking: picked) == [], "\(start) then \(tool), edge \(e) sharp")
                    #expect(Self.overhang(now) <= Self.overhang(b) + 1e-7, "\(start) then \(tool), edge \(e) sharp juts out")
                    #expect(now.softening(of: e) == nil && now.softenings?.count ?? 0 == (b.softenings?.count ?? 0) - 1)
                }
            }
            for e in Self.some(base, 3) {
                var sharp = base
                try sharp.run([.soften(.ids([e]), nil)])
                guard let step = Combo.step(tool, on: Combo.defaultFace(sharp), in: sharp, rng: &none) else { continue }
                if case .wrong(let words) = Combo.run(step, on: &sharp, picking: false) { Issue.record("\(start), edge \(e) sharp, then \(tool): \(words)") }
            }
        }
    }
}
