import Foundation
import Testing
@testable import PhotonzCore

/// Round and Bevel (`ModelerSoften.swift`): a hard edge made soft, one edge
/// or many, the corners where softened edges meet blended, and every edge
/// kept as a setting so it can be changed or taken off later.
@Suite("Modeler soften edges")
struct ModelerSoftenTests {

    // MARK: Building

    /// A box from (0,0,0) to (w,h,d).
    static func box(_ w: Double = 1, _ h: Double = 1, _ d: Double = 1) throws -> ModelerBody {
        var body = ModelerBody()
        let f = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(w, 0, 0), Vec3(w, 0, d), Vec3(0, 0, d)]), on: .plane(.ground))
        _ = try body.pushPull(f, by: h)
        return body
    }

    /// The edge from `a` to `b`, either way round.
    static func edge(_ body: ModelerBody, _ a: Vec3, _ b: Vec3) -> Int? {
        body.edges.first { _, e in
            let p = body.position(e.start), q = body.position(e.end)
            return ((p - a).length < 1e-9 && (q - b).length < 1e-9) || ((p - b).length < 1e-9 && (q - a).length < 1e-9)
        }?.key
    }

    // MARK: Measuring

    struct Measure {
        var open: Int
        var insideOut: Int
        var specks: Int
        var volume: Double
        var worstSeam: Double
    }

    /// What the test set asks of every result: closed (open edges), right
    /// way out (triangles facing against their corners' facings), no specks
    /// (triangles under 1e-4 of the model's size), the volume, and the worst
    /// jump in facing, in degrees, across a seam a round meets a face on.
    static func measure(_ body: ModelerBody, detail: ModelerDetail = .standard) -> Measure {
        let s = body.softened(detail: detail)
        let size = body.boundsSize()
        var insideOut = 0, specks = 0
        var volume = 0.0
        for t in s.triangles {
            let g = (t.p.1 - t.p.0).cross(t.p.2 - t.p.0)
            if g.dot(t.n.0 + t.n.1 + t.n.2) < 0 { insideOut += 1 }
            let longest = max((t.p.1 - t.p.0).length, (t.p.2 - t.p.1).length, (t.p.0 - t.p.2).length)
            if longest < size * 1e-4 { specks += 1 }
            volume += t.p.0.dot(t.p.1.cross(t.p.2)) / 6
        }
        // Facings meeting at one point, by what they belong to: a round's
        // and a face's on the line they meet along.
        var at: [ModelerSoftMesh.Key: [(ModelerSoftened.Owner, Vec3)]] = [:]
        for t in s.triangles {
            for (p, n) in [(t.p.0, t.n.0), (t.p.1, t.n.1), (t.p.2, t.n.2)] {
                at[ModelerSoftMesh.key(p), default: []].append((t.owner, n))
            }
        }
        var worst = 0.0
        for (_, list) in at {
            for (o, n) in list {
                guard case .round(let e, _) = o, body.softenings?[e]?.shape == .round else { continue }
                for (o2, n2) in list {
                    guard case .face(let f) = o2 else { continue }
                    // Only the two faces the round runs between meet it
                    // smoothly; a face it ends on meets it at a crease.
                    let uses = body.edgeUses()[e] ?? []
                    guard uses.contains(where: { $0.face == f }) else { continue }
                    let a = acos(max(-1, min(1, n.normalized.dot(n2.normalized)))) * 180 / .pi
                    worst = max(worst, a)
                }
            }
        }
        return Measure(open: s.openEdges, insideOut: insideOut, specks: specks, volume: volume, worstSeam: worst)
    }

    static func expectSound(_ m: Measure, _ comment: Comment? = nil) {
        #expect(m.open == 0, comment)
        #expect(m.insideOut == 0, comment)
        #expect(m.specks == 0, comment)
        #expect(m.worstSeam <= 2, comment)
    }

    // MARK: Today, before

    @Test("A body with nothing softened draws exactly as it did before")
    func nothingSoftenedIsUnchanged() throws {
        let body = try Self.box()
        #expect(body.softenings == nil)
        #expect(body.softened(detail: .standard).triangles.isEmpty)
        #expect(abs(body.volume() - 1) < 1e-9)
    }

    // MARK: (a) one rounded edge

    @Test("(a) One edge of a box rounded: closed, smooth into both faces, the volume a quarter circle less")
    func oneEdgeRounded() throws {
        var body = try Self.box()
        let e = try #require(Self.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        let r = 0.2
        let result = try body.soften([e], ModelerSoftening(.round, size: r))
        #expect(result.edges == [e])
        #expect(result.clamped.isEmpty)
        let m = Self.measure(body, detail: .exact)
        Self.expectSound(m)
        #expect(abs(m.volume - (1 - (1 - .pi / 4) * r * r)) < 1e-5)
        // The body itself is still the sharp box: the round is a setting.
        #expect(body.check().isEmpty)
        #expect(body.faces.count == 6)
        // Every point of the round is the radius from its axis.
        let axisY = 1 - r, axisZ = r
        for t in body.softened(detail: .standard).triangles {
            guard case .round = t.owner else { continue }
            for p in [t.p.0, t.p.1, t.p.2] {
                let d = ((p.y - axisY) * (p.y - axisY) + (p.z - axisZ) * (p.z - axisZ)).squareRoot()
                #expect(abs(d - r) < 1e-9)
            }
        }
    }

    @Test("Bevel is a flat cut of the same reach: a triangle's worth less volume, faceted not smooth")
    func oneEdgeBevelled() throws {
        var body = try Self.box()
        let e = try #require(Self.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        try body.soften([e], ModelerSoftening(.bevel, size: 0.2))
        let m = Self.measure(body)
        Self.expectSound(m)
        #expect(abs(m.volume - (1 - 0.02)) < 1e-9)
        // Two steps: two flat facets.
        try body.soften([e], ModelerSoftening(.bevel, size: 0.2, segments: 2))
        let rounds = body.softened(detail: .standard).triangles.filter { if case .round = $0.owner { true } else { false } }
        #expect(rounds.count == 4)
        Self.expectSound(Self.measure(body))
    }

    // MARK: (b) all twelve

    @Test("(b) All twelve edges rounded: closed, every corner a true piece of sphere, the volume a rounded box's")
    func allTwelveRounded() throws {
        var body = try Self.box(2, 1, 1.5)
        let r = 0.2
        let all = body.softenableEdges()
        #expect(all.count == 12)
        try body.soften(all, ModelerSoftening(.round, size: r))
        let m = Self.measure(body, detail: .exact)
        Self.expectSound(m)
        let a = 2 - 2 * r, b = 1 - 2 * r, c = 1.5 - 2 * r
        let expected = a * b * c + 2 * r * (a * b + b * c + a * c) + .pi * r * r * (a + b + c) + 4.0 / 3 * .pi * r * r * r
        #expect(abs(m.volume - expected) < 2e-4)
        // Corner patches lie on the sphere round the corner's ball.
        let corners = body.softened(detail: .standard).triangles.filter { if case .corner = $0.owner { true } else { false } }
        #expect(!corners.isEmpty)
        for t in corners {
            for p in [t.p.0, t.p.1, t.p.2] {
                let cx = p.x < 1 ? r : 2 - r, cy = p.y < 0.5 ? r : 1 - r, cz = p.z < 0.75 ? r : 1.5 - r
                #expect(abs((p - Vec3(cx, cy, cz)).length - r) < 1e-9)
            }
        }
    }

    @Test("A face picked softens all its edges")
    func aFaceSoftensItsEdges() throws {
        var body = try Self.box()
        let top = try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 && p.origin.y > 0.5 } else { return false }
        }?.key)
        let edges = body.softenableEdges(ofFace: top)
        #expect(edges.count == 4)
        try body.soften(edges, ModelerSoftening(.round, size: 0.1))
        Self.expectSound(Self.measure(body))
    }

    // MARK: (c) one at a time

    @Test("(c) Three edges meeting at a corner softened one at a time: the same as all at once, a sphere at the corner")
    func oneAtATime() throws {
        let start = try Self.box()
        let e1 = try #require(Self.edge(start, Vec3(1, 1, 1), Vec3(0, 1, 1)))
        let e2 = try #require(Self.edge(start, Vec3(1, 1, 1), Vec3(1, 1, 0)))
        let e3 = try #require(Self.edge(start, Vec3(1, 1, 1), Vec3(1, 0, 1)))
        var once = start
        try once.soften([e1, e2, e3], ModelerSoftening(.round, size: 0.25))
        var apart = start
        try apart.soften([e1], ModelerSoftening(.round, size: 0.25))
        Self.expectSound(Self.measure(apart))
        try apart.soften([e2], ModelerSoftening(.round, size: 0.25))
        Self.expectSound(Self.measure(apart))
        try apart.soften([e3], ModelerSoftening(.round, size: 0.25))
        #expect(apart == once)
        let a = Self.measure(apart, detail: .exact), b = Self.measure(once, detail: .exact)
        Self.expectSound(a)
        #expect(abs(a.volume - b.volume) < 1e-12)
        // One edge's eighth of a sphere at the corner.
        let r = 0.25
        let expected = 1 - 3 * (1 - .pi / 4) * r * r * (1 - r) - (r * r * r - .pi / 6 * r * r * r)
        #expect(abs(a.volume - expected) < 1e-5)
    }

    @Test("Two rounds of one size meeting at a corner with the third edge sharp meet in a clean mitre")
    func twoRoundsMitre() throws {
        var body = try Self.box()
        let e1 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(0, 1, 1)))
        let e2 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 1, 0)))
        try body.soften([e1, e2], ModelerSoftening(.round, size: 0.25))
        let m = Self.measure(body)
        Self.expectSound(m)
        #expect(body.softened(detail: .standard).triangles.allSatisfy { if case .corner = $0.owner { false } else { true } })
    }

    @Test("A size per edge: a big round and a small one meeting at a corner still close")
    func mixedSizes() throws {
        var body = try Self.box()
        let e1 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(0, 1, 1)))
        let e2 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 1, 0)))
        let e3 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 0, 1)))
        try body.soften([e1], ModelerSoftening(.round, size: 0.3))
        try body.soften([e2, e3], ModelerSoftening(.round, size: 0.1))
        let m = Self.measure(body)
        #expect(m.open == 0)
        #expect(m.insideOut == 0)
        #expect(m.worstSeam <= 2)
    }

    // MARK: (d) bevel meets round

    @Test("(d) A bevel and a round meeting at one corner close")
    func bevelMeetsRound() throws {
        var body = try Self.box()
        let e1 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(0, 1, 1)))
        let e2 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 1, 0)))
        try body.soften([e1], ModelerSoftening(.round, size: 0.2))
        try body.soften([e2], ModelerSoftening(.bevel, size: 0.2))
        let m = Self.measure(body)
        #expect(m.open == 0)
        #expect(m.insideOut == 0)
        #expect(m.specks == 0)
    }

    @Test("Three bevels at a corner: one flat triangle cuts the corner")
    func threeBevels() throws {
        var body = try Self.box()
        let e1 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(0, 1, 1)))
        let e2 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 1, 0)))
        let e3 = try #require(Self.edge(body, Vec3(1, 1, 1), Vec3(1, 0, 1)))
        try body.soften([e1, e2, e3], ModelerSoftening(.bevel, size: 0.2))
        let m = Self.measure(body)
        Self.expectSound(m)
        let c = 0.2
        let expected = 1 - 3 * (c * c / 2) * (1 - c) - (c * c * c - c * c * c / 6)
        #expect(abs(m.volume - expected) < 1e-9)
    }

    // MARK: (e) curved edges

    @Test("(e) A cylinder's rim is refused for now, with the reason, and nothing changes")
    func curvedRimRefused() throws {
        var body = ModelerBody()
        let f = try body.draw(.circle(centre: .zero, radius: 0.5), on: .plane(.ground))
        _ = try body.pushPull(f, by: 1)
        let rim = try #require(body.edges.first { _, e in
            if case .arc = e.curve { return body.position(e.start).y > 0.5 } else { return false }
        }?.key)
        #expect(body.softenProblem(rim) == "curved edges are not softened yet")
        let before = body
        #expect(throws: ModelerError.self) { try body.soften([rim], ModelerSoftening(size: 0.1)) }
        #expect(body == before)
    }

    // MARK: (f) a hole through a wall

    @Test("(f) The rim of a hole pushed through a wall rounded on both sides")
    func holeRim() throws {
        var body = ModelerBody()
        let f = try body.draw(.polygon([Vec3(0, 0, 0), Vec3(4, 0, 0), Vec3(4, 0, 4), Vec3(0, 0, 4)]), on: .plane(.ground))
        let top = try body.pushPull(f, by: 0.5)
        let inner = try body.draw(.polygon([Vec3(1, 0.5, 1), Vec3(3, 0.5, 1), Vec3(3, 0.5, 3), Vec3(1, 0.5, 3)]), on: .face(top))
        _ = try body.pushPull(inner, by: -0.5)
        #expect(body.check().isEmpty)
        // The hole's edges on the top and the bottom.
        let rim = body.edges.filter { _, e in
            let p = body.position(e.start), q = body.position(e.end)
            let inside = { (v: Vec3) in v.x > 0.5 && v.x < 3.5 && v.z > 0.5 && v.z < 3.5 }
            return inside(p) && inside(q) && abs(p.y - q.y) < 1e-9
        }.map(\.key)
        #expect(rim.count == 8)
        try body.soften(rim, ModelerSoftening(.round, size: 0.1))
        Self.expectSound(Self.measure(body))
        // The hole's own upright edges too.
        try body.soften(body.softenableEdges(ofSolidWith: top), ModelerSoftening(.round, size: 0.1))
        let m = Self.measure(body)
        #expect(m.open == 0)
        #expect(m.insideOut == 0)
    }

    @Test("An inside corner (an L's crease) is filled, adding a quarter circle of material")
    func insideCornerFilled() throws {
        // An L on the ground, pulled up 1.
        var b2 = ModelerBody()
        let f = try b2.draw(.polygon([Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, 1), Vec3(1, 0, 1), Vec3(1, 0, 2), Vec3(0, 0, 2)]),
                            on: .plane(.ground))
        _ = try b2.pushPull(f, by: 1)
        var body = b2
        let crease = try #require(Self.edge(body, Vec3(1, 0, 1), Vec3(1, 1, 1)))
        let before = body.volume()
        try body.soften([crease], ModelerSoftening(.round, size: 0.3))
        let m = Self.measure(body, detail: .exact)
        Self.expectSound(m)
        #expect(abs(m.volume - (before + (1 - .pi / 4) * 0.09)) < 1e-5)
    }

    // MARK: (g) clamped

    @Test("(g) A size too big for the faces is clamped to the largest that fits, and the result says so")
    func clamped() throws {
        var body = try Self.box()
        let e = try #require(Self.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        let result = try body.soften([e], ModelerSoftening(.round, size: 5))
        let size = try #require(result.clamped[e])
        #expect(size < 0.5)
        #expect(size > 0.45)
        #expect(body.softenings?[e]?.size == size)
        Self.expectSound(Self.measure(body))
    }

    // MARK: Editable after

    @Test("A softened edge changes size, switches between round and bevel, and comes off again")
    func editable() throws {
        let start = try Self.box()
        var body = start
        let e = try #require(Self.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        try body.soften([e], ModelerSoftening(.round, size: 0.1))
        try body.soften([e], ModelerSoftening(.round, size: 0.3))
        #expect(body.softening(of: e)?.size == 0.3)
        try body.soften([e], ModelerSoftening(.bevel, size: 0.3))
        #expect(body.softening(of: e)?.shape == .bevel)
        body.unsoften([e])
        #expect(body == start)
    }

    @Test("A flatter or fuller profile moves the round's middle toward the cut or toward the corner")
    func profile() throws {
        var body = try Self.box()
        let e = try #require(Self.edge(body, Vec3(0, 1, 0), Vec3(1, 1, 0)))
        func volume(_ p: Double) throws -> Double {
            try body.soften([e], ModelerSoftening(.round, size: 0.3, profile: p))
            return Self.measure(body, detail: .exact).volume
        }
        let flat = try volume(0.2), round = try volume(0.5), full = try volume(0.8)
        #expect(flat < round)
        #expect(round < full)
        Self.expectSound(Self.measure(body))
    }

    @Test("The softened body survives saving and reading back")
    func codable() throws {
        var body = try Self.box()
        try body.soften(body.softenableEdges(), ModelerSoftening(.bevel, size: 0.1, segments: 3))
        let data = try JSONEncoder().encode(body)
        let back = try JSONDecoder().decode(ModelerBody.self, from: data)
        #expect(back == body)
    }

    // MARK: (h) a roof ridge between open planes

    /// Two planes meeting along a ridge on the x axis at `angle` degrees
    /// between them, each 1 down the slope and 2 along the ridge.
    static func roof(_ angle: Double) throws -> (ModelerBody, Int) {
        let half = angle / 2 * .pi / 180
        let down = Vec3(0, -cos(half), sin(half)), down2 = Vec3(0, -cos(half), -sin(half))
        // Built from its parts: the modelling view makes such sheets with
        // Follow Path (a sweep), and two faces drawn in the air do not join
        // on a shared edge, but the round between two faces is the same.
        var body = ModelerBody()
        let t0 = body.addVertex(Vec3(0, 2, 0)), t1 = body.addVertex(Vec3(2, 2, 0))
        let a0 = body.addVertex(Vec3(0, 2, 0) + down), a1 = body.addVertex(Vec3(2, 2, 0) + down)
        let b0 = body.addVertex(Vec3(0, 2, 0) + down2), b1 = body.addVertex(Vec3(2, 2, 0) + down2)
        let ridge = body.addEdge(.line, t0, t1)
        let ea = [body.addEdge(.line, t1, a1), body.addEdge(.line, a1, a0), body.addEdge(.line, a0, t0)]
        let eb = [body.addEdge(.line, t0, b0), body.addEdge(.line, b0, b1), body.addEdge(.line, b1, t1)]
        // Each face's loop runs anticlockwise seen from the side it looks to
        // (up and out).
        let nA = Vec3(1, 0, 0).cross(down).normalized
        let nA2 = nA.y > 0 ? nA : -nA
        let nB = down2.cross(Vec3(1, 0, 0)).normalized
        let nB2 = nB.y > 0 ? nB : -nB
        // Walked against the order the edges were made in, so each runs
        // anticlockwise seen from above.
        let loopA = ([ModelerBody.Coedge(edge: ridge, forward: true)] + ea.map { ModelerBody.Coedge(edge: $0, forward: true) })
            .reversed().map(\.reversed)
        let loopB = ([ModelerBody.Coedge(edge: ridge, forward: false)] + eb.map { ModelerBody.Coedge(edge: $0, forward: true) })
            .reversed().map(\.reversed)
        // Check the winding against the facing; flip the whole sheet if needed.
        func winding(_ pts: [Vec3]) -> Vec3 {
            var s = Vec3.zero
            for i in pts.indices { s = s + pts[i].cross(pts[(i + 1) % pts.count]) }
            return s
        }
        let pa = [Vec3(0, 2, 0), Vec3(2, 2, 0), Vec3(2, 2, 0) + down, Vec3(0, 2, 0) + down]
        let pb = [Vec3(2, 2, 0), Vec3(0, 2, 0), Vec3(0, 2, 0) + down2, Vec3(2, 2, 0) + down2]
        #expect(winding(pa.reversed()).dot(nA2) > 0)
        #expect(winding(pb.reversed()).dot(nB2) > 0)
        _ = body.addFace(.plane(ModelerPlane(origin: Vec3(0, 2, 0), normal: nA2)), [loopA])
        _ = body.addFace(.plane(ModelerPlane(origin: Vec3(0, 2, 0), normal: nB2)), [loopB])
        return (body, ridge)
    }

    @Test("(h) A roof ridge between two open planes rounds a little or a lot at 30, 90 and 150 degrees, joined to both with no gap")
    func roofRidge() throws {
        for angle in [30.0, 90, 150] {
            for size in [0.02, 0.4] {
                var (body, ridge) = try Self.roof(angle)
                #expect(body.softenProblem(ridge) == nil, "\(angle)")
                try body.soften([ridge], ModelerSoftening(.round, size: size))
                let s = body.softened(detail: .standard)
                let m = Self.measure(body)
                #expect(m.insideOut == 0, "\(angle) \(size)")
                #expect(m.specks == 0, "\(angle) \(size)")
                // Tangent to each plane within half a degree.
                #expect(m.worstSeam <= 0.5, "\(angle) \(size)")
                // No gap: every open side is on the sheets' outer border
                // (their sides at x = 0 and 2, and their low edges).
                var outer = 0, inner = 0
                var count: [ModelerSoftMesh.Key: [ModelerSoftMesh.Key: Int]] = [:]
                var at: [ModelerSoftMesh.Key: Vec3] = [:]
                for t in s.triangles {
                    let ps = [t.p.0, t.p.1, t.p.2]
                    for i in 0..<3 {
                        let a = ModelerSoftMesh.key(ps[i]), b = ModelerSoftMesh.key(ps[(i + 1) % 3])
                        at[a] = ps[i]
                        count[a, default: [:]][b, default: 0] += 1
                    }
                }
                let low = 2 - cos(angle / 2 * .pi / 180)
                for (a, outs) in count {
                    for (b, _) in outs where (count[b]?[a] ?? 0) == 0 {
                        guard let p = at[a], let q = at[b] else { continue }
                        let mid = (p + q) * 0.5
                        if abs(mid.x) < 1e-9 || abs(mid.x - 2) < 1e-9 || abs(mid.y - low) < 1e-9 { outer += 1 } else { inner += 1 }
                    }
                }
                #expect(inner == 0, "\(angle) \(size): \(inner) open sides inside the roof")
                #expect(outer > 0)
            }
        }
    }

    @Test("A flat edge between two faces in one plane is refused: there is nothing to soften")
    func flatRefused() throws {
        var body = try Self.box()
        let top = try #require(body.faces.first { _, f in
            if case .plane(let p) = f.surface { return p.normal.y > 0.99 && p.origin.y > 0.5 } else { return false }
        }?.key)
        _ = try body.split(top, from: Vec3(0.5, 1, 0), to: Vec3(0.5, 1, 1))
        let line = try #require(Self.edge(body, Vec3(0.5, 1, 0), Vec3(0.5, 1, 1)))
        #expect(body.softenProblem(line) != nil)
    }
}

/// The soften step for an agent: edges by points, a face, a solid or all,
/// round, bevel or sharp, and the answer listing what is soft.
@Suite("Agent soften step")
struct AgentSoftenStepTests {

    static func call(_ json: String) throws -> AgentModelerCall { try AgentModelerTests.call(json) }

    static let block = #"""
        {"draw": "rectangle", "on": "ground", "center": [0.5, 0, 0.5], "width": 1, "height": 1},
        {"pushPull": "last", "distance": 1}
        """#

    @Test("Edges named by a point on each round; the answer lists them with their size")
    func byPoints() throws {
        let c = try Self.call(#"{"steps": ["# + Self.block + #", {"soften": [[0.5, 1, 0], [1, 1, 0.5]], "size": 0.1}]}"#)
        var body = ModelerBody()
        try body.run(c.steps)
        #expect(body.softenings?.count == 2)
        let answer = ModelerRead(body)
        #expect(answer.softened?.count == 2)
        #expect(answer.softened?.first?.shape == "round")
        #expect(answer.softened?.first?.size == 0.1)
        #expect(answer.volume < 1)
    }

    @Test("A face's edges bevelled in two steps, then the whole solid, then taken off again")
    func faceSolidSharp() throws {
        var body = ModelerBody()
        try body.run(try Self.call(#"{"steps": ["# + Self.block + #", {"soften": {"face": "last"}, "shape": "bevel", "size": 0.05, "segments": 2}]}"#).steps)
        #expect(body.softenings?.count == 4)
        #expect(body.softenings?.values.allSatisfy { $0.shape == .bevel && $0.segments == 2 } == true)
        try body.run(try Self.call(#"{"steps": [{"soften": "all", "size": 0.05}]}"#).steps)
        #expect(body.softenings?.count == 12)
        try body.run(try Self.call(#"{"steps": [{"soften": "all", "shape": "sharp"}]}"#).steps)
        #expect(body.softenings == nil)
    }

    @Test("A size too big is clamped and the answer shows the largest it takes")
    func clampedInTheAnswer() throws {
        var body = ModelerBody()
        try body.run(try Self.call(#"{"steps": ["# + Self.block + #", {"soften": [[0.5, 1, 0]], "size": 3}]}"#).steps)
        let soft = try #require(ModelerRead(body).softened?.first)
        #expect(soft.size < 0.5)
        #expect(soft.largest == soft.size)
    }

    @Test("A curved edge is refused in words, and nothing is done")
    func curvedRefused() throws {
        var body = ModelerBody()
        let steps = try Self.call(#"{"steps": [{"draw": "circle", "on": "ground", "center": [0, 0, 0], "radius": 0.5}, {"pushPull": "last", "distance": 1}, {"soften": [[0, 1, 0.5]], "size": 0.1}]}"#).steps
        #expect(throws: ModelerStepFailure.self) { try body.run(steps) }
        do { try body.run(steps) } catch let f as ModelerStepFailure {
            #expect(f.words.contains("curved edges are not softened yet"))
        }
        #expect(body.faces.isEmpty)
    }

    @Test("Bad words are refused before anything runs")
    func refusals() throws {
        #expect(try AgentModelerTests.refusal(#"{"steps": [{"soften": "all"}]}"#)?.contains("size") == true)
        let blob = try AgentModelerTests.refusal(#"{"steps": [{"soften": "all", "size": 0.1, "shape": "blob"}]}"#)
        #expect(blob?.contains("round, bevel, sharp") == true, "\(blob ?? "nil")")
        #expect(try AgentModelerTests.refusal(#"{"steps": [{"soften": "all", "size": 0.1, "profile": 2}]}"#) != nil)
    }
}
