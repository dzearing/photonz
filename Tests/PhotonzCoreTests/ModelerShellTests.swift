import Foundation
import Testing
@testable import PhotonzCore

/// A solid of flat and round faces made hollow.
@Suite("Shell")
struct ModelerShellTests {

    static func prism(_ pts: [(Double, Double)], _ h: Double) throws -> (ModelerBody, top: Int) {
        var b = ModelerBody()
        let f = try b.draw(.polygon(pts.map { Vec3($0.0, 0, $0.1) }), on: .plane(.ground))
        let top = try b.pushPull(f, by: h)
        return (b, top)
    }
    /// The face looking `way`.
    static func face(_ b: ModelerBody, _ way: Vec3) throws -> Int {
        try #require(b.faces.filter { if case .plane(let p) = $0.value.surface { p.normal.dot(way) > 0.999 } else { false } }.keys.min())
    }
    static let square = [(0.0, 0.0), (0.0, 1.0), (1.0, 1.0), (1.0, 0.0)]

    @Test("A box with its top open has walls of one thickness, inward and outward")
    func box() throws {
        var (b, top) = try Self.prism(Self.square, 1)
        let r = try b.shell(open: [top], thickness: 0.1)
        #expect(b.check() == [] && r.inside.count == 5 && r.rims == [top])
        #expect(abs(b.volume() - (1 - 0.8 * 0.8 * 0.9)) < 1e-9)
        let closed = b.components().allSatisfy { $0.closed }
        #expect(closed)
        var (o, t) = try Self.prism(Self.square, 1)
        let had = Set(o.faces.keys)
        try o.shell(open: [t], thickness: -0.1)
        #expect(o.check() == [])
        #expect(abs(o.volume() - (1.2 * 1.2 * 1.1 - 1)) < 1e-9)
        // The faces it had are the outside still.
        let outside = o.faces.filter { had.contains($0.key) }.values.filter { if case .plane(let p) = $0.surface { abs(p.origin.x - 1.1) < 1e-9 && p.normal.x > 0.9 } else { false } }
        #expect(outside.count == 1)
    }

    @Test("Openings beside each other share one rim")
    func corner() throws {
        var (b, top) = try Self.prism(Self.square, 1)
        let side = try Self.face(b, Vec3(1, 0, 0))
        try b.shell(open: [top, side], thickness: 0.1)
        #expect(b.check() == [])
        #expect(abs(b.volume() - (1 - 0.9 * 0.8 * 0.9)) < 1e-9)
        // Opposite each other, a sleeve.
        var (c, t) = try Self.prism(Self.square, 1)
        let low = try Self.face(c, Vec3(0, -1, 0))
        try c.shell(open: [t, low], thickness: 0.1)
        #expect(abs(c.volume() - (1 - 0.64)) < 1e-9 && c.check() == [])
    }

    @Test("A round solid, a step and a slope are hollowed exactly")
    func shapes() throws {
        var b = ModelerBody()
        let f = try b.draw(.circle(centre: .zero, radius: 0.5), on: .plane(.ground))
        let top = try b.pushPull(f, by: 1)
        try b.shell(open: [top], thickness: 0.05)
        #expect(b.check() == [])
        let want = Double.pi * (0.25 - 0.45 * 0.45 * 0.95)
        #expect(abs(b.volume(detail: .exact) - want) < 1e-5)
        // An L, its inside corner as well.
        var (l, t) = try Self.prism([(0, 0), (0, 2), (1, 2), (1, 1), (2, 1), (2, 0)], 1)
        try l.shell(open: [t], thickness: 0.1)
        #expect(l.check() == [] && abs(l.volume() - (3 - (1.8 * 0.8 + 0.8 * 1.0) * 0.9)) < 1e-9, "\(l.volume())")
        // A wedge, its sloping face open.
        var (w, _) = try Self.prism([(0, 0), (0, 1), (1, 0)], 1)
        let slope = try Self.face(w, Vec3(1, 0, 1).normalized)
        try w.shell(open: [slope], thickness: 0.05)
        #expect(w.check() == [])
    }

    @Test("What is too thick is refused, naming the place")
    func refused() throws {
        let (b, top) = try Self.prism(Self.square, 1)
        for (open, t) in [([top], 0.5), ([top], 1.2), ([], 0.1), ([999], 0.1), (Array(b.faces.keys), 0.1), ([top], 0)] {
            var c = b
            #expect(throws: ModelerError.self) { try c.shell(open: open, thickness: t) }
            #expect(c == b)
        }
        // A thin neck between two lobes.
        let (h, t) = try Self.prism([(0, 0), (0, 1), (1, 1), (1, 0.55), (2, 0.55), (2, 1), (3, 1), (3, 0), (2, 0), (2, 0.45), (1, 0.45), (1, 0)], 1)
        var c = h
        #expect(throws: ModelerError.self) { try c.shell(open: [t], thickness: 0.06) }
        try c.shell(open: [t], thickness: 0.03)
        #expect(c.check() == [])
    }

    @Test("A shelled solid goes on being worked on")
    func after() throws {
        var (b, top) = try Self.prism(Self.square, 1)
        let edge = try #require(b.softenableEdges(ofFace: try Self.face(b, Vec3(0, -1, 0))).first)
        try b.soften([edge], .init(.round, size: 0.2))
        try b.shell(open: [top], thickness: 0.05)
        #expect(b.softenings?[edge]?.size == 0.2)
        #expect(b.check() == [])
        // Its rim pulled up, and a hole through its wall.
        try b.pushPull(top, by: 0.2)
        #expect(b.check() == [])
    }
}

/// Rounds whose radius changes along a solid's edge.
@Suite("Rounds that change along an edge")
struct ModelerChangingRoundTests {

    static func volume(_ t: [(Vec3, Vec3, Vec3)]) -> Double { t.reduce(0) { $0 + $1.0.dot($1.1.cross($1.2)) / 6 } }

    @Test("Radii typed along an edge are the radii there, and the solid stays closed", arguments: [false, true])
    func along(_ match: Bool) throws {
        var (b, top) = try ModelerShellTests.prism([(0, 0), (0, 1), (3, 1), (3, 0)], 1)
        let long = try #require(b.softenableEdges(ofFace: top).first { e in b.edges[e].map { (b.position($0.end) - b.position($0.start)).length > 2 && b.position($0.start).z > 0.5 } ?? false })
        let radii: [ModelerRadius] = [.init(at: 0, radius: 0.1), .init(at: 0.5, radius: 0.35), .init(at: 1, radius: 0.15)]
        try b.soften([long], .init(.round, size: 0.35, radii: radii, matchesBend: match ? true : nil))
        let s = b.softened(detail: .standard)
        #expect(b.isWhole(s) && s.dropped.isEmpty)
        let edge = try #require(b.edges[long]), a = b.position(edge.start), l = (b.position(edge.end) - a).length, d = (b.position(edge.end) - a) / l
        // How far down the side it comes is the radius, at every place.
        let side = try #require(s.pieces.first { if case .side(_, let f) = $0.part { f == top } else { false } })
        var worst = 0.0
        for p in side.points {
            let t = (p - a).dot(d) / l, back = abs(p.z - a.z)
            worst = max(worst, abs(back - ModelerRadius.read(radii, at: t)))
        }
        print("[panels] changing round, matching \(match): \(side.points.count) places, \(worst * 1000) mm off, volume \(Self.volume(s.triangles.map(\.p)))")
        #expect(side.points.count > 20 && worst < 1e-9)
        // With every radius the same it is the round there always was.
        var even = b
        even.unsoften([long])
        var plain = even
        try even.soften([long], .init(.round, size: 0.2, radii: [.init(at: 0, radius: 0.2), .init(at: 1, radius: 0.2)]))
        try plain.soften([long], .init(.round, size: 0.2))
        #expect(even.volume() == plain.volume())
        var m = ModelerSkinMesh()
        for t in s.triangles { for (p, n) in [(t.p.0, t.n.0), (t.p.1, t.n.1), (t.p.2, t.n.2)] { m.positions.append(p); m.normals.append(n) }; let k = m.positions.count; m.triangles.append((k - 3, k - 2, k - 1)) }
        ModelerPanelTests.show("solid-round-\(match ? "matching" : "tangent")", [m], .init(yaw: 25, pitch: 38, count: 13))
    }

    @Test("An edge cut in two keeps its changing radii where they were, and whole again has them back")
    func cutInTwo() throws {
        let radii: [ModelerRadius] = [.init(at: 0, radius: 0.1), .init(at: 0.5, radius: 0.3), .init(at: 1, radius: 0.1)]
        let whole = ModelerSoftening(.round, size: 0.3, radii: radii)
        let (a, b) = (whole.part(0, 0.25), whole.part(0.25, 1))
        for k in 0...20 {
            let t = Double(k) / 20, want = ModelerRadius.read(radii, at: t)
            let got = t < 0.25 ? ModelerRadius.read(a.radiiBuilt ?? [], at: t / 0.25) : ModelerRadius.read(b.radiiBuilt ?? [], at: (t - 0.25) / 0.75)
            #expect(abs(got - want) < 0.01)
            #expect(abs(ModelerRadius.read(a.joined(to: b, at: 0.25).radiiBuilt ?? [], at: t) - want) < 0.01)
            #expect(abs(ModelerRadius.read(whole.part(0, 0.4).turned.radiiBuilt ?? [], at: 1 - t) - ModelerRadius.read(whole.part(0, 0.4).radiiBuilt ?? [], at: t)) < 1e-9)
        }
        // A line across the side below cuts the edge: still one sound solid.
        var (solid, top) = try ModelerShellTests.prism([(0, 0), (0, 1), (3, 1), (3, 0)], 1)
        let long = try #require(solid.softenableEdges(ofFace: top).first { e in solid.edges[e].map { (solid.position($0.end) - solid.position($0.start)).length > 2 } ?? false })
        try solid.soften([long], whole)
        let e = try #require(solid.edges[long]), m = (solid.position(e.start) + solid.position(e.end)) * 0.5
        let had = Set(solid.edges.keys)
        _ = solid.splitEdge(long, at: m)
        let second = try #require(solid.edges.keys.first { !had.contains($0) })
        for e in [long, second] { #expect(abs((solid.softenings?[e]?.size ?? 0) - 0.3) < 1e-9) }
        #expect(solid.isWhole(solid.softened(detail: .standard)))
    }

    @Test("It meets other rounds at a corner, is stored, and a radius too big is cut down whole")
    func corners() throws {
        var (b, top) = try ModelerShellTests.prism([(0, 0), (0, 1), (3, 1), (3, 0)], 1)
        let all = b.softenableEdges(ofFace: top)
        try b.soften(all, .init(.round, size: 0.1))
        try b.soften([all[0]], .init(.round, size: 0.2, radii: [.init(at: 0, radius: 0.1), .init(at: 0.5, radius: 0.2), .init(at: 1, radius: 0.1)]))
        #expect(b.isWhole(b.softened(detail: .standard)))
        #expect(try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(b)) == b)
        let r = try b.soften([all[0]], .init(.round, size: 4, radii: [.init(at: 0, radius: 2), .init(at: 1, radius: 4)]))
        let most = try #require(r.clamped[all[0]])
        #expect(b.softenings?[all[0]]?.radiiBuilt?.map(\.radius).max() == most)
        #expect(throws: ModelerError.self) { try b.soften(all, .init(.round, size: 0.1, radii: [.init(at: 2, radius: 0.1)])) }
    }
}

/// What an agent says and is told back.
@Suite("Panels, thickness and soft edges by model_solid")
struct ModelerFinishAgentTests {
    private func steps(_ json: String) throws -> [ModelerStep] {
        let args = try AgentJSON.parse(Data("{\"steps\": \(json)}".utf8))
        switch AgentTools.modelerRequest(try #require(args.objectValue), document: nil) {
        case .success(.modelSolid(_, let call)): return call.steps
        case .success(let other): Issue.record("not a model: \(other)"); return []
        case .failure(let e): throw e
        }
    }
    private func said(_ body: ModelerBody, _ json: String) throws -> String {
        var b = body
        do { _ = try b.run(try steps(json)) } catch let e as ModelerStepFailure {
            #expect(b == body, "a refused call left something behind")
            return e.words
        } catch let e as AgentToolError { return e.message }
        return ""
    }
    /// A lidded pebble: a small smooth body and a round curve over it.
    static let pebble = """
    [{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 0.4, "height": 0.3}, {"pushPull": "last", "distance": 0.2}, {"smooth": "last"},
     {"drawPath": [[0.05,0.3,0], {"arc": [[0,0.3,0.05],[-0.05,0.3,0]]}, {"arc": [[0,0.3,-0.05],[0.05,0.3,0]]}], "closed": true, "as": "hatch line"}]
    """

    @Test("A smooth object and a sweep named where they are made are cut by that name in the same call")
    func namedAsMade() throws {
        var b = ModelerBody()
        let named = Self.pebble.replacingOccurrences(of: #"{"smooth": "last"}"#, with: #"{"smooth": "last", "as": "shell"}"#)
        let list = try #require(named.lastIndex(of: "]"))
        try b.run(try steps(named[..<list] + #", {"cutPanel": "shell", "with": "hatch line"}]"#))
        let cage = try #require(b.cages?.keys.first)
        #expect(b.names?[cage] == "shell" && ModelerRead(b).panels?.count == 2)
        // It is shaped by that name as well, and a name nothing has is said.
        let was = b
        try b.run(try steps(#"[{"cage": "shell", "do": "levels", "render": 2}]"#))
        #expect(b.cages?[cage] != was.cages?[cage])
        #expect(try said(b, #"[{"cage": "hull", "do": "levels", "render": 2}]"#).contains("no smooth object called hull"))
        // Refused, the step named is the step said, and its words are its own.
        do { try b.run(try steps(#"[{"smooth": 999, "as": "x"}]"#)); Issue.record("smoothed nothing") } catch let e as ModelerStepFailure {
            #expect(e.step == 1 && e.reason == .noSuchFace)
        }
    }

    @Test("A hatch is cut, measured, taken out, put back, changed and thickened")
    func hatch() throws {
        var b = ModelerBody()
        try b.run(try steps(Self.pebble))
        let cage = try #require(b.cages?.keys.first)
        try b.run(try steps(#"[{"cutPanel": "last", "with": "hatch line", "gap": 0.003, "roll": 0.001, "as": "hatch"}]"#))
        var read = ModelerRead(b)
        let hatch = try #require(read.panels?.first { $0.name == "hatch" }), gap = try #require(read.gaps?.first)
        #expect(read.panels?.count == 2 && hatch.of == cage && hatch.volume == nil)
        #expect(abs((hatch.area ?? 0) - .pi * 0.0475 * 0.0475) < 1e-3)
        #expect(gap.asked == 0.003 && abs(gap.narrowest - 0.003) < 1e-4 && abs(gap.widest - 0.003) < 1e-4 && gap.roll == 0.001)
        try b.run(try steps("[{\"cutPanel\": \(gap.cut), \"gap\": 0.005}, {\"thicken\": \(cage), \"thickness\": 0.004}]"))
        read = ModelerRead(b)
        #expect(read.gaps?.first?.asked == 0.005 && read.panels?.allSatisfy { ($0.volume ?? 0) > 0 && $0.thickness == 0.004 } == true)
        #expect(read.gaps?.first?.depth == nil)
        // Taken out it is an opening; put back it is the same panel.
        try b.run(try steps(#"[{"panel": "hatch", "open": true}]"#))
        #expect(ModelerRead(b).panels?.first { $0.id == hatch.id }?.open == true)
        #expect(!b.mesh(detail: .coarse).surfaceNames.contains("Panel\(hatch.id)"))
        try b.run(try steps(#"[{"panel": "hatch", "open": false}]"#))
        #expect(b.mesh(detail: .coarse).surfaceNames.contains("Panel\(hatch.id)"))
        // The whole object moved carries its cut with it.
        let faces = try #require(b.cages?[cage]).faces.count
        try b.run(try steps("[{\"cage\": \(cage), \"do\": \"move\", \"faces\": \(Array(0..<faces)), \"by\": [1, 0, 0]}]"))
        let moved = try #require(ModelerRead(b).panels?.first { $0.id == hatch.id })
        #expect(abs((moved.center?[0] ?? 0) - 1) < 1e-3)
        // Curve off the body: refused, with what it would undo.
        #expect(try said(b, #"[{"movePoint": "hatch line", "by": [3, 0, 0]}]"#).contains("does not land"))
        try b.run(try steps("[{\"cutPanel\": \(gap.cut), \"with\": \"none\"}]"))
        #expect(ModelerRead(b).gaps == nil && ModelerRead(b).panels?.count == 1)
    }

    @Test("A soft edge between two surfaces, radii along it, and a shell, all by steps")
    func softAndShell() throws {
        var b = ModelerBody()
        try b.run(try steps("""
        [{"drawPath": [[0,0.5,0],[1,0.5,0]], "as": "shoulder"},
         {"surface": "fill", "as": "side", "curves": ["shoulder", [[1,0.5,0],[1,0,0]], [[1,0,0],[0,0,0]], [[0,0,0],[0,0.5,0]]]},
         {"surface": "fill", "as": "top", "curves": ["shoulder", [[1,0.5,0],[1,0.5,-0.5]], [[1,0.5,-0.5],[0,0.5,-0.5]], [[0,0.5,-0.5],[0,0.5,0]]]},
         {"soften": {"curve": "shoulder"}, "radii": [[0, 0.03], [0.5, 0.1], [1, 0.05]], "meet": "curvature"},
         {"thicken": "top", "thickness": 0.01}]
        """))
        let read = ModelerRead(b), soft = try #require(read.softSeams?.first)
        #expect(soft.curve == "shoulder" && soft.meets == "curvature" && soft.angle < 0.05 && soft.bend < 5 && soft.radii.count == 3)
        #expect(read.panels?.count == 1 && (read.panels?.first?.volume ?? 0) > 0.009)
        #expect(read.problems == nil)
        var s = ModelerBody()
        let made = try s.run(try steps(#"[{"draw": "rectangle", "on": "ground", "center": [0,0,0], "width": 1, "height": 1}, {"pushPull": "last", "distance": 1}, {"shell": "last", "thickness": 0.05}, {"soften": [[0.5, 0, 0]], "radii": [[0, 0.05], [1, 0.2]]}]"#))
        #expect(made.count == 4 && abs(ModelerRead(s).volume - (1 - 0.9 * 0.9 * 0.95)) < 0.01)
        #expect(ModelerRead(s).softened?.first?.radii?.count == 2)
    }

    @Test("Refusals say what to do")
    func refused() throws {
        var b = ModelerBody()
        try b.run(try steps(Self.pebble))
        #expect(try said(b, #"[{"cutPanel": "last"}]"#).contains("needs \"with\""))
        #expect(try said(b, #"[{"cutPanel": "last", "with": "hatchline"}]"#).contains("hatch line"))
        #expect(try said(b, #"[{"cutPanel": "last", "with": [[0.02,0.3,0],[0.06,0.3,0]]}]"#).contains("parts nothing"))
        #expect(try said(b, #"[{"thicken": "last", "thickness": 0.2}]"#).contains("thicker than the body bends"))
        #expect(try said(b, #"[{"panel": "hatch", "open": true}]"#).contains("no such panel"))
        #expect(try said(b, #"[{"shell": [1]}]"#).contains("thickness"))
        #expect(try said(b, #"[{"soften": {"curve": "hatch line"}, "size": 0.01}]"#).contains("not an edge two surfaces share"))
        #expect(try said(b, #"[{"soften": "all", "radii": [[2, 0.01]]}]"#).contains("0 is the edge's start"))
    }
}
