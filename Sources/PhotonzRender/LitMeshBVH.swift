import Foundation
import simd

/// A tree of boxes over a lit scene's mesh triangles, for a graphics chip with
/// no ray tracing of its own (a Mac running in a virtual machine: GitHub's test
/// runners report `supportsRaytracing == false`). The light renderer's shader
/// walks it to find what a ray meets, the same answers Metal's acceleration
/// structure gives on Apple silicon. Built on the processor with binned surface
/// area splits; a few milliseconds for twenty thousand triangles.
struct LitMeshBVH {
    struct Node: Equatable {
        var lo: SIMD3<Float>
        var hi: SIMD3<Float>
        /// A leaf's first place in `order`, or an inner node's left child (its
        /// right child follows it).
        var first: UInt32
        /// Triangles in a leaf; zero for an inner node.
        var count: UInt32
    }

    static let leafSize = 4
    static let bins = 16

    private(set) var nodes: [Node] = []
    /// Triangle numbers, leaf by leaf.
    private(set) var order: [UInt32] = []

    /// `corners` is three corners a triangle. Nil with no triangles.
    init?(corners: [SIMD3<Float>]) {
        let n = corners.count / 3
        guard n > 0 else { return nil }
        var lo = [SIMD3<Float>](repeating: .zero, count: n)
        var hi = lo, mid = lo
        for t in 0..<n {
            let a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2]
            lo[t] = simd_min(a, simd_min(b, c))
            hi[t] = simd_max(a, simd_max(b, c))
            mid[t] = (lo[t] + hi[t]) * 0.5
        }
        order = (0..<UInt32(n)).map { $0 }
        nodes.reserveCapacity(2 * n / Self.leafSize + 1)
        nodes.append(Node(lo: .zero, hi: .zero, first: 0, count: 0))
        // Work list of (node, start, end) over `order`.
        var work: [(Int, Int, Int)] = [(0, 0, n)]
        while let (index, start, end) = work.popLast() {
            var blo = SIMD3<Float>(repeating: .infinity), bhi = SIMD3<Float>(repeating: -.infinity)
            var clo = blo, chi = bhi
            for k in start..<end {
                let t = Int(order[k])
                blo = simd_min(blo, lo[t]); bhi = simd_max(bhi, hi[t])
                clo = simd_min(clo, mid[t]); chi = simd_max(chi, mid[t])
            }
            let count = end - start
            if count <= Self.leafSize {
                nodes[index] = Node(lo: blo, hi: bhi, first: UInt32(start), count: UInt32(count))
                continue
            }
            let split = Self.split(order: &order, start: start, end: end, lo: lo, hi: hi, mid: mid,
                                   centroidLo: clo, centroidHi: chi)
            let left = nodes.count
            nodes.append(Node(lo: .zero, hi: .zero, first: 0, count: 0))
            nodes.append(Node(lo: .zero, hi: .zero, first: 0, count: 0))
            nodes[index] = Node(lo: blo, hi: bhi, first: UInt32(left), count: 0)
            work.append((left, start, split))
            work.append((left + 1, split, end))
        }
    }

    private static func area(_ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> Float {
        let e = simd_max(hi - lo, .zero)
        return e.x * e.y + e.y * e.z + e.z * e.x
    }

    /// Splits `order[start..<end]` where the surface areas say it is cheapest,
    /// in half by count when every centre is in one place. Returns where the
    /// right half starts; both halves have something in them.
    private static func split(order: inout [UInt32], start: Int, end: Int, lo: [SIMD3<Float>],
                              hi: [SIMD3<Float>], mid: [SIMD3<Float>],
                              centroidLo: SIMD3<Float>, centroidHi: SIMD3<Float>) -> Int {
        let extent = centroidHi - centroidLo
        var bestCost = Float.infinity, bestAxis = -1, bestBin = 0
        for axis in 0..<3 where extent[axis] > 1e-9 {
            var bLo = [SIMD3<Float>](repeating: SIMD3(repeating: .infinity), count: bins)
            var bHi = [SIMD3<Float>](repeating: SIMD3(repeating: -.infinity), count: bins)
            var bCount = [Int](repeating: 0, count: bins)
            let scale = Float(bins) / extent[axis]
            for k in start..<end {
                let t = Int(order[k])
                let b = min(bins - 1, Int((mid[t][axis] - centroidLo[axis]) * scale))
                bCount[b] += 1
                bLo[b] = simd_min(bLo[b], lo[t]); bHi[b] = simd_max(bHi[b], hi[t])
            }
            // Sweeps from the right, then the left, costing each cut.
            var rightArea = [Float](repeating: 0, count: bins)
            var rightCount = [Int](repeating: 0, count: bins)
            var rlo = SIMD3<Float>(repeating: .infinity), rhi = SIMD3<Float>(repeating: -.infinity), rc = 0
            for b in stride(from: bins - 1, to: 0, by: -1) {
                rlo = simd_min(rlo, bLo[b]); rhi = simd_max(rhi, bHi[b]); rc += bCount[b]
                rightArea[b] = rc > 0 ? area(rlo, rhi) : 0
                rightCount[b] = rc
            }
            var llo = SIMD3<Float>(repeating: .infinity), lhi = SIMD3<Float>(repeating: -.infinity), lc = 0
            for b in 0..<(bins - 1) {
                llo = simd_min(llo, bLo[b]); lhi = simd_max(lhi, bHi[b]); lc += bCount[b]
                let rcount = rightCount[b + 1]
                guard lc > 0, rcount > 0 else { continue }
                let cost = area(llo, lhi) * Float(lc) + rightArea[b + 1] * Float(rcount)
                if cost < bestCost { bestCost = cost; bestAxis = axis; bestBin = b }
            }
        }
        if bestAxis >= 0 {
            let scale = Float(bins) / extent[bestAxis]
            var i = start, j = end - 1
            while i <= j {
                let t = Int(order[i])
                let b = min(bins - 1, Int((mid[t][bestAxis] - centroidLo[bestAxis]) * scale))
                if b <= bestBin { i += 1 } else { order.swapAt(i, j); j -= 1 }
            }
            if i > start && i < end { return i }
        }
        return start + (end - start) / 2
    }

    /// The tree as the shader reads it: two `float4`s a node, the low corner
    /// with `first` in its w and the high corner with `count` in its w, both
    /// as raw bits.
    var packed: [SIMD4<Float>] {
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(nodes.count * 2)
        for node in nodes {
            out.append(SIMD4(node.lo, Float(bitPattern: node.first)))
            out.append(SIMD4(node.hi, Float(bitPattern: node.count)))
        }
        return out
    }

    // MARK: Walking it on the processor (the shader's twin, for tests)

    /// Where a ray from `o` along `d` meets triangle `a b c`: its distance and
    /// the second and third corners' shares. Nil when it misses.
    static func triangle(_ o: SIMD3<Float>, _ d: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>,
                         _ c: SIMD3<Float>) -> (t: Float, bary: SIMD2<Float>)? {
        let e1 = b - a, e2 = c - a
        let p = simd_cross(d, e2)
        let det = simd_dot(e1, p)
        guard abs(det) > 1e-12 else { return nil }
        let inv = 1 / det
        let s = o - a
        let u = simd_dot(s, p) * inv
        guard u >= 0, u <= 1 else { return nil }
        let q = simd_cross(s, e1)
        let v = simd_dot(d, q) * inv
        guard v >= 0, u + v <= 1 else { return nil }
        return (simd_dot(e2, q) * inv, SIMD2(u, v))
    }

    func nearest(_ o: SIMD3<Float>, _ d: SIMD3<Float>, corners: [SIMD3<Float>],
                 tMax: Float) -> (t: Float, prim: UInt32, bary: SIMD2<Float>)? {
        let inv = SIMD3<Float>(1, 1, 1) / d
        var best: (t: Float, prim: UInt32, bary: SIMD2<Float>)?
        var limit = tMax
        var stack = [0]
        while let i = stack.popLast() {
            let node = nodes[i]
            let t0 = (node.lo - o) * inv, t1 = (node.hi - o) * inv
            let near = simd_reduce_max(simd_min(t0, t1)), far = simd_reduce_min(simd_max(t0, t1))
            guard far >= max(near, 0), near < limit else { continue }
            if node.count > 0 {
                for k in 0..<Int(node.count) {
                    let t = order[Int(node.first) + k]
                    let base = Int(t) * 3
                    if let hit = Self.triangle(o, d, corners[base], corners[base + 1], corners[base + 2]),
                       hit.t > 1e-3, hit.t < limit {
                        limit = hit.t
                        best = (hit.t, t, hit.bary)
                    }
                }
            } else {
                stack.append(Int(node.first))
                stack.append(Int(node.first) + 1)
            }
        }
        return best
    }
}
