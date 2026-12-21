import Foundation

// MARK: - A person's photo of a surface, made into a material
//
// Task `materials-go-on-any-part-of-a-model-and-lie-on-i`. A photo of oak, a
// granite worktop or a painted wall becomes a material (`MaterialPattern`
// kind `.photo`): the light it was taken in is evened out, its relief and
// polish are read from its light and dark, it is laid as whole pieces joined
// where the join is hidden (`PhotoQuilt`), and it is put on the model by box
// projection, each face taking it from the axis it faces most, blended
// over a narrow band at corners so no edge shows.
//
// Only the arithmetic is here, on plain pixel values; reading the file and
// putting it on the graphics chip is PhotonzRender's (`PhotoMaterialLibrary`).
// The photo stays where it is on the Mac: a document names it by path.

/// A photo's pixels: linear red, green and blue, three to a pixel, row by row
/// from the top.
public struct PhotoPixels: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public var rgb: [Float]

    public init(width: Int, height: Int, rgb: [Float]) {
        self.width = width
        self.height = height
        self.rgb = rgb
    }

    /// Whether it holds a whole picture: a size and three values a pixel.
    public var isWhole: Bool { width > 0 && height > 0 && rgb.count == width * height * 3 }

    /// The pixel at `x`, `y`, wrapping round both ways.
    public func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let xi = ((x % width) + width) % width, yi = ((y % height) + height) % height
        let i = (yi * width + xi) * 3
        return SIMD3(rgb[i], rgb[i + 1], rgb[i + 2])
    }

    /// The same picture with across and down swapped.
    var turnedOver: PhotoPixels {
        var out = PhotoPixels(width: height, height: width, rgb: [Float](repeating: 0, count: rgb.count))
        for y in 0..<height {
            for x in 0..<width {
                for c in 0..<3 { out.rgb[(x * height + y) * 3 + c] = rgb[(y * width + x) * 3 + c] }
            }
        }
        return out
    }

    /// How bright each pixel is (Rec. 709 weights on the linear values).
    public var luminance: [Float] {
        var out = [Float](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            out[i] = 0.2126 * rgb[i * 3] + 0.7152 * rgb[i * 3 + 1] + 0.0722 * rgb[i * 3 + 2]
        }
        return out
    }
}

public enum TileablePhoto {

    // MARK: Measures

    /// The photo's average colour.
    public static func mean(_ p: PhotoPixels) -> SIMD3<Float> {
        guard p.isWhole else { return .zero }
        var sum = SIMD3<Double>.zero
        for i in 0..<(p.width * p.height) {
            sum += SIMD3(Double(p.rgb[i * 3]), Double(p.rgb[i * 3 + 1]), Double(p.rgb[i * 3 + 2]))
        }
        let m = sum / Double(p.width * p.height)
        return SIMD3(Float(m.x), Float(m.y), Float(m.z))
    }

    /// How far its brightness spreads from its average (standard deviation).
    public static func spread(_ p: PhotoPixels) -> Float {
        guard p.isWhole else { return 0 }
        let l = p.luminance
        let m = l.reduce(0, +) / Float(l.count)
        return (l.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(l.count)).squareRoot()
    }

    /// How plainly the photo's repeat shows where it meets itself: the step
    /// between its last column and its first, over the step between two
    /// columns inside it that nearly every other pair of columns stays under (19
    /// in 20); the same for rows, and the larger of the two. About 1 or
    /// less tiles with no visible seam (the repeat line is no stronger than
    /// the lines the photo has of its own, a tile's joint, a board's edge);
    /// a photo taken as it is reads many times that. 0 for a picture too
    /// small to have neighbours.
    public static func seamScore(_ p: PhotoPixels) -> Double {
        guard p.isWhole, p.width > 2, p.height > 2 else { return 0 }
        func step(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
            Double(Swift.abs(a.x - b.x) + Swift.abs(a.y - b.y) + Swift.abs(a.z - b.z))
        }
        // The average step across each line between two columns (or rows),
        // the last being the wrap.
        func lines(_ count: Int, _ along: Int, _ pair: (Int, Int) -> Double) -> (inside: [Double], wrap: Double) {
            var all: [Double] = []
            for i in 0..<count {
                var sum = 0.0
                for j in 0..<along { sum += pair(i, j) }
                all.append(sum / Double(along))
            }
            return (Array(all.dropLast()), all.last ?? 0)
        }
        func score(_ l: (inside: [Double], wrap: Double)) -> Double {
            let sorted = l.inside.sorted()
            let typical = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
            if typical > 1e-9 { return l.wrap / typical }
            return l.wrap > 1e-9 ? .infinity : 0
        }
        let columns = lines(p.width, p.height) { x, y in step(p.at(x, y), p.at(x + 1, y)) }
        let rows = lines(p.height, p.width) { y, x in step(p.at(x, y), p.at(x, y + 1)) }
        return max(score(columns), score(rows))
    }

    // MARK: Its own light taken away

    /// The photo with the light it was taken in evened out: a corner in
    /// shade, a lamp's sheen across it or a lens's darker edges would lie on
    /// the model as blotches, and they are the room's, not the surface's. A
    /// smooth hill (a second degree curve through the brightness) is fitted to
    /// the whole photo and divided away, so what the surface itself does from
    /// place to place stays. The average stays the photo's.
    public static func evened(_ p: PhotoPixels) -> PhotoPixels {
        guard p.isWhole, p.width > 7, p.height > 7 else { return p }
        let l = p.luminance
        func terms(_ x: Int, _ y: Int) -> [Double] {
            let u = 2 * (Double(x) + 0.5) / Double(p.width) - 1, v = 2 * (Double(y) + 0.5) / Double(p.height) - 1
            return [1, u, v, u * u, u * v, v * v]
        }
        // Least squares on the brightness's logarithm, a few thousand places.
        var m = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 6)
        let sx = max(1, p.width / 64), sy = max(1, p.height / 64)
        for y in stride(from: 0, to: p.height, by: sy) {
            for x in stride(from: 0, to: p.width, by: sx) {
                let t = terms(x, y), v = log(Double(max(l[y * p.width + x], 0.004)))
                for i in 0..<6 {
                    for j in 0..<6 { m[i][j] += t[i] * t[j] }
                    m[i][6] += t[i] * v
                }
            }
        }
        for i in 0..<6 {
            guard let best = (i..<6).max(by: { abs(m[$0][i]) < abs(m[$1][i]) }), abs(m[best][i]) > 1e-9 else { return p }
            m.swapAt(i, best)
            for r in 0..<6 where r != i {
                let f = m[r][i] / m[i][i]
                for c in i..<7 { m[r][c] -= f * m[i][c] }
            }
        }
        let c = (0..<6).map { m[$0][6] / m[$0][$0] }
        var out = p
        for y in 0..<p.height {
            for x in 0..<p.width {
                let u = 2 * (Double(x) + 0.5) / Double(p.width) - 1, v = 2 * (Double(y) + 0.5) / Double(p.height) - 1
                let hill = c[1] * u + c[2] * v + c[3] * (u * u - 1.0 / 3) + c[4] * u * v + c[5] * (v * v - 1.0 / 3)
                let gain = Float(exp(-min(max(hill, -1.5), 1.5)))
                let i = (y * p.width + x) * 3
                out.rgb[i] *= gain; out.rgb[i + 1] *= gain; out.rgb[i + 2] *= gain
            }
        }
        // Back to the photo's own average brightness.
        let was = l.reduce(0, +), now = out.luminance.reduce(0, +)
        guard now > 1e-6 else { return p }
        for i in out.rgb.indices { out.rgb[i] *= was / now }
        return out
    }

    // MARK: Relief and polish

    /// How high each pixel stands, 0 (a joint, a pore) to 1 (a raised face),
    /// read from its light and dark: what is darker than its surroundings is
    /// taken as lower, which is how a surface lit from the front or above
    /// photographs. Light falling unevenly across the whole photo is taken
    /// away first (a wrapping blur `radius` pixels wide, as a share of the
    /// photo's shorter side), so the relief follows the surface's detail, not
    /// how it was lit. An even photo is level: a half everywhere.
    public static func relief(_ p: PhotoPixels, radius share: Double = 1.0 / 16) -> [Float] {
        guard p.isWhole else { return [] }
        let w = p.width, h = p.height
        let l = p.luminance
        let r = max(1, Int((Double(min(w, h)) * share).rounded()))
        // Twice a box blur, wrapping, each way: a soft round blur.
        func boxBlur(_ v: [Float], horizontal: Bool) -> [Float] {
            var out = [Float](repeating: 0, count: v.count)
            let n = horizontal ? w : h, lines = horizontal ? h : w
            let span = Float(2 * r + 1)
            for line in 0..<lines {
                func idx(_ i: Int) -> Int {
                    let k = ((i % n) + n) % n
                    return horizontal ? line * w + k : k * w + line
                }
                var sum: Float = 0
                for i in -r...r { sum += v[idx(i)] }
                for i in 0..<n {
                    out[idx(i)] = sum / span
                    sum += v[idx(i + r + 1)] - v[idx(i - r)]
                }
            }
            return out
        }
        var blur = l
        for _ in 0..<2 {
            blur = boxBlur(blur, horizontal: true)
            blur = boxBlur(blur, horizontal: false)
        }
        // Detail as a share of the light round it, so a dim corner's grain
        // stands as high as a bright one's.
        let detail = zip(l, blur).map { ($0 - $1) / max($1, 0.02) }
        // Spread across 0 to 1 by its own extent, lowest to highest, the
        // furthest few hundredths let go so one speck of glare or shadow does
        // not flatten the rest.
        // A big photo's extent is read from a hundred thousand of its pixels.
        let sorted = stride(from: 0, to: detail.count, by: max(1, detail.count / 100_000)).map { detail[$0] }.sorted()
        func at(_ q: Double) -> Float { sorted[min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * q)))] }
        let low = at(0.02), high = at(0.98)
        guard high - low > 1e-4 else { return Array(repeating: 0.5, count: l.count) }
        return detail.map { min(max(($0 - low) / (high - low), 0), 1) }
    }

    /// How rough each pixel is, from its relief: the material's own polish
    /// at a half, rougher down in a joint or pore (dust and wear gather
    /// there), smoother on what stands proud (hands and feet polish it).
    public static func roughness(relief: [Float]) -> [Float] {
        relief.map { min(max(0.5 + (0.5 - $0) * 0.6, 0), 1) }
    }

    // MARK: Box projection

    /// How much of each axis's copy of a photo a point facing `normal`
    /// shows: the axis it faces most wins almost outright on a flat face, and
    /// round a corner the copies blend over a narrow band, so no edge shows.
    /// The three add to one.
    public static func boxWeights(_ normal: Vec3, sharpness: Double = 8) -> Vec3 {
        let n = normal.normalized
        let a = Vec3(pow(abs(n.x), sharpness), pow(abs(n.y), sharpness), pow(abs(n.z), sharpness))
        let sum = a.x + a.y + a.z
        return sum > 1e-12 ? a * (1 / sum) : Vec3(0, 1, 0)
    }
}
