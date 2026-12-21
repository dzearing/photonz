import Accelerate
import CoreGraphics
import Foundation
import Metal
import PhotonzCore

// MARK: - A pattern laid flat, and how much it repeats
//
// Task `materials-never-visibly-repeat-and-come-at-true`. A material's
// pattern drawn square on, with no light, as a field of colour: the very
// `patternOn` the real-light renderer and the modelling view run, on a floor
// or a wall of a given size in metres. It is what a repeat is measured on
// (`SurfaceRepeat`), and what before and after pictures are made of, in a
// moment rather than a minute of light.

public enum PatternSwatch {

    /// Which way the flat surface looks: a floor seen from above (away is up
    /// the picture) or a wall seen from in front.
    public enum Facing: Sendable { case floor, wall, side }

    /// What is drawn: the colour, or how high the pattern stands (white
    /// proud, black in a joint).
    public enum Show: Sendable { case colour, height }

    /// `pattern` laid on a `material`-coloured surface `metres` across and
    /// down, drawn `pixels` wide (as many down as keep it square). Nil when
    /// there is no graphics chip, or a photo pattern's file is missing.
    public static func render(_ pattern: MaterialPattern, placement: MaterialPlacement? = nil,
                              baseHex: String, facing: Facing = .wall, metres: CGSize,
                              pixels width: Int, show: Show = .colour) -> CGImage? {
        guard let device = MaterialPatternShader.device else { return nil }
        var place: MaterialPatternShader.PhotoPlace?
        var photo: MTLTexture?
        if pattern.kind == .photo {
            guard let path = pattern.bounded.photo, let prepared = PhotoMaterialLibrary.shared.prepared(path),
                  let tex = PhotoMaterialLibrary.shared.texture(path, device: device) else { return nil }
            place = MaterialPatternShader.PhotoPlace(prepared)
            photo = tex
        }
        let entries = MaterialPatternShader.entries(pattern, placement: placement, photo: place)
        return render(entries: entries, photo: photo, baseHex: baseHex, facing: facing, metres: metres,
                      pixels: width, show: show)
    }

    /// The same, from a pattern's entries as the shader reads them, so a test
    /// can turn one number of a species (its rays) off and see what it did.
    /// `lift` stands the surface that many metres out from the pattern's
    /// middle, as a part's face stands out from the part's.
    static func render(entries given: [SIMD4<Float>], photo: MTLTexture? = nil, baseHex: String,
                       facing: Facing = .wall, metres: CGSize, pixels width: Int,
                       show: Show = .colour, lift: Double = 0) -> CGImage? {
        guard width > 0, metres.width > 0, metres.height > 0, let device = MaterialPatternShader.device,
              let pipe = pipeline(device) else { return nil }
        let height = max(1, Int((Double(width) * metres.height / metres.width).rounded()))
        var entries = given
        let base = LightTransport.linear(LitMaterial(colorHex: baseHex).rgb)
        let face: Float = switch facing { case .floor: 0; case .wall: 1; case .side: 2 }
        var frame = SIMD4<Float>(Float(metres.width), Float(metres.height), face, Float(metres.width) / Float(width))
        var tint = SIMD4<Float>(base.x, base.y, base.z, show == .height ? 1 : 0)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height,
                                                            mipmapped: false)
        desc.usage = [.shaderWrite, .shaderRead]
        desc.storageMode = .shared
        guard let out = device.makeTexture(descriptor: desc), let queue = device.makeCommandQueue(),
              let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder(),
              let blank = photo ?? MaterialPatternShader.blank(device) else { return nil }
        enc.setComputePipelineState(pipe)
        enc.setTexture(out, index: 0)
        enc.setTexture(blank, index: 1)
        enc.setBytes(&entries, length: MemoryLayout<SIMD4<Float>>.stride * entries.count, index: 0)
        enc.setBytes(&frame, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        enc.setBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        var raised = Float(lift)
        enc.setBytes(&raised, length: MemoryLayout<Float>.stride, index: 3)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: group)
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            if let p = raw.baseAddress {
                out.getBytes(p, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    nonisolated(unsafe) private static var made: MTLComputePipelineState?
    private static let lock = NSLock()

    private static func pipeline(_ device: MTLDevice) -> MTLComputePipelineState? {
        lock.lock()
        defer { lock.unlock() }
        if let made, made.device === device { return made }
        guard let library = try? device.makeLibrary(source: kernelSource, options: nil),
              let fn = library.makeFunction(name: "pzSwatch"),
              let pipe = try? device.makeComputePipelineState(function: fn) else { return nil }
        made = pipe
        return pipe
    }

    static let kernelSource = "#include <metal_stdlib>\nusing namespace metal;\n" + MaterialPatternShader.source + #"""

kernel void pzSwatch(texture2d<float, access::write> out [[texture(0)]],
                     texture2d<float> photo [[texture(1)]],
                     constant float4 *e [[buffer(0)]],
                     constant float4 &frame [[buffer(1)]],
                     constant float4 &tint [[buffer(2)]],
                     constant float &lift [[buffer(3)]],
                     uint2 gid [[thread_position_in_grid]]) {
    uint w = out.get_width(), h = out.get_height();
    if (gid.x >= w || gid.y >= h) return;
    float2 uv = (float2(gid) + 0.5) / float2(w, h);
    float x = (uv.x - 0.5) * frame.x, v = (0.5 - uv.y) * frame.y;
    // A floor seen from above, away up the picture; a wall from in front;
    // the side seen from the right.
    float3 q = frame.z < 0.5 ? float3(x, 0, -v) : (frame.z < 1.5 ? float3(x, v, 0) : float3(0, v, -x));
    float3 n = frame.z < 0.5 ? float3(0, 1, 0) : (frame.z < 1.5 ? float3(0, 0, 1) : float3(1, 0, 0));
    q += n * lift;
    float3 base = tint.rgb;
    float rough = 0.5;
    if (tint.w > 0.5) {
        float hgt = patternHeight(e[0], e[1], e[2], e[3], e[4], e[5], e[6], e[7], e[8], e[9], e[10], e[11], photo, q, n);
        out.write(float4(float3(saturate(hgt)), 1.0), gid);
        return;
    }
    float bare;
    patternOn(e[0], e[1], e[2], e[3], e[4], e[5], e[6], e[7], e[8], e[9], e[10], e[11], photo, q, n, frame.w, base, rough, 1.0, bare);
    float3 c = saturate(base);
    float3 s = select(1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
    out.write(float4(s, 1.0), gid);
}
"""#
}

// MARK: How much a surface repeats

/// Whether a picture of a surface shows the same thing over and over: the
/// strongest repeat in its autocorrelation, a peak away from the middle that
/// stands out of a dip between it and the middle (a long grain line is one
/// ridge from the middle, not a repeat; the same knot one tile over is a
/// second peak).
public enum SurfaceRepeat {

    public struct Found: Sendable, CustomStringConvertible {
        /// How alike the picture is to itself moved by (`dx`, `dy`) pixels,
        /// -1 to 1; 0 with no repeat found.
        public var score: Double
        public var dx: Int
        public var dy: Int
        /// How far the peak rises above the straight line of shifts it sits
        /// on, along and down (the middle value of each, the higher of the
        /// two): rows of planks with straight joints match at every shift
        /// along a row step and stand out of nothing; the same knot one tile
        /// over stands far out of its row.
        public var standout: Double = 0
        public var description: String {
            String(format: "%.3f at (%d, %d) px, %.3f above its line", score, dx, dy, standout)
        }
    }

    /// Brightness of each pixel (Rec. 709 on the sRGB bytes), rows from the
    /// top.
    public static func luma(_ image: CGImage) -> (values: [Float], width: Int, height: Int)? {
        guard let bytes = PhotoMaterialLibrary.rgba(image) else { return nil }
        let w = image.width, h = image.height
        var out = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            out[i] = (0.2126 * Float(bytes[i * 4]) + 0.7152 * Float(bytes[i * 4 + 1]) + 0.0722 * Float(bytes[i * 4 + 2])) / 255
        }
        return (out, w, h)
    }

    /// The autocorrelation of `values` (`width` by `height`), normalised so
    /// no shift is 1, for shifts up to half the picture each way, read
    /// through `at(_:_:)`.
    public struct Correlation: Sendable {
        public let halfWidth: Int
        public let halfHeight: Int
        let values: [Float]
        public func at(_ dx: Int, _ dy: Int) -> Float {
            guard abs(dx) <= halfWidth, abs(dy) <= halfHeight else { return 0 }
            return values[(dy + halfHeight) * (2 * halfWidth + 1) + dx + halfWidth]
        }
    }

    public static func correlation(_ values: [Float], width: Int, height: Int) -> Correlation? {
        guard width > 4, height > 4, values.count == width * height else { return nil }
        var m = 1, n = 1
        var logM: vDSP_Length = 0, logN: vDSP_Length = 0
        while m < 2 * width { m *= 2; logM += 1 }
        while n < 2 * height { n *= 2; logN += 1 }
        guard let setup = vDSP_create_fftsetup(max(logM, logN), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        let mean = values.reduce(0, +) / Float(values.count)
        var variance: Float = 0
        for v in values { variance += (v - mean) * (v - mean) }
        variance /= Float(values.count)
        guard variance > 1e-9 else { return nil }
        var re = [Float](repeating: 0, count: m * n)
        var im = [Float](repeating: 0, count: m * n)
        for y in 0..<height {
            for x in 0..<width { re[y * m + x] = values[y * width + x] - mean }
        }
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                guard let r = rp.baseAddress, let i = ip.baseAddress else { return }
                var split = DSPSplitComplex(realp: r, imagp: i)
                vDSP_fft2d_zip(setup, &split, 1, 0, logM, logN, FFTDirection(kFFTDirection_Forward))
                // |F|^2, then back.
                for k in 0..<(m * n) {
                    let a = r[k], b = i[k]
                    r[k] = a * a + b * b
                    i[k] = 0
                }
                vDSP_fft2d_zip(setup, &split, 1, 0, logM, logN, FFTDirection(kFFTDirection_Inverse))
            }
        }
        let hw = width / 2, hh = height / 2
        var out = [Float](repeating: 0, count: (2 * hw + 1) * (2 * hh + 1))
        for dy in -hh...hh {
            for dx in -hw...hw {
                let k = ((dy + n) % n) * m + (dx + m) % m
                let overlap = Float((width - abs(dx)) * (height - abs(dy)))
                out[(dy + hh) * (2 * hw + 1) + dx + hw] = re[k] / Float(m * n) / overlap / variance
            }
        }
        return Correlation(halfWidth: hw, halfHeight: hh, values: out)
    }

    /// The strongest repeat in `image`: the highest peak of its
    /// autocorrelation that is not the middle, a local top that the line
    /// back to the middle dips at least `dip` below. Measured on its
    /// features (a knot, a streak, a vein, a speck): shading broader than a
    /// fortieth of its width is taken off first, so a few big boards that
    /// happen to share a shade are not read as a repeat.
    public static func strongest(_ image: CGImage, dip: Float = 0.1) -> Found? {
        guard let l = luma(image) else { return nil }
        return strongest(l.values, width: l.width, height: l.height, dip: dip, broad: max(2, l.width / 40))
    }

    /// `values` less their blur over `radius` pixels each way (a box blur
    /// twice, near enough a Gaussian): what is left is their detail.
    public static func detail(_ values: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        func box(_ v: [Float], horizontal: Bool) -> [Float] {
            var out = v
            let lines = horizontal ? height : width, len = horizontal ? width : height
            for line in 0..<lines {
                func at(_ i: Int) -> Int { horizontal ? line * width + i : i * width + line }
                var sum: Float = 0
                for i in -radius...radius { sum += v[at(min(max(i, 0), len - 1))] }
                for i in 0..<len {
                    out[at(i)] = sum / Float(2 * radius + 1)
                    sum += v[at(min(i + radius + 1, len - 1))] - v[at(max(i - radius, 0))]
                }
            }
            return out
        }
        var blur = values
        for _ in 0..<2 { blur = box(box(blur, horizontal: true), horizontal: false) }
        return zip(values, blur).map { $0 - $1 }
    }

    public static func strongest(_ values: [Float], width: Int, height: Int, dip: Float = 0.1,
                                 broad: Int? = nil) -> Found? {
        let measured = broad.map { detail(values, width: width, height: height, radius: $0) } ?? values
        guard let c = correlation(measured, width: width, height: height) else { return nil }
        var best = Found(score: 0, dx: 0, dy: 0)
        let hw = c.halfWidth, hh = c.halfHeight
        // Half the shifts are the other half turned round.
        for dy in 0...hh {
            for dx in -hw...hw where dy > 0 || dx > 0 {
                let v = c.at(dx, dy)
                guard v > Float(best.score), abs(dx) + abs(dy) >= 3,
                      abs(dx) < hw - 1, dy < hh - 1 else { continue }
                var top = true
                for j in -2...2 where top {
                    for i in -2...2 where (i != 0 || j != 0) && c.at(dx + i, dy + j) > v { top = false; break }
                }
                guard top else { continue }
                let steps = max(abs(dx), abs(dy))
                var low = v
                for s in 1..<steps {
                    let t = Float(s) / Float(steps)
                    low = min(low, c.at(Int((Float(dx) * t).rounded()), Int((Float(dy) * t).rounded())))
                }
                if v - low >= dip { best = Found(score: Double(v), dx: dx, dy: dy) }
            }
        }
        guard best.score > 0 else { return best }
        func middle(_ line: [Float]) -> Float { line.sorted()[line.count / 2] }
        let along = middle((-hw...hw).map { c.at($0, best.dy) })
        let down = middle((-hh...hh).map { c.at(best.dx, $0) })
        best.standout = best.score - Double(max(along, down))
        return best
    }
}
