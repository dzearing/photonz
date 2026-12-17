import Foundation

// MARK: - A person's photo of a surface, made into a material
//
// Task `materials-go-on-any-part-of-a-model-and-lie-on-i`. A photo of oak, a
// granite worktop or a painted wall becomes a material (`MaterialPattern`
// kind `.photo`): it is made to tile so its repeat shows no seam, its relief
// and polish are read from its light and dark, and it is laid on the model by
// box projection, each face taking it from the axis it faces most, blended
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

    // MARK: Made to tile

    /// The photo made to repeat with no seam: four copies of it, moved half
    /// its width, half its height and both, blended so each copy's own wrap
    /// line sits where its weight is nothing. At the photo's edges only the
    /// moved copies show, and they run on round the wrap as one picture. The
    /// blend keeps the photo's spread (each pixel's difference from the
    /// average is divided by the length of the weights), so where copies
    /// overlap the surface is as lively as the photo rather than a grey
    /// double exposure.
    public static func tileable(_ p: PhotoPixels) -> PhotoPixels {
        guard p.isWhole, p.width > 1, p.height > 1 else { return p }
        let w = p.width, h = p.height
        let m = mean(p)
        // 1 in the middle, falling to nothing at the edges.
        func tent(_ i: Int, _ n: Int) -> Float {
            let t = (Float(i) + 0.5) / Float(n)
            return 1 - abs(2 * t - 1)
        }
        var out = [Float](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            let wy = tent(y, h)
            for x in 0..<w {
                let wx = tent(x, w)
                let weights = [wx * wy, (1 - wx) * wy, wx * (1 - wy), (1 - wx) * (1 - wy)]
                let copies = [p.at(x, y), p.at(x + w / 2, y), p.at(x, y + h / 2), p.at(x + w / 2, y + h / 2)]
                var sum = SIMD3<Float>.zero
                var length: Float = 0
                for k in 0..<4 {
                    sum += (copies[k] - m) * weights[k]
                    length += weights[k] * weights[k]
                }
                let v = m + sum / max(length.squareRoot(), 1e-6)
                let i = (y * w + x) * 3
                out[i] = max(v.x, 0)
                out[i + 1] = max(v.y, 0)
                out[i + 2] = max(v.z, 0)
            }
        }
        return PhotoPixels(width: w, height: h, rgb: out)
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
        let sorted = detail.sorted()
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
