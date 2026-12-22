// The program Scripts/perf/sculpt-bench.sh compiles with the sculpt files.

import Foundation

func sphere(rings: Int, radius: Float = 0.2, at c: SIMD3<Float> = SIMD3(0, 0.25, 0)) -> SculptMesh {
    var m = SculptMesh()
    let around = rings * 2
    m.positions.append(c + SIMD3(0, radius, 0))
    for i in 1..<rings {
        let th = Float.pi * Float(i) / Float(rings)
        for j in 0..<around {
            let ph = 2 * Float.pi * Float(j) / Float(around)
            m.positions.append(c + radius * SIMD3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph)))
        }
    }
    m.positions.append(c + SIMD3(0, -radius, 0))
    let bottom = UInt32(m.positions.count - 1)
    func at(_ i: Int, _ j: Int) -> UInt32 { UInt32(1 + (i - 1) * around + (j % around)) }
    for j in 0..<around { m.triangles.append(SIMD3(0, at(1, j + 1), at(1, j))) }
    for i in 1..<(rings - 1) {
        for j in 0..<around {
            m.triangles.append(SIMD3(at(i, j), at(i, j + 1), at(i + 1, j)))
            m.triangles.append(SIMD3(at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)))
        }
    }
    for j in 0..<around { m.triangles.append(SIMD3(bottom, at(rings - 1, j), at(rings - 1, j + 1))) }
    return m
}
func ms(_ w: () throws -> Void) rethrows -> Double {
    let t0 = DispatchTime.now().uptimeNanoseconds; try w(); return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
}
@main struct Bench {
    static func main() throws {
        let input = sphere(rings: 354)
        let detail = (4 * Double.pi * 0.04 * 2.3 / 500_000).squareRoot()
        let flat = input.triangles.flatMap { [$0.x, $0.y, $0.z] }
        var out = SculptMesh()
        for _ in 0..<3 {
            let t = try ms { out = try SculptRemesher.remesh(positions: input.positions, indices: flat, detail: detail) }
            print("remesh \(input.triangles.count) -> \(out.triangles.count): \(Int(t)) ms")
        }
        let q = out.quality
        print("quality: closed \(q.closed) smallest \(q.smallestAngle) edges \(q.shortestEdge / detail)..\(q.longestEdge / detail) x detail")
        let path = (0..<40).map { k -> Vec3 in let a = Double(k) * 0.01; return Vec3(0.2 * sin(a), 0.25, 0.2 * cos(a)) }
        for (r, b) in [(0.02, SculptBrush.snakeHook), (0.03, .snakeHook), (0.03, .grab), (0.03, .clayLayers), (0.03, .rake), (0.03, .crease), (0.06, .grab), (0.06, .clayLayers), (0.06, .smooth)] {
            let start = b.drags ? [path[0], path[0] + Vec3(0, 0, r * 0.1)] : [path[0]]
            let whole = b.drags ? (0...20).map { path[0] + Vec3(0, 0, r * 0.1 * Double($0)) } : Array(path[0...20])
            func go(_ p: [Vec3]) throws -> Double {
                var edit = SculptEditMesh(out)
                edit.ceiling = Float(detail) * 1.5
                let stroke = SculptStroke(brush: b, path: p, radius: r, strength: 0.6, symmetry: [])
                var run = SculptBrushRun(stroke: stroke, target: Float(r / b.fineness))
                run.setFrames(edit, at: SIMD3(Float(p[0].x), Float(p[0].y), Float(p[0].z)), reach: Float(r))
                return ms { if b.carries { run.grab(&edit) } else { run.dabs(&edit) } }
            }
            let one = try go(start), many = try go(whole)
            let n = Double(SculptBrushRun(stroke: SculptStroke(brush: b, path: whole, radius: r), target: Float(detail)).samples(spacing: Float(r) * (b.drags ? 0.1 : 0.2)).count)
            print("\(b.rawValue) r \(r): first \(String(format: "%.1f", one)) ms, then \(String(format: "%.2f", (many - one) / (n - (b.drags ? 2 : 1)))) ms a step")
        }
        for _ in 0..<2 {
            let one = try ms { _ = try out.stroked(SculptStroke(brush: .draw, path: [path[0]], radius: 0.02, symmetry: []), detail: detail) }
            let many = try ms { _ = try out.stroked(SculptStroke(brush: .draw, path: path, radius: 0.02, symmetry: []), detail: detail) }
            let dabs = Double(SculptBrushRun(stroke: SculptStroke(brush: .draw, path: path, radius: 0.02), target: Float(detail)).samples(spacing: 0.004).count)
            print("stroke open+close \(Int(one)) ms; \(Int(dabs)) dabs \(Int(many)) ms; \(String(format: "%.2f", (many - one) / (dabs - 1))) ms a dab")
        }
        // Masks and slices on the same sculpt, whole operations.
        var masked = out
        let paint = try ms { masked = try out.stroked(SculptStroke(brush: .mask, path: path, radius: 0.06, strength: 1, symmetry: []), detail: detail) }
        let lift = try ms { _ = try masked.extracted(thickness: 0.008, detail: detail) }
        let blur = ms { _ = masked.masked(.blur) }
        print("mask stroke \(Int(paint)) ms, blur \(Int(blur)) ms, extract \(Int(lift)) ms")
        let line = SculptCut(path: [Vec3(-1, 0.1, 0), Vec3(1, 0.12, 0)], through: Vec3(0, 0, -1))
        let ring = SculptCut(path: (0..<48).map { let a = Double($0) / 48 * 2 * .pi; return Vec3(0.05 * cos(a), 0.25 + 0.05 * sin(a), 0) }, through: Vec3(0, 0, -1), closed: true)
        for (name, cut) in [("line", line), ("lasso", ring)] {
            var left = SculptMesh()
            let t = try ms { left = try out.sliced(cut, detail: detail) }
            print("\(name) slice \(Int(t)) ms, closed \(left.quality.closed) smallest \(left.quality.smallestAngle)")
        }
    }
}
