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
// shrunk to no more than `largest` a side, the light it was taken in evened out
// and its relief and polish read from it (`TileablePhoto`), cut into the
// pieces it is laid in (`PhotoQuilt`), and kept as one SHEET: the photo's
// colour on the left, its relief (red) and polish (green) beside it, each with
// a border of its own edge so a sample there never blends into its neighbour,
// and the pieces on the right (`PhotoQuilt.write`). The real-light renderer
// packs sheets into its photo atlas; the modelling view and the canvas bind a
// sheet as a texture. All read it through the same Metal function (`photoAt`
// in `MaterialPatternShader.source`).

/// A photo prepared as a material.
public struct PreparedPhoto: @unchecked Sendable {
    /// Colour, relief and pieces side by side, opaque, sRGB bytes for the
    /// colour and plain values for the rest.
    public let sheet: CGImage
    /// Where the colour and the relief are in the sheet: x, y,
    /// width, height as shares of it, inside their borders.
    public let colourRect: SIMD4<Float>
    public let reliefRect: SIMD4<Float>
    /// Its average colour, linear: what it fades to where a whole copy is
    /// smaller than a few pixels.
    public let mean: SIMD3<Float>
    /// The photo's pixels across and down, as kept.
    public let width: Int
    public let height: Int
    /// Its height over its width.
    public var aspect: Double { Double(height) / Double(max(width, 1)) }
    /// The cells it is laid in, in its own pixels.
    public let cell: SIMD2<Int>
    /// Whether its boards run on up the cells, or along them (`PhotoQuilt`).
    var columnsRunOn = false
    var rowsRunOn = false
    /// A photo of something laid out on a grid (tiles, bricks, panels):
    /// the grid's step across and down as shares of the tile, so its
    /// pieces are moved only by whole steps and its joints stay in line. Zero where it has none.
    public var grid: SIMD2<Float> = .zero

    /// The photo's colours read back out of the sheet, linear.
    var colours: PhotoPixels? {
        let b = PhotoMaterialLibrary.border
        guard let cut = sheet.cropping(to: CGRect(x: b, y: b, width: width, height: height)) else { return nil }
        return PhotoMaterialLibrary.linearPixels(cut)
    }

    /// A rectangle of the sheet (`colourRect`, `reliefRect`) as it lands in
    /// a bigger picture the sheet was packed into at `at`.
    public static func within(_ rect: SIMD4<Float>, at: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(at.x + rect.x * at.z, at.y + rect.y * at.w, rect.z * at.z, rect.w * at.w)
    }
}

public final class PhotoMaterialLibrary: @unchecked Sendable {

    public static let shared = PhotoMaterialLibrary()

    /// The longest side a photo is kept at, in pixels, and the most pixels it
    /// is kept at in all: one laid a metre wide then has about a pixel and a
    /// half to a millimetre, enough for a close look at its grain, and a sheet
    /// is about 24 MB at the most.
    public static let largest = 2048
    static let mostPixels = 2_000_000
    /// How many photos' pixels are kept ready in all; the photo unused longest
    /// goes first. A dozen at their largest, more than a room wears, so a
    /// render never makes one twice.
    private let room: Int
    /// Pixels of border round the colour and the relief.
    static let border = 2

    private let lock = NSLock()
    private struct Key: Hashable { let path: String; let modified: Date? }
    private var made: [Key: PreparedPhoto] = [:]
    /// The photos ready, the one used last at the end.
    private var order: [Key] = []
    private var failed: Set<Key> = []
    private var textures: [Key: MTLTexture] = [:]

    public init(room: Int = 24_000_000) { self.room = room }

    /// The photo at `path` made ready, or nil when there is no picture there.
    /// Made once per file and kept while the file is unchanged.
    public func prepared(_ path: String) -> PreparedPhoto? {
        let key = Self.key(path)
        lock.lock()
        if let hit = made[key] { used(key); lock.unlock(); return hit }
        if failed.contains(key) { lock.unlock(); return nil }
        lock.unlock()
        let result = Self.prepare(path)
        lock.lock()
        defer { lock.unlock() }
        if let result {
            // Only the newest copy of a file is kept.
            for old in made.keys where old.path == path { forget(old) }
            made[key] = result
            used(key)
            while order.count > 1, made.values.reduce(0, { $0 + $1.width * $1.height }) > room,
                  let oldest = order.first { forget(oldest) }
        } else {
            failed.insert(key)
        }
        return result
    }

    /// Makes the photo at `path` ready off the main thread (half a second for a
    /// big one), so laying it on a model straight after costs nothing.
    public func readied(_ path: String) async {
        await Task.detached(priority: .userInitiated) { _ = self.prepared(path) }.value
    }

    /// How many photos are ready now.
    var kept: Int { lock.withLock { made.count } }

    /// Marks `key` the last used. The lock is held.
    private func used(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    /// Lets a photo go. The lock is held.
    private func forget(_ key: Key) {
        made[key] = nil
        textures[key] = nil
        order.removeAll { $0 == key }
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
        // One already let go again is not kept by its texture.
        if made[key] != nil { textures[key] = tex }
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

    /// Reads, shrinks, measures and cuts the photo at `path`.
    static func prepare(_ path: String) -> PreparedPhoto? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let across = size?[kCGImagePropertyPixelWidth] as? Double ?? 1, down = size?[kCGImagePropertyPixelHeight] as? Double ?? 1
        let aspect = max(across, down, 1) / max(min(across, down), 1)
        let side = min(Double(largest), (Double(mostPixels) * aspect).squareRoot())
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        guard let pixels = linearPixels(image) else { return nil }
        return prepare(pixels)
    }

    /// The photo as the renderer reads it, from pixels already read.
    static func prepare(_ read: PhotoPixels) -> PreparedPhoto? {
        guard read.isWhole else { return nil }
        let whole = enlarged(read)
        let photo = TileablePhoto.evened(whole)
        let found = grid(whole)
        guard let quilt = PhotoQuilt.make(photo, grid: found) else { return nil }
        let relief = TileablePhoto.relief(photo)
        let rough = TileablePhoto.roughness(relief: relief)
        let w = photo.width, h = photo.height, b = border
        let tw = w + 2 * b, th = h + 2 * b
        let sw = tw * 2 + quilt.sheetWidth, sh = max(th, quilt.sheetHeight)
        var bytes = [UInt8](repeating: 255, count: sw * sh * 4)
        for y in 0..<th {
            let sy = min(max(y - b, 0), h - 1)
            for x in 0..<tw {
                let sx = min(max(x - b, 0), w - 1)
                let c = photo.at(sx, sy)
                let left = (y * sw + x) * 4
                bytes[left] = srgbTable(c.x)
                bytes[left + 1] = srgbTable(c.y)
                bytes[left + 2] = srgbTable(c.z)
                let right = (y * sw + x + tw) * 4
                bytes[right] = UInt8((relief[sy * w + sx] * 255).rounded())
                bytes[right + 1] = UInt8((rough[sy * w + sx] * 255).rounded())
                bytes[right + 2] = 0
            }
        }
        quilt.write(into: &bytes, width: sw, atX: tw * 2)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let sheet = CGImage(width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sw * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let fw = Float(sw), fh = Float(sh)
        let colour = SIMD4(Float(b) / fw, Float(b) / fh, Float(w) / fw, Float(h) / fh)
        let reliefRect = SIMD4(Float(tw + b) / fw, Float(b) / fh, Float(w) / fw, Float(h) / fh)
        return PreparedPhoto(sheet: sheet, colourRect: colour, reliefRect: reliefRect, mean: TileablePhoto.mean(photo),
                             width: w, height: h, cell: SIMD2(quilt.cellWidth, quilt.cellHeight), columnsRunOn: quilt.columnsRunOn,
                             rowsRunOn: quilt.rowsRunOn, grid: found)
    }

    /// A picture too small to cut into pieces drawn larger, whole pixels.
    static func enlarged(_ p: PhotoPixels) -> PhotoPixels {
        let times = Int((48 / Double(min(p.width, p.height))).rounded(.up))
        guard times > 1, max(p.width, p.height) * times <= largest else { return p }
        var out = PhotoPixels(width: p.width * times, height: p.height * times, rgb: [])
        out.rgb.reserveCapacity(out.width * out.height * 3)
        for y in 0..<out.height {
            for x in 0..<out.width {
                let c = p.at(x / times, y / times)
                out.rgb += [c.x, c.y, c.z]
            }
        }
        return out
    }

    /// The step of a grid the photo is laid out on, across and down, as a
    /// share of it, or zero each way it has none. Either a strong return
    /// (autocorrelation over 0.6, risen 0.2 from a dip before it: tiles,
    /// bricks) or a weak one that comes back at twice and three times the
    /// step too (rows of planks, courses of odd bricks, whose thin joints
    /// are a small part of the picture beside their grain).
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
            // A step that does not divide it, as closely as it can be read:
            // from the last of its returns, each found next to the one before.
            func fine(_ d: Int, _ least: Float = 0.4) -> Float {
                // A grain of many fine lines is no grid, and needs none.
                guard d * 24 >= n else { return 0 }
                var step = Double(d), k = 2
                while Double(k) * step + 2 < Double(n) / 2 {
                    let guess = Int((Double(k) * step).rounded()), near = max(1, Int(step / 10))
                    guard let best = ((guess - near)...(guess + near)).max(by: { at($0) < at($1) }), at(best) > least else { break }
                    step = Double(best) / Double(k)
                    k += 1
                }
                return k > 2 ? Float(step / Double(n)) : 0
            }
            var low: Float = 1
            for d in 2...(n / 2) {
                let v = at(d)
                low = min(low, v)
                if v > 0.6, v - low > 0.2, top(d) { return divides(d) ?? fine(d) }
            }
            for d in 4...max(4, n / 3) where top(d) && at(d) > 0.15 {
                // Back again at twice and three times, each standing over the
                // valley half a step before it.
                let again = [2, 3].allSatisfy { k in
                    let peak = ((k * d - 2)...(k * d + 2)).map { at($0) }.max() ?? 0
                    return peak > 0.15 && peak > at(k * d - d / 2) + 0.05
                }
                if again, at(d) > at(d / 2) + 0.05 {
                    if let share = divides(d) { return share }
                    // Courses that do not fill the photo a whole number of
                    // times have to stand out more, or a board's knots pass.
                    if at(d) > 0.3, at(d) > at(d / 2) + 0.2 { return fine(d, 0.15) }
                }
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
