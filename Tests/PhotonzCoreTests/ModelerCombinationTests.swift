import Foundation
@testable import PhotonzCore
import Testing

/// Every basic modelling tool run on the output of every other, on a box, a
/// cylinder, a rounded box and a blended shape (the user, 2026-12-17: "these
/// are basic features and this feels untested and unpolished"). The kit is
/// `ModelerCombination.swift`; what each result must be is
/// `Combo.problems`: sound and closed, never empty, every round that is set
/// drawn, what is seen picked and snapped to and nothing else, and its stored
/// copy (what undo and redo keep) the same body.
@Suite("The modeler holds up when its tools are combined")
struct ModelerCombinationTests {

    struct Cell: Encodable {
        var start: String
        var first: String
        var then: String
        var outcome: String
        var words: [String]
        /// Why what it should have done could not be worked out.
        var unasked: String?
    }

    /// `first` on the top face of `start`, then each tool on the face it
    /// made (or the top again): one row of the matrix the audit shows.
    static func row(_ start: ComboStart, _ a: ComboTool) throws -> [Cell] {
        var cells: [Cell] = []
        var b = try start.body()
        var none: ComboRandom?
        guard let first = Combo.step(a, on: Combo.defaultFace(b), in: b, rng: &none) else {
            return [Cell(start: start.rawValue, first: a.rawValue, then: "-", outcome: "refused", words: ["no flat face to aim at"])]
        }
        var made: Int?, seen: ComboSeen?, unasked: String?
        let r1 = Combo.run(first, on: &b, made: &made, seen: &seen, unasked: &unasked)
        cells.append(Cell(start: start.rawValue, first: a.rawValue, then: "-", outcome: r1.word, words: words(r1), unasked: unasked))
        guard r1 == .works else { return cells }
        let target = made.flatMap { ComboFace(b, $0) != nil ? $0 : nil } ?? Combo.defaultFace(b)
        for c in ComboTool.allCases {
            var b2 = b
            var none2: ComboRandom?
            guard let second = Combo.step(c, on: target, in: b2, rng: &none2) else {
                cells.append(Cell(start: start.rawValue, first: a.rawValue, then: c.rawValue, outcome: "refused", words: ["no flat face to aim at"]))
                continue
            }
            var made2: Int?, seen2 = seen, unasked2: String?
            let r2 = Combo.run(second, on: &b2, made: &made2, seen: &seen2, unasked: &unasked2)
            cells.append(Cell(start: start.rawValue, first: a.rawValue, then: c.rawValue, outcome: r2.word, words: words(r2), unasked: unasked2))
        }
        return cells
    }

    /// Every row for every start: the whole matrix.
    static var rows: [(ComboStart, ComboTool)] {
        ComboStart.allCases.flatMap { s in ComboTool.allCases.map { (s, $0) } }
    }

    static func words(_ o: ComboOutcome) -> [String] {
        switch o {
        case .works: []
        case .refused(let w): [w]
        case .wrong(let p): p
        }
    }

    /// One row per case, run side by side: a row for each start by each
    /// tool, each cell checked in full (picking and snapping too).
    @Test("The matrix: each tool then each other tool, on each kind of solid", arguments: rows.indices)
    func everyPair(_ k: Int) throws {
        let (start, tool) = Self.rows[k]
        let cells = try Self.row(start, tool)
        if let dir = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_MATRIX"] {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(cells).write(to: URL(fileURLWithPath: dir).appendingPathComponent("matrix-\(start.rawValue)-\(tool.rawValue).json"))
        }
        #expect(!cells.isEmpty)
        // Every answer is held against what a person expects. Only a panel cut
        // along a fold has none: the gap there is not measured square across.
        for c in cells { if let why = c.unasked, why != "the cut runs along a fold" { Issue.record("\(c.start): \(c.first) then \(c.then) was not judged: \(why)") } }
        for c in cells where c.outcome == "wrong" {
            Issue.record("\(c.start): \(c.first) then \(c.then): \(c.words.joined(separator: "; "))")
        }
    }

    @Test("Tools keep working on each other's results: more than half the two-step cells land on every solid but the blend")
    func mostPairsLand() throws {
        // The blend is a sweep with no flat face, which none of these tools
        // takes; on the others most combinations should land, not refuse.
        for start in [ComboStart.box, .cylinder, .roundedBox] {
            let base = try start.body()
            var landed = 0, tried = 0
            for a in [ComboTool.line, .rectangle, .pushPull, .round] {
                var b = base
                var none: ComboRandom?
                guard let first = Combo.step(a, on: Combo.defaultFace(b), in: b, rng: &none) else { continue }
                var made: Int?
                guard Combo.run(first, on: &b, made: &made, picking: false) == .works else { continue }
                for c in [ComboTool.line, .pushPull, .offset, .round] {
                    var b2 = b
                    var none2: ComboRandom?
                    guard let second = Combo.step(c, on: made ?? Combo.defaultFace(b), in: b2, rng: &none2) else { continue }
                    tried += 1
                    if Combo.run(second, on: &b2, picking: false) == .works { landed += 1 }
                }
            }
            #expect(landed * 2 > tried, "\(start): \(landed) of \(tried) landed")
        }
    }

    // MARK: Random runs

    struct Failure {
        var start: ComboStart
        var steps: [ModelerStep]
        var problems: [String]
        /// Softenings of more than one shape or size on the body.
        var mixedSoft = false
    }

    /// Random runs of 2 to 6 steps from one seed, each step aimed at the face
    /// the last made or at any flat face. Checked after every step at the
    /// coarse detail; picking and snapping, where every fourth run ended
    /// (the matrix picks after every step).
    static func randomRuns(count: Int, seed: UInt64) throws -> (runs: Int, steps: Int, refused: Int, failures: [Failure]) {
        var failures: [Failure] = []
        var stepCount = 0, refused = 0
        let starts = try ComboStart.allCases.map { ($0, try $0.body()) }
        for k in 0..<count {
            var g: ComboRandom? = ComboRandom(seed: seed &+ UInt64(k) &* 7_919)
            let (start, base) = starts[k % starts.count]
            var b = base
            var steps: [ModelerStep] = []
            var last: Int?
            var failed = false
            let n = 2 + Int((g?.next() ?? 0) % 5)
            for _ in 0..<n {
                let tool = ComboTool.allCases[Int((g?.next() ?? 0) % UInt64(ComboTool.allCases.count))]
                let flats = Combo.flatFaces(b)
                var target = last.flatMap { b.faces[$0] != nil ? $0 : nil }
                if target == nil || (g?.next() ?? 0) % 3 == 0, !flats.isEmpty {
                    target = flats[Int((g?.next() ?? 0) % UInt64(flats.count))]
                }
                // Cutting and thickening a whole body is many times the work of
                // any other step: one run in four tries them, the matrix all.
                if tool == .cutPanel || tool == .thicken, k % 16 >= 4 { continue }
                guard let step = Combo.step(tool, on: target, in: b, rng: &g) else { continue }
                steps.append(step)
                stepCount += 1
                var made: Int?
                switch Combo.run(step, on: &b, made: &made, picking: false) {
                case .wrong(let p):
                    failures.append(Failure(start: start, steps: steps, problems: p, mixedSoft: Set((b.softenings ?? [:]).values).count > 1))
                    failed = true
                case .refused:
                    refused += 1
                case .works:
                    last = made
                }
                if failed { break }
            }
            if !failed, k % 4 == 0 {
                let p = Combo.pickProblems(b)
                if !p.isEmpty { failures.append(Failure(start: start, steps: steps, problems: p, mixedSoft: Set((b.softenings ?? [:]).values).count > 1)) }
            }
        }
        return (count, stepCount, refused, failures)
    }

    /// Corners where softenings of different shape or size meet fold over:
    /// owned by soften-any-edge-in-one-step-bevel-or-round-one-e, whose log
    /// carries the repros. Only a failure that is nothing but that.
    static func isKnownCornerFold(_ f: Failure) -> Bool {
        f.problems.allSatisfy { $0.hasSuffix("drawn triangles face inward") }
            || f.mixedSoft && f.problems.allSatisfy { $0.contains("snap floats off the model") }
    }

    /// A solid moved onto a lone flat sheet lying in one of its faces'
    /// planes: the two faces overlap and a click finds only one. Owned by
    /// a-solid-moved-onto-a-flat-sheet-lying-in-one-of. Only a failure that
    /// is nothing but that, with a sheet in the model.
    static func isKnownSheetOverlap(_ f: Failure) -> Bool {
        guard f.problems.allSatisfy({ $0.contains("cannot be clicked") }), var b = try? f.start.body() else { return false }
        for step in f.steps { _ = try? b.run([step]) }
        return b.components().contains { c in
            !c.closed && c.faces.allSatisfy { if case .plane? = b.faces[$0]?.surface { true } else { false } }
        }
    }

    /// A push into a cylinder's end beside a notch drawn at its rim: the
    /// side is cut into strips whose corners the faces beside it do not have,
    /// a hairline crack. Owned by a-cylinder-notched-at-its-rim-and-pushed.
    /// Only a failure that is nothing but that, ending in a push.
    static func isKnownRimNotch(_ f: Failure) -> Bool {
        guard f.start == .cylinder, case .pushPull? = f.steps.last, f.steps.count > 2 else { return false }
        return f.problems.allSatisfy { $0.hasSuffix("open edges (a gap)") }
    }

    /// A line drawn within a hair of an edge that is there: one that ends
    /// under the end of a round leaves a line in the air when its sheet moves
    /// off, and one along a cylinder's rim a torn patch. Owned by
    /// a-very-small-line-drawn-close-to-a-rounded-edge. Only a failure that is
    /// nothing but that, with such a line among its steps.
    static func isKnownHairline(_ f: Failure) -> Bool {
        guard f.problems.allSatisfy({ $0.contains("floats off the model") || $0.hasSuffix("tangled edges") }), var b = try? f.start.body() else { return false }
        var close = false
        for step in f.steps {
            if case .line(_, let p) = step {
                let runs = b.edges.keys.map { b.points(ofEdge: $0) }
                close = close || p.contains { q in
                    runs.contains { run in
                        let d = zip(run, run.dropFirst()).map { Combo.segGap(q, $0, $1) }.min() ?? .infinity
                        return d > 1e-6 && d < 4e-3
                    }
                }
            }
            _ = try? b.run([step])
        }
        return close
    }

    static func isKnown(_ f: Failure) -> Bool { isKnownCornerFold(f) || isKnownSheetOverlap(f) || isKnownRimNotch(f) || isKnownHairline(f) }

    /// 1,008 runs in sixteen slices of 63, run side by side.
    @Test("Random runs of two to six steps leave every body sound", arguments: 0..<16)
    func randomRunsAreSound(slice: Int) throws {
        let count = Int(ProcessInfo.processInfo.environment["PHOTONZ_MODELER_RUNS"] ?? "") ?? 63
        let r = try Self.randomRuns(count: count, seed: 20_261_217 &+ UInt64(slice) &* 1_000_003)
        let known = r.failures.filter(Self.isKnown)
        let real = r.failures.filter { !Self.isKnown($0) }
        print("[modeler-combos] slice \(slice): \(r.runs) runs, \(r.steps) steps, \(r.refused) refused, \(real.count) wrong, \(known.count) known corner folds")
        var lines: [String] = []
        for f in real.prefix(Int(ProcessInfo.processInfo.environment["PHOTONZ_MODELER_SHRINK"] ?? "") ?? 3) {
            let base = try f.start.body()
            let short = Combo.shrink(f.steps, from: base)
            let w = Combo.firstWrong(short, from: base)?.problems ?? f.problems
            lines.append("\(f.start.rawValue) | \(short.count) | \(short) | \(w.joined(separator: "; "))")
        }
        for l in lines { Issue.record(Comment(rawValue: l)) }
        if let dir = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_MATRIX"] {
            try lines.joined(separator: "\n").write(toFile: dir + "/failures-\(slice).txt", atomically: true, encoding: .utf8)
        }
        #expect(real.isEmpty, "\(real.count) of \(r.runs) runs went wrong")
        #expect(r.steps > r.runs * 2, "most steps are aimed and run")
    }

    @Test("Known: a round meeting a bevel of another size folds its corner (soften-any-edge-in-one-step-bevel-or-round-one-e)")
    func insideOutCornersAreKnown() throws {
        var b = try ComboStart.box.body()
        try b.run([.soften(.solid(.id(25)), ModelerSoftening(.bevel, size: 0.1))])
        let before = b
        let step = ModelerStep.soften(.face(.id(25)), ModelerSoftening(.round, size: 0.35))
        try b.run([step])
        withKnownIssue("corner patches fold where a round meets a bevel of another size") {
            #expect(Combo.problems(b, before: before, step: step, picking: false).isEmpty)
        }
    }

    @Test("Known: a box moved onto a sheet closed beside it overlaps it (a-solid-moved-onto-a-flat-sheet-lying-in-one-of)")
    func aSolidMovedOntoASheetIsKnown() throws {
        var b = try ComboStart.box.body()
        try b.run([.split(.id(22), from: Vec3(0, 1, 2), to: Vec3(2, 1, 2)),
                   .line(.id(22), points: [Vec3(2, 0, 2), Vec3(3.05, 0.5, 2), Vec3(2, 1, 2)]),
                   .line(.last, points: [Vec3(2.35, 0.35 / 2.1, 2), Vec3(2.35, 1 - 0.35 / 2.1, 2)])])
        let before = b
        let step = ModelerStep.transformSolid(.id(22), .move(Vec3(0.3, 0, 0)))
        try b.run([step])
        withKnownIssue("a solid moved onto a sheet in its face's plane overlaps it") {
            #expect(Combo.problems(b, before: before, step: step).isEmpty)
        }
    }

    @Test("Known: a push beside a notch at a cylinder's rim leaves a hairline crack (a-cylinder-notched-at-its-rim-and-pushed)")
    func aNotchedRimIsKnown() throws {
        var b = try ComboStart.cylinder.body()
        try b.run([.line(.id(8), points: [Vec3(1.7727406610312544, 0, 1.2070552360820173), Vec3(1.9174970496975092, 0, 1.7040202476239728), Vec3(1.4000000000000001, 0, 1.692820323027551)]),
                   .line(.id(22), points: [Vec3(1.665175689842036, 0, 1.4444561864156826), Vec3(1.6475427194752894, 0, 1.3471401111811734), Vec3(1.6928203230275507, 0, 1.4000000000000008)])])
        let before = b
        let step = ModelerStep.pushPull(.id(8), by: -0.3, newFace: true)
        try b.run([step])
        withKnownIssue("the cylinder's side is drawn with corners its neighbours do not have") {
            #expect(Combo.problems(b, before: before, step: step, picking: false).isEmpty)
        }
    }

    @Test("Known: a sliver drawn at a round's end and moved off leaves a line in the air (a-very-small-line-drawn-close-to-a-rounded-edge)")
    func aSliverMovedOffARoundsEndIsKnown() throws {
        var b = try ComboStart.oneRound.body()
        try b.run([.line(.id(23), points: [Vec3(2, 2, 1.8), Vec3(2, 2.04548181992155, 1.8568398247767386), Vec3(2, 1.9966610736833148, 1.8363926104824293)])])
        let before = b
        let step = ModelerStep.transform([.face(40)], .move(Vec3(0.25, 0, 0)))
        try b.run([step])
        withKnownIssue("an edge under the end of a round stays drawn") {
            #expect(Combo.problems(b, before: before, step: step).isEmpty)
        }
    }

    @Test("Known: a line a hair from a hollowed cylinder's rim tears the face (a-very-small-line-drawn-close-to-a-rounded-edge)")
    func aLineBesideARimIsKnown() throws {
        var b = try ComboStart.cylinder.body()
        for step: ModelerStep in [.pushPull(.id(3), by: 0.8, newFace: true), .finish(.shell(open: [.id(8)], thickness: 0.03)),
                                   .offset(.id(8), by: -0.0023322586763195197, round: true, radius: 0.038870977938658666)] { try b.run([step]) }
        let before = b
        let step = ModelerStep.line(.id(26), points: [Vec3(1.6598675313179987, 0, 1.3968309981746512), Vec3(1.6856039991774634, 0, 1.4077020748785698)])
        try b.run([step])
        withKnownIssue("a face cut a third of a millimetre from its rim is drawn torn") {
            #expect(Combo.problems(b, before: before, step: step, picking: false).isEmpty)
        }
    }

    // MARK: What the matrix and the runs found, kept

    /// Each failing run found, shrunk to its fewest steps, with the fix that
    /// made it pass.
    static let regressions: [(name: String, start: ComboStart, steps: [ModelerStep])] = [
        // A sheet that only touches a solid read as a tear in its rounds, and
        // the triangle was refused for a round on the far side of the box.
        ("A triangle closed against the edge farthest from a round", .oneRound, [
            .line(.id(24), points: [Vec3(0, 0.5, 0), Vec3(-0.5, 1, 0), Vec3(0, 1.5, 0)]),
        ]),
        // A face beside a straight side lost the corner a line put on that
        // side (the triangulator dropped points in a straight line): a crack.
        ("A line across a rectangle drawn on a face", .box, [
            .draw(.rectangle(center: Vec3(1, 2, 1), width: 1, height: 0.77), on: .id(9)),
            .line(.id(35), points: [Vec3(0.9167, 2, 1.385), Vec3(0.9167, 2, 0.615)]),
        ]),
        // The side of a cylinder was cut in strips that added corners to its
        // rims the top and bottom did not have: a hairline crack all round.
        ("Two lines across a cylinder's top", .cylinder, [
            .line(.id(3), points: [Vec3(1, 1.5, 1.8), Vec3(1, 1.5, 0.2)]),
            .line(.id(3), points: [Vec3(0.6, 1.5, 1.6928203230275511), Vec3(0.6, 1.5, 0.30717967697244886)]),
        ]),
        // A rung of the side's ladder ran outside it where the rim steps up.
        ("Half a cylinder's top pushed up", .cylinder, [
            .line(.id(3), points: [Vec3(1, 1.5, 1.8), Vec3(1, 1.5, 0.2)]),
            .pushPull(.id(3), by: 0.4, newFace: false),
        ]),
        // Three corners in a line at the seam: a pushed strip starting there.
        ("A strip across a cylinder's top pushed up at its seam", .cylinder, [
            .transform([.face(3)], .move(Vec3(0, 0.5, 0))),
            .line(.id(3), points: [Vec3(0.2, 2, 1), Vec3(1.8, 2, 1)]),
            .line(.id(3), points: [Vec3(0.3071796769724491, 2, 0.6), Vec3(1.692820323027551, 2, 0.6)]),
            .pushPull(.id(3), by: 0.15, newFace: false),
        ]),
        // A push that keeps the face left the long rounds ending at the seam,
        // set but never drawn.
        ("A rounded box's end pushed out, keeping the face", .roundedBox, [
            .pushPull(.id(23), by: 0.8, newFace: true),
        ]),
        // The same, pushed in: its sides folded back over the box's own.
        ("A box's end pushed in, keeping the face", .box, [
            .pushPull(.id(23), by: -0.3, newFace: true),
        ]),
        ("A rounded box's end pushed in, keeping the face", .roundedBox, [
            .pushPull(.id(23), by: -0.3, newFace: true),
        ]),
        // A push next to a face grown at an angle: the rounds that meet it
        // cannot close and are taken off, never left set and undrawn.
        ("A rounded box's end grown, then pushed", .roundedBox, [
            .transform([.face(23)], .scale(centre: Vec3(2, 1, 1), factors: Vec3(1, 1.25, 1.25))),
            .pushPull(.id(23), by: 0.15, newFace: false),
        ]),
        // A corner part way along another edge after a join: the two edges
        // lay over each other, a crack beside them.
        ("Half a cylinder's base, cut through its seam, pushed in", .cylinder, [
            .split(.id(8), from: Vec3(0.2, 0, 1), to: Vec3(1.8, 0, 1)),
            .pushPull(.id(12), by: -0.3, newFace: false),
        ]),
        ("The same, keeping the face", .cylinder, [
            .split(.id(8), from: Vec3(0.2, 0, 1), to: Vec3(1.8, 0, 1)),
            .pushPull(.id(12), by: -0.3, newFace: true),
        ]),
        ("A pocket's floor pushed back up, keeping the face", .box, [
            .line(.id(25), points: [Vec3(0, 1, 0), Vec3(0, 1, 2)]),
            .pushPull(.id(25), by: -0.3, newFace: true),
            .pushPull(.id(25), by: 0.15, newFace: true),
        ]),
        // A corner on a face's edge, read after a turn, blocked no ear: the
        // ear covered it, a crack beside the face next to it.
        ("A line across the top, then the box turned", .box, [
            .line(.id(9), points: [Vec3(0, 2, 1), Vec3(2, 2, 1)]),
            .transformSolid(.id(26), .rotate(centre: Vec3(1.2071067811865475, 0, 1.5), axis: Vec3(1, 0, 0), degrees: -45)),
        ]),
        ("A rounded box's top cut across, then pushed keeping the face", .roundedBox, [
            .split(.id(9), from: Vec3(0, 2, 1.4227932187381618), to: Vec3(2, 2, 0.5772067812618382)),
            .pushPull(.id(9), by: 0.15, newFace: true),
        ]),
        // A bevelled edge carried on by a push ends in a straight cut, but
        // its middle snap sat on the round the cut is a chord of: a snap
        // floating off the model.
        ("A bevelled box's base cut across, then pushed keeping the face", .box, [
            .soften(.solid(.id(25)), ModelerSoftening(.bevel, size: 0.1)),
            .line(.id(24), points: [Vec3(2, 0.5772067812618382, 0), Vec3(0, 1.4227932187381618, 0)]),
            .pushPull(.id(24), by: 0.4, newFace: true),
        ]),
    ]

    @Test("Each combination that once went wrong is sound", arguments: regressions.indices)
    func regression(_ k: Int) throws {
        let r = Self.regressions[k]
        var b = try r.start.body()
        for (i, step) in r.steps.enumerated() {
            let outcome = Combo.run(step, on: &b)
            #expect(outcome == .works, "\(r.name), step \(i + 1): \(outcome)")
        }
    }

    /// An offset is measured from the edge a rounded face shows, so one less
    /// than the round's size lands clear of it (it was refused until
    /// 2026-12-24, measured from the edge before the rounding).
    @Test("An offset smaller than the round beside it lands inside the face seen", arguments: [
        ModelerStep.offset(.id(22), by: -0.15, round: true), .offset(.id(9), by: -0.15, round: false),
    ])
    func offsetBesideARound(_ step: ModelerStep) throws {
        var b = try ComboStart.roundedBox.body()
        #expect(Combo.run(step, on: &b) == .works)
    }

    /// Shapes drawn onto a round's strip are refused with a sentence, never
    /// landed torn.
    @Test("A shape drawn onto a round is refused, and says why", arguments: [
        ModelerStep.draw(.circle(center: Vec3(1, 1, 0), radius: 0.9), on: .id(24)),
    ])
    func ontoARound(_ step: ModelerStep) throws {
        var b = try ComboStart.roundedBox.body()
        let before = b
        guard case .refused(let words) = Combo.run(step, on: &b) else {
            Issue.record("landed: \(step)")
            return
        }
        #expect(b == before)
        #expect(words.contains("round"))
    }

    // MARK: The user's three, as combinations

    /// The user, 2026-12-17, three bugs in five minutes. Each is a cell of the
    /// matrix; here they are by name.
    @Test("Round an edge, then click it: the click lands on the round's own lines")
    func roundThenClick() throws {
        var b = try ComboStart.box.body()
        let step = ModelerStep.soften(.face(.id(9)), ModelerSoftening(.round, size: 0.193))
        #expect(Combo.run(step, on: &b) == .works)
        #expect(Combo.pickProblems(b).isEmpty)
    }

    @Test("Round every edge, cut a strip off the front and push it: the rounds come along and the solid stays whole")
    func roundThenPush() throws {
        var b = try ComboStart.roundedBox.body()
        let front = try #require(Combo.flatFaces(b).first { id in
            if case .plane(let p)? = b.faces[id]?.surface { return abs(p.normal.z - 1) < 1e-9 }
            return false
        })
        #expect(Combo.run(.split(.id(front), from: Vec3(0, 1, 2), to: Vec3(2, 1, 2)), on: &b) == .works)
        let strip = try #require(Combo.flatFaces(b).first { id in
            guard case .plane(let p)? = b.faces[id]?.surface, abs(p.normal.z - 1) < 1e-9 else { return false }
            return (b.outline(of: id) ?? []).allSatisfy { $0.y >= 1 - 1e-9 }
        })
        #expect(Combo.run(.pushPull(.id(strip), by: 1.25, newFace: false), on: &b) == .works)
        #expect(b.softenings?.isEmpty == false)
    }

    @Test("Bevel the front's edges, then push the front: the model is still there")
    func bevelThenPush() throws {
        var b = try ComboStart.box.body()
        let front = try #require(Combo.flatFaces(b).first { id in
            if case .plane(let p)? = b.faces[id]?.surface { return abs(p.normal.z - 1) < 1e-9 }
            return false
        })
        #expect(Combo.run(.soften(.face(.id(front)), ModelerSoftening(.bevel, size: 0.2)), on: &b) == .works)
        for d in [1.0, -0.5] {
            var c = b
            #expect(Combo.run(.pushPull(.id(front), by: d, newFace: false), on: &c) == .works, "pushed \(d)")
            #expect(!c.softened(detail: .standard).triangles.isEmpty)
        }
    }
}
