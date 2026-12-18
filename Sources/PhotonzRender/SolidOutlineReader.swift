import Accelerate
import Foundation
import PhotonzCore
import SceneKit
import simd

/// Reads the outermost points of a model's file (`SolidOutline`).
enum SolidOutlineReader {

    /// Past this many corners a piece keeps only those furthest out some way.
    static let keptWhole = 600
    /// How many ways out are looked along: about four degrees apart, so a
    /// round model's box is right to a thousandth of its size.
    static let ways = 2400

    /// The outermost points under `root`, in its own space: one piece for
    /// each part a key can move, and one for everything else.
    static func pieces(of root: SCNNode) -> [SolidOutline.Piece] {
        var loose: [SIMD3<Float>] = []
        var parts: [SolidOutline.Piece] = []
        /// Whatever is under `node`, carried by `matrix` into the space of
        /// the piece it belongs to.
        func walk(_ node: SCNNode, _ matrix: simd_float4x4, into points: inout [SIMD3<Float>]) {
            if let geometry = node.geometry {
                points.append(contentsOf: corners(of: geometry).map { p in
                    let q = matrix * SIMD4(p, 1)
                    return SIMD3(q.x, q.y, q.z)
                })
            }
            for child in node.childNodes {
                if let id = PrimitiveModel.part(ofNode: child.name) {
                    // A part's own place is what its keys set, so its points
                    // are read in its own space, under its carrier.
                    var own: [SIMD3<Float>] = []
                    walk(child, matrix_identity_float4x4, into: &own)
                    guard !own.isEmpty else { continue }
                    let rest = child.simdTransform
                    let placed = rest == matrix_identity_float4x4 ? own : own.map { p in
                        let q = rest * SIMD4(p, 1)
                        return SIMD3(q.x, q.y, q.z)
                    }
                    parts.append(SolidOutline.Piece(part: id, points: outermost(placed), carrier: pose(matrix)))
                } else {
                    walk(child, matrix * child.simdTransform, into: &points)
                }
            }
        }
        walk(root, matrix_identity_float4x4, into: &loose)
        if !loose.isEmpty { parts.insert(SolidOutline.Piece(points: outermost(loose)), at: 0) }
        return parts
    }

    private static func pose(_ m: simd_float4x4) -> ModelerPartPose? {
        guard m != matrix_identity_float4x4 else { return nil }
        func row(_ r: Int) -> Vec3 { Vec3(Double(m[0][r]), Double(m[1][r]), Double(m[2][r])) }
        return ModelerPartPose(r0: row(0), r1: row(1), r2: row(2),
                               t: Vec3(Double(m[3][0]), Double(m[3][1]), Double(m[3][2])))
    }

    /// The corners a geometry's triangles use: a file can carry ones nothing
    /// is drawn with.
    private static func corners(of geometry: SCNGeometry) -> [SIMD3<Float>] {
        guard let source = geometry.sources(for: .vertex).first else { return [] }
        return LitMesh.read3(source).filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
    }

    /// The points of `all` that are furthest out one way or another: all of
    /// them where there are few, else the furthest along each of `ways`.
    static func outermost(_ all: [SIMD3<Float>]) -> [Vec3] {
        func wide(_ p: SIMD3<Float>) -> Vec3 { Vec3(Double(p.x), Double(p.y), Double(p.z)) }
        guard all.count > keptWhole else { return all.map(wide) }
        // Corners shared by many triangles are written once for each.
        let points = Array(Set(all))
        guard points.count > keptWhole else { return points.map(wide) }
        let packed = points.flatMap { [$0.x, $0.y, $0.z] }
        var keep = Set<Int>()
        // A few megabytes at a time, however big the mesh.
        let block = max(1, min(64, 2_000_000 / points.count))
        var out = [Float](repeating: 0, count: points.count * block)
        let golden = Float.pi * (3 - Float(5).squareRoot())
        for start in stride(from: 0, to: ways, by: block) {
            let count = min(block, ways - start)
            // Three rows (x, y, z) of `count` directions, for one product.
            var directions = [Float](repeating: 0, count: 3 * count)
            for i in 0..<count {
                let n = start + i
                let y = 1 - 2 * (Float(n) + 0.5) / Float(ways)
                let r = max(0, 1 - y * y).squareRoot(), a = golden * Float(n)
                directions[i] = r * cos(a)
                directions[count + i] = y
                directions[2 * count + i] = r * sin(a)
            }
            vDSP_mmul(packed, 1, directions, 1, &out, 1, vDSP_Length(points.count), vDSP_Length(count), 3)
            for i in 0..<count {
                var value: Float = 0
                var index: vDSP_Length = 0
                out.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress else { return }
                    vDSP_maxvi(base + i, vDSP_Stride(count), &value, &index, vDSP_Length(points.count))
                }
                keep.insert(Int(index) / count)
            }
        }
        // The furthest along each axis exactly.
        for axis in 0..<3 {
            if let lo = points.indices.min(by: { points[$0][axis] < points[$1][axis] }) { keep.insert(lo) }
            if let hi = points.indices.max(by: { points[$0][axis] < points[$1][axis] }) { keep.insert(hi) }
        }
        return keep.sorted().map { wide(points[$0]) }
    }
}
