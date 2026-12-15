import Foundation
import Testing
@testable import PhotonzCore

/// Editing the cage: extrude, inset, loop cut, slide, bridge, merge and
/// dissolve, each leaving a sound cage or refusing and leaving it as it was;
/// and a fuzz of 2,000 random edits that never leaves an unsound cage.
struct ModelerCageEditTests {

    typealias E = ModelerCage.EdgeKey

    static func expectSound(_ c: ModelerCage, closed: Bool = true, _ what: String = "") {
        #expect(c.problems().isEmpty, "\(what): \(c.problems())")
        if closed { #expect(c.isClosed, "\(what): open edges \(c.openEdges)") }
        #expect(c.cageVolume > 0 || !closed, "\(what): volume \(c.cageVolume)")
    }

    static let top = 1 // the box's z+ face: points 4, 5, 7, 6

    @Test("Extruding a face pulls out a new face with four sides, and the volume grows by its area times the distance")
    func extrudeFace() throws {
        var c = ModelerCage.box()
        let moved = try c.extrude(faces: [Self.top], by: 1)
        #expect(moved == [Self.top])
        Self.expectSound(c, "extrude")
        #expect(c.faces.count == 10)
        #expect(c.points.count == 12)
        #expect(abs(c.cageVolume - 12) < 1e-9)
        #expect(abs(c.centre(of: Self.top).z - 2) < 1e-9)
    }

    @Test("Extruding two neighbouring faces moves them as one piece: no wall between them")
    func extrudeRegion() throws {
        var c = ModelerCage.box()
        let front = 2 // y-
        _ = try c.extrude(faces: [Self.top, front], by: 0.5)
        Self.expectSound(c, "region")
        #expect(c.faces.count == 12) // 6 + 6 walls round the pair's outline
        #expect(c.points.count == 8 + 6)
        // The shared edge moved diagonally, out along both faces' facing.
        #expect(c.cageVolume > 8)
    }

    @Test("Extruding faces on opposite sides pulls each side out along its own facing")
    func extrudeApart() throws {
        var c = ModelerCage.box()
        let xMinus = 4, xPlus = 5
        _ = try c.extrude(faces: [xMinus, xPlus], by: 0.5)
        Self.expectSound(c, "both ends")
        #expect(abs(c.cageVolume - 12) < 1e-9)
        #expect(abs(c.centre(of: xPlus).x - 1.5) < 1e-9 && abs(c.centre(of: xMinus).x + 1.5) < 1e-9)
    }

    @Test("Extruding an open edge grows a new face off the border")
    func extrudeEdge() throws {
        var c = ModelerCage(points: [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 1, 0), Vec3(0, 1, 0)], faces: [[0, 1, 2, 3]])
        let new = try c.extrude(edges: [E(1, 2)], by: Vec3(1, 0, 0))
        Self.expectSound(c, closed: false, "edge extrude")
        #expect(c.faces.count == 2)
        #expect(new.count == 1)
        #expect(c.normal(of: 1).dot(Vec3(0, 0, 1)) > 0.99)
        var closedBox = ModelerCage.box()
        #expect(throws: ModelerCageError.self) { _ = try closedBox.extrude(edges: [E(6, 7)], by: Vec3(0, 0, 1)) }
        #expect(closedBox == ModelerCage.box())
    }

    @Test("Insetting a face leaves a smaller face inside it and a rim of four quads")
    func inset() throws {
        var c = ModelerCage.box()
        let inner = try c.inset(faces: [Self.top], by: 0.25)
        Self.expectSound(c, "inset")
        #expect(inner == [Self.top])
        #expect(c.faces.count == 10)
        // The inner face is 1.5 across, a quarter in from each side, and flat on top.
        for p in c.faces[Self.top] {
            #expect(abs(abs(c.points[p].x) - 0.75) < 1e-9)
            #expect(abs(abs(c.points[p].y) - 0.75) < 1e-9)
            #expect(abs(c.points[p].z - 1) < 1e-9)
        }
        #expect(abs(c.cageVolume - 8) < 1e-9)
    }

    @Test("A loop cut adds a ring of edges round the body, evenly spaced, and keeps a crease on the edges it splits")
    func loopCut() throws {
        var c = ModelerCage.box()
        c.setCrease(E(6, 7), 1)
        let loop = try c.loopCut(through: E(6, 7), count: 1)
        Self.expectSound(c, "loop cut")
        #expect(c.faces.count == 10)
        #expect(c.points.count == 12)
        #expect(loop.count == 4)
        for e in loop { for p in [e.a, e.b] { #expect(abs(c.points[p].x) < 1e-9) } }
        // The creased edge is now two creased halves.
        let halves = c.creases.filter { $0.weight == 1 }
        #expect(halves.count == 2)

        var three = ModelerCage.box()
        let rings = try three.loopCut(through: E(0, 1), count: 3)
        Self.expectSound(three, "three cuts")
        #expect(rings.count == 12)
        #expect(three.faces.count == 6 + 4 * 3)
        let xs = Set(rings.flatMap { [three.points[$0.a].x, three.points[$0.b].x] }.map { ($0 * 1000).rounded() })
        #expect(xs == [-500, 0, 500])
        var bad = ModelerCage.box()
        #expect(throws: ModelerCageError.self) { _ = try bad.loopCut(through: E(0, 7), count: 1) }
    }

    @Test("A loop cut stops at a face that is not a quad, splitting its edge there")
    func loopCutStopsAtNgon() throws {
        // A five sided prism: the ring round its side quads goes all the way;
        // a ring across a cap edge runs one quad and stops at both caps.
        let sides = 5
        var pts: [Vec3] = []
        for z in [-1.0, 1] {
            for k in 0..<sides {
                let a = 2 * Double.pi * Double(k) / Double(sides)
                pts.append(Vec3(cos(a), sin(a), z))
            }
        }
        var faces: [[Int]] = [Array((0..<sides).reversed()), (0..<sides).map { $0 + sides }]
        for k in 0..<sides { let n = (k + 1) % sides; faces.append([k, n, n + sides, k + sides]) }
        var c = try ModelerCage(points: pts, faces: faces).validated()
        let ring = try c.loopCut(through: E(0, 5), count: 1)
        Self.expectSound(c, "round the sides")
        #expect(ring.count == 5)
        var d = try ModelerCage(points: pts, faces: faces).validated()
        let across = try d.loopCut(through: E(0, 1), count: 1)
        Self.expectSound(d, "across a side")
        #expect(across.count == 1)
        #expect(d.faces[0].count == 6 && d.faces[1].count == 6)
    }

    @Test("Sliding a loop moves its points along the edges either side of it, never off the surface")
    func slide() throws {
        var c = ModelerCage.box()
        let loop = try c.loopCut(through: E(6, 7), count: 1)
        let before = c.points
        try c.slide(edges: loop, by: 0.5)
        Self.expectSound(c, "slide")
        var movedTo: Set<Double> = []
        for e in loop {
            for p in [e.a, e.b] {
                #expect(before[p].x == 0)
                movedTo.insert(abs(c.points[p].x))
                #expect(abs(abs(c.points[p].y) - 1) < 1e-9 && abs(abs(c.points[p].z) - 1) < 1e-9)
            }
        }
        #expect(movedTo == [0.5])
        // Every point of the loop moved the same way.
        let signs = Set(loop.flatMap { [c.points[$0.a].x > 0, c.points[$0.b].x > 0] })
        #expect(signs.count == 1)
        var bad = c
        #expect(throws: ModelerCageError.self) { try bad.slide(edges: [loop[0], E(0, 1)], by: 0.5) }
    }

    @Test("Bridging two facing faces joins two boxes into one closed body")
    func bridge() throws {
        let a = ModelerCage.box()
        let b = ModelerCage.box(centre: Vec3(4, 0, 0))
        var c = ModelerCage(points: a.points + b.points, faces: a.faces + b.faces.map { $0.map { $0 + 8 } })
        Self.expectSound(c, "two boxes")
        let xPlus = 5, xMinusOfB = 6 + 4
        let made = try c.bridge(xPlus, xMinusOfB)
        Self.expectSound(c, "bridged")
        #expect(made.count == 4)
        #expect(c.faces.count == 14)
        #expect(abs(c.cageVolume - (8 + 8 + 8)) < 1e-9)
        var same = ModelerCage.box()
        #expect(throws: ModelerCageError.self) { _ = try same.bridge(0, 2) } // they share points
    }

    @Test("Merging an edge's two points leaves triangles either side of it; merging a whole face's points collapses it")
    func merge() throws {
        var c = ModelerCage.box()
        _ = try c.merge(points: [6, 7])
        Self.expectSound(c, "edge collapse")
        #expect(c.points.count == 7)
        #expect(c.faces.filter { $0.count == 3 }.count == 2)
        var d = ModelerCage.box()
        _ = try d.extrude(faces: [Self.top], by: 1)
        _ = try d.merge(points: Set(d.faces[Self.top]))
        Self.expectSound(d, "a point on top")
        #expect(d.faces.count == 9)
        #expect(d.faces.filter { $0.count == 3 }.count == 4)
    }

    @Test("Dissolving the edges of a loop cut gives the box back; dissolving a point merges its faces")
    func dissolve() throws {
        var c = ModelerCage.box()
        let loop = try c.loopCut(through: E(6, 7), count: 1)
        try c.dissolve(edges: loop)
        Self.expectSound(c, "dissolved")
        #expect(c.faces.count == 6)
        #expect(c.points.count == 8)
        #expect(abs(c.cageVolume - 8) < 1e-9)

        var d = ModelerCage.box()
        _ = try d.loopCut(through: E(6, 7), count: 1)
        _ = try d.loopCut(through: E(4, 6), count: 1)
        // The middle of the top face is a point where four quads meet.
        let middle = try #require(d.points.firstIndex { abs($0.x) < 1e-9 && abs($0.y) < 1e-9 && $0.z > 0.99 })
        let facesBefore = d.faces.count
        try d.dissolve(points: [middle])
        Self.expectSound(d, "point dissolved")
        #expect(d.faces.count == facesBefore - 3)
        #expect(d.faces.contains { $0.count == 8 })
    }

    @Test("A refused edit leaves the cage exactly as it was")
    func refusedLeavesAlone() {
        var c = ModelerCage.box()
        let before = c
        #expect(throws: ModelerCageError.self) { _ = try c.extrude(faces: [99], by: 1) }
        #expect(throws: ModelerCageError.self) { _ = try c.loopCut(through: E(0, 1), count: 0) }
        #expect(throws: ModelerCageError.self) { try c.slide(edges: [E(0, 1), E(0, 2), E(0, 4)], by: 0.5) } // not one loop
        #expect(throws: ModelerCageError.self) { _ = try c.bridge(0, 0) }
        #expect(c == before)
    }

    @Test("2,000 random cage edits: no crash, and every cage left behind is sound")
    func fuzz() throws {
        var seed = UInt64(0x5EED_CA6E)
        func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }
        func pick(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
        func unit() -> Double { Double(next() % 10_000) / 10_000 }
        var c = ModelerCage.box()
        var applied = 0, refused = 0, unsound = 0
        for step in 0..<2000 {
            if c.faces.count > 300 { c = ModelerCage.box() }
            let before = c
            let edges = c.edges
            do {
                switch pick(11) {
                case 0:
                    let p = pick(c.points.count)
                    try c.move(points: [p], by: Vec3(unit() - 0.5, unit() - 0.5, unit() - 0.5))
                case 1: _ = try c.extrude(faces: [pick(c.faces.count)], by: unit() * 0.6 - 0.1)
                case 2: _ = try c.extrude(faces: [pick(c.faces.count), pick(c.faces.count)], by: unit() * 0.5)
                case 3: _ = try c.inset(faces: [pick(c.faces.count)], by: unit() * 0.3)
                case 4: _ = try c.loopCut(through: edges[pick(edges.count)], count: 1 + pick(2))
                case 5:
                    let loop = try c.loopCut(through: edges[pick(edges.count)], count: 1)
                    try c.slide(edges: loop, by: unit() * 2 - 1)
                case 6:
                    let e = edges[pick(edges.count)]
                    _ = try c.merge(points: [e.a, e.b])
                case 7: try c.dissolve(edges: [edges[pick(edges.count)]])
                case 8: try c.dissolve(points: [pick(c.points.count)])
                case 9: _ = try c.bridge(pick(c.faces.count), pick(c.faces.count))
                default:
                    c.setCrease(edges[pick(edges.count)], unit())
                }
                applied += 1
            } catch is ModelerCageError {
                refused += 1
                if c != before { unsound += 1; c = before }
            }
            if !c.problems().isEmpty {
                unsound += 1
                Issue.record("step \(step) left \(c.problems())")
                c = ModelerCage.box()
            }
            if step % 50 == 0 { _ = try? ModelerSubdivision(c, level: 1).mesh(c.points) }
        }
        print("Cage fuzz: \(applied) applied, \(refused) refused, \(unsound) unsound")
        #expect(unsound == 0)
        #expect(applied > 600)
    }
}
