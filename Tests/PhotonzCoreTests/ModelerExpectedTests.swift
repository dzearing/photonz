import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The checks behind the matrix, checked: each tool's expected result
/// (`ModelerExpected.swift`) turns down a result made at another size, what a
/// tool shows before it lands is what lands, and the sizes Properties reads
/// are the sizes drawn.
@Suite("A modelling tool does what a person expects")
struct ModelerExpectedTests {

    // MARK: The checks can fail

    /// For each tool, what is asked for and what is made instead: a little off,
    /// and sound either way.
    static func off(_ tool: ComboTool) throws -> (body: ModelerBody, asked: ModelerStep, made: ModelerStep) {
        var b = try ComboStart.oneRound.body()
        let front = ModelerFaceChoice.id(try ModelerSeenFaceTests.face(b, Vec3(0, 0, 1)))
        let back = ModelerFaceChoice.id(try ModelerSeenFaceTests.face(b, Vec3(0, 0, -1)))
        let edge = try #require(b.edge(nearest: Vec3(0, 1, 2), within: 1e-6))
        guard case .id(let f) = front else { throw ModelerError.noSuchFace }
        func ring(_ r: Double, _ h: Double) -> ModelerCurveChoice {
            .drawn(ModelerSweepPath(start: Vec3(1 + r, 1, 2 + h), segments: [.line(to: Vec3(1, 1 + r, 2 + h)), .line(to: Vec3(1 - r, 1, 2 + h)), .line(to: Vec3(1, 1 - r, 2 + h))], closed: true))
        }
        func loft(_ r: Double) -> ModelerStep {
            var d = ModelerSkinStep.Draft(kind: .loft, curves: [ring(0.5, 0), ring(r, 0.2), ring(0.3, 0.4)])
            d.capped = true
            return .skin(.make(d, name: nil, reshape: nil))
        }
        func round(_ shape: ModelerSoftening.Shape, _ r: Double) -> ModelerStep { .soften(.ids([edge]), ModelerSoftening(shape, size: r)) }
        func changing(_ r: Double) -> ModelerStep {
            .soften(.ids([edge]), ModelerSoftening(.round, size: 2 * r, radii: [.init(at: 0, radius: r), .init(at: 0.5, radius: 2 * r), .init(at: 1, radius: r)]))
        }
        func swept(_ d: Double) -> ModelerStep {
            .followFace(front, along: .given(ModelerSweepPath(start: Vec3(1, 0.9, 2), segments: [.line(to: Vec3(1, 0.9, 2 + d))])), hold: .follow, capped: true, into: .none)
        }
        switch tool {
        case .line: return (b, .line(front, points: [Vec3(1, 0, 2), Vec3(1, 1.8, 2)]), .line(front, points: [Vec3(1.02, 0, 2), Vec3(1.02, 1.8, 2)]))
        case .split: return (b, .split(front, from: Vec3(1, 0, 2), to: Vec3(1, 1.8, 2)), .split(front, from: Vec3(1, 0, 2), to: Vec3(1.04, 1.8, 2)))
        case .closeLoop: return (b, .line(back, points: [Vec3(0, 0.5, 0), Vec3(-0.5, 1, 0), Vec3(0, 1.5, 0)]), .line(back, points: [Vec3(0, 0.5, 0), Vec3(-0.5, 1.04, 0), Vec3(0, 1.5, 0)]))
        case .rectangle: return (b, .draw(.rectangle(center: Vec3(1, 0.9, 2), width: 1, height: 0.6), on: front), .draw(.rectangle(center: Vec3(1, 0.9, 2), width: 1, height: 0.62), on: front))
        case .circle: return (b, .draw(.circle(center: Vec3(1, 0.9, 2), radius: 0.4), on: front), .draw(.circle(center: Vec3(1, 0.9, 2), radius: 0.41), on: front))
        case .pushPull: return (b, .pushPull(front, by: 0.4, newFace: false), .pushPull(front, by: 0.39, newFace: false))
        case .move: return (b, .transformSolid(front, .move(Vec3(0.3, 0, 0))), .transformSolid(front, .move(Vec3(0.3, 0.01, 0))))
        case .rotate: return (b, .transformSolid(front, .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 30)), .transformSolid(front, .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 29)))
        case .scale: return (b, .transformSolid(front, .scale(centre: .zero, factors: Vec3(0.5, 0.5, 0.5))), .transformSolid(front, .scale(centre: .zero, factors: Vec3(0.5, 0.49, 0.5))))
        case .offset: return (b, .offset(front, by: -0.3, round: false), .offset(front, by: -0.31, round: false))
        case .followPath: return (b, swept(0.4), swept(0.39))
        case .round: return (b, round(.round, 0.2), round(.round, 0.19))
        case .bevel: return (b, round(.bevel, 0.2), round(.bevel, 0.19))
        case .changingRound: return (b, changing(0.1), changing(0.09))
        case .erase:
            try b.run([.line(front, points: [Vec3(1, 0, 2), Vec3(1, 1.8, 2)]), .line(back, points: [Vec3(1, 0, 0), Vec3(1, 2, 0)])])
            return (b, .erase(near: Vec3(1, 0.9, 2)), .erase(near: Vec3(1, 0.9, 0)))
        case .delete: return (b, .delete([.face(f)]), .delete([.edge(try #require(b.edge(nearest: Vec3(1, 2, 0), within: 1e-6)))]))
        case .surface: return (b, loft(0.4), loft(0.42))
        case .shell: return (b, .finish(.shell(open: [back], thickness: 0.08)), .finish(.shell(open: [back], thickness: 0.075)))
        case .cutPanel, .thicken:
            b = try ComboStart.blend.body()
            let on = ModelerSkinChoice.id(try #require(b.sweeps?.keys.min()))
            if tool == .thicken { return (b, .finish(.thicken(on, by: 0.02)), .finish(.thicken(on, by: 0.017))) }
            func cut(_ gap: Double) -> ModelerStep {
                .finish(.cut(of: on, with: .drawn(ModelerSweepPath(start: Vec3(-1, 1, 1), segments: [.line(to: Vec3(3, 1, 1))])),
                             .init(gap: gap, roll: 0), along: Vec3(0, 0, 1), through: true, name: nil))
            }
            return (b, cut(0.04), cut(0.03))
        }
    }

    @Test("Each tool's check passes what was asked for and turns down what is a little off", arguments: ComboTool.allCases)
    func aWrongSizeIsCaught(_ tool: ComboTool) throws {
        let (body, asked, made) = try Self.off(tool)
        let before = ComboSeen(body)
        for (step, right) in [(asked, true), (made, false)] {
            var b = body
            let id = try b.run([step]).last
            #expect(b.check().isEmpty)
            let verdict = ComboExpected.verdict(asked, before: before, after: ComboSeen(b), made: id)
            if right { #expect(verdict == .right) } else {
                guard case .wrong = verdict else { Issue.record("\(tool): \(step) passed for \(asked): \(verdict)"); continue }
            }
        }
    }

    @Test("The user's report: an offset measured from the edge before the rounding is turned down",
          arguments: [ComboStart.oneRound, .oneBevel, .twoRounds, .roundedBox])
    func offsetFromTheHiddenEdge(_ start: ComboStart) throws {
        let body = try start.body(), front = try ModelerSeenFaceTests.front(body)
        // What Offset did until 2026-12-24: the sharp face's outline, set in.
        var old = body
        let back = start == .roundedBox ? 0.5 : 0.5
        let id = try old.run([.draw(.rectangle(center: Vec3(1, 1, 2), width: 2 - 2 * back, height: 2 - 2 * back), on: .id(front))]).last
        #expect(old.check().isEmpty)
        let step = ModelerStep.offset(.id(front), by: -back, round: false)
        #expect(Combo.problems(old, before: body, step: step, picking: false).isEmpty, "sound, so nothing else catches it")
        guard case .wrong(let words) = ComboExpected.verdict(step, before: ComboSeen(body), after: ComboSeen(old), made: id) else {
            Issue.record("passed")
            return
        }
        #expect(words.first?.contains("from the edge seen") == true || words.first?.contains("out of place") == true, "\(words)")
        var now = body
        let made = try now.run([step]).last
        #expect(ComboExpected.verdict(step, before: ComboSeen(body), after: ComboSeen(now), made: made) == .right)
    }

    @Test("An offset outward from a shape on a face is a frame as wide as asked, and one 10 mm off is turned down", arguments: flatStarts, [false, true])
    func offsetOutward(_ start: ComboStart, _ round: Bool) throws {
        var body = try start.body()
        let (top, y) = try ModelerRefusalTests.top(start, body)
        let shape = try #require(try body.run([.draw(.rectangle(center: Vec3(1, y, 1), width: 0.4, height: 0.3), on: .id(top))]).last)
        for made in [0.2, 0.21] {
            var now = body
            let id = try now.run([.offset(.id(shape), by: made, round: round)]).last
            let verdict = ComboExpected.verdict(.offset(.id(shape), by: 0.2, round: round), before: ComboSeen(body), after: ComboSeen(now), made: id)
            #expect((verdict == .right) == (made == 0.2), "\(verdict)")
            #expect(Combo.problems(now, before: body, step: .offset(.id(shape), by: made, round: round), picking: false).isEmpty)
        }
    }

    // MARK: What is shown is what lands

    static let shown: [ModelerTool] = [.pushPull, .offset, .rectangle, .circle, .line, .bevel, .move, .rotate, .scale]
    static let flatStarts: [ComboStart] = ComboStart.allCases.filter { $0 != .blend }

    /// The tool under way on the top of `start`, dragged part way.
    static func dragged(_ start: ComboStart, _ tool: ModelerTool) throws -> ModelerSession {
        let at = CGPoint(x: 100, y: 100)
        func ray(_ x: Double, _ z: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0, -1, 0)) }
        var s = ModelerSession(body: try start.body())
        s.grid = 0.05
        func click(_ r: ModelerRay) {
            s.move(r, at: at)
            _ = s.press(r, at: at)
            _ = s.release(r, at: at)
        }
        if [.move, .rotate, .scale].contains(tool) {
            s.setTool(.select)
            s.pickConnected(ray(1, 1))
            try #require(!s.picks.isEmpty)
        }
        s.setTool(tool)
        // Onto the side's own rim for Bevel, which needs an edge.
        let rim = start == .roundedBox ? 0.201 : 0.001
        click(tool == .bevel ? ray(rim, 1) : ray(1, 1))
        if tool == .rotate { click(ray(1.3, 1)) }
        s.move(tool == .bevel ? ray(rim + 0.1, 1) : tool == .pushPull || tool == .scale ? ModelerRay(origin: Vec3(1, 2.3, 20), direction: Vec3(0, 0, -1)) : ray(1.2, 1.25), at: at)
        return s
    }

    /// Lands what is shown; what is wrong with it, in words.
    static func land(_ session: ModelerSession) throws -> [String] {
        var s = session
        let before = s.body, preview = s.preview, outline = s.draft?.outline ?? []
        guard let steps = s.enter() else { return ["nothing landed"] }
        var landed = before
        let made = try landed.run(steps).last
        let a = ComboSeen(before), b = ComboSeen(landed)
        var out: [String] = []
        if let preview {
            // As drawn, face by face and round by round.
            let p = ComboSeen(preview)
            if Set(p.faces.keys) != Set(b.faces.keys) { out.append("shown with faces \(p.faces.keys.sorted()), landed with \(b.faces.keys.sorted())") }
            for (id, f) in p.faces { if let g = b.faces[id], !ComboExpected.same(f, g, tol: 1e-9) || abs(f.area - g.area) > 1e-9 { out.append("face \(id) landed other than it was shown") } }
            for (e, points) in p.strips where b.strips[e] != points { out.append("the round on edge \(e) landed other than it was shown") }
        } else {
            guard outline.count > 1, let n = steps.first.flatMap({ step -> Vec3? in
                switch step {
                case .draw(_, .id(let f)?), .offset(.id(let f), _, _, _), .line(.id(let f), _): a.faces[f]?.normal
                case .lines(_, let plane): plane.normal
                default: nil
                }
            }) else { return ["nothing was shown"] }
            let ink = ComboExpected.inked(b, through: outline[0], facing: n), tops = a.flats(through: outline[0], facing: n)
            let off = ComboExpected.stray(outline.filter { p in tops.contains { a.faces[$0]?.contains(p) == true } }, ink)
            if off > 2 * b.tol { out.append("shown \(ComboExpected.mm(off)) from where it landed") }
        }
        guard steps.count == 1, let step = steps.first else { return out }
        switch ComboExpected.verdict(step, before: a, after: b, made: made) {
        case .right: break
        case .wrong(let words): out += words
        case .unasked(let why):
            // A line that ends in the middle of the face cuts nothing yet; a
            // free line is asked above.
            if case .lines = step { break }
            out.append("not asked: \(why)")
        }
        return out
    }

    @Test("Dragged, what is shown is what lands, and it is the size its step says", arguments: flatStarts, shown)
    func draggedLandsAsShown(_ start: ComboStart, _ tool: ModelerTool) throws {
        let s = try Self.dragged(start, tool)
        if start == .cylinder, tool == .bevel { return }
        try #require(s.draft != nil, "\(tool) never started")
        let wrong = try Self.land(s)
        #expect(wrong.isEmpty, "\(wrong)")
    }

    /// The size a step carries, to hold against the one typed.
    static func size(_ step: ModelerStep) -> Double? {
        switch step {
        case .pushPull(_, let d, _), .offset(_, let d, _, _): abs(d)
        case .draw(.rectangle(_, let w, _), _): w
        case .draw(.circle(_, let r), _): r
        case .draw(.polygon(let p), _): p.count == 4 ? min((p[1] - p[0]).length, (p[2] - p[1]).length) : nil
        case .line(_, let p), .lines(let p, _): p.count == 2 ? (p[1] - p[0]).length : nil
        case .soften(_, let s?): s.size
        case .transform(_, .move(let d), _), .transformSolid(_, .move(let d), _): d.length
        case .transform(_, .rotate(_, _, let a), _), .transformSolid(_, .rotate(_, _, let a), _): abs(a)
        case .transform(_, .scale(_, let f), _), .transformSolid(_, .scale(_, let f), _): f.x
        default: nil
        }
    }

    @Test("Typed, what lands is the size typed, as shown", arguments: flatStarts, shown)
    func typedLandsAtItsSize(_ start: ComboStart, _ tool: ModelerTool) throws {
        let s = try Self.dragged(start, tool)
        if start == .cylinder, tool == .bevel { return }
        try #require(s.draft != nil, "\(tool) never started")
        for (text, size) in tool == .rotate ? [("25", 25.0)] : tool == .scale ? [("1.3", 1.3)] : [("0.12", 0.12), ("310mm", 0.31)] {
            var t = s
            for ch in text { _ = t.type(ch) }
            guard !t.typedIsRefused else { Issue.record("\(text) refused"); continue }
            // A round is held to what fits, and says so.
            let held = t.readout?.contains("max") == true
            let wrong = try Self.land(t)
            #expect(wrong.isEmpty, "\(text): \(wrong)")
            let steps = t.enter()
            let step = try #require(steps?.first)
            if !held { #expect(abs((Self.size(step) ?? -1) - size) < 1e-9, "\(text) typed, \(step)") } else { #expect((Self.size(step) ?? 1) < size) }
        }
    }

    // MARK: Properties

    /// Each start's faces by hand: across, up and area.
    static let sizes: [ComboStart: [ModelerPickFacts.Side: (Double, Double, Double)]] = {
        let k = 1 - Double.pi / 4
        let square = (2.0, 2.0, 4.0)
        return [
            .box: [.front: square, .top: square, .right: square],
            .roundedBox: [.front: (1.6, 1.6, 2.56), .top: (1.6, 1.6, 2.56), .left: (1.6, 1.6, 2.56)],
            .cylinder: [.top: (1.6, 1.6, .pi * 0.64), .bottom: (1.6, 1.6, .pi * 0.64)],
            .oneRound: [.front: (2, 1.8, 3.6), .top: (2, 1.8, 3.6), .right: (2, 2, 4 - 0.04 * k), .back: square, .bottom: square],
            .oneBevel: [.front: (2, 1.8, 3.6), .top: (2, 1.8, 3.6), .right: (2, 2, 3.98), .back: square, .bottom: square],
            .twoRounds: [.front: (2, 1.7, 3.4), .top: (2, 1.6, 3.2), .left: (2, 2, 4 - 0.1 * k), .back: (2, 1.9, 3.8)],
            .roundedRim: [.front: (1.6, 1.8, 2.88), .right: (1.6, 1.8, 2.88), .back: (2, 1.8, 3.6), .top: (1.6, 1.6, 2.56 - 0.04 * k),
                          .bottom: (2, 2, 4 - 0.16 * k)],
        ]
    }()

    @Test("The sizes Properties shows are the sizes drawn, and the sizes worked out by hand", arguments: ComboStart.allCases)
    func propertiesAreAsDrawn(_ start: ComboStart) throws {
        let body = try start.body(), seen = ComboSeen(body)
        // The whole model: a blend has only that, its two ends no faces yet.
        guard case .model(let m) = ModelerPickFacts.facts(of: nil, in: body) else { Issue.record("no model"); return }
        if start == .blend {
            let all = try #require(try body.sweeps?.values.first?.mesh().positions)
            for (axis, said) in [(Vec3(1, 0, 0), m.width), (Vec3(0, 1, 0), m.height), (Vec3(0, 0, 1), m.depth)] {
                let d = all.map { $0.dot(axis) }
                #expect(abs((d.max() ?? 0) - (d.min() ?? 0) - said) < 2 * seen.tol)
            }
            return
        }
        let whole: Vec3 = seen.hi - seen.lo, said = Vec3(m.width, m.height, m.depth)
        #expect((whole - said).length < 3 * seen.tol, "\(said), drawn \(whole)")
        var byHand = 0
        for id in Combo.flatFaces(body) {
            guard case .face(let f) = ModelerPickFacts.facts(of: .face(id), in: body), let face = seen.faces[id] else { Issue.record("face \(id)"); continue }
            let n = face.normal
            let level = abs(n.y) > 1 - 1e-9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0).cross(n).normalized
            let w = face.extent(level), h = face.extent(n.cross(level))
            let wide: Double = w.hi - w.lo, tall: Double = h.hi - h.lo
            #expect(abs(f.width - wide) < 1e-6, "face \(id)")
            #expect(abs(f.height - tall) < 1e-6, "face \(id)")
            #expect(abs(f.area - face.area) < 1e-6, "face \(id)")
            guard let side = ModelerPickFacts.Side(normal: n), let (x, y, area) = Self.sizes[start]?[side] else { continue }
            byHand += 1
            let near: Double = 2 * seen.tol
            #expect(abs(f.width - x) < near, "\(side): \(f)")
            #expect(abs(f.height - y) < near, "\(side): \(f)")
            #expect(abs(f.area - area) < 2 * near, "\(side): \(f)")
        }
        #expect(byHand == Self.sizes[start]?.count)
        // An edge is as long as the line drawn for it, both ends on the model.
        for e in body.edges.keys.sorted() where body.softenings?[e] == nil {
            guard case .edge(let f) = ModelerPickFacts.facts(of: .edge(e), in: body), f.isStraight else { continue }
            let beside = ModelerPickFacts.faces(of: e, in: body).filter { seen.faces[$0]?.isFlat == true }
            guard let rims = beside.first.flatMap({ seen.faces[$0]?.rims() }) else { continue }
            var long: Double?
            for r in rims {
                for i in r.indices {
                    let a = r[i], b = r[(i + 1) % r.count]
                    let on = (a - f.start).length + (b - f.end).length, back = (a - f.end).length + (b - f.start).length
                    if min(on, back) < 2e-6 { long = (b - a).length }
                }
            }
            #expect(long.map { abs($0 - f.length) < 1e-9 } == true, "edge \(e) reads \(f.length) and is drawn \(long ?? 0)")
        }
    }

    @Test("A size typed in Properties is the size drawn", arguments: flatStarts)
    func aSizeTypedIsDrawn(_ start: ComboStart) throws {
        let body = try start.body()
        var typed = 0
        for id in Combo.flatFaces(body) {
            for (dimension, value) in [(ModelerPickFacts.Dimension.width, 2.3), (.height, 1.45)] {
                guard let steps = ModelerPickFacts.steps(setting: dimension, to: value, of: .face(id), in: body) else { continue }
                var b = body
                try b.run(steps)
                typed += 1
                guard let face = ComboSeen(b).faces[id] else { Issue.record("face \(id) went"); continue }
                let n = face.normal
                let level = abs(n.y) > 1 - 1e-9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0).cross(n).normalized
                let e = face.extent(dimension == .width ? level : n.cross(level))
                #expect(abs(e.hi - e.lo - value) < 1e-5, "\(dimension) of face \(id) is drawn \(e.hi - e.lo), typed \(value)")
            }
        }
        #expect(typed >= (start == .cylinder ? 0 : 12))
    }

    // MARK: What the checks found, kept

    @Test("Follow Path carries the face as it is seen, its rounded edges not part of it", arguments: [ModelerSoftening.Shape.round, .bevel])
    func sweptFromTheFaceSeen(_ shape: ModelerSoftening.Shape) throws {
        var b = try ComboStart.box.body()
        let front = try ModelerSeenFaceTests.front(b), side = try ModelerSeenFaceTests.face(b, Vec3(1, 0, 0))
        try b.run([.soften(.ids([try #require(b.edge(nearest: Vec3(1, 2, 2), within: 1e-6))]), ModelerSoftening(shape, size: 0.2))])
        let made = try #require(try b.run([.followFace(.id(front), along: .given(ModelerSweepPath(start: Vec3(1, 1, 2), segments: [.line(to: Vec3(1, 1, 3))])), hold: .follow, capped: true, into: .none)]).last)
        let ys = try #require(b.sweeps?[made]).mesh().positions.map(\.y)
        #expect(abs((ys.max() ?? 0) - 1.8) < 1e-9 && abs(ys.min() ?? 1) < 1e-9)
        // The side's corner is rounded, a true arc, or cut (the nearest
        // corners of the cut are its ends).
        let two = try #require(try b.run([.followFace(.id(side), along: .given(ModelerSweepPath(start: Vec3(2, 1, 1), segments: [.line(to: Vec3(3, 1, 1))])), hold: .follow, capped: true, into: .none)]).last)
        let near = try #require(b.sweeps?[two]).mesh().positions.map { ($0 - Vec3($0.x, 2, 2)).length }.min() ?? 0
        #expect(abs(near - 0.2 * (shape == .round ? 2.0.squareRoot() - 1 : 1)) < 1e-2, "\(near)")
    }

    @Test("Sized evenly, a solid keeps its shape: its rounds grow and shrink with it; stretched one way they keep their size")
    func roundsAreSizedWithTheSolid() throws {
        let body = try ComboStart.twoRounds.body(), f = try ModelerSeenFaceTests.front(body)
        for (factors, sizes) in [(Vec3(0.5, 0.5, 0.5), [0.05, 0.15]), (Vec3(2, 2, 2), [0.2, 0.6]), (Vec3(1.5, 1, 1), [0.1, 0.3])] {
            var b = body
            try b.run([.transformSolid(.id(f), .scale(centre: .zero, factors: factors))])
            let now = (b.softenings ?? [:]).values.map(\.size).sorted()
            #expect(zip(now, sizes).allSatisfy { abs($0 - $1) < 1e-12 } && now.count == 2, "\(factors): \(now)")
        }
        // The tape measure's resize of the whole model too.
        var b = body
        try b.run([.resize(by: 3)])
        #expect(abs(((b.softenings ?? [:]).values.map(\.size).max() ?? 0) - 0.9) < 1e-12)
        // One face sized leaves them.
        b = body
        try b.run([.transform([.face(try ModelerSeenFaceTests.face(b, Vec3(0, -1, 0)))], .scale(centre: Vec3(1, 0, 1), factors: Vec3(0.8, 0.8, 0.8)))])
        #expect((b.softenings ?? [:]).values.map(\.size).sorted() == [0.1, 0.3])
    }

    @Test("Half a rounded top pushed up keeps the round on the half left behind", arguments: [0.2, 0.3])
    func theOtherHalfKeepsItsRound(_ size: Double) throws {
        var b = try ComboStart.box.body()
        let top = try ModelerSeenFaceTests.face(b, Vec3(0, 1, 0))
        try b.run([.soften(.ids([try #require(b.edge(nearest: Vec3(1, 2, 2), within: 1e-6))]), ModelerSoftening(.round, size: size)),
                   .line(.id(top), points: [Vec3(1, 2, 0), Vec3(1, 2, 2 - size)])])
        for half in b.faces.keys.sorted() where { if case .plane(let p)? = b.faces[$0]?.surface { p.normal.y > 0.99 } else { false } }(half) {
            var c = b
            let done = try c.pushPullSettling(half, by: 0.4)
            #expect(done.droppedRounds.isEmpty)
            #expect((c.softenings ?? [:]).values.map(\.size) == [size, size])
            let s = c.softened(detail: .standard)
            #expect(s.dropped.isEmpty && c.isWhole(s))
        }
    }

    @Test("A round picked and deleted is gone, though the edge runs straight on into another")
    func aDeletedRoundStaysGone() throws {
        var b = try ComboStart.oneRound.body()
        let top = try ModelerSeenFaceTests.face(b, Vec3(0, 1, 0))
        try b.run([.line(.id(top), points: [Vec3(0, 2, 1.8), Vec3(0.9, 2, 2.93), Vec3(1.8, 2, 1.8)])])
        let picked = try #require((b.softenings ?? [:]).keys.min { x, y in
            abs(b.middle(of: .init(edge: x, forward: true)).point.x - 0.9) < abs(b.middle(of: .init(edge: y, forward: true)).point.x - 0.9)
        })
        let at = b.middle(of: .init(edge: picked, forward: true)).point
        let done = try b.delete([.edge(picked)])
        #expect(done.madeSharp == [picked])
        #expect(b.check().isEmpty)
        for (e, _) in b.softenings ?? [:] { #expect(b.points(ofEdge: e, detail: .exact).map { ($0 - at).length }.min() ?? 0 > 0.05 && Combo.segGap(at, b.points(ofEdge: e)[0], b.points(ofEdge: e)[1]) > 1e-6) }
    }

    @Test("A face copied is the face seen")
    func aCopyIsTheFaceSeen() throws {
        var b = try ComboStart.oneRound.body()
        let front = try ModelerSeenFaceTests.front(b)
        let made = try #require(try b.run([.transform([.face(front)], .move(Vec3(0, 0, 1)), copies: [1])]).last)
        #expect(abs((ComboSeen(b).faces[made]?.area ?? 0) - 3.6) < 1e-9)
    }
}
