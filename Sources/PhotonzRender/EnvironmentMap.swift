import CoreGraphics
import Foundation
import ImageIO
import Metal
import PhotonzCore

/// The light all round a scene (`LitEnvironment`) as the real-light renderer
/// reads it: a map of the whole sphere, wide twice its height (across round
/// the vertical, down from straight up), and the tables that let the tracer
/// aim its samples where the light is (importance sampling), so a soft box
/// or a low sun is found by most samples rather than by chance.
///
/// A built-in dome is drawn into the map from its numbers; the person's own
/// HDR or EXR picture is read with its full range and wrapped round.
struct EnvironmentMap {
    let width: Int
    let height: Int
    /// Linear red, green, blue and an unused fourth, row by row from the top.
    let texels: [SIMD4<Float>]
    /// How likely each texel is to be picked, summing to 1 (its brightness
    /// times how much of the sphere it covers, with a floor so no texel is
    /// never picked).
    let probability: [Float]
    /// The rows' running total of probability, ending at 1.
    let rows: [Float]
    /// Each row's running total within the row, ending at 1.
    let columns: [Float]

    static let standardWidth = 1024
    static let standardHeight = 512

    /// The dome drawn from its numbers.
    init?(procedural env: LitEnvironment, width: Int = standardWidth, height: Int = standardHeight) {
        guard env.isProcedural, width > 1, height > 1 else { return nil }
        var texels = [SIMD4<Float>](repeating: .zero, count: width * height)
        // Each texel's light, averaged over four points inside it, so a soft
        // box's edge is not a staircase in a mirror.
        let offsets: [(Double, Double)] = [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]
        // Rows drawn side by side, each into its own stretch of one buffer
        // taken once (the array itself is never touched from two threads).
        texels.withUnsafeMutableBufferPointer { out in
        DispatchQueue.concurrentPerform(iterations: height) { j in
            var row = [SIMD4<Float>](repeating: .zero, count: width)
            for i in 0..<width {
                var c = Vec3.zero
                for (ox, oy) in offsets {
                    let d = LitEnvironment.direction(u: (Double(i) + ox) / Double(width),
                                                     v: (Double(j) + oy) / Double(height))
                    c = c + env.radiance(toward: d)
                }
                c = c * 0.25
                row[i] = SIMD4(Float(c.x), Float(c.y), Float(c.z), 0)
            }
            for i in 0..<width { out[j * width + i] = row[i] }
        }
        }
        self.init(texels: texels, width: width, height: height)
    }

    /// The sky over a place at a moment, and below the horizon the open
    /// ground it lights, a fifth of its light given back.
    init(daylight day: Daylight, width: Int = 512, height: Int = 256) {
        let sky = SkyModel(day)
        let sun = day.sun, turn = (sun.azimuth + day.north) * .pi / 180
        let falling = sky.skyOnGround + sky.sunLight * max(sin(sun.altitude * .pi / 180), 0)
            + sky.moonLight * max(sin(day.moon.at.altitude * .pi / 180), 0)
        let ground = Vec3(falling.x * 0.2, falling.y * 0.19, falling.z * 0.16) * (1 / .pi)
        var texels = [SIMD4<Float>](repeating: .zero, count: width * height)
        texels.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: height) { j in
                for i in 0..<width {
                    let d = LitEnvironment.direction(u: (Double(i) + 0.5) / Double(width), v: (Double(j) + 0.5) / Double(height))
                    // The model of the sky keeps its sun over -z.
                    let flat = Vec3(d.x * cos(turn) + d.z * sin(turn), d.y, -d.x * sin(turn) + d.z * cos(turn))
                    let c = d.y >= 0 ? sky.radiance(toward: flat) : ground
                    out[j * width + i] = SIMD4(Float(c.x), Float(c.y), Float(c.z), 0)
                }
            }
        }
        self.init(texels: texels, width: width, height: height)
    }

    /// The person's own HDR or EXR file, at its full brightness, resampled
    /// to the map's size and turned and scaled as the dome says.
    init?(picture url: URL, env: LitEnvironment, width: Int = standardWidth, height: Int = standardHeight) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                  kCGImageSourceShouldAllowFloat: true,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        else { return nil }
        let w = image.width, h = image.height
        guard w > 1, h > 1, w * h <= 64_000_000 else { return nil }
        var floats = [Float](repeating: 0, count: w * h * 4)
        let drew: Bool = floats.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 32,
                                      bytesPerRow: w * 16, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                          | CGBitmapInfo.floatComponents.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }
        let bounded = env.bounded
        let scale = Float(bounded.intensity)
        let turn = bounded.turn / 360
        var texels = [SIMD4<Float>](repeating: .zero, count: width * height)
        // Box-filtered down (or nearest up), the picture's columns read
        // turned round the vertical.
        let fx = Double(w) / Double(width), fy = Double(h) / Double(height)
        texels.withUnsafeMutableBufferPointer { out in
        DispatchQueue.concurrentPerform(iterations: height) { j in
            var row = [SIMD4<Float>](repeating: .zero, count: width)
            let y0 = Int(Double(j) * fy), y1 = max(Int(Double(j + 1) * fy), y0 + 1)
            for i in 0..<width {
                var u = (Double(i) + 0.5) / Double(width) - turn
                u -= floor(u)
                let cx = u * Double(w)
                let x0 = Int(cx - fx / 2), x1 = max(Int(cx + fx / 2), x0 + 1)
                var sum = SIMD4<Float>.zero
                var n: Float = 0
                for y in y0..<min(y1, h) {
                    for xx in x0..<x1 {
                        let x = ((xx % w) + w) % w
                        let k = (y * w + x) * 4
                        let a = max(floats[k + 3], 1e-6)
                        sum += SIMD4(floats[k] / a, floats[k + 1] / a, floats[k + 2] / a, 0)
                        n += 1
                    }
                }
                let c = n > 0 ? sum / n : .zero
                row[i] = SIMD4(max(c.x, 0) * scale, max(c.y, 0) * scale, max(c.z, 0) * scale, 0)
            }
            for i in 0..<width { out[j * width + i] = row[i] }
        }
        }
        self.init(texels: texels, width: width, height: height)
    }

    init(texels: [SIMD4<Float>], width: Int, height: Int) {
        self.width = width
        self.height = height
        self.texels = texels
        // How bright each texel is, times the share of the sphere it covers.
        var weight = [Float](repeating: 0, count: width * height)
        var total: Double = 0
        for j in 0..<height {
            let s = Float(sin((Double(j) + 0.5) / Double(height) * .pi))
            for i in 0..<width {
                let c = texels[j * width + i]
                let lum = max(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 0)
                weight[j * width + i] = (lum.isFinite ? lum : 0) * s
                total += Double(weight[j * width + i])
            }
        }
        // A floor of a thousandth of the average, so every direction that
        // can carry light can be picked.
        let floorWeight = Float(max(total, 1e-6) / Double(width * height) * 1e-3)
        var sum: Double = 0
        var probability = [Float](repeating: 0, count: width * height)
        var columns = [Float](repeating: 0, count: width * height)
        var rowTotals = [Double](repeating: 0, count: height)
        for j in 0..<height {
            var running: Double = 0
            for i in 0..<width {
                running += Double(weight[j * width + i] + floorWeight)
                columns[j * width + i] = Float(running)
            }
            for i in 0..<width { columns[j * width + i] = running > 0 ? columns[j * width + i] / Float(running) : 1 }
            columns[j * width + width - 1] = 1
            rowTotals[j] = running
            sum += running
        }
        var rows = [Float](repeating: 0, count: height)
        var running: Double = 0
        for j in 0..<height {
            running += rowTotals[j]
            rows[j] = Float(running / sum)
            for i in 0..<width {
                probability[j * width + i] = Float(Double(weight[j * width + i] + floorWeight) / sum)
            }
        }
        rows[height - 1] = 1
        self.probability = probability
        self.rows = rows
        self.columns = columns
    }

    /// How many parts across the sky is learnt in (`learnSky`), and half as
    /// many down.
    static let aimAcross = 64

    /// The tables with samples aimed where the light that gets in comes
    /// from: `cells` is how much each part of the sky gave. A tenth still go
    /// as the sky alone would send them, so nothing is ever missed.
    static func aimed(probability: [Float], width: Int, height: Int, cells: [UInt32]) -> [Float]? {
        let across = aimAcross, down = across / 2
        guard cells.count == across * down, probability.count == width * height, width % across == 0, height % down == 0
        else { return nil }
        // Each part shares a little with its neighbours: the paths are few.
        var soft = [Double](repeating: 0, count: cells.count)
        var found = 0.0
        for j in 0..<down { for i in 0..<across {
            var sum = 0.0
            for (dj, di, w) in [(0, 0, 4.0), (0, 1, 1), (0, -1, 1), (1, 0, 1), (-1, 0, 1)] where (0..<down).contains(j + dj) {
                sum += Double(cells[(j + dj) * across + (i + di + across) % across]) * w
            }
            soft[j * across + i] = sum
            found += sum
        } }
        guard found > 0 else { return nil }
        let wide = width / across, tall = height / down
        var own = [Double](repeating: 0, count: cells.count)
        for y in 0..<height { for x in 0..<width { own[(y / tall) * across + x / wide] += Double(probability[y * width + x]) } }
        let share = zip(soft, own).map { $1 > 0 ? Float(0.9 * $0 / found / $1 + 0.1) : 0 }
        var out = [Float](repeating: 0, count: width * height + height + width * height)
        let rowsAt = width * height, columnsAt = rowsAt + height
        var running = 0.0, total = 0.0
        for y in 0..<height { for x in 0..<width {
            let p = probability[y * width + x] * share[(y / tall) * across + x / wide]
            out[y * width + x] = p
            total += Double(p)
        } }
        guard total > 0 else { return nil }
        for y in 0..<height {
            var row = 0.0
            for x in 0..<width {
                let p = Double(out[y * width + x]) / total
                out[y * width + x] = Float(p)
                row += p
                out[columnsAt + y * width + x] = Float(row)
            }
            if row > 0 { for x in 0..<width { out[columnsAt + y * width + x] /= Float(row) } }
            out[columnsAt + y * width + width - 1] = 1
            running += row
            out[rowsAt + y] = Float(running)
        }
        out[rowsAt + height - 1] = 1
        return out
    }

    /// The map's light toward `d`, the nearest texel's.
    func radiance(toward d: Vec3) -> SIMD3<Float> {
        let (u, v) = LitEnvironment.mapPosition(of: d)
        let i = min(Int(u * Double(width)), width - 1), j = min(Int(v * Double(height)), height - 1)
        let c = texels[j * width + i]
        return SIMD3(c.x, c.y, c.z)
    }

    /// What the tracer is handed: the map as a texture it filters, and one
    /// buffer holding the probabilities, then the rows' table, then the
    /// columns'.
    struct OnChip {
        let texture: MTLTexture
        let tables: MTLBuffer
        /// The probabilities again, for a sky aimed at what the camera sees
        /// (`aimed`); empty for any other map.
        var probability: [Float] = []
    }

    func onChip(_ device: MTLDevice) -> OnChip? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width,
                                                            height: height, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texels.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base,
                                bytesPerRow: width * 16)
            }
        }
        let all = probability + rows + columns
        guard let tables = all.withUnsafeBytes({ raw in
            raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
        }) else { return nil }
        return OnChip(texture: texture, tables: tables)
    }
}
