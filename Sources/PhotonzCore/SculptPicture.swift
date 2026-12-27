import Foundation

// MARK: - A small picture of a sculpt
//
// The brush chooser shows each brush by a stroke it really laid. Drawing one
// needs no view and no Metal: the triangles are filled into a grid a few
// times finer than the picture, lit by the modelling view's own three lights,
// and evened out. A tile's few tens of thousands of triangles take a few
// milliseconds.

/// Looking straight at a sculpt, nothing smaller for being further off.
public struct SculptEyepiece: Sendable {
    public var target: Vec3
    /// The way it looks, and which way is up.
    public var forward: Vec3
    public var up: Vec3
    /// How many metres the picture is tall.
    public var height: Double

    public init(target: Vec3 = .zero, forward: Vec3 = Vec3(0, 0, -1), up: Vec3 = Vec3(0, 1, 0), height: Double) {
        self.target = target
        self.forward = forward
        self.up = up
        self.height = height
    }
}

/// Red, green, blue and how solid, a byte each, the colours multiplied by
/// the last; the top row first.
public struct SculptPicture: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var bytes: [UInt8]
}

extension SculptMesh {
    /// The colour of the clay the pictures are drawn in.
    static let clay = SIMD3<Float>(0.86, 0.84, 0.81)

    /// It as `eye` sees it, `width` by `height` pixels, clear where there is
    /// nothing. What is masked is dark and each region has its colour, as they
    /// are in the view. `facing` is each corner's own normal, for a solid
    /// whose edges are hard, and `lines` the edges to draw on it. In `clay`
    /// when there is one, as the view draws it, else plain and pale.
    public func picture(_ eye: SculptEyepiece, width: Int, height: Int, finer: Int = 3, facing: [SIMD3<Float>]? = nil,
                        lines: [[Vec3]] = [], clay: SculptClay.Look? = nil) -> SculptPicture {
        let w = width * finer, h = height * finer
        var deep = [Float](repeating: .infinity, count: w * h)
        var seen = [SIMD4<Float>](repeating: .zero, count: w * h)
        func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        let forward = float(eye.forward.normalized), across = sculptCross(forward, float(eye.up))
        let right = across / max(sculptLength(across), 1e-9), up = sculptCross(right, forward), target = float(eye.target)
        let scale = Float(h) / Float(eye.height)
        // Each corner on the picture, and its normal by the angles round it.
        var at = [SIMD3<Float>](repeating: .zero, count: positions.count), normals = at
        for (i, p) in positions.enumerated() {
            let d = p - target
            at[i] = SIMD3(Float(w) / 2 + sculptDot(d, right) * scale, Float(h) / 2 - sculptDot(d, up) * scale, sculptDot(d, forward))
        }
        if let facing { normals = facing }
        for t in triangles where facing == nil {
            let (a, b, c) = (Int(t.x), Int(t.y), Int(t.z))
            let n = sculptCross(positions[b] - positions[a], positions[c] - positions[a])
            normals[a] += n
            normals[b] += n
            normals[c] += n
        }
        // How it bends, against how big it is, for a clay to darken and lighten.
        var bends: [Float] = [], size: Float = 0
        let mid = clay?.mid ?? 1
        if clay != nil {
            let whole = normals.map { $0 / max(sculptLength($0), 1e-20) }
            var made = SculptBends(count: positions.count)
            let corners = triangles.map { (Int($0.x), Int($0.y), Int($0.z)) }
            for t in corners { made.add(t, positions, whole) }
            bends = made.each(corners)
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
            for p in positions { (lo, hi) = (pointwiseMin(lo, p), pointwiseMax(hi, p)) }
            size = positions.isEmpty ? 0 : max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        }
        // The view's lights (`ModelerSceneNSView.addLights`): one all round, a
        // key over the left shoulder and a fill from the other side, turned
        // with the eye here.
        let key = (right * -0.41 + up * 0.68 - forward * 0.61), fill = (right * 0.72 + up * 0.24 - forward * 0.3)
        for t in triangles {
            let (a, b, c) = (at[Int(t.x)], at[Int(t.y)], at[Int(t.z)])
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            // Down the picture is down here, so what faces the eye turns the
            // other way round.
            guard area < 0 else { continue }
            let x0 = max(0, Int(min(a.x, b.x, c.x).rounded(.down))), x1 = min(w - 1, Int(max(a.x, b.x, c.x).rounded(.up)))
            let y0 = max(0, Int(min(a.y, b.y, c.y).rounded(.down))), y1 = min(h - 1, Int(max(a.y, b.y, c.y).rounded(.up)))
            guard x0 <= x1, y0 <= y1 else { continue }
            let na = normals[Int(t.x)], nb = normals[Int(t.y)], nc = normals[Int(t.z)]
            for y in y0...y1 {
                for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5
                    let u = ((b.x - px) * (c.y - py) - (b.y - py) * (c.x - px)) / area
                    let v = ((c.x - px) * (a.y - py) - (c.y - py) * (a.x - px)) / area
                    let s = 1 - u - v
                    // A hair over, so no spot between two triangles is missed by both.
                    guard u >= -1e-4, v >= -1e-4, s >= -1e-4 else { continue }
                    let z = a.z * u + b.z * v + c.z * s
                    guard z < deep[y * w + x] else { continue }
                    deep[y * w + x] = z
                    var n = na * u + nb * v + nc * s
                    n /= max(sculptLength(n), 1e-20)
                    if let clay {
                        let bend = (bends[Int(t.x)] * u + bends[Int(t.y)] * v + bends[Int(t.z)] * s) * size
                        let c = clay.colour(SIMD3(sculptDot(n, right), sculptDot(n, up), -sculptDot(n, forward)), bend: bend)
                        var tint = SIMD3<Float>(repeating: 1)
                        if let mask {
                            let m = SIMD3(Float(mask[Int(t.x)]), Float(mask[Int(t.y)]), Float(mask[Int(t.z)]))
                            tint *= 1 - 0.78 * sculptDot(m, SIMD3(u, v, s)) / 255
                        }
                        if let region {
                            tint *= SculptRegionTint.rgb(Int(region[Int(t.x)])) * u + SculptRegionTint.rgb(Int(region[Int(t.y)])) * v
                                + SculptRegionTint.rgb(Int(region[Int(t.z)])) * s
                        }
                        let made = SculptClay.Look.worn(c, by: tint, mid: mid)
                        seen[y * w + x] = SIMD4(SculptClay.Look.sRGB(made.x), SculptClay.Look.sRGB(made.y), SculptClay.Look.sRGB(made.z), 1)
                        continue
                    }
                    var lit = 0.30 + 0.62 * max(0, sculptDot(n, key)) + 0.17 * max(0, sculptDot(n, fill))
                    if let mask {
                        let m = SIMD3(Float(mask[Int(t.x)]), Float(mask[Int(t.y)]), Float(mask[Int(t.z)]))
                        lit *= 1 - 0.6 * sculptDot(m, SIMD3(u, v, s)) / 255
                    }
                    var clay = Self.clay
                    if let region {
                        clay *= SculptRegionTint.rgb(Int(region[Int(t.x)])) * u + SculptRegionTint.rgb(Int(region[Int(t.y)])) * v
                            + SculptRegionTint.rgb(Int(region[Int(t.z)])) * s
                    }
                    seen[y * w + x] = SIMD4(clay * min(lit, 1.12), 1)
                }
            }
        }
        // The edges, dark, where nothing stands in front of them.
        let near = Float(eye.height) * 0.012, reach = max(1, finer / 2)
        for line in lines {
            for (from, to) in zip(line, line.dropFirst()) {
                let ends = [from, to].map { p -> SIMD3<Float> in
                    let d = float(p) - target
                    return SIMD3(Float(w) / 2 + sculptDot(d, right) * scale, Float(h) / 2 - sculptDot(d, up) * scale, sculptDot(d, forward))
                }
                let run = ends[1] - ends[0], steps = max(1, Int(max(abs(run.x), abs(run.y)).rounded(.up)))
                for s in 0...steps {
                    let p = ends[0] + run * (Float(s) / Float(steps)), cx = Int(p.x), cy = Int(p.y)
                    for y in cy - reach...cy + reach where y >= 0 && y < h {
                        for x in cx - reach...cx + reach where x >= 0 && x < w {
                            guard seen[y * w + x].w > 0, p.z < deep[y * w + x] + near else { continue }
                            seen[y * w + x] = SIMD4(0.2, 0.2, 0.22, 1)
                        }
                    }
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var sum = SIMD4<Float>.zero
                for j in 0..<finer { for i in 0..<finer { sum += seen[(y * finer + j) * w + x * finer + i] } }
                sum /= Float(finer * finer)
                for k in 0..<4 { bytes[(y * width + x) * 4 + k] = UInt8(max(0, min(255, (sum[k] * 255).rounded()))) }
            }
        }
        return SculptPicture(width: width, height: height, bytes: bytes)
    }
}
