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
/// A closed sculpt of the size and fineness of a finished dragon, made up:
/// 2.1 million triangles, half a millimetre apart on the side brushed and
/// coarser behind, lumpy, with skin over the lumps.
func finished() -> SculptMesh {
    var m = sphere(rings: 727, radius: 1, at: .zero)
    for i in m.positions.indices {
        // Seen from a point inside the ball, off toward its back, so the
        // front is crowded together.
        let from = m.positions[i] + SIMD3(0, 0, 0.8), n = from / sculptLength(from)
        let lump = 1 + 0.05 * sin(n.x * 9) * sin(n.y * 8) + 0.003 * sin(n.x * 160) * sin(n.y * 150)
        m.positions[i] = n * (0.22 * lump) + SIMD3(0, 0.4, 0)
    }
    return m
}

/// What a person's stroke costs, move by move, as the view asks for it: the
/// ray, the dabs, and what changed handed out. The limits are what keeps the
/// mark within two frames of the hand (95% of moves in one frame, 16.7 ms).
func live() throws -> [String] {
    var over: [String] = []
    func limit(_ what: String, _ ms: Double, _ most: Double) {
        print("  \(what) \(String(format: "%.1f", ms)) ms (at most \(most))\(ms > most ? "  OVER" : "")")
        if ms > most { over.append("\(what): \(String(format: "%.1f", ms)) ms, at most \(most)") }
    }
    let mesh = finished()
    var held: SculptLive?
    print("\(mesh.triangles.count) triangles, no holes \(mesh.hasNoHoles)")
    limit("opening it", ms { held = SculptLive(mesh, detail: 0.004) }, 300)
    func ray(_ x: Double, _ y: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, y, 2), direction: Vec3(0, 0, -1)) }
    if let held { limit("a hover's ray", ms { for k in 0..<50 { _ = held.hit(ray(-0.1 + 0.004 * Double(k), 0.4)) } } / 50, 1) }
    // The sizes brushes start at, the view fitted to a head.
    let plain: [(SculptBrush, Double)] = [(.smooth, 0.017), (.draw, 0.0085), (.clayLayers, 0.01275), (.inflate, 0.0085), (.crease, 0.0077), (.grab, 0.0234)]
    // Every texture there is, and a person's own picture laid small.
    let waves = (0..<128 * 128).map { i -> UInt8 in
        let x = Double(i % 128) / 32 * .pi, y = Double(i / 128) / 32 * .pi
        return UInt8(127 + 126 * sin(x) * sin(y))
    }
    let own = SculptTexture(name: "own", width: 128, height: 128, values: waves)
    let only = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
    var brushes: [(name: String, brush: SculptBrush, radius: Double, kind: SculptTextureKind?)] = []
    for (b, r) in plain { brushes.append((b.rawValue, b, r, nil)) }
    for kind in SculptTextureKind.allCases { brushes.append((kind.rawValue, .texturing, 0.02125, kind)) }
    brushes.append(("own picture", .draw, 0.02125, nil))
    if !only.isEmpty { brushes.removeAll { !only.contains($0.name) } }
    for (name, b, r, kind) in brushes {
        let live = SculptLive(mesh, detail: 0.004)
        var s = SculptStroke(brush: b, path: [], radius: r, strength: 0.5, symmetry: .x)
        s.shape.kind = kind
        if name == "own picture" { (s.shape.texture, s.shape.textureSize, s.shape.vary, s.falloff) = (own, 0.25, 0.5, .flat); s.strength = 0.5 * 0.25 }
        s.detail = b.isSkin ? s.target(detail: 0.004) : min(0.004, r / b.fineness, s.textureTarget ?? .infinity)
        guard let on = live.hit(ray(0.02, 0.36)) else { throw SculptError("missed") }
        try live.begin(s, at: on.point)
        var moves: [Double] = []
        for k in 1...60 {
            let t = Double(k)
            moves.append(ms {
                let to = live.hit(ray(0.02 + 0.0014 * t, 0.36 + 0.0014 * t))?.point ?? on.point
                live.move(to: b.drags ? on.point + Vec3(0.0004 * t, 0, 0.0006 * t) : to)
                _ = live.takeChanges()
            })
        }
        let lift = try ms { _ = try live.end(); _ = live.takeChanges() }
        moves.sort()
        print("\(name), \(String(format: "%.1f", r * 1_000)) mm: middle \(String(format: "%.1f", moves[30])) ms, \(live.triangleCount - mesh.triangles.count) triangles more")
        limit("\(name): 95% of its moves", moves[56], 16.7)
        limit("\(name): its slowest move", moves[59], 33)
        limit("\(name): letting go", lift, b.isSkin ? 300 : 50)
        if b.isSkin || b == .draw {
            let q = live.mesh.quality
            print("  closed \(q.closed), smallest corner \(String(format: "%.1f", q.smallestAngle)) degrees")
            if !q.closed { over.append("\(name) left it open") }
        }
    }
    // What there is to draw of it.
    let clumps = SculptClumps(mesh)
    let levels = SculptLevels(clumps, triangles: mesh.triangles, positions: mesh.positions)
    for (name, far) in [("a head filling the view", Float(0.5)), ("all of it small", 6)] {
        let eye = SculptEye(looking: SIMD3(0, 0, -1), at: SIMD3(0, 0.4, 0.22), far: far)
        var sight = clumps.sight(from: [eye], seesBacks: false, loose: 0.0003, levels: levels)
        limit("choosing what to draw, \(name)", ms { sight = clumps.sight(from: [eye], seesBacks: false, loose: 0.0003, levels: levels, roomy: true) }, 3)
        print("  \(sight.triangles / 1_000) thousand triangles in sight, reduced \(!sight.levels.isEmpty)")
    }
    return over
}

@main struct Bench {
    static func main() throws {
        let over = try live()
        if CommandLine.arguments.contains("--all") { try whole() }
        guard over.isEmpty else {
            print("\nSculpting no longer keeps up:")
            over.forEach { print("  \($0)") }
            exit(1)
        }
        print("\nSculpting keeps up.")
    }

    /// Stretch and Add Clay, and Pull and Push as wide as they start out.
    static func hand(_ clay: SculptMesh, _ detail: Double) throws {
        var part = clay
        part.mask = clay.positions.map { $0.y < 0.25 ? 255 : 0 }
        for (name, mesh) in [("all of it", clay), ("half masked", part)] {
            var box: SculptStretch?
            let take = ms { box = SculptStretch(mesh) }
            guard let box else { throw SculptError("no box") }
            let factors = Vec3(1, 1.4, 1), about = Vec3(0, 0.05, 0)
            let move = ms { for _ in 0..<10 { _ = box.stretched(mesh, about: about, factors: factors) } } / 10
            let land = try ms { _ = try box.landed(mesh, about: about, factors: factors, detail: detail) }
            print("stretch, \(name): taking hold \(Int(take)) ms, a move \(String(format: "%.1f", move)) ms, letting go \(Int(land)) ms")
        }
        for r in [0.02, 0.05, 0.1] {
            let lump = SculptLump(at: Vec3(0.2, 0.25, 0), size: r * 2_000, metresPerPoint: 0.001)
            let t = try ms { _ = try lump.joined(to: clay, softness: 0.5, detail: detail) }
            print("add clay, \(Int(r * 1_000)) mm: \(Int(t)) ms")
        }
        for (name, b) in [("pull", SculptBrush.snakeHook), ("push", .grab)] {
            let live = SculptLive(clay, detail: detail)
            var s = SculptStroke(brush: b, path: [], radius: 0.05, strength: 0.5, symmetry: [])
            s.detail = detail
            try live.begin(s, at: Vec3(0, 0.25, 0.2))
            var moves = (1...40).map { k in ms { live.move(to: Vec3(0, 0.25, 0.2 + 0.003 * Double(k))); _ = live.takeChanges() } }
            let lift = try ms { _ = try live.end() }
            moves.sort()
            print("\(name) 50 mm wide: middle move \(String(format: "%.1f", moves[20])) ms, 95% \(String(format: "%.1f", moves[37])) ms, letting go \(Int(lift)) ms")
        }
    }

    /// Whole operations on 500,000 triangles.
    static func whole() throws {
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
        try hand(out, detail)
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
