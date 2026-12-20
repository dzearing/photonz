import CoreGraphics
import Foundation

/// How speckled a rendered picture is: the share of pixels brighter than the
/// middle of their 9 by 9 neighbourhood by more than 0.1 (linear luminance),
/// and how far pixels stray from that middle in a flat region, in levels of
/// 255 (sRGB). Speckle is a few pixels far brighter than everything round
/// them; grain is every pixel a little off. Both are measured against the
/// neighbourhood's median, so an edge or a gradient does not count.
struct SpeckMeasure {
    let width: Int, height: Int
    /// Luminance per pixel, sRGB-encoded, 0...255.
    let code: [UInt8]
    /// Luminance per pixel, linear.
    let linear: [Float]

    static func toLinear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }
    static func toCode(_ l: Float) -> UInt8 {
        let c = l <= 0.0031308 ? l * 12.92 : 1.055 * powf(l, 1 / 2.4) - 0.055
        return UInt8(max(0, min(255, (c * 255).rounded())))
    }
    static let codeToLinear: [Float] = (0..<256).map { toLinear(Float($0) / 255) }

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let lut = Self.codeToLinear
        var lin = [Float](repeating: 0, count: width * height)
        var cd = [UInt8](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let l = 0.2126 * lut[Int(bytes[i * 4])] + 0.7152 * lut[Int(bytes[i * 4 + 1])]
                + 0.0722 * lut[Int(bytes[i * 4 + 2])]
            lin[i] = l
            cd[i] = Self.toCode(l)
        }
        linear = lin
        code = cd
    }

    /// A region as fractions of the picture (top-left origin).
    struct Region { var name: String; var x, y, w, h: Double }

    /// The 9 by 9 median of every pixel in `rect`, by a histogram slid along
    /// each row.
    private func medians(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, radius r: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: (x1 - x0) * (y1 - y0))
        let half = (2 * r + 1) * (2 * r + 1) / 2 + 1
        for y in y0..<y1 {
            var hist = [Int](repeating: 0, count: 256)
            let ya = max(y - r, 0), yb = min(y + r, height - 1)
            func column(_ x: Int, _ d: Int) {
                guard x >= 0, x < width else { return }
                for yy in ya...yb { hist[Int(code[yy * width + x])] += d }
            }
            for x in (x0 - r)...(x0 + r) { column(x, 1) }
            for x in x0..<x1 {
                if x > x0 { column(x - r - 1, -1); column(x + r, 1) }
                var n = 0
                let total = (min(x + r, width - 1) - max(x - r, 0) + 1) * (yb - ya + 1)
                let want = total == (2 * r + 1) * (2 * r + 1) ? half : total / 2 + 1
                var m = 0
                while m < 255 { n += hist[m]; if n >= want { break }; m += 1 }
                out[(y - y0) * (x1 - x0) + (x - x0)] = UInt8(m)
            }
        }
        return out
    }

    /// How bright a region is on average, in levels of 255 (sRGB).
    func mean(_ region: Region) -> Double {
        let (x0, y0, x1, y1) = bounds(region)
        var sum = 0
        for y in y0..<y1 { for x in x0..<x1 { sum += Int(code[y * width + x]) } }
        return Double(sum) / Double(max((x1 - x0) * (y1 - y0), 1))
    }

    private func bounds(_ region: Region?) -> (Int, Int, Int, Int) {
        guard let region else { return (4, 4, width - 4, height - 4) }
        let x0 = max(Int(region.x * Double(width)), 4), y0 = max(Int(region.y * Double(height)), 4)
        let x1 = min(Int((region.x + region.w) * Double(width)), width - 4)
        let y1 = min(Int((region.y + region.h) * Double(height)), height - 4)
        return (x0, y0, max(x1, x0 + 1), max(y1, y0 + 1))
    }

    /// The share (0...1) of pixels brighter than their neighbourhood's
    /// median by more than `by` (linear), and the root mean square of every
    /// pixel's difference from it, in levels of 255.
    ///
    /// `isolated` counts only a pixel also brighter than all eight of its
    /// neighbours by `by / 2`: a speck on its own, not the corner of a real
    /// bright shape (which the median alone takes for one), for places that
    /// hold real highlights and edges, glass and paint.
    func measure(_ region: Region? = nil, by: Float = 0.1, radius: Int = 4,
                 isolated: Bool = false) -> (specks: Double, grain: Double) {
        let (x0, y0, x1, y1) = bounds(region)
        let med = medians(x0, y0, x1, y1, radius: radius)
        let lut = Self.codeToLinear
        var count = 0, seen = 0
        var sq = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let m = med[(y - y0) * (x1 - x0) + (x - x0)]
                let i = y * width + x
                if linear[i] - lut[Int(m)] > by && (!isolated || alone(x, y, by: by / 2)) { count += 1 }
                let d = Double(Int(code[i]) - Int(m))
                sq += d * d
                seen += 1
            }
        }
        return (Double(count) / Double(max(seen, 1)), (sq / Double(max(seen, 1))).squareRoot())
    }

    /// Whether a pixel is brighter than all eight of its neighbours by `by`.
    private func alone(_ x: Int, _ y: Int, by: Float) -> Bool {
        let c = linear[y * width + x]
        for dy in -1...1 {
            for dx in -1...1 where dx != 0 || dy != 0 {
                if c - linear[(y + dy) * width + x + dx] <= by { return false }
            }
        }
        return true
    }

    /// The mean gradient magnitude in a region, in levels of 255: how much
    /// fine detail (an edge, a word, grain in a texture) it holds.
    func edgeEnergy(_ region: Region? = nil) -> Double {
        let (x0, y0, x1, y1) = bounds(region)
        var total = 0.0, n = 0
        for y in y0..<(y1 - 1) {
            for x in x0..<(x1 - 1) {
                let i = y * width + x
                let gx = Double(Int(code[i + 1]) - Int(code[i]))
                let gy = Double(Int(code[i + width]) - Int(code[i]))
                total += (gx * gx + gy * gy).squareRoot()
                n += 1
            }
        }
        return total / Double(max(n, 1))
    }
}
