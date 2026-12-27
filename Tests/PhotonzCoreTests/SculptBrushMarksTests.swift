import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The brushes with a shape of their own, judged by the cut across the mark
/// they leave: what a sculptor knows each by. Every bar here is one the
/// nearest older brush fails.
struct SculptBrushMarksTests {

    static let ballRadius = 0.1, radius = 0.03

    static let ball: SculptMesh = {
        let s = SculptSkeleton(balls: [SculptBall(center: .zero, radius: ballRadius, parent: nil)], mirror: false)
        return (try? s.skin(detail: 0.008)) ?? SculptMesh()
    }()

    /// A stroke over the ball's front, left to right along y = 0.
    static let path: [Vec3] = (0...12).map { i in
        let a = Double(i) / 12 * 1.0 - 0.5
        return Vec3(ballRadius * sin(a), 0, ballRadius * cos(a))
    }

    static func laid(_ brush: SculptBrush, on m: SculptMesh = ball, strength: Double = 0.6, invert: Bool = false, passes: Int = 1, path: [Vec3] = path) throws -> SculptMesh {
        var m = m
        for _ in 0..<passes {
            m = try m.stroked(SculptStroke(brush: brush, path: path, radius: radius, strength: strength, invert: invert, symmetry: [],
                                           detail: radius / max(brush.fineness, 12)), detail: 0.008)
        }
        return m
    }

    /// Heights above the ball across the middle of the stroke, in brush
    /// radii, every tenth of one from -1.2 to 1.2.
    static func section(_ m: SculptMesh) -> [Double] {
        let steps = 24
        return (0...steps).map { k in
            let y = (Double(k) / Double(steps) * 2.4 - 1.2) * radius
            let ray = ModelerRay(origin: Vec3(0, y, 1), direction: Vec3(0, 0, -1))
            guard let hit = m.hit(ray) else { return 0 }
            return (hit.point.length - ballRadius) / radius
        }
    }

    /// How wide the mark is where it is `share` of its height, in radii.
    static func width(_ s: [Double], at share: Double) -> Double {
        let bar = (s.map(abs).max() ?? 0) * share
        var wide = 0.0
        for (a, b) in zip(s.map(abs), s.dropFirst().map(abs)) {
            if a >= bar && b >= bar { wide += 0.1 } else if (a >= bar) != (b >= bar) { wide += 0.1 * (max(a, b) - bar) / abs(a - b) }
        }
        return wide
    }

    static func words(_ s: [Double]) -> String { s.map { String(format: "%.2f", $0) }.joined(separator: " ") }

    @Test("Clay Strips has a flat top and square sides, where Draw is a mound")
    func stripsAreSquare() throws {
        let strip = Self.section(try Self.laid(.clayStrips)), mound = Self.section(try Self.laid(.draw))
        print("[marks] strips \(Self.words(strip))\n[marks] draw   \(Self.words(mound))")
        func square(_ s: [Double]) -> Double { Self.width(s, at: 0.8) / Self.width(s, at: 0.2) }
        #expect(square(strip) >= 0.8, "strips \(square(strip))")
        #expect(square(mound) < 0.6, "draw \(square(mound))")
    }

    @Test("Clay Layers stacks: each pass adds as much again and keeps a flat top")
    func layersStack() throws {
        let one = Self.section(try Self.laid(.clayLayers)), two = Self.section(try Self.laid(.clayLayers, passes: 2))
        print("[marks] layers \(Self.words(one))\n[marks] twice  \(Self.words(two))")
        let a = one.max() ?? 0, b = two.max() ?? 0
        #expect(a > 0.15 && b > a * 1.7, "one pass \(a), two \(b)")
        #expect(Self.width(two, at: 0.7) >= 1.0, "the top is \(Self.width(two, at: 0.7)) wide")
        // Inverted it digs.
        let dug = Self.section(try Self.laid(.clayLayers, invert: true))
        #expect((dug.min() ?? 0) < -0.15)
    }

    @Test("Crease cuts a narrow line: half its depth down it is under half a brush radius wide")
    func creaseIsNarrow() throws {
        let s = Self.section(try Self.laid(.crease, strength: 1))
        print("[marks] crease \(Self.words(s))")
        #expect((s.min() ?? 0) < -0.2, "only \(s.min() ?? 0) deep")
        #expect(Self.width(s, at: 0.5) < 0.5, "\(Self.width(s, at: 0.5)) wide")
        // It was 0.7 before; Draw turned over still is.
        #expect(Self.width(Self.section(try Self.laid(.draw, strength: 1, invert: true)), at: 0.5) > 0.6)
    }

    @Test("Groove has a flat floor, steep sides and a raised lip each side")
    func grooveHasLips() throws {
        let s = Self.section(try Self.laid(.groove, strength: 0.8))
        print("[marks] groove \(Self.words(s))")
        #expect((s.min() ?? 0) < -0.3)
        #expect(Array(s[0...9]).max() ?? 0 > 0.03 && Array(s[15...24]).max() ?? 0 > 0.03, "no lips")
        #expect(Self.width(s, at: 0.8) >= 0.3, "the floor is \(Self.width(s, at: 0.8)) wide")
    }

    @Test("Rake scores five lines side by side")
    func rakeHasTeeth() throws {
        let m = try Self.laid(.rake, strength: 1)
        // Finer than `section`: a tooth is 0.36 radii.
        let s = (0...80).map { k -> Double in
            let y = (Double(k) / 80 * 2 - 1) * Self.radius
            return m.hit(ModelerRay(origin: Vec3(0, y, 1), direction: Vec3(0, 0, -1))).map { ($0.point.length - Self.ballRadius) / Self.radius } ?? 0
        }
        let valleys = (3..<(s.count - 3)).filter { k in s[k] < -0.04 && s[(k - 3)...(k + 3)].min() == s[k] }
        // Two readings alike on one floor are one valley.
        let lines = valleys.enumerated().filter { $0.offset == 0 || $0.element - valleys[$0.offset - 1] > 4 }.count
        print("[marks] rake \(Self.words(s)): \(lines) lines")
        #expect(lines == 5, "\(lines) lines")
    }

    @Test("Chisel leaves separate chips along its way, each ending in a wall")
    func chiselChips() throws {
        let m = try Self.laid(.chisel, strength: 0.8)
        let along = (0...70).map { k -> Double in
            let a = Double(k) / 70 * 0.9 - 0.45
            let way = Vec3(sin(a), 0, cos(a))
            return m.hit(ModelerRay(origin: way, direction: way * -1)).map { ($0.point.length - Self.ballRadius) / Self.radius } ?? 0
        }
        print("[marks] chisel \(Self.words(along))")
        #expect((along.min() ?? 0) < -0.1)
        // Deeper, deeper, then up at the wall: it turns once a chip.
        var turns = 0, going = 0
        var from = along[0]
        for h in along {
            if abs(h - from) > 0.025 {
                let way = h > from ? 1 : -1
                if way != going { (turns, going) = (turns + 1, way) }
                from = h
            } else if (h > from) == (going > 0) { from = h }
        }
        // The way is three chips long.
        #expect(turns >= 3, "\(turns) turns along the way")
    }

    @Test("Trim only shaves and Polish planes: a rough patch ends flatter, and Trim raises nothing")
    func planes() throws {
        let rough = try Self.laid(.rake, strength: 1)
        func bumps(_ m: SculptMesh) -> Double {
            let s = Self.section(m)[6...18]
            return zip(s.dropFirst(), s).map { abs($0 - $1) }.reduce(0, +)
        }
        let trimmed = try Self.laid(.trim, on: rough, passes: 2), polished = try Self.laid(.polish, on: rough, passes: 2)
        print("[marks] rough \(bumps(rough)) trimmed \(bumps(trimmed)) polished \(bumps(polished))")
        #expect(bumps(trimmed) < bumps(rough) * 0.6 && bumps(polished) < bumps(rough) * 0.6)
        let cut = try Self.laid(.trim)
        #expect((cut.positions.map { Double(sculptLength($0)) }.max() ?? 1) <= Self.ballRadius * 1.004, "trim raised something")
        #expect((Self.section(cut).min() ?? 0) < -0.03)
    }

    @Test("Every new brush, either way round, leaves the surface closed with no thin triangle")
    func sound() throws {
        for brush in SculptBrush.allCases where brush.isBlade {
            for invert in [false, true] {
                let q = try Self.laid(brush, strength: 1, invert: invert, path: Array(Self.path[4...7])).quality
                #expect(q.closed && q.pieces == 1 && q.volume > 0, "\(brush) \(invert)")
                #expect(q.smallestAngle >= 15, "\(brush) \(invert): \(q.smallestAngle) degrees")
            }
        }
    }

    @Test("Strokes across each other's walls still leave no thin triangle")
    func crossed() throws {
        var m = try Self.laid(.clayLayers, passes: 3)
        func across(_ x: Double) -> [Vec3] {
            (0...12).map { i in
                let a = Double(i) / 12 * 0.9 - 0.45
                return Vec3(x, Self.ballRadius * sin(a), Self.ballRadius * cos(a))
            }
        }
        // A groove over the slab's sides, a fine line in the groove, chips
        // over both: before the last mend gave way this left one of 3 degrees.
        for (brush, x, r) in [(SculptBrush.groove, 0.0, 0.016), (.crease, 0.0, 0.014), (.crease, 0.015, 0.012), (.groove, -0.02, 0.012), (.chisel, 0.01, 0.022)] {
            m = try m.stroked(SculptStroke(brush: brush, path: across(x), radius: r, strength: 0.8, symmetry: [], detail: r / brush.fineness), detail: 0.008)
            #expect(m.quality.smallestAngle >= 14.5 && m.quality.closed, "\(brush): \(m.quality.smallestAngle)")
        }
    }

    @Test("A wide brush over fine carving keeps it: it adds triangles, never takes finer ones away")
    func keepsFineWork() throws {
        // A fine line in the front, an eighth of the wide brush across.
        var m = Self.ball
        func on(_ x: Double, _ y: Double) -> Vec3 { Vec3(x, y, (Self.ballRadius * Self.ballRadius - x * x - y * y).squareRoot()) }
        m = try m.stroked(SculptStroke(brush: .crease, path: [on(-0.02, 0), on(0.02, 0)], radius: 0.008, strength: 0.8, symmetry: [], detail: 0.008 / 12), detail: 0.008)
        // How far the line dips under the ground just beside it.
        func dip(_ m: SculptMesh) -> Double {
            func z(_ y: Double) -> Double { m.hit(ModelerRay(origin: Vec3(0, y, 1), direction: Vec3(0, 0, -1)))?.point.z ?? 0 }
            let low = stride(from: -0.003, through: 0.003, by: 0.0005).map(z).min() ?? 0
            return (z(0.008) + z(-0.008)) / 2 - low
        }
        let before = dip(m)
        for brush in [SculptBrush.grab, .draw] {
            let path = brush.drags ? [on(0, 0), on(0, 0) + Vec3(0, 0, 0.004)] : [on(0, 0), on(0.001, 0)]
            let out = try m.stroked(SculptStroke(brush: brush, path: path, radius: 0.05, strength: 0.2, symmetry: [], detail: 0.05 / 8), detail: 0.008)
            #expect(Double(out.triangles.count) > Double(m.triangles.count) * 0.93, "\(brush) left \(out.triangles.count) of \(m.triangles.count) triangles")
            #expect(dip(out) > before * 0.88, "\(brush): the line was \(before) deep and is \(dip(out))")
            #expect(out.quality.closed && out.quality.smallestAngle >= 14.5, "\(brush): \(out.quality.smallestAngle)")
        }
    }

    @Test("Smooth evens a bump as well on fine triangles as on coarse ones")
    func smoothsFineSurfaces() throws {
        let here = [Vec3(-0.004, 0, 0.1), Vec3(0.004, 0, 0.1)]
        func left(_ detail: Double) throws -> Double {
            let bumped = try Self.ball.stroked(SculptStroke(brush: .draw, path: here, radius: 0.012, strength: 1, symmetry: [], detail: detail), detail: 0.008)
            let out = try bumped.stroked(SculptStroke(brush: .smooth, path: [here[0], here[1], here[0], here[1]], radius: 0.03, strength: 0.6, symmetry: [], detail: 0.03 / 8), detail: 0.008)
            func top(_ m: SculptMesh) -> Double { (m.hit(ModelerRay(origin: Vec3(0, 0, 1), direction: Vec3(0, 0, -1)))?.point.z ?? 0) - Self.ballRadius }
            return top(out) / top(bumped)
        }
        let coarse = try left(0.003), fine = try left(0.001)
        print("[marks] smooth leaves \(coarse) of a bump on coarse triangles, \(fine) on fine")
        #expect(coarse < 0.6 && fine < 0.6)
    }

    // MARK: Moving

    /// Two rods side by side, joined at the far end: two lips.
    static let fork: SculptMesh = {
        let s = SculptSkeleton(balls: [SculptBall(center: Vec3(-0.15, 0, 0), radius: 0.03, parent: nil),
                                       SculptBall(center: Vec3(-0.12, 0.035, 0), radius: 0.02, parent: 0), SculptBall(center: Vec3(0.12, 0.024, 0), radius: 0.02, parent: 1),
                                       SculptBall(center: Vec3(-0.12, -0.035, 0), radius: 0.02, parent: 0), SculptBall(center: Vec3(0.12, -0.024, 0), radius: 0.02, parent: 3)],
                                mirror: false)
        return (try? s.skin(detail: 0.007)) ?? SculptMesh()
    }()

    @Test("Grab takes everything in the ring; Grab Connected takes one lip and leaves the other")
    func lips() throws {
        let path = [Vec3(0.12, 0.024, 0.02), Vec3(0.12, 0.054, 0.02)]
        func lower(_ m: SculptMesh) -> Float { m.positions.filter { $0.x > 0.115 }.map(\.y).min() ?? 0 }
        func upper(_ m: SculptMesh) -> Float { m.positions.filter { $0.x > 0.115 }.map(\.y).max() ?? 0 }
        let both = try Self.fork.stroked(SculptStroke(brush: .grab, path: path, radius: 0.09, strength: 1, symmetry: [], detail: 0.007), detail: 0.007)
        let one = try Self.fork.stroked(SculptStroke(brush: .grabConnected, path: path, radius: 0.09, strength: 1, symmetry: [], detail: 0.007), detail: 0.007)
        #expect(upper(both) - upper(Self.fork) > 0.015 && upper(one) - upper(Self.fork) > 0.015)
        #expect(lower(both) - lower(Self.fork) > 0.003, "grab left the lower lip: \(lower(both) - lower(Self.fork))")
        #expect(abs(lower(one) - lower(Self.fork)) < 0.0005, "grab connected moved the lower lip by \(lower(one) - lower(Self.fork))")
        #expect(both.quality.closed && one.quality.closed)
    }

    @Test("A pull narrows to a round tip and has no lumps")
    func pullIsAHorn() throws {
        let r = 0.03
        let m = try Self.ball.stroked(SculptStroke(brush: .snakeHook, path: [Vec3(0.1, 0, 0), Vec3(0.1 + 5 * r, 0, 0)], radius: r, strength: 1, symmetry: [], detail: r / 8), detail: 0.008)
        func thick(_ x: Double) -> Double {
            m.hit(ModelerRay(origin: Vec3(x, 0, 1), direction: Vec3(0, 0, -1))).map(\.point.z) ?? 0
        }
        let near = thick(0.1 + 1.5 * r), far = thick(0.1 + 4 * r)
        print("[marks] horn \(near) thick near, \(far) far, out to \(m.positions.map(\.x).max() ?? 0)")
        #expect(far < near * 0.92 && far > near * 0.5, "\(near) to \(far)")
        // Rounded: half way out from the middle the tip stands back.
        let tip = Double(m.positions.map(\.x).max() ?? 0)
        let shoulder = m.positions.filter { ($0.y * $0.y + $0.z * $0.z).squareRoot() > Float(far) * 0.7 }.map(\.x).max() ?? 0
        #expect(tip - Double(shoulder) > 0.1 * far, "the tip is flat")
        // Lumps: how much neighbouring triangles turn along the smooth side
        // of the horn, less what a clean tube this thick turns.
        var by: [UInt64: SIMD3<Float>] = [:]
        var turns: [Double] = []
        for t in m.triangles {
            let p = [t.x, t.y, t.z].map { m.positions[Int($0)] }
            guard p.allSatisfy({ Double($0.x) > 0.1 + 1.5 * r && Double($0.x) < 0.1 + 4 * r }) else { continue }
            let n = sculptCross(p[1] - p[0], p[2] - p[0]) / max(sculptLength(sculptCross(p[1] - p[0], p[2] - p[0])), 1e-20)
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let other = by[key] { turns.append(sculptAngle(n, other) * 180 / .pi) } else { by[key] = n }
            }
        }
        let mean = turns.reduce(0, +) / Double(max(turns.count, 1))
        print("[marks] horn turns \(mean) degrees over \(turns.count) edges, most \(turns.max() ?? 0)")
        #expect((turns.max() ?? 90) < 32, "a lump of \(turns.max() ?? 0) degrees")
    }

    @Test("A long move cut short by the clock goes on from where it got to and ends where it would have")
    func slices() throws {
        func pulled(sliced: Bool) throws -> (SculptMesh, Int) {
            let live = SculptLive(Self.ball, detail: 0.008)
            try live.begin(SculptStroke(brush: .snakeHook, path: [], radius: 0.03, strength: 1, symmetry: []), at: Vec3(0.1, 0, 0))
            var goes = 0
            repeat {
                live.move(to: Vec3(0.2, 0, 0), until: sliced ? 1 : .max)
                goes += 1
            } while live.isBehind && goes < 200
            let marked = try live.end()
            #expect(marked)
            return (live.mesh, goes)
        }
        let (whole, once) = try pulled(sliced: false), (cut, many) = try pulled(sliced: true)
        #expect(once == 1 && many > 5, "\(many) goes")
        let a = whole.positions.map(\.x).max() ?? 0, b = cut.positions.map(\.x).max() ?? 0
        #expect(abs(a - b) < 0.001 && cut.quality.closed, "\(a) against \(b)")
    }

    // MARK: The bar

    @Test("Shift and a letter steps through a letter's group, from the brush last used there")
    func groups() {
        var d = SculptDesk()
        #expect(SculptGroup.allCases.map(\.title) == ["Balls", "Shape", "Build", "Move", "Carve", "Even", "Texture", "Mask", "Slice", "Stamp"])
        #expect(SculptGroup.build.tools == [.clayLayers, .clayStrips, .clay, .draw, .inflate, .horn, .spikes], "clay first")
        #expect(d.worn(by: .build) == .clayLayers && d.worn(by: .carve) == .crease)
        d.take(.clayStrips)
        #expect(d.worn(by: .build) == .clayStrips && d.tool.group == .build)
        #expect(d.cycled(forLetter: "X") == .clay)
        d.take(.pinch)
        #expect(d.worn(by: .build) == .clayStrips, "another group's brush leaves it")
        #expect(d.cycled(forLetter: "s") == .smooth, "round to the first")
        #expect(d.cycled(forLetter: "c") == .clayStrips, "from another group, the one last used there")
        #expect(d.cycled(forLetter: "z") == nil)
        #expect(SculptGroup.even.cycleLine == "\u{21E7}S cycles" && SculptGroup.balls.cycleLine == "\u{21E7}B cycles")
    }

    @Test("Sculpting starts with Pull in hand: the first drag on a ball of clay does what a hand would")
    func firstBrush() {
        var d = SculptDesk()
        d.takeBrush()
        #expect(d.tool == .pull && d.way() == .out)
        d.take(.clayLayers)
        d.take(.balls)
        d.takeBrush()
        #expect(d.tool == .clayLayers && d.settings.size == 60 && d.settings.strength == 0.6)
    }

    @Test("Every brush is in the chooser once, eight across, so an arrow key goes straight up and down")
    func chooser() {
        let shown = SculptSample.tools
        #expect(Set(shown) == Set(SculptTool.allCases.filter { ![.balls, .shape].contains($0.group) }) && Set(shown).count == shown.count)
        #expect(shown.first == .clayLayers)
        for row in SculptGroup.chooserRows.dropLast() { #expect(row.flatMap(\.tools).count == SculptGroup.chooserColumns, "\(row)") }
        #expect(SculptTool.allCases.compactMap(\.letter).count == 18, "the letters keep working")
    }

    @Test("What is done to clay every day stands on the bar by name, few enough to read, each with a key")
    func bar() {
        #expect(SculptTool.bar.map(\.title) == ["Push", "Pull", "Stretch", "Add Clay", "Smooth"])
        #expect(SculptTool.bar.map(\.keyName) == ["U", "K", "W", "D", "S"])
        #expect(SculptTool.bar.count + 3 <= 8, "with Symmetry, Brushes and Done")
        #expect(SculptTool.addClay.strengthTitle == "Softness")
        for tool in SculptTool.bar + SculptTool.skeletonBar { #expect((tool.firstWords?.count ?? 99) <= 30, "\(tool) says what to do") }
        // Rubbed along like a brush, the brush that does that is named.
        #expect(SculptTool.push.meantWords(dragged: 20, size: 110) == nil && SculptTool.addClay.meantWords(dragged: 0, size: 110) == nil)
        #expect(SculptTool.push.meantWords(dragged: 100, size: 40)?.contains(SculptTool.groove.title) == true)
        #expect(SculptTool.addClay.meantWords(dragged: 60, size: 110)?.contains(SculptTool.clay.title) == true)
        #expect(SculptTool.allCases.allSatisfy { ($0.meantWords(dragged: 500, size: 40)?.count ?? 0) <= 30 })
    }

    @Test("A skeleton's bar names moving a ball beside growing one, each with a key")
    func skeletonBar() {
        #expect(SculptTool.skeletonBar.map(\.title) == ["Balls", "Move"])
        #expect(SculptTool.skeletonBar.map(\.keyName) == ["B", "V"])
        #expect(SculptTool.allCases.filter(\.isOfBalls) == SculptTool.skeletonBar)
        #expect(SculptTool.moveBall.brush == nil)
    }

    @Test("A tool that Option turns round says so, in few enough words to read")
    func turned() {
        #expect(SculptTool.allCases.filter { $0.turnedWords != nil } == [.push, .pull])
        for tool in SculptTool.allCases { #expect((tool.turnedWords?.count ?? 0) <= 30, "\(tool)") }
    }

    @Test("Each brush's picture is its own mark: none empty, and no two alike", arguments: [0, 1, 2, 3])
    func samples(_ part: Int) throws {
        // A quarter of the size they are shown at and of coarser clay: what is
        // asked is whether they differ, and the suite runs unoptimized.
        let row = SculptGroup.chooserRows[part].flatMap(\.tools)
        let pictures = try row.map { try #require(SculptSample.picture($0, width: 39, height: 26, coarse: 2.2), "\($0) has no picture") }
        func apart(_ a: SculptPicture, _ b: SculptPicture) -> Double {
            Double(zip(a.bytes, b.bytes).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.bytes.count)
        }
        for i in pictures.indices {
            #expect(pictures[i].bytes.contains { $0 > 100 }, "\(row[i]) is blank")
            for j in 0..<i { #expect(apart(pictures[i], pictures[j]) > 2, "\(row[i]) and \(row[j]): \(apart(pictures[i], pictures[j]))") }
        }
    }

    // MARK: Clay as it comes

    /// One stroke of each, laid as the brush first comes: laid once, asked
    /// about by several tests.
    static let firsts: [SculptTool: SculptMesh] = {
        var out: [SculptTool: SculptMesh] = [:]
        for tool in [SculptTool.clayLayers, .clayStrips, .clay, .draw] {
            out[tool] = tool.brush.flatMap { try? laid($0, strength: SculptBrushSettings.standard(for: tool).strength) }
        }
        return out
    }()

    static func first(_ tool: SculptTool) throws -> [Double] { section(try #require(firsts[tool])) }

    /// How far it takes to go from a fifth of the height to four fifths, on
    /// the way up, in radii.
    static func climb(_ s: [Double]) -> Double { (width(s, at: 0.2) - width(s, at: 0.8)) / 2 }

    @Test("At its first settings one stroke of clay stands well up",
          arguments: [(SculptTool.clayLayers, 0.42), (.clayStrips, 0.3), (.clay, 0.34), (.draw, 0.33)])
    func standsUp(_ tool: SculptTool, _ least: Double) throws {
        // Until 2026-12-23: 0.25, 0.15, 0.22 and 0.24 of the brush's radius, a
        // faint swelling, whichever was in hand.
        let s = try Self.first(tool)
        print("[marks] first \(tool) \(Self.words(s))")
        #expect((s.max() ?? 0) >= least, "\(tool) stands \(s.max() ?? 0)")
    }

    @Test("Clay Layers and Clay Strips keep a readable edge: the side climbs in a sixth of the brush's radius")
    func edgesRead() throws {
        let layers = Self.climb(try Self.first(.clayLayers)), strips = Self.climb(try Self.first(.clayStrips))
        // It climbed in 0.3 until 2026-12-23, as Draw does.
        #expect(layers < 0.17, "\(layers)")
        #expect(strips < 0.13, "\(strips)")
        // Draw's is a round ridge.
        let ridge = Self.climb(try Self.first(.draw))
        #expect(ridge > 0.2, "\(ridge)")
    }

    @Test("Crossing strokes stack: where one goes over another it stands well above either alone", arguments: [SculptTool.clayLayers, .clayStrips, .clay])
    func crossingStacks(_ tool: SculptTool) throws {
        let up: [Vec3] = Self.path.map { Vec3(0, $0.x, $0.z) }
        let brush = try #require(tool.brush), strength = SculptBrushSettings.standard(for: tool).strength
        let one = try #require(Self.firsts[tool]), both = try Self.laid(brush, on: one, strength: strength, path: up)
        func high(_ m: SculptMesh) -> Double { Self.section(m)[12] }
        #expect(high(both) > high(one) * 1.4, "\(tool): \(high(one)) then \(high(both))")
    }

    @Test("Clay going back and forth over one place stays a mass that grows evenly, and never runs away")
    func clayDoesNotRunAway() throws {
        var m = try #require(Self.firsts[.clay]), heights = [Self.section(m).max() ?? 0]
        for _ in 0..<2 {
            m = try Self.laid(.clay, on: m, strength: 0.6)
            heights.append(Self.section(m).max() ?? 0)
        }
        print("[marks] clay by passes \(heights)")
        for (a, b) in zip(heights, heights.dropFirst()) { #expect(b > a && b - a < 0.6, "\(heights)") }
    }

    @Test("Each tool's mark fits its square and is like no other's")
    func marks() {
        let square = CGRect(x: 0, y: 0, width: SculptTool.markSide, height: SculptTool.markSide).insetBy(dx: 0.7, dy: 0.7)
        for tool in SculptTool.allCases {
            #expect(square.contains(tool.mark.boundingBoxOfPath), "\(tool): \(tool.mark.boundingBoxOfPath)")
            #expect(tool.mark.boundingBoxOfPath.width > 11 && tool.mark.boundingBoxOfPath.height > 3.5, "\(tool)")
        }
        #expect(Set(SculptTool.allCases.map { "\($0.mark)" }).count == SculptTool.allCases.count)
    }

    @Test("A skin asked for finer than it can be says how fine it came out")
    func skinSaysItsDetail() throws {
        // Two small balls far apart: a big box to look through, little skin.
        let s = SculptSkeleton(balls: [SculptBall(center: .zero, radius: 0.03, parent: nil), SculptBall(center: Vec3(1, 1, 1), radius: 0.03, parent: 0)], mirror: false)
        let made = try s.skinned(detail: 0.004)
        #expect(made.detail > 0.004 * 1.1, "said \(made.detail)")
        #expect(abs(made.mesh.quality.typicalEdge / made.detail - 1) < 0.35, "edges \(made.mesh.quality.typicalEdge) against \(made.detail)")
    }
}
