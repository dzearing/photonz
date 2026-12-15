import Foundation
import Testing
@testable import PhotonzCore

/// The cage and its smooth surface: Catmull-Clark on quads, triangles and
/// ngons, open borders, and creases from soft to fully sharp, checked against
/// values worked by hand from the rules.
struct ModelerCageTests {

    static func close(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-9) -> Bool { (a - b).length < tol }

    static func expectSound(_ m: ModelerCageMesh, closed: Bool = true, _ what: String = "") {
        let s = ModelerMeshSoundness(triangles: m.corners, size: 2)
        if closed { #expect(s.watertight, "\(what): open \(s.openEdges), tangled \(s.tangledEdges)") }
        #expect(s.tangledEdges == 0, "\(what): tangled \(s.tangledEdges)")
        #expect(s.volume >= 0 || !closed, "\(what): inside out, volume \(s.volume)")
    }

    @Test("A box cage is sound and closed: 8 points, 12 edges, 6 faces")
    func box() throws {
        let c = try ModelerCage.box().validated()
        #expect(c.points.count == 8)
        #expect(c.edges.count == 12)
        #expect(c.isClosed)
        #expect(abs(c.cageVolume - 8) < 1e-9)
        for f in c.faces.indices {
            // Every face looks out.
            #expect(c.normal(of: f).dot(c.centre(of: f)) > 0)
        }
    }

    @Test("One level on a cube moves points where Catmull-Clark's rules say")
    func cubeLevelOne() throws {
        let sub = try ModelerSubdivision(ModelerCage.box(), level: 1)
        let p = sub.surfacePoints(ModelerCage.box().points)
        #expect(p.count == 8 + 12 + 6)
        #expect(sub.faceCount == 24)
        // Corner (1,1,1) is point 7: (Q + 2R) / 3 with Q = (1/3)(1,1,1), R = (2/3)(1,1,1).
        #expect(Self.close(p[7], Vec3(5.0 / 9, 5.0 / 9, 5.0 / 9)))
        // Face points stay at the faces' middles.
        #expect(p.suffix(6).contains { Self.close($0, Vec3(1, 0, 0)) })
        // The edge from (1,1,1) to (-1,1,1): (v0 + v1 + f0 + f1) / 4.
        #expect(p.contains { Self.close($0, Vec3(0, 0.75, 0.75)) })
        Self.expectSound(try ModelerCage.box().mesh(level: 1), "cube level 1")
    }

    @Test("Each level splits every face of n sides into n quads, and the surface stays closed at every level")
    func levels() throws {
        for level in 0...4 {
            let m = try ModelerCage.box().mesh(level: level)
            let quads = 6 * Int(pow(4.0, Double(level)))
            #expect(m.triangles.count == 2 * quads)
            Self.expectSound(m, "level \(level)")
        }
    }

    @Test("A smoothed cube shrinks toward a ball: inside the cage, outside the ball the cube holds")
    func pebble() throws {
        let m = try ModelerCage.box().mesh(level: 4)
        let s = ModelerMeshSoundness(triangles: m.corners, size: 2)
        #expect(s.volume < 8)
        #expect(s.volume > 4.0 / 3 * .pi * 0.5) // a ball touching nothing would be far smaller
        // Smooth everywhere: no two corners of a point have different normals.
        #expect(m.positions.count == m.surfacePoints.count)
    }

    @Test("Triangles and ngons subdivide too: a three-sided and a five-sided prism stay closed")
    func trianglesAndNgons() throws {
        for sides in [3, 5, 6] {
            var pts: [Vec3] = []
            for z in [-1.0, 1] {
                for k in 0..<sides {
                    let a = 2 * Double.pi * Double(k) / Double(sides)
                    pts.append(Vec3(cos(a), sin(a), z))
                }
            }
            var faces: [[Int]] = []
            faces.append((0..<sides).reversed().map { $0 })            // bottom looks down
            faces.append((0..<sides).map { $0 + sides })              // top looks up
            for k in 0..<sides {
                let n = (k + 1) % sides
                faces.append([k, n, n + sides, k + sides])
            }
            let cage = try ModelerCage(points: pts, faces: faces).validated()
            #expect(cage.cageVolume > 0)
            for level in 0...3 {
                let m = try cage.mesh(level: level)
                Self.expectSound(m, "\(sides)-prism level \(level)")
                let expected = level == 0 ? nil : (2 * sides + 4 * sides) * Int(pow(4.0, Double(level - 1)))
                if let e = expected {
                    #expect(Set(zip(m.triangles, m.triangleFace).map { $0.1 }).count == sides + 2)
                    #expect(m.triangles.count == 2 * e)
                }
            }
        }
    }

    @Test("A concave ngon at level 0 is cut in its own plane, not fanned across its notch")
    func concaveNgon() throws {
        // An L shaped slab.
        let outline: [(Double, Double)] = [(0, 0), (2, 0), (2, 1), (1, 1), (1, 2), (0, 2)]
        let pts = outline.map { Vec3($0.0, $0.1, 0) } + outline.map { Vec3($0.0, $0.1, 1) }
        let n = outline.count
        var faces = [Array((0..<n).reversed()), Array(n..<(2 * n))]
        for k in 0..<n { faces.append([k, (k + 1) % n, (k + 1) % n + n, k + n]) }
        let cage = try ModelerCage(points: pts, faces: faces).validated()
        let m = try cage.mesh(level: 0)
        Self.expectSound(m, "L slab")
        let s = ModelerMeshSoundness(triangles: m.corners, size: 2)
        #expect(abs(s.volume - 3) < 1e-9)
    }

    @Test("Every edge fully creased keeps the cube a cube at every level, its shading broken along every edge")
    func allSharp() throws {
        var c = ModelerCage.box()
        for e in c.edges { c.setCrease(e, 1) }
        let m = try c.mesh(level: 3)
        let s = ModelerMeshSoundness(triangles: m.corners, size: 2)
        #expect(abs(s.volume - 8) < 1e-9)
        for p in m.positions { #expect(max(abs(p.x), abs(p.y), abs(p.z)) > 1 - 1e-9) }
        // Hard everywhere: every corner on an edge is doubled.
        #expect(m.positions.count > m.surfacePoints.count)
        for (p, n) in zip(m.positions, m.normals) {
            // Normals are the faces' own: one axis.
            #expect(max(abs(n.x), abs(n.y), abs(n.z)) > 1 - 1e-9, "\(p) \(n)")
        }
    }

    @Test("A fully creased edge stays straight and its shading breaks; a creased point stays a sharp corner")
    func oneSharpEdge() throws {
        var c = ModelerCage.box()
        let e = ModelerCage.EdgeKey(6, 7) // (-1,1,1) to (1,1,1)
        c.setCrease(e, 1)
        let sub = try ModelerSubdivision(c, level: 1)
        let p = sub.surfacePoints(c.points)
        #expect(p.contains { Self.close($0, Vec3(0, 1, 1)) })
        // A point keeps its index at every finer level, so the crease's
        // middle at level 1 is the crease's middle at level 3.
        let middle = try #require(p.firstIndex { Self.close($0, Vec3(0, 1, 1)) })
        let m = try c.mesh(level: 3)
        Self.expectSound(m, "one crease")
        // Its ends are smooth (a dart), so the crease bows in, but its
        // shading breaks: two normals there, far apart.
        let at = m.surfacePoints[middle]
        let atMiddle = zip(m.positions, m.normals).filter { Self.close($0.0, at) }
        #expect(atMiddle.count == 2)
        if atMiddle.count == 2 { #expect(atMiddle[0].1.dot(atMiddle[1].1) < 0.5) }

        var corner = ModelerCage.box()
        corner.setCrease(point: 7, 1)
        let cm = try corner.mesh(level: 3)
        #expect(cm.surfacePoints.contains { Self.close($0, Vec3(1, 1, 1)) })
    }

    @Test("Crease weight runs from soft to sharp: the more weight, the closer the surface hugs the cage's edges")
    func semiSharp() throws {
        var last = Double.infinity
        for w in [0.0, 0.2, 0.4, 0.6, 0.8, 1.0] {
            var c = ModelerCage.box()
            for e in c.edges { c.setCrease(e, w) }
            let m = try c.mesh(level: 4)
            // The surface point nearest the edge's middle.
            let gap = m.surfacePoints.map { ($0 - Vec3(0, 1, 1)).length }.min() ?? .infinity
            #expect(gap <= last + 1e-12, "weight \(w): gap \(gap) after \(last)")
            if w == 1 { #expect(gap < 1e-9) }
            if w == 0 { #expect(gap > 0.2) }
            last = gap
            Self.expectSound(m, "weight \(w)")
        }
    }

    @Test("An open cage keeps its border: a flat grid stays flat and its corners stay put")
    func openBorder() throws {
        var pts: [Vec3] = []
        for y in 0...3 { for x in 0...3 { pts.append(Vec3(Double(x), Double(y), 0)) } }
        var faces: [[Int]] = []
        for y in 0..<3 { for x in 0..<3 { let i = y * 4 + x; faces.append([i, i + 1, i + 5, i + 4]) } }
        let c = try ModelerCage(points: pts, faces: faces).validated()
        #expect(!c.isClosed)
        let m = try c.mesh(level: 3)
        Self.expectSound(m, closed: false, "grid")
        for p in m.surfacePoints { #expect(abs(p.z) < 1e-12) }
        for corner in [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(0, 3, 0), Vec3(3, 3, 0)] {
            #expect(m.surfacePoints.contains { Self.close($0, corner) })
        }
    }

    @Test("A plan made once gives the same surface as a fresh one for moved points")
    func planReuse() throws {
        var c = ModelerCage.box()
        c.setCrease(ModelerCage.EdgeKey(0, 1), 0.5)
        let plan = try ModelerSubdivision(c, level: 3)
        var moved = c.points
        moved[7] = moved[7] + Vec3(0.3, 0.6, -0.2)
        let reused = plan.mesh(moved)
        var c2 = c
        c2.points = moved
        let fresh = try c2.mesh(level: 3)
        #expect(reused.positions.count == fresh.positions.count)
        for (a, b) in zip(reused.positions, fresh.positions) { #expect(Self.close(a, b)) }
    }

    @Test("Each triangle knows the cage face it came from")
    func origins() throws {
        let c = ModelerCage.box()
        let m = try c.mesh(level: 2)
        for (t, f) in zip(m.triangles, m.triangleFace) {
            let centre = (m.positions[t.0] + m.positions[t.1] + m.positions[t.2]) * (1.0 / 3)
            #expect(centre.dot(c.normal(of: f)) > 0.3)
        }
    }

    @Test("An unsound cage is refused: an edge on three faces, a face turned inside out, a point used twice, a stray point")
    func unsound() {
        var three = ModelerCage.box()
        three.faces.append([0, 1, 6])
        #expect(!three.problems().isEmpty)
        var flipped = ModelerCage.box()
        flipped.faces[0].reverse()
        #expect(flipped.problems().contains { $0.contains("same way") })
        var twice = ModelerCage.box()
        twice.faces[0] = [0, 2, 0, 1]
        #expect(!twice.problems().isEmpty)
        var stray = ModelerCage.box()
        stray.points.append(Vec3(5, 5, 5))
        #expect(stray.problems().contains { $0.contains("no face") })
        #expect(throws: ModelerCageError.self) { _ = try ModelerSubdivision(three, level: 1) }
    }

    @Test("A cage round-trips through Codable with its creases and levels")
    func codable() throws {
        var c = ModelerCage.box()
        c.setCrease(ModelerCage.EdgeKey(1, 0), 0.7)
        c.setCrease(point: 3, 1)
        c.viewLevel = 1
        c.renderLevel = 4
        let back = try JSONDecoder().decode(ModelerCage.self, from: JSONEncoder().encode(c))
        #expect(back == c)
        #expect(back.crease(of: ModelerCage.EdgeKey(0, 1)) == 0.7)
        c.setCrease(ModelerCage.EdgeKey(0, 1), 0)
        #expect(c.creases.isEmpty)
    }
}
