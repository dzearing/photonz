import Foundation

// MARK: - A picture of something, measured
//
// What matching clay to pictures works from: where the subject is in each
// picture (its outline), which way its surface faces at every pixel, and how
// the picture lies in the model. Nothing here knows what the subject is.

/// One picture's outline and surface, and where it was taken from: straight
/// on, nothing smaller for being further off.
public struct ClayPicture: Sendable {
    public var width: Int
    public var height: Int
    /// 1 on the subject, 0 off it, a pixel each, the top row first.
    public var mask: [Float]
    /// Which way the surface faces: right, up and toward the eye.
    public var normals: [SIMD3<Float>]
    /// The picture's own right, up and toward the eye, in the model.
    public var right: SIMD3<Float>
    public var up: SIMD3<Float>
    public var toward: SIMD3<Float>
    /// Pixels to a metre, and the pixel the model's origin lands on.
    public var scale: Float
    public var origin: SIMD2<Float>

    public init(width: Int, height: Int, mask: [Float], normals: [SIMD3<Float>], right: SIMD3<Float>, up: SIMD3<Float>,
                toward: SIMD3<Float>, scale: Float, origin: SIMD2<Float>) {
        self.width = width
        self.height = height
        self.mask = mask
        self.normals = normals
        self.right = right
        self.up = up
        self.toward = toward
        self.scale = scale
        self.origin = origin
    }

    /// Empty, taken from `yaw` degrees round (0 the front, 90 the subject's
    /// side at x above 0) and `pitch` degrees up.
    public init(width: Int, height: Int, yaw: Double, pitch: Double, scale: Float, origin: SIMD2<Float>) {
        let (y, p) = (yaw * .pi / 180, pitch * .pi / 180)
        let toward = SIMD3(Float(sin(y) * cos(p)), Float(sin(p)), Float(cos(y) * cos(p)))
        let right = SIMD3(Float(cos(y)), 0, Float(-sin(y)))
        self.init(width: width, height: height, mask: [Float](repeating: 0, count: width * height),
                  normals: [SIMD3<Float>](repeating: .zero, count: width * height), right: right,
                  up: sculptCross(toward, right), toward: toward, scale: scale, origin: origin)
    }

    /// How far round and up it was taken from, degrees.
    public var yaw: Double { Double(atan2(toward.x, toward.z)) * 180 / .pi }
    public var pitch: Double { Double(asin(min(max(toward.y, -1), 1))) * 180 / .pi }

    /// Taken square on: from the front, a side, the back, above or below.
    public var isSquare: Bool { max(abs(toward.x), abs(toward.y), abs(toward.z)) > 0.9995 }

    /// The same picture taken from another way, `about` landing where it did.
    func from(yaw: Double, pitch: Double, about: SIMD3<Float>) -> ClayPicture {
        let eye = ClayPicture(width: 1, height: 1, yaw: yaw, pitch: pitch, scale: scale, origin: .zero)
        let was = at(about), now = eye.at(about)
        var out = self
        (out.right, out.up, out.toward) = (eye.right, eye.up, eye.toward)
        out.origin = SIMD2(was.x - now.x, was.y - now.y)
        return out
    }

    /// Where a point of the model lands: x and y in pixels, z how near.
    @inline(__always) func at(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(origin.x + sculptDot(p, right) * scale, origin.y - sculptDot(p, up) * scale, sculptDot(p, toward))
    }

    /// The first and last row and column the subject is in; nil for none.
    public var bounds: (x: ClosedRange<Int>, y: ClosedRange<Int>)? {
        var (x0, x1, y0, y1) = (width, -1, height, -1)
        for y in 0..<height {
            for x in 0..<width where mask[y * width + x] >= 0.5 { (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y)) }
        }
        return x1 < x0 ? nil : (x0...x1, y0...y1)
    }

    /// The same picture of the other half, for a subject alike on both sides
    /// of x = `middle`.
    func mirrored(middle: Float) -> ClayPicture {
        var o = self
        // A point and its other half add to twice the middle.
        o.origin.x += 2 * middle * scale * right.x
        o.origin.y -= 2 * middle * scale * up.x
        o.right.x = -right.x
        o.up.x = -up.x
        o.toward.x = -toward.x
        return o
    }

    /// Half the size, each pixel what the four it was say together.
    var halved: ClayPicture {
        var o = self
        let w = width / 2, h = height / 2
        (o.width, o.height, o.scale, o.origin) = (w, h, scale / 2, origin / 2)
        o.mask = [Float](repeating: 0, count: w * h)
        o.normals = [SIMD3<Float>](repeating: .zero, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var m: Float = 0, n = SIMD3<Float>.zero
                for k in [2 * y * width + 2 * x, 2 * y * width + 2 * x + 1, (2 * y + 1) * width + 2 * x, (2 * y + 1) * width + 2 * x + 1] {
                    m += mask[k]
                    n += normals[k] * mask[k]
                }
                let l = sculptLength(n)
                o.mask[y * w + x] = m / 4
                o.normals[y * w + x] = l > 1e-6 ? n / l : .zero
            }
        }
        return o
    }

    /// How many pixels each pixel is inside the outline; outside, below 0.
    func inside() -> [Float] {
        let w = width, h = height, m = mask
        // Exact squared distance to the nearest pixel that is on, a row and
        // then a column at a time (Felzenszwalb and Huttenlocher).
        func sweep(_ on: (Int) -> Bool) -> [Float] {
            var g = (0..<w * h).map { on($0) ? Float(0) : 1e12 }
            var f = [Float](repeating: 0, count: max(w, h)), d = f
            var at = [Int](repeating: 0, count: max(w, h)), z = [Float](repeating: 0, count: max(w, h) + 1)
            func line(_ n: Int) {
                var k = 0
                (at[0], z[0], z[1]) = (0, -.infinity, .infinity)
                for q in 1..<n {
                    var s: Float = 0
                    while true {
                        let p = at[k]
                        s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * q - 2 * p)
                        guard s <= z[k], k > 0 else { break }
                        k -= 1
                    }
                    if s > z[k] { k += 1 }
                    (at[k], z[k], z[k + 1]) = (q, k == 0 ? -.infinity : s, .infinity)
                }
                k = 0
                for q in 0..<n {
                    while z[k + 1] < Float(q) { k += 1 }
                    let p = at[k]
                    d[q] = Float((q - p) * (q - p)) + f[p]
                }
            }
            for y in 0..<h {
                for x in 0..<w { f[x] = g[y * w + x] }
                line(w)
                for x in 0..<w { g[y * w + x] = d[x] }
            }
            for x in 0..<w {
                for y in 0..<h { f[y] = g[y * w + x] }
                line(h)
                for y in 0..<h { g[y * w + x] = d[y] }
            }
            return g.map { min($0, 1e8).squareRoot() }
        }
        guard w > 1, h > 1 else { return m.map { $0 - 0.5 } }
        let out = sweep { m[$0] >= 0.5 }, inn = sweep { m[$0] < 0.5 }
        return m.indices.map { k in
            m[k] >= 0.5 ? inn[k] - 0.5 - (inn[k] <= 1 ? 1 - m[k] : 0) : 0.5 - out[k] + (out[k] <= 1 ? m[k] : 0)
        }
    }

    /// A field of the picture's between its pixels.
    @inline(__always) static func sample(_ f: UnsafeBufferPointer<Float>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> Float {
        let X = min(max(x - 0.5, 0), Float(w - 1) - 0.001), Y = min(max(y - 0.5, 0), Float(h - 1) - 0.001)
        let i = Int(X), j = Int(Y), a = X - Float(i), b = Y - Float(j), k = j * w + i
        return (f[k] * (1 - a) + f[k + 1] * a) * (1 - b) + (f[k + w] * (1 - a) + f[k + w + 1] * a) * b
    }
}

extension SculptMesh {

    /// The mesh as `eye` would see it: its outline and which way it faces at
    /// every pixel, in the same place and size. `near` is how near each pixel
    /// is, along the way to the eye (minus infinity: nothing there).
    public func drawn(like eye: ClayPicture) -> (picture: ClayPicture, near: [Float]) {
        let w = eye.width, h = eye.height, P = positions, whole = normals
        let N = whole.map { SIMD3(sculptDot($0, eye.right), sculptDot($0, eye.up), sculptDot($0, eye.toward)) }
        var out = eye
        out.normals = [SIMD3<Float>](repeating: .zero, count: w * h)
        var near = [Float](repeating: -.infinity, count: w * h)
        let Q = P.map { eye.at($0) }
        for t in triangles {
            Self.fill(Q[Int(t.x)], Q[Int(t.y)], Q[Int(t.z)], w, h) { k, s, r, z in
                guard z > near[k] else { return }
                near[k] = z
                out.normals[k] = N[Int(t.x)] * (1 - s - r) + N[Int(t.y)] * s + N[Int(t.z)] * r
            }
        }
        for k in 0..<w * h {
            out.mask[k] = near[k] > -.infinity ? 1 : 0
            let l = sculptLength(out.normals[k])
            if l > 1e-9 { out.normals[k] /= l }
        }
        return (out, near)
    }

    /// Only how near it is.
    func nearness(from eye: ClayPicture) -> [Float] {
        var near = [Float](repeating: -.infinity, count: eye.width * eye.height)
        let Q = positions.map { eye.at($0) }
        near.withUnsafeMutableBufferPointer { near in
            for t in triangles {
                Self.fill(Q[Int(t.x)], Q[Int(t.y)], Q[Int(t.z)], eye.width, eye.height) { k, _, _, z in if z > near[k] { near[k] = z } }
            }
        }
        return near
    }

    /// Every pixel a triangle covers: its number, how much of the second and
    /// third corner it is, and how near.
    @inline(__always) private static func fill(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ w: Int, _ h: Int,
                                               _ put: (Int, Float, Float, Float) -> Void) {
        let lowX = min(a.x, b.x, c.x), highX = max(a.x, b.x, c.x), lowY = min(a.y, b.y, c.y), highY = max(a.y, b.y, c.y)
        guard highX > 0, highY > 0, lowX < Float(w), lowY < Float(h) else { return }
        let x0 = max(0, Int((lowX - 0.5).rounded(.up))), x1 = min(w - 1, Int((highX - 0.5).rounded(.down)))
        let y0 = max(0, Int((lowY - 0.5).rounded(.up))), y1 = min(h - 1, Int((highY - 0.5).rounded(.down)))
        let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        guard x0 <= x1, y0 <= y1, abs(area) > 1e-9 else { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let px = Float(x) + 0.5 - a.x, py = Float(y) + 0.5 - a.y
                let s = (px * (c.y - a.y) - py * (c.x - a.x)) / area, r = ((b.x - a.x) * py - (b.y - a.y) * px) / area
                guard s >= -1e-4, r >= -1e-4, s + r <= 1.0001 else { continue }
                put(y * w + x, s, r, a.z + s * (b.z - a.z) + r * (c.z - a.z))
            }
        }
    }
}
