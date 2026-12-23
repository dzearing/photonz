import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The clumps a big sculpt is asked about by: the pointer's ray, and what the
/// view can see. Whatever they rule out must be nothing anybody could tell.
@Suite("A big sculpt in clumps")
struct SculptClumpsTests {

    /// A lumpy closed form of about 23,000 triangles.
    static let lumpy: SculptMesh = {
        var m = SculptPerfTests.sphere(rings: 76, radius: 0.2)
        let c = SIMD3<Float>(0, 0.25, 0)
        for i in m.positions.indices {
            let d = m.positions[i] - c
            m.positions[i] = c + d * (1 + 0.12 * sin(d.x * 40) * sin(d.y * 35) + 0.08 * sin(d.z * 50))
        }
        return m
    }()

    static func corners(_ clumps: SculptClumps, _ triangles: [SIMD3<UInt32>]) -> [UInt32] {
        clumps.order.flatMap { k -> [UInt32] in
            guard k != SculptClumps.none else { return [0, 0, 0] }
            let t = triangles[Int(k)]
            return [t.x, t.y, t.z]
        }
    }

    static func camera(_ k: Int, far: Double = 0.8, parallel: Bool = false) -> ModelerCamera {
        ModelerCamera(target: Vec3(0, 0.25, 0), yaw: Double(k) * 0.9, pitch: Double(k * 37 % 120) / 60 - 1, distance: far, parallel: parallel)
    }

    static func eye(_ c: ModelerCamera) -> SculptEye { SculptEye(c, size: CGSize(width: 900, height: 600), scale: 2) }

    @Test("Every triangle stands in one clump, inside its box and facing within its spread")
    func clumpsHoldEverything() {
        let m = Self.lumpy, clumps = SculptClumps(m)
        let there = clumps.order.filter { $0 != SculptClumps.none }
        #expect(there.count == m.triangles.count && Set(there).count == there.count)
        #expect(clumps.order.count == clumps.placeCount)
        var worst: Float = 0
        for c in clumps.bounds.indices {
            let b = clumps.bounds[c]
            for k in SculptClumps.places(c) where clumps.order[k] != SculptClumps.none {
                let t = m.triangles[Int(clumps.order[k])], p = (0..<3).map { m.positions[Int(t[$0])] }
                for q in p { #expect(all(q .>= b.low) && all(q .<= b.high)) }
                guard b.spread <= 1 else { continue }
                let n = sculptCross(p[1] - p[0], p[2] - p[0]), cos = sculptDot(n, b.axis) / sculptLength(n)
                worst = max(worst, (1 - min(1, cos * cos)).squareRoot() - b.spread)
            }
        }
        #expect(worst <= 0, "a triangle faces \(worst) past its clump's spread")
    }

    @Test("A ray meets the sculpt where reading every triangle of it says, before a stroke and all through it",
          arguments: [SculptBrush.draw, .scales, .snakeHook])
    func raysAgree(brush: SculptBrush) throws {
        let live = SculptLive(Self.lumpy, detail: 0.008)
        let ray = ModelerRay(origin: Vec3(0, 0.25, 1), direction: Vec3(0, 0, -1))
        var stroke = SculptStroke(brush: brush, path: [], radius: 0.03, strength: 0.8)
        if brush.isSkin { stroke.shape.size = 0.03 }
        for k in 0..<40 {
            let a = Double(k) * 0.7, from = Vec3(sin(a), 0.25 + 0.4 * cos(a * 1.7), cos(a))
            let to = Vec3(0.15 * sin(a * 3), 0.25 + 0.15 * cos(a * 5), 0.1 * sin(a * 2))
            let ray = ModelerRay(origin: from, direction: (to - from).normalized)
            #expect(live.hit(ray)?.distance == Self.lumpy.hit(ray)?.distance, "ray \(k)")
        }
        let at = try #require(live.hit(ray)).point
        try live.begin(stroke, at: at)
        for k in 1...5 {
            live.move(to: at + Vec3(0.01 * Double(k), 0, brush.drags ? 0.01 * Double(k) : 0))
            // The mesh packed afresh and asked triangle by triangle.
            let now = live.mesh
            for j in 0..<12 {
                let ray = ModelerRay(origin: Vec3(-0.1 + 0.02 * Double(j), 0.22 + 0.005 * Double(j), 1), direction: Vec3(0, 0, -1))
                #expect(live.hit(ray)?.distance == now.hit(ray)?.distance, "move \(k), ray \(j)")
            }
        }
    }

    @Test("Triangles made by a brush stand in clumps as small as the ones there were, on either side of a mirror")
    func newOnesStandTogether() throws {
        let live = SculptLive(Self.lumpy, detail: 0.008)
        var clumps = SculptClumps(Self.lumpy)
        let before = clumps.bounds.count
        var stroke = SculptStroke(brush: .scales, path: [], radius: 0.05, strength: 0.8, symmetry: .x)
        stroke.shape.size = 0.024
        let at = try #require(live.hit(ModelerRay(origin: Vec3(0.1, 0.25, 1), direction: Vec3(0, 0, -1)))).point
        try live.begin(stroke, at: at)
        for k in 1...4 { live.move(to: at + Vec3(0, 0.015 * Double(k), 0)) }
        _ = try live.end()
        let change = live.takeChanges()
        clumps.take(change)
        #expect(clumps.placeCount == change.placeCount)
        let made = clumps.bounds.dropFirst(before).filter { !$0.isEmpty }
        #expect(made.count > 10, "\(made.count)")
        // The stroke covers 0.3 by 0.16 with the mirror; no clump of it does.
        let widest = made.map { sculptLength($0.high - $0.low) }.sorted()
        #expect(widest[widest.count * 9 / 10] < 0.05, "\(widest[widest.count * 9 / 10])")
        // No two triangles are given one place.
        #expect(Set(change.triangles.map(\.place)).count == change.triangles.count)
    }

    @Test("Nothing that faces an eye and is in its view is left out", arguments: [false, true])
    func sightMissesNothing(parallel: Bool) {
        let m = Self.lumpy, clumps = SculptClumps(m)
        var least = Int.max
        for k in 0..<14 {
            let camera = Self.camera(k, far: k % 2 == 0 ? 0.8 : 0.35, parallel: parallel), eye = Self.eye(camera)
            let sight = clumps.sight(from: [eye], seesBacks: false, loose: 0.0003, levels: nil)
            least = min(least, sight.triangles)
            let seen = Set(sight.clumps.map { Int($0) })
            for c in clumps.bounds.indices where !seen.contains(c) {
                for i in SculptClumps.places(c) where clumps.order[i] != SculptClumps.none {
                    let t = m.triangles[Int(clumps.order[i])], p = (0..<3).map { m.positions[Int(t[$0])] }
                    let n = sculptCross(p[1] - p[0], p[2] - p[0])
                    let faces = parallel ? sculptDot(n, eye.forward) < 0 : sculptDot(n, p[0] - eye.at) < 0
                    guard faces else { continue }
                    let isIn = p.contains { q in
                        let v = q - eye.at, z = sculptDot(v, eye.forward), deep = parallel ? 1 : z
                        return z > SculptEye.near && abs(sculptDot(v, eye.right)) < eye.half.x * deep && abs(sculptDot(v, eye.up)) < eye.half.y * deep
                    }
                    #expect(!isIn, "view \(k) leaves out triangle \(clumps.order[i])")
                }
            }
        }
        #expect(least < m.triangles.count * 3 / 4, "nothing is ever left out")
        #expect(clumps.sight(from: [], seesBacks: false, loose: 0, levels: nil).triangles == clumps.placeCount)
    }

    @Test("Far off it is drawn with fewer triangles, still closed, and nothing a pixel from where it was")
    func levelsAreClosed() {
        let m = Self.lumpy, clumps = SculptClumps(m)
        let levels = SculptLevels(clumps, triangles: m.triangles, positions: m.positions)
        let corners = Self.corners(clumps, m.triangles)
        var before = Int.max
        for far in [8.0, 20, 50] {
            let eye = Self.eye(Self.camera(1, far: far))
            var sight = clumps.sight(from: [eye], seesBacks: false, loose: 0, levels: levels)
            #expect(!sight.levels.isEmpty)
            // All of it, at the levels that view has, is one closed surface:
            // the levels change along it, and no crack opens where they do.
            sight.clumps = clumps.bounds.indices.map { Int32($0) }
            sight.triangles = clumps.placeCount
            var out = [UInt32](repeating: 0, count: clumps.placeCount * 3)
            let n = clumps.write(sight, levels: levels, corners: corners, to: &out)
            #expect(n > 100 && n < before)
            before = n
            let kept = (0..<n).map { SIMD3(out[3 * $0], out[3 * $0 + 1], out[3 * $0 + 2]) }
            var made = SculptMesh()
            (made.positions, made.triangles) = (m.positions, kept)
            #expect(made.hasNoHoles, "\(far) metres off")
            // The nearest of it is a little nearer than the middle.
            let half = eye.pixel * Float(far + 0.3) * SculptLevels.shows
            let left = Set(kept.flatMap { [$0.x, $0.y, $0.z] }).map { m.positions[Int($0)] }
            for i in stride(from: 0, to: m.positions.count, by: 97) {
                let p = m.positions[i], near = left.reduce(Float.infinity) { min($0, sculptLength($1 - p)) }
                // Nothing at all is drawn of a scrap smaller than that.
                #expect(near <= half * 2, "point \(i) stands \(near / half) half pixels from what is drawn")
            }
        }
    }

    @Test("A clump a brush touched is drawn whole from then on, and meets the rest without a crack")
    func touchedIsWhole() {
        let m = Self.lumpy, clumps = SculptClumps(m), corners = Self.corners(clumps, m.triangles)
        var levels = SculptLevels(clumps, triangles: m.triangles, positions: m.positions)
        for c in stride(from: 0, to: clumps.bounds.count, by: 3) { levels.touch(c) }
        var sight = clumps.sight(from: [Self.eye(Self.camera(2, far: 12))], seesBacks: true, loose: 0, levels: levels)
        #expect(sight.levels[0] == 0 && sight.levels[1] > 0)
        sight.clumps = clumps.bounds.indices.map { Int32($0) }
        sight.triangles = clumps.placeCount
        var out = [UInt32](repeating: 0, count: clumps.placeCount * 3)
        let n = clumps.write(sight, levels: levels, corners: corners, to: &out)
        var made = m
        made.triangles = (0..<n).map { SIMD3(out[3 * $0], out[3 * $0 + 1], out[3 * $0 + 2]) }
        #expect(made.hasNoHoles)
    }

    @Test("What was drawn for one look serves a look a little on, and not one from the other side")
    func isEnough() {
        let clumps = SculptClumps(Self.lumpy)
        func look(_ yaw: Double, roomy: Bool) -> SculptSight {
            var c = Self.camera(0)
            c.yaw = yaw
            return clumps.sight(from: [Self.eye(c)], seesBacks: false, loose: 0.0003, levels: nil, roomy: roomy)
        }
        let had = look(0, roomy: true)
        #expect(had.isEnough(for: look(0, roomy: false)) && had.isEnough(for: look(0.03, roomy: false)))
        #expect(!had.isEnough(for: look(.pi, roomy: false)))
    }

    @Test("A sculpt with a triangle gone has a hole in it, and a whole one has none")
    func holes() {
        var m = Self.lumpy
        #expect(m.hasNoHoles)
        m.triangles.remove(at: 900)
        #expect(!m.hasNoHoles)
    }

    @Test("What is drawn of a sculpt is its own points, normals, mask and hard edges")
    func drawnIsWhole() throws {
        let cut = SculptCut(path: [Vec3(-1, 0.25, 0), Vec3(1, 0.25, 0)], through: Vec3(0, 0, -1), closed: false, away: Vec3(0, 1, 0))
        let m = try Self.lumpy.sliced(cut, detail: 0.008)
        let normals = m.normals, hard = m.hardPoints, drawn = m.drawn
        #expect(hard.contains(true) && drawn.count == m.positions.count)
        for (i, p) in drawn.enumerated() {
            #expect(Int(p.index) == i && p.position == m.positions[i] && p.hard == hard[i])
            #expect(sculptLength(p.normal - normals[i]) < 1e-4)
        }
        let lo = m.positions.reduce(SIMD3<Float>(repeating: .infinity)) { pointwiseMin($0, $1) }
        #expect(m.bounds?.0 == Vec3(Double(lo.x), Double(lo.y), Double(lo.z)))
    }

    private func pointwiseMin(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a.replacing(with: b, where: b .< a) }

    @Test("A big sculpt's box is worked out once for the points it has, and again when they move")
    func boxOnce() throws {
        var m = SculptMesh(positions: (0..<60_000).map { SIMD3(Float($0 % 7), Float($0 % 11), Float($0 % 13)) })
        let kept = SculptBox()
        var measured = 0
        func box(_ m: SculptMesh) -> (Vec3, Vec3)? {
            kept.of(m.positions) { measured += 1; return m.bounds }
        }
        let copy = m
        #expect(try #require(box(m)).1 == Vec3(6, 10, 12))
        #expect(try #require(box(copy)).1 == Vec3(6, 10, 12) && measured == 1)
        m.positions[5] = SIMD3(40, 0, 0)
        #expect(try #require(box(m)).1 == Vec3(40, 10, 12) && measured == 2)
        #expect(try #require(m.bounds).1 == Vec3(40, 10, 12) && copy.bounds?.1 == Vec3(6, 10, 12))
        // The two last asked about are kept, and no more.
        _ = box(copy)
        #expect(measured == 2)
    }

    @Test("A point left standing where a whole clump of triangles was taken away is drawn where it is, however far off")
    func emptiedClump() throws {
        let m = Self.lumpy
        var clumps = SculptClumps(m)
        let levels = SculptLevels(clumps, triangles: m.triangles, positions: m.positions)
        // What laying a horn does: the skin under its foot goes, clumps and
        // all, and the points round the hole are sewn to the horn.
        let gone = 7, places = SculptClumps.places(gone)
        var change = SculptChange()
        change.clumps = [(index: gone, bounds: .init())]
        (change.pointCount, change.triangleCount, change.placeCount) = (m.positions.count, m.triangles.count, clumps.placeCount)
        let owned = Set(places.compactMap { clumps.order[$0] == SculptClumps.none ? nil : m.triangles[Int(clumps.order[$0])] }.flatMap { [$0.x, $0.y, $0.z] })
        clumps.take(change)
        #expect(clumps.bounds[gone].isEmpty)
        let sight = clumps.sight(from: [Self.eye(Self.camera(1, far: 50))], seesBacks: true, loose: 0, levels: levels)
        #expect(sight.levels.contains { $0 > 0 } && sight.levels[gone] == 0, "drawn \(sight.levels[gone]) levels off, \(owned.count) points")
    }

    @Test("A point is told to be inside the sculpt or outside it")
    func holdsPoint() {
        let m = Self.lumpy, clumps = SculptClumps(m)
        func corner(_ k: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)? {
            guard clumps.order[k] != SculptClumps.none else { return nil }
            let t = m.triangles[Int(clumps.order[k])]
            return (m.positions[Int(t.x)], m.positions[Int(t.y)], m.positions[Int(t.z)])
        }
        let c = SIMD3<Float>(0, 0.25, 0)
        for k in 0..<60 {
            let a = Float(k) * 1.3, b = Float(k) * 0.37, way = SIMD3(cos(a) * cos(b), sin(b), sin(a) * cos(b))
            // The form runs from 0.8 to 1.2 of a 0.2 ball.
            #expect(clumps.holds(c + way * 0.15 * Float(k % 5) / 4, corners: corner), "inside, \(k)")
            #expect(!clumps.holds(c + way * (0.245 + 0.02 * Float(k % 4)), corners: corner), "outside, \(k)")
        }
    }
}
