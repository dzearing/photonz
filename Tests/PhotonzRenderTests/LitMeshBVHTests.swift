import Foundation
import simd
import Testing
@testable import PhotonzRender

/// The tree the light renderer finds a mesh's triangles through on a graphics
/// chip with no ray tracing of its own (`LitMeshBVH`): a Mac running in a
/// virtual machine, GitHub's test runners among them. Its answers have to be
/// the triangles' own.
@Suite("Real light mesh tree")
struct LitMeshBVHTests {
    /// A seeded scatter of small triangles in a 4 m box.
    static func scatter(_ count: Int, seed: UInt64 = 7) -> [SIMD3<Float>] {
        var state = seed
        func r() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        var corners: [SIMD3<Float>] = []
        for _ in 0..<count {
            let c = SIMD3(r() * 4 - 2, r() * 4 - 2, r() * 4 - 2)
            for _ in 0..<3 { corners.append(c + SIMD3(r() - 0.5, r() - 0.5, r() - 0.5) * 0.4) }
        }
        return corners
    }

    /// The nearest triangle a ray meets, by trying every one.
    static func bruteForce(_ corners: [SIMD3<Float>], _ o: SIMD3<Float>, _ d: SIMD3<Float>,
                           tMax: Float) -> (t: Float, prim: Int)? {
        var best: (Float, Int)?
        for i in 0..<(corners.count / 3) {
            if let hit = LitMeshBVH.triangle(o, d, corners[i * 3], corners[i * 3 + 1], corners[i * 3 + 2]),
               hit.t > 1e-3, hit.t < (best?.0 ?? tMax) {
                best = (hit.t, i)
            }
        }
        return best
    }

    @Test func everyTriangleIsInExactlyOneLeaf() throws {
        let corners = Self.scatter(1000)
        let tree = try #require(LitMeshBVH(corners: corners))
        #expect(tree.order.count == 1000)
        #expect(Set(tree.order).count == 1000)
        var seen = 0
        for node in tree.nodes where node.count > 0 { seen += Int(node.count) }
        #expect(seen == 1000)
        #expect(tree.nodes.allSatisfy { $0.count <= UInt32(LitMeshBVH.leafSize) })
    }

    @Test func aBoxHoldsEverythingUnderIt() throws {
        let corners = Self.scatter(300)
        let tree = try #require(LitMeshBVH(corners: corners))
        func check(_ i: Int) {
            let node = tree.nodes[i]
            if node.count > 0 {
                for k in 0..<Int(node.count) {
                    let t = Int(tree.order[Int(node.first) + k])
                    for c in 0..<3 {
                        let p = corners[t * 3 + c]
                        #expect(all(p .>= node.lo - 1e-5) && all(p .<= node.hi + 1e-5))
                    }
                }
            } else {
                for child in [Int(node.first), Int(node.first) + 1] {
                    #expect(all(tree.nodes[child].lo .>= node.lo - 1e-5) && all(tree.nodes[child].hi .<= node.hi + 1e-5))
                    check(child)
                }
            }
        }
        check(0)
    }

    @Test func theTreeFindsTheSameNearestTriangleAsTryingEveryOne() throws {
        let corners = Self.scatter(800)
        let tree = try #require(LitMeshBVH(corners: corners))
        var state: UInt64 = 99
        func r() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        var hits = 0
        for _ in 0..<500 {
            let o = SIMD3(r() * 10 - 5, r() * 10 - 5, r() * 10 - 5)
            let target = SIMD3(r() * 4 - 2, r() * 4 - 2, r() * 4 - 2)
            let d = simd_normalize(target - o)
            let want = Self.bruteForce(corners, o, d, tMax: 100)
            let got = tree.nearest(o, d, corners: corners, tMax: 100)
            #expect(want?.prim == got.map { Int($0.prim) })
            if let want, let got { #expect(abs(want.t - got.t) < 1e-4); hits += 1 }
        }
        // Most rays aim into the scatter, so most of them meet something.
        #expect(hits > 200)
    }

    @Test func oneTriangleIsALeafOfOne() throws {
        let corners: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)]
        let tree = try #require(LitMeshBVH(corners: corners))
        #expect(tree.nodes.count == 1 && tree.nodes[0].count == 1)
        let hit = try #require(tree.nearest(SIMD3(0.2, 0.2, 1), SIMD3(0, 0, -1), corners: corners, tMax: 10))
        #expect(abs(hit.t - 1) < 1e-5)
        // The barycentrics are the second and third corners' shares.
        #expect(abs(hit.bary.x - 0.2) < 1e-5 && abs(hit.bary.y - 0.2) < 1e-5)
    }

    @Test func noTrianglesIsNoTree() {
        #expect(LitMeshBVH(corners: []) == nil)
    }
}
