import CoreGraphics
import Foundation
import ImageIO
import Metal
import PhotonzCore

// MARK: - A person's photo, ready to lie on a model
//
// Task `materials-go-on-any-part-of-a-model-and-lie-on-i`. A photo pattern
// (`MaterialPattern` kind `.photo`) names a picture file on the Mac by path.
// Here it is read where it is (never copied into the app or the document),
// shrunk to a tile no wider than `largest`, made to repeat with no seam and
// its relief and polish read from it (`TileablePhoto`), and kept as one SHEET:
// the colour tile on the left and its relief (red) and polish (green) tile on
// the right, each with a border of its own opposite edge so a sample at the
// tile's edge blends into the next repeat, not into the other half. The
// real-light renderer packs sheets into its photo atlas; the modelling view
// and the canvas bind a sheet as a texture. Both read it through the same
// Metal function (`photoOn` in `MaterialPatternShader.source`).

/// A photo prepared as a material.
public struct PreparedPhoto: @unchecked Sendable {
    /// Colour and relief side by side, each wrap bordered, opaque, sRGB
    /// bytes for the colour and plain values for the relief.
    public let sheet: CGImage
    /// Where the colour tile and the relief tile are in the sheet: x, y,
    /// width, height as shares of it, inside their borders.
    public let colourRect: SIMD4<Float>
    public let reliefRect: SIMD4<Float>
    /// Its average colour, linear: what it fades to where a whole tile is
    /// smaller than a few pixels.
    public let mean: SIMD3<Float>
    /// The tile's pixels across and down.
    public let width: Int
    public let height: Int
    /// The tile's height over its width.
    public var aspect: Double { Double(height) / Double(max(width, 1)) }
    /// The tile as made: linear colour, after it was made to tile.
    public let tile: PhotoPixels
    /// A photo of something laid out on a grid (tiles, bricks, panels):
    /// the grid's step across and down as shares of the tile, so the photo
    /// is moved only by whole steps where it is broken up and its joints
    /// stay in line. Zero where it has none.
    public var grid: SIMD2<Float> = .zero

    /// A rectangle of the sheet (`colourRect`, `reliefRect`) as it lands in
    /// a bigger picture the sheet was packed into at `at`.
    public static func within(_ rect: SIMD4<Float>, at: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(at.x + rect.x * at.z, at.y + rect.y * at.w, rect.z * at.z, rect.w * at.w)
    }
}

public final class PhotoMaterialLibrary: @unchecked Sendable {

    public static let shared = PhotoMaterialLibrary()

    /// The widest a photo's tile is kept, in pixels: a tile 60 cm wide is then
    /// a pixel to a millimetre and a quarter, finer than relief needs, and
    /// a sheet stays under 2 MB.
    public static let largest = 640
    /// Pixels of border round each tile.
    static let border = 2

    private let lock = NSLock()
    private struct Key: Hashable { let path: String; let modified: Date? }
    private var made: [Key: PreparedPhoto] = [:]
    private var failed: Set<Key> = []
    private var textures: [Key: MTLTexture] = [:]

    public init() {}

    /// The photo at `path` made ready, or nil when there is no picture there.
    /// Made once per file and kept while the file is unchanged.
    public func prepared(_ path: String) -> PreparedPhoto? {
        let key = Self.key(path)
        lock.lock()
        if let hit = made[key] { lock.unlock(); return hit }
        if failed.contains(key) { lock.unlock(); return nil }
        lock.unlock()
        let result = Self.prepare(path)
        lock.lock()
        defer { lock.unlock() }
        if let result {
            // Only the newest copy of a file is kept.
            for old in made.keys where old.path == path { made[old] = nil; textures[old] = nil }
            made[key] = result
        } else {
            failed.insert(key)
        }
        return result
    }

    /// A photo's sheet as a texture on `device`, for SceneKit's modelling
    /// view and canvas; made once per file.
    public func texture(_ path: String, device: MTLDevice) -> MTLTexture? {
        let key = Self.key(path)
        lock.lock()
        if let hit = textures[key], hit.device === device { lock.unlock(); return hit }
        lock.unlock()
        guard let photo = prepared(path), let tex = Self.texture(photo.sheet, device: device) else { return nil }
        lock.lock()
        textures[key] = tex
        lock.unlock()
        return tex
    }

    private static func key(_ path: String) -> Key {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        return Key(path: path, modified: modified)
    }

    /// Plain bytes of `image` in a texture (`rgba8Unorm`, no colour
    /// conversion on read: the shader takes the sRGB curve off the colour
    /// half itself, as it does for the atlas).
    static func texture(_ image: CGImage, device: MTLDevice) -> MTLTexture? {
        let w = image.width, h = image.height
        guard let bytes = rgba(image) else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes {
            if let base = $0.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
            }
        }
        return tex
    }

    /// The bytes of `image` exactly as stored, red green blue alpha, rows
    /// from the top. A sheet is made in the sRGB space it is read back in, so
    /// nothing is converted.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? bytes : nil
    }

    // MARK: Making one

    /// Reads, shrinks, tiles and measures the photo at `path`.
    static func prepare(_ path: String) -> PreparedPhoto? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: largest,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard let pixels = linearPixels(image) else { return nil }
        return prepare(pixels)
    }

    /// A tile made from pixels already read.
    static func prepare(_ pixels: PhotoPixels) -> PreparedPhoto? {
        guard pixels.isWhole else { return nil }
        let tile = TileablePhoto.tileable(pixels)
        let relief = TileablePhoto.relief(tile)
        let rough = TileablePhoto.roughness(relief: relief)
        let w = tile.width, h = tile.height, b = border
        let tw = w + 2 * b, th = h + 2 * b
        let sw = tw * 2, sh = th
        var bytes = [UInt8](repeating: 255, count: sw * sh * 4)
        let toSRGB = srgbTable
        for y in 0..<th {
            let sy = ((y - b) % h + h) % h
            for x in 0..<tw {
                let sx = ((x - b) % w + w) % w
                let c = tile.at(sx, sy)
                let left = (y * sw + x) * 4
                bytes[left] = toSRGB(c.x)
                bytes[left + 1] = toSRGB(c.y)
                bytes[left + 2] = toSRGB(c.z)
                let right = (y * sw + x + tw) * 4
                bytes[right] = UInt8((relief[sy * w + sx] * 255).rounded())
                bytes[right + 1] = UInt8((rough[sy * w + sx] * 255).rounded())
                bytes[right + 2] = 0
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let sheet = CGImage(width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sw * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let fw = Float(sw), fh = Float(sh)
        let colour = SIMD4(Float(b) / fw, Float(b) / fh, Float(w) / fw, Float(h) / fh)
        let reliefRect = SIMD4(Float(tw + b) / fw, Float(b) / fh, Float(w) / fw, Float(h) / fh)
        var made = PreparedPhoto(sheet: sheet, colourRect: colour, reliefRect: reliefRect, mean: TileablePhoto.mean(tile),
                                 width: w, height: h, tile: tile)
        // Read from the photo as taken: making it tile blends it with itself
        // moved half way, which would read as a grid of halves in any photo.
        made.grid = grid(pixels)
        return made
    }

    /// The step of a grid the photo is laid out on, across and down, as a
    /// share of it, or zero each way it has none. Either a strong return
    /// (autocorrelation over 0.6, risen 0.2 from a dip before it: tiles,
    /// bricks) or a weak one that comes back at twice and three times the
    /// step too (rows of planks, whose thin joints are a small part of the
    /// picture beside their grain), and in both cases a step that divides
    /// the photo a whole number of times.
    static func grid(_ photo: PhotoPixels) -> SIMD2<Float> {
        let w = photo.width, h = photo.height
        guard w >= 8, h >= 8, let c = SurfaceRepeat.correlation(photo.luminance, width: w, height: h) else { return .zero }
        func step(_ n: Int, _ at: (Int) -> Float) -> Float {
            guard n >= 8 else { return 0 }
            func top(_ d: Int) -> Bool { d > 1 && d <= n / 2 && at(d) >= at(d - 1) && at(d) >= at(d + 1) }
            func divides(_ d: Int) -> Float? {
                let times = (Double(n) / Double(d)).rounded()
                return times >= 2 && abs(Double(n) - times * Double(d)) <= max(2, Double(d) * 0.03) ? Float(1 / times) : nil
            }
            var low: Float = 1
            for d in 2...(n / 2) {
                let v = at(d)
                low = min(low, v)
                if v > 0.6, v - low > 0.2, top(d) { return divides(d) ?? 0 }
            }
            for d in 4...max(4, n / 3) where top(d) && at(d) > 0.15 {
                // Back again at twice and three times, each standing over the
                // valley half a step before it.
                let again = [2, 3].allSatisfy { k in
                    let peak = ((k * d - 2)...(k * d + 2)).map { at($0) }.max() ?? 0
                    return peak > 0.15 && peak > at(k * d - d / 2) + 0.05
                }
                if again, at(d) > at(d / 2) + 0.05, let share = divides(d) { return share }
            }
            return 0
        }
        return SIMD2(step(w) { c.at($0, 0) }, step(h) { c.at(0, $0) })
    }

    /// The picture's pixels as linear values, the sRGB curve taken off.
    static func linearPixels(_ image: CGImage) -> PhotoPixels? {
        let w = image.width, h = image.height
        guard let bytes = rgba(image) else { return nil }
        var table = [Float](repeating: 0, count: 256)
        for i in 0..<256 {
            let v = Double(i) / 255
            table[i] = Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
        }
        var rgb = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            // Opaque photos are the rule; a clear pixel is read over black.
            rgb[i * 3] = table[Int(bytes[i * 4])]
            rgb[i * 3 + 1] = table[Int(bytes[i * 4 + 1])]
            rgb[i * 3 + 2] = table[Int(bytes[i * 4 + 2])]
        }
        return PhotoPixels(width: w, height: h, rgb: rgb)
    }

    /// A linear value back to an sRGB byte.
    static let srgbTable: @Sendable (Float) -> UInt8 = { v in
        let c = Double(min(max(v, 0), 1))
        let s = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        return UInt8((s * 255).rounded())
    }
}
