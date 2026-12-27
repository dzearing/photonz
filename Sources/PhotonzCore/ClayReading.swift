import Foundation

// MARK: - What the networks read of a picture, made fit to work from
//
// Two networks read a picture (`Scripts/shape-model`): one which way the
// surface faces, sharp in its fine shape and shallow in its broad one; one how
// near each pixel is, good in its broad shape alone. Each is wrong in its own
// way, so the broad part is taken from both.
//
// What is left wrong is mostly the picture's doing: its light and its colours
// mislead the reading. So our own clay is drawn in the picture's own light and
// read by the same networks. How it really faces is known, so what they get
// wrong there is known too, and they get the picture wrong the same way.

public enum ClayReading {

    /// The side of the square pictures are read at.
    public static let side = 768

    /// Which way the surface faces, from both readings. `facing`: right, up
    /// and toward the eye; `near`: larger nearer, in no unit.
    public static func surface(facing: [SIMD3<Float>], near: [Float], mask: [Float], width: Int, height: Int) -> [SIMD3<Float>] {
        let n = facing.map { ClayMatcher.steeper($0, 1.5) }, unit = Float(max(width, height)) / Float(side)
        let on = mask.map { $0 >= 0.5 ? Float(1) : 0 }
        let deep = eroded(on, width, height, by: max(1, Int((5 * unit).rounded())))
        // The slopes of the nearness, as steep as the first reading has them.
        let smooth = blurred(near.indices.map { near[$0] * on[$0] }, width, height, 3 * unit), share = blurred(on, width, height, 3 * unit)
        let z = smooth.indices.map { smooth[$0] / (share[$0] + 1e-6) }
        var gx = [Float](repeating: 0, count: z.count), gy = gx, wanted: [Float] = [], had: [Float] = []
        for y in 1..<max(height - 1, 1) {
            for x in 1..<max(width - 1, 1) {
                let k = y * width + x
                guard deep[k] > 0 else { continue }
                (gx[k], gy[k]) = ((z[k + 1] - z[k - 1]) / 2, (z[k + width] - z[k - width]) / 2)
                if n[k].z > 0.35, n[k].z < 0.96, (x + y) % 3 == 0 {
                    wanted.append((n[k].x * n[k].x + n[k].y * n[k].y).squareRoot() / n[k].z)
                    had.append((gx[k] * gx[k] + gy[k] * gy[k]).squareRoot())
                }
            }
        }
        guard wanted.count > 50 else { return n }
        wanted.sort()
        had.sort()
        let s = wanted[wanted.count / 2] / max(had[had.count / 2], 1e-9)
        let d = gx.indices.map { k in unit3(SIMD3(-gx[k] * s, gy[k] * s, 1)) }
        // The broad part of each, and how far the second is to be believed.
        let sigma = 16 * unit
        let broad = blurred(n, on, width, height, sigma), other = blurred(d, deep, width, height, sigma)
        let trust = blurred(deep, width, height, 6 * unit).map { min(max($0 * 2 - 1, 0), 1) }
        return n.indices.map { k in
            guard on[k] > 0 else { return .zero }
            let both = unit3(unit3(broad[k]) + unit3(other[k]) * trust[k]) * sculptLength(broad[k])
            var o = unit3(n[k] - broad[k] + both)
            o.z = max(o.z, 0)
            return unit3(o)
        }
    }

    /// A picture's reading put right by what the same networks made of our own
    /// clay in its light: `own` is how the clay really faces, `ownRead` what
    /// they said of it, where `ownMask` is on.
    public static func corrected(facing: [SIMD3<Float>], mask: [Float], own: [SIMD3<Float>], ownRead: [SIMD3<Float>],
                                 ownMask: [Float], width: Int, height: Int) -> [SIMD3<Float>] {
        let both = mask.indices.map { mask[$0] >= 0.5 && ownMask[$0] >= 0.5 ? Float(1) : 0 }
        let off = blurred(own.indices.map { own[$0] - unit3(ahead(ownRead[$0])) }, both, width, height,
                          12 * Float(max(width, height)) / Float(side))
        return facing.indices.map { k in
            guard mask[k] >= 0.5 else { return .zero }
            return unit3(ahead(unit3(ahead(facing[k])) + off[k]))
        }
    }

    static func ahead(_ n: SIMD3<Float>) -> SIMD3<Float> { SIMD3(n.x, n.y, max(n.z, 0)) }

    @inline(__always) static func unit3(_ v: SIMD3<Float>) -> SIMD3<Float> { v / max(sculptLength(v), 1e-6) }

    // MARK: Evening out

    /// Blurred only over what `mask` holds.
    static func blurred(_ v: [SIMD3<Float>], _ mask: [Float], _ w: Int, _ h: Int, _ sigma: Float) -> [SIMD3<Float>] {
        let share = blurred(mask, w, h, sigma)
        let parts = (0..<3).map { a in blurred(v.indices.map { v[$0][a] * mask[$0] }, w, h, sigma) }
        return v.indices.map { SIMD3(parts[0][$0], parts[1][$0], parts[2][$0]) / (share[$0] + 1e-6) }
    }

    /// A Gaussian blur, a row and then a column at a time on every core.
    static func blurred(_ f: [Float], _ w: Int, _ h: Int, _ sigma: Float) -> [Float] {
        guard sigma > 0.2, w > 0, h > 0 else { return f }
        let reach = max(1, Int((sigma * 3.5).rounded(.up)))
        var kernel = (0...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let all = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
        kernel = kernel.map { $0 / all }
        /// One pass along rows, written out turned on its side.
        func pass(_ f: [Float], _ w: Int, _ h: Int) -> [Float] {
            var out = [Float](repeating: 0, count: w * h)
            out.withUnsafeMutableBufferPointer { o in
                f.withUnsafeBufferPointer { f in
                    nonisolated(unsafe) let o = o, f = f
                    let kernel = kernel, lanes = min(h, 24)
                    DispatchQueue.concurrentPerform(iterations: lanes) { lane in
                        var row = [Float](repeating: 0, count: w + 2 * reach)
                        for y in (h * lane / lanes)..<(h * (lane + 1) / lanes) {
                            for x in 0..<w + 2 * reach { row[x] = f[y * w + min(max(x - reach, 0), w - 1)] }
                            for x in 0..<w {
                                var s = row[x + reach] * kernel[0]
                                for k in 1...reach { s += (row[x + reach - k] + row[x + reach + k]) * kernel[k] }
                                o[x * h + y] = s
                            }
                        }
                    }
                }
            }
            return out
        }
        return pass(pass(f, w, h), h, w)
    }

    /// Off wherever something off is within `by` pixels across or down. The
    /// picture's own edge is not the subject's.
    static func eroded(_ mask: [Float], _ w: Int, _ h: Int, by: Int) -> [Float] {
        var out = mask
        for _ in 0..<by {
            let was = out
            for y in 0..<h {
                for x in 0..<w where was[y * w + x] > 0 {
                    let k = y * w + x
                    if (x > 0 && was[k - 1] == 0) || (x < w - 1 && was[k + 1] == 0) || (y > 0 && was[k - w] == 0) || (y < h - 1 && was[k + w] == 0) { out[k] = 0 }
                }
            }
        }
        return out
    }
}

// MARK: - A picture's light

/// The light a picture was taken in and the colour of what is in it, found
/// from how bright it is where it faces each way.
public struct ClayLight: Sendable {
    /// Nine numbers a colour: how much each way of facing is lit.
    private var parts: [SIMD3<Double>]
    /// The darkest and brightest it was seen: past what the picture shows
    /// (its very edge, mostly), the light is anybody's guess.
    private var least = SIMD3<Double>.zero, most = SIMD3<Double>(repeating: 1)

    private static func ways(_ n: SIMD3<Float>) -> [Double] {
        let (x, y, z) = (Double(n.x), Double(n.y), Double(n.z))
        return [1, x, y, z, x * y, y * z, x * z, x * x - y * y, 3 * z * z - 1]
    }

    /// `rgba`: the picture, a byte each. Shadows, shine and markings are not
    /// light, so what fits worst counts least.
    public init(rgba: [UInt8], facing: [SIMD3<Float>], mask: [Float], width: Int, height: Int) {
        let on = ClayReading.eroded(mask.map { $0 >= 0.5 ? 1 : 0 }, width, height, by: 4)
        let spots = stride(from: 0, to: on.count, by: 7).filter { on[$0] > 0 }
        let rows = spots.map { Self.ways(ClayReading.unit3(ClayReading.ahead(facing[$0]))) }
        let seen = spots.map { k in SIMD3(Self.linear(rgba[k * 4]), Self.linear(rgba[k * 4 + 1]), Self.linear(rgba[k * 4 + 2])) }
        parts = [SIMD3<Double>](repeating: .zero, count: 9)
        guard spots.count > 40 else {
            parts[0] = SIMD3(repeating: 0.4)
            parts[3] = SIMD3(repeating: 0.3)
            return
        }
        var weight = [Double](repeating: 1, count: spots.count)
        for _ in 0..<4 {
            var A = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 9), b = parts.map { _ in SIMD3<Double>.zero }
            for (i, r) in rows.enumerated() {
                for p in 0..<9 {
                    b[p] += seen[i] * (r[p] * weight[i])
                    for q in 0..<9 { A[p][q] += r[p] * r[q] * weight[i] }
                }
            }
            for p in 0..<9 { A[p][p] += 1e-4 * Double(spots.count) }
            parts = Self.solved(A, b)
            for (i, r) in rows.enumerated() {
                let off = at(r) - seen[i]
                weight[i] = 1 / max((abs(off.x) + abs(off.y) + abs(off.z)) / 3, 0.02)
            }
        }
        for a in 0..<3 {
            let all = rows.map { at($0)[a] }.sorted()
            (least[a], most[a]) = (all[all.count / 50], all[all.count - 1 - all.count / 200])
        }
    }

    private func at(_ row: [Double]) -> SIMD3<Double> {
        var s = SIMD3<Double>.zero
        for p in 0..<9 { s += parts[p] * row[p] }
        return s
    }

    private static func solved(_ A: [[Double]], _ b: [SIMD3<Double>]) -> [SIMD3<Double>] {
        var A = A, b = b
        for p in b.indices {
            guard let best = (p..<b.count).max(by: { abs(A[$0][p]) < abs(A[$1][p]) }), abs(A[best][p]) > 1e-12 else { continue }
            A.swapAt(p, best)
            b.swapAt(p, best)
            for r in b.indices where r != p {
                let f = A[r][p] / A[p][p]
                guard f != 0 else { continue }
                for c in p..<b.count { A[r][c] -= f * A[p][c] }
                b[r] -= b[p] * f
            }
        }
        return b.indices.map { abs(A[$0][$0]) > 1e-12 ? b[$0] / A[$0][$0] : .zero }
    }

    static func linear(_ v: UInt8) -> Double { pow(Double(v) / 255, 2.2) }

    /// The grey behind whatever is read, so nothing round a subject is.
    public static let ground: UInt8 = 81

    /// Something facing these ways, in this light: a byte each of red, green,
    /// blue and solid.
    public func lit(_ facing: [SIMD3<Float>], mask: [Float]) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: facing.count * 4)
        for k in facing.indices {
            if mask[k] >= 0.5 {
                let c = at(Self.ways(facing[k]))
                for a in 0..<3 { out[k * 4 + a] = UInt8((pow(min(max(c[a], least[a], 0), most[a], 1), 1 / 2.2) * 255).rounded()) }
            } else {
                for a in 0..<3 { out[k * 4 + a] = Self.ground }
            }
        }
        return out
    }
}
