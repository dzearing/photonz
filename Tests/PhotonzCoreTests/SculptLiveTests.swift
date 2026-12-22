import Foundation
@testable import PhotonzCore
import Testing

/// A sculpt held open while a person brushes it: the pointer's ray finds the
/// surface, a stroke is laid as the pointer moves, and only what changed is
/// handed out to be drawn.
@Suite("Sculpting live")
struct SculptLiveTests {

    static func ball(detail: Double = 0.02) throws -> SculptMesh {
        try SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.3, 0), radius: 0.2)]).skin(detail: detail)
    }

    static func live(detail: Double = 0.02) throws -> SculptLive { SculptLive(try ball(detail: detail), detail: detail) }

    /// A picture of the mesh kept from its changes alone, as the view keeps
    /// its buffers.
    struct Drawn {
        var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []

        init(_ live: SculptLive) { take(live.everything()) }

        mutating func take(_ c: SculptChange) {
            if points.count < c.pointCount {
                points += Array(repeating: .zero, count: c.pointCount - points.count)
                normals += Array(repeating: .zero, count: c.pointCount - normals.count)
            }
            if triangles.count < c.triangleCount { triangles += Array(repeating: .zero, count: c.triangleCount - triangles.count) }
            for p in c.points { (points[Int(p.index)], normals[Int(p.index)]) = (p.position, p.normal) }
            for t in c.triangles { triangles[Int(t.index)] = t.corners }
        }

        /// The triangles that show, by where their corners are.
        var shown: Set<[SIMD3<Float>]> {
            Set(triangles.filter { $0.x != $0.y }.map { t in
                let c = [points[Int(t.x)], points[Int(t.y)], points[Int(t.z)]]
                let k = c.indices.min { (c[$0].x, c[$0].y, c[$0].z) < (c[$1].x, c[$1].y, c[$1].z) } ?? 0
                return [c[k], c[(k + 1) % 3], c[(k + 2) % 3]]
            })
        }
    }

    static func shown(_ m: SculptMesh) -> Set<[SIMD3<Float>]> {
        var d = Drawn(SculptLive(m, detail: 1))
        d.points = m.positions
        d.triangles = m.triangles
        return d.shown
    }

    @Test("A ray finds the near side of the surface, and misses past it")
    func rayHits() throws {
        let live = try Self.live()
        let hit = try #require(live.hit(ModelerRay(origin: Vec3(0, 0.3, 2), direction: Vec3(0, 0, -1))))
        #expect(abs(hit.point.z - 0.2) < 0.005)
        #expect(hit.normal.z > 0.98)
        #expect(live.hit(ModelerRay(origin: Vec3(0, 0.9, 2), direction: Vec3(0, 0, -1))) == nil)
    }

    @Test("A stroke laid as the pointer moves raises about what the same stroke laid whole does", arguments: [SculptBrush.draw, .clay, .inflate])
    func matchesWholeStroke(brush: SculptBrush) throws {
        let path = (0...20).map { k -> Vec3 in
            let a = Double(k) / 20 * 0.8 - 0.4
            return Vec3(0.2 * sin(a), 0.3, 0.2 * cos(a))
        }
        let live = try Self.live()
        var stroke = SculptStroke(brush: brush, path: [], radius: 0.06, strength: 1, symmetry: [])
        try live.begin(stroke, at: path[0])
        for p in path.dropFirst() { live.move(to: p) }
        let done = try live.end()
        #expect(done)
        stroke.path = path
        let whole = try Self.ball().stroked(stroke, detail: 0.02)
        func front(_ m: SculptMesh) -> Float { m.positions.filter { abs($0.x) < 0.02 && abs($0.y - 0.3) < 0.02 }.map(\.z).max() ?? 0 }
        let a = front(live.mesh) - 0.2, b = front(whole) - 0.2
        #expect(b > 0.004)
        #expect(abs(a - b) < 0.3 * b, "live raised \(a), whole \(b)")
        #expect(live.mesh.quality.closed)
    }

    @Test("A click with no drag still makes a mark")
    func click() throws {
        let live = try Self.live()
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.05, strength: 1, symmetry: []), at: Vec3(0, 0.3, 0.2))
        #expect(try live.end())
        #expect((live.mesh.bounds?.1.z ?? 0) > 0.21)
    }

    @Test("What is drawn from the changes alone is the sculpt", arguments: SculptBrush.allCases)
    func changesAreEverything(brush: SculptBrush) throws {
        let live = try Self.live()
        var drawn = Drawn(live)
        #expect(drawn.shown == Self.shown(live.mesh))
        try live.begin(SculptStroke(brush: brush, path: [], radius: 0.06, strength: 0.8, symmetry: .x), at: Vec3(0.05, 0.3, 0.19))
        for k in 1...12 {
            let t = Double(k) / 12
            let to = brush.drags ? Vec3(0.05 + 0.1 * t, 0.3 + 0.1 * t, 0.19 + 0.2 * t) : Vec3(0.05 + 0.1 * t, 0.3 + 0.05 * t, 0.19 - 0.05 * t)
            live.move(to: to)
            if k % 3 == 0 { drawn.take(live.takeChanges()) }
        }
        _ = try live.end()
        drawn.take(live.takeChanges())
        #expect(drawn.shown == Self.shown(live.mesh))
        #expect(live.takeChanges().isEmpty)
        // Every normal is the one the packed mesh would have.
        for (i, t) in live.mesh.triangles.enumerated() where i % 97 == 0 {
            let m = live.mesh, n = m.normals[Int(t.x)], at = m.positions[Int(t.x)]
            let k = try #require(drawn.points.indices.first { drawn.points[$0] == at && drawn.normals[$0] != .zero })
            #expect(sculptDot(drawn.normals[k], n) > 0.999)
        }
    }

    @Test("Changes are only what the brush touched")
    func changesAreLocal() throws {
        let live = try Self.live(detail: 0.01)
        _ = live.takeChanges()
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.03, symmetry: []), at: Vec3(0, 0.3, 0.2))
        live.move(to: Vec3(0.02, 0.3, 0.199))
        let c = live.takeChanges()
        #expect(!c.isEmpty)
        #expect(c.points.count < live.mesh.positions.count / 8)
    }

    @Test("A second stroke on the same open sculpt keeps it closed and even")
    func manyStrokes() throws {
        let live = try Self.live()
        for (k, brush) in [SculptBrush.draw, .crease, .snakeHook, .smooth, .grab, .clay, .pinch, .flatten, .inflate].enumerated() {
            let a = Double(k) * 0.7
            let on = Vec3(0.2 * sin(a), 0.3, 0.2 * cos(a))
            let from = try #require(live.hit(ModelerRay(origin: Vec3(on.x * 5, 0.3, on.z * 5), direction: (Vec3(0, 0.3, 0) - Vec3(on.x * 5, 0.3, on.z * 5)).normalized)))
            try live.begin(SculptStroke(brush: brush, path: [], radius: 0.05, strength: 0.7), at: from.point)
            for j in 1...6 {
                let t = Double(j) / 6
                live.move(to: brush.drags ? from.point + from.normal * (0.12 * t) : from.point + Vec3(0, 0.06 * t, 0))
            }
            #expect(try live.end(), "\(brush)")
            let q = live.mesh.quality
            #expect(q.closed && q.pieces == 1, "\(brush)")
            #expect(q.smallestAngle >= 12, "\(brush) left a corner of \(q.smallestAngle)")
        }
    }

    @Test("A steady stroke trails the hand and rounds off its shake")
    func steady() {
        var line = SculptSteady(length: 0.1)
        var out: [Vec3] = []
        for k in 0...60 {
            let x = Double(k) * 0.02
            out.append(line.follow(Vec3(x, k % 2 == 0 ? 0.02 : -0.02, 0)))
        }
        let late = out.suffix(40)
        let shake = (late.map(\.y).max() ?? 0) - (late.map(\.y).min() ?? 0)
        #expect(shake < 0.012)
        #expect(abs(1.2 - (out.last?.x ?? 0) - 0.1) < 0.02)
        var loose = SculptSteady(length: 0)
        #expect(loose.follow(Vec3(1, 2, 3)) == Vec3(1, 2, 3))
    }

    @Test("A stroked mesh put back in the body is one step that counts its stroke")
    func landsInTheBody() throws {
        var body = ModelerBody()
        let id = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.3, 0), radius: 0.2)]), detail: 0.03)
        let sculpt = try #require(body.sculpts?[id])
        let live = SculptLive(sculpt.mesh, detail: sculpt.detail)
        try live.begin(SculptStroke(brush: .draw, path: [], radius: 0.05), at: Vec3(0, 0.3, 0.2))
        _ = try live.end()
        try body.run([.sculpt(.brushed(live.mesh, on: id))])
        #expect(body.sculpts?[id]?.mesh == live.mesh)
        #expect(body.sculpts?[id]?.strokes == 1)
        #expect(throws: ModelerStepFailure.self) { try body.run([.sculpt(.brushed(live.mesh, on: 999))]) }
    }
}
